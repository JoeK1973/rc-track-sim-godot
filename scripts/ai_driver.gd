## Computer drivers for single player races. RacingLine finds the way round
## the track once (a route search over the marshal's distance field), then
## pulls it tight inside the lane to make a racing line with a speed for
## every point. Each AiDriver steers along it
## (pure pursuit) and brakes for the speed ahead, driving the same car physics
## as the player.
extends RefCounted

const CarPhysics = preload("res://scripts/car_physics.gd")

const GRID := 0.1 # m, the route search's grid
const MIN_CLEAR := 0.14 # m from a barrier: room for half the car

## How hard each skill level drives: grip used in corners, braking, how far
## it looks ahead, and how much it wobbles.
const SKILLS := {
	"easy": {"grip": 0.62, "brake": 3.0, "wobble": 0.05, "label": "Easy"},
	"medium": {"grip": 0.78, "brake": 4.0, "wobble": 0.03, "label": "Medium"},
	"hard": {"grip": 0.97, "brake": 5.5, "wobble": 0.01, "label": "Hard"},
}


## A binary min-heap of (key, value) for the route search.
class MinHeap:
	var keys := PackedFloat32Array()
	var values := PackedInt32Array()

	func is_empty() -> bool:
		return keys.is_empty()

	func top_key() -> float:
		return keys[0]

	func push(key: float, value: int) -> void:
		keys.append(key)
		values.append(value)
		var i := keys.size() - 1
		while i > 0:
			var parent := (i - 1) / 2
			if keys[parent] <= keys[i]:
				break
			_swap(i, parent)
			i = parent

	func pop() -> int:
		var top := values[0]
		var last := keys.size() - 1
		_swap(0, last)
		keys.resize(last)
		values.resize(last)
		var i := 0
		while true:
			var l := i * 2 + 1
			var r := l + 1
			var m := i
			if l < last and keys[l] < keys[m]:
				m = l
			if r < last and keys[r] < keys[m]:
				m = r
			if m == i:
				break
			_swap(i, m)
			i = m
		return top

	func _swap(a: int, b: int) -> void:
		var k := keys[a]
		keys[a] = keys[b]
		keys[b] = k
		var v := values[a]
		values[a] = values[b]
		values[b] = v


class RacingLine:
	var points := PackedVector2Array()
	var curvature := PackedFloat32Array()
	var length := 0.0
	var ok := false

	## Finds the way round: the cheapest route on a 10 cm grid from just past
	## the start line back to just before it (the line itself is blocked, so
	## the route has to go the whole way round in the race direction). Cells
	## too close to a barrier for the car are closed, and the cost rises near
	## barriers, so the route keeps to the middle of narrow lanes. False if
	## there is no way round.
	func build(field, b) -> bool:
		ok = false
		if not b.has_start_line:
			return false
		var g := GRID
		var gx0: float = field.x0
		var gy0: float = field.y0
		var w := int((field.nx - 1) * field.CELL / g)
		var h := int((field.ny - 1) * field.CELL / g)
		var clear := PackedFloat32Array()
		clear.resize(w * h)
		for j in h:
			for i in w:
				clear[j * w + i] = field.at(gx0 + i * g, gy0 + j * g)
		# Close the start line (a little past its ends).
		var la := Vector2(b.line_ax, b.line_ay)
		var lb := Vector2(b.line_bx, b.line_by)
		var along := (lb - la).normalized()
		la -= along * 0.15
		lb += along * 0.15
		var nrm := Vector2(b.line_dx, b.line_dy).normalized() # towards "after the line"
		for j in h:
			for i in w:
				var p := Vector2(gx0 + i * g, gy0 + j * g)
				if Geometry2D.get_closest_point_to_segment(p, la, lb).distance_to(p) < 0.09:
					clear[j * w + i] = -1.0
		var centre := (la + lb) * 0.5
		var source := _cell(centre + nrm * 0.3, gx0, gy0, w, h)
		var goal := _cell(centre - nrm * 0.3, gx0, gy0, w, h)
		if source < 0 or goal < 0 or clear[source] < MIN_CLEAR or clear[goal] < MIN_CLEAR:
			return false
		# Dijkstra.
		var dist := PackedFloat32Array()
		dist.resize(w * h)
		dist.fill(INF)
		var from := PackedInt32Array()
		from.resize(w * h)
		from.fill(-1)
		var heap := MinHeap.new()
		dist[source] = 0.0
		heap.push(0.0, source)
		var steps := [[1, 0, 1.0], [-1, 0, 1.0], [0, 1, 1.0], [0, -1, 1.0],
			[1, 1, 1.4142], [1, -1, 1.4142], [-1, 1, 1.4142], [-1, -1, 1.4142]]
		while not heap.is_empty():
			var d0 := heap.top_key()
			var cell := heap.pop()
			if d0 > dist[cell]:
				continue
			if cell == goal:
				break
			var ci := cell % w
			var cj := cell / w
			for st in steps:
				var ni: int = ci + st[0]
				var nj: int = cj + st[1]
				if ni < 0 or nj < 0 or ni >= w or nj >= h:
					continue
				var n := nj * w + ni
				var c := clear[n]
				if c < MIN_CLEAR:
					continue
				var nd: float = d0 + float(st[2]) * g * (1.0 + 0.25 / maxf(c - 0.1, 0.03))
				if nd < dist[n]:
					dist[n] = nd
					from[n] = cell
					heap.push(nd, n)
		if from[goal] < 0:
			return false
		var path := PackedVector2Array()
		var k := goal
		while k >= 0:
			path.append(Vector2(gx0 + (k % w) * g, gy0 + (k / w) * g))
			k = from[k]
		path.reverse()
		if path.size() < 30:
			return false
		# Close the loop across the line, then smooth.
		path.append(path[0])
		points = _resample(path, 0.1)
		points.remove_at(points.size() - 1)
		_tighten(field)
		_measure()
		ok = points.size() > 20
		return ok

	static func _cell(p: Vector2, gx0: float, gy0: float, w: int, h: int) -> int:
		var i := roundi((p.x - gx0) / GRID)
		var j := roundi((p.y - gy0) / GRID)
		if i < 0 or j < 0 or i >= w or j >= h:
			return -1
		return j * w + i

	static func _resample(pts: PackedVector2Array, spacing: float) -> PackedVector2Array:
		var out := PackedVector2Array([pts[0]])
		var carry := 0.0
		for i in range(1, pts.size()):
			var a := pts[i - 1]
			var b := pts[i]
			var seg := a.distance_to(b)
			var d := spacing - carry
			while d <= seg:
				out.append(a.lerp(b, d / seg))
				d += spacing
			carry = seg - (d - spacing)
		return out

	## Pulls the line tight (shorter, straighter) while keeping the car's
	## half width plus a margin away from the barriers.
	func _tighten(field) -> void:
		var n := points.size()
		var room := PackedFloat32Array()
		room.resize(n)
		var centre := points.duplicate()
		for i in n:
			room[i] = maxf(0.0, field.at(centre[i].x, centre[i].y) - 0.26)
		for it in 120:
			var next := points.duplicate()
			for i in n:
				var mid := (points[(i - 1 + n) % n] + points[(i + 1) % n]) * 0.5
				var q := points[i].lerp(mid, 0.5)
				var off := q - centre[i]
				if off.length() > room[i]:
					q = centre[i] + off.normalized() * room[i]
				next[i] = q
			points = next
		# A little smoothing for the curvature estimate.
		for it in 4:
			var next := points.duplicate()
			for i in n:
				next[i] = (points[(i - 1 + n) % n] + points[i] * 2.0 + points[(i + 1) % n]) * 0.25
			points = next

	func _measure() -> void:
		var n := points.size()
		curvature.resize(n)
		length = 0.0
		for i in n:
			var a := points[(i - 3 + n) % n]
			var b := points[i]
			var c := points[(i + 3) % n]
			# Menger curvature of three points.
			var ab := a.distance_to(b)
			var bc := b.distance_to(c)
			var ca := c.distance_to(a)
			var area2 := absf((b - a).cross(c - a))
			curvature[i] = 0.0 if ab * bc * ca < 1e-9 else 2.0 * area2 / (ab * bc * ca)
			length += points[i].distance_to(points[(i + 1) % n])

	## The nearest line point to p, searching around a previous index.
	func nearest(p: Vector2, around := -1) -> int:
		var n := points.size()
		var best := 0
		var best_d := INF
		if around < 0:
			for i in n:
				var d := points[i].distance_squared_to(p)
				if d < best_d:
					best_d = d
					best = i
			return best
		for k in range(-30, 60):
			var i := (around + k + n) % n
			var d := points[i].distance_squared_to(p)
			if d < best_d:
				best_d = d
				best = i
		return best


## One computer driver and its car.
class AiDriver:
	var name := ""
	var livery := "venom"
	var skill: Dictionary
	var car # CarPhysics.State
	var line: RacingLine
	var speeds := PackedFloat32Array()
	var index := -1
	var stuck := 0.0
	var phase := 0.0 # for the wobble
	var visual: Node3D
	var tag: Label3D
	# Lap counting (as the player's).
	var laps := 0
	var lap_start = null
	var best_lap = null
	var previous_side := 0.0
	var finished := false
	var finish_time := 0.0
	var prev := Vector3.ZERO # x, y, heading before the last step
	var prev_o := Vector3.ZERO # the model's origin and orientation before the last step
	var prev_q := Quaternion.IDENTITY
	var ctl := [0.0, 0.0, 0.0] # the last control()
	var start_index := 0 # the line point at the start line

	## top_speed: the fastest the car gets on a straight (m/s).
	func _init(racing_line: RacingLine, skill_level: Dictionary, grip_scale := 1.0, top_speed := 12.0) -> void:
		line = racing_line
		skill = skill_level
		phase = randf() * TAU
		# Speed for every point: corner limit, then braking distance backwards.
		var n := line.points.size()
		var a_lat: float = CarPhysics.G * float(skill.grip) * grip_scale
		speeds.resize(n)
		for i in n:
			speeds[i] = minf(top_speed, sqrt(a_lat / maxf(line.curvature[i], 1e-3)))
		for lap in 2:
			for k in n:
				var i := n - 1 - k
				var j := (i + 1) % n
				var ds := line.points[i].distance_to(line.points[j])
				speeds[i] = minf(speeds[i], sqrt(speeds[j] * speeds[j] + 2.0 * float(skill.brake) * ds))

	## Throttle, brake and steering for this moment: [throttle, brake, steer].
	func control(dt: float) -> Array:
		var p := Vector2(car.x, car.y)
		index = line.nearest(p, index)
		var n := line.points.size()
		var u: float = car.forwardSpeed
		# Look further ahead the faster we go.
		var ahead := int((0.3 + 0.12 * absf(u)) / 0.1)
		var target := line.points[(index + ahead) % n]
		var to := target - p
		var heading: float = car.heading
		var alpha := wrapf(atan2(to.y, to.x) - heading, -PI, PI)
		var ld := maxf(0.2, to.length())
		var wheelbase := 0.257
		var delta := atan(2.0 * wheelbase * sin(alpha) / ld)
		phase += dt * 1.7
		var steer := clampf(delta / CarPhysics.MAX_STEER + sin(phase) * float(skill.wobble), -1.0, 1.0)
		# Speed: what the line allows a little ahead (time to react).
		var v_target: float = speeds[(index + int(maxf(2.0, absf(u) * 0.8))) % n]
		var err := v_target - u
		var throttle := clampf(err * 0.9 + 0.15, 0.0, 1.0) if err > 0.0 else 0.0
		var brake := clampf(-err * 0.8, 0.0, 1.0) if err < -0.25 else 0.0
		return [throttle, brake, steer]

	## Back onto the line if the car has been stuck against something.
	func check_stuck(dt: float) -> bool:
		# On its side or roof the marshal (CarPhysics.update_tipped) deals with it.
		if absf(car.forwardSpeed) < 0.25 and car.upright >= CarPhysics.UPRIGHT_LIMIT:
			stuck += dt
		else:
			stuck = 0.0
		if stuck < 1.5:
			return false
		stuck = 0.0
		var n := line.points.size()
		var i := (line.nearest(Vector2(car.x, car.y), index) + 4) % n
		var d := line.points[(i + 1) % n] - line.points[i]
		car = CarPhysics.create_state(line.points[i].x, line.points[i].y, atan2(d.y, d.x))
		index = i
		return true
