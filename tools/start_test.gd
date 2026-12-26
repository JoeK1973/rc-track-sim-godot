## Cars wait on the ground for the start, on every outdoor track: yours in
## practice and on the grid, and the computer's.
##   godot --headless --xr-mode off --path . --script res://tools/start_test.gd -- --desktop --no-update
## And each track's grid and start line are where they should be. With
## --race=<track folder> (and Godot's --fixed-fps 60, before the --, to hurry it
## along) it runs a 2-lap race there instead, to check that laps count (club cars;
## --car-class=mtc and so on for another class).
## With --reverse as well, the other way round, as a layout (tracks with loose barriers).
## (Runs the game itself: give config/name a test name first.)
extends SceneTree

const CarPhysics = preload("res://scripts/car_physics.gd")
const StartSpots = preload("res://scripts/start_spots.gd")
const StartMarks = preload("res://scripts/start_marks.gd")
const OutdoorLayout = preload("res://scripts/outdoor_layout.gd")
## Grid places, whether they're past the timing line (or how many of them are), and how far before it
## (m, along the lane) practice and heats start.
const STARTS := {
	"ashby": [10, true, 0.0], "cmcc": [10, false, 0.0], "crystal_palace": [11, true, 10.0],
	"snetterton": [11, false, 10.2], "tibshelf": [10, true, 0.0], "cotswold": [12, true, 28.9],
	"aldershot": [9, true, 42.15],
	"mendip": [10, true, 1.6],
	"wlrc": [10, false, 9.15],
	"adur": [10, true, 0.0],
	"stafford": [10, 7, 13.95],
	"eastbourne": [10, false, 3.47],
	"ulster": [8, false, 0.0],
	"bedworth": [10, false, 3.43],
	"carlisle": [10, true, 0.0],
	"craigavon": [10, false, 0.0],
	"brookland": [10, true, 0.0],
}

var failed := 0


class Hill:
	const SLOPE := Vector2(0.12, -0.07)
	func height_at(x: float, y: float) -> float:
		return SLOPE.x * x + SLOPE.y * y


func _check(ok: bool, what: String) -> void:
	print(("ok    " if ok else "FAIL  ") + what)
	if not ok:
		failed += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await process_frame
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--race="):
			await _race(main, arg.get_slice("=", 1))
			await _finish(main)
			return
	for track: Dictionary in main.outdoor_tracks:
		for mode: String in ["open", "race"]:
			main._start_session({"track": track, "mode": mode, "minutes": 5, "speed_class": "club", "ai": 3, "skill": "medium", "race_laps": 3})
			for i in 3:
				await process_frame
			var worst := 0.0
			var cars: Array = [[main.car, main.car_visual]]
			for d in main.ai_cars:
				cars.append([d.car, d.visual])
			for c in cars:
				worst = maxf(worst, absf(c[1].position.y - main._ground_height(c[0].x, c[0].y)))
			_check(main.session_state == "countdown" and cars.size() == (4 if mode == "race" else 1) and worst < 0.02,
				"%s, %s: %d waiting, at most %.1f cm off the ground" % [track.name, mode, cars.size(), worst * 100.0])
			if mode == "race":
				_check_starts(main, str(track.outdoor).get_base_dir().get_file())
			# Let go, it stays down.
			if mode == "open":
				var was: Vector3 = CarPhysics.view_origin(main.car)
				var stood: Quaternion = CarPhysics.view_quat(main.car)
				var began: float = main.sim_time
				main.countdown = 0.0
				var moved := 0.0
				var tipped := 0.0
				for i in 60:
					await process_frame
					moved = maxf(moved, absf(CarPhysics.view_origin(main.car).y - was.y))
					tipped = maxf(tipped, rad_to_deg(CarPhysics.view_quat(main.car).angle_to(stood)))
				_check(main.sim_time > began + 0.3 and moved < 0.004 and tipped < 0.6, "let go, it stays as it was (%.1f mm, %.2f°)" % [moved * 1000.0, tipped])
	# On a hill, whichever way it faces, the physics leaves it as it was stood.
	var hill := Hill.new()
	var s = main.derived
	for facing in [0.0, 1.0, 2.5, -1.6]:
		var c := CarPhysics.create_state(0.3, -0.2, facing)
		CarPhysics.find_ground(c, hill)
		CarPhysics.place(c, s)
		var up := CarPhysics.view_quat(c) * Vector3.UP
		var off := rad_to_deg(up.angle_to(Vector3(-Hill.SLOPE.x, 1.0, -Hill.SLOPE.y).normalized()))
		_check(off < 0.1, "facing %.1f on a hill, it stands at the hill's slope (%.2f° out)" % [facing, off])
	await _finish(main)


func _finish(main) -> void:
	print("FAILED %d" % failed if failed else "all passed")
	main._quit()
	await create_timer(3.0).timeout
	quit(1 if failed else 0)


func _check_starts(main, name: String) -> void:
	var want: Array = STARTS[name]
	var b = main.built
	_check(b.grid_marks.size() == want[0], "%s: %d grid places" % [name, b.grid_marks.size()])
	var grid: Dictionary = main._start_spots(want[0], false)
	if want[1] is int: # (the grid's painted across the line)
		var over := range(want[0]).map(func(i: int) -> bool: return i < want[1])
		_check(grid.ahead == over, "the first %d are past the timing line, the rest before it" % want[1])
	else:
		_check(grid.ahead.all(func(v) -> bool: return v == want[1]), "they're %s the timing line" % ("past" if want[1] else "before"))
	if name == "ashby": # (one a row, on alternate sides, pole on the inside)
		var zigzag := true
		for i in range(1, grid.poses.size()):
			var gap: float = grid.poses[i - 1].y - grid.poses[i].y
			var out: float = grid.poses[i].x - grid.poses[i - 1].x
			zigzag = zigzag and absf(gap - 2.467) < 0.05 and (out > 2.5 if i % 2 == 1 else out < -2.5)
		_check(zigzag and StartMarks.marks(name).size() == 20, "staggered, one to a row, with all 20 marks painted")
	var line = main.ai_line
	main.ai_line = null # (as in an online room)
	_check(main._start_spots(want[0], false).ahead == grid.ahead, "online too")
	main.ai_line = line
	var queue: Array = StartSpots.queue_poses(main.field, b, 10)
	var clear := INF
	var apart := INF
	for list: Array in [grid.poses, queue]:
		for i in list.size():
			var p := Vector2(list[i].x, list[i].y)
			clear = minf(clear, main.field.at(p.x, p.y))
			for j in i:
				apart = minf(apart, p.distance_to(Vector2(list[j].x, list[j].y)))
	_check(clear > 0.2 and apart > 0.2, "everyone's on the track (%.2f m from its edge) with room (%.2f m apart)" % [clear, apart])
	var front := Vector2(queue[1].x, queue[1].y)
	var start := Vector2(b.start_x, b.start_y)
	_check(absf(b.release_back - want[2]) < 0.01 and front.distance_to(start) < 1.5, "practice starts where heats do (%.2f m apart)" % front.distance_to(start))
	for m in StartMarks.marks(name):
		if main.outdoor.terrain._code(m[0], m[1]) != 1:
			_check(false, "%s: a mark is off the asphalt at %.1f, %.1f" % [name, m[0], m[1]])


func _race(main, name: String) -> void:
	var track: Dictionary = main.outdoor_tracks.filter(func(t): return str(t.outdoor).get_base_dir().get_file() == name.get_slice(":", 0) and (not name.contains(":") or str(t.name).ends_with(name.get_slice(":", 1))))[0] # ("mendip:Standard" for a club's other layout)
	var cls := "club"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--car-class="):
			cls = arg.get_slice("=", 1)
	if OS.get_cmdline_user_args().has("--reverse"):
		var laid: Array = track.layout.barriers if track.has("layout") else OutdoorLayout.standard(name)
		track = OutdoorLayout.entry(track, OutdoorLayout.clean({"track": name.get_slice(":", 0), "name": "Turned", "barriers": laid, "reverse": true}))
	main._start_session({"track": track, "mode": "race", "minutes": 5, "speed_class": cls, "ai": 5, "skill": "medium", "race_laps": 2})
	main.countdown = 0.0
	var parked := OS.get_cmdline_user_args().has("--parked") # (yours stays on the grid, in the way)
	var places := {}
	var held := {}
	var dropped := 0
	var back := {}
	var began: float = main.sim_time
	while main.sim_time - began < 150.0 and not main.ai_cars.all(func(d) -> bool: return d.finished):
		await process_frame
		if not parked: # (yours isn't being driven: out of everyone's way)
			main.car.x = 0.3
			main.car.y = 0.3
		for d in main.ai_cars:
			if absf(d.car.forwardSpeed) < 0.3 and main.sim_time - began > 5.0:
				held[main.ai_cars.find(d)] = "%.1f,%.1f at %.0f s" % [d.car.x, d.car.y, main.sim_time - began]
			if d.finished:
				continue
			var at: float = main._progress(d.car, d.laps, d.lap_start != null, d.index)
			# (for more than a moment: at the line the two can be a tick apart)
			if at < places.get(d, at) - 0.2:
				back[d] = back.get(d, 0) + 1
				dropped = maxi(dropped, back[d])
				continue
			back[d] = 0
			places[d] = at
	print("%s: %s" % [name, main.ai_cars.map(func(d) -> String: return "%d laps in %.1f s, best %.2f" % [d.laps, d.last_cross, d.best_lap if d.best_lap != null else 0.0])])
	if not held.is_empty():
		print("  came to a stop: ", held)
	_check(main.ai_cars.all(func(d) -> bool: return d.finished and d.laps >= 1), "%s: everyone finishes" % name)
	_check(main.ai_cars.any(func(d) -> bool: return d.laps == 2), "the winner does both laps")
	_check(dropped < 30, "nobody loses a lap on the way (%d frames at most)" % dropped)
