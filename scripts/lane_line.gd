## Port of components/drive/laneLine.ts: the "marshal" puts a crashed car back
## in the middle of the lane, facing the way it was travelling.
##
## A distance field (distance from each point to the nearest barrier surface)
## is built over the track once, on a 5 cm grid, exactly as the web sim does.
## To keep GDScript fast enough, each 8×8 block of cells first rules out
## colliders that cannot be the nearest one anywhere in the block (same
## values, far fewer distance tests). Build it with `build()`, ideally on a
## thread.
extends RefCounted

const CELL := 0.05
## Wider than this (m) and it isn't a lane, just open carpet.
const MAX_LANE_WIDTH := 2.4
const BLOCK := 8

var x0 := -0.3
var y0 := -0.3
var nx := 0
var ny := 0
var grid := PackedFloat32Array()
var is_built := false


func build(segments: PackedFloat64Array, circles: PackedFloat64Array, track_length: float, track_width: float) -> void:
	nx = int(ceil((track_length + 0.6) / CELL)) + 1
	ny = int(ceil((track_width + 0.6) / CELL)) + 1
	grid.resize(nx * ny)
	var seg_count := segments.size() / 5
	var circle_count := circles.size() / 3
	var keep_segs := PackedInt32Array()
	var keep_circles := PackedInt32Array()

	var bj := 0
	while bj < ny:
		var bi := 0
		while bi < nx:
			var i_end := mini(bi + BLOCK, nx)
			var j_end := mini(bj + BLOCK, ny)
			var rx0 := x0 + bi * CELL
			var ry0 := y0 + bj * CELL
			var rx1 := x0 + (i_end - 1) * CELL
			var ry1 := y0 + (j_end - 1) * CELL
			# Upper bound for the block: the smallest, over colliders, of the
			# largest distance from the block (a corner, as distance to a
			# convex shape is convex).
			var best_ub := INF
			for s in seg_count:
				var k := s * 5
				var ub := maxf(maxf(_seg(rx0, ry0, segments, k), _seg(rx1, ry0, segments, k)),
					maxf(_seg(rx0, ry1, segments, k), _seg(rx1, ry1, segments, k))) - segments[k + 4]
				best_ub = minf(best_ub, ub)
			for c in circle_count:
				var k := c * 3
				var ub := maxf(maxf(_pt(rx0, ry0, circles[k], circles[k + 1]), _pt(rx1, ry0, circles[k], circles[k + 1])),
					maxf(_pt(rx0, ry1, circles[k], circles[k + 1]), _pt(rx1, ry1, circles[k], circles[k + 1]))) - circles[k + 2]
				best_ub = minf(best_ub, ub)
			# Keep colliders whose lower bound (block to shape bounding box) can beat it.
			keep_segs.clear()
			keep_circles.clear()
			for s in seg_count:
				var k := s * 5
				var lb := _rect_gap(rx0, ry0, rx1, ry1,
					minf(segments[k], segments[k + 2]), minf(segments[k + 1], segments[k + 3]),
					maxf(segments[k], segments[k + 2]), maxf(segments[k + 1], segments[k + 3])) - segments[k + 4]
				if lb <= best_ub + 1e-6:
					keep_segs.append(k)
			for c in circle_count:
				var k := c * 3
				var lb := _rect_gap(rx0, ry0, rx1, ry1, circles[k], circles[k + 1], circles[k], circles[k + 1]) - circles[k + 2]
				if lb <= best_ub + 1e-6:
					keep_circles.append(k)
			for j in range(bj, j_end):
				var py := y0 + j * CELL
				for i in range(bi, i_end):
					var px := x0 + i * CELL
					var best := INF
					for k in keep_segs:
						var d := _seg(px, py, segments, k) - segments[k + 4]
						if d < best:
							best = d
					for k in keep_circles:
						var d := _pt(px, py, circles[k], circles[k + 1]) - circles[k + 2]
						if d < best:
							best = d
					grid[j * nx + i] = best
			bi += BLOCK
		bj += BLOCK
	is_built = true


static func _pt(px: float, py: float, qx: float, qy: float) -> float:
	return sqrt((px - qx) * (px - qx) + (py - qy) * (py - qy))


static func _seg(px: float, py: float, s: PackedFloat64Array, k: int) -> float:
	var ax := s[k]
	var ay := s[k + 1]
	var abx := s[k + 2] - ax
	var aby := s[k + 3] - ay
	var len_sq := abx * abx + aby * aby
	if len_sq < 1e-12:
		return _pt(px, py, ax, ay)
	var t := clampf(((px - ax) * abx + (py - ay) * aby) / len_sq, 0.0, 1.0)
	return _pt(px, py, ax + abx * t, ay + aby * t)


## Smallest distance between two axis-aligned rectangles (0 if they overlap).
static func _rect_gap(ax0: float, ay0: float, ax1: float, ay1: float, bx0: float, by0: float, bx1: float, by1: float) -> float:
	var dx := maxf(0.0, maxf(bx0 - ax1, ax0 - bx1))
	var dy := maxf(0.0, maxf(by0 - ay1, ay0 - by1))
	return sqrt(dx * dx + dy * dy)


## Distance (m) to the nearest barrier surface; ≤ 0 inside a barrier.
func at(x: float, y: float) -> float:
	var fx := (x - x0) / CELL
	var fy := (y - y0) / CELL
	if fx < 0.0 or fy < 0.0 or fx >= nx - 1 or fy >= ny - 1:
		return -1.0
	var i := int(floor(fx))
	var j := int(floor(fy))
	var tx := fx - i
	var ty := fy - j
	var v00 := grid[j * nx + i]
	var v10 := grid[j * nx + i + 1]
	var v01 := grid[(j + 1) * nx + i]
	var v11 := grid[(j + 1) * nx + i + 1]
	return (v00 * (1.0 - tx) + v10 * tx) * (1.0 - ty) + (v01 * (1.0 - tx) + v11 * tx) * ty


## Unit vector pointing away from the nearest barrier, or null.
func _away_from_barrier(px: float, py: float):
	var h := 0.03
	var gx := at(px + h, py) - at(px - h, py)
	var gy := at(px, py + h) - at(px, py - h)
	var l := sqrt(gx * gx + gy * gy)
	if l < 1e-6:
		return null
	return [gx / l, gy / l]


## One centring step: midway between the nearest barrier and the one opposite.
func _centre_step(px: float, py: float):
	var away = _away_from_barrier(px, py)
	if away == null:
		return null
	var ax: float = away[0]
	var ay: float = away[1]
	var d := at(px, py)
	var near_x := px - ax * d
	var near_y := py - ay * d
	var reach := 0.0
	while reach < MAX_LANE_WIDTH and at(px + ax * reach, py + ay * reach) > 0.01:
		reach += 0.02
	var far_x := px + ax * reach
	var far_y := py + ay * reach
	var cx := (near_x + far_x) / 2.0
	var cy := (near_y + far_y) / 2.0
	# In a wide-open area there's no lane to centre in: just move clear of the barrier.
	if reach >= MAX_LANE_WIDTH:
		var clearance := maxf(d, 0.6)
		cx = near_x + ax * clearance
		cy = near_y + ay * clearance
	return {"cx": cx, "cy": cy, "ax": ax, "ay": ay}


## Where a marshal puts the car: in the middle of the lane, lined up with it,
## facing the way it was travelling (`travel` = [dx, dy] or null).
func marshal_pose(car_x: float, car_y: float, car_heading: float, travel) -> Dictionary:
	var px := car_x
	var py := car_y
	# If the car is in (or over) a barrier, step it out first.
	# (Off an outdoor track the field is negative out on the grass: bigger
	# steps, as far as it is, bring the car back to the asphalt.)
	var i := 0
	while i < 10 and at(px, py) < 0.12:
		var away = _away_from_barrier(px, py)
		if away == null:
			break
		var d := at(px, py)
		var step := -d + 0.05 if d < -0.3 else 0.05
		px += float(away[0]) * step
		py += float(away[1]) * step
		i += 1
	# One step, straight across from the barrier the car is nearest to.
	var has_across := false
	var across_x := 0.0
	var across_y := 0.0
	var step = _centre_step(px, py)
	if step != null:
		px = step.cx
		py = step.cy
		across_x = step.ax
		across_y = step.ay
		has_across = true
	var wx := cos(car_heading)
	var wy := sin(car_heading)
	if travel != null and sqrt(float(travel[0]) * float(travel[0]) + float(travel[1]) * float(travel[1])) > 0.05:
		wx = float(travel[0])
		wy = float(travel[1])
	if not has_across:
		return {"x": px, "y": py, "heading": atan2(wy, wx)}
	# Along the lane = at right angles to the line between the two barriers.
	var along_x := -across_y
	var along_y := across_x
	var alignment := along_x * wx + along_y * wy
	if absf(alignment) > 0.3:
		if alignment < 0.0:
			along_x = -along_x
			along_y = -along_y
	else:
		# The car hit a wall head-on, so its travel doesn't say which way the
		# lane goes: pick the way with more open track ahead.
		if _run(px, py, -along_x, -along_y) > _run(px, py, along_x, along_y):
			along_x = -along_x
			along_y = -along_y
	return {"x": px, "y": py, "heading": atan2(along_y, along_x)}


func _run(px: float, py: float, dx: float, dy: float) -> float:
	var d := 0.0
	while d < 4.0 and at(px + dx * d, py + dy * d) > 0.1:
		d += 0.05
	return d
