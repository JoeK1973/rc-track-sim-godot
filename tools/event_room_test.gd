## A whole race event through OnlineRace with a host and two guests wired
## together in one process (messages pass through JSON as on the wire):
## setup, seeding, qualifying, break, finals with bump-ups and A legs, and the
## guests' copies of the event matching the host's.
##   godot --path . --headless -s res://tools/event_room_test.gd [-- dump out.json | replay web_host.json]
## dump: also writes what the host sent guest "g1" (the website's
## tools/eventCrossCheck.mjs replays it into a website guest).
## replay: instead replays a website host's messages into a Godot guest.
extends SceneTree

const RoomConnection = preload("res://scripts/online/room_connection.gd")
const OnlineRace = preload("res://scripts/online/online_race.gd")
const RaceEvent = preload("res://scripts/online/race_event.gd")


class FakeConn extends RoomConnection:
	var peers := {} # id -> OnlineRace (host: every guest; guest: the host)
	var sent: Array = [] # what went to "g1"

	func send_control(message: Dictionary, to := "") -> void:
		var wire: Dictionary = JSON.parse_string(JSON.stringify(message))
		for id in peers:
			if to == "" or to == id:
				if id == "g1":
					sent.append(wire.duplicate(true))
				peers[id].connection.control.emit(self_id, wire.duplicate(true))

	func send_state(_packet: PackedByteArray) -> void:
		pass


var failures := 0


func _init() -> void:
	_run.call_deferred()


func check(what: String, ok: bool, detail = "") -> void:
	print(("ok    " if ok else "FAIL  ") + what + ("" if ok else "   " + str(detail)))
	if not ok:
		failures += 1


func _race(id: String, role: String) -> Node:
	var conn := FakeConn.new()
	conn.role = role
	conn.self_id = id
	conn.host_id = "h"
	conn.code = "TEST01"
	root.add_child(conn)
	var r = OnlineRace.new()
	root.add_child(r)
	r.setup(conn, id, "Name " + id, {"name": "Test track"})
	return r


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "replay":
		_replay(args[1])
		return
	var host = _race("h", "host")
	var guests := [_race("g1", "guest"), _race("g2", "guest")]
	for g in guests:
		host.connection.peers[g.self_id] = g
		g.connection.peers["h"] = host
		g.connection.link_opened.emit("h") # sends hello
	await process_frame
	check("host sees 3 players", host.players.size() == 3, host.players.keys())
	var saves := [0]
	host.event_save.connect(func() -> void: saves[0] += 1)
	host.create_event()
	check("guests get the event", guests.all(func(g) -> bool: return g.event != null and g.event.entries.size() == 3))
	host.set_event_config({"rounds": 2, "heatMinutes": 1, "seeding": true, "finalSize": 2, "bumpUps": true, "bumpCount": 1,
		"aLegs": 2, "aCountBest": 1})
	check("guest sees the config", guests[0].event.config.finalSize == 2 and guests[0].event.config.aLegs == 2, guests[0].event.config)
	host.event_start()
	check("seeding first", host.event.stage == "seeding" and guests[1].event.stage == "seeding")
	# Run every race: each driver "finishes" with laps by skill (g2 > g1 > h).
	var skill := {"h": 5, "g1": 6, "g2": 7}
	var everyone := {"h": host, "g1": guests[0], "g2": guests[1]}
	var started := {}
	for r in everyone.values():
		r.race_start.connect(func(slot: int, _at: float, _laps: int, minutes: int) -> void:
			started[r.self_id] = [slot, minutes])
	var guard := 0
	while host.event.stage != "done" and guard < 40:
		guard += 1
		if host.event.stage == "break":
			check("comfort break after qualifying (saved)", saves[0] == 1, saves[0])
			host.event_start_finals()
			continue
		var next = RaceEvent.next_race(host.event)
		started.clear()
		host.start_event_race()
		check("%s: drivers get a grid slot, others watch" % host.race_title,
			everyone.keys().all(func(id) -> bool: return started.has(id) and ((started[id][0] >= 0) == next.drivers.has(id))) and started.values().all(func(s) -> bool: return s[1] == next.minutes),
			[started, next.drivers])
		for id in next.drivers:
			everyone[id].finish(60.0 + 10.0 - skill[id], skill[id])
		check("%s: results everywhere" % RaceEvent.race_title(next), everyone.values().all(func(r) -> bool: return r.phase == "results"),
			everyone.values().map(func(r) -> String: return r.phase))
		host.back_to_lobby()
	check("event done", host.event.stage == "done", host.event.stage)
	check("saved after qualifying and at the end", saves[0] == 2, saves[0])
	var same := guests.all(func(g) -> bool: return JSON.stringify(g.event) == JSON.stringify(host.event))
	check("guests' event matches the host's", same)
	var all := RaceEvent.overall(guests[0].event)
	check("overall: g2, g1, h", all.map(func(r) -> String: return r.id) == ["g2", "g1", "h"], all)
	check("finals: B ran, its winner bumped into A", host.event.finals[0].drivers.size() == 2 and host.event.finals.size() == 2, host.event.finals)
	if args.size() == 2 and args[0] == "dump":
		var f := FileAccess.open(args[1], FileAccess.WRITE)
		f.store_string(JSON.stringify({"messages": host.connection.sent, "event": host.event,
			"overall": RaceEvent.overall(host.event).map(func(r) -> String: return r.id)}))
		f.close()
	print("%d failure%s" % [failures, "" if failures == 1 else "s"])
	quit(1 if failures > 0 else 0)


## A website host's messages into a Godot guest.
func _replay(path: String) -> void:
	var log: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var g = _race("g1", "guest")
	var starts := [0]
	g.race_start.connect(func(_s: int, _a: float, _l: int, _m: int) -> void: starts[0] += 1)
	for m in log.messages:
		g.connection.control.emit("h", m)
	check("Godot guest got the event", g.event != null and g.event.stage == "done")
	var want: Dictionary = log.event
	OnlineRace._numbers(want)
	check("Godot guest's event matches the website host's", JSON.stringify(g.event) == JSON.stringify(want),
		[JSON.stringify(g.event).left(300), JSON.stringify(want).left(300)])
	check("Godot guest was started for every race", starts[0] == g.event.races.size(), starts[0])
	check("overall from the game's rules: g2, g1, h", RaceEvent.overall(g.event).map(func(r) -> String: return r.id) == ["g2", "g1", "h"])
	print("%d failure%s" % [failures, "" if failures == 1 else "s"])
	quit(1 if failures > 0 else 0)
