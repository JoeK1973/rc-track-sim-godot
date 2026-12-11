## Single player: the chosen track up top (name, details and a map), then
## three steps side by side (session, its options, car class) and Race.
## "Change track" swaps the steps for the track browser (this computer, your
## website tracks or public tracks). A page of the in-app menu, so it works on
## the desktop and on the VR panel.
extends VBoxContainer

const CarPhysics = preload("res://scripts/car_physics.gd")
const UiStyle = preload("res://scripts/ui_style.gd")
const AiDriver = preload("res://scripts/ai_driver.gd")
const TrackMap = preload("res://scripts/track_map.gd")

## "start" ({track, mode, minutes, speed_class, ghost, ai, skill, race_laps,
## leaderboard (a website track: laps count for its lap records)}), "leaderboard" (track), "host" (the same, to host an
## online room), "prefs" (the choices, to remember), "open_file", "sign_in",
## "setup", "back".
signal request(what: String, arg)

const SOURCES := {"local": "This computer", "mine": "My tracks", "public": "Public tracks"}
const DIM := Color(0.62, 0.64, 0.68)
const FAINT := Color(0.5, 0.53, 0.58)
const MINUTES := [1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 15, 20, 30]
const RACE_LAPS := [3, 5, 8, 10, 15, 20]
const AI_COUNTS := [1, 2, 3, 4, 5]
const MODES := [["open", "Open practice", "road"], ["timed", "Timed practice", "stopwatch"], ["race", "Race vs AI", "flag"]]
const CLASSES := ["beginner", "club", "modified"]

var client # FirebaseClient
var local_tracks: Array = []
var prefs := {"source": "local", "mode": "open", "minutes": 5, "speed_class": "club", "ghost": true, "ai": 3, "skill": "medium", "race_laps": 5}
## Picking the track for an online room: Start becomes "Host room".
var host_mode := false
## ... for a race meeting: hosting opens straight into the meeting setup.
var meeting := false

var _online := {"mine": null, "public": null} # fetched lists (null = not yet)
var _shown: Array = [] # tracks in the list, in order
var _loading := ""
var _status_text := ""
var _browsing := false # the track browser is showing instead of the steps

var _top: HBoxContainer # the header
# Hero
var _source_caption: Label
var _name: Label
var _details: Label
var _map: Control
var _change: Button
# Browser
var _browser: VBoxContainer
var _sources: PanelContainer
var _list: ItemList
var _search: LineEdit
var _status: Label
var _sign_in: Button
var _open_file: Button
var _refresh: Button
var _done: Button
# Steps
var _steps: HBoxContainer
var _session_card: PanelContainer
var _options_card: PanelContainer
var _options_title: Label
var _mode_buttons := {}
var _class_buttons := {}
var _laps_row: HBoxContainer
var _laps: Label
var _ai_row: HBoxContainer
var _ai_count: Label
var _skill_row: HBoxContainer
var _skill: PanelContainer
var _minutes_row: HBoxContainer
var _minutes: Label
var _ghost_row: HBoxContainer
var _ghost: TextureButton
# Bottom
var _start: Button
var _board: Button


func _ready() -> void:
	add_theme_constant_override("separation", 14)
	_top = UiStyle.header(self, "Single player", "steering-wheel", func() -> void: request.emit("back", null))
	_build_hero()
	_build_browser()
	_build_steps()
	_build_bottom()
	refresh()


# --- The chosen track ------------------------------------------------------------------

func _build_hero() -> void:
	var hero := HBoxContainer.new()
	hero.add_theme_constant_override("separation", 18)
	hero.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(hero)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 4)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hero.add_child(left)
	_source_caption = UiStyle.section("Track", 15)
	left.add_child(_source_caption)
	_name = Label.new()
	_name.add_theme_font_override("font", UiStyle.FONT_BOLD)
	_name.add_theme_font_size_override("font_size", 46)
	_name.add_theme_color_override("font_color", Color.WHITE)
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_name.max_lines_visible = 2
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	left.add_child(_name)
	_details = _label("", 19, DIM)
	left.add_child(_details)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 8)
	left.add_child(gap)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	left.add_child(row)
	_change = _button("Change track", _toggle_browser, row)
	_change.icon = UiStyle.icon("list")
	# The map, in a dark well.
	var well := PanelContainer.new()
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.04, 0.045, 0.06, 0.85)
	s.set_corner_radius_all(14)
	s.set_border_width_all(1)
	s.border_color = UiStyle.LINE
	well.add_theme_stylebox_override("panel", s)
	well.custom_minimum_size = Vector2(390, 0)
	hero.add_child(well)
	_map = TrackMap.new()
	_map.custom_minimum_size = Vector2(390, 250)
	well.add_child(_map)


func _toggle_browser() -> void:
	_browsing = not _browsing
	refresh()
	if _browsing and _search.visible:
		_search.grab_focus()


# --- Track browser ----------------------------------------------------------------------

func _build_browser() -> void:
	_browser = VBoxContainer.new()
	_browser.add_theme_constant_override("separation", 10)
	_browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_browser)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	_browser.add_child(top)
	_sources = UiStyle.segmented(SOURCES.values(), func(i: int) -> void: _set_pref("source", SOURCES.keys()[i]))
	top.add_child(_sources)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)
	_done = UiStyle.primary(_button("Done", _toggle_browser, top), "player-play")
	_done.icon = null
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 8)
	_browser.add_child(tools)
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
	_list.custom_minimum_size = Vector2(0, 120)
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_list.item_selected.connect(func(_i: int) -> void: _show_track())
	_list.item_activated.connect(func(_i: int) -> void:
		_browsing = false
		refresh())
	_browser.add_child(_list)
	_status = _label("", 17, DIM)
	_browser.add_child(_status)


# --- Steps -----------------------------------------------------------------------------

func _build_steps() -> void:
	_steps = HBoxContainer.new()
	_steps.add_theme_constant_override("separation", 12)
	add_child(_steps)

	# 1 Session
	_session_card = _step_card(1, "Session")
	var col: VBoxContainer = _session_card.get_meta("body")
	for m in MODES:
		var b := _choice(m[1], m[2], func() -> void: _set_pref("mode", m[0]))
		col.add_child(b)
		_mode_buttons[m[0]] = b

	# 2 Options for the session
	_options_card = _step_card(2, "Race")
	_options_title = _options_card.get_meta("title")
	col = _options_card.get_meta("body")
	var laps_box := _stepper(func(d: int) -> void: _step_list("race_laps", RACE_LAPS, d))
	_laps = laps_box.get_meta("value")
	_laps_row = _option_row(col, "Laps", laps_box)
	var ai_box := _stepper(func(d: int) -> void: _step_list("ai", AI_COUNTS, d))
	_ai_count = ai_box.get_meta("value")
	_ai_row = _option_row(col, "Opponents", ai_box)
	var labels: Array = []
	for k in AiDriver.SKILLS:
		labels.append(AiDriver.SKILLS[k].label)
	_skill = UiStyle.segmented(labels, func(i: int) -> void: _set_pref("skill", AiDriver.SKILLS.keys()[i]))
	_skill_row = _option_row(col, "AI", _skill)
	var min_box := _stepper(func(d: int) -> void: _step_list("minutes", MINUTES, d))
	_minutes = min_box.get_meta("value")
	_minutes_row = _option_row(col, "Length", min_box)
	_ghost = UiStyle.switch(func(on: bool) -> void: _set_pref("ghost", on))
	_ghost_row = _option_row(col, "Ghost car", _ghost)
	_ghost_row.tooltip_text = "Race a see-through replay of your best lap on this track"

	# 3 Car class
	var cls := _step_card(3, "Car class")
	col = cls.get_meta("body")
	for c in CLASSES:
		var info: Dictionary = CarPhysics.SPEED_CLASSES[c]
		var label: String = str(info.label).get_slice(" (", 0)
		var b := _choice("", "", func() -> void: _set_pref("speed_class", c))
		_two_lines(b, label, "%dkV · top %d km/h" % [int(info.kv), roundi(float(info.maxSpeed) * 3.6)])
		col.add_child(b)
		_class_buttons[c] = b


## A numbered step card; its meta "body" is the column to fill, "title" the heading.
func _step_card(n: int, title: String) -> PanelContainer:
	var card := UiStyle.card(_steps, 14)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_stretch_ratio = 1.0
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	card.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	col.add_child(head)
	var num := PanelContainer.new()
	var ns := StyleBoxFlat.new()
	ns.bg_color = UiStyle.ACCENT
	ns.set_corner_radius_all(14)
	ns.content_margin_left = 9
	ns.content_margin_right = 9
	num.add_theme_stylebox_override("panel", ns)
	num.custom_minimum_size = Vector2(28, 28)
	num.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var nl := Label.new()
	nl.text = str(n)
	nl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	nl.add_theme_font_override("font", UiStyle.FONT_BOLD)
	nl.add_theme_font_size_override("font_size", 18)
	nl.add_theme_color_override("font_color", Color(0.1, 0.06, 0.02))
	num.add_child(nl)
	head.add_child(num)
	var t := UiStyle.section(title, 17)
	t.add_theme_color_override("font_color", Color.WHITE)
	head.add_child(t)
	card.set_meta("body", col)
	card.set_meta("title", t)
	return card


## A full-width choice in a step card: dark, orange outline when chosen.
func _choice(text: String, icon_name: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_ALL
	b.custom_minimum_size = Vector2(0, 58)
	b.add_theme_font_override("font", UiStyle.FONT_BOLD)
	b.add_theme_font_size_override("font_size", 20)
	if icon_name != "":
		b.icon = UiStyle.icon(icon_name)
	var n := StyleBoxFlat.new()
	n.bg_color = Color(0.1, 0.11, 0.135)
	n.set_corner_radius_all(9)
	n.set_border_width_all(1)
	n.border_color = UiStyle.LINE
	n.content_margin_left = 12
	n.content_margin_right = 12
	var h := n.duplicate()
	h.border_color = Color(UiStyle.ACCENT, 0.5)
	var on := n.duplicate()
	on.bg_color = Color(0.2, 0.13, 0.07)
	on.border_color = UiStyle.ACCENT
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", on)
	b.add_theme_stylebox_override("hover_pressed", on)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("icon_pressed_color", UiStyle.ACCENT_TEXT)
	b.add_theme_color_override("icon_hover_pressed_color", UiStyle.ACCENT_TEXT)
	b.pressed.connect(on_press)
	return b


## A bold name over a small orange line, inside a _choice() with no text.
func _two_lines(b: Button, title: String, sub: String) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", -4)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 12
	box.offset_right = -12
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(box)
	var t := Label.new()
	t.text = title
	t.add_theme_font_override("font", UiStyle.FONT_BOLD)
	t.add_theme_font_size_override("font_size", 20)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(t)
	var l := Label.new()
	l.text = sub
	l.add_theme_font_size_override("font_size", 16)
	l.add_theme_color_override("font_color", UiStyle.ACCENT_TEXT)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(l)


## − value + in one well; on_step(-1 or 1). Its meta "value" is the Label.
func _stepper(on_step: Callable) -> PanelContainer:
	var well := PanelContainer.new()
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.055, 0.06, 0.075)
	s.set_corner_radius_all(9)
	s.set_border_width_all(1)
	s.border_color = UiStyle.LINE
	s.set_content_margin_all(2)
	well.add_theme_stylebox_override("panel", s)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	well.add_child(row)
	var flat := StyleBoxFlat.new()
	flat.bg_color = Color(0, 0, 0, 0)
	flat.set_corner_radius_all(7)
	var hov := flat.duplicate()
	hov.bg_color = Color(1, 1, 1, 0.06)
	var v := Label.new()
	v.custom_minimum_size = Vector2(68, 0)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_theme_font_override("font", UiStyle.FONT_BOLD)
	v.add_theme_font_size_override("font_size", 20)
	for d in [-1, 1]:
		var b := Button.new()
		b.text = "−" if d < 0 else "+"
		b.custom_minimum_size = Vector2(34, 34)
		b.focus_mode = Control.FOCUS_ALL
		for st in ["normal", "pressed"]:
			b.add_theme_stylebox_override(st, flat)
		b.add_theme_stylebox_override("hover", hov)
		b.add_theme_color_override("font_color", DIM)
		var dd: int = d
		b.pressed.connect(func() -> void: on_step.call(dd))
		row.add_child(b)
		if d < 0:
			row.add_child(v)
	well.set_meta("value", v)
	return well


func _option_row(col: VBoxContainer, title: String, control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.custom_minimum_size = Vector2(0, 40)
	col.add_child(row)
	var l := UiStyle.section(title, 15)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(control)
	return row


# --- Bottom ------------------------------------------------------------------------------

func _build_bottom() -> void:
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 8)
	add_child(bottom)
	var setup := _button("Setup sheet", func() -> void: request.emit("setup", null), bottom)
	setup.icon = UiStyle.icon("tool")
	setup.custom_minimum_size = Vector2(0, 52)
	_board = _button("Leaderboard", func() -> void:
		if _selected_track() != null:
			request.emit("leaderboard", _selected_track()), bottom)
	_board.icon = UiStyle.icon("trophy")
	_board.custom_minimum_size = Vector2(0, 52)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(gap)
	_start = UiStyle.primary(_button("Start", _start_pressed, bottom), "player-play")
	_start.custom_minimum_size = Vector2(240, 58)
	_start.add_theme_font_size_override("font_size", 26)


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


func _step_list(key: String, values: Array, dir: int) -> void:
	var i := values.find(int(prefs[key]))
	if i < 0:
		i = values.find(5) if values.has(5) else 0
	_set_pref(key, values[clampi(i + dir, 0, values.size() - 1)])


# --- State ---------------------------------------------------------------------------------

## Shows the current choices and track list (on open, and after sign-in).
func refresh() -> void:
	if not is_node_ready():
		return
	UiStyle.set_title(_top, ("Race meeting: pick the track" if meeting else "Host a room: pick the track") if host_mode else "Single player")
	UiStyle.segmented_select(_sources, SOURCES.keys().find(prefs.source))
	for key in _mode_buttons:
		_mode_buttons[key].set_pressed_no_signal(key == prefs.mode)
	for key in _class_buttons:
		_class_buttons[key].set_pressed_no_signal(key == prefs.speed_class)
	var racing: bool = prefs.mode == "race"
	_session_card.visible = not host_mode
	_options_card.visible = not host_mode
	_options_title.text = ("Race" if racing else ("Timed" if prefs.mode == "timed" else "Practice")).to_upper()
	_laps_row.visible = racing
	_ai_row.visible = racing
	_skill_row.visible = racing
	_minutes_row.visible = prefs.mode == "timed"
	_ghost_row.visible = not racing
	_laps.text = "%d laps" % int(prefs.race_laps)
	_ai_count.text = "%d car%s" % [int(prefs.ai), "" if int(prefs.ai) == 1 else "s"]
	_minutes.text = "%d min" % int(prefs.minutes)
	_ghost.set_pressed_no_signal(bool(prefs.ghost))
	UiStyle.segmented_select(_skill, AiDriver.SKILLS.keys().find(prefs.skill))
	_start.text = ("Open the meeting" if meeting else "Host room") if host_mode else ("Race" if racing else "Drive")
	_start.icon = UiStyle.icon("flag" if host_mode and meeting else ("users" if host_mode else "player-play"))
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


func _set_pref(key: String, value) -> void:
	prefs[key] = value
	request.emit("prefs", prefs)
	refresh()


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
		var line := "%s   %s m" % [_track_name(t), _size_text(t)]
		if prefs.source == "public" and str(t.get("owner", "")) != "":
			line += "   by " + str(t.owner)
		if t.get("official", false):
			line += "   ★ official"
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
	_show_track()


static func _track_name(t) -> String:
	return t.name if str(t.name).strip_edges() != "" else "(unnamed track)"


static func _size_text(t) -> String:
	return "%s × %s" % [str(snappedf(t.trackLength, 0.01)), str(snappedf(t.trackWidth, 0.01))]


## The hero shows the selected track; the browser opens by itself when there
## is nothing to pick yet.
func _show_track() -> void:
	var t = _selected_track()
	_source_caption.text = ("SELECTED TRACK · " + SOURCES[prefs.source]).to_upper()
	if t == null:
		_name.text = "No track"
		_details.text = "Pick one with Change track"
		_map.set_track(null)
	else:
		_name.text = _track_name(t).to_upper()
		var bits: PackedStringArray = []
		if str(t.get("owner", "")) != "":
			bits.append("by " + str(t.owner))
		if t.get("official", false):
			bits.append("★ official" + (" (%s)" % t.club if str(t.get("club", "")) != "" else ""))
		bits.append(_size_text(t) + " m")
		if str(t.get("outdoor", "")) != "":
			bits.append("outdoor circuit")
		else:
			bits.append("%d pieces" % (t.pieces.size() if t.get("pieces") is Array else 0))
		_details.text = " · ".join(bits)
		_map.set_track(t)
	var browse := _browsing or t == null
	_browser.visible = browse
	_steps.visible = not browse
	_done.visible = t != null
	_change.text = "Back to the race" if browse and t != null else "Change track"
	_start.disabled = t == null
	_board.visible = prefs.source != "local" and not host_mode
	_board.disabled = t == null or str(t.get("id", "")) == ""


func _selected_track():
	var sel := _list.get_selected_items() if _list != null else PackedInt32Array()
	if sel.is_empty() or sel[0] >= _shown.size():
		return null
	return _shown[sel[0]]


func _start_pressed() -> void:
	var t = _selected_track()
	if t == null:
		return
	request.emit("host" if host_mode else "start", {"track": t, "mode": prefs.mode, "minutes": int(prefs.minutes), "speed_class": prefs.speed_class, "meeting": host_mode and meeting,
		"leaderboard": prefs.source != "local" and str(t.get("id", "")) != "",
		"ghost": bool(prefs.ghost), "ai": int(prefs.ai), "skill": str(prefs.skill), "race_laps": int(prefs.race_laps)})
