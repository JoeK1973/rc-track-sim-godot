## One WebRTC link to another player, speaking the website's room protocol
## (rc-track-sim lib/online/room.ts):
##   "state" unreliable, unordered: binary car state packets
##   "ctl"   reliable, ordered: JSON text control messages
## The guest creates both channels and the offer; the host answers.
## Offers and answers carry their ICE candidates (gathered before writing),
## so each side writes its description once.
extends RefCounted

signal opened
signal closed
signal control(message: Dictionary)
signal state(packet: PackedByteArray)

const GATHER_TIMEOUT := 4.0

var peer_id := ""
var name := ""
var pc := WebRTCPeerConnection.new()
var state_ch: WebRTCDataChannel
var ctl_ch: WebRTCDataChannel
var offer_sdp := ""
var remote_sdp := "" # the other side's offer or answer
var is_open := false
var is_closed := false

var _local := {"type": "", "sdp": ""}
var _candidates: Array = [] # [media, index, line]
var _error := ""


func _init(id: String, ice_servers: Array) -> void:
	peer_id = id
	pc.initialize({"iceServers": ice_servers})
	pc.session_description_created.connect(func(type: String, sdp: String) -> void:
		pc.set_local_description(type, sdp)
		_local = {"type": type, "sdp": sdp})
	pc.ice_candidate_created.connect(func(media: String, index: int, cand: String) -> void:
		_candidates.append([media, index, cand]))
	pc.data_channel_received.connect(_attach)


## Guest: makes the channels and an offer (with candidates).
func make_offer() -> String:
	_attach(pc.create_data_channel("state", {"ordered": false, "maxRetransmits": 0}))
	_attach(pc.create_data_channel("ctl", {"ordered": true}))
	pc.create_offer()
	offer_sdp = await _gathered_description("offer")
	return offer_sdp


## Host: answers a guest's offer (returns the answer, with candidates).
func answer(remote_offer: String) -> String:
	offer_sdp = remote_offer
	remote_sdp = remote_offer
	var err := pc.set_remote_description("offer", remote_offer)
	if err != OK:
		_error = "couldn't read the offer (%d)" % err
		return ""
	return await _gathered_description("answer")


## Guest: the host's answer.
func accept_answer(sdp: String) -> int:
	remote_sdp = sdp
	return pc.set_remote_description("answer", sdp)


func connection_state() -> int:
	return pc.get_connection_state()


func _gathered_description(type: String) -> String:
	var tree := Engine.get_main_loop() as SceneTree
	var waited := 0.0
	while waited < GATHER_TIMEOUT:
		pc.poll()
		if _local.type == type and pc.get_gathering_state() == WebRTCPeerConnection.GATHERING_STATE_COMPLETE:
			break
		await tree.process_frame
		waited += tree.root.get_process_delta_time() if tree.root != null else 0.016
		if is_closed:
			return ""
	if _local.type != type:
		return ""
	return with_candidates(_local.sdp, _candidates)


## Puts gathered candidates into their media sections, as a browser's
## localDescription does after gathering.
static func with_candidates(sdp: String, candidates: Array) -> String:
	var lines := sdp.replace("\r\n", "\n").strip_edges(false, true).split("\n")
	var out := PackedStringArray()
	var section := -1
	var mid := ""
	var pending := func(sec: int, sec_mid: String) -> PackedStringArray:
		var add := PackedStringArray()
		if sec < 0:
			return add
		var has_end := false
		for c in candidates:
			if c[1] == sec or (sec_mid != "" and c[0] == sec_mid):
				var line: String = c[2]
				if not line.begins_with("a="):
					line = "a=" + line
				if not sdp.contains(line.substr(2)):
					add.append(line)
		for l in lines:
			has_end = has_end or l == "a=end-of-candidates"
		if not has_end:
			add.append("a=end-of-candidates")
		return add
	for l in lines:
		if l.begins_with("m="):
			out.append_array(pending.call(section, mid))
			section += 1
			mid = ""
		elif l.begins_with("a=mid:"):
			mid = l.substr(6)
		out.append(l)
	out.append_array(pending.call(section, mid))
	return "\r\n".join(out) + "\r\n"


func _attach(channel: WebRTCDataChannel) -> void:
	if channel == null:
		return
	if channel.get_label() == "state":
		state_ch = channel
	else:
		ctl_ch = channel
		ctl_ch.write_mode = WebRTCDataChannel.WRITE_MODE_TEXT


## Call every frame: pumps the connection and delivers messages.
func poll() -> void:
	if is_closed:
		return
	pc.poll()
	if state_ch != null:
		while state_ch.get_available_packet_count() > 0:
			state.emit(state_ch.get_packet())
	if ctl_ch != null:
		while ctl_ch.get_available_packet_count() > 0:
			var text := ctl_ch.get_packet().get_string_from_utf8()
			var msg = JSON.parse_string(text)
			if msg is Dictionary:
				control.emit(msg)
	var both := state_ch != null and ctl_ch != null \
		and state_ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN \
		and ctl_ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN
	if both and not is_open:
		is_open = true
		opened.emit()
	var cs := pc.get_connection_state()
	var channel_gone := is_open and (state_ch.get_ready_state() == WebRTCDataChannel.STATE_CLOSED
		or ctl_ch.get_ready_state() == WebRTCDataChannel.STATE_CLOSED)
	if cs == WebRTCPeerConnection.STATE_FAILED or cs == WebRTCPeerConnection.STATE_CLOSED or channel_gone:
		close()


func send_state(packet: PackedByteArray) -> void:
	if state_ch != null and state_ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN \
			and state_ch.get_buffered_amount() < 64 * 1024:
		state_ch.write_mode = WebRTCDataChannel.WRITE_MODE_BINARY
		state_ch.put_packet(packet)


func send_control(message: Dictionary) -> void:
	if ctl_ch != null and ctl_ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
		ctl_ch.put_packet(JSON.stringify(message).to_utf8_buffer())


func close() -> void:
	if is_closed:
		return
	is_closed = true
	for c in [state_ch, ctl_ch]:
		if c != null:
			c.close()
	pc.close()
	# Break the link <-> connection cycle (its signals hold callables on us),
	# so the native connection is freed.
	for sig in [&"session_description_created", &"ice_candidate_created", &"data_channel_received"]:
		for conn in pc.get_signal_connection_list(sig):
			pc.disconnect(sig, conn.callable)
	state_ch = null
	ctl_ch = null
	closed.emit()
