## Multiplayer: private online rooms shared with the website (port of the
## website's components/drive/OnlinePanel.tsx). Host a room on a track (picked
## on the single player page) or join one with its code; then the lobby, laps,
## start, standings and results. A page of the in-app menu (desktop and VR).
extends VBoxContainer

const UiStyle = preload("res://scripts/ui_style.gd")

## "back", "sign_in", "host" (pick a track to host on), "host_meeting" (the
## same, opening straight into race meeting setup), "join" (code),
## "leave", "start_race", "laps" (n), "lobby", "drive", "event" (the race
## event page), "results" (saved race events)
signal request(what: String, arg)

const DIM := Color(0.62, 0.64, 0.68)
const INVITE_URL := "https://rc-track-sim.vercel.app/race?room=%s"
const LINK_LABELS := {
	"waiting": "waiting for the host to answer…",
	"answering": "answering…",
	"connecting": "connecting…",
	"connected": "connected ✓",
	"failed": "couldn't connect ✕",
}

var client # FirebaseClient
var race # OnlineRace, while in a room
var busy := false
var error := ""

var _out: VBoxContainer # not in a room
var _in: VBoxContainer # in a room
var _signed_out: Label
var _sign_in: Button
var _host: Button
var _code: LineEdit
var _meeting: Button
var _meeting_hint: Label
var _join: Button
var _status: Label
var _room_code: Label
var _room_track: Label
var _invite: Label
var _copy: Button
var _phase: Label
var _people: RichTextLabel
var _laps_row: HBoxContainer
var _laps: Label
var _start: Button
var _lobby: Button
var _message: Label
var _drive: Button
var _event: Button
var _results: Button


func _ready() -> void:
	add_theme_constant_override("separation", 10)
	UiStyle.header(self, "Multiplayer", "users", func() -> void: request.emit("back", null))

	# Not in a room ---------------------------------------------------------------------
	_out = VBoxContainer.new()
	_out.add_theme_constant_override("separation", 14)
	add_child(_out)
	_out.add_child(_label("Race friends in a private room, on the desktop, in VR or on the website. The host picks the track; everyone else joins with the room code (or the website's invite link).", 19, DIM))
	_signed_out = _label("Sign in with your rc-track-sim account to host or join a room. Each driver needs their own account.", 19)
	_out.add_child(_signed_out)
	_sign_in = UiStyle.primary(_button("Sign in…", func() -> void: request.emit("sign_in", null), _row(_out)), "login")
	_sign_in.custom_minimum_size = Vector2(220, 52)
	var tiles := _row(_out)
	tiles.add_theme_constant_override("separation", 20)
	_host = UiStyle.tile(tiles, "Host a room", "Pick a track, share the code", "users", "tile_multi",
		func() -> void: request.emit("host", null), Vector2(378, 170))
	_meeting = UiStyle.tile(tiles, "Host a race meeting", "Heats, qualifying, A to Z finals", "flag", "tile_single",
		func() -> void: request.emit("host_meeting", null), Vector2(378, 170))
	_meeting_hint = _label("A race meeting room opens at once with its code to give your drivers; set up the meeting while they join.", 17, DIM)
	_out.add_child(_meeting_hint)
	var join_card := UiStyle.card(_out, 14)
	var j := _row(join_card)
	j.add_theme_constant_override("separation", 12)
	var jc := UiStyle.section("Join a room")
	jc.custom_minimum_size = Vector2(130, 0)
	j.add_child(jc)
	_code = LineEdit.new()
	_code.placeholder_text = "Room code"
	_code.max_length = 6
	_code.custom_minimum_size = Vector2(220, 0)
	_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code.add_theme_font_override("font", UiStyle.FONT_BOLD)
	_code.add_theme_font_size_override("font_size", 26)
	_code.text_changed.connect(func(t: String) -> void:
		var caret := _code.caret_column
		_code.text = t.to_upper()
		_code.caret_column = caret
		_update_join())
	_code.text_submitted.connect(func(_t: String) -> void: _join_pressed())
	j.add_child(_code)
	_join = UiStyle.primary(_button("Join", _join_pressed, j), "login")
	_join.custom_minimum_size = Vector2(150, 0)
	_status = _label("", 18, Color(1.0, 0.72, 0.45))
	_out.add_child(_status)
	_results = _button("Results…", func() -> void: request.emit("results", null), _row(_out))
	_results.icon = UiStyle.icon("trophy")

	# In a room ---------------------------------------------------------------------------
	_in = VBoxContainer.new()
	_in.add_theme_constant_override("separation", 10)
	_in.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_in)
	var code_row := _row(_in)
	_room_code = _label("", 40, UiStyle.ACCENT_TEXT)
	_room_code.add_theme_font_override("font", UiStyle.FONT_BOLD)
	_room_code.autowrap_mode = TextServer.AUTOWRAP_OFF
	code_row.add_child(_room_code)
	_room_track = _label("", 19, DIM)
	_room_track.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_room_track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	code_row.add_child(_room_track)
	var inv := _row(_in)
	_invite = _label("", 17, DIM)
	_invite.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_invite.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inv.add_child(_invite)
	_copy = _button("Copy invite link", func() -> void:
		DisplayServer.clipboard_set(INVITE_URL % race.connection.code)
		_copy.text = "Copied ✓", inv)
	_phase = _label("", 22, Color.WHITE)
	_in.add_child(_phase)
	_people = RichTextLabel.new()
	_people.bbcode_enabled = true
	_people.fit_content = false
	_people.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_people.custom_minimum_size = Vector2(0, 180)
	_people.add_theme_font_size_override("normal_font_size", 20)
	_people.add_theme_font_size_override("bold_font_size", 20)
	_in.add_child(_people)
	_laps_row = _row(_in)
	var laps_caption := _label("Race laps", 18, DIM)
	laps_caption.autowrap_mode = TextServer.AUTOWRAP_OFF
	laps_caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_laps_row.add_child(laps_caption)
	_button("−", func() -> void: _step_laps(-1), _laps_row)
	_laps = _label("", 20)
	_laps.custom_minimum_size = Vector2(60, 0)
	_laps.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_laps.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_laps_row.add_child(_laps)
	_button("+", func() -> void: _step_laps(1), _laps_row)
	_message = _label("", 18, Color(1.0, 0.72, 0.45))
	_in.add_child(_message)
	var bottom := _row(_in)
	_button("Leave room", func() -> void: request.emit("leave", null), bottom)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(gap)
	_event = _button("Race event…", func() -> void: request.emit("event", null), bottom)
	_lobby = _button("Back to lobby", func() -> void: request.emit("lobby", null), bottom)
	_drive = _button("Drive", func() -> void: request.emit("drive", null), bottom)
	_start = UiStyle.primary(_button("Start race", func() -> void: request.emit("start_race", null), bottom), "flag")
	_start.custom_minimum_size = Vector2(180, 0)
	refresh()


func _label(text: String, size := 20, color := Color(0.92, 0.92, 0.92)) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _button(text: String, on_press: Callable, parent: Control) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b


func _row(parent: Control) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 8)
	parent.add_child(r)
	return r


func _join_pressed() -> void:
	if not _join.disabled:
		request.emit("join", _code.text)


func _update_join() -> void:
	_join.disabled = busy or _code.text.length() != 6


func _step_laps(dir: int) -> void:
	var options: Array = race.LAP_OPTIONS
	var i := options.find(race.laps)
	if i < 0:
		i = options.find(5)
	request.emit("laps", options[clampi(i + dir, 0, options.size() - 1)])


static func format_time(seconds) -> String:
	if seconds == null or not is_finite(float(seconds)):
		return "--"
	var minutes := int(floor(float(seconds) / 60.0))
	var rest := float(seconds) - minutes * 60
	return ("%d:%06.3f" % [minutes, rest]) if minutes > 0 else ("%.3f" % rest)


## Shows the current state (call when anything changes).
func refresh() -> void:
	if not is_node_ready():
		return
	var signed_in: bool = client != null and client.is_signed_in()
	_out.visible = race == null
	_in.visible = race != null
	if race == null:
		_signed_out.visible = not signed_in
		_sign_in.visible = not signed_in
		_host.get_parent().visible = signed_in
		_host.disabled = busy
		_meeting.visible = signed_in
		_meeting.disabled = busy
		_host.get_meta("update").call()
		_meeting.get_meta("update").call()
		_meeting_hint.visible = signed_in
		_code.editable = signed_in and not busy
		_status.text = "Working…" if busy and error == "" else error
		_results.visible = signed_in
		_update_join()
		return
	var host: bool = race.is_host()
	_room_code.text = "Room " + race.connection.code
	_room_track.text = "on " + (str(race.track.get("name", "")) if str(race.track.get("name", "")).strip_edges() != "" else "an unnamed track")
	_invite.text = "Website invite: " + INVITE_URL % race.connection.code
	if not _copy.text.begins_with("Copy"):
		get_tree().create_timer(2.0).timeout.connect(func() -> void: _copy.text = "Copy invite link")
	match race.phase:
		"lobby":
			if host:
				_phase.text = "Lobby · %d driver%s. Start when everyone's in." % [race.players.size(), "" if race.players.size() == 1 else "s"]
			elif not race.connected:
				_phase.text = "Connecting to the host…"
			else:
				_phase.text = "Lobby · waiting for the host to start the race (%d laps)" % race.laps
		"countdown":
			_phase.text = "Race starting…"
		"racing":
			_phase.text = "Racing · %d laps" % race.laps
		"results":
			_phase.text = "Results"
	var t := ""
	if race.phase == "lobby":
		for p in race.sorted_players():
			var tags := ""
			if p.id == race.connection.host_id:
				tags += "  [color=#a0a4aa](host)[/color]"
			if p.id == race.self_id:
				tags += "  [color=#ffb066](you)[/color]"
			t += "● %s%s\n" % [str(p.name), tags]
		for id in race.link_info:
			var info: Dictionary = race.link_info[id]
			if info.status != "connected":
				t += "[color=#a0a4aa]%s: %s[/color]\n" % [info.name, LINK_LABELS.get(info.status, info.status)]
	else:
		var pos := 1
		for row in race.standings:
			var name_text := str(row.name)
			if row.self:
				name_text = "[b]%s[/b]" % name_text
			var detail := ("finished  " + format_time(row.time)) if row.finished else ("%d lap%s" % [row.laps, "" if row.laps == 1 else "s"])
			t += "P%d   %s   [color=#a0a4aa]%s[/color]\n" % [pos, name_text, detail]
			pos += 1
	_people.text = t
	var in_event: bool = race.event != null
	_event.text = ("Race event: " + {"setup": "setting up", "seeding": "seeding", "qualifying": "qualifying", "break": "break",
		"finals": "finals", "done": "results"}.get(race.event.stage, "") + "…") if in_event else "Race event…"
	_event.visible = host or in_event
	_laps_row.visible = host and race.phase == "lobby" and not in_event
	_laps.text = str(race.laps)
	_start.visible = host and race.phase == "lobby" and not in_event
	_lobby.visible = host and race.phase == "results"
	_drive.text = "Back to the car" if race.phase in ["countdown", "racing"] else "Drive"
	_message.text = race.message
