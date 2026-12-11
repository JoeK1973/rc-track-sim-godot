## Where cars start, as at a real club meeting (the same rules as the
## website's startSpots.ts):
##   - Qualifying (and seeding): a heat (up to 6) lines up in rows of three
##     behind a release line a little before the timing line, at the exit of
##     the corner before it (or a track's own line, its release_back): the
##     front row 10 cm behind it, the next 20 cm behind them. Cars are sent
##     off one at a time; each car's own run starts when it first crosses
##     the timing line.
##   - Finals (and every other race): a grid past the timing line, each car
##     1.5 m behind the one ahead, alternating sides, the back of the grid
##     just past the line and pole furthest forward (or a track's own
##     painted grid, its grid_marks).
## Both follow the lane the timing line sits in, by walking along the middle
## of it in the barrier distance field, so they work on any track.
extends RefCounted

const STEP := 0.05 # m, the lane walk's step
const CAR_LENGTH := 0.41
const ROW_SIZE := 3 # qualifying cars side by side
const FRONT_ROW_GAP := 0.1 # m from the release line to the front row's noses
const ROW_GAP := 0.2 # m between qualifying rows
const GRID_GAP := 1.5 # m between grid slots along the straight
const GRID_MIN_GAP := 0.6
const GRID_BACK := 0.9 # m past the timing line for the last grid slot
const RELEASE_SECONDS := 1.0 # between cars leaving the queue


## The middle of the lane from start along dir: up to length metres, or until
## it gets too tight. An Array of [Vector2 position, Vector2 direction],
## one every STEP.
static func lane_path(field, start: Vector2, dir: Vector2, length: float) -> Array:
	var p := start
	var d := dir.normalized()
	var out: Array = [[p, d]]
	var e := 0.04
	var travelled := 0.0
	while travelled < length:
		var q := p + d * STEP
		# Drift toward the middle of the lane (up the distance field's slope,
		# across the way we're going), which also turns the walk round bends.
		var g := Vector2(field.at(q.x + e, q.y) - field.at(q.x - e, q.y), field.at(q.x, q.y + e) - field.at(q.x, q.y - e)) / (2.0 * e)
		var n := Vector2(-d.y, d.x)
		q += n * clampf(g.dot(n) * 0.02, -0.02, 0.02)
		if field.at(q.x, q.y) < 0.12:
			break
		d = (q - p).normalized()
		p = q
		travelled += STEP
		out.append([p, d])
	return out


## How far along path before it has turned more than max_turn (radians) from
## its first direction.
static func _straight_length(path: Array, max_turn: float) -> float:
	var d0: Vector2 = path[0][1]
	for i in path.size():
		if absf(d0.angle_to(path[i][1])) > max_turn:
			return i * STEP
	return (path.size() - 1) * STEP


static func _at(path: Array, s: float) -> Array:
	return path[clampi(roundi(s / STEP), 0, path.size() - 1)]


static func _line_centre(built) -> Vector2:
	return Vector2((built.line_ax + built.line_bx) / 2.0, (built.line_ay + built.line_by) / 2.0)


## Qualifying: count poses ({x, y, heading}) in rows of three, in the order
## they're sent off (front row first).
static func queue_poses(field, built, count: int) -> Array:
	var fwd := Vector2(built.line_dx, built.line_dy)
	var rows := ceili(count / float(ROW_SIZE))
	var own: float = built.release_back
	var back := lane_path(field, _line_centre(built), -fwd, maxf(own, 2.0) + 1.0 + rows * (CAR_LENGTH + ROW_GAP))
	var length := (back.size() - 1) * STEP
	# The release line: the track's own (a painted line), or where the lane
	# comes out of the corner before the timing line, 1 to 2.5 m back.
	var release := clampf(_straight_length(back, deg_to_rad(25.0)) - 0.3, minf(1.0, length), 2.5)
	if own > 0.0:
		release = minf(own, length)
	var out: Array = []
	for i in count:
		var row := i / ROW_SIZE
		var s := release + FRONT_ROW_GAP + CAR_LENGTH / 2.0 + row * (CAR_LENGTH + ROW_GAP)
		var step: Array = _at(back, s)
		var p: Vector2 = step[0]
		var d: Vector2 = -(step[1] as Vector2)
		var n := Vector2(-d.y, d.x)
		var across: float = [1.0, 0.0, -1.0][i % ROW_SIZE]
		var pose = null
		for spacing in [0.26, 0.22]:
			var q: Vector2 = p + n * across * spacing
			if field.at(q.x, q.y) > 0.11:
				pose = {"x": q.x, "y": q.y, "heading": d.angle()}
				break
		if pose == null:
			# Too tight for three abreast here: as close as the barriers allow.
			pose = field.marshal_pose(p.x, p.y, d.angle(), [d.x, d.y])
		out.append(pose)
	return out


## A finals grid for count cars just past the timing line; empty if the
## straight is too short for one (the caller then grids behind the line).
static func grid_poses(field, built, count: int) -> Array:
	if built.grid_marks.size() >= count:
		# The track's own painted grid.
		var marks: Array = []
		for i in count:
			var g: Array = built.grid_marks[i]
			marks.append({"x": float(g[0]), "y": float(g[1]), "heading": float(g[2])})
		return marks
	var fwd := Vector2(built.line_dx, built.line_dy)
	var path := lane_path(field, _line_centre(built), fwd, 10.0)
	var usable := _straight_length(path, deg_to_rad(20.0)) - 0.5
	if usable < 1.2:
		return []
	var pole := minf(usable, GRID_BACK + (count - 1) * GRID_GAP)
	var gap := 0.0 if count < 2 else minf(GRID_GAP, (pole - GRID_BACK) / (count - 1))
	if count > 1 and gap < GRID_MIN_GAP:
		return []
	var out: Array = []
	for i in count:
		var step: Array = _at(path, pole - i * gap)
		var p: Vector2 = step[0]
		var d: Vector2 = step[1]
		var n := Vector2(-d.y, d.x)
		var side := 1.0 if i % 2 == 0 else -1.0
		var pose = null
		for lateral in [0.3, 0.2, 0.12]:
			var q: Vector2 = p + n * side * lateral
			if field.at(q.x, q.y) > 0.13:
				pose = {"x": q.x, "y": q.y, "heading": d.angle()}
				break
		if pose == null:
			pose = {"x": p.x, "y": p.y, "heading": d.angle()} if field.at(p.x, p.y) > 0.11 else field.marshal_pose(p.x, p.y, d.angle(), [d.x, d.y])
		out.append(pose)
	return out
