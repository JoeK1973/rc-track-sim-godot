## Physics regression check against the web sim's TypeScript.
##   godot --headless --path . --script res://tools/physics_check.gd -- [track.json]
## Prints the same lines as tools/physics_check_ts.mjs; diff the two outputs.
extends SceneTree

const TrackGeometry = preload("res://scripts/track_geometry.gd")
const TrackColliders = preload("res://scripts/track_colliders.gd")
const CarPhysics = preload("res://scripts/car_physics.gd")
const CarSetup = preload("res://scripts/car_setup.gd")
const LaneLine = preload("res://scripts/lane_line.gd")
const TrackLoader = preload("res://scripts/track_loader.gd")


func _fmt(row: Array) -> String:
	var parts: PackedStringArray = []
	for v in row:
		parts.append(String.num(float(v), 14) if (v is float or v is int) else str(v))
	return " ".join(parts)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var path: String = args[0] if args.size() > 0 else "res://tracks/sample.json"
	var t: Dictionary = TrackLoader.load_file(path)[0]
	var started := Time.get_ticks_usec()
	var built := TrackGeometry.build_track(t.pieces, t.trackLength, t.trackWidth, t.directionArrow)
	print(_fmt(["start", built.start_x, built.start_y, built.start_heading]))
	print(_fmt(["line", built.line_ax, built.line_ay, built.line_bx, built.line_by]))
	var colliders := TrackColliders.new(built.segments, built.circles, built.bumps())
	var derived := CarSetup.derive(CarSetup.default_setup())
	var car := CarPhysics.create_state(built.start_x, built.start_y, built.start_heading)
	var dt := 1.0 / 500.0
	var t0 := Time.get_ticks_usec()
	for i in range(1, 6001):
		var s := i * dt
		var throttle := 1.0 if s < 4 else (0.0 if s < 5 else 0.7)
		var brake := 0.6 if (s >= 4 and s < 5) else 0.0
		var steer := sin(s * 1.3) * (1.0 if s > 1.5 else 0.2)
		CarPhysics.step_car(car, throttle, brake, steer, "club", dt, colliders, derived)
		if i % 500 == 0:
			print(_fmt(["step", i, car.x, car.y, car.heading, car.vx, car.vy, car.yawRate, car.roll, car.pitch]))
	var car2 := CarPhysics.create_state(1.2, 5.25, 0.0)
	for i in range(1, 8001):
		var s := i * dt
		var brake2 := 0.4 if fmod(s, 3.0) < 0.3 else 0.0
		CarPhysics.step_car(car2, 0.45 + 0.2 * sin(s * 0.7), brake2, 0.3 * sin(s * 0.9), "beginner", dt, colliders, derived)
		if i % 800 == 0:
			print(_fmt(["step2", i, car2.x, car2.y, car2.heading, car2.vx, car2.vy, car2.yawRate, car2.roll, car2.pitch, car2.steer, car2.throttle]))
	var t1 := Time.get_ticks_usec()
	var field := LaneLine.new()
	field.build(built.segments, built.circles, t.trackLength, t.trackWidth)
	var t2 := Time.get_ticks_usec()
	for p in [[3.0, 3.0, 0.4], [6.0, 5.3, 2.0], [10.5, 4.0, -1.0], [car.x, car.y, car.heading]]:
		var m := field.marshal_pose(p[0], p[1], p[2], null)
		print(_fmt(["marshal", m.x, m.y, m.heading, field.at(p[0], p[1])]))
	printerr("timing: build %.1f ms, 14000 steps %.1f ms (%.1f us/step), distance field %.1f ms" % [
		(t0 - started) / 1000.0, (t1 - t0) / 1000.0, (t1 - t0) / 14000.0, (t2 - t1) / 1000.0])
	quit()
