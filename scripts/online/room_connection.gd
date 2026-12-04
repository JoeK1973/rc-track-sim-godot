## One player's connection to a private room: a port of the website's
## lib/online/room.ts, so desktop and browser players share rooms.
##
## Firestore introduces the players (see the website's firestore.rules):
##   rooms/{code}                  host, track snapshot, expiry
##   rooms/{code}/peers/{guestUid} the guest's offer, the host's answer
## then they talk over WebRTC (rtc_link.gd). A star: the host keeps a link to
## each guest and passes each player's car state on to the others, with the
## sender's index in the packet's first byte.
##
## The website listens to Firestore live; here the documents are polled.
extends Node

const RtcLink = preload("res://scripts/online/rtc_link.gd")

signal link_opened(peer_id: String)
signal link_closed(peer_id: String)
signal control(from_id: String, message: Dictionary)
signal state(from_id: String, packet: PackedByteArray)
signal error(message: String)
## status: waiting, answering, connecting, connected, failed
signal status(peer_id: String, status: String, name: String)

const STUN := [{"urls": ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"]}]
## The website's relay credentials (TURN), when it has a relay set up.
const TURN_URL := "https://rc-track-sim.vercel.app/api/turn"
const ROOM_LIFETIME_MS := 8 * 60 * 60 * 1000
const CODE_ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const CONNECT_TIMEOUT := 20.0
const HOST_POLL := 1.0
const GUEST_POLL := 0.5

static var _ice_cache := {"at": -1.0e9, "servers": [], "relay": false}

var client # FirebaseClient
var code := ""
var role := "" # "host" or "guest"
var self_id := ""
var host_id := ""
var links := {} # peer id -> RtcLink
var closed := false
## The room as loaded when joining: {hostUid, hostName, track}.
var room_info := {}

var _index_of := {}
var _id_at := {}
var _timers := {} # peer id -> seconds left to connect (absent once connected)
var _poll_left := 0.0
var _polling := false
var _link_names := {}


static func normalise_code(raw: String) -> String:
	var out := ""
	for ch in raw.strip_edges().to_upper():
		if (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9"):
			out += ch
	out = out.substr(0, 6)
	return out if out.length() == 6 else ""


static func now_ms() -> float:
	return Time.get_ticks_usec() / 1000.0


static func _make_code() -> String:
	var crypto := Crypto.new()
	var bytes := crypto.generate_random_bytes(6)
	var code_text := ""
	for b in bytes:
		code_text += CODE_ALPHABET[b % CODE_ALPHABET.length()]
	return code_text


func _ice_servers() -> Array:
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_ice_cache.at) < 3600.0:
		return _ice_cache.servers
	var relay: Array = []
	var http := HTTPRequest.new()
	http.timeout = 8.0
	add_child(http)
	if http.request(TURN_URL) == OK:
		var r: Array = await http.request_completed
		if r[0] == HTTPRequest.RESULT_SUCCESS and int(r[1]) == 200:
			var data = JSON.parse_string((r[3] as PackedByteArray).get_string_from_utf8())
			if data is Dictionary and data.get("iceServers") is Array:
				for s in data.iceServers:
					if s is Dictionary and s.has("urls"):
						# Our WebRTC library (libjuice) reaches TURN over UDP only.
						var urls: Array = (s.urls if s.urls is Array else [str(s.urls)]).filter(func(u) -> bool:
							return str(u).begins_with("turn:") and not str(u).contains("transport=tcp"))
						if urls.is_empty():
							continue
						var entry := {"urls": urls}
						if s.has("username"):
							entry["username"] = str(s.username)
						if s.has("credential"):
							entry["credential"] = str(s.credential)
						relay.append(entry)
	http.queue_free()
	_ice_cache = {"at": now, "servers": STUN + relay, "relay": not relay.is_empty()}
	print("Online: relay %s" % ("available" if not relay.is_empty() else "not set up"))
	return _ice_cache.servers


## {hostUid, hostName, track} or null if there's no such (live) room.
func load_room(room_code: String):
	var r: Dictionary = await client.firestore_get("rooms/" + room_code)
	if r.code != 200 or not (r.data is Dictionary):
		return null
	if client.timestamp_ms(r.data.get("expiresAt")) < int(Time.get_unix_time_from_system() * 1000.0):
		return null
	return {"hostUid": str(r.data.get("hostUid", "")), "hostName": str(r.data.get("hostName", "Host")),
		"track": r.data.get("track", {})}


## Creates a room for `track` (the website's RoomTrack shape). "" or an error.
func host(firebase, host_name: String, track: Dictionary) -> String:
	client = firebase
	role = "host"
	self_id = client.uid
	host_id = self_id
	var room_code := _make_code()
	for attempt in 5:
		var existing: Dictionary = await client.firestore_get("rooms/" + room_code)
		if existing.code == 404:
			break
		if existing.data is Dictionary:
			var expired: bool = client.timestamp_ms(existing.data.get("expiresAt")) < int(Time.get_unix_time_from_system() * 1000.0)
			if expired or str(existing.data.get("hostUid", "")) == self_id:
				break
		room_code = _make_code()
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	var code_result: int = await client.firestore_write("rooms/" + room_code, {
		"hostUid": self_id,
		"hostName": host_name,
		"track": track,
		"createdAt": {"__timestamp": now},
		"expiresAt": {"__timestamp": now + ROOM_LIFETIME_MS},
	})
	if code_result != 200:
		return "Couldn't create the room (%s)." % ("no connection" if code_result == 0 else str(code_result))
	code = room_code
	assign_index(self_id)
	await _ice_servers()
	_polling = true
	return ""


## Joins a room as a guest. "" or an error.
func join(firebase, room_code: String, my_name: String) -> String:
	client = firebase
	role = "guest"
	self_id = client.uid
	code = room_code
	var room = await load_room(room_code)
	if room == null:
		return "That room doesn't exist or has closed."
	if room.hostUid == self_id:
		return "You're signed in as this room's host. Each driver needs their own account: sign in with a different one to join."
	host_id = room.hostUid
	room_info = room
	var link = _new_link(host_id, await _ice_servers())
	var offer: String = await link.make_offer()
	if closed:
		return ""
	if offer == "":
		return "Couldn't set up the connection."
	print("Online: joining %s, we offer %s" % [code, candidate_kinds(offer)])
	var w: int = await client.firestore_write("rooms/%s/peers/%s" % [code, self_id], {
		"name": my_name, "offer": offer, "answer": null,
		"createdAt": {"__timestamp": int(Time.get_unix_time_from_system() * 1000.0)},
	})
	if w != 200:
		_drop(host_id)
		return "Couldn't join the room (%s)." % ("no connection" if w == 0 else str(w))
	_set_status(host_id, "waiting", room.hostName)
	_polling = true
	return ""


## Which kinds of route a description offers: host, srflx (via STUN), relay (TURN).
static func candidate_kinds(sdp: String) -> String:
	var kinds := {}
	var re := RegEx.create_from_string("a=candidate:\\S+ \\d+ \\S+ \\d+ \\S+ \\d+ typ (\\w+)")
	for m in re.search_all(sdp):
		kinds[m.get_string(1)] = true
	var list := kinds.keys()
	list.sort()
	return "+".join(list) if not list.is_empty() else "none"


# --- indices ------------------------------------------------------------------------------

func assign_index(peer_id: String) -> int:
	if not _index_of.has(peer_id):
		var i := 0
		while _id_at.has(i):
			i += 1
		_index_of[peer_id] = i
		_id_at[i] = peer_id
	return _index_of[peer_id]


func set_indices(entries: Array) -> void:
	_index_of.clear()
	_id_at.clear()
	for e in entries:
		_index_of[str(e.id)] = int(e.index)
		_id_at[int(e.index)] = str(e.id)


func index_for(peer_id: String) -> int:
	return _index_of.get(peer_id, -1)


# --- polling ------------------------------------------------------------------------------

func _process(dt: float) -> void:
	if closed:
		return
	for id in links.keys():
		var link = links.get(id)
		if link != null:
			link.poll()
	for id in _timers.keys():
		_timers[id] -= dt
		if _timers[id] <= 0.0:
			_timers.erase(id)
			_fail(id, "timed out")
	if _polling:
		_poll_left -= dt
		if _poll_left <= 0.0:
			_poll_left = HOST_POLL if role == "host" else GUEST_POLL
			_poll_firestore()


var _poll_busy := false


func _poll_firestore() -> void:
	if _poll_busy:
		return
	_poll_busy = true
	if role == "host":
		var r: Dictionary = await client.firestore_list("rooms/%s/peers" % code)
		if closed:
			return
		if r.code != 200 and r.code != 0:
			error.emit("Couldn't check for drivers joining (%d)." % r.code)
		for d in r.docs:
			var data: Dictionary = d.data
			var offer = data.get("offer")
			var answered = data.get("answer")
			if not (offer is String) or (answered is String and answered != ""):
				continue
			var existing = links.get(d.id)
			if existing != null and existing.offer_sdp == offer:
				continue
			var guest_name := str(data.get("name", "A driver"))
			_set_status(d.id, "answering", guest_name)
			_answer_guest(d.id, offer, guest_name)
	else:
		var link = links.get(host_id)
		if link == null:
			_polling = false
		else:
			var r: Dictionary = await client.firestore_get("rooms/%s/peers/%s" % [code, self_id])
			if closed:
				return
			var answer = r.data.get("answer") if r.data is Dictionary else null
			if answer is String and answer != "" and links.get(host_id) == link:
				_polling = false
				print("Online: host answered, offering %s" % candidate_kinds(answer))
				_set_status(host_id, "connecting")
				var err: int = link.accept_answer(answer)
				if err != OK:
					error.emit("Couldn't read the host's answer (%d)." % err)
				_timers[host_id] = CONNECT_TIMEOUT
	_poll_busy = false


func _answer_guest(guest_id: String, offer: String, guest_name: String) -> void:
	_drop(guest_id)
	var link = _new_link(guest_id, await _ice_servers())
	link.name = guest_name
	_timers[guest_id] = CONNECT_TIMEOUT
	var answer: String = await link.answer(offer)
	if closed or links.get(guest_id) != link:
		return
	if answer == "":
		_fail(guest_id, "no answer")
		return
	print("Online: answering %s: guest offers %s, we offer %s" % [guest_id.substr(0, 6), candidate_kinds(offer), candidate_kinds(answer)])
	var w: int = await client.firestore_write("rooms/%s/peers/%s" % [code, guest_id], {"answer": answer}, ["answer"])
	if w != 200:
		error.emit("Couldn't answer %s (%d)." % [guest_name, w])
	_set_status(guest_id, "connecting")


# --- links ------------------------------------------------------------------------------------

func _new_link(peer_id: String, ice: Array):
	var link = RtcLink.new(peer_id, ice)
	links[peer_id] = link
	link.opened.connect(func() -> void:
		_timers.erase(peer_id)
		_set_status(peer_id, "connected")
		link_opened.emit(peer_id))
	link.closed.connect(func() -> void:
		if links.get(peer_id) == link:
			_drop(peer_id))
	link.control.connect(func(msg: Dictionary) -> void: control.emit(peer_id, msg))
	link.state.connect(func(packet: PackedByteArray) -> void: _receive_state(link, packet))
	return link


func _set_status(peer_id: String, what: String, peer_name := "") -> void:
	if peer_name != "":
		_link_names[peer_id] = peer_name
	status.emit(peer_id, what, _link_names.get(peer_id, "Host" if role == "guest" else "A driver"))


func _fail(peer_id: String, why: String) -> void:
	if closed or not links.has(peer_id):
		return
	print("Online: link to %s failed: %s" % [peer_id.substr(0, 6), why])
	_set_status(peer_id, "failed")
	var link = links[peer_id]
	if candidate_kinds(link.remote_sdp) == "relay":
		# A browser that offers relay routes only is usually Opera with WebRTC set to
		# "Disable non-proxied UDP"; its checks then never get through to us.
		error.emit("Couldn't connect to %s. If they're using Opera or Opera GX: Settings → Privacy & security → WebRTC → \"Use default public interface only\", then try again." % _link_names.get(peer_id, "the other driver"))
	elif _ice_cache.relay:
		error.emit("Couldn't connect, even through the relay. Check both of you are online and try again.")
	else:
		error.emit("Couldn't make a direct connection between you (one of your networks is blocking it). " +
			"Try both being on home Wi-Fi rather than mobile data or a work network.")
	_drop(peer_id)


func _receive_state(link, packet: PackedByteArray) -> void:
	if packet.size() < 2:
		return
	if role == "host":
		# A guest only ever describes its own car.
		var sender := index_for(link.peer_id)
		if sender < 0:
			return
		packet[0] = sender
		state.emit(link.peer_id, packet)
		for other in links.values():
			if other != link and other.is_open:
				other.send_state(packet)
		return
	var from_id: String = _id_at.get(int(packet[0]), "")
	if from_id != "" and from_id != self_id:
		state.emit(from_id, packet)


func _drop(peer_id: String) -> void:
	var link = links.get(peer_id)
	if link == null:
		return
	links.erase(peer_id)
	_timers.erase(peer_id)
	link.close()
	if not closed:
		link_closed.emit(peer_id)


## Sends this player's car state to everyone linked.
func send_state(packet: PackedByteArray) -> void:
	for link in links.values():
		if link.is_open:
			link.send_state(packet)


## A control message to one peer, or everyone (to = "").
func send_control(message: Dictionary, to := "") -> void:
	for link in links.values():
		if (to == "" or link.peer_id == to) and link.is_open:
			link.send_control(message)


func connected_peers() -> Array:
	return links.values().filter(func(l) -> bool: return l.is_open).map(func(l) -> String: return l.peer_id)


func leave() -> void:
	if closed:
		return
	closed = true
	_polling = false
	for link in links.values():
		link.close()
	links.clear()
	if client != null and code != "":
		if role == "host":
			await client.firestore_delete("rooms/" + code)
		else:
			await client.firestore_delete("rooms/%s/peers/%s" % [code, self_id])
