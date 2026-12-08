## Computer drivers for single player races. RacingLine finds the way round
## the track once (a route search over the marshal's distance field), then
## pulls it tight inside the lane and shapes it for the quickest lap (wide
## entries, late apexes). Each AiDriver steers along it (the line's bend plus
## corrections for being off it) and brakes for the speed ahead, driving the
## same car physics as the player. Drivers have an ability within their
## level: the best are quicker and make fewer, smaller mistakes.
extends RefCounted

const CarPhysics = preload("res://scripts/car_physics.gd")
const OutdoorTrackGrip = preload("res://scripts/outdoor_track.gd")

const GRID := 0.1 # m, the route search's grid
const MIN_CLEAR := 0.14 # m from a barrier: room for half the car
## The car the line is optimised for: a quick club car (cornering g,
## braking m/s², standing pull m/s², top speed m/s) and how close to a
## barrier the line may go (half the car's width plus a little).
const OPT_GRIP := 2.0
const OPT_BRAKE := 9.0
const OPT_DRIVE := 16.0
const OPT_TOP := 14.9
const OPT_MARGIN := 0.23
## Steering: how much of the line's bend to steer for up front, then per
## metre off the line and per radian of travel across it (at a standstill;
## gentler as the speed rises).
const STEER_FEED := 0.5
const STEER_OFF := 8.0
const STEER_COURSE := 3.5
const WHEELBASE := 0.257
## Cornering (g) past which the car starts to run wide or spin.
const LIMIT_G := 1.92

## How each level drives. Pairs are [the weakest driver, the best]: every
## computer driver gets an ability between the two, so a field has a spread.
## grip: cornering the speed plan uses (g; the car manages about 2.1);
## brake: m/s² the plan brakes at; line_noise: m they wander off the line;
## pace_noise: how much each corner's speed varies; mistake: chance of a
## proper mistake at a corner (in too hot, an apex missed, a lift) and
## mistake_size: how big. On Frome Track 4 (club cars) the levels lap at
## about 12-13 s, 10.5 s and 9-9.5 s; an expert human does 8.7.
## Planned grip (g) on sloping ground, the most (see RacingLine.set_terrain).
const SLOPE_GRIP := 1.3
## m from the line: further than this for a while and the driver is marshalled.
const LOST_DISTANCE := 3.0

const SKILLS := {
	"easy": {"label": "Easy", "grip": [0.8, 0.92], "brake": [3.5, 4.5], "line_noise": [0.09, 0.06],
		"pace_noise": [0.06, 0.045], "mistake": [0.22, 0.14], "mistake_size": [0.3, 0.22]},
	"medium": {"label": "Medium", "grip": [1.2, 1.36], "brake": [5.5, 6.5], "line_noise": [0.055, 0.04],
		"pace_noise": [0.04, 0.03], "mistake": [0.12, 0.07], "mistake_size": [0.22, 0.15]},
	"hard": {"label": "Hard", "grip": [1.66, 1.82], "brake": [8.0, 9.0], "line_noise": [0.035, 0.012],
		"pace_noise": [0.022, 0.008], "mistake": [0.06, 0.015], "mistake_size": [0.1, 0.05]},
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
	## Outdoor tracks: the most grip (g) a driver should count on at each
	## point, lower on banking and hills (set_terrain); empty indoors.
	var grip_cap := PackedFloat32Array()

	## Outdoors: caps the grip the drivers plan for where the ground slopes
	## (the car is lighter over crests and twitchy onto banking).
	func set_terrain(terrain) -> void:
		grip_cap.resize(points.size())
		for i in points.size():
			var p := points[i]
			var steep := 0.0
			for o in [Vector2(0, 0), Vector2(0.4, 0), Vector2(-0.4, 0), Vector2(0, 0.4), Vector2(0, -0.4)]:
				var g: PackedFloat64Array = terrain.ground(p.x + o.x, p.y + o.y, 0.0, 0.0)
				steep = maxf(steep, sqrt(g[2] * g[2] + g[3] * g[3]))
			# Flat asphalt: a little under its limit (the carpet's, scaled).
			var flat: float = LIMIT_G * terrain.grip_at(p.x, p.y) * 0.95
			grip_cap[i] = minf(flat, lerpf(flat, SLOPE_GRIP * OutdoorTrackGrip.ASPHALT_GRIP, clampf(steep / 0.12, 0.0, 1.0)))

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
		_optimise(field)
		_measure()
		ok = points.size() > 20
		return ok

	## Lap time (s) round a closed line of points for a car that corners at
	## grip_g, brakes at BRAKE and pulls like a club car: the speed plan's
	## forward (power) and backward (braking) passes.
	static func lap_time(pts: PackedVector2Array, curv: PackedFloat32Array) -> float:
		var n := pts.size()
		var ds := PackedFloat32Array()
		ds.resize(n)
		var v := PackedFloat32Array()
		v.resize(n)
		for i in n:
			ds[i] = pts[i].distance_to(pts[(i + 1) % n])
			v[i] = minf(OPT_TOP, sqrt(OPT_GRIP * CarPhysics.G / maxf(curv[i], 1e-3)))
		var lim := v.duplicate()
		# Start the passes from the slowest point so one lap closes the loop.
		var slow := 0
		for i in n:
			if lim[i] < lim[slow]:
				slow = i
		for k in n:
			var j := (slow + k) % n
			var i := (j + 1) % n
			var a := OPT_DRIVE * maxf(0.0, 1.0 - v[j] / OPT_TOP)
			v[i] = minf(lim[i], sqrt(v[j] * v[j] + 2.0 * a * ds[j]))
		for k in n:
			var i := (slow - k + n) % n
			var j := (i + 1) % n
			v[i] = minf(v[i], sqrt(v[j] * v[j] + 2.0 * OPT_BRAKE * ds[i]))
		var t := 0.0
		for i in n:
			t += ds[i] / maxf(0.3, v[i])
		return t

	static func curvatures(pts: PackedVector2Array, span: int) -> PackedFloat32Array:
		var n := pts.size()
		var out := PackedFloat32Array()
		out.resize(n)
		for i in n:
			out[i] = _menger(pts[(i - span + n) % n], pts[i], pts[(i + span) % n])
		return out

	static func _menger(a: Vector2, b: Vector2, c: Vector2) -> float:
		var ab := a.distance_to(b)
		var bc := b.distance_to(c)
		var ca := c.distance_to(a)
		var area2 := absf((b - a).cross(c - a))
		return 0.0 if ab * bc * ca < 1e-9 else 2.0 * area2 / (ab * bc * ca)

	## Moves the line sideways, a bump at a time, wherever that makes the lap
	## quicker: wide entries, late apexes and straighter exits, the way a
	## fast driver goes round, rather than the shortest way. Works on a
	## coarse copy (30 cm) and resamples back to 10 cm.
	func _optimise(field) -> void:
		var coarse := PackedVector2Array()
		for i in range(0, points.size(), 3):
			coarse.append(points[i])
		var n := coarse.size()
		if n < 20:
			return
		var curv := curvatures(coarse, 1)
		var best := lap_time(coarse, curv)
		var weights := [1.0, 0.8, 0.45, 0.15]
		var step := 0.06
		for sweep in 40:
			var improved := false
			for c in n:
				var p0 := coarse[(c - 1 + n) % n]
				var p1 := coarse[(c + 1) % n]
				var t := (p1 - p0).normalized()
				var nrm := Vector2(-t.y, t.x)
				for dir in [1.0, -1.0]:
					var trial := coarse.duplicate()
					var clear := true
					for k in range(-3, 4):
						var i := (c + k + n) % n
						var q: Vector2 = trial[i] + nrm * (step * dir * float(weights[absi(k)]))
						if field.at(q.x, q.y) < OPT_MARGIN:
							clear = false
							break
						trial[i] = q
					if not clear:
						continue
					var tc := curv.duplicate()
					for k in range(-4, 5):
						var i := (c + k + n) % n
						tc[i] = _menger(trial[(i - 1 + n) % n], trial[i], trial[(i + 1) % n])
					var lt := lap_time(trial, tc)
					if lt < best - 1e-5:
						best = lt
						coarse = trial
						curv = tc
						improved = true
						break
			if not improved:
				if step < 0.02:
					break
				step *= 0.5
		coarse.append(coarse[0])
		var fine := _resample(coarse, 0.1)
		fine.remove_at(fine.size() - 1)
		# Smooth out the coarse corners for the curvature estimate.
		var m := fine.size()
		for it in 6:
			var next := fine.duplicate()
			for i in m:
				var q := (fine[(i - 1 + m) % m] + fine[i] * 2.0 + fine[(i + 1) % m]) * 0.25
				if field.at(q.x, q.y) >= OPT_MARGIN - 0.02:
					next[i] = q
			fine = next
		points = fine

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
	var ability := 0.5 # 0 the weakest driver at this level, 1 the best
	var car # CarPhysics.State
	var line: RacingLine
	var speeds := PackedFloat32Array()
	var index := -1
	var stuck := 0.0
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
	var line_offset := 0.0 # m to the side of the line it's aiming for (+ as steer)
	# How this driver drives (from the level and their ability).
	var line_noise := 0.0 # m: how far they wander off the line
	var pace_noise := 0.0 # how much each corner's speed varies
	var mistake_rate := 0.0 # chance of a proper mistake at each corner
	var mistake_size := 0.0 # how big those are
	# Corners (where braking starts) and what this driver does at the next.
	var corner_starts := PackedInt32Array()
	var next_corner := 0
	var corner_pace := 1.0 # speed through this corner (1 = the plan)
	var wander := 0.0 # the slow drift off the line
	var miss := 0.0 # a missed apex: m to the side, fading
	var hesitate := 0.0 # s left of a lift
	var rng := RandomNumberGenerator.new()
	var pace_cap := 1.0 # the fastest an ordinary corner gets (speed factor)

	## top_speed: the fastest the car gets on a straight (m/s). driver_ability:
	## 0 to 1, the weakest to the best at this level.
	func _init(racing_line: RacingLine, skill_level: Dictionary, driver_ability := 0.5, top_speed := 12.0) -> void:
		line = racing_line
		skill = skill_level
		ability = clampf(driver_ability, 0.0, 1.0)
		rng.randomize()
		var grip: float = _level("grip")
		pace_cap = sqrt(LIMIT_G / grip)
		var brake: float = _level("brake")
		line_noise = _level("line_noise")
		pace_noise = _level("pace_noise")
		mistake_rate = _level("mistake")
		mistake_size = _level("mistake_size")
		# Speed for every point: corner limit, then braking distance backwards.
		var n := line.points.size()
		var a_lat: float = CarPhysics.G * grip
		speeds.resize(n)
		var capped := line.grip_cap.size() == n
		for i in n:
			var a := minf(a_lat, CarPhysics.G * line.grip_cap[i]) if capped else a_lat
			speeds[i] = minf(top_speed, sqrt(a / maxf(line.curvature[i], 1e-3)))
		for lap in 2:
			for k in n:
				var i := n - 1 - k
				var j := (i + 1) % n
				var ds := line.points[i].distance_to(line.points[j])
				speeds[i] = minf(speeds[i], sqrt(speeds[j] * speeds[j] + 2.0 * brake * ds))
		# Corners: where the plan starts to slow by a useful amount.
		var i := 0
		while i < n:
			if speeds[(i + 1) % n] < speeds[i] - 1e-3 and speeds[i] >= speeds[(i - 1 + n) % n] - 1e-4:
				var lo := speeds[i]
				var k := i
				while speeds[(k + 1) % n] <= speeds[k % n] + 1e-4 and k < i + n:
					k += 1
					lo = minf(lo, speeds[k % n])
				if speeds[i] - lo > 0.5:
					corner_starts.append(i)
				i = maxi(k, i + 1)
			else:
				i += 1

	## A skill value for this driver: levels give [weakest, best] or one value.
	func _level(key: String) -> float:
		var v = skill.get(key, 0.0)
		if v is Array:
			return lerpf(float(v[0]), float(v[1]), ability)
		return float(v)

	## Rolls what this driver does at the corner just reached: a little
	## quicker or slower than the plan, and now and then a proper mistake
	## (too fast in, an apex missed, a lift on the way there).
	func _new_corner() -> void:
		# Ordinary variation stays within what the car can do; only a
		# mistake takes it past.
		corner_pace = minf(1.0 + rng.randfn(0.0, pace_noise), pace_cap)
		if rng.randf() < mistake_rate:
			var size := mistake_size * rng.randf_range(0.5, 1.0)
			match rng.randi() % 3:
				0: # in too hot
					corner_pace += size
				1: # turns in early or late and misses the apex
					miss = size * (1.0 if rng.randf() < 0.5 else -1.0)
				_: # lifts: unsure of the braking point
					hesitate = 0.15 + size * 1.5
					corner_pace -= size * 0.5

	## Throttle, brake and steering for this moment: [throttle, brake, steer].
	func control(dt: float) -> Array:
		var p := Vector2(car.x, car.y)
		var was := index
		index = line.nearest(p, index)
		var n := line.points.size()
		# Reached the next corner?
		if not corner_starts.is_empty():
			if was < 0:
				next_corner = 0
				while next_corner < corner_starts.size() and corner_starts[next_corner] < index:
					next_corner += 1
				next_corner %= corner_starts.size()
			else:
				var c := corner_starts[next_corner]
				if (index - c + n) % n < n / 4 and (was - c + n) % n >= n / 4:
					_new_corner()
					next_corner = (next_corner + 1) % corner_starts.size()
		# The slow wander off the line, and any missed apex fading away.
		wander += -wander / 0.8 * dt + line_noise * sqrt(2.0 / 0.8) * sqrt(dt) * rng.randfn(0.0, 1.0)
		miss = move_toward(miss, 0.0, dt * 0.25)
		line_offset = wander + miss
		var u: float = car.forwardSpeed
		var pts := line.points
		# Where the line goes a moment ahead (the servo and the car take a
		# moment to respond), and how sharply it turns there (signed: + turns
		# towards increasing heading, as + steer does).
		var lead := clampi(int(absf(u) * 0.06 / 0.1), 1, 8)
		var i := (index + lead) % n
		var t_ahead := (pts[(i + 1) % n] - pts[(i - 1 + n) % n]).normalized()
		var bend := (pts[i] - pts[(i - 3 + n) % n]).cross(pts[(i + 3) % n] - pts[i])
		var k: float = line.curvature[i] * (1.0 if bend >= 0.0 else -1.0)
		# How far off the line the car is (+ to the side + steer turns
		# towards), and which way it's travelling compared with the line.
		var t_here := (pts[(index + 1) % n] - pts[(index - 1 + n) % n]).normalized()
		var off := (p - pts[index]).dot(Vector2(-t_here.y, t_here.x)) - line_offset
		var vel := Vector2(car.vx, car.vy)
		var course: float = atan2(vel.y, vel.x) if vel.length() > 0.5 else float(car.heading)
		var course_err := wrapf(course - atan2(t_ahead.y, t_ahead.x), -PI, PI)
		# Steering: the line's bend, plus corrections for being off it and
		# travelling across it (gentler the faster the car goes).
		var au := absf(u)
		var feed := atan(WHEELBASE * k) / CarPhysics.MAX_STEER
		var g_off := STEER_OFF / (1.0 + au * 0.25)
		var g_course := STEER_COURSE / (1.0 + au * 0.15)
		var steer := clampf(STEER_FEED * feed - g_off * off - g_course * course_err, -1.0, 1.0)
		# Speed: what the line allows a little ahead (time to react), at this
		# corner's pace.
		var v_target: float = speeds[(index + int(maxf(2.0, au * 0.8))) % n] * corner_pace
		if hesitate > 0.0:
			hesitate -= dt
			v_target = minf(v_target, au * 0.97)
		var err := v_target - u
		var throttle := clampf(err * 0.9 + 0.15, 0.0, 1.0) if err > 0.0 else 0.0
		var brake := clampf(-err * 0.8, 0.0, 1.0) if err < -0.25 else 0.0
		return [throttle, brake, steer]

	## Back onto the line if the car has been stuck against something.
	func check_stuck(dt: float) -> bool:
		# On its side or roof the marshal (CarPhysics.update_tipped) deals with it.
		# Also when it has ended up well away from the line (off on the grass
		# of an outdoor track): a marshal puts it back.
		var lost := index >= 0 and Vector2(car.x, car.y).distance_to(line.points[index]) > LOST_DISTANCE
		if (absf(car.forwardSpeed) < 0.25 or lost) and car.upright >= CarPhysics.UPRIGHT_LIMIT:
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
