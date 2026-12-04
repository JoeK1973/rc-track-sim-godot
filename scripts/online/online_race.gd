## An online race in a private room: a port of the website's
## components/drive/onlineRace.ts (same messages and packets).
## Who's in the room, everyone's car (smoothed from their state packets), the
## shared race clock, and the lobby -> countdown -> racing -> results flow.
extends Node

const RoomConnection = preload("res://scripts/online/room_connection.gd")

## A race is starting: grid slot, local start time (RoomConnection.now_ms()), laps.
signal race_start(slot: int, start_at_local: float, laps: int)
signal lobby
## Something on the page changed (players, phase, standings, links, message).
signal changed

const LIVERY_IDS := ["blaze", "venom", "silver", "scarlet", "sunburst"]
const SEND_INTERVAL_MS := 1000.0 / 30.0
## Remote cars are drawn this far in the past, so there's a packet either side.
const INTERPOLATION_DELAY_MS := 100.0
const COUNTDOWN_MS := 4000.0
## After the first car finishes, the others have this long.
const FINISH_WINDOW_MS := 45000.0
const PACKET_FLOATS := 11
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

var _samples := {} # id -> Array of samples
var _last_sent := -1.0e9
var _clock_offset := 0.0 # host clock minus ours (ms)
var _best_rtt := INF
var _last_ping := -1.0e9
var _start_at_host := 0.0
var _finish_times := {}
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
	if phase == "racing" and not _finish_times.is_empty():
		if players.keys().all(func(pid) -> bool: return _finish_times.has(pid)):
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
			_begin_race(float(msg.get("startAt", 0.0)), int(msg.get("laps", 5)), grid)
		"finish":
			if host:
				_record_finish(from_id, float(msg.get("time", NAN)))
		"results":
			if host:
				return
			var times = msg.get("times", {})
			if times is Dictionary:
				for id in times:
					_finish_times[str(id)] = float(times[id])
			phase = "results"
			standings = _compute_standings()
			changed.emit()
		"lobby":
			if not host:
				_to_lobby()


func _on_state(from_id: String, packet: PackedByteArray) -> void:
	if packet.size() < 4 + PACKET_FLOATS * 4:
		return
	var f := packet.slice(4, 4 + PACKET_FLOATS * 4).to_float32_array()
	var s := {"at": RoomConnection.now_ms(), "x": f[0], "y": f[1], "heading": f[2], "vx": f[3], "vy": f[4],
		"yawRate": f[5], "steer": f[6], "wheelSpin": f[7], "laps": f[8], "lastCross": f[9], "finishTime": f[10]}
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
	connection.send_control({"t": "start", "startAt": start_at, "laps": laps, "grid": grid})
	_begin_race(start_at, laps, grid)


func back_to_lobby() -> void:
	if not is_host():
		return
	connection.send_control({"t": "lobby"})
	_to_lobby()


func _to_lobby() -> void:
	_finish_times.clear()
	_first_finish_at = 0.0
	phase = "lobby"
	standings = []
	changed.emit()
	lobby.emit()


func _begin_race(start_at_host: float, race_laps: int, grid: Array) -> void:
	_start_at_host = start_at_host
	_finish_times.clear()
	_first_finish_at = 0.0
	var slot := maxi(0, grid.find(self_id))
	laps = race_laps
	phase = "countdown"
	standings = []
	changed.emit()
	race_start.emit(slot, start_at_host - _clock_offset, race_laps)


func _record_finish(id: String, time: float) -> void:
	if not is_finite(time) or _finish_times.has(id):
		return
	_finish_times[id] = time
	if _first_finish_at == 0.0:
		_first_finish_at = RoomConnection.now_ms()
	if is_host() and players.keys().all(func(pid) -> bool: return _finish_times.has(pid)):
		_publish_results()


func _publish_results() -> void:
	connection.send_control({"t": "results", "times": _finish_times.duplicate()})
	phase = "results"
	standings = _compute_standings()
	changed.emit()


# --- the local car ---------------------------------------------------------------------

func mark_racing() -> void:
	if phase == "countdown":
		phase = "racing"
		changed.emit()


## This player crossed the line for the last lap (race time in seconds).
func finish(time: float) -> void:
	if _finish_times.has(self_id):
		return
	if is_host():
		_record_finish(self_id, time)
	else:
		_finish_times[self_id] = time
		connection.send_control({"t": "finish", "time": time})


func _ping() -> void:
	_last_ping = RoomConnection.now_ms()
	connection.send_control({"t": "ping", "t0": _last_ping})


## Every frame: send our car (30 a second), keep the clock synced, update standings.
## pose: {x, y, heading, vx, vy, yawRate, steer, wheelSpin}; race: {laps, lastCross}.
func update(pose: Dictionary, race: Dictionary) -> void:
	var now := RoomConnection.now_ms()
	if not is_host() and connected and now - _last_ping > 2000.0:
		_ping()
	if now - _last_sent >= SEND_INTERVAL_MS:
		_last_sent = now
		var floats := PackedFloat32Array([pose.x, pose.y, pose.heading, pose.vx, pose.vy, pose.yawRate,
			pose.steer, pose.wheelSpin, race.laps, race.lastCross, _finish_times.get(self_id, -1.0)])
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
	# Host: close the results once everyone's in, or a while after the winner.
	if is_host() and phase == "racing" and _first_finish_at > 0.0 and now - _first_finish_at > FINISH_WINDOW_MS:
		_publish_results()


func _compute_standings() -> Array:
	var rows: Array = []
	for player in players.values():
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
			pose = {"x": lerpf(a.x, b.x, t), "y": lerpf(a.y, b.y, t), "heading": a.heading + dh * t,
				"vx": lerpf(a.vx, b.vx, t), "vy": lerpf(a.vy, b.vy, t), "yawRate": b.yawRate,
				"steer": lerpf(a.steer, b.steer, t), "wheelSpin": lerpf(a.wheelSpin, b.wheelSpin, t)}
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
