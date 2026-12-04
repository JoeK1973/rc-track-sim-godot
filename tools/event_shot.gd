## Screenshots of the race event page: setup, then mid-event tables.
##   godot --path . --resolution 1600x900 -s res://tools/event_shot.gd -- setup.png running.png
extends SceneTree

const RoomConnection = preload("res://scripts/online/room_connection.gd")
const RaceEvent = preload("res://scripts/online/race_event.gd")


class FakeConn extends RoomConnection:
	func send_control(_message: Dictionary, _to := "") -> void:
		pass

	func send_state(_packet: PackedByteArray) -> void:
		pass


func _init() -> void:
	_run.call_deferred()


func _frames(n := 10) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(20)
	var conn := FakeConn.new()
	conn.role = "host"
	conn.self_id = "h"
	conn.host_id = "h"
	conn.code = "ABC123"
	root.add_child(conn)
	main.client.uid = "h" if main.client.uid == "" else main.client.uid
	main._enter_room(conn, "Joe", main.tracks[0])
	var online = main.online
	online.self_id = "h"
	online.players = {}
	var names := ["Joe", "Sam", "Alex", "Priya", "Tom", "Mia", "Ravi", "Lena"]
	for i in names.size():
		var id: String = "h" if i == 0 else "p%d" % i
		online.players[id] = {"id": id, "name": names[i], "livery": "blaze", "index": i}
	online.create_event({"bumpUps": true, "aLegs": 3, "aCountBest": 2})
	main._set_menu(true, "home")
	main.menu._on_multi_request("event", null)
	await _frames()
	root.get_viewport().get_texture().get_image().save_png(args[0])
	# Play qualifying and the B final.
	var rng := RandomNumberGenerator.new()
	RaceEvent.start(online.event, rng)
	while online.event.stage != "finals" or RaceEvent.next_race(online.event).letter != "A":
		if online.event.stage == "break":
			RaceEvent.start_finals(online.event)
			continue
		var race: Dictionary = RaceEvent.next_race(online.event)
		RaceEvent.record(online.event, race.drivers.map(func(id: String) -> Dictionary:
			return {"id": id, "laps": 12 + names.find(online.players[id].name) % 3, "time": 300.0 + rng.randf() * 15.0}))
	online.changed.emit()
	await _frames()
	root.get_viewport().get_texture().get_image().save_png(args[1])
	quit()
