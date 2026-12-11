## Options: Graphics, Sound and Controls tabs, each a scrolling column of
## grouped settings (title and note on the left, the control on the right).
## Controls holds the keyboard bindings and the controller list; the setup
## wizard (in the menu) only sets up controllers.
extends VBoxContainer

const UiStyle = preload("res://scripts/ui_style.gd")
const ControllerConfig = preload("res://scripts/controller_config.gd")

## Same actions as the menu's: the main scene applies them.
signal action(name: String, arg)
## Start the controller setup wizard for this joypad.
signal setup_device(id: int)
## The controller bindings were changed (a setup removed).
signal bindings_edited

const TABS := [["Graphics", "device-desktop"], ["Sound", "volume"], ["Controls", "keyboard"]]

var bindings: Dictionary = {}
var on_back: Callable

var _tabs: HBoxContainer
var _pages: Array = []
var _state: Dictionary = {}

# Graphics
var _fullscreen: TextureButton
var _colour: OptionButton
var _fps: TextureButton
var _msaa: PanelContainer
var _triple: TextureButton
var _triple_row: HBoxContainer
var _triple_angle: HSlider
var _triple_bezel: HSlider
var _triple_fov: HSlider
var _triple_rostrum: PanelContainer
var _auto_update: TextureButton
var _update_row: HBoxContainer
var _runtime: OptionButton
var _runtime_row: HBoxContainer
var _scale: PanelContainer
var _scale_row: HBoxContainer
var _vr_button: Button
var _vr_row: HBoxContainer
var _line_on: TextureButton
var _line_row: HBoxContainer
var _line_style: OptionButton
# Sound
var _volume: HSlider
var _volume_value: Label
var _mute_row: HBoxContainer
# Controls
var _keycaps := {} # "action:slot" -> Button
var _waiting := [] # [action, slot] while listening for a key
var _device_box: VBoxContainer
var _devices_key := ""
var _vr_drive: TextureButton


func _init(back: Callable) -> void:
	on_back = back


func _ready() -> void:
	add_theme_constant_override("separation", 14)
	UiStyle.header(self, "Options", "settings", on_back)
	_tabs = UiStyle.tab_bar(self, TABS, show_tab)
	for i in TABS.size():
		var scroll := ScrollContainer.new()
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		add_child(scroll)
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 14)
		scroll.add_child(col)
		_pages.append(scroll)
	_build_graphics(_pages[0].get_child(0))
	_build_sound(_pages[1].get_child(0))
	_build_controls(_pages[2].get_child(0))
	show_tab(0)


func show_tab(i: int) -> void:
	_cancel_wait()
	for k in _pages.size():
		_pages[k].visible = k == i
	var buttons: Array = _tabs.get_meta("buttons")
	for k in buttons.size():
		(buttons[k] as Button).set_pressed_no_signal(k == i)


func current_tab() -> int:
	for k in _pages.size():
		if _pages[k].visible:
			return k
	return 0


# --- Graphics ------------------------------------------------------------------------

func _build_graphics(p: VBoxContainer) -> void:
	var g := UiStyle.group(p, "Display", "device-desktop")
	_fullscreen = UiStyle.switch(func(on: bool) -> void: action.emit("fullscreen", on))
	UiStyle.setting_row(g, "Fullscreen", "F11 switches it any time", _fullscreen)
	_colour = UiStyle.select(func(i: int) -> void: action.emit("colour", _state.colour_modes[i]))
	UiStyle.setting_row(g, "Colours", "Tone mapping", _colour)
	_fps = UiStyle.switch(func(on: bool) -> void: action.emit("show_fps", on))
	UiStyle.setting_row(g, "FPS counter", "Also shown in the headset", _fps)

	g = UiStyle.group(p, "Triple screens", "device-desktop")
	_triple = UiStyle.switch(func(on: bool) -> void: action.emit("triple", on))
	_triple_row = UiStyle.setting_row(g, "Triple monitors", "", _triple)
	_triple_angle = _slider_row(g, "Side screen angle", "How far the side screens turn in towards you; 0° is flat",
		0.0, 90.0, 1.0, func(v: float) -> String: return "%d°" % roundi(v), "triple_angle")
	_triple_bezel = _slider_row(g, "Bezel compensation", "Pixels hidden between two pictures (both bezels together)",
		0.0, 400.0, 2.0, func(v: float) -> String: return "%d px" % roundi(v), "triple_bezel")
	_triple_fov = _slider_row(g, "Field of view", "Vertical, for the chase and onboard cameras",
		0.0, 120.0, 1.0, func(v: float) -> String: return "Camera" if v <= 0.0 else "%d°" % roundi(v), "triple_fov")
	_triple_rostrum = UiStyle.segmented(["Follow car", "Whole track"], func(i: int) -> void: action.emit("triple_rostrum", ["follow", "track"][i]))
	UiStyle.setting_row(g, "Rostrum view", "Whole track: a still view wide enough for all of it", _triple_rostrum)

	g = UiStyle.group(p, "Quality", "sparkles")
	_msaa = UiStyle.segmented(["Off", "2×", "4×", "8×"], func(i: int) -> void: action.emit("msaa", [0, 2, 4, 8][i]))
	UiStyle.setting_row(g, "Anti-aliasing", "Smoother edges on distant cars; 8× costs a lot of GPU", _msaa)

	g = UiStyle.group(p, "VR", "cardboards")
	_runtime = UiStyle.select(func(i: int) -> void:
		var paths := _runtime_paths()
		action.emit("vr_runtime", paths[i] if i < paths.size() else ""), 300)
	_runtime_row = UiStyle.setting_row(g, "Runtime", "Restarts the sim if VR is running", _runtime)
	_scale = UiStyle.segmented(["100%", "125%", "150%", "175%"], func(i: int) -> void: action.emit("vr_scale", [1.0, 1.25, 1.5, 1.75][i]))
	_scale_row = UiStyle.setting_row(g, "Resolution", "", _scale)
	_vr_button = Button.new()
	_vr_button.text = "Enter VR"
	UiStyle.primary(_vr_button, "cardboards")
	_vr_button.pressed.connect(func() -> void: action.emit("vr", null))
	_vr_row = UiStyle.setting_row(g, "Headset", "", _vr_button)

	g = UiStyle.group(p, "Racing line", "route")
	_line_on = UiStyle.switch(func(on: bool) -> void: action.emit("line_toggle", on))
	_line_row = UiStyle.setting_row(g, "Show racing line", "", _line_on)
	_line_style = UiStyle.select(func(i: int) -> void: action.emit("line_style", _state.line_styles[i]))
	UiStyle.setting_row(g, "Line colours", "", _line_style)

	g = UiStyle.group(p, "Updates", "restore")
	_auto_update = UiStyle.switch(func(on: bool) -> void: action.emit("auto_update", on))
	_update_row = UiStyle.setting_row(g, "Check for updates", "", _auto_update)


## A slider with its value beside it; emits `action_name` as it moves.
func _slider_row(g: VBoxContainer, title: String, note: String, lo: float, hi: float, step: float,
		fmt: Callable, action_name: String) -> HSlider:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(260, 24)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_style_slider(s)
	box.add_child(s)
	var value := Label.new()
	value.custom_minimum_size = Vector2(72, 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.add_theme_font_override("font", UiStyle.FONT_BOLD)
	box.add_child(value)
	s.set_meta("value_label", value)
	s.set_meta("format", fmt)
	s.value_changed.connect(func(v: float) -> void:
		value.text = fmt.call(v)
		action.emit(action_name, v))
	UiStyle.setting_row(g, title, note, box)
	return s


static func _set_slider(s: HSlider, v: float) -> void:
	s.set_value_no_signal(v)
	(s.get_meta("value_label") as Label).text = (s.get_meta("format") as Callable).call(s.value)


func _runtime_paths() -> Array:
	var paths: Array = [""]
	for r in _state.get("runtimes", []):
		paths.append(r.path)
	return paths


# --- Sound ---------------------------------------------------------------------------

func _build_sound(p: VBoxContainer) -> void:
	var g := UiStyle.group(p, "Volume", "volume")
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	_volume = HSlider.new()
	_volume.min_value = 0.0
	_volume.max_value = 1.0
	_volume.step = 0.05
	_volume.custom_minimum_size = Vector2(260, 24)
	_volume.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_style_slider(_volume)
	_volume.value_changed.connect(func(v: float) -> void:
		_volume_value.text = _percent(v)
		action.emit("volume", v))
	box.add_child(_volume)
	_volume_value = Label.new()
	_volume_value.custom_minimum_size = Vector2(56, 0)
	_volume_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_volume_value.add_theme_font_override("font", UiStyle.FONT_BOLD)
	box.add_child(_volume_value)
	UiStyle.setting_row(g, "Master volume", "Engine, tyres, crashes and the crowd", box)
	_mute_row = UiStyle.setting_row(g, "Mute key", "", null)


static func _percent(v: float) -> String:
	return "Off" if v <= 0.0 else "%d%%" % roundi(v * 100.0)


func _style_slider(s: HSlider) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.18, 0.19, 0.23)
	track.set_corner_radius_all(3)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	var fill := track.duplicate()
	fill.bg_color = Color(0.95, 0.5, 0.1)
	s.add_theme_stylebox_override("slider", track)
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	var knob := _knob_texture()
	s.add_theme_icon_override("grabber", knob)
	s.add_theme_icon_override("grabber_highlight", knob)


static func _knob_texture() -> Texture2D:
	var n := 22
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var d := Vector2(x + 0.5 - n / 2.0, y + 0.5 - n / 2.0).length() - (n / 2.0 - 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(0.5 - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


# --- Controls ------------------------------------------------------------------------

func _build_controls(p: VBoxContainer) -> void:
	var g := UiStyle.group(p, "Keyboard", "keyboard")
	var hint := Label.new()
	hint.text = "Click a key, then press the new one"
	hint.add_theme_font_size_override("font_size", 16)
	hint.add_theme_color_override("font_color", Color(0.5, 0.53, 0.58))
	(g.get_meta("head") as HBoxContainer).add_child(hint)
	# Column headings over the two key columns.
	var heads := HBoxContainer.new()
	heads.add_theme_constant_override("separation", 10)
	var hm := MarginContainer.new()
	hm.add_theme_constant_override("margin_left", 16)
	hm.add_theme_constant_override("margin_right", 16)
	hm.add_theme_constant_override("margin_top", 6)
	hm.add_child(heads)
	g.add_child(hm)
	for t in ["Action", "Key", "Second"]:
		var l := UiStyle.section(t, 14)
		if t == "Action":
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			l.custom_minimum_size = Vector2(92, 0)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		heads.add_child(l)
	_key_rows = VBoxContainer.new()
	_key_rows.add_theme_constant_override("separation", 0)
	g.add_child(_key_rows)
	var defaults := Button.new()
	defaults.text = "Defaults"
	defaults.icon = UiStyle.icon("restore")
	defaults.pressed.connect(func() -> void:
		_cancel_wait()
		action.emit("keys_default", null))
	_keys_footer = UiStyle.setting_row(g, "Esc always pauses", "Backspace clears a key · F11 is fullscreen", defaults)

	g = UiStyle.group(p, "Controllers", "device-gamepad")
	_device_box = VBoxContainer.new()
	_device_box.add_theme_constant_override("separation", 0)
	g.add_child(_device_box)
	UiStyle.setting_row(g, "Gamepads work without setup", "Transmitter dongles and Arduino joysticks need a one-off setup: press Set up next to them", null)

	g = UiStyle.group(p, "VR controllers", "cardboards")
	_vr_drive = UiStyle.switch(func(on: bool) -> void: action.emit("vr_drive", on))
	UiStyle.setting_row(g, "Drive with VR controllers", "Triggers and sticks; off, they only open and point at the menu", _vr_drive)


var _key_rows: VBoxContainer
var _keys_footer: HBoxContainer
var _key_rows_built := false


## One row per keyboard action, made the first time the actions are known
## (they come from the main scene), above the Defaults row.
func _build_key_rows(actions: Array) -> void:
	_key_rows_built = true
	for a in actions:
		var cap0 := UiStyle.keycap("", _listen.bind(a[0], 0))
		var cap1 := UiStyle.keycap("", _listen.bind(a[0], 1))
		var caps := HBoxContainer.new()
		caps.add_theme_constant_override("separation", 10)
		caps.add_child(cap0)
		caps.add_child(cap1)
		var row := UiStyle.setting_row(_key_rows, a[1], "", caps)
		row.custom_minimum_size = Vector2(0, 34)
		var m: MarginContainer = row.get_parent()
		m.add_theme_constant_override("margin_top", 3)
		m.add_theme_constant_override("margin_bottom", 3)
		_keycaps["%s:0" % a[0]] = cap0
		_keycaps["%s:1" % a[0]] = cap1


func _listen(action_name: String, slot: int) -> void:
	_cancel_wait()
	_waiting = [action_name, slot]
	var b: Button = _keycaps["%s:%d" % [action_name, slot]]
	b.text = "Press…"
	UiStyle.keycap_state(b, "wait")


func _cancel_wait() -> void:
	if _waiting.is_empty():
		return
	_waiting = []
	_refresh_keys()


func is_listening() -> bool:
	return not _waiting.is_empty()


func _input(event: InputEvent) -> void:
	if _waiting.is_empty() or not is_visible_in_tree():
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	get_viewport().set_input_as_handled()
	var w := _waiting
	_waiting = []
	match event.physical_keycode:
		KEY_ESCAPE:
			_refresh_keys()
		KEY_BACKSPACE, KEY_DELETE:
			action.emit("bind_key", [w[0], w[1], 0])
		_:
			action.emit("bind_key", [w[0], w[1], int(event.physical_keycode)])


func _refresh_keys() -> void:
	var keys: Dictionary = _state.get("keys", {})
	for id in _keycaps:
		var parts: PackedStringArray = id.split(":")
		var k := 0
		if keys.has(parts[0]):
			k = int(keys[parts[0]][int(parts[1])])
		var b: Button = _keycaps[id]
		b.text = _key_name(k) if k != 0 else "—"
		UiStyle.keycap_state(b, "set" if k != 0 else "empty")


static func _key_name(k: int) -> String:
	match k:
		KEY_UP:
			return "↑"
		KEY_DOWN:
			return "↓"
		KEY_LEFT:
			return "←"
		KEY_RIGHT:
			return "→"
	return OS.get_keycode_string(k)


func _keys_text(action_name: String) -> String:
	var keys: Dictionary = _state.get("keys", {})
	var parts: PackedStringArray = []
	for k in keys.get(action_name, []):
		if int(k) != 0:
			parts.append(_key_name(int(k)))
	return " / ".join(parts) if not parts.is_empty() else "none"


# --- Controllers list ------------------------------------------------------------------

func _process(_delta: float) -> void:
	if is_visible_in_tree() and _pages.size() > 2 and _pages[2].visible:
		_refresh_devices()


func _refresh_devices(force := false) -> void:
	var pads := Input.get_connected_joypads()
	var key := ""
	for id in pads:
		key += "%d:%s;" % [id, ControllerConfig.device_key(id)]
	key += str(bindings.keys())
	if key == _devices_key and not force:
		return
	_devices_key = key
	for child in _device_box.get_children():
		child.queue_free()
	if pads.is_empty():
		var row := _device_row("No controllers found", "Plug one in: it appears here straight away", "", "")
		_device_box.add_child(row)
		return
	for id in pads:
		var dk := ControllerConfig.device_key(id)
		var set_up := bindings.has(dk)
		var known := Input.is_joy_known(id)
		var note := "Set up" if set_up else ("Standard gamepad: works without setup" if known else "Needs setting up")
		var pill := "Ready" if set_up or known else "Set up"
		var row := _device_row(Input.get_joy_name(id), note, pill, "g" if set_up or known else "o")
		var buttons := row.get_meta("buttons") as HBoxContainer
		var b := Button.new()
		b.text = "Set up again" if set_up else "Set up"
		b.pressed.connect(func() -> void: setup_device.emit(id))
		buttons.add_child(b)
		if set_up:
			var r := Button.new()
			r.text = "Remove"
			r.pressed.connect(func() -> void:
				bindings.erase(dk)
				bindings_edited.emit()
				_refresh_devices(true))
			buttons.add_child(r)
		_device_box.add_child(row)


func _device_row(title: String, note: String, pill: String, kind: String) -> MarginContainer:
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 16)
	m.add_theme_constant_override("margin_right", 16)
	m.add_theme_constant_override("margin_top", 8)
	m.add_theme_constant_override("margin_bottom", 8)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	m.add_child(row)
	var ic := TextureRect.new()
	ic.texture = UiStyle.icon("device-gamepad")
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.custom_minimum_size = Vector2(28, 28)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.modulate = UiStyle.DIM
	row.add_child(ic)
	var text := VBoxContainer.new()
	text.add_theme_constant_override("separation", -2)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text)
	var t := Label.new()
	t.text = title
	t.add_theme_font_size_override("font_size", 20)
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	t.clip_text = true
	text.add_child(t)
	var n := Label.new()
	n.text = note
	n.add_theme_font_size_override("font_size", 16)
	n.add_theme_color_override("font_color", Color(0.5, 0.53, 0.58))
	text.add_child(n)
	if pill != "":
		var p := PanelContainer.new()
		var s := StyleBoxFlat.new()
		var c := Color(0.27, 0.82, 0.48) if kind == "g" else UiStyle.ACCENT
		s.bg_color = Color(c, 0.14)
		s.set_corner_radius_all(20)
		s.content_margin_left = 10
		s.content_margin_right = 10
		s.content_margin_top = 1
		s.content_margin_bottom = 1
		p.add_theme_stylebox_override("panel", s)
		p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var pl := Label.new()
		pl.text = pill.to_upper()
		pl.add_theme_font_override("font", UiStyle.FONT_BOLD)
		pl.add_theme_font_size_override("font_size", 14)
		pl.add_theme_color_override("font_color", c.lightened(0.15))
		p.add_child(pl)
		row.add_child(p)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(buttons)
	m.set_meta("buttons", buttons)
	return m


# --- State -------------------------------------------------------------------------------

func refresh(s: Dictionary) -> void:
	_state = s
	if not _key_rows_built and s.has("key_actions"):
		_build_key_rows(s.key_actions)
	_fullscreen.set_pressed_no_signal(s.get("fullscreen", false))
	_fps.set_pressed_no_signal(s.get("show_fps", false))
	_colour.clear()
	for k in s.get("colour_modes", []):
		_colour.add_item(s.colour_labels[k])
	_colour.select(maxi(0, s.get("colour_modes", []).find(s.get("colour_key", ""))))
	UiStyle.segmented_select(_msaa, [0, 2, 4, 8].find(int(s.get("msaa_value", 2))))
	# Triple screens
	_triple.set_pressed_no_signal(s.get("triple", false))
	UiStyle.set_note(_triple_row, s.get("triple_text", "") if s.get("triple", false) else "One wide window across three screens side by side")
	_set_slider(_triple_angle, float(s.get("triple_angle", 45.0)))
	_set_slider(_triple_bezel, float(s.get("triple_bezel", 0.0)))
	_set_slider(_triple_fov, float(s.get("triple_fov", 0.0)))
	UiStyle.segmented_select(_triple_rostrum, 1 if s.get("triple_rostrum", "follow") == "track" else 0)
	_auto_update.set_pressed_no_signal(s.get("auto_update", true))
	UiStyle.set_note(_update_row, "Version %s · looks for a newer one on GitHub each time the sim starts" % s.get("version", "dev"))
	# VR
	_runtime.clear()
	_runtime.add_item(s.get("runtime_default", "System default"))
	var chosen := 0
	var runtimes: Array = s.get("runtimes", [])
	for i in runtimes.size():
		_runtime.add_item(runtimes[i].label)
		if str(s.get("runtime_wanted", "")) != "" and str(runtimes[i].path).to_lower() == str(s.runtime_wanted).to_lower():
			chosen = i + 1
	_runtime.select(chosen)
	UiStyle.segmented_select(_scale, [1.0, 1.25, 1.5, 1.75].find(float(s.get("vr_scale_value", 1.0))))
	var size_text: String = s.get("vr_size", "")
	UiStyle.set_note(_scale_row, size_text if size_text != "" else "Relative to what the runtime asks for; applies when VR starts")
	if s.get("in_vr", false):
		_vr_button.text = "Exit VR"
		UiStyle.set_note(_vr_row, "Back to the desktop window")
	elif s.get("xr_ready", false) and not s.get("runtime_mismatch", false):
		_vr_button.text = "Enter VR"
		UiStyle.set_note(_vr_row, "Headset ready")
	else:
		_vr_button.text = "Enter VR"
		UiStyle.set_note(_vr_row, "Restarts the sim with VR on" if not s.get("runtime_mismatch", false) else "Restarts on the runtime picked above")
	# Racing line
	_line_on.set_pressed_no_signal(s.get("line_on", false))
	UiStyle.set_note(_line_row, "Key: %s (change in Controls)" % _keys_text("line"))
	_line_style.clear()
	for k in s.get("line_styles", []):
		_line_style.add_item(s.line_style_labels[k])
	_line_style.select(maxi(0, s.get("line_styles", []).find(s.get("line_style_key", ""))))
	# Sound
	_volume.set_value_no_signal(float(s.get("volume_value", 1.0)))
	_volume_value.text = _percent(_volume.value)
	UiStyle.set_note(_mute_row, "%s mutes and unmutes (change in Controls)" % _keys_text("sound"))
	# Controls
	if _waiting.is_empty():
		_refresh_keys()
	_vr_drive.set_pressed_no_signal(s.get("vr_drive", false))
	if s.has("bindings"):
		bindings = s.bindings
	_devices_key = ""
