## Port of components/drive/trackGeometry.ts.
##
## Converts a Track Designer layout into 2D collision shapes and start/finish
## information. Track coordinates are metres: x 0 → trackLength (left → right),
## y 0 → trackWidth (top → bottom). The 3D scene maps x → world X and
## y → world Z (Y up), the same as the web sim.
##
## Colliders are kept as flat 64-bit float arrays (Godot's Vector2 is 32-bit;
## the web sim works in doubles):
##   segments: [ax, ay, bx, by, r, ...]   circles: [cx, cy, r, ...]
extends RefCounted

const PIPE_RADIUS := 0.033
const OVAL_LOOP_RADIUS := 0.075
const MARKER_RADIUS := 0.15
const FENCE_OFFSET := 0.25


class Built:
	var segments := PackedFloat64Array()
	var circles := PackedFloat64Array()
	## Rendering: Array of {a: Vector2, b: Vector2, oval: bool, length: float}
	var pipes: Array = []
	## Corner markers (rendering, and bumps for the physics): Array of
	## {c: Vector2, colour: "yellow"|"red"}
	var markers: Array = []

	## The markers' centres as x, y pairs (TrackColliders' bumps).
	func bumps() -> PackedFloat64Array:
		var out := PackedFloat64Array()
		for m in markers:
			out.append_array([m.c.x, m.c.y])
		return out
	var start_x := 0.0
	var start_y := 0.0
	var start_heading := 0.0
	## Where qualifying cars line up, in metres back along the lane from the
	## start line (a track's own release line); negative: found by StartSpots.
	var release_back := -1.0
	## A track's own painted finals grid, pole first: [x, y, heading] each.
	var grid_marks: Array = []
	var has_start_line := false
	## Start line ends, race direction (unit) and centre.
	var line_ax := 0.0
	var line_ay := 0.0
	var line_bx := 0.0
	var line_by := 0.0
	var line_dx := 0.0
	var line_dy := 0.0
	var line_cx := 0.0
	var line_cy := 0.0

	func segment_count() -> int:
		return segments.size() / 5

	func circle_count() -> int:
		return circles.size() / 3


static func deg(d: float) -> float:
	return d * PI / 180.0


## Distance from p to segment ab minus nothing (pure distance).
static func segment_distance(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
	var abx := bx - ax
	var aby := by - ay
	var len_sq := abx * abx + aby * aby
	var qx := ax
	var qy := ay
	if len_sq >= 1e-12:
		var t := ((px - ax) * abx + (py - ay) * aby) / len_sq
		t = clampf(t, 0.0, 1.0)
		qx = ax + abx * t
		qy = ay + aby * t
	return sqrt((px - qx) * (px - qx) + (py - qy) * (py - qy))


static func clearance_at(px: float, py: float, segments: PackedFloat64Array, circles: PackedFloat64Array) -> float:
	var best := INF
	var i := 0
	while i < segments.size():
		var d := segment_distance(px, py, segments[i], segments[i + 1], segments[i + 2], segments[i + 3]) - segments[i + 4]
		if d < best:
			best = d
		i += 5
	i = 0
	while i < circles.size():
		var dx := px - circles[i]
		var dy := py - circles[i + 1]
		var d := sqrt(dx * dx + dy * dy) - circles[i + 2]
		if d < best:
			best = d
		i += 3
	return best


## Distance along a ray to the first collider, marching in 2 cm steps exactly
## as the web sim does. Clearance is 1-Lipschitz, so steps that cannot reach a
## collider are skipped without evaluating it (same result, much faster).
static func raycast(ox: float, oy: float, dx: float, dy: float, max_distance: float,
		segments: PackedFloat64Array, circles: PackedFloat64Array) -> float:
	var step := 0.02
	var d := 0.0
	var next_check := 0.0
	while d <= max_distance:
		if d >= next_check:
			var c := clearance_at(ox + dx * d, oy + dy * d, segments, circles)
			if c <= 0.0:
				return d
			next_check = d + c * 0.999
		d += step
	return max_distance


static func build_track(pieces: Array, track_length: float, track_width: float, direction_arrow) -> Built:
	var built := Built.new()
	var segments := PackedFloat64Array()
	var circles := PackedFloat64Array()

	for piece in pieces:
		var type: String = str(piece.get("type", "straight"))
		var cx := float(piece.get("x", 0.0)) / 100.0 * track_length
		var cy := float(piece.get("y", 0.0)) / 100.0 * track_width

		if type == "yellow-marker" or type == "red-marker":
			# Rubber dishes on the carpet that cars drive over (bumps, not barriers).
			built.markers.append({"c": Vector2(cx, cy), "colour": "yellow" if type == "yellow-marker" else "red"})
			continue

		var angle := deg(float(piece.get("rotation", 0.0)))
		var length := float(piece.get("length", 0.0))
		var half := length / 2.0
		var dx := cos(angle) * half
		var dy := sin(angle) * half
		var ax := cx - dx
		var ay := cy - dy
		var bx := cx + dx
		var by := cy + dy

		segments.append_array(PackedFloat64Array([ax, ay, bx, by, PIPE_RADIUS]))
		built.pipes.append({"a": Vector2(ax, ay), "b": Vector2(bx, by), "oval": type == "oval", "length": length})

		if type == "oval":
			# The oval/hairpin loop sits around the "end" endpoint.
			circles.append_array(PackedFloat64Array([bx, by, OVAL_LOOP_RADIUS + PIPE_RADIUS]))

	# Perimeter fence just outside the track area.
	var o := FENCE_OFFSET
	var corners := [
		[-o, -o],
		[track_length + o, -o],
		[track_length + o, track_width + o],
		[-o, track_width + o],
	]
	for i in 4:
		var p: Array = corners[i]
		var q: Array = corners[(i + 1) % 4]
		segments.append_array(PackedFloat64Array([p[0], p[1], q[0], q[1], 0.05]))

	if direction_arrow != null and direction_arrow is Dictionary:
		var centre_x := float(direction_arrow.get("x", 50.0)) / 100.0 * track_length
		var centre_y := float(direction_arrow.get("y", 50.0)) / 100.0 * track_width
		var heading := deg(float(direction_arrow.get("rotation", 0.0)))
		var dir_x := cos(heading)
		var dir_y := sin(heading)
		var nx := -dir_y
		var ny := dir_x

		var left := raycast(centre_x, centre_y, -nx, -ny, 6.0, segments, circles)
		var right := raycast(centre_x, centre_y, nx, ny, 6.0, segments, circles)

		built.has_start_line = true
		built.line_ax = centre_x - nx * left
		built.line_ay = centre_y - ny * left
		built.line_bx = centre_x + nx * right
		built.line_by = centre_y + ny * right
		built.line_dx = dir_x
		built.line_dy = dir_y
		built.line_cx = centre_x
		built.line_cy = centre_y

		# Grid the car up just behind the start/finish line so the first
		# crossing starts the clock.
		var back := minf(0.7, raycast(centre_x, centre_y, -dir_x, -dir_y, 1.0, segments, circles) - 0.25)
		built.start_x = centre_x - dir_x * maxf(0.0, back)
		built.start_y = centre_y - dir_y * maxf(0.0, back)
		built.start_heading = heading
	else:
		# No race-direction arrow: find the most open spot and point the car
		# down the longest clear direction.
		var best_x := track_length / 2.0
		var best_y := track_width / 2.0
		var best_clearance := -INF
		var steps_x := maxi(4, roundi(track_length / 0.25))
		var steps_y := maxi(4, roundi(track_width / 0.25))
		for i in range(1, steps_x):
			for j in range(1, steps_y):
				var px := float(i) / steps_x * track_length
				var py := float(j) / steps_y * track_width
				var c := clearance_at(px, py, segments, circles)
				if c > best_clearance:
					best_clearance = c
					best_x = px
					best_y = py
		var best_heading := 0.0
		var best_run := -1.0
		for k in 16:
			var h := float(k) / 16.0 * PI * 2.0
			var run := raycast(best_x, best_y, cos(h), sin(h), 20.0, segments, circles)
			if run > best_run:
				best_run = run
				best_heading = h
		built.start_x = best_x
		built.start_y = best_y
		built.start_heading = best_heading

	built.segments = segments
	built.circles = circles
	return built


## Where the rostrum (driver stand) sits, in track metres.
static func rostrum_placement(side: String, track_length: float, track_width: float) -> Dictionary:
	var offset := 1.3
	match side:
		"top":
			return {"x": track_length / 2.0, "y": -offset, "facing": PI / 2.0, "span": minf(6.0, track_length * 0.6)}
		"left":
			return {"x": -offset, "y": track_width / 2.0, "facing": 0.0, "span": minf(6.0, track_width * 0.6)}
		"right":
			return {"x": track_length + offset, "y": track_width / 2.0, "facing": PI, "span": minf(6.0, track_width * 0.6)}
		_:
			return {"x": track_length / 2.0, "y": track_width + offset, "facing": -PI / 2.0, "span": minf(6.0, track_length * 0.6)}
