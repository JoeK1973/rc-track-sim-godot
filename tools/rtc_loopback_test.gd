## Two WebRTC links in one process, exchanging descriptions the way rooms do
## (non-trickle: candidates inside the SDP). Checks both channels carry data.
##   godot --path . --headless -s res://tools/rtc_loopback_test.gd
extends SceneTree

const RtcLink = preload("res://scripts/online/rtc_link.gd")


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var ice := [{"urls": ["stun:stun.l.google.com:19302"]}]
	var guest := RtcLink.new("host", ice)
	var host := RtcLink.new("guest", ice)
	var offer: String = await guest.make_offer()
	print("offer candidates: ", offer.count("a=candidate:"), "  bytes ", offer.length())
	var answer: String = await host.answer(offer)
	print("answer candidates: ", answer.count("a=candidate:"), "  bytes ", answer.length())
	print("accept answer: ", guest.accept_answer(answer))
	var got := {"state": 0, "ctl": ""}
	host.state.connect(func(p: PackedByteArray) -> void: got.state = p.size())
	host.control.connect(func(m: Dictionary) -> void: got.ctl = str(m))
	var t := 0.0
	var sent := false
	while t < 10.0:
		guest.poll()
		host.poll()
		if guest.is_open and host.is_open and not sent:
			sent = true
			var buf := PackedByteArray()
			buf.resize(48)
			guest.send_state(buf)
			guest.send_control({"t": "hello", "name": "Test"})
		if got.state > 0 and got.ctl != "":
			break
		await process_frame
		t += 0.016
	print("open guest=%s host=%s  state bytes=%d  ctl=%s  after %.1fs" % [guest.is_open, host.is_open, got.state, got.ctl, t])
	guest.close()
	host.close()
	quit(0 if got.state == 48 and got.ctl != "" else 1)
