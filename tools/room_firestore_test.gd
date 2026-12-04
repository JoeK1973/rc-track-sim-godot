## Firestore side of online rooms, with the signed-in account (user://account.json):
## host a room, read it back, list its peers, try to join it as the host
## (must be refused), then leave (deletes the room).
##   godot --path . --headless -s res://tools/room_firestore_test.gd
extends SceneTree

const FirebaseClient = preload("res://scripts/firebase_client.gd")
const RoomConnection = preload("res://scripts/online/room_connection.gd")
const TrackLoader = preload("res://scripts/track_loader.gd")


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var client := FirebaseClient.new()
	root.add_child(client)
	await process_frame
	if not client.is_signed_in():
		print("FAIL: not signed in")
		quit(1)
		return
	var track = TrackLoader.load_file("res://tracks/sample.json")[0]
	var room_track := {"name": track.name, "trackLength": track.trackLength, "trackWidth": track.trackWidth,
		"rostrum": track.rostrum, "directionArrow": track.directionArrow,
		"pieces": track.pieces.map(func(p) -> Dictionary: return {"type": p.type, "length": p.length, "x": p.x, "y": p.y, "rotation": p.rotation})}
	var host := RoomConnection.new()
	root.add_child(host)
	var err := await host.host(client, "Test host", room_track)
	print("host: '%s' code %s" % [err, host.code])
	if err != "":
		quit(1)
		return
	var doc: Dictionary = await client.firestore_get("rooms/" + host.code)
	var d: Dictionary = doc.data if doc.data is Dictionary else {}
	var expires_in := (client.timestamp_ms(d.get("expiresAt")) - int(Time.get_unix_time_from_system() * 1000.0)) / 3600000.0
	print("read back: code %d, hostUid ok %s, expires in %.2f h, pieces %d, track readable %s" % [doc.code,
		d.get("hostUid") == client.uid, expires_in, d.get("track", {}).get("pieces", []).size(),
		TrackLoader.normalise(d.get("track", {})) != null])
	var peers: Dictionary = await client.firestore_list("rooms/%s/peers" % host.code)
	print("peers list: code %d, %d docs" % [peers.code, peers.docs.size()])
	var guest := RoomConnection.new()
	root.add_child(guest)
	var join_err := await guest.join(client, host.code, "Same account")
	print("join as host: ", join_err)
	await host.leave()
	var gone: Dictionary = await client.firestore_get("rooms/" + host.code)
	print("after leave: code %d" % gone.code)
	quit(0)
