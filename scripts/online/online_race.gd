## An online race in a private room: a port of the website's
## components/drive/onlineRace.ts (same messages and packets).
## Who's in the room, everyone's car (smoothed from their state packets), the
## shared race clock, and the lobby -> countdown -> racing -> results flow.
##
## Races are a number of laps, or timed ("minutes": when the time is up each
## driver finishes the lap they're on; the result is laps plus time). A race
## can be for some of the room only ("drivers"); the others watch. On top of
## that the host can run a race event (heats, qualifying, finals: see
## race_event.gd), sent to everyone as {"t": "event"}.
extends Node

const RoomConnection = preload("res://scripts/online/room_connection.gd")
const RaceEvent = preload("res://scripts/online/race_event.gd")

## A race is starting: grid slot (-1: you're watching), local start time
## (RoomConnection.now_ms()), laps (0 for a timed race), minutes (0 for laps).
signal race_start(slot: int, start_at_local: float, laps: int, minutes: int)
signal lobby
## Something on the page changed (players, phase, standings, links, message).
signal changed
## Host: the event reached a point worth saving (after qualifying, at the end).
signal event_save

const LIVERY_IDS := ["blaze", "venom", "silver", "scarlet", "sunburst"]
const SEND_INTERVAL_MS := 1000.0 / 30.0
## Remote cars are drawn this far in the past, so there's a packet either side.
const INTERPOLATION_DELAY_MS := 100.0
const COUNTDOWN_MS := 4000.0
## After the first car finishes, the others have this long.
const FINISH_WINDOW_MS := 45000.0
## A timed race: once the time is up, drivers have this long to finish their lap.
const TIMED_FINISH_WINDOW_MS := 40000.0
## Rolling starts: the gap between cars leaving the queue, and time allowed
## for the last one to reach the line.
const RELEASE_MS := 1000.0
const ROLL_IN_MS := 15000.0
const PACKET_FLOATS := 14
const LAP_OPTIONS := [3, 5, 10, 15, 20]

var connection: RoomConnection
var self_id := ""
var self_name := ""
var livery := "blaze"
var track: Dictionary = {}

var players := {} # id -> {id, name, livery, index}
var phase := "lobby" # lobby, countdown, racing, results
var laps := 5
var standings: Array = [] # [{id, name, laps, finished, time, self}]
var message := ""
var connected := false
var link_info := {} # id -> {name, status}
var minutes := 0 # the race's length when timed (0: a number of laps)
var drivers: Array = [] # who's racing (empty: everyone)
var race_title := ""
var event = null # the race event (race_event.gd), or null
var break_ends_at := 0.0 # local time the event's comfort break ends (0: none)
var event_race := false # the current race is the event's next race
## The current race starts as qualifying does: cars leave a queue one a
## second (in grid order) and each car's run is timed from its own first
## crossing. Otherwise a grid start, timed from the start signal.
var rolling := false
var grid_size := 0 # cars in the current race

var _samples := {} # id -> Array of samples
var _last_sent := -1.0e9
var _clock_offset := 0.0 # host clock minus ours (ms)
var _best_rtt := INF
var _last_ping := -1.0e9
var _start_at_host := 0.0
var _finish_times := {}
var _finish_laps := {} # timed races: laps at the finish
var _results: Array = [] # timed races: [{id, laps, time}] from the host
var _rng := RandomNumberGenerator.new()
var _first_finish_at := 0.0
var _self_race := {"laps": 0, "lastCross": -1.0}
var _standings_key := ""


func setup(conn: RoomConnection, my_id: String, my_name: String, room_track: Dictionary) -> void:
	connection = conn
	self_id = my_id
	self_name = my_name
	track = room_track
	connected = conn.role == "host"
	conn.link_opened.connect(_on_open)
	conn.link_closed.connect(_on_close)
	conn.control.connect(_on_control)
	conn.state.connect(_on_state)
	conn.error.connect(func(m: String) -> void:
		message = m
		changed.emit())
	conn.status.connect(_on_status)
	if conn.role == "host":
		players[self_id] = {"id": self_id, "name": self_name, "livery": livery, "index": conn.assign_index(self_id)}
		_publish_roster()


func is_host() -> bool:
	return connection != null and connection.role == "host"


func sorted_players() -> Array:
	var list := players.values()
	list.sort_custom(func(a, b) -> bool: return int(a.index) < int(b.index))
	return list


func set_laps(n: int) -> void:
	if is_host():
		laps = n
		_publish_roster()


# --- connection events ---------------------------------------------------------------

func _on_open(_peer_id: String) -> void:
	if not is_host():
		connected = true
		message = ""
		connection.send_control({"t": "hello", "name": self_name, "livery": livery})
		_ping()
		changed.emit()


func _on_close(peer_id: String) -> void:
	if not is_host():
		connected = false
		message = "The host has left the room."
		changed.emit()
		return
	players.erase(peer_id)
	_samples.erase(peer_id)
	_publish_roster()
	if event != null:
		if event.stage == "setup":
			_sync_entries()
		elif not (phase in ["countdown", "racing"] and event_race):
			RaceEvent.remove_driver(event, peer_id)
		_publish_event()
	if phase == "racing" and (not _finish_times.is_empty() or minutes > 0):
		if _racers().all(func(pid) -> bool: return _finish_times.has(pid)):
			_publish_results()


func _on_status(peer_id: String, status: String, peer_name: String) -> void:
	link_info[peer_id] = {"name": peer_name, "status": status}
	if status == "connected" and message.begins_with("Couldn't"):
		message = ""
	changed.emit()


func _on_control(from_id: String, msg: Dictionary) -> void:
	var host := is_host()
	match str(msg.get("t", "")):
		"hello":
			if not host:
				return
			var lv := str(msg.get("livery", "blaze"))
			players[from_id] = {"id": from_id, "name": str(msg.get("name", "Driver")).substr(0, 24),
				"livery": lv if lv in LIVERY_IDS else "blaze", "index": connection.assign_index(from_id)}
			_publish_roster()
			if event != null:
				_sync_entries()
				_publish_event()
		"roster":
			if host:
				return
			players.clear()
			var entries: Array = []
			for p in msg.get("players", []):
				if p is Dictionary:
					var entry := {"id": str(p.get("id", "")), "name": str(p.get("name", "Driver")),
						"livery": str(p.get("livery", "blaze")), "index": int(p.get("index", 0))}
					players[entry.id] = entry
					entries.append(entry)
			connection.set_indices(entries)
			var n := int(msg.get("laps", 0))
			if n > 0:
				laps = n
			changed.emit()
		"ping":
			if host:
				connection.send_control({"t": "pong", "t0": msg.get("t0"), "host": RoomConnection.now_ms()}, from_id)
		"pong":
			var now := RoomConnection.now_ms()
			var t0 := float(msg.get("t0", 0.0))
			var rtt := now - t0
			if rtt < _best_rtt * 1.2 or now - _last_ping > 10000.0:
				_best_rtt = minf(_best_rtt, rtt)
				_clock_offset = float(msg.get("host", 0.0)) - (t0 + rtt / 2.0)
		"start":
			if host:
				return
			var grid: Array = msg.get("grid", []) if msg.get("grid") is Array else []
			var who: Array = msg.get("drivers") if msg.get("drivers") is Array else []
			_begin_race(float(msg.get("startAt", 0.0)), int(msg.get("laps", 5)), grid,
				int(msg.get("minutes", 0)) if msg.get("minutes") is float or msg.get("minutes") is int else 0,
				who.map(func(x) -> String: return str(x)), str(msg.get("title", "")), msg.get("rolling") == true)
		"finish":
			if host:
				_record_finish(from_id, float(msg.get("time", NAN)), int(msg.get("laps", -1)) if msg.has("laps") else -1)
		"results":
			if host:
				return
			var times = msg.get("times", {})
			if times is Dictionary:
				for id in times:
					_finish_times[str(id)] = float(times[id])
			_results = []
			if msg.get("results") is Array:
				for r in msg.results:
					if r is Dictionary:
						_results.append({"id": str(r.get("id", "")), "laps": int(r.get("laps", 0)), "time": float(r.get("time", 0.0))})
			phase = "results"
			standings = _compute_standings()
			changed.emit()
		"lobby":
			if not host:
				_to_lobby()
		"event":
			if host:
				return
			event = msg.get("event") if msg.get("event") is Dictionary else null
			if event != null:
				_numbers(event)
			var left = msg.get("breakLeft")
			break_ends_at = RoomConnection.now_ms() + float(left) if (left is float or left is int) and float(left) > 0.0 else 0.0
			changed.emit()


func _on_state(from_id: String, packet: PackedByteArray) -> void:
	if packet.size() < 4 + PACKET_FLOATS * 4:
		return
	var f := packet.slice(4, 4 + PACKET_FLOATS * 4).to_float32_array()
	var s := {"at": RoomConnection.now_ms(), "x": f[0], "y": f[1], "heading": f[2], "vx": f[3], "vy": f[4],
		"yawRate": f[5], "steer": f[6], "wheelSpin": f[7], "laps": f[8], "lastCross": f[9], "finishTime": f[10],
		"z": f[11], "roll": f[12], "pitch": f[13]}
	for v in f:
		if not is_finite(v):
			return
	var player = players.get(from_id)
	var li := int(packet[1])
	if player != null and li < LIVERY_IDS.size():
		player.livery = LIVERY_IDS[li]
	var list: Array = _samples.get(from_id, [])
	list.append(s)
	while list.size() > 12:
		list.pop_front()
	_samples[from_id] = list


# --- host actions ---------------------------------------------------------------------

func _publish_roster() -> void:
	connection.send_control({"t": "roster", "players": players.values(), "laps": laps})
	changed.emit()


func start_race() -> void:
	if not is_host():
		return
	var grid := sorted_players().map(func(p) -> String: return p.id)
	var start_at := RoomConnection.now_ms() + COUNTDOWN_MS
	event_race = false
	connection.send_control({"t": "start", "startAt": start_at, "laps": laps, "grid": grid})
	_begin_race(start_at, laps, grid)


## Host: runs the event's next race (its drivers race, the rest watch).
func start_event_race() -> void:
	if not is_host() or event == null or phase in ["countdown", "racing"]:
		return
	var next = RaceEvent.next_race(event)
	if next == null:
		return
	var grid: Array = next.drivers.filter(func(id) -> bool: return players.has(id))
	if grid.is_empty():
		# Nobody in this race is still here: it counts as run.
		RaceEvent.record(event, [])
		_after_event_race()
		return
	var start_at := RoomConnection.now_ms() + COUNTDOWN_MS
	var title := RaceEvent.race_title(next)
	event_race = true
	# Seeding and qualifying are run as at a club meeting: one car at a time.
	var roll: bool = next.kind in ["seed", "qual"]
	connection.send_control({"t": "start", "startAt": start_at, "laps": 0, "grid": grid, "drivers": grid,
		"minutes": int(next.minutes), "title": title, "rolling": roll})
	_begin_race(start_at, 0, grid, int(next.minutes), grid, title, roll)


func back_to_lobby() -> void:
	if not is_host():
		return
	connection.send_control({"t": "lobby"})
	_to_lobby()


func _to_lobby() -> void:
	_finish_times.clear()
	_finish_laps.clear()
	_results = []
	minutes = 0
	drivers = []
	race_title = ""
	rolling = false
	_first_finish_at = 0.0
	phase = "lobby"
	standings = []
	changed.emit()
	lobby.emit()


func _begin_race(start_at_host: float, race_laps: int, grid: Array, race_minutes := 0, who: Array = [], title := "", roll := false) -> void:
	_start_at_host = start_at_host
	rolling = roll and race_minutes > 0
	grid_size = grid.size()
	_finish_times.clear()
	_finish_laps.clear()
	_results = []
	_first_finish_at = 0.0
	minutes = race_minutes
	drivers = who
	race_title = title
	var slot := grid.find(self_id)
	if slot < 0 and drivers.is_empty():
		slot = 0
	if race_laps > 0:
		laps = race_laps
	phase = "countdown"
	standings = []
	changed.emit()
	race_start.emit(slot, start_at_host - _clock_offset, race_laps, race_minutes)


## Is this player in the current race (not watching)?
func is_racing(id: String) -> bool:
	return drivers.is_empty() or drivers.has(id)


## Who's racing and still in the room.
func _racers() -> Array:
	return players.keys().filter(func(pid) -> bool: return is_racing(pid))


func _record_finish(id: String, time: float, lap_count := -1) -> void:
	if not is_finite(time) or _finish_times.has(id) or not is_racing(id):
		return
	_finish_times[id] = time
	if lap_count >= 0:
		_finish_laps[id] = lap_count
	if _first_finish_at == 0.0:
		_first_finish_at = RoomConnection.now_ms()
	if is_host() and _racers().all(func(pid) -> bool: return _finish_times.has(pid)):
		_publish_results()


func _publish_results() -> void:
	if phase == "results":
		return
	var msg := {"t": "results", "times": _finish_times.duplicate()}
	if minutes > 0:
		_results = _timed_results()
		msg["results"] = _results
	if race_title != "":
		msg["title"] = race_title
	connection.send_control(msg)
	phase = "results"
	standings = _compute_standings()
	if event_race and event != null:
		event_race = false
		RaceEvent.record(event, _results)
		_after_event_race()
	changed.emit()


## Laps plus time for everyone in a timed race: their finish, or (if they
## didn't finish) the last line crossing their car reported.
func _timed_results() -> Array:
	var out: Array = []
	for id in drivers if not drivers.is_empty() else players.keys():
		if _finish_times.has(id):
			out.append({"id": id, "laps": int(_finish_laps.get(id, 0)), "time": float(_finish_times[id])})
			continue
		var lap_count := 0
		var cross := 0.0
		if id == self_id:
			lap_count = int(_self_race.laps)
			cross = float(_self_race.lastCross)
		else:
			var list: Array = _samples.get(id, [])
			if not list.is_empty():
				lap_count = int(list[list.size() - 1].laps)
				cross = float(list[list.size() - 1].lastCross)
		if lap_count <= 0 or cross < 0.0:
			lap_count = 0
			cross = 0.0
		out.append({"id": id, "laps": lap_count, "time": snappedf(cross, 0.001)})
	out.sort_custom(RaceEvent._better)
	return out



# --- the local car ---------------------------------------------------------------------

func mark_racing() -> void:
	if phase == "countdown":
		phase = "racing"
		changed.emit()


## This player crossed the line for the last lap (race time in seconds; and,
## in a timed race, the laps done).
func finish(time: float, lap_count := -1) -> void:
	if _finish_times.has(self_id):
		return
	if is_host():
		_record_finish(self_id, time, lap_count)
	else:
		_finish_times[self_id] = time
		if lap_count >= 0:
			_finish_laps[self_id] = lap_count
			connection.send_control({"t": "finish", "time": time, "laps": lap_count})
		else:
			connection.send_control({"t": "finish", "time": time})


func _ping() -> void:
	_last_ping = RoomConnection.now_ms()
	connection.send_control({"t": "ping", "t0": _last_ping})


## Every frame: send our car (30 a second), keep the clock synced, update standings.
## pose: {x, y, heading, vx, vy, yawRate, steer, wheelSpin, z, roll, pitch}; race: {laps, lastCross}.
func update(pose: Dictionary, race: Dictionary) -> void:
	var now := RoomConnection.now_ms()
	if not is_host() and connected and now - _last_ping > 2000.0:
		_ping()
	if now - _last_sent >= SEND_INTERVAL_MS:
		_last_sent = now
		var floats := PackedFloat32Array([pose.x, pose.y, pose.heading, pose.vx, pose.vy, pose.yawRate,
			pose.steer, pose.wheelSpin, race.laps, race.lastCross, _finish_times.get(self_id, -1.0),
			pose.z, pose.roll, pose.pitch])
		var packet := PackedByteArray([maxi(0, connection.index_for(self_id)), maxi(0, LIVERY_IDS.find(livery)), 0, 0])
		packet.append_array(floats.to_byte_array())
		connection.send_state(packet)
		_self_race = race
		if phase == "racing" or phase == "countdown":
			var rows := _compute_standings()
			var key := JSON.stringify(rows)
			if key != _standings_key:
				_standings_key = key
				standings = rows
				changed.emit()
	# Host: close the results once everyone's in, or a while after the winner
	# (a timed race: a while after the time is up).
	if is_host() and phase == "racing":
		if minutes > 0:
			if now - (_start_at_host - _clock_offset) > minutes * 60000.0 + TIMED_FINISH_WINDOW_MS + _roll_allowance():
				_publish_results()
		elif _first_finish_at > 0.0 and now - _first_finish_at > FINISH_WINDOW_MS:
			_publish_results()


## Rolling starts: how much later than the start signal the last car's run can end.
func _roll_allowance() -> float:
	return (maxi(0, grid_size - 1) * RELEASE_MS + ROLL_IN_MS) if rolling else 0.0


func _compute_standings() -> Array:
	if phase == "results" and not _results.is_empty():
		return _results.map(func(r) -> Dictionary:
			return {"id": r.id, "name": _name_of(r.id), "laps": r.laps, "finished": true, "time": r.time, "self": r.id == self_id})
	var rows: Array = []
	for player in players.values():
		if not is_racing(player.id):
			continue
		var me: bool = player.id == self_id
		var list: Array = _samples.get(player.id, [])
		var latest = null if me or list.is_empty() else list[list.size() - 1]
		var lap_count: int = int(_self_race.laps) if me else (int(latest.laps) if latest != null else 0)
		var last_cross: float = float(_self_race.lastCross) if me else (float(latest.lastCross) if latest != null else -1.0)
		var time = _finish_times.get(player.id)
		if time == null and latest != null and float(latest.finishTime) >= 0.0:
			time = float(latest.finishTime)
		rows.append({"id": player.id, "name": player.name, "laps": lap_count, "finished": time != null,
			"time": time, "self": me, "lastCross": last_cross})
	if minutes > 0:
		# Timed: laps, then who got there first.
		for r in rows:
			if r.finished:
				r.laps = int(_finish_laps.get(r.id, r.laps))
				r.lastCross = float(r.time)
		rows.sort_custom(func(a, b) -> bool:
			if a.laps != b.laps:
				return a.laps > b.laps
			var ta: float = INF if a.lastCross < 0.0 else a.lastCross
			var tb: float = INF if b.lastCross < 0.0 else b.lastCross
			return ta < tb)
		for r in rows:
			r.erase("lastCross")
		return rows
	rows.sort_custom(func(a, b) -> bool:
		if a.finished != b.finished:
			return a.finished
		if a.finished and b.finished:
			return float(a.time) < float(b.time)
		if a.laps != b.laps:
			return a.laps > b.laps
		var ca: float = INF if a.lastCross < 0.0 else a.lastCross
		var cb: float = INF if b.lastCross < 0.0 else b.lastCross
		return ca < cb)
	for r in rows:
		r.erase("lastCross")
	return rows


# --- remote cars --------------------------------------------------------------------------

## Every other player's car as it should be drawn now: [{id, name, livery, pose}].
func remote_cars() -> Array:
	var out: Array = []
	var now := RoomConnection.now_ms()
	var render_at := now - INTERPOLATION_DELAY_MS
	for id in _samples:
		var player = players.get(id)
		if phase in ["countdown", "racing"] and not is_racing(id):
			continue # watching this race
		var list: Array = _samples[id]
		if player == null or list.is_empty() or now - float(list[list.size() - 1].at) > 3000.0:
			continue
		var after := -1
		for i in list.size():
			if float(list[i].at) >= render_at:
				after = i
				break
		var pose: Dictionary
		if after > 0:
			var a: Dictionary = list[after - 1]
			var b: Dictionary = list[after]
			var t: float = (render_at - a.at) / maxf(1.0, b.at - a.at)
			var dh: float = b.heading - a.heading
			dh = atan2(sin(dh), cos(dh))
			var dr: float = b.roll - a.roll
			dr = atan2(sin(dr), cos(dr))
			pose = {"x": lerpf(a.x, b.x, t), "y": lerpf(a.y, b.y, t), "heading": a.heading + dh * t,
				"vx": lerpf(a.vx, b.vx, t), "vy": lerpf(a.vy, b.vy, t), "yawRate": b.yawRate,
				"steer": lerpf(a.steer, b.steer, t), "wheelSpin": lerpf(a.wheelSpin, b.wheelSpin, t),
				"z": lerpf(a.z, b.z, t), "roll": a.roll + dr * t, "pitch": lerpf(a.pitch, b.pitch, t)}
		else:
			# Newer than our newest packet: carry on a little along its velocity.
			var last: Dictionary = list[list.size() - 1]
			var ahead := clampf((render_at - float(last.at)) / 1000.0, 0.0, 0.25)
			pose = last.duplicate()
			pose.x = last.x + last.vx * ahead
			pose.y = last.y + last.vy * ahead
			pose.heading = last.heading + last.yawRate * ahead
		out.append({"id": id, "name": player.name, "livery": player.livery, "pose": pose})
	return out


func leave() -> void:
	if connection != null:
		await connection.leave()


func _name_of(id: String) -> String:
	if players.has(id):
		return str(players[id].name)
	return RaceEvent.entry_name(event, id) if event != null else "Driver"


# --- race event (host) -----------------------------------------------------------------------

## Starts setting up an event with everyone in the room.
func create_event(config: Dictionary = {}) -> void:
	if not is_host() or event != null:
		return
	event = RaceEvent.new_event(sorted_players().map(func(p) -> Dictionary: return {"id": p.id, "name": p.name}), config)
	event["id"] = load("res://scripts/firebase_client.gd").new_doc_id()
	event["trackName"] = str(track.get("name", ""))
	_publish_event()


func set_event_config(config: Dictionary) -> void:
	if not is_host() or event == null or event.stage != "setup":
		return
	event.config = RaceEvent.clean_config(config)
	_publish_event()


func event_allocate_random() -> void:
	if is_host() and event != null and RaceEvent.can_edit_heats(event):
		RaceEvent.allocate_random(event, _rng)
		RaceEvent._rebuild_qualifying(event)
		_publish_event()


func event_move(id: String, heat: int) -> void:
	if is_host() and event != null and RaceEvent.move_driver(event, id, heat):
		_publish_event()


func event_start() -> void:
	if not is_host() or event == null or event.stage != "setup":
		return
	_rng.randomize()
	RaceEvent.start(event, _rng)
	_publish_event()


## The comfort break is over (or the host starts the finals early).
func event_start_finals() -> void:
	if not is_host() or event == null or event.stage != "break":
		return
	break_ends_at = 0.0
	RaceEvent.start_finals(event)
	_publish_event()


func end_event() -> void:
	if not is_host() or event == null:
		return
	event = null
	break_ends_at = 0.0
	connection.send_control({"t": "event", "event": null})
	changed.emit()


func _after_event_race() -> void:
	if event.stage == "break":
		if event.config.breakOn:
			break_ends_at = RoomConnection.now_ms() + event.config.breakMinutes * 60000.0
		event_save.emit()
	elif event.stage == "done":
		event_save.emit()
	_publish_event()


## In setup the entries follow who's in the room.
func _sync_entries() -> void:
	if event == null or event.stage != "setup":
		return
	var ids: Array = event.entries.map(func(e) -> String: return e.id)
	for id in ids:
		if not players.has(id):
			RaceEvent.remove_driver(event, id)
	for p in sorted_players():
		if not ids.has(p.id):
			event.entries.append({"id": p.id, "name": str(p.name)})
			var placed := false
			for h in event.heats:
				if h.size() < RaceEvent.MAX_HEAT:
					h.append(p.id)
					placed = true
					break
			if not placed:
				event.heats.append([p.id])


func _publish_event() -> void:
	var msg := {"t": "event", "event": event}
	if break_ends_at > 0.0:
		msg["breakLeft"] = maxf(0.0, break_ends_at - RoomConnection.now_ms())
	connection.send_control(msg)
	changed.emit()


## Every frame (host): the comfort break runs out.
func update_event() -> void:
	if is_host() and event != null and event.stage == "break" and break_ends_at > 0.0 and RoomConnection.now_ms() >= break_ends_at:
		event_start_finals()


## JSON numbers arrive as floats: make the event's whole numbers ints again.
static func _numbers(v) -> void:
	if v is Dictionary:
		for k in v:
			if v[k] is float and k != "time" and v[k] == floorf(v[k]):
				v[k] = int(v[k])
			else:
				_numbers(v[k])
	elif v is Array:
		for x in v:
			_numbers(x)
