## Renders other drivers' cars without a network: fakes a hosted room with two
## remote players whose state packets put them beside our car, then saves a
## screenshot.
##   godot --path . -s res://tools/remote_car_shot.gd -- out.png [lobby]
## With "lobby", shows the room page of the menu instead.
extends SceneTree

const RoomConnection = preload("res://scripts/online/room_connection.gd")
const OnlineRace = preload("res://scripts/online/online_race.gd")


func _init() -> void:
	_run.call_deferred()


func _packet(index: int, livery: int, x: float, y: float, heading: float) -> PackedByteArray:
	var p := PackedByteArray([index, livery, 0, 0])
	p.append_array(PackedFloat32Array([x, y, heading, 0, 0, 0, 0.2, 0, 1, 12.0, -1]).to_byte_array())
	return p


func _run() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "remote.png"
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 30:
		await process_frame
	main._start_session({"track": main.tracks[0], "mode": "open", "minutes": 5, "speed_class": "club"}, false)
	var conn := RoomConnection.new()
	conn.role = "host"
	conn.code = "TEST42"
	conn.self_id = "me"
	conn.host_id = "me"
	main.add_child(conn)
	var race := OnlineRace.new()
	main.add_child(race)
	race.setup(conn, "me", "You", main._room_track(main.tracks[0]))
	race.players["a"] = {"id": "a", "name": "Sunny", "livery": "sunburst", "index": conn.assign_index("a")}
	race.players["b"] = {"id": "b", "name": "Silver Sam", "livery": "silver", "index": conn.assign_index("b")}
	main.online = race
	main.session_mode = "online"
	main.camera_mode = "chase"
	main.cam_initialised = false
	var c = main.car
	var fx := cos(c.heading)
	var fy := sin(c.heading)
	var nx := -fy
	var ny := fx
	# One alongside, one just ahead in our path.
	var a := [c.x + nx * 0.28 + fx * 0.15, c.y + ny * 0.28 + fy * 0.15]
	var b := [c.x + fx * 0.9, c.y + fy * 0.9]
	for i in 120:
		race._on_state("a", _packet(1, 4, a[0], a[1], c.heading))
		race._on_state("b", _packet(2, 2, b[0], b[1], c.heading + 0.4))
		await process_frame
	if OS.get_cmdline_user_args().has("lobby"):
		race.link_info["c"] = {"name": "Late Larry", "status": "connecting"}
		main.menu.set_online(race)
		main._set_menu(true, "home")
		main.menu.go("multi")
		for i in 10:
			await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(out)
	print("remotes drawn: ", main.remotes.size(), "  dynamic colliders: ", main.colliders._dynamic.size())
	quit()
