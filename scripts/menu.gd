## The in-app menu: track list, speed class, camera, reset, and the controller
## setup wizard (port of components/drive/ControllerSetup.tsx). Shown on the
## desktop as an overlay and in VR on a panel in front of the player.
extends PanelContainer

const ControllerConfig = preload("res://scripts/controller_config.gd")
const CarPhysics = preload("res://scripts/car_physics.gd")
const SetupSheet = preload("res://scripts/setup_sheet.gd")

## Asks the main scene to do something: "resume", "reset", "marshal",
## "track" (index), "open_file", "class" (name), "camera" (mode), "volume", "recentre",
## "setup" (setup dictionary, after every change on the setup sheet), "quit".
signal action(name: String, arg)
## The controller bindings were changed and saved.
signal bindings_changed(bindings: Dictionary)

const SIZE := Vector2(820, 790)
const STEPS := ["left", "right", "throttle", "brake", "reset", "camera", "test"]
const STEP_TEXT := {
	"wake": ["Wake the controller", "Switch the transmitter on, wiggle the steering a little and let it go back to centre.\n(The controller hasn't sent any readings yet.)", false],
	"left": ["Steering: full left", "Turn the steering fully LEFT, then let it go back to centre.\n(Keep your hands off the controls until you've read each step.)", false],
	"right": ["Steering: full right", "Now turn the steering fully RIGHT, then let it go back to centre.", false],
	"throttle": ["Throttle", "Pull the throttle fully, then let go.", false],
	"brake": ["Brake", "Push the trigger forward for brake fully, then let go.\nSkip if your controller has no brake.", true],
	"reset": ["Reset button (optional)", "Press and release the button (or key) you want for resetting the car.", true],
	"camera": ["Camera button (optional)", "Press and release the button (or key) you want for changing camera.", true],
}

var bindings: Dictionary = {}
var state: Dictionary = {} # tracks, track_index, speed_class, camera_mode, cameras, in_vr

var _pages: Dictionary = {}
var _track_list: ItemList
var _class_buttons: Dictionary = {}
var _camera_buttons: HBoxContainer
var _recentre_button: Button
var _vr_button: Button
var _colour_button: Button
var _scale_button: Button
var _sound_button: Button
var _size_label: Label
var _device_box: VBoxContainer
var _vr_drive: CheckBox
var _devices_key := ""

# Wizard
var _pad := -1
var _step := ""
var _draft: Dictionary = {}
var _detector = null
var _settle_ref := PackedFloat64Array()
var _settle_time := 0.0
var _step_title: Label
var _step_body: Label
var _progress: ProgressBar
var _message: Label
var _skip_button: Button
var _raw_label: Label
var _steer_bar: ProgressBar
var _throttle_bar: ProgressBar
var _brake_bar: ProgressBar
var _test_summary: Label
var _invert: CheckBox
var _deadzone: HSlider
var _deadzone_label: Label


func _ready() -> void:
	custom_minimum_size = SIZE
	size = SIZE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.1, 0.12, 1.0)
	style.set_corner_radius_all(14)
	style.set_content_margin_all(22)
	add_theme_stylebox_override("panel", style)
	theme = _make_theme()
	var stack := Control.new()
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(stack)
	for page_name in ["main", "devices", "wizard", "test"]:
		var page := VBoxContainer.new()
		page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		page.add_theme_constant_override("separation", 12)
		page.visible = false
		stack.add_child(page)
		_pages[page_name] = page
	_build_main(_pages.main)
	_build_devices(_pages.devices)
	_build_wizard(_pages.wizard)
	_build_test(_pages.test)
	var sheet := SetupSheet.new()
	sheet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheet.visible = false
	sheet.changed.connect(func(s: Dictionary) -> void: action.emit("setup", s))
	sheet.done.connect(func() -> void: _show_page("main"))
	stack.add_child(sheet)
	_pages["setup"] = sheet
	_show_page("main")


func _make_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 22
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.2, 0.22, 0.26)
	normal.set_corner_radius_all(8)
	normal.set_content_margin_all(10)
	var hover := normal.duplicate()
	hover.bg_color = Color(0.28, 0.31, 0.37)
	var pressed := normal.duplicate()
	pressed.bg_color = Color(0.85, 0.45, 0.1)
	var focus := normal.duplicate()
	focus.draw_center = false
	focus.border_color = Color(1, 0.7, 0.3)
	focus.set_border_width_all(2)
	t.set_stylebox("normal", "Button", normal)
	t.set_stylebox("hover", "Button", hover)
	t.set_stylebox("pressed", "Button", pressed)
	t.set_stylebox("hover_pressed", "Button", pressed)
	t.set_stylebox("focus", "Button", focus)
	t.set_color("font_pressed_color", "Button", Color.WHITE)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.95, 0.55, 0.15)
	fill.set_corner_radius_all(4)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.2, 0.22, 0.26)
	bg.set_corner_radius_all(4)
	t.set_stylebox("fill", "ProgressBar", fill)
	t.set_stylebox("background", "ProgressBar", bg)
	return t


func _label(text: String, font_size := 22, color := Color(0.92, 0.92, 0.92)) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _button(text: String, on_press: Callable, parent: Control) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b


func _row(parent: Control) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 10)
	parent.add_child(r)
	return r


## Set-up and unrecognised devices mustn't press menu buttons (their button 0
## would count as "accept"). The sim polls controllers, so nothing else needs these events.
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	# Reset/camera steps: a key works too (some controllers send keystrokes).
	if (_step == "reset" or _step == "camera") and _pages.wizard.visible and event is InputEventKey 			and event.pressed and not event.echo and event.physical_keycode != KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		var key: int = event.physical_keycode
		var d := _draft.duplicate()
		var builtin := {KEY_R: "reset", KEY_C: "camera"}
		if builtin.get(key) == _step:
			_message.text = "%s already does that: no setup needed." % OS.get_keycode_string(key)
		else:
			d["resetKey" if _step == "reset" else "cameraKey"] = key
			_message.text = "Detected key %s" % OS.get_keycode_string(key)
		_advance(d)
		return
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		if not Input.is_joy_known(event.device) or bindings.has(ControllerConfig.device_key(event.device)):
			get_viewport().set_input_as_handled()


func _show_page(page_name: String) -> void:
	for k in _pages:
		_pages[k].visible = k == page_name
	_devices_key = ""
	if page_name == "wizard" or page_name == "test":
		# Controller buttons pressed during setup mustn't click a focused button.
		get_viewport().gui_release_focus()


# --- Main page -------------------------------------------------------------------

func _build_main(p: VBoxContainer) -> void:
	p.add_child(_label("RC Track Sim", 34, Color.WHITE))
	var r := _row(p)
	_button("Resume", func() -> void: action.emit("resume", null), r)
	_button("Reset car", func() -> void: action.emit("reset", null), r)
	_button("Marshal", func() -> void: action.emit("marshal", null), r)
	_recentre_button = _button("Recentre view", func() -> void: action.emit("recentre", null), r)

	p.add_child(_label("Track", 20, Color(0.7, 0.72, 0.76)))
	_track_list = ItemList.new()
	_track_list.custom_minimum_size = Vector2(0, 120)
	_track_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_track_list.item_selected.connect(func(i: int) -> void: action.emit("track", i))
	p.add_child(_track_list)
	_button("Open track file…", func() -> void: action.emit("open_file", null), _row(p))

	p.add_child(_label("Speed class", 20, Color(0.7, 0.72, 0.76)))
	r = _row(p)
	for c in ["beginner", "club", "modified"]:
		var b := _button(CarPhysics.SPEED_CLASSES[c].label, func() -> void: action.emit("class", c), r)
		b.toggle_mode = true
		_class_buttons[c] = b

	p.add_child(_label("Camera", 20, Color(0.7, 0.72, 0.76)))
	_camera_buttons = _row(p)

	p.add_child(_label("Display", 20, Color(0.7, 0.72, 0.76)))
	r = _row(p)
	_colour_button = _button("", func() -> void: action.emit("colour", null), r)
	_scale_button = _button("", func() -> void: action.emit("vr_scale", null), r)
	_sound_button = _button("", func() -> void: action.emit("volume", null), r)
	_size_label = _label("", 17, Color(0.6, 0.62, 0.66))
	_size_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	p.add_child(_size_label)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.add_child(spacer)
	r = _row(p)
	_button("Setup sheet…", func() -> void: _show_page("setup"), r)
	_button("Controllers…", func() -> void: _show_page("devices"), r)
	_vr_button = _button("Enter VR", func() -> void: action.emit("vr", null), r)
	_button("Quit", func() -> void: action.emit("quit", null), r)


## Called whenever the menu opens or the main scene's state changes.
func refresh(s: Dictionary) -> void:
	state = s
	_track_list.clear()
	for t in s.tracks:
		var track_name: String = t.name if String(t.name).strip_edges() != "" else "(unnamed track)"
		_track_list.add_item("%s   %s × %s m" % [track_name, str(snappedf(t.trackLength, 0.01)), str(snappedf(t.trackWidth, 0.01))])
	if s.track_index < _track_list.item_count:
		_track_list.select(s.track_index)
		_track_list.ensure_current_is_visible()
	for c in _class_buttons:
		_class_buttons[c].set_pressed_no_signal(c == s.speed_class)
	for child in _camera_buttons.get_children():
		child.queue_free()
	for mode in s.cameras:
		var b := _button(s.camera_labels[mode], func() -> void: action.emit("camera", mode), _camera_buttons)
		b.toggle_mode = true
		b.set_pressed_no_signal(mode == s.camera_mode)
	_recentre_button.visible = s.in_vr
	_vr_drive.set_pressed_no_signal(s.vr_drive)
	_colour_button.text = "Colours: " + s.colour
	_scale_button.text = "VR resolution: " + s.vr_scale
	_sound_button.text = "Sound: " + s.volume
	_size_label.text = s.vr_size
	if s.has("setup"):
		_pages.setup.set_setup(s.setup)
	if s.in_vr:
		_vr_button.text = "Exit VR (desktop)"
		_vr_button.tooltip_text = ""
	elif s.xr_ready:
		_vr_button.text = "Enter VR"
		_vr_button.tooltip_text = ""
	else:
		# Godot can only start OpenXR when the app starts.
		_vr_button.text = "Enter VR (restarts)"
		_vr_button.tooltip_text = "No headset was found when the sim started, so it restarts with the same track and settings. Start Virtual Desktop or SteamVR first."


func open() -> void:
	_show_page("main")
	_pad = -1
	_step = ""


## True while the wizard is listening to a controller (its input must not drive).
func is_capturing() -> bool:
	return _pages.wizard.visible or _pages.test.visible


# --- Devices page ------------------------------------------------------------------

func _build_devices(p: VBoxContainer) -> void:
	p.add_child(_label("Controllers", 34, Color.WHITE))
	p.add_child(_label("Set up a transmitter dongle, an Arduino joystick or any controller that isn't a standard gamepad. Standard gamepads work without setup.", 18, Color(0.75, 0.77, 0.8)))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p.add_child(scroll)
	_device_box = VBoxContainer.new()
	_device_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_device_box.add_theme_constant_override("separation", 10)
	scroll.add_child(_device_box)
	_vr_drive = CheckBox.new()
	_vr_drive.text = "Drive with the VR controllers (triggers and sticks)"
	_vr_drive.toggled.connect(func(on: bool) -> void: action.emit("vr_drive", on))
	p.add_child(_vr_drive)
	p.add_child(_label("Off: the VR controllers only open the menu (left Y) and point at it.", 17, Color(0.6, 0.62, 0.66)))
	_button("Back", func() -> void: _show_page("main"), _row(p))


func _refresh_devices() -> void:
	var pads := Input.get_connected_joypads()
	var key := ""
	for id in pads:
		key += "%d:%s;" % [id, ControllerConfig.device_key(id)]
	key += str(bindings.keys())
	if key == _devices_key:
		return
	_devices_key = key
	for child in _device_box.get_children():
		child.queue_free()
	if pads.is_empty():
		_device_box.add_child(_label("No controllers found. Plug one in; it appears here straight away.", 20, Color(0.75, 0.77, 0.8)))
		return
	for id in pads:
		var dk := ControllerConfig.device_key(id)
		var box := VBoxContainer.new()
		_device_box.add_child(box)
		var status := "set up" if bindings.has(dk) else ("standard gamepad: works without setup" if Input.is_joy_known(id) else "not set up")
		box.add_child(_label("%s   (%s)" % [Input.get_joy_name(id), status], 20))
		var r := _row(box)
		_button("Set up again" if bindings.has(dk) else "Set up", func() -> void: _start_setup(id), r)
		if bindings.has(dk):
			_button("Remove setup", func() -> void:
				bindings.erase(dk)
				_save(), r)


func _save() -> void:
	ControllerConfig.save_bindings(bindings)
	bindings_changed.emit(bindings)
	_devices_key = ""


# --- Wizard ------------------------------------------------------------------------

func _build_wizard(p: VBoxContainer) -> void:
	_step_title = _label("", 32, Color.WHITE)
	p.add_child(_step_title)
	_step_body = _label("", 22)
	p.add_child(_step_body)
	_progress = ProgressBar.new()
	_progress.max_value = 1.0
	_progress.show_percentage = false
	_progress.custom_minimum_size = Vector2(0, 22)
	p.add_child(_progress)
	_message = _label("", 20, Color(1, 0.75, 0.35))
	p.add_child(_message)
	p.add_child(_label("Live readings", 18, Color(0.6, 0.62, 0.66)))
	_raw_label = _label("", 16, Color(0.7, 0.72, 0.76))
	_raw_label.add_theme_font_override("font", SystemFont.new())
	p.add_child(_raw_label)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.add_child(spacer)
	var r := _row(p)
	_skip_button = _button("Skip", _skip, r)
	_button("Cancel", func() -> void: _show_page("devices"), r)


func _start_setup(id: int) -> void:
	_pad = id
	var existing: Dictionary = bindings.get(ControllerConfig.device_key(id), {})
	_invert.button_pressed = bool(existing.get("invertSteer", false))
	_deadzone.value = float(existing.get("steerDeadzone", 0.03))
	_message.text = ""
	var ch := ControllerConfig.read_channels(id)
	if _has_reported(ch):
		# Every channel at rest, taken now with hands off the controls.
		_begin_step("left", {"rest": ch})
	else:
		_begin_step("wake", {})


## Some devices (the Arduino Joystick library, many dongles) only send a report
## when something moves; until then Godot reads every axis as exactly 0, which
## would be a false rest position.
static func _has_reported(ch: PackedFloat64Array) -> bool:
	for i in ControllerConfig.AXIS_COUNT:
		if ch[i] != 0.0:
			return true
	return false


func _begin_step(step: String, draft: Dictionary) -> void:
	_draft = draft
	_step = step
	_detector = null
	_progress.value = 0.0
	_progress.visible = step != "wake"
	if step == "test":
		_show_page("test")
		return
	_show_page("wizard")
	_step_title.text = STEP_TEXT[step][0]
	_step_body.text = STEP_TEXT[step][1]
	_skip_button.visible = STEP_TEXT[step][2]


func _advance(draft: Dictionary) -> void:
	_begin_step(STEPS[STEPS.find(_step) + 1], draft)


func _skip() -> void:
	var d := _draft.duplicate()
	match _step:
		"brake":
			d["brake"] = null
		"reset":
			d["resetButton"] = null
		"camera":
			d["cameraButton"] = null
	_message.text = ""
	_advance(d)


func _process(_delta: float) -> void:
	if not is_visible_in_tree():
		return
	if _pages.devices.visible:
		_refresh_devices()
		return
	if not is_capturing():
		return
	if not Input.get_connected_joypads().has(_pad):
		_message.text = "Controller disconnected."
		return
	var ch := ControllerConfig.read_channels(_pad)
	if _step == "test":
		_update_test(ch)
		return
	_raw_label.text = _raw_text(ch)

	if _step == "wake":
		# Wait for the first readings, then for the controls to settle at rest.
		if not _has_reported(ch):
			_settle_time = 0.0
			return
		var moved := _settle_ref.size() != ch.size()
		for i in ControllerConfig.AXIS_COUNT:
			if moved or absf(ch[i] - _settle_ref[i]) > 0.02:
				moved = true
				break
		if moved:
			_settle_ref = ch
			_settle_time = 0.0
			_message.text = "Got readings. Let go of the controls…"
			return
		_settle_time += _delta
		if _settle_time > 0.6:
			_message.text = ""
			_begin_step("left", {"rest": ch})
		return

	if _step == "reset" or _step == "camera":
		if _detector == null:
			var used := []
			for cal in [_draft.get("throttle"), _draft.get("brake")]:
				if cal != null and int(cal.channel) >= ControllerConfig.AXIS_COUNT:
					used.append(int(cal.channel) - ControllerConfig.AXIS_COUNT)
			if _step == "camera" and _draft.get("resetButton") != null:
				used.append(int(_draft.resetButton))
			_detector = ControllerConfig.ButtonDetector.new(ControllerConfig.read_buttons(_pad), used)
		var pressed = _detector.update(_pad)
		if pressed != null:
			var d := _draft.duplicate()
			d["resetButton" if _step == "reset" else "cameraButton"] = pressed
			_message.text = "Detected button %d" % pressed
			_advance(d)
		return

	if _detector == null:
		var steer_channel: int = int(_draft.left.channel) if _draft.has("left") else -1
		var throttle = _draft.get("throttle")
		var step := _step
		var allowed := func(channel: int, offset: float) -> bool:
			if step == "right":
				return channel == steer_channel
			if step == "left":
				return true
			if channel == steer_channel:
				return false
			if step == "brake" and throttle != null and channel == int(throttle.channel):
				# Same channel as the throttle is fine (RC trigger), but only the other way.
				return signf(offset) != signf(float(throttle.full) - float(throttle.rest))
			return true
		_detector = ControllerConfig.MovementDetector.new(_draft.rest, allowed)
	var result = _detector.update(ch)
	_progress.value = _detector.progress
	if result == null:
		return
	_message.text = "Detected " + ControllerConfig.channel_label(result.channel)
	var d := _draft.duplicate()
	match _step:
		"left":
			d["left"] = result
			_advance(d)
		"right":
			var left: Dictionary = _draft.left
			if signf(result.full - result.rest) == signf(float(left.full) - float(left.rest)):
				_message.text = "That moved the same way as left. Try turning fully right."
				_detector = null
				return
			d["steer"] = {"channel": left.channel, "centre": _draft.rest[int(left.channel)], "left": left.full, "right": result.full}
			_advance(d)
		"throttle":
			d["throttle"] = result
			_advance(d)
		"brake":
			d["brake"] = result
			_advance(d)


func _raw_text(ch: PackedFloat64Array) -> String:
	var parts: PackedStringArray = []
	for i in ControllerConfig.AXIS_COUNT:
		parts.append("A%d %+.2f" % [i, ch[i]])
	var line := "   ".join(parts.slice(0, 5)) + "\n" + "   ".join(parts.slice(5))
	var held: PackedStringArray = []
	for i in ControllerConfig.BUTTON_COUNT:
		if ch[ControllerConfig.AXIS_COUNT + i] > 0.5:
			held.append(str(i))
	return line + "\nButtons held: " + (", ".join(held) if not held.is_empty() else "none")


# --- Test page ---------------------------------------------------------------------

func _bar(p: VBoxContainer, title: String, lo: float) -> ProgressBar:
	var r := _row(p)
	var l := _label(title, 22)
	l.custom_minimum_size = Vector2(130, 0)
	r.add_child(l)
	var b := ProgressBar.new()
	b.min_value = lo
	b.max_value = 1.0
	b.show_percentage = false
	b.custom_minimum_size = Vector2(0, 26)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(b)
	return b


func _build_test(p: VBoxContainer) -> void:
	p.add_child(_label("Test it", 32, Color.WHITE))
	p.add_child(_label("Move the controls: the bars should follow. Steering right should fill the bar to the right.", 20))
	_steer_bar = _bar(p, "Steering", -1.0)
	_steer_bar.fill_mode = ProgressBar.FILL_BEGIN_TO_END
	_throttle_bar = _bar(p, "Throttle", 0.0)
	_brake_bar = _bar(p, "Brake", 0.0)
	_invert = CheckBox.new()
	_invert.text = "Invert steering"
	p.add_child(_invert)
	var r := _row(p)
	_deadzone_label = _label("", 20)
	_deadzone_label.custom_minimum_size = Vector2(260, 0)
	r.add_child(_deadzone_label)
	_deadzone = HSlider.new()
	_deadzone.min_value = 0.0
	_deadzone.max_value = 0.2
	_deadzone.step = 0.01
	_deadzone.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_deadzone.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(_deadzone)
	_test_summary = _label("", 17, Color(0.7, 0.72, 0.76))
	p.add_child(_test_summary)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.add_child(spacer)
	r = _row(p)
	_button("Save", _save_draft, r)
	_button("Start again", func() -> void: _start_setup(_pad), r)
	_button("Cancel", func() -> void: _show_page("devices"), r)


func _update_test(ch: PackedFloat64Array) -> void:
	var steer := ControllerConfig.steer_value(ch, _draft.steer, _deadzone.value, _invert.button_pressed)
	_steer_bar.value = steer
	_throttle_bar.value = ControllerConfig.one_way_value(ch, _draft.throttle)
	_brake_bar.value = ControllerConfig.one_way_value(ch, _draft.get("brake"))
	_deadzone_label.text = "Steering deadzone %d%%" % roundi(_deadzone.value * 100)
	var brake = _draft.get("brake")
	_test_summary.text = "Steering %s · Throttle %s · Brake %s · Reset %s · Camera %s" % [
		ControllerConfig.channel_label(int(_draft.steer.channel)),
		ControllerConfig.channel_label(int(_draft.throttle.channel)),
		ControllerConfig.channel_label(int(brake.channel)) if brake != null else "none",
		_control_text(_draft.get("resetButton"), _draft.get("resetKey")),
		_control_text(_draft.get("cameraButton"), _draft.get("cameraKey"))]


static func _control_text(button, key) -> String:
	if button != null:
		return "button %d" % int(button)
	if key != null:
		return "key " + OS.get_keycode_string(int(key))
	return "none"


func _save_draft() -> void:
	bindings[ControllerConfig.device_key(_pad)] = {
		"name": Input.get_joy_name(_pad),
		"steer": _draft.steer,
		"throttle": _draft.throttle,
		"brake": _draft.get("brake"),
		"resetButton": _draft.get("resetButton"),
		"cameraButton": _draft.get("cameraButton"),
		"resetKey": _draft.get("resetKey"),
		"cameraKey": _draft.get("cameraKey"),
		"steerDeadzone": _deadzone.value,
		"invertSteer": _invert.button_pressed,
	}
	_save()
	_show_page("devices")
