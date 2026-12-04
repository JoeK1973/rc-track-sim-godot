## Godot <-> real browser WebRTC check, using a local SDP mailbox
## (run `python tools/rtc_browser/relay.py tools/rtc_browser`, then open
## http://127.0.0.1:8770/index.html?role=guest (or role=host for the guest test)).
##   godot --path . --headless -s res://tools/rtc_browser_test.gd -- host|guest [relay]
## host: the browser offers like a website guest, Godot answers.
## guest: Godot offers, the browser answers like a website host.
extends SceneTree

const RtcLink = preload("res://scripts/online/rtc_link.gd")
const BOX := "http://127.0.0.1:8770/box/"

var _http: HTTPRequest


func _init() -> void:
	_run.call_deferred()


func _fetch_box(box: String) -> String:
	while true:
		_http.request(BOX + box)
		var r: Array = await _http.request_completed
		var text := (r[3] as PackedByteArray).get_string_from_utf8()
		if text != "":
			return text
		await create_timer(0.3).timeout
	return ""


func _post_box(box: String, body: String) -> void:
	_http.request(BOX + box, [], HTTPClient.METHOD_POST, body)
	await _http.request_completed


func _run() -> void:
	_http = HTTPRequest.new()
	root.add_child(_http)
	var role: String = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "host"
	var ice: Array = [{"urls": ["stun:stun.l.google.com:19302"]}]
	if OS.get_cmdline_user_args().has("relay"): # servers posted to /box/ice
		ice = JSON.parse_string(await _fetch_box("ice"))
	var link := RtcLink.new("browser", ice)
	if role == "host":
		var offer := await _fetch_box("offer")
		print("browser offer: ", offer.count("a=candidate:"), " candidates")
		var answer: String = await link.answer(offer)
		print("our answer: ", answer.count("a=candidate:"), " candidates")
		await _post_box("answer", answer)
	else:
		var offer: String = await link.make_offer()
		print("our offer: ", offer.count("a=candidate:"), " candidates")
		await _post_box("offer", offer)
		var answer := await _fetch_box("answer")
		print("browser answer: ", answer.count("a=candidate:"), " candidates; accept = ", link.accept_answer(answer))
	var got := {"ctl": [], "state": null}
	link.control.connect(func(m: Dictionary) -> void: got.ctl.append(m))
	link.state.connect(func(p: PackedByteArray) -> void: got.state = p)
	var start := Time.get_ticks_msec()
	var sent := false
	while Time.get_ticks_msec() - start < 15000:
		link.poll()
		if link.is_open and not sent:
			sent = true
			print("open after %d ms" % (Time.get_ticks_msec() - start))
			link.send_control({"t": "roster", "players": [{"id": "godot", "name": "Godot", "livery": "blaze", "index": 0}], "laps": 5})
			var packet := PackedByteArray([0, 3, 0, 0])
			packet.append_array(PackedFloat32Array([7.25, 1, 0, 0, 0, 0, 0, 0, 4, 12.5, -1]).to_byte_array())
			for i in 10:
				link.send_state(packet)
		if sent and got.state != null and got.ctl.size() >= 2:
			break
		await process_frame
	var floats: PackedFloat32Array = got.state.slice(4).to_float32_array() if got.state != null else PackedFloat32Array()
	print("got ctl: ", got.ctl)
	print("got state: %s bytes, index %s, livery %s, x %s, laps %s" % [got.state.size() if got.state != null else 0,
		got.state[0] if got.state != null else "-", got.state[1] if got.state != null else "-",
		floats[0] if floats.size() > 0 else "-", floats[8] if floats.size() > 8 else "-"])
	# Leave the link up a moment so the browser receives our messages.
	var t := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t < 1500:
		link.poll()
		await process_frame
	link.close()
	quit(0 if got.state != null and got.ctl.size() >= 2 else 1)
