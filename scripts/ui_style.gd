## The game's look, shared by the menu pages and the track designer: dark
## panels with drop shadows, orange accents, Rajdhani (assets/fonts, OFL) for
## buttons and titles, Tabler icons (assets/ui/icons, MIT).
##   const UiStyle = preload("res://scripts/ui_style.gd")
extends RefCounted

const Assets = preload("res://scripts/assets.gd")

const ACCENT := Color(1.0, 0.54, 0.12)
const ACCENT_TEXT := Color(1, 0.7, 0.3)
const LINE := Color(1, 1, 1, 0.08)
const DIM := Color(0.62, 0.65, 0.7)
const TEXT := Color(0.92, 0.92, 0.94)
const CARD := Color(0.105, 0.115, 0.14)
static var FONT_SEMIBOLD: Font = load("res://assets/fonts/Rajdhani-SemiBold.ttf")
static var FONT_BOLD: Font = load("res://assets/fonts/Rajdhani-Bold.ttf")


static func icon(name: String) -> Texture2D:
	return Assets.texture("res://assets/ui/icons/%s.svg" % name)


static func _box(bg: Color, radius := 10, border := LINE) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	s.set_border_width_all(1)
	s.border_color = border
	return s


## The theme for every menu page (and, with smaller text, the designer).
static func make_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 22
	# Buttons: raised dark keys with a drop shadow; hover glows orange.
	var normal := _box(Color(0.135, 0.15, 0.185))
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
	focus.border_color = ACCENT_TEXT
	focus.set_border_width_all(2)
	var disabled := normal.duplicate()
	disabled.bg_color = Color(0.1, 0.11, 0.13)
	disabled.shadow_size = 0
	for type in ["Button", "OptionButton", "MenuButton"]:
		t.set_stylebox("normal", type, normal)
		t.set_stylebox("hover", type, hover)
		t.set_stylebox("pressed", type, pressed)
		t.set_stylebox("hover_pressed", type, pressed)
		t.set_stylebox("focus", type, focus)
		t.set_stylebox("disabled", type, disabled)
		t.set_font("font", type, FONT_SEMIBOLD)
		t.set_font_size("font_size", type, 23)
		t.set_color("font_color", type, Color(0.93, 0.94, 0.96))
		t.set_color("font_hover_color", type, Color.WHITE)
		t.set_color("font_pressed_color", type, Color.WHITE)
		t.set_color("font_hover_pressed_color", type, Color.WHITE)
		t.set_color("font_focus_color", type, Color.WHITE)
		t.set_color("font_disabled_color", type, Color(0.45, 0.47, 0.5))
		t.set_color("icon_normal_color", type, DIM)
		t.set_color("icon_hover_color", type, ACCENT_TEXT)
		t.set_color("icon_focus_color", type, ACCENT_TEXT)
		t.set_color("icon_pressed_color", type, Color.WHITE)
		t.set_color("icon_hover_pressed_color", type, Color.WHITE)
		t.set_constant("icon_max_width", type, 24)
		t.set_constant("h_separation", type, 10)
	for type in ["CheckBox", "CheckButton"]:
		t.set_font("font", type, FONT_SEMIBOLD)
		t.set_color("font_hover_color", type, Color.WHITE)
		t.set_color("font_pressed_color", type, Color.WHITE)
		t.set_color("font_hover_pressed_color", type, Color.WHITE)
	# Fields and lists: sunken dark wells; focus lights orange.
	var field := _box(Color(0.06, 0.068, 0.085), 8, Color(1, 1, 1, 0.1))
	field.set_content_margin_all(10)
	var field_focus := field.duplicate()
	field_focus.border_color = Color(ACCENT, 0.9)
	t.set_stylebox("normal", "LineEdit", field)
	t.set_stylebox("focus", "LineEdit", field_focus)
	t.set_stylebox("read_only", "LineEdit", field)
	t.set_color("caret_color", "LineEdit", ACCENT_TEXT)
	t.set_color("selection_color", "LineEdit", Color(ACCENT, 0.35))
	t.set_color("font_placeholder_color", "LineEdit", Color(0.5, 0.52, 0.56))
	t.set_stylebox("normal", "TextEdit", field)
	t.set_stylebox("focus", "TextEdit", field_focus)
	var list := field.duplicate()
	list.set_content_margin_all(6)
	t.set_stylebox("panel", "ItemList", list)
	t.set_stylebox("focus", "ItemList", StyleBoxEmpty.new())
	var row_hover := _box(Color(1, 1, 1, 0.04), 6, Color(0, 0, 0, 0))
	var row_sel := _box(Color(ACCENT, 0.16), 6, Color(ACCENT, 0.75))
	for st in ["hovered", "hovered_selected", "selected", "selected_focus", "hovered_selected_focus", "cursor", "cursor_unfocused"]:
		t.set_stylebox(st, "ItemList", row_sel if st.contains("selected") else (row_hover if st == "hovered" else StyleBoxEmpty.new()))
	t.set_font("font", "ItemList", FONT_SEMIBOLD)
	t.set_font_size("font_size", "ItemList", 22)
	t.set_color("font_color", "ItemList", Color(0.82, 0.84, 0.87))
	t.set_color("font_hovered_color", "ItemList", Color.WHITE)
	t.set_color("font_selected_color", "ItemList", Color.WHITE)
	t.set_constant("v_separation", "ItemList", 10)
	t.set_constant("h_separation", "ItemList", 10)
	t.set_color("guide_color", "ItemList", Color(0, 0, 0, 0))
	# Drop-down menus and tooltips.
	var popup := _box(Color(0.09, 0.1, 0.125), 10)
	popup.set_content_margin_all(6)
	popup.shadow_color = Color(0, 0, 0, 0.5)
	popup.shadow_size = 12
	t.set_stylebox("panel", "PopupMenu", popup)
	t.set_stylebox("hover", "PopupMenu", _box(Color(ACCENT, 0.2), 6, Color(0, 0, 0, 0)))
	t.set_font("font", "PopupMenu", FONT_SEMIBOLD)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	var tip := _box(Color(0.06, 0.068, 0.085, 0.97), 8)
	tip.set_content_margin_all(8)
	t.set_stylebox("panel", "TooltipPanel", tip)
	# Thin scroll bars.
	for type in ["VScrollBar", "HScrollBar"]:
		var track := StyleBoxFlat.new()
		track.bg_color = Color(1, 1, 1, 0.03)
		track.set_corner_radius_all(4)
		track.set_content_margin_all(3)
		var grab := StyleBoxFlat.new()
		grab.bg_color = Color(1, 1, 1, 0.18)
		grab.set_corner_radius_all(4)
		var grab_hi := grab.duplicate()
		grab_hi.bg_color = Color(ACCENT, 0.7)
		t.set_stylebox("scroll", type, track)
		t.set_stylebox("grabber", type, grab)
		t.set_stylebox("grabber_highlight", type, grab_hi)
		t.set_stylebox("grabber_pressed", type, grab_hi)
	# Progress bars.
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.95, 0.55, 0.15)
	fill.set_corner_radius_all(4)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.2, 0.22, 0.26)
	bg.set_corner_radius_all(4)
	t.set_stylebox("fill", "ProgressBar", fill)
	t.set_stylebox("background", "ProgressBar", bg)
	return t


## A page header: orange icon badge, bold upper-case title, then (optional)
## a back button with an arrow. Returns the row, so pages can add buttons;
## the title Label is in its meta "title".
static func header(parent: Control, title: String, icon_name: String, on_back = null, back_text := "Back") -> HBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	parent.add_child(col)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	col.add_child(row)
	row.add_child(badge(icon_name, 44))
	var l := Label.new()
	l.text = title.to_upper()
	l.add_theme_font_override("font", FONT_BOLD)
	l.add_theme_font_size_override("font_size", 36)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	row.add_child(l)
	row.set_meta("title", l)
	if on_back != null:
		var b := Button.new()
		b.text = back_text
		b.icon = icon("arrow-left")
		b.focus_mode = Control.FOCUS_ALL
		b.pressed.connect(on_back)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(b)
	col.add_child(rule())
	return row


## Sets a header's title (header() upper-cases it).
static func set_title(row: HBoxContainer, text: String) -> void:
	(row.get_meta("title") as Label).text = text.to_upper()


## An orange icon in a dark rounded square.
static func badge(icon_name: String, side := 42) -> Control:
	var p := PanelContainer.new()
	var s := _box(Color(0.04, 0.045, 0.06, 0.8), 10)
	p.add_theme_stylebox_override("panel", s)
	p.custom_minimum_size = Vector2(side, side)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := TextureRect.new()
	ic.texture = icon(icon_name)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.custom_minimum_size = Vector2(side * 0.56, side * 0.56)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.modulate = ACCENT_TEXT
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(ic)
	return p


## A hairline with a short orange lead, under headers.
static func rule() -> Control:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 0)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lead := ColorRect.new()
	lead.color = ACCENT
	lead.custom_minimum_size = Vector2(56, 2)
	r.add_child(lead)
	var rest := ColorRect.new()
	rest.color = LINE
	rest.custom_minimum_size = Vector2(0, 2)
	rest.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(rest)
	return r


## A small upper-case caption over a group of controls.
static func section(text: String, size := 18) -> Label:
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_font_override("font", FONT_BOLD)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", DIM)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l


## A raised card (a panel inside a page) holding a group of controls.
static func card(parent: Control, margin := 16) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", card_style(margin))
	parent.add_child(p)
	return p


static func card_style(margin := 16, bg := CARD) -> StyleBoxFlat:
	var s := _box(bg, 12)
	s.shadow_color = Color(0, 0, 0, 0.35)
	s.shadow_size = 10
	s.shadow_offset = Vector2(0, 4)
	s.set_content_margin_all(margin)
	return s


## Makes a button the page's main action: solid orange, bold.
static func primary(b: Button, icon_name := "") -> Button:
	var n := _box(Color(0.93, 0.47, 0.08), 10, Color(1, 0.75, 0.45, 0.55))
	n.shadow_color = Color(ACCENT, 0.28)
	n.shadow_size = 10
	n.shadow_offset = Vector2(0, 3)
	n.content_margin_left = 18
	n.content_margin_right = 18
	n.content_margin_top = 8
	n.content_margin_bottom = 8
	var h := n.duplicate()
	h.bg_color = Color(1.0, 0.58, 0.18)
	h.shadow_color = Color(ACCENT, 0.45)
	h.shadow_size = 16
	var p := n.duplicate()
	p.bg_color = Color(0.8, 0.38, 0.05)
	var d := _box(Color(0.22, 0.17, 0.13), 10, Color(1, 1, 1, 0.05))
	d.content_margin_left = 18
	d.content_margin_right = 18
	d.content_margin_top = 8
	d.content_margin_bottom = 8
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", p)
	b.add_theme_stylebox_override("hover_pressed", p)
	b.add_theme_stylebox_override("disabled", d)
	b.add_theme_font_override("font", FONT_BOLD)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color",
			"icon_normal_color", "icon_hover_color", "icon_focus_color", "icon_pressed_color"]:
		b.add_theme_color_override(c, Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(0.6, 0.5, 0.42))
	b.add_theme_color_override("icon_disabled_color", Color(0.6, 0.5, 0.42))
	if icon_name != "":
		b.icon = icon(icon_name)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	return b


## A picture tile: a button drawn as a rounded card with a shot from the game,
## an icon badge and a caption; hover or focus lights its border orange.
## Meta "sub" is the caption's second Label, "update" redraws it (after
## disabling it).
static func tile(parent: Control, title: String, sub: String, icon_name: String, art: String, on_press: Callable,
		tile_size := Vector2(246, 210)) -> Button:
	var b := Button.new()
	b.custom_minimum_size = tile_size
	b.focus_mode = Control.FOCUS_ALL
	for st in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		b.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	b.pressed.connect(on_press)
	parent.add_child(b)

	var card_box := StyleBoxFlat.new()
	card_box.bg_color = Color(0.08, 0.09, 0.11)
	card_box.set_corner_radius_all(14)
	card_box.shadow_color = Color(0, 0, 0, 0.55)
	card_box.shadow_size = 16
	card_box.shadow_offset = Vector2(0, 8)
	var back := _fill(Panel.new(), b)
	back.add_theme_stylebox_override("panel", card_box)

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

	var bdg := badge(icon_name, 42)
	bdg.position = Vector2(14, 14)
	bdg.size = Vector2(42, 42)
	b.add_child(bdg)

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
		card_box.shadow_color = Color(ACCENT, 0.32) if lit else Color(0, 0, 0, 0.55)
		card_box.shadow_size = 20 if lit else 16
		card_box.shadow_offset = Vector2.ZERO if lit else Vector2(0, 8)
		pic.modulate = Color(0.85, 0.85, 0.85) if lit else Color(0.62, 0.62, 0.64)
		b.modulate.a = 0.5 if b.disabled else 1.0
	b.set_meta("update", update)
	for sig in [b.mouse_entered, b.mouse_exited, b.focus_entered, b.focus_exited]:
		sig.connect(func() -> void: update.call_deferred())
	update.call()
	return b


static func _fill(c: Control, parent: Control) -> Control:
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	return c
