## The game's menus: main menu, single player, sign-in, options, the pause
## menu while driving, session results, the setup sheet and the controller
## setup wizard (port of components/drive/ControllerSetup.tsx). Shown on the
## desktop as an overlay and in VR on a panel in front of the player.
extends PanelContainer

const ControllerConfig = preload("res://scripts/controller_config.gd")
const CarPhysics = preload("res://scripts/car_physics.gd")
const SetupSheet = preload("res://scripts/setup_sheet.gd")
const SinglePlayerPage = preload("res://scripts/single_player_page.gd")
const MultiplayerPage = preload("res://scripts/multiplayer_page.gd")
const EventPage = preload("res://scripts/event_page.gd")
const ResultsPage = preload("res://scripts/results_page.gd")
const Assets = preload("res://scripts/assets.gd")

## The look: dark panels, orange accents, Rajdhani (assets/fonts, OFL) for
## buttons and titles.
const ACCENT := Color(1.0, 0.54, 0.12)
const LINE := Color(1, 1, 1, 0.08)
const DIM := Color(0.62, 0.65, 0.7)
static var FONT_SEMIBOLD: Font = load("res://assets/fonts/Rajdhani-SemiBold.ttf")
static var FONT_BOLD: Font = load("res://assets/fonts/Rajdhani-Bold.ttf")

## Asks the main scene to do something: "resume", "reset", "marshal",
## "restart", "main_menu", "start" (session dict), "prefs" (single player
## choices), "open_file", "camera" (mode), "colour", "vr_scale", "fullscreen", "show_fps", "volume",
## "vr", "vr_drive", "recentre", "setup" (setup dictionary, after every change
## on the setup sheet), "quit"; online rooms: "online_host" (session dict),
## "online_join" (code), "online_leave", "online_start_race", "online_laps" (n),
## "online_lobby", "online_drive".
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

var client # FirebaseClient, set by the main scene
var _pages: Dictionary = {}
var _nav: Array = [] # pages to go back to
var _single: SinglePlayerPage
var _multi: MultiplayerPage
var _event: EventPage
var _results: ResultsPage
var _pause_restart: Button
var _pause_main: Button
var _pause_room: Button
var _pause_designer: Button
var _designer_button: Button
var _designer_sub: Label
var _account_dot: Panel
var _panel_dark: StyleBox
var _panel_clear: StyleBox
var _account_label: Label
var _account_button: Button
var _email: LineEdit
var _password: LineEdit
var _signin_status: Label
var _signin_busy := false
var _google_button: Button
var _google_cancel: Button
var _results_title: Label
var _results_main: Label
var _results_detail: RichTextLabel
var _session_label: Label
var _camera_buttons: HBoxContainer
var _recentre_button: Button
var _vr_button: Button
var _colour_button: Button
var _scale_button: Button
var _sound_button: Button
var _fullscreen_button: Button
var _fps_button: Button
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
	style.bg_color = Color(0.075, 0.083, 0.1, 0.95)
	style.set_corner_radius_all(16)
	style.set_border_width_all(1)
	style.border_color = LINE
	style.shadow_color = Color(0, 0, 0, 0.6)
	style.shadow_size = 30
	style.shadow_offset = Vector2(0, 10)
	style.set_content_margin_all(22)
	_panel_dark = style
	# The desktop main menu has no panel: it sits straight on the blurred hall.
	var clear := StyleBoxEmpty.new()
	clear.set_content_margin_all(22)
	_panel_clear = clear
	add_theme_stylebox_override("panel", style)
	theme = _make_theme()
	var stack := Control.new()
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(stack)
	for page_name in ["home", "signin", "options", "pause", "results", "devices", "wizard", "test"]:
		var page := VBoxContainer.new()
		page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		page.add_theme_constant_override("separation", 12)
		page.visible = false
		stack.add_child(page)
		_pages[page_name] = page
	_build_home(_pages.home)
	_build_signin(_pages.signin)
	_build_options(_pages.options)
	_build_pause(_pages.pause)
	_build_results(_pages.results)
	_build_devices(_pages.devices)
	_build_wizard(_pages.wizard)
	_build_test(_pages.test)
	var sheet := SetupSheet.new()
	sheet.changed.connect(func(s: Dictionary) -> void: action.emit("setup", s))
	sheet.done.connect(back)
	_add_page(stack, "setup", sheet)
	_single = SinglePlayerPage.new()
	_single.request.connect(_on_single_request)
	_add_page(stack, "single", _single)
	_multi = MultiplayerPage.new()
	_multi.request.connect(_on_multi_request)
	_add_page(stack, "multi", _multi)
	_event = EventPage.new()
	_event.request.connect(_on_event_request)
	_add_page(stack, "event", _event)
	_results = ResultsPage.new()
	_results.request.connect(_on_results_request)
	_add_page(stack, "results", _results)
	_show_page("home")


func _add_page(stack: Control, page_name: String, page: Control) -> void:
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.visible = false
	stack.add_child(page)
	_pages[page_name] = page


func _make_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 22
	# Buttons: raised dark keys with a drop shadow; hover glows orange.
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.135, 0.15, 0.185)
	normal.set_corner_radius_all(10)
	normal.set_border_width_all(1)
	normal.border_color = LINE
	normal.shadow_color = Color(0, 0, 0, 0.45)
	normal.shadow_size = 6
	normal.shadow_offset = Vector2(0, 4)
	normal.content_margin_left = 12
	normal.content_margin_right = 12
	normal.content_margin_top = 8
	normal.content_margin_bottom = 8
	var hover := normal.duplicate()
	hover.bg_color = Color(0.19, 0.16, 0.14)
	hover.border_color = Color(ACCENT, 0.85)
	hover.shadow_color = Color(ACCENT, 0.22)
	hover.shadow_size = 10
	hover.shadow_offset = Vector2.ZERO
	var pressed := normal.duplicate()
	pressed.bg_color = Color(0.85, 0.45, 0.1)
	pressed.border_color = Color(1, 0.7, 0.4, 0.6)
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.set_corner_radius_all(10)
	focus.border_color = Color(1, 0.7, 0.3)
	focus.set_border_width_all(2)
	var disabled := normal.duplicate()
	disabled.bg_color = Color(0.1, 0.11, 0.13)
	disabled.shadow_size = 0
	t.set_stylebox("normal", "Button", normal)
	t.set_stylebox("hover", "Button", hover)
	t.set_stylebox("pressed", "Button", pressed)
	t.set_stylebox("hover_pressed", "Button", pressed)
	t.set_stylebox("focus", "Button", focus)
	t.set_stylebox("disabled", "Button", disabled)
	t.set_font("font", "Button", FONT_SEMIBOLD)
	t.set_font_size("font_size", "Button", 23)
	t.set_color("font_color", "Button", Color(0.93, 0.94, 0.96))
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_pressed_color", "Button", Color.WHITE)
	t.set_color("font_disabled_color", "Button", Color(0.45, 0.47, 0.5))
	t.set_color("icon_normal_color", "Button", DIM)
	t.set_color("icon_hover_color", "Button", Color(1, 0.7, 0.3))
	t.set_color("icon_focus_color", "Button", Color(1, 0.7, 0.3))
	t.set_constant("icon_max_width", "Button", 24)
	t.set_constant("h_separation", "Button", 12)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.95, 0.55, 0.15)
	fill.set_corner_radius_all(4)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.2, 0.22, 0.26)
	bg.set_corner_radius_all(4)
	var field := StyleBoxFlat.new()
	field.bg_color = Color(0.14, 0.15, 0.18)
	field.border_color = Color(0.32, 0.34, 0.4)
	field.set_border_width_all(1)
	field.set_corner_radius_all(6)
	field.set_content_margin_all(10)
	var field_focus := field.duplicate()
	field_focus.border_color = Color(1, 0.7, 0.3)
	t.set_stylebox("normal", "LineEdit", field)
	t.set_stylebox("focus", "LineEdit", field_focus)
	t.set_stylebox("panel", "ItemList", field)
	t.set_stylebox("fill", "ProgressBar", fill)
	t.set_stylebox("background", "ProgressBar", bg)
	return t


func _label(text: String, font_size := 22, color := Color(0.92, 0.92, 0.92)) -> Label:
	var l := Label.new()
	l.text = text
	if font_size >= 28: # titles
		l.add_theme_font_override("font", FONT_BOLD)
		font_size += 4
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
	_update_panel_style()
	_devices_key = ""
	if page_name == "wizard" or page_name == "test":
		# Controller buttons pressed during setup mustn't click a focused button.
		get_viewport().gui_release_focus()
	if page_name == "devices":
		_refresh_devices()


## The desktop main menu sits straight on the blurred hall; every other page
## (and everything in VR, where the panel floats in the hall) is a dark panel.
func _update_panel_style() -> void:
	if _panel_dark == null:
		return
	var clear: bool = current_page() == "home" and not state.get("in_vr", false)
	add_theme_stylebox_override("panel", _panel_clear if clear else _panel_dark)


func current_page() -> String:
	for k in _pages:
		if _pages[k].visible:
			return k
	return ""


## Opens a page on top of the current one (Back returns to it).
func go(page_name: String) -> void:
	_nav.append(current_page())
	_show_page(page_name)


func back() -> void:
	_show_page(_nav.pop_back() if not _nav.is_empty() else "home")


## Opens the menu at a page, forgetting where it was.
func open(page_name := "home") -> void:
	_nav.clear()
	_pad = -1
	_step = ""
	_show_page(page_name)


func _section(p: Control, text: String) -> void:
	p.add_child(_label(text, 20, Color(0.7, 0.72, 0.76)))


func _spacer(p: Control) -> void:
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.add_child(spacer)


# --- Main menu ---------------------------------------------------------------------

## Logo, three picture tiles (single player, multiplayer, track designer),
## then options, results and quit, and the account.
func _build_home(p: VBoxContainer) -> void:
	p.add_theme_constant_override("separation", 0)
	var logo := TextureRect.new()
	logo.texture = Assets.texture("res://assets/ui/logo.png")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.custom_minimum_size = Vector2(540, 200)
	logo.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.add_child(logo)
	_gap(p, 14)
	var tiles := HBoxContainer.new()
	tiles.add_theme_constant_override("separation", 19)
	tiles.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(tiles)
	_tile(tiles, "Single player", "Open or timed practice", "steering-wheel", "tile_single", func() -> void:
		_single.host_mode = false
		_single.meeting = false
		_single.refresh()
		go("single"))
	_tile(tiles, "Multiplayer", "Rooms and race meetings", "users", "tile_multi", func() -> void: go("multi"))
	_designer_button = _tile(tiles, "Track designer", "Build your club's layout", "route", "tile_designer",
		func() -> void: action.emit("designer", null))
	_designer_sub = _designer_button.get_meta("sub")
	_gap(p, 20)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 19)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(row)
	for item in [["Options", "adjustments-horizontal", func() -> void: go("options")],
			["Results", "trophy", func() -> void: _on_multi_request("results", null)],
			["Quit", "power", func() -> void: action.emit("quit", null)]]:
		var b := _button(item[0].to_upper(), item[2], row)
		b.icon = Assets.texture("res://assets/ui/icons/%s.svg" % item[1])
		b.custom_minimum_size = Vector2(246, 54)
		b.add_theme_font_override("font", FONT_BOLD)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_spacer(p)
	var chip := PanelContainer.new()
	var cs := StyleBoxFlat.new()
	cs.bg_color = Color(0.05, 0.057, 0.075, 0.82)
	cs.set_corner_radius_all(24)
	cs.set_border_width_all(1)
	cs.border_color = LINE
	cs.shadow_color = Color(0, 0, 0, 0.45)
	cs.shadow_size = 8
	cs.shadow_offset = Vector2(0, 4)
	cs.content_margin_left = 18
	cs.content_margin_right = 8
	cs.content_margin_top = 4
	cs.content_margin_bottom = 4
	chip.add_theme_stylebox_override("panel", cs)
	chip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.add_child(chip)
	var acc := _row(chip)
	acc.add_theme_constant_override("separation", 10)
	_account_dot = Panel.new()
	_account_dot.custom_minimum_size = Vector2(10, 10)
	_account_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	acc.add_child(_account_dot)
	_account_label = _label("", 18, DIM)
	_account_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_account_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	acc.add_child(_account_label)
	_account_button = _button("", _account_pressed, acc)
	_account_button.flat = true
	for st in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		var e := StyleBoxFlat.new()
		e.bg_color = Color(1, 1, 1, 0.06) if st != "normal" else Color(0, 0, 0, 0)
		e.set_corner_radius_all(18)
		e.content_margin_left = 10
		e.content_margin_right = 10
		e.content_margin_top = 4
		e.content_margin_bottom = 4
		_account_button.add_theme_stylebox_override(st, e)
	_account_button.add_theme_font_size_override("font_size", 20)
	_account_button.add_theme_color_override("font_color", Color(1, 0.7, 0.35))
	_account_button.add_theme_color_override("font_hover_color", Color(1, 0.8, 0.5))


func _gap(p: Control, height: int) -> void:
	var g := Control.new()
	g.custom_minimum_size = Vector2(0, height)
	p.add_child(g)


## A picture tile: a button drawn as a rounded card with a shot from the game,
## an icon badge and a caption; hover or focus lights its border orange.
func _tile(parent: Control, title: String, sub: String, icon: String, art: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(246, 210)
	b.focus_mode = Control.FOCUS_ALL
	for st in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		b.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	b.pressed.connect(on_press)
	parent.add_child(b)

	var card := StyleBoxFlat.new()
	card.bg_color = Color(0.08, 0.09, 0.11)
	card.set_corner_radius_all(14)
	card.shadow_color = Color(0, 0, 0, 0.55)
	card.shadow_size = 16
	card.shadow_offset = Vector2(0, 8)
	var back := _fill(Panel.new(), b)
	back.add_theme_stylebox_override("panel", card)

	var mask_style := StyleBoxFlat.new()
	mask_style.bg_color = Color.WHITE
	mask_style.set_corner_radius_all(14)
	var mask := _fill(Panel.new(), b)
	mask.add_theme_stylebox_override("panel", mask_style)
	mask.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	var pic := _fill(TextureRect.new(), mask) as TextureRect
	pic.texture = Assets.texture("res://assets/ui/%s.jpg" % art)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	var shade := _fill(TextureRect.new(), mask) as TextureRect
	var grad := Gradient.new()
	grad.set_color(0, Color(0.03, 0.035, 0.05, 0.0))
	grad.set_color(1, Color(0.03, 0.035, 0.05, 0.95))
	grad.add_point(0.45, Color(0.03, 0.035, 0.05, 0.1))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 8
	gt.height = 64
	shade.texture = gt
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE

	var badge := Panel.new()
	var bs := StyleBoxFlat.new()
	bs.bg_color = Color(0.04, 0.045, 0.06, 0.78)
	bs.set_corner_radius_all(10)
	bs.set_border_width_all(1)
	bs.border_color = LINE
	badge.add_theme_stylebox_override("panel", bs)
	badge.position = Vector2(14, 14)
	badge.size = Vector2(42, 42)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(badge)
	var ic := TextureRect.new()
	ic.texture = Assets.texture("res://assets/ui/icons/%s.svg" % icon)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.position = Vector2(9, 9)
	ic.size = Vector2(24, 24)
	ic.modulate = Color(1, 0.7, 0.3)
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(ic)

	var caption := VBoxContainer.new()
	caption.add_theme_constant_override("separation", -4)
	caption.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	caption.offset_left = 16
	caption.offset_right = -12
	caption.offset_top = -66
	caption.offset_bottom = -12
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(caption)
	var t := Label.new()
	t.text = title.to_upper()
	t.add_theme_font_override("font", FONT_BOLD)
	t.add_theme_font_size_override("font_size", 25)
	t.add_theme_color_override("font_color", Color.WHITE)
	t.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	t.add_theme_constant_override("shadow_offset_y", 2)
	caption.add_child(t)
	var sl := Label.new()
	sl.text = sub
	sl.add_theme_font_override("font", FONT_SEMIBOLD)
	sl.add_theme_font_size_override("font_size", 17)
	sl.add_theme_color_override("font_color", DIM)
	caption.add_child(sl)
	b.set_meta("sub", sl)

	var edge := StyleBoxFlat.new()
	edge.draw_center = false
	edge.set_corner_radius_all(14)
	edge.set_border_width_all(1)
	edge.border_color = LINE
	var border := _fill(Panel.new(), b)
	border.add_theme_stylebox_override("panel", edge)

	var update := func() -> void:
		var lit := not b.disabled and (b.is_hovered() or b.has_focus())
		edge.border_color = Color(ACCENT, 0.95) if lit else LINE
		edge.set_border_width_all(2 if lit else 1)
		card.shadow_color = Color(ACCENT, 0.32) if lit else Color(0, 0, 0, 0.55)
		card.shadow_size = 20 if lit else 16
		card.shadow_offset = Vector2.ZERO if lit else Vector2(0, 8)
		pic.modulate = Color(0.85, 0.85, 0.85) if lit else Color(0.62, 0.62, 0.64)
		b.modulate.a = 0.5 if b.disabled else 1.0
	b.set_meta("update", update)
	for sig in [b.mouse_entered, b.mouse_exited, b.focus_entered, b.focus_exited]:
		sig.connect(func() -> void: update.call_deferred())
	update.call()
	return b


func _fill(c: Control, parent: Control) -> Control:
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	return c


func _account_pressed() -> void:
	if client != null and client.is_signed_in():
		client.sign_out()
	else:
		go("signin")


func refresh_account() -> void:
	var signed_in: bool = client != null and client.is_signed_in()
	_account_label.text = ("Signed in as " + client.display_name()) if signed_in else "Not signed in to rc-track-sim"
	var dot := StyleBoxFlat.new()
	dot.bg_color = Color(0.23, 0.82, 0.42) if signed_in else Color(0.45, 0.47, 0.5)
	dot.set_corner_radius_all(5)
	if signed_in:
		dot.shadow_color = Color(0.23, 0.82, 0.42, 0.6)
		dot.shadow_size = 4
	_account_dot.add_theme_stylebox_override("panel", dot)
	_account_button.text = "Sign out" if signed_in else "Sign in…"
	_single.client = client
	_single.clear_online()
	_single.refresh()
	_multi.client = client
	_multi.refresh()


# --- Sign in -------------------------------------------------------------------------

func _build_signin(p: VBoxContainer) -> void:
	p.add_child(_label("Sign in", 34, Color.WHITE))
	p.add_child(_label("Use your rc-track-sim website account to drive your own tracks and everyone's public tracks. The game keeps you signed in; your password isn't stored.", 18, Color(0.75, 0.77, 0.8)))
	var g := _row(p)
	_google_button = _button("Sign in with Google", _do_google, g)
	_google_cancel = _button("Cancel", func() -> void: client.cancel_google(), g)
	_google_cancel.visible = false
	p.add_child(_label("Opens your web browser at Google's sign-in (take the headset off for this bit in VR), then comes back here.", 16, Color(0.6, 0.62, 0.66)))
	_section(p, "Or with email and password")
	_email = LineEdit.new()
	_email.placeholder_text = "you@example.com"
	_email.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	p.add_child(_email)
	_section(p, "Password")
	_password = LineEdit.new()
	_password.secret = true
	_password.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_PASSWORD
	_password.text_submitted.connect(func(_t: String) -> void: _do_sign_in())
	p.add_child(_password)
	var r := _row(p)
	_button("Sign in", _do_sign_in, r)
	_button("Forgot password", _do_reset, r)
	_button("Back", back, r)
	_signin_status = _label("", 18, Color(1.0, 0.75, 0.45))
	p.add_child(_signin_status)
	_spacer(p)
	p.add_child(_label("No account yet? Register on the website (rc-track-sim.vercel.app).", 16, Color(0.6, 0.62, 0.66)))


func _do_sign_in() -> void:
	if client == null or _signin_busy:
		return
	_signin_busy = true
	_signin_status.text = "Signing in…"
	var error: String = await client.sign_in(_email.text, _password.text)
	_signin_busy = false
	_password.text = ""
	if error != "":
		_signin_status.text = error
		return
	_signin_status.text = ""
	refresh_account()
	back()


func _do_google() -> void:
	if client == null or _signin_busy:
		return
	_signin_busy = true
	_google_cancel.visible = true
	_google_button.disabled = true
	_signin_status.text = "Waiting for Google sign-in in your web browser…"
	var error: String = await client.sign_in_with_google()
	_signin_busy = false
	_google_cancel.visible = false
	_google_button.disabled = false
	if error != "":
		_signin_status.text = error
		return
	_signin_status.text = ""
	refresh_account()
	back()


func _do_reset() -> void:
	if client == null or _signin_busy:
		return
	if _email.text.strip_edges() == "":
		_signin_status.text = "Enter your email first."
		return
	_signin_busy = true
	var error: String = await client.send_password_reset(_email.text)
	_signin_busy = false
	_signin_status.text = error if error != "" else "Password reset email sent to %s." % _email.text.strip_edges()


# --- Single player -----------------------------------------------------------------

func _on_single_request(what: String, arg) -> void:
	match what:
		"back":
			back()
		"sign_in":
			go("signin")
		"setup":
			go("setup")
		"host":
			action.emit("online_host", arg)
		_:
			action.emit(what, arg)


# --- Multiplayer ---------------------------------------------------------------------

func _on_event_request(what: String, _arg) -> void:
	match what:
		"back":
			back()
		"drive":
			action.emit("online_drive", null)


func _on_results_request(what: String, arg) -> void:
	match what:
		"back":
			back()
		"open":
			_event.race = null
			_event.saved = arg
			_event.refresh()
			go("event")


func _on_multi_request(what: String, arg) -> void:
	match what:
		"back":
			back()
		"sign_in":
			go("signin")
		"host", "host_meeting":
			_single.host_mode = true
			_single.meeting = what == "host_meeting"
			_single.refresh()
			go("single")
		"event":
			_event.race = _multi.race
			_event.saved = null
			_event.refresh()
			go("event")
		"results":
			_results.client = client
			go("results")
			_results.load_events()
		_:
			action.emit("online_" + what, arg)


## The room being raced in (null when not in one).
func set_online(race) -> void:
	_multi.race = race
	if _event.saved == null:
		_event.race = race
	if race != null and not race.changed.is_connected(_multi.refresh):
		race.changed.connect(_multi.refresh)
		race.changed.connect(func() -> void:
			if _event.race == race:
				_event.refresh())
	_multi.refresh()


## A race meeting was just hosted: straight to its setup (Back is the room).
func open_event() -> void:
	_event.race = _multi.race
	_event.saved = null
	_event.refresh()
	go("event")


## While hosting or joining: busy, and the error if it failed.
func set_online_busy(busy: bool, error := "") -> void:
	_multi.busy = busy
	_multi.error = error
	_multi.refresh()


# --- Options -------------------------------------------------------------------------

func _build_options(p: VBoxContainer) -> void:
	p.add_child(_label("Options", 34, Color.WHITE))
	_section(p, "Graphics")
	var r := HFlowContainer.new() # wraps if the labels outgrow the panel
	r.add_theme_constant_override("h_separation", 10)
	r.add_theme_constant_override("v_separation", 10)
	p.add_child(r)
	_colour_button = _button("", func() -> void: action.emit("colour", null), r)
	_scale_button = _button("", func() -> void: action.emit("vr_scale", null), r)
	_fullscreen_button = _button("", func() -> void: action.emit("fullscreen", null), r)
	_fps_button = _button("", func() -> void: action.emit("show_fps", null), r)
	_size_label = _label("", 17, Color(0.6, 0.62, 0.66))
	_size_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	p.add_child(_size_label)
	_vr_button = _button("Enter VR", func() -> void: action.emit("vr", null), _row(p))
	_section(p, "Sound")
	_sound_button = _button("", func() -> void: action.emit("volume", null), _row(p))
	_section(p, "Controls")
	_button("Controllers…", func() -> void: go("devices"), _row(p))
	p.add_child(_label("Keyboard: W/↑ throttle, S/↓ brake, A D/← → steer, R reset, C camera, Space marshal, M sound, Esc pause, F11 fullscreen. Gamepads work without setup; transmitter dongles and Arduino joysticks need a one-off setup in Controllers.", 17, Color(0.6, 0.62, 0.66)))
	_spacer(p)
	_button("Back", back, _row(p))


# --- Pause menu (while driving) ----------------------------------------------------

func _build_pause(p: VBoxContainer) -> void:
	p.add_child(_label("Paused", 34, Color.WHITE))
	_session_label = _label("", 19, Color(0.75, 0.77, 0.8))
	p.add_child(_session_label)
	var r := _row(p)
	_button("Resume", func() -> void: action.emit("resume", null), r)
	_button("Reset car", func() -> void: action.emit("reset", null), r)
	_button("Marshal", func() -> void: action.emit("marshal", null), r)
	_recentre_button = _button("Recentre view", func() -> void: action.emit("recentre", null), r)
	_section(p, "Camera")
	_camera_buttons = _row(p)
	_spacer(p)
	r = _row(p)
	_button("Setup sheet…", func() -> void: go("setup"), r)
	_button("Options…", func() -> void: go("options"), r)
	r = _row(p)
	_pause_room = _button("Room…", func() -> void: go("multi"), r)
	_pause_restart = _button("Restart session", func() -> void: action.emit("restart", null), r)
	_pause_designer = _button("Back to designer", func() -> void: action.emit("designer", null), r)
	_pause_main = _button("Main menu", func() -> void: action.emit("main_menu", null), r)


# --- Results -------------------------------------------------------------------------

func _build_results(p: VBoxContainer) -> void:
	_results_title = _label("", 26, Color(0.75, 0.77, 0.8))
	p.add_child(_results_title)
	_results_main = _label("", 46, Color.WHITE)
	p.add_child(_results_main)
	_results_detail = RichTextLabel.new()
	_results_detail.bbcode_enabled = true
	_results_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_results_detail.add_theme_font_size_override("normal_font_size", 20)
	_results_detail.add_theme_font_size_override("bold_font_size", 21)
	p.add_child(_results_detail)
	var r := _row(p)
	_button("Drive again", func() -> void: action.emit("restart", null), r)
	_button("Single player", func() -> void:
		action.emit("main_menu", null)
		go("single"), r)
	_button("Main menu", func() -> void: action.emit("main_menu", null), r)


## r: {track, minutes, laps, total, best, lap_times: Array, lap_valid: Array}
func show_results(r: Dictionary) -> void:
	_results_title.text = "Timed practice · %d min · %s" % [r.minutes, r.track]
	_results_main.text = "%d lap%s in %.2f" % [r.laps, "" if r.laps == 1 else "s", r.total]
	var t := ""
	if r.best != null:
		t += "[b]Best lap[/b]  %.3f\n" % r.best
	if r.laps > 0:
		t += "[b]Average[/b]  %.3f\n" % (r.total / r.laps)
	t += "\n"
	for i in r.lap_times.size():
		var lap_time: float = r.lap_times[i]
		var best: bool = r.best != null and is_equal_approx(lap_time, r.best)
		var mark := "  [color=#ffb066]best[/color]" if best else ""
		if not r.lap_valid[i]:
			mark = "  [color=#a0a4aa](cut, not counted)[/color]"
		t += "Lap %d   %.3f%s\n" % [i + 1, lap_time, mark]
	_results_detail.text = t
	open("results")


## Called whenever the menu opens or the main scene's state changes.
func refresh(s: Dictionary) -> void:
	state = s
	for child in _camera_buttons.get_children():
		child.queue_free()
	for mode in s.cameras:
		var b := _button(s.camera_labels[mode], func() -> void: action.emit("camera", mode), _camera_buttons)
		b.toggle_mode = true
		b.set_pressed_no_signal(mode == s.camera_mode)
	_recentre_button.visible = s.in_vr
	_session_label.text = s.get("session_text", "")
	var online: bool = s.get("online", false)
	_pause_room.visible = online
	_pause_restart.visible = not online
	_pause_main.text = "Leave room" if online else "Main menu"
	_pause_designer.visible = s.get("from_designer", false)
	_designer_button.disabled = s.in_vr
	_designer_sub.text = "Desktop only" if s.in_vr else "Build your club's layout"
	_designer_button.get_meta("update").call()
	_update_panel_style()
	_vr_drive.set_pressed_no_signal(s.vr_drive)
	_colour_button.text = "Colours: " + s.colour
	_scale_button.text = "VR resolution: " + s.vr_scale
	_sound_button.text = "Sound: " + s.volume
	_fullscreen_button.text = "Fullscreen: %s (F11)" % ("On" if s.get("fullscreen", false) else "Off")
	_fps_button.text = "FPS counter: %s" % ("On" if s.get("show_fps", false) else "Off")
	_size_label.text = s.vr_size
	if s.has("setup"):
		_pages.setup.set_setup(s.setup)
	_single.local_tracks = s.tracks
	if s.has("prefs"):
		_single.prefs = s.prefs.duplicate()
	_single.refresh()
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
	_button("Back", back, _row(p))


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
