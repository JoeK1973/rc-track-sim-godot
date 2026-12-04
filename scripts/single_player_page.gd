## Single player: pick a track (this computer, your website tracks or public
## tracks), open or timed practice, speed class, setup sheet, then Start.
## A page of the in-app menu, so it works on the desktop and on the VR panel.
extends VBoxContainer

const CarPhysics = preload("res://scripts/car_physics.gd")
const UiStyle = preload("res://scripts/ui_style.gd")
const AiDriver = preload("res://scripts/ai_driver.gd")

## "start" ({track, mode, minutes, speed_class, ghost, ai, skill, race_laps,
## leaderboard (a website track: laps count for its lap records)}), "leaderboard" (track), "host" (the same, to host an
## online room), "prefs" (the choices, to remember), "open_file", "sign_in",
## "setup", "back".
signal request(what: String, arg)

const SOURCES := {"local": "This computer", "mine": "My tracks", "public": "Public tracks"}
const DIM := Color(0.62, 0.64, 0.68)
const MINUTES := [1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 15, 20, 30]

var client # FirebaseClient
var local_tracks: Array = []
var prefs := {"source": "local", "mode": "open", "minutes": 5, "speed_class": "club", "ghost": true, "ai": 3, "skill": "medium", "race_laps": 5}
const RACE_LAPS := [3, 5, 8, 10, 15, 20]
## Picking the track for an online room: Start becomes "Host room".
var host_mode := false
## ... for a race meeting: hosting opens straight into the meeting setup.
var meeting := false

var _online := {"mine": null, "public": null} # fetched lists (null = not yet)
var _shown: Array = [] # tracks in the list, in order
var _loading := ""
var _status_text := ""
var _source_buttons := {}
var _mode_buttons := {}
var _class_buttons := {}
var _list: ItemList
var _search: LineEdit
var _status: Label
var _sign_in: Button
var _open_file: Button
var _refresh: Button
var _minutes: Label
var _minutes_row: HBoxContainer
var _start: Button
var _board: Button
var _top: HBoxContainer # the header
var _mode_row: HBoxContainer
var _detail_caption: Label
var _ghost: Button
var _race_row: HBoxContainer
var _race_laps: Label
var _ai_count: Label
var _skill_buttons := {}


func _ready() -> void:
	add_theme_constant_override("separation", 14)
	_top = UiStyle.header(self, "Single player", "steering-wheel", func() -> void: request.emit("back", null))

	# The track: where from, then the list.
	var track_card := UiStyle.card(self, 14)
	track_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var tc := VBoxContainer.new()
	tc.add_theme_constant_override("separation", 10)
	track_card.add_child(tc)
	var src := _row(tc)
	src.add_child(_caption("Track"))
	for key in SOURCES:
		var b := _button(SOURCES[key], func() -> void: _set_source(key), src)
		b.toggle_mode = true
		_source_buttons[key] = b

	var tools := _row(tc)
	_search = LineEdit.new()
	_search.placeholder_text = "Search by track or creator"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String) -> void: _fill_list())
	tools.add_child(_search)
	_open_file = _button("Open track file…", func() -> void: request.emit("open_file", null), tools)
	_refresh = _button("Refresh", func() -> void: _fetch(prefs.source), tools)
	_refresh.icon = UiStyle.icon("refresh")
	_sign_in = _button("Sign in…", func() -> void: request.emit("sign_in", null), tools)
	_sign_in.icon = UiStyle.icon("login")

	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(0, 160)
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_list.item_selected.connect(func(_i: int) -> void: _update_start())
	_list.item_activated.connect(func(_i: int) -> void: _start_pressed())
	tc.add_child(_list)
	_status = _label("", 17, DIM)
	tc.add_child(_status)

	# The session.
	var session_card := UiStyle.card(self, 14)
	var sc := VBoxContainer.new()
	sc.add_theme_constant_override("separation", 10)
	session_card.add_child(sc)
	var mode := _row(sc)
	_mode_row = mode
	mode.add_child(_caption("Session"))
	for m in [["open", "Open practice"], ["timed", "Timed practice"], ["race", "Race vs AI"]]:
		var b := _button(m[1], func() -> void: _set_pref("mode", m[0]), mode)
		b.toggle_mode = true
		_mode_buttons[m[0]] = b
	# What the chosen session needs: the time, or the race; the ghost in practice.
	var detail := _row(sc)
	_detail_caption = _caption("Length")
	detail.add_child(_detail_caption)
	_minutes_row = HBoxContainer.new()
	_minutes_row.add_theme_constant_override("separation", 4)
	detail.add_child(_minutes_row)
	_button("−", func() -> void: _step_minutes(-1), _minutes_row)
	_minutes = _value_label()
	_minutes_row.add_child(_minutes)
	_button("+", func() -> void: _step_minutes(1), _minutes_row)
	_race_row = HBoxContainer.new()
	_race_row.add_theme_constant_override("separation", 4)
	detail.add_child(_race_row)
	_button("−", func() -> void: _step_list("race_laps", RACE_LAPS, -1), _race_row)
	_race_laps = _value_label()
	_race_row.add_child(_race_laps)
	_button("+", func() -> void: _step_list("race_laps", RACE_LAPS, 1), _race_row)
	var g := Control.new()
	g.custom_minimum_size = Vector2(14, 0)
	_race_row.add_child(g)
	_button("−", func() -> void: _step_list("ai", [1, 2, 3, 4, 5], -1), _race_row)
	_ai_count = _value_label()
	_race_row.add_child(_ai_count)
	_button("+", func() -> void: _step_list("ai", [1, 2, 3, 4, 5], 1), _race_row)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_child(spacer)
	_ghost = _button("", func() -> void: _set_pref("ghost", not prefs.ghost), detail)
	_ghost.tooltip_text = "Race a see-through replay of your best lap on this track"
	for k in AiDriver.SKILLS:
		var b := _button(AiDriver.SKILLS[k].label, func() -> void: _set_pref("skill", k), detail)
		b.toggle_mode = true
		_skill_buttons[k] = b

	var cls := _row(sc)
	cls.add_child(_caption("Speed class"))
	for c in ["beginner", "club", "modified"]:
		var b := _button(CarPhysics.SPEED_CLASSES[c].label, func() -> void: _set_pref("speed_class", c), cls)
		b.toggle_mode = true
		_class_buttons[c] = b

	var bottom := _row(self)
	var setup := _button("Setup sheet…", func() -> void: request.emit("setup", null), bottom)
	setup.icon = UiStyle.icon("tool")
	setup.custom_minimum_size = Vector2(0, 56)
	_board = _button("Leaderboard…", func() -> void:
		if _selected_track() != null:
			request.emit("leaderboard", _selected_track()), bottom)
	_board.icon = UiStyle.icon("trophy")
	_board.custom_minimum_size = Vector2(0, 56)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(gap)
	_start = UiStyle.primary(_button("Start", _start_pressed, bottom), "player-play")
	_start.custom_minimum_size = Vector2(240, 56)
	refresh()


func _label(text: String, size := 20, color := Color(0.92, 0.92, 0.92)) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _value_label() -> Label:
	var l := _label("", 22, Color.WHITE)
	l.add_theme_font_override("font", UiStyle.FONT_BOLD)
	l.custom_minimum_size = Vector2(80, 0)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	return l


func _step_list(key: String, values: Array, dir: int) -> void:
	var i := values.find(int(prefs[key]))
	if i < 0:
		i = 0
	_set_pref(key, values[clampi(i + dir, 0, values.size() - 1)])


func _caption(text: String) -> Label:
	var l := UiStyle.section(text)
	l.custom_minimum_size = Vector2(130, 0)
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


## Shows the current choices and track list (on open, and after sign-in).
func refresh() -> void:
	if not is_node_ready():
		return
	for key in _source_buttons:
		_source_buttons[key].set_pressed_no_signal(key == prefs.source)
	for key in _mode_buttons:
		_mode_buttons[key].set_pressed_no_signal(key == prefs.mode)
	for key in _class_buttons:
		_class_buttons[key].set_pressed_no_signal(key == prefs.speed_class)
	UiStyle.set_title(_top, ("Race meeting: pick the track" if meeting else "Host a room: pick the track") if host_mode else "Single player")
	_start.text = ("Open the meeting" if meeting else "Host room") if host_mode else ("Race" if prefs.mode == "race" else "Start")
	_start.icon = UiStyle.icon("flag" if host_mode and meeting else ("users" if host_mode else "player-play"))
	_mode_row.visible = not host_mode
	_detail_caption.get_parent().visible = not host_mode
	_minutes.text = "%d min" % int(prefs.minutes)
	var racing: bool = prefs.mode == "race"
	_minutes_row.visible = prefs.mode == "timed"
	_race_row.visible = racing
	_detail_caption.text = "RACE" if racing else ("LENGTH" if prefs.mode == "timed" else "GHOST CAR")
	_race_laps.text = "%d laps" % int(prefs.race_laps)
	_ai_count.text = "%d car%s" % [int(prefs.ai), "" if int(prefs.ai) == 1 else "s"]
	_ghost.visible = not racing
	_ghost.text = "Ghost: " + ("On" if prefs.ghost else "Off")
	_ghost.icon = UiStyle.icon("user")
	for key in _skill_buttons:
		_skill_buttons[key].visible = racing
		_skill_buttons[key].set_pressed_no_signal(key == prefs.skill)
	var online: bool = prefs.source != "local"
	var signed_in: bool = client != null and client.is_signed_in()
	_search.visible = online
	_open_file.visible = not online
	_refresh.visible = online and signed_in
	_sign_in.visible = online and not signed_in
	if online and signed_in and _online[prefs.source] == null and _loading != prefs.source:
		_fetch(prefs.source)
	_fill_list()


## Forget fetched lists (after signing in or out).
func clear_online() -> void:
	_online = {"mine": null, "public": null}
	_status_text = ""


func _set_source(key: String) -> void:
	_set_pref("source", key)


func _set_pref(key: String, value) -> void:
	prefs[key] = value
	request.emit("prefs", prefs)
	refresh()


func _step_minutes(dir: int) -> void:
	var i := MINUTES.find(int(prefs.minutes))
	if i < 0:
		i = MINUTES.find(5)
	_set_pref("minutes", MINUTES[clampi(i + dir, 0, MINUTES.size() - 1)])


func _fetch(which: String) -> void:
	if client == null or not client.is_signed_in():
		return
	_loading = which
	_status_text = "Loading…"
	_fill_list()
	var result: Dictionary = await client.fetch_tracks(which)
	_loading = ""
	_online[which] = result.tracks
	_status_text = result.error
	if prefs.source == which:
		_fill_list()


func _fill_list() -> void:
	var previous = _selected_track()
	_list.clear()
	_shown = []
	var signed_in: bool = client != null and client.is_signed_in()
	var text := ""
	if prefs.source == "local":
		_shown = local_tracks
		text = "Your designs from the track designer and the tracks in the open file. Open a JSON exported from the website, or sign in to use your website tracks."
	elif not signed_in:
		text = "Sign in with your rc-track-sim account (the website's) to drive your own tracks and everyone's public ones."
	elif _loading == prefs.source:
		text = "Loading…"
	else:
		var all = _online[prefs.source]
		var q := _search.text.strip_edges().to_lower()
		for t in (all if all != null else []):
			if q == "" or str(t.name).to_lower().contains(q) or str(t.owner).to_lower().contains(q):
				_shown.append(t)
		if all != null:
			text = "%d track%s" % [_shown.size(), "" if _shown.size() == 1 else "s"]
			if all.is_empty():
				text = "No tracks yet: design one on the website." if prefs.source == "mine" else "No public tracks yet."
		if _status_text != "":
			text += "   " + _status_text
	for t in _shown:
		var track_name: String = t.name if str(t.name).strip_edges() != "" else "(unnamed track)"
		var line := "%s   %s × %s m" % [track_name, str(snappedf(t.trackLength, 0.01)), str(snappedf(t.trackWidth, 0.01))]
		if prefs.source == "public" and str(t.get("owner", "")) != "":
			line += "   by " + str(t.owner)
		if t.get("official", false):
			line += "   ★ official" + (" (%s)" % t.club if str(t.get("club", "")) != "" else "")
		_list.add_item(line)
	_status.text = text
	# Keep the selection (same track) or pick the first.
	var pick := 0
	for i in _shown.size():
		if previous != null and _shown[i] == previous:
			pick = i
	if not _shown.is_empty():
		_list.select(pick)
		_list.ensure_current_is_visible()
	_update_start()


func _selected_track():
	var sel := _list.get_selected_items() if _list != null else PackedInt32Array()
	if sel.is_empty() or sel[0] >= _shown.size():
		return null
	return _shown[sel[0]]


func _update_start() -> void:
	_start.disabled = _selected_track() == null
	_board.visible = prefs.source != "local" and not host_mode
	_board.disabled = _selected_track() == null or str(_selected_track().get("id", "")) == ""


func _start_pressed() -> void:
	var t = _selected_track()
	if t == null:
		return
	request.emit("host" if host_mode else "start", {"track": t, "mode": prefs.mode, "minutes": int(prefs.minutes), "speed_class": prefs.speed_class, "meeting": host_mode and meeting,
		"leaderboard": prefs.source != "local" and str(t.get("id", "")) != "",
		"ghost": bool(prefs.ghost), "ai": int(prefs.ai), "skill": str(prefs.skill), "race_laps": int(prefs.race_laps)})
