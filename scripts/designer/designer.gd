## The track designer (port of the website's components/TrackDesigner.tsx),
## full screen on the desktop. Everything the website's designer does: signed
## in, designs save to your account (trackDesigns), with public/private,
## official club tracks (club reps and admins), copies of public tracks and
## comments, all under the website's Firestore rules. Signed out, designs
## save on this computer (user://designs). Track sets load from your account
## (or use the built-in pieces).
extends Control

## "close" (back to the main menu), "drive" (track dictionary), "tracks_changed"
## (a website track was saved: lists of tracks are out of date).
signal request(what: String, arg)

const DesignModel = preload("res://scripts/designer/design_model.gd")
const DesignCanvas = preload("res://scripts/designer/design_canvas.gd")
const DesignStore = preload("res://scripts/designer/design_store.gd")
const HallPlan = preload("res://scripts/designer/hall_plan.gd")
const HallMargins = preload("res://scripts/hall_margins.gd")
const PdfExport = preload("res://scripts/designer/pdf_export.gd")
const TrackLoader = preload("res://scripts/track_loader.gd")
const UiStyle = preload("res://scripts/ui_style.gd")
const Assets = preload("res://scripts/assets.gd")

const BG := Color(0.055, 0.062, 0.078)
const PANEL := UiStyle.CARD
const DIM := Color(0.62, 0.64, 0.68)
const OK_COLOUR := Color(0.45, 0.85, 0.55)
const WARN_COLOUR := Color(1.0, 0.72, 0.45)
const ERROR_COLOUR := Color(1.0, 0.5, 0.42)
const SNAP_MODES := [["45", "45 degrees"], ["22.5", "22.5 degrees"], ["infinite", "Infinite / Free rotation"]]

var client # FirebaseClient
var model := DesignModel.new()
var canvas: DesignCanvas
var read_only := false
var read_only_owner := ""
var dirty := false
var angle_snap := "45"
var track_sets: Array = []
var track_set_notice := ""
var visibility := "private"
var official := {"on": false, "club_id": "", "club_name": ""}
var profile = null # the website profile (username, role, clubId) when signed in
var clubs: Array = [] # [{id, name}] the clubs you can publish official tracks for
var busy := false

var _visibility_buttons := {}
var _visibility_box: VBoxContainer
var _club_box: VBoxContainer
var _club_pick: OptionButton
var _club_fixed: Label
var _official_check: CheckBox
var _comments_button: Button
var _comments_dialog: AcceptDialog
var _comments_list: VBoxContainer
var _comment_text: TextEdit
var _comment_status: Label
var _comment_post: Button
var _comment_as: Label
var _comments: Array = []
var _editing_comment := ""

var _name: LineEdit
var _badge: Label
var _save: Button
var _copy: Button
var _pdf: Button
var _drive: Button
var _message: Label
var _settings: PanelContainer
var _length: SpinBox
var _width: SpinBox
var _rostrum_buttons := {}
var _margin_rows := {} # side: {on: CheckBox, gap: SpinBox, tables: CheckBox}
var _margin_note: Label
var _hall_plan: HallPlan
var _sets: OptionButton
var _set_note: Label
var _palette: VBoxContainer
var _area_title: Label
var _placed: Label
var _validation_bar: Label
var _tools := {}
var _snap_mode: OptionButton
var _angle_box: HBoxContainer
var _angle_value: Label
var _validate: CheckButton
var _messages: VBoxContainer
var _message_count: Label
var _picking_toggle: Button
var _picking: VBoxContainer
var _open_dialog: AcceptDialog
var _open_tabs: TabContainer
var _confirm: ConfirmationDialog
var _file_dialog: FileDialog
var _validation_index := 0
var _sets_loading := false
var _website_lists := {"mine": null, "public": null}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.color = BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)
	_build_toolbar(root)
	_message = _label("", 15, WARN_COLOUR)
	_message.visible = false
	root.add_child(_message)
	_build_settings(root)
	var work := HBoxContainer.new()
	work.size_flags_vertical = Control.SIZE_EXPAND_FILL
	work.add_theme_constant_override("separation", 10)
	root.add_child(work)
	_build_palette(work)
	_build_area(work)
	_build_dialogs()
	_build_comments()
	model.changed.connect(_on_model_changed)
	canvas.model = model
	canvas.selection_changed.connect(_refresh_tools)
	canvas.edited.connect(_mark_dirty)
	new_design()
	_refresh_sets()
	_load_profile()


# --- Building the screen ---------------------------------------------------------------------

func _label(text: String, size := 16, color := Color(0.92, 0.92, 0.92)) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _button(text: String, on_press: Callable, parent: Control, tip := "") -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 16)
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b


func _panel(parent: Control, colour := PANEL) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", UiStyle.card_style(12, colour))
	parent.add_child(p)
	return p


func _build_toolbar(root: VBoxContainer) -> void:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	root.add_child(bar)
	var logo := TextureRect.new()
	logo.texture = Assets.texture("res://assets/ui/logo.png")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.custom_minimum_size = Vector2(190, 64)
	bar.add_child(logo)
	_badge = _label("", 15, WARN_COLOUR)
	_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(_badge)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(gap)
	_name = LineEdit.new()
	_name.placeholder_text = "Name this track design"
	_name.custom_minimum_size = Vector2(280, 0)
	_name.add_theme_font_size_override("font_size", 16)
	_name.text_changed.connect(func(t: String) -> void:
		model.name = t
		_mark_dirty())
	bar.add_child(_name)
	_button("New", func() -> void: _confirm_discard(new_design), bar, "Start a new design")
	bar.get_child(-1).custom_minimum_size = Vector2(0, 40)
	_button("Open…", _show_open, bar, "Open a design from this computer or the website")
	_save = _button("Save", save_design, bar, "Save this design (to your account when signed in)")
	_save.icon = UiStyle.icon("device-floppy")
	_copy = _button("Make a copy", make_copy, bar, "Copy this public track to your account to edit it")
	_comments_button = _button("Comments", _show_comments, bar, "Comments on this public track")
	_pdf = _button("Export PDF", _export_pdf, bar, "Export the track layout as a PDF")
	_button("Settings", func() -> void: _settings.visible = not _settings.visible, bar, "Track size, rostrum and the gaps to the walls").icon = UiStyle.icon("settings")
	_drive = UiStyle.primary(_button("Drive track", _drive_pressed, bar, "Drive this layout"), "player-play")
	_button("Main menu", func() -> void: _confirm_discard(func() -> void: request.emit("close", null)), bar).icon = UiStyle.icon("arrow-left")


func _build_settings(root: VBoxContainer) -> void:
	_settings = _panel(root)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 10)
	_settings.add_child(rows)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	rows.add_child(row)
	var info := VBoxContainer.new()
	info.add_child(_label("Track settings", 20, Color.WHITE))
	info.add_child(_label("The size of the racing area, and the hall round it.", 14, DIM))
	row.add_child(info)
	_length = _spin("Track length", row)
	_width = _spin("Track width", row)
	_length.value_changed.connect(func(v: float) -> void:
		model.track_length = v
		model.touch()
		_mark_dirty())
	_width.value_changed.connect(func(v: float) -> void:
		model.track_width = v
		model.touch()
		_mark_dirty())
	var ros := VBoxContainer.new()
	ros.add_child(_label("Rostrum position", 14, DIM))
	var buttons := HBoxContainer.new()
	ros.add_child(buttons)
	for pos in ["top", "bottom", "left", "right"]:
		var b := _button(pos.capitalize(), func() -> void:
			model.rostrum = pos
			model.touch()
			_mark_dirty(), buttons)
		b.toggle_mode = true
		_rostrum_buttons[pos] = b
	row.add_child(ros)
	_visibility_box = VBoxContainer.new()
	row.add_child(_visibility_box)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(gap)
	var close := _button("×", func() -> void: _settings.visible = false, row, "Close settings")
	close.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var row2 := _build_margins(rows)
	_visibility_box.add_child(_label("Who can view this track?", 14, DIM))
	var vis := HBoxContainer.new()
	_visibility_box.add_child(vis)
	for v in ["private", "public"]:
		var b := _button(v.capitalize(), func() -> void:
			if v == "private" and official.on:
				return
			visibility = v
			_mark_dirty(), vis)
		b.toggle_mode = true
		_visibility_buttons[v] = b
	_visibility_buttons.private.tooltip_text = "Only you can see this track"
	_visibility_buttons.public.tooltip_text = "Other signed-in users can see this track"
	_club_box = VBoxContainer.new()
	_club_box.add_child(_label("Club publishing", 14, DIM))
	var club_row := HBoxContainer.new()
	club_row.add_theme_constant_override("separation", 10)
	_club_box.add_child(club_row)
	_club_pick = OptionButton.new()
	_club_pick.add_theme_font_size_override("font_size", 15)
	_club_pick.item_selected.connect(func(i: int) -> void:
		official.club_id = str(_club_pick.get_item_metadata(i))
		_refresh_all())
	club_row.add_child(_club_pick)
	_club_fixed = _label("", 15)
	_club_fixed.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	club_row.add_child(_club_fixed)
	_official_check = CheckBox.new()
	_official_check.text = "Official track for this club"
	_official_check.add_theme_font_size_override("font_size", 15)
	_official_check.focus_mode = Control.FOCUS_NONE
	_official_check.toggled.connect(func(on: bool) -> void: _set_official(on))
	club_row.add_child(_official_check)
	var club_help := _label("Making a track official automatically makes it public. Club Reps can only publish for their assigned club.", 13, DIM)
	club_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	club_help.custom_minimum_size = Vector2(300, 0)
	_club_box.add_child(club_help)
	row2.add_child(_club_box)


## Margins: a gap between the track and the wall on each side, how big, and
## whether it has pit tables; with a plan of the hall they make. Returns the
## row they are in. Kept low, to leave room for the track area.
func _build_margins(rows: VBoxContainer) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	rows.add_child(row)
	var box := VBoxContainer.new()
	row.add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	head.add_child(_label("Margins between the track and the walls", 14, DIM))
	_margin_note = _label("", 13, UiStyle.ACCENT)
	head.add_child(_margin_note)
	box.add_child(head)
	var sides := HBoxContainer.new()
	sides.add_theme_constant_override("separation", 20)
	box.add_child(sides)
	for side: String in HallMargins.SIDES:
		var on := CheckBox.new()
		on.text = side.capitalize()
		on.tooltip_text = "Is there a gap between the track and the wall on this side?"
		on.custom_minimum_size = Vector2(98, 0)
		var gap := SpinBox.new()
		gap.min_value = 0.0
		gap.max_value = HallMargins.MAX_GAP
		gap.step = 0.05
		gap.custom_arrow_step = 0.1
		gap.suffix = "m"
		gap.custom_minimum_size = Vector2(110, 0)
		gap.get_line_edit().add_theme_font_size_override("font_size", 16)
		var tables := CheckBox.new()
		tables.text = "Pit tables"
		tables.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		tables.tooltip_text = "Pit tables need a gap of %s m or more" % HallMargins.TABLE_ROOM
		for c: CheckBox in [on, tables]:
			c.add_theme_font_size_override("font_size", 15)
			c.focus_mode = Control.FOCUS_NONE
		on.toggled.connect(func(yes: bool) -> void: _set_margin(side, 1.0 if yes else 0.0, yes and tables.button_pressed))
		gap.value_changed.connect(func(v: float) -> void: _set_margin(side, v, tables.button_pressed))
		tables.toggled.connect(func(yes: bool) -> void: _set_margin(side, gap.value, yes))
		var cell := VBoxContainer.new()
		var line := HBoxContainer.new()
		line.add_child(on)
		line.add_child(gap)
		cell.add_child(line)
		cell.add_child(tables)
		sides.add_child(cell)
		_margin_rows[side] = {"on": on, "gap": gap, "tables": tables}
	_hall_plan = HallPlan.new()
	_hall_plan.model = model
	_hall_plan.custom_minimum_size = Vector2(190, 105)
	_hall_plan.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_hall_plan)
	return row


func _set_margin(side: String, gap: float, tables: bool) -> void:
	model.set_margin(side, gap, tables)
	_mark_dirty()


func _refresh_margins() -> void:
	var m: Dictionary = model.hall_margins if model.hall_margins != null else HallMargins.standard(model.rostrum)
	var real := HallMargins.effective(m, model.rostrum)
	var notes: Array[String] = []
	var tight := false
	for side: String in _margin_rows:
		var r: Dictionary = _margin_rows[side]
		var gap: float = m[side].gap
		r.on.set_pressed_no_signal(gap > 0.0)
		r.gap.set_value_no_signal(gap)
		r.tables.set_pressed_no_signal(m[side].pitTables)
		r.on.disabled = read_only
		r.gap.editable = not read_only and gap > 0.0
		var fits: bool = real[side].gap >= HallMargins.TABLE_ROOM - 0.001
		r.tables.disabled = read_only or (not fits and not m[side].pitTables)
		if side == model.rostrum and gap < HallMargins.ROSTRUM_ROOM:
			notes.append("%s: just enough room is left for the rostrum (%s m)." % [side.capitalize(), HallMargins.ROSTRUM_ROOM])
		elif not fits and (gap > 0.0 or m[side].pitTables):
			tight = true
	if tight:
		notes.append("Pit tables need a gap of %s m or more." % HallMargins.TABLE_ROOM)
	_margin_note.text = "  ".join(notes)
	_hall_plan.queue_redraw()


func _spin(caption: String, parent: Control) -> SpinBox:
	var box := VBoxContainer.new()
	box.add_child(_label(caption, 14, DIM))
	var s := SpinBox.new()
	s.min_value = 1.0
	s.max_value = 50.0
	s.step = 0.1
	s.suffix = "m"
	s.custom_minimum_size = Vector2(130, 0)
	s.get_line_edit().add_theme_font_size_override("font_size", 16)
	box.add_child(s)
	parent.add_child(box)
	return s


func _build_palette(work: HBoxContainer) -> void:
	var panel := _panel(work)
	panel.custom_minimum_size = Vector2(270, 0)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 8)
	scroll.add_child(col)
	var pieces_head := UiStyle.section("Track pieces", 15)
	pieces_head.add_theme_color_override("font_color", UiStyle.ACCENT_TEXT)
	col.add_child(pieces_head)
	var avail := _label("Available pieces", 24, Color.WHITE)
	avail.add_theme_font_override("font", UiStyle.FONT_BOLD)
	col.add_child(avail)
	col.add_child(_label("Track set", 14, DIM))
	_sets = OptionButton.new()
	_sets.add_theme_font_size_override("font_size", 15)
	_sets.fit_to_longest_item = false
	_sets.clip_text = true
	_sets.item_selected.connect(func(i: int) -> void:
		model.track_set_id = str(_sets.get_item_metadata(i))
		track_set_notice = ""
		canvas.set_selection([], "")
		_mark_dirty()
		_refresh_all())
	col.add_child(_sets)
	_set_note = _label("", 14, DIM)
	_set_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_set_note)
	_palette = VBoxContainer.new()
	_palette.add_theme_constant_override("separation", 6)
	col.add_child(_palette)
	var hint := _label("Drag a piece onto the track area. Click a piece to select it, drag to move it (it snaps to nearby ends and walls), Ctrl/Shift-click or drag a box to select several.\n\nKeys: arrows rotate (←/→) and change length (↑/↓), Delete removes, L locks, Ctrl+Z / Ctrl+Y undo and redo.", 13, DIM)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(hint)


func _group(parent: Control, caption: String) -> HBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	box.add_child(UiStyle.section(caption, 13))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	box.add_child(row)
	parent.add_child(box)
	return row


func _build_area(work: HBoxContainer) -> void:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 8)
	work.add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	_area_title = _label("", 16, DIM)
	_area_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_area_title)
	_validation_bar = _label("", 16, OK_COLOUR)
	head.add_child(_validation_bar)
	_placed = _label("", 15, DIM)
	_placed.custom_minimum_size = Vector2(110, 0)
	_placed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(_placed)
	# Editing tools, grouped as on the website.
	var tools_panel := _panel(col)
	var tools := HFlowContainer.new()
	tools.add_theme_constant_override("h_separation", 18)
	tools.add_theme_constant_override("v_separation", 6)
	tools_panel.add_child(tools)
	var g := _group(tools, "Edit")
	_tools.undo = _button("↶ Undo", _undo, g, "Undo last change (Ctrl+Z)")
	_tools.redo = _button("↷ Redo", _redo, g, "Redo last undone change (Ctrl+Y)")
	_tools.delete = _button("Delete", _delete, g, "Delete selected piece(s) (Delete)")
	g = _group(tools, "Transform")
	_tools.shorter = _button("← − →", func() -> void: _change_length(-1), g, "Use the next shorter available piece (↓)")
	_tools.longer = _button("← + →", func() -> void: _change_length(1), g, "Use the next longer available piece (↑)")
	_tools.rot_left = _button("↺ 45°", func() -> void: _rotate(-1), g, "Rotate anti-clockwise (←)")
	_tools.rot_right = _button("↻ 45°", func() -> void: _rotate(1), g, "Rotate clockwise (→)")
	_tools.duplicate = _button("Duplicate", _duplicate, g, "Duplicate selected piece(s)")
	g = _group(tools, "Angle snapping")
	_snap_mode = OptionButton.new()
	_snap_mode.add_theme_font_size_override("font_size", 15)
	for m in SNAP_MODES:
		_snap_mode.add_item(m[1])
	_snap_mode.item_selected.connect(func(i: int) -> void:
		angle_snap = SNAP_MODES[i][0]
		_refresh_tools())
	g.add_child(_snap_mode)
	_angle_box = HBoxContainer.new()
	_angle_value = _label("", 16)
	_angle_value.custom_minimum_size = Vector2(70, 0)
	_angle_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_angle_value.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_angle_box.add_child(_angle_value)
	_tools.angle_up = _button("▲", func() -> void: _nudge_angle(1), _angle_box, "Increase rotation by 1 degree")
	_tools.angle_down = _button("▼", func() -> void: _nudge_angle(-1), _angle_box, "Decrease rotation by 1 degree")
	g.add_child(_angle_box)
	g = _group(tools, "Validation")
	_validate = CheckButton.new()
	_validate.text = "Validate connections & layout"
	_validate.add_theme_font_size_override("font_size", 15)
	_validate.focus_mode = Control.FOCUS_NONE
	_validate.button_pressed = true
	_validate.toggled.connect(func(on: bool) -> void:
		canvas.validation = on
		canvas.queue_redraw()
		_refresh_all())
	g.add_child(_validate)
	g = _group(tools, "Measure")
	_tools.measure = _button("Measure", func() -> void:
		canvas.measure_mode = not canvas.measure_mode
		_refresh_tools(), g, "Click two points to measure (on a piece, it measures to its centre line)")
	_tools.measure_delete = _button("Delete measurement", func() -> void:
		model.delete_measurement(canvas.selected_measurement)
		canvas.selected_measurement = -1
		_mark_dirty(), g, "Delete the selected measurement")
	g = _group(tools, "Race direction")
	_tools.arrow = _button("➜ Add arrow", func() -> void:
		if model.direction_arrow == null:
			model.direction_arrow = {"x": 50.0, "y": 20.0, "rotation": 0.0}
			model.touch()
			_mark_dirty(), g, "Add a race direction arrow (drag it to move)")
	_tools.arrow_left = _button("↺", func() -> void: _rotate_arrow(-1), g, "Rotate arrow anti-clockwise 45 degrees")
	_tools.arrow_right = _button("↻", func() -> void: _rotate_arrow(1), g, "Rotate arrow clockwise 45 degrees")
	_tools.arrow_delete = _button("Delete", func() -> void:
		model.direction_arrow = null
		model.touch()
		_mark_dirty(), g, "Delete race direction arrow")
	g = _group(tools, "Lock")
	_tools.lock = _button("Lock", _toggle_lock, g, "Lock or unlock selected piece(s) (L)")
	# The track area.
	canvas = DesignCanvas.new()
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas.custom_minimum_size = Vector2(400, 300)
	col.add_child(canvas)
	# Messages and the picking list.
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 10)
	col.add_child(bottom)
	var msg_panel := _panel(bottom)
	msg_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	msg_panel.custom_minimum_size = Vector2(0, 116)
	var msg_col := VBoxContainer.new()
	msg_panel.add_child(msg_col)
	var mh := HBoxContainer.new()
	msg_col.add_child(mh)
	var mt := _label("Messages", 19, Color.WHITE)
	mt.add_theme_font_override("font", UiStyle.FONT_BOLD)
	mt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mh.add_child(mt)
	_message_count = _label("", 14, DIM)
	mh.add_child(_message_count)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	msg_col.add_child(scroll)
	_messages = VBoxContainer.new()
	_messages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_messages)
	var pick_panel := _panel(bottom)
	pick_panel.custom_minimum_size = Vector2(300, 116)
	var pick_col := VBoxContainer.new()
	pick_panel.add_child(pick_col)
	_picking_toggle = _button("▤ Picking list  ⌄", func() -> void:
		_picking.visible = not _picking.visible
		_refresh_picking(), pick_col)
	var pick_scroll := ScrollContainer.new()
	pick_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pick_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pick_col.add_child(pick_scroll)
	_picking = VBoxContainer.new()
	_picking.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_picking.visible = false
	pick_scroll.add_child(_picking)


func _build_dialogs() -> void:
	_confirm = ConfirmationDialog.new()
	_confirm.title = "Unsaved changes"
	_confirm.dialog_text = "This design has changes that aren't saved. Discard them?"
	_confirm.ok_button_text = "Discard"
	add_child(_confirm)
	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.filters = PackedStringArray(["*.pdf ; PDF"])
	_file_dialog.title = "Export the track layout"
	_file_dialog.file_selected.connect(_write_pdf)
	add_child(_file_dialog)
	_open_dialog = AcceptDialog.new()
	_open_dialog.title = "Open a track design"
	_open_dialog.ok_button_text = "Close"
	_open_dialog.min_size = Vector2i(760, 560)
	_open_tabs = TabContainer.new()
	_open_tabs.custom_minimum_size = Vector2(740, 500)
	_open_dialog.add_child(_open_tabs)
	for tab in [["local", "This computer"], ["mine", "My website tracks"], ["public", "Public tracks"]]:
		var page := VBoxContainer.new()
		page.name = tab[1]
		page.set_meta("source", tab[0])
		var list := ItemList.new()
		list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		list.add_theme_font_size_override("font_size", 16)
		list.item_activated.connect(func(i: int) -> void: _open_item(tab[0], i))
		page.add_child(list)
		var row := HBoxContainer.new()
		page.add_child(row)
		var status := _label("", 14, DIM)
		status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(status)
		if tab[0] == "local":
			_button("Delete", func() -> void: _delete_local(list), row, "Delete the selected design from this computer")
		else:
			_button("Refresh", func() -> void:
				_website_lists[tab[0]] = null
				_fill_open_tab(page), row)
		_button("Open", func() -> void:
			var sel := list.get_selected_items()
			if not sel.is_empty():
				_open_item(tab[0], sel[0]), row)
		_open_tabs.add_child(page)
	_open_tabs.tab_changed.connect(func(i: int) -> void: _fill_open_tab(_open_tabs.get_child(i)))
	add_child(_open_dialog)


# --- Designs ---------------------------------------------------------------------------------

func _confirm_discard(then: Callable) -> void:
	if not dirty or read_only:
		then.call()
		return
	for c in _confirm.confirmed.get_connections():
		_confirm.confirmed.disconnect(c.callable)
	_confirm.confirmed.connect(then, CONNECT_ONE_SHOT)
	_confirm.popup_centered()


func new_design() -> void:
	model.load_dict({"trackLength": 12, "trackWidth": 8, "rostrum": "bottom", "placedPieces": [], "hallMargins": HallMargins.none()})
	model.local_id = ""
	model.website_id = ""
	read_only = false
	read_only_owner = ""
	visibility = "private"
	official = {"on": false, "club_id": "", "club_name": ""}
	_settings.visible = true
	_after_load()
	_pick_default_set("")


func _after_load() -> void:
	canvas.read_only = read_only
	canvas.measure_mode = false
	canvas.set_selection([], "")
	_name.text = model.name
	_length.set_value_no_signal(model.track_length)
	_width.set_value_no_signal(model.track_width)
	dirty = false
	_show_message("")
	_refresh_all()


func load_design(data: Dictionary, local_id := "", website_id := "", owner := "", editable := true) -> void:
	model.load_dict(data)
	model.local_id = local_id
	model.website_id = website_id
	read_only = not editable
	read_only_owner = owner
	visibility = "public" if data.get("visibility") == "public" else "private"
	official = {"on": data.get("officialClubTrack") == true,
		"club_id": str(data.get("officialClubId", "")) if data.get("officialClubId") is String else "",
		"club_name": str(data.get("officialClubName", "")) if data.get("officialClubName") is String else ""}
	_settings.visible = false
	_after_load()
	_pick_default_set(model.track_set_id)


func save_design() -> void:
	if busy:
		return
	if read_only:
		_show_message("This is a public track and can only be viewed here. Make a copy to edit it.")
		return
	if model.name.strip_edges() == "":
		_show_message("Please enter a name for your track design.")
		_name.grab_focus()
		return
	if not _signed_in():
		var first := model.local_id == ""
		var id := DesignStore.write(model.local_id, model.to_dict())
		if id == "":
			_show_message("Unable to save the track design. Please try again.", true)
			return
		model.local_id = id
		dirty = false
		_show_message(("Track design saved on this computer." if first else "Track changes saved on this computer.") + " Sign in to save it to your account.")
		_refresh_all()
		return
	if model.track_set_id == "" or model.track_set_id == DesignStore.BUILT_IN_SET.id:
		_show_message("Please select one of your track sets before saving (the website needs a real track set).")
		return
	var role := _role()
	var club := ""
	if official.on:
		club = official.club_id if official.club_id != "" else (_assigned_club() if role == "clubRep" else "")
		if club == "":
			_show_message("Your Club Rep account must be assigned to a club before it can publish an official track." if role == "clubRep" else "Select a club for this official track.")
			return
	var club_name := _club_name(club) if club != "" else ""
	var data := _track_fields()
	data["visibility"] = "public" if official.on else visibility
	busy = true
	_show_message("Saving…")
	_refresh_all()
	var code := 0
	var creating := model.website_id == ""
	if creating:
		data["officialClubTrack"] = official.on
		data["officialClubId"] = club if club != "" else null
		data["officialClubName"] = club_name if club_name != "" else null
		data["officialClubTrackBy"] = client.uid if official.on else null
		var stamps := ["createdAt", "updatedAt"]
		if official.on:
			stamps.append("officialClubTrackAt")
		else:
			data["officialClubTrackAt"] = null
		var id: String = client.new_doc_id()
		code = await client.firestore_commit("trackDesigns/" + id, data, null, stamps, false)
		if code == 200:
			model.website_id = id
	else:
		var mask := data.keys()
		if data.visibility == "public":
			mask.append("ownerEmail") # (deleted, as the website does)
		code = await client.firestore_commit("trackDesigns/" + model.website_id, data, mask, ["updatedAt"], true)
	busy = false
	if code == 200:
		dirty = false
		official.club_id = club
		official.club_name = club_name
		_show_message("Track design saved successfully." if creating else "Track changes saved successfully.")
		request.emit("tracks_changed", null)
	else:
		_show_message("Unable to save the track design. Please try again.", true)
	_refresh_all()


## The fields every save writes (the website's trackData, without the
## official-club ones).
func _track_fields() -> Dictionary:
	var d := model.to_dict()
	d.erase("copiedFrom")
	d["ownerId"] = client.uid
	d["ownerName"] = str(profile.get("displayName", "")) if profile is Dictionary and profile.get("displayName") != null else ""
	d["ownerUsername"] = _username()
	return d


func make_copy() -> void:
	if not read_only or busy or not _signed_in():
		return
	busy = true
	_refresh_all()
	var data := _track_fields()
	data["name"] = "%s (Copy)" % (model.name.strip_edges() if model.name.strip_edges() != "" else "Untitled Track")
	data["visibility"] = "private"
	for f in ["officialClubTrack", "officialClubId", "officialClubName", "officialClubTrackBy", "officialClubTrackAt"]:
		data[f] = false if f == "officialClubTrack" else null
	var id: String = client.new_doc_id()
	var code: int = await client.firestore_commit("trackDesigns/" + id, data, null, ["createdAt", "updatedAt"], false)
	busy = false
	if code != 200:
		_show_message("Unable to copy this public track. Please try again.", true)
		_refresh_all()
		return
	load_design(data, "", id, "", true)
	_show_message("Copied to your tracks. You can edit it now.")
	request.emit("tracks_changed", null)


func _set_official(on: bool) -> void:
	if busy or on == official.on:
		return
	if model.website_id == "":
		official.on = on
		if on:
			visibility = "public"
		_mark_dirty()
		return
	var role := _role()
	var club: String = _assigned_club() if role == "clubRep" else official.club_id
	if on and club == "":
		_show_message("Your Club Rep account is not assigned to a club." if role == "clubRep" else "Select a club before marking this track official.")
		_refresh_all()
		return
	var club_name := _club_name(club) if club != "" else ""
	var fields := {"officialClubTrack": on, "officialClubId": club if on else null, "officialClubName": club_name if on and club_name != "" else null,
		"officialClubTrackBy": client.uid if on else null, "visibility": "public" if on else visibility}
	var stamps := ["updatedAt"]
	if on:
		stamps.append("officialClubTrackAt")
	else:
		fields["officialClubTrackAt"] = null
	busy = true
	_refresh_all()
	var code: int = await client.firestore_commit("trackDesigns/" + model.website_id, fields, fields.keys() + (["officialClubTrackAt"] if on else []), stamps, true)
	busy = false
	if code == 200:
		official = {"on": on, "club_id": club if on else "", "club_name": club_name if on else ""}
		if on:
			visibility = "public"
		_show_message(("Track marked official for %s." % (club_name if club_name != "" else "the selected club")) if on else "Official track status removed.")
		request.emit("tracks_changed", null)
	else:
		_show_message("Unable to change official track status. Please try again.", true)
	_refresh_all()


# --- Account ------------------------------------------------------------------------------------

func _signed_in() -> bool:
	return client != null and client.is_signed_in()


func _role() -> String:
	return str(profile.get("role", "user")) if profile is Dictionary else "user"


func _assigned_club() -> String:
	return str(profile.get("clubId", "")) if profile is Dictionary and profile.get("clubId") is String else ""


func _username() -> String:
	if profile is Dictionary and str(profile.get("username", "")).strip_edges() != "":
		return str(profile.username).strip_edges()
	return str(profile.get("displayName", "")) if profile is Dictionary and profile.get("displayName") != null else ""


func _club_name(id: String) -> String:
	for c in clubs:
		if c.id == id:
			return c.name
	return official.club_name if id == official.club_id else ""


## Your profile and the clubs you can publish for (call when the account changes).
func _load_profile() -> void:
	profile = null
	clubs = []
	if not _signed_in():
		_refresh_all()
		return
	profile = await client.fetch_profile()
	match _role():
		"admin":
			var r: Dictionary = await client.firestore_list("clubs")
			for d in r.docs:
				if str(d.data.get("name", "")) != "":
					clubs.append({"id": d.id, "name": str(d.data.name)})
			clubs.sort_custom(func(a, b) -> bool: return a.name.naturalnocasecmp_to(b.name) < 0)
		"clubRep":
			if _assigned_club() != "":
				var c: Dictionary = await client.firestore_get("clubs/" + _assigned_club())
				if c.data is Dictionary:
					clubs = [{"id": _assigned_club(), "name": str(c.data.get("name", ""))}]
	_refresh_all()


# --- Comments ----------------------------------------------------------------------------

func _build_comments() -> void:
	_comments_dialog = AcceptDialog.new()
	_comments_dialog.title = "Track comments"
	_comments_dialog.ok_button_text = "Close"
	_comments_dialog.min_size = Vector2i(720, 600)
	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(700, 540)
	col.add_theme_constant_override("separation", 8)
	_comments_dialog.add_child(col)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	_comments_list = VBoxContainer.new()
	_comments_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_comments_list.add_theme_constant_override("separation", 10)
	scroll.add_child(_comments_list)
	_comment_status = _label("", 14, WARN_COLOUR)
	_comment_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_comment_status)
	col.add_child(_label("Add a comment", 14, DIM))
	_comment_text = TextEdit.new()
	_comment_text.placeholder_text = "Share a thought about this track…"
	_comment_text.custom_minimum_size = Vector2(0, 90)
	_comment_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_comment_text.text_changed.connect(func() -> void:
		if _comment_text.text.length() > 1000:
			_comment_text.text = _comment_text.text.left(1000)
		_comment_post.disabled = busy or _comment_text.text.strip_edges() == "")
	col.add_child(_comment_text)
	var foot := HBoxContainer.new()
	col.add_child(foot)
	_comment_as = _label("", 14, DIM)
	_comment_as.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(_comment_as)
	_comment_post = _button("Post comment", _post_comment, foot)
	add_child(_comments_dialog)


func _show_comments() -> void:
	if model.website_id == "":
		return
	_comments_dialog.popup_centered()
	_editing_comment = ""
	await _load_comments()


func _load_comments() -> void:
	_comment_status.text = "Loading comments…"
	_render_comments()
	var r: Dictionary = await client.firestore_list("trackDesigns/%s/comments" % model.website_id)
	if r.code != 200:
		_comments = []
		_comment_status.text = "Unable to load comments for this track."
	else:
		_comments = r.docs.map(func(d) -> Dictionary:
			var c: Dictionary = d.data.duplicate()
			c["id"] = d.id
			return c)
		_comments.sort_custom(func(a, b) -> bool: return str(a.get("createdAt", "~")) < str(b.get("createdAt", "~")))
		_comment_status.text = ""
	_comments_button.text = "Comments (%d)" % _comments.size()
	_render_comments()


static func _comment_date(stamp) -> String:
	var ms: int = load("res://scripts/firebase_client.gd").timestamp_ms(stamp)
	if ms <= 0:
		return "Just now"
	var d := Time.get_date_dict_from_unix_time(ms / 1000)
	return "%d %s %d" % [d.day, ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][d.month - 1], d.year]


func _render_comments() -> void:
	for c in _comments_list.get_children():
		c.queue_free()
	_comment_as.text = "Commenting as " + (_username() if _username() != "" else "Racer")
	_comment_post.disabled = busy or _comment_text.text.strip_edges() == ""
	if _comments.is_empty():
		_comments_list.add_child(_label("No comments yet. Be the first to comment." if _comment_status.text == "" else "", 15, DIM))
		return
	for c in _comments:
		var card := _panel(_comments_list, Color(0.17, 0.18, 0.22))
		var col := VBoxContainer.new()
		card.add_child(col)
		var head := HBoxContainer.new()
		col.add_child(head)
		var who := _label("%s   ·   %s" % [str(c.get("authorUsername", "Racer")) if str(c.get("authorUsername", "")) != "" else "Racer", _comment_date(c.get("createdAt"))], 15, Color.WHITE)
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(who)
		var own: bool = str(c.get("authorId", "")) == client.uid
		if own and _editing_comment != c.id:
			_button("Edit", func() -> void:
				_editing_comment = c.id
				_render_comments(), head).disabled = busy
			_button("Delete", func() -> void: _delete_comment(c), head).disabled = busy
		if _editing_comment == c.id:
			var edit := TextEdit.new()
			edit.text = str(c.get("text", ""))
			edit.custom_minimum_size = Vector2(0, 90)
			edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
			col.add_child(edit)
			var row := HBoxContainer.new()
			row.alignment = BoxContainer.ALIGNMENT_END
			col.add_child(row)
			_button("Cancel", func() -> void:
				_editing_comment = ""
				_render_comments(), row).disabled = busy
			_button("Save changes", func() -> void: _save_comment(c, edit.text), row).disabled = busy
		else:
			var text := _label(str(c.get("text", "")), 15)
			text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			col.add_child(text)


func _post_comment() -> void:
	var text := _comment_text.text.strip_edges()
	if busy or text == "" or model.website_id == "":
		return
	if _username() == "":
		_comment_status.text = "Your account needs a username before you can comment."
		return
	busy = true
	_render_comments()
	var id: String = client.new_doc_id()
	var fields := {"authorId": client.uid, "authorUsername": _username(), "text": text}
	var code: int = await client.firestore_commit("trackDesigns/%s/comments/%s" % [model.website_id, id], fields, null, ["createdAt"], false)
	busy = false
	if code == 200:
		_comment_text.text = ""
		fields["id"] = id
		_comments.append(fields)
		_comments_button.text = "Comments (%d)" % _comments.size()
		_comment_status.text = ""
	else:
		_comment_status.text = "Unable to add your comment. Please try again."
	_render_comments()


func _save_comment(c: Dictionary, new_text: String) -> void:
	var text := new_text.strip_edges().left(1000)
	if text == "":
		_comment_status.text = "Comment cannot be empty."
		return
	busy = true
	_render_comments()
	var code: int = await client.firestore_commit("trackDesigns/%s/comments/%s" % [model.website_id, c.id], {"text": text}, ["text"], [], true)
	busy = false
	if code == 200:
		c.text = text
		_editing_comment = ""
		_comment_status.text = ""
	else:
		_comment_status.text = "Unable to save your comment. Please try again."
	_render_comments()


func _delete_comment(c: Dictionary) -> void:
	var ask := ConfirmationDialog.new()
	ask.dialog_text = "Delete this comment?"
	ask.ok_button_text = "Delete"
	ask.confirmed.connect(func() -> void:
		busy = true
		_render_comments()
		var code: int = await client.firestore_delete("trackDesigns/%s/comments/%s" % [model.website_id, c.id])
		busy = false
		if code == 200:
			_comments.erase(c)
			_comments_button.text = "Comments (%d)" % _comments.size()
			_comment_status.text = ""
		else:
			_comment_status.text = "Unable to delete your comment. Please try again."
		_render_comments())
	ask.visibility_changed.connect(func() -> void:
		if not ask.visible:
			ask.queue_free())
	add_child(ask)
	ask.popup_centered()


func _show_message(text: String, error := false) -> void:
	_message.text = text
	_message.visible = text != ""
	_message.add_theme_color_override("font_color", ERROR_COLOUR if error else WARN_COLOUR)


func _mark_dirty() -> void:
	if not read_only:
		dirty = true
		if _message.visible and _message.text.begins_with("Track"):
			_show_message("")
	_refresh_all()


func _on_model_changed() -> void:
	canvas.queue_redraw()


func _drive_pressed() -> void:
	if model.pieces.is_empty():
		return
	var track = TrackLoader.normalise(model.to_dict())
	if track != null:
		if track.name == "":
			track.name = "Untitled Track"
		request.emit("drive", track)


func _export_pdf() -> void:
	if model.pieces.is_empty():
		return
	var base := model.name.strip_edges() if model.name.strip_edges() != "" else "track-layout"
	_file_dialog.current_file = base.validate_filename() + ".pdf"
	_file_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	_file_dialog.popup_centered_ratio(0.6)


func _write_pdf(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_show_message("Couldn't write %s." % path.get_file(), true)
		return
	f.store_buffer(PdfExport.build(model, model.picking_list(_connector_types())))
	f.close()
	_show_message("Exported %s." % path.get_file())
	OS.shell_open(path)


# --- Opening ----------------------------------------------------------------------------------

func _show_open() -> void:
	_confirm_discard(func() -> void:
		_open_dialog.popup_centered()
		_fill_open_tab(_open_tabs.get_current_tab_control()))


func _fill_open_tab(page: Control) -> void:
	var source: String = page.get_meta("source")
	var list: ItemList = page.get_child(0)
	var status: Label = page.get_child(1).get_child(0)
	list.clear()
	var items: Array = []
	if source == "local":
		items = DesignStore.list()
		for d in items:
			list.add_item("%s   %s × %s m   %d pieces   %s" % [_design_name(d.data), d.data.get("trackLength", "?"), d.data.get("trackWidth", "?"),
				(d.data.get("placedPieces", []) as Array).size(), Time.get_datetime_string_from_unix_time(d.modified, true).substr(0, 16)])
		status.text = "%d design%s saved on this computer." % [items.size(), "" if items.size() == 1 else "s"] if not items.is_empty() else "No designs saved on this computer yet."
	elif client == null or not client.is_signed_in():
		status.text = "Sign in with your rc-track-sim account (in the main menu) to open your website tracks and public tracks."
	elif _website_lists[source] == null:
		status.text = "Loading…"
		var r: Dictionary = await client.fetch_tracks(source)
		_website_lists[source] = r.tracks
		if _open_dialog.visible and _open_tabs.get_current_tab_control() == page:
			_fill_open_tab(page)
			if r.error != "":
				status.text = r.error
		return
	else:
		items = _website_lists[source]
		for t in items:
			var line := "%s   %s × %s m" % [_design_name(t), str(snappedf(t.trackLength, 0.01)), str(snappedf(t.trackWidth, 0.01))]
			if source == "public" and str(t.get("owner", "")) != "":
				line += "   by " + str(t.owner)
			if t.get("official", false):
				line += "   ★ official"
			list.add_item(line)
		status.text = ("%d track%s. " % [items.size(), "" if items.size() == 1 else "s"]) + \
			("Your own tracks open for editing; Save updates them on the website." if source == "mine" else "Other people's public tracks open view only; make a copy to edit one.")
	page.set_meta("items", items)


static func _design_name(d: Dictionary) -> String:
	var n := str(d.get("name", "")).strip_edges()
	return n if n != "" else "(unnamed track)"


func _open_item(source: String, i: int) -> void:
	var page := _open_tabs.get_current_tab_control()
	var items: Array = page.get_meta("items", [])
	if i < 0 or i >= items.size():
		return
	if source == "local":
		var d: Dictionary = items[i]
		_open_dialog.hide()
		load_design(d.data, d.id)
		return
	var t: Dictionary = items[i]
	var status: Label = page.get_child(1).get_child(0)
	status.text = "Opening…"
	# The full design (measurements, locks, track set) isn't in the list.
	var full = await client.fetch_design(str(t.id))
	if not (full is Dictionary):
		status.text = "Couldn't open this track from the website."
		return
	_open_dialog.hide()
	var mine: bool = str(full.get("ownerId", "")) == client.uid
	load_design(full, "", str(t.id), str(t.get("owner", "")), mine)


func _delete_local(list: ItemList) -> void:
	var sel := list.get_selected_items()
	var page := _open_tabs.get_current_tab_control()
	var items: Array = page.get_meta("items", [])
	if sel.is_empty() or sel[0] >= items.size():
		return
	var d: Dictionary = items[sel[0]]
	var ask := ConfirmationDialog.new()
	ask.dialog_text = "Delete \"%s\" from this computer? This can't be undone." % _design_name(d.data)
	ask.ok_button_text = "Delete"
	ask.confirmed.connect(func() -> void:
		DesignStore.remove(d.id)
		if model.local_id == d.id:
			model.local_id = ""
			dirty = true
		_fill_open_tab(page))
	ask.visibility_changed.connect(func() -> void:
		if not ask.visible:
			ask.queue_free())
	add_child(ask)
	ask.popup_centered()


# --- Track sets ----------------------------------------------------------------------------

## Reloads the track sets (call when the account changes).
func refresh_account() -> void:
	_website_lists = {"mine": null, "public": null}
	_refresh_sets()
	_load_profile()


func _refresh_sets() -> void:
	if _sets_loading:
		return
	if client == null or not client.is_signed_in():
		track_sets = [DesignStore.BUILT_IN_SET]
		_fill_sets()
		return
	_sets_loading = true
	if track_sets.is_empty():
		track_sets = [DesignStore.BUILT_IN_SET]
		_fill_sets()
	_set_note.text = "Loading your track sets…"
	_set_note.visible = true
	var r: Dictionary = await client.fetch_track_sets()
	_sets_loading = false
	track_sets = r.sets + [DesignStore.BUILT_IN_SET]
	_fill_sets()
	if r.error != "":
		_set_note.text = r.error
	if model.track_set_id == "" or not track_sets.any(func(s) -> bool: return s.id == model.track_set_id):
		_pick_default_set(model.track_set_id)


func _pick_default_set(saved: String) -> void:
	track_set_notice = ""
	if saved != "" and track_sets.any(func(s) -> bool: return s.id == saved):
		model.track_set_id = saved
	else:
		if saved != "" and not _sets_loading:
			track_set_notice = "This design was saved with a different track set. Your first available track set has been selected."
		model.track_set_id = track_sets[0].id if not track_sets.is_empty() else ""
	_fill_sets()


func _fill_sets() -> void:
	_sets.clear()
	for i in track_sets.size():
		_sets.add_item(str(track_sets[i].get("name", "Track set")))
		_sets.set_item_metadata(i, track_sets[i].id)
		if track_sets[i].id == model.track_set_id:
			_sets.select(i)
	_sets.disabled = read_only
	var signed_in: bool = client != null and client.is_signed_in()
	_set_note.text = track_set_notice if track_set_notice != "" else \
		("" if signed_in else "Sign in (main menu) to use your website track sets; until then every piece is available.")
	_set_note.visible = _set_note.text != ""
	_fill_palette()
	_refresh_all()


func current_set():
	for s in track_sets:
		if s.id == model.track_set_id:
			return s
	return null


func _connector_types() -> Array:
	var s = current_set()
	var out: Array = []
	if s != null:
		for p in s.get("pieces", []):
			if str(p.get("type", "")) in DesignModel.CONNECTOR_TYPES:
				out.append(str(p.type))
	return out


func _fill_palette() -> void:
	for c in _palette.get_children():
		c.queue_free()
	var s = current_set()
	if s == null:
		return
	var order := {"straight": 0, "oval": 1, "yellow-marker": 2, "red-marker": 3}
	var list: Array = s.get("pieces", []).filter(func(p) -> bool: return str(p.get("type", "")) in DesignModel.PIECE_TYPES)
	list.sort_custom(func(a, b) -> bool:
		if order[a.type] != order[b.type]:
			return order[a.type] < order[b.type]
		return float(a.get("length", 0)) > float(b.get("length", 0)))
	for p in list:
		_palette.add_child(_piece_card(p))


func _piece_card(p: Dictionary) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 50)
	b.focus_mode = Control.FOCUS_NONE
	b.disabled = read_only
	var marker := DesignModel.is_marker(p.type)
	var kind: String = {"straight": "Straight", "oval": "Oval end", "yellow-marker": "Yellow marker", "red-marker": "Red marker"}[p.type]
	var q = p.get("quantity")
	var qty := "1" if q == null else ("Unlimited" if float(q) == 0.0 else str(int(q)))
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var base = b.get_theme_stylebox(state)
		if base is StyleBox:
			var box: StyleBox = base.duplicate()
			box.content_margin_left = 78.0
			b.add_theme_stylebox_override(state, box)
	b.text = "%s   %s   · Qty %s" % ["30 cm" if marker else DesignModel.format_length(float(p.get("length", 0))), kind, qty]
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", 15)
	var icon := Control.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.position = Vector2(10, 12)
	icon.size = Vector2(56, 26)
	icon.draw.connect(_draw_piece_icon.bind(icon, str(p.type)))
	b.add_child(icon)
	b.button_down.connect(func() -> void:
		if not read_only:
			canvas.begin_palette_drag(p))
	return b


func _draw_piece_icon(icon: Control, type: String) -> void:
	var ink := Color(0.92, 0.92, 0.92)
	match type:
		"straight":
			icon.draw_line(Vector2(0, 13), Vector2(56, 13), ink, 3.0)
		"oval":
			icon.draw_line(Vector2(0, 13), Vector2(48, 13), ink, 3.0)
			icon.draw_set_transform(Vector2(48, 13), 0.0, Vector2(0.7, 1.0))
			icon.draw_arc(Vector2.ZERO, 11.0, 0, TAU, 24, ink, 2.0, true)
			icon.draw_set_transform(Vector2.ZERO)
		"yellow-marker":
			icon.draw_circle(Vector2(20, 13), 11.0, DesignCanvas.YELLOW)
			icon.draw_arc(Vector2(20, 13), 10.0, 0, TAU, 24, DesignCanvas.YELLOW_EDGE, 2.0, true)
		"red-marker":
			icon.draw_circle(Vector2(20, 13), 11.0, DesignCanvas.RED)
			icon.draw_arc(Vector2(20, 13), 10.0, 0, TAU, 24, DesignCanvas.RED_EDGE, 2.0, true)


# --- Editing ---------------------------------------------------------------------------------

func _rotation_step() -> float:
	return 22.5 if angle_snap == "22.5" else (1.0 if angle_snap == "infinite" else 45.0)


func _rotate(direction: int) -> void:
	if read_only or canvas.selected.is_empty():
		return
	model.rotate(canvas.selected, direction, _rotation_step())
	_mark_dirty()


func _nudge_angle(direction: int) -> void:
	var p = model.find(canvas.primary)
	if read_only or angle_snap != "infinite" or canvas.selected.size() != 1 or p == null:
		return
	model.set_rotation(p.instanceId, float(p.rotation) + direction)
	_mark_dirty()


func _change_length(direction: int) -> void:
	if read_only or canvas.primary == "":
		return
	var p = model.find(canvas.primary)
	model.change_length(canvas.primary, direction, DesignModel.available_lengths(p, current_set()))
	_mark_dirty()


func _duplicate() -> void:
	if read_only:
		return
	var ids := model.duplicate_pieces(canvas.selected)
	if not ids.is_empty():
		canvas.set_selection(ids, ids[0])
		_mark_dirty()


func _toggle_lock() -> void:
	if read_only or canvas.selected.is_empty():
		return
	model.toggle_lock(canvas.selected)
	_mark_dirty()


func _delete() -> void:
	if read_only:
		return
	if model.delete_pieces(canvas.selected):
		canvas.set_selection([], "")
		_mark_dirty()


func _undo() -> void:
	if not read_only and model.undo():
		canvas.set_selection([], "")
		_mark_dirty()


func _redo() -> void:
	if not read_only and model.redo():
		canvas.set_selection([], "")
		_mark_dirty()


func _rotate_arrow(direction: int) -> void:
	if read_only or model.direction_arrow == null:
		return
	model.direction_arrow.rotation = DesignModel.normalise_rotation(float(model.direction_arrow.rotation) + direction * 45.0)
	model.touch()
	_mark_dirty()


func _select_next_issue() -> void:
	var ends := model.disconnected_endpoints()
	if ends.is_empty():
		return
	var e: Dictionary = ends[_validation_index % ends.size()]
	canvas.set_selection([e.id], e.id)
	_validation_index = (_validation_index + 1) % ends.size()


## (Before the GUI: otherwise the arrow keys move the keyboard focus instead.)
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not (event is InputEventKey) or not event.pressed:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or _open_dialog.visible or _confirm.visible or read_only or canvas.is_busy():
		return
	var mod: bool = event.ctrl_pressed or event.meta_pressed
	var key: int = event.keycode
	var handled := true
	if mod and not event.shift_pressed and key == KEY_Z:
		_undo()
	elif (mod and key == KEY_Y) or (event.meta_pressed and event.shift_pressed and key == KEY_Z):
		_redo()
	elif not mod and key == KEY_L and not canvas.selected.is_empty():
		_toggle_lock()
	elif key == KEY_DELETE or key == KEY_BACKSPACE:
		if canvas.selected_measurement >= 0:
			model.delete_measurement(canvas.selected_measurement)
			canvas.selected_measurement = -1
			_mark_dirty()
		else:
			_delete()
	elif key == KEY_LEFT and not canvas.selected.is_empty():
		_rotate(-1)
	elif key == KEY_RIGHT and not canvas.selected.is_empty():
		_rotate(1)
	elif key == KEY_UP and canvas.primary != "":
		_change_length(1)
	elif key == KEY_DOWN and canvas.primary != "":
		_change_length(-1)
	else:
		handled = false
	if handled:
		get_viewport().set_input_as_handled()


# --- Showing state ---------------------------------------------------------------------------

func _refresh_all() -> void:
	if canvas == null:
		return
	canvas.queue_redraw()
	for pos in _rostrum_buttons:
		_rostrum_buttons[pos].set_pressed_no_signal(model.rostrum == pos)
		_rostrum_buttons[pos].disabled = read_only
	_refresh_margins()
	_length.editable = not read_only
	_width.editable = not read_only
	_name.editable = not read_only
	_save.visible = not read_only
	_copy.visible = read_only
	_copy.disabled = busy or not _signed_in()
	_save.disabled = busy
	if _signed_in():
		_save.text = "Saving…" if busy else ("Save Track" if model.website_id == "" else ("Save Changes" if dirty else "Saved ✓"))
	else:
		_save.text = "Save" if model.local_id == "" else ("Save changes" if dirty else "Saved ✓")
	_comments_button.visible = model.website_id != "" and visibility == "public" and _signed_in()
	_visibility_box.visible = not read_only
	for v in _visibility_buttons:
		_visibility_buttons[v].set_pressed_no_signal(visibility == v or (v == "public" and official.on))
		_visibility_buttons[v].disabled = busy or (v == "private" and official.on)
	var role := _role()
	_club_box.visible = _signed_in() and ((role == "clubRep" and _assigned_club() != "") or role == "admin")
	_club_pick.visible = role == "admin"
	_club_fixed.visible = role != "admin"
	if role == "admin":
		_club_pick.clear()
		_club_pick.add_item("Select a club…")
		_club_pick.set_item_metadata(0, "")
		for c in clubs:
			_club_pick.add_item(c.name)
			_club_pick.set_item_metadata(_club_pick.item_count - 1, c.id)
			if c.id == official.club_id:
				_club_pick.select(_club_pick.item_count - 1)
		_club_pick.disabled = official.on or busy
	else:
		var n := _club_name(_assigned_club())
		_club_fixed.text = "Club: " + (n if n != "" else (official.club_name if official.club_name != "" else "Assigned club"))
	_official_check.set_pressed_no_signal(official.on)
	_official_check.disabled = busy or read_only or (role == "admin" and official.club_id == "")
	_pdf.disabled = model.pieces.is_empty()
	_drive.disabled = model.pieces.is_empty()
	var badge := ""
	if official.on:
		badge = "OFFICIAL TRACK" + (" · " + official.club_name if official.club_name != "" else "") + "   "
	if read_only:
		badge += "Public track · View only" + (" · by " + read_only_owner if read_only_owner != "" else "")
	elif model.website_id != "":
		badge += ("Your track · " + visibility.capitalize()) + (" · changed" if dirty else "")
	elif model.local_id != "":
		badge += "On this computer" + (" · changed" if dirty else "")
	else:
		badge += "New track"
	_badge.text = badge
	_area_title.text = "Editable track area   %sm × %sm · 1m grid" % [DesignModel._trim(model.safe_length(), 3), DesignModel._trim(model.safe_width(), 3)]
	_placed.text = "%d placed" % model.pieces.size()
	_refresh_validation()
	_refresh_picking()
	_refresh_tools()


func _refresh_tools() -> void:
	if canvas == null:
		return
	var sel: Array = canvas.selected
	var p = model.find(canvas.primary)
	var lengths := DesignModel.available_lengths(p, current_set())
	var idx := -1
	if p != null:
		for k in lengths.size():
			if absf(lengths[k] - float(p.length)) < 0.000001:
				idx = k
	_tools.undo.disabled = read_only or model.undo_stack.is_empty()
	_tools.redo.disabled = read_only or model.redo_stack.is_empty()
	_tools.delete.disabled = read_only or sel.is_empty()
	_tools.shorter.disabled = read_only or p == null or idx <= 0
	_tools.longer.disabled = read_only or p == null or idx == -1 or idx >= lengths.size() - 1
	var step := "45°" if angle_snap == "45" else ("22.5°" if angle_snap == "22.5" else "1°")
	_tools.rot_left.text = "↺ " + step
	_tools.rot_right.text = "↻ " + step
	_tools.rot_left.disabled = read_only or p == null
	_tools.rot_right.disabled = read_only or p == null
	_tools.duplicate.disabled = read_only or sel.is_empty()
	_snap_mode.disabled = read_only
	_angle_box.visible = angle_snap == "infinite"
	_angle_value.text = ("%d°" % roundi(float(p.rotation))) if sel.size() == 1 and p != null else "Multiple"
	var one_unlocked: bool = sel.size() == 1 and p != null and not p.get("locked", false)
	_tools.angle_up.disabled = read_only or not one_unlocked
	_tools.angle_down.disabled = read_only or not one_unlocked
	_tools.measure.text = "Exit measure" if canvas.measure_mode else "Measure"
	_tools.measure_delete.disabled = read_only or canvas.selected_measurement < 0
	var has_arrow: bool = model.direction_arrow != null
	_tools.arrow.text = "➜ Arrow placed" if has_arrow else "➜ Add arrow"
	_tools.arrow.disabled = read_only
	for k in ["arrow_left", "arrow_right", "arrow_delete"]:
		_tools[k].visible = has_arrow
		_tools[k].disabled = read_only
	var all_locked := not sel.is_empty() and model.pieces.filter(func(q) -> bool: return sel.has(q.instanceId) and q.get("locked", false)).size() == sel.size()
	_tools.lock.text = "Unlock" if all_locked else "Lock"
	_tools.lock.disabled = read_only or sel.is_empty()


func _message_row(text: String, colour: Color, button_text := "", on_press = null) -> void:
	var row := HBoxContainer.new()
	var l := _label(text, 15, colour)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	if button_text != "":
		_button(button_text, on_press, row)
	_messages.add_child(row)


func _refresh_validation() -> void:
	for c in _messages.get_children():
		c.queue_free()
	var on := _validate.button_pressed
	var ends: Array = model.disconnected_endpoints() if on else []
	var hits: Array = model.collisions() if on else []
	var outside: Array = model.boundary_violations() if on else []
	var inventory: Array = model.inventory_issues(current_set()) if on else []
	var total := ends.size() + hits.size() + outside.size() + inventory.size()
	_message_count.text = "%d issue%s" % [total, "" if total == 1 else "s"]
	_message_count.add_theme_color_override("font_color", OK_COLOUR if total == 0 else WARN_COLOUR)
	if not on:
		_validation_bar.text = "✓ Validation disabled"
		_validation_bar.add_theme_color_override("font_color", DIM)
		_message_row("✓ Validation disabled: validation checks are switched off in the editing tools.", DIM)
		return
	if total == 0:
		_validation_bar.text = "✓ Track layout looks valid"
		_validation_bar.add_theme_color_override("font_color", OK_COLOUR)
		_message_row("✓ All checks passed: the track is connected, inside the boundary, collision-free and within inventory.", OK_COLOUR)
		return
	_validation_bar.text = "⚠ Track layout needs attention"
	_validation_bar.add_theme_color_override("font_color", WARN_COLOUR)
	if not ends.is_empty():
		_message_row("! %d disconnected track %s found." % [ends.size(), "end" if ends.size() == 1 else "ends"], ERROR_COLOUR, "Select next", _select_next_issue)
	if not hits.is_empty():
		_message_row("! Overlap detected: %d overlapping %s. Move the highlighted pieces apart." % [hits.size(), "piece" if hits.size() == 1 else "pieces"], ERROR_COLOUR)
	if not outside.is_empty():
		_message_row("! Boundary warning: %d piece%s outside the track area." % [outside.size(), "" if outside.size() == 1 else "s"], WARN_COLOUR)
	for issue in inventory:
		_message_row("i Track set inventory: " + issue, Color(0.55, 0.75, 1.0))


func _refresh_picking() -> void:
	for c in _picking.get_children():
		c.queue_free()
	_picking_toggle.text = "▤ Picking list  " + ("⌃" if _picking.visible else "⌄")
	if not _picking.visible:
		return
	var rows := model.picking_list(_connector_types())
	if rows.is_empty():
		_picking.add_child(_label("Add track pieces to build the picking list.", 14, DIM))
		return
	for section in ["Track Pieces", "Markers", "Connectors"]:
		var part := rows.filter(func(r) -> bool: return r.section == section)
		if part.is_empty():
			continue
		_picking.add_child(_label(section, 14, Color.WHITE))
		for r in part:
			var row := HBoxContainer.new()
			var l := _label(r.label, 14, DIM)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(l)
			row.add_child(_label(str(r.quantity), 14, Color.WHITE))
			_picking.add_child(row)
