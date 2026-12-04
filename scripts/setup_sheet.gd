## The setup sheet: port of components/drive/SetupSheet.tsx as a page of the
## in-app menu (desktop overlay and VR panel). Field ranges, help text and the
## handling advice come from data/setup_fields.json, generated from the web
## sim's carSetup.ts by tools/export_setup_fields.mjs.
##
## Every value has − / + (or ◀ / ▶ for choices) buttons (no typing needed in VR); changes apply to the
## car straight away. Named setups are kept in user://saved_setups.json and,
## when signed in, in your account (Firestore setups/{uid}: one document with
## the whole list, written only when you save or delete one).
extends VBoxContainer

const CarSetup = preload("res://scripts/car_setup.gd")
const UiStyle = preload("res://scripts/ui_style.gd")

signal changed(setup: Dictionary)
signal done

const DATA_PATH := "res://data/setup_fields.json"
const SAVED_PATH := "user://saved_setups.json"
const CHANGED := Color(1.0, 0.68, 0.3)
const NORMAL := Color(0.92, 0.92, 0.92)
const DIM := Color(0.62, 0.64, 0.68)

var data: Dictionary
var setup: Dictionary = CarSetup.default_setup()
var saved: Array = []
var client # FirebaseClient, set by the menu
var _synced_uid := ""

var _values := {} # "key|axle" -> Label
var _rows := {} # key -> row Control
var _name: LineEdit
var _load: MenuButton
var _delete: Button
var _hint: Label
var _info: RichTextLabel
var _help_button: Button
var _last := {} # {field, axle, dir}
var _selected := {} # {field, axle}
var _show_help := false
var _message := ""
var _message_until := 0


func _ready() -> void:
	data = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	saved = _load_saved()
	add_theme_constant_override("separation", 8)

	var top := UiStyle.header(self, "Setup sheet", "tool")
	UiStyle.primary(_button("Done", func() -> void: done.emit(), top)).size_flags_vertical = Control.SIZE_SHRINK_CENTER

	var tools := _row(self)
	_name = LineEdit.new()
	_name.max_length = 60
	_name.placeholder_text = "Setup name"
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.text_changed.connect(func(t: String) -> void:
		setup.name = t
		changed.emit(setup)
		_refresh_tools())
	tools.add_child(_name)
	_button("Save", _save_current, tools).icon = UiStyle.icon("device-floppy")
	_load = MenuButton.new()
	_load.text = "Load…"
	_load.flat = false
	_load.get_popup().id_pressed.connect(_load_index)
	tools.add_child(_load)
	_delete = _button("Delete", _delete_current, tools)
	_button("Baseline", func() -> void:
		_apply(CarSetup.default_setup())
		_last = {}
		_flash("Back to the baseline setup"), tools)

	_hint = _label("", 17, DIM)
	add_child(_hint)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 14)
	add_child(body)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_stretch_ratio = 1.75
	body.add_child(scroll)
	var table := VBoxContainer.new()
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table.add_theme_constant_override("separation", 4)
	scroll.add_child(table)
	for section in data.sections:
		_build_section(table, section)

	var aside := VBoxContainer.new()
	aside.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(aside)
	_info = RichTextLabel.new()
	_info.bbcode_enabled = true
	_info.fit_content = false
	_info.scroll_active = true
	_info.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_info.add_theme_font_size_override("normal_font_size", 17)
	_info.add_theme_font_size_override("bold_font_size", 18)
	aside.add_child(_info)
	_help_button = _button("Handling help", func() -> void:
		_show_help = not _show_help
		_refresh_info(), aside)
	set_setup(setup)


func _process(_delta: float) -> void:
	if _message != "" and Time.get_ticks_msec() > _message_until:
		_message = ""
		_refresh_hint()


# --- Layout helpers ---------------------------------------------------------------

func _label(text: String, size := 20, color := NORMAL) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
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


func _build_section(table: VBoxContainer, section: Dictionary) -> void:
	var title := UiStyle.section(section.title, 20)
	title.add_theme_color_override("font_color", UiStyle.ACCENT_TEXT)
	table.add_child(title)
	var has_axle := false
	for f in section.fields:
		has_axle = has_axle or bool(f.get("axle", false))
	if has_axle:
		var head := _row(table)
		var blank := Control.new()
		blank.custom_minimum_size = Vector2(150, 0)
		head.add_child(blank)
		for t in ["Front", "Rear"]:
			var l := _label(t, 16, DIM)
			l.custom_minimum_size = Vector2(150, 0)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			head.add_child(l)
	for f in section.fields:
		var row := _row(table)
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		var text: String = f.label + ("  " + f.unit if f.has("unit") else "")
		var l := _label(text, 17)
		l.custom_minimum_size = Vector2(150, 0)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(l)
		if f.get("axle", false):
			_stepper(row, f, "front")
			_stepper(row, f, "rear")
		else:
			_stepper(row, f, "")
		row.mouse_entered.connect(func() -> void:
			_selected = {"field": f, "axle": _selected.get("axle", "front") if f.get("axle", false) else ""}
			_refresh_info())
		_rows[f.key] = row


func _stepper(row: HBoxContainer, f: Dictionary, axle: String) -> void:
	var box := HBoxContainer.new()
	box.custom_minimum_size = Vector2(150, 0)
	box.add_theme_constant_override("separation", 2)
	row.add_child(box)
	var minus := Button.new()
	minus.text = "◀" if f.has("options") else "−"
	minus.custom_minimum_size = Vector2(36, 0)
	minus.pressed.connect(func() -> void: _step(f, axle, -1))
	box.add_child(minus)
	var value := _label("", 17)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value.clip_text = true
	box.add_child(value)
	var plus := Button.new()
	plus.text = "▶" if f.has("options") else "+"
	plus.custom_minimum_size = Vector2(36, 0)
	plus.pressed.connect(func() -> void: _step(f, axle, 1))
	box.add_child(plus)
	_values["%s|%s" % [f.key, axle]] = value


# --- Values -----------------------------------------------------------------------

func _read(s: Dictionary, f: Dictionary, axle: String):
	return s[axle][f.key] if axle != "" else s[f.key]


static func _same(a, b) -> bool:
	if (a is float or a is int) and (b is float or b is int):
		return is_equal_approx(float(a), float(b))
	return str(a) == str(b)


static func _decimals(step: float) -> int:
	var t := String.num(step, 6)
	return t.length() - t.find(".") - 1 if t.contains(".") else 0


func _format(f: Dictionary, v) -> String:
	if f.has("options"):
		for o in f.options:
			if _same(o.value, v):
				return str(o.label)
		return str(v)
	return String.num(float(v), _decimals(float(f.get("step", 1.0))))


## Position of a value in the field's options/range, for "up"/"down" wording.
func _rank(f: Dictionary, v) -> float:
	if f.has("options"):
		match f.key:
			"shockPosition":
				return 2.0 if v == "upright" else (1.0 if v == "middle" else 0.0)
			"frontAxle":
				return 1.0 if v == "spool" else 0.0
			"tyre":
				return 2.0 if v == "soft" else (1.0 if v == "medium" else 0.0)
		for i in f.options.size():
			if _same(f.options[i].value, v):
				return float(i)
		return 0.0
	return float(v)


func _step(f: Dictionary, axle: String, delta: int) -> void:
	var current = _read(setup, f, axle)
	var next
	if f.has("options"):
		var i := 0
		for j in f.options.size():
			if _same(f.options[j].value, current):
				i = j
		next = f.options[clampi(i + delta, 0, f.options.size() - 1)].value
	else:
		var step := float(f.get("step", 1.0))
		var v := clampf(float(current) + delta * step, float(f.get("min", -INF)), float(f.get("max", INF)))
		next = float(String.num(v, _decimals(step)))
	if _same(next, current):
		return
	_last = {"field": f, "axle": axle, "dir": "up" if _rank(f, next) > _rank(f, current) else "down"}
	_selected = {"field": f, "axle": axle}
	var s := setup.duplicate(true)
	if axle != "":
		s[axle][f.key] = next
	else:
		s[f.key] = next
	_apply(s)


func _apply(s: Dictionary) -> void:
	set_setup(s)
	changed.emit(setup)


## Shows a setup (called when the menu opens, and after every change).
func set_setup(s: Dictionary) -> void:
	setup = CarSetup.normalise(s)
	if not is_node_ready():
		return
	var base: Dictionary = data.defaultSetup
	for section in data.sections:
		for f in section.fields:
			for axle in (["front", "rear"] if f.get("axle", false) else [""]):
				var label: Label = _values["%s|%s" % [f.key, axle]]
				var v = _read(setup, f, axle)
				label.text = _format(f, v)
				label.add_theme_color_override("font_color", NORMAL if _same(v, _read(base, f, axle)) else CHANGED)
	if _name.text != str(setup.name):
		_name.text = str(setup.name)
	_refresh_tools()
	_refresh_hint()
	_refresh_info()


func _changed_count() -> int:
	var n := 0
	var base: Dictionary = data.defaultSetup
	for section in data.sections:
		for f in section.fields:
			for axle in (["front", "rear"] if f.get("axle", false) else [""]):
				if not _same(_read(setup, f, axle), _read(base, f, axle)):
					n += 1
	return n


func _refresh_hint() -> void:
	var n := _changed_count()
	var text := "Changes apply to the car straight away. "
	text += "This is the baseline setup." if n == 0 else "%d setting%s changed from baseline (orange)." % [n, "" if n == 1 else "s"]
	if _signed_in():
		text += "  Saved setups are kept in your account."
	if _message != "":
		text += "   " + _message
	_hint.text = text


func _effect(f: Dictionary, axle: String, dir: String) -> String:
	var h: Dictionary = f.help
	if axle == "rear":
		return str(h.get("upRear", h.up)) if dir == "up" else str(h.get("downRear", h.down))
	return str(h.up) if dir == "up" else str(h.down)


func _refresh_info() -> void:
	var t := ""
	if _show_help:
		_help_button.text = "Back to setting help"
		for item in data.handlingHelp:
			t += "[b]%s[/b]\n" % item.problem
			var i := 1
			for fix in item.fixes:
				t += "%d. %s\n" % [i, fix]
				i += 1
			t += "\n"
		_info.text = t
		return
	_help_button.text = "Handling help"
	if not _last.is_empty():
		var lf: Dictionary = _last.field
		t += "[color=#ffb066]Effect of your last change[/color]\n[b]%s%s %s[/b]\n%s\n\n" % [
			lf.label, (" (%s)" % _last.axle) if _last.axle != "" else "", "▲" if _last.dir == "up" else "▼",
			_effect(lf, _last.axle, _last.dir)]
	var sel: Dictionary = _selected if not _selected.is_empty() else ({"field": _last.field, "axle": _last.axle} if not _last.is_empty() else {})
	if sel.is_empty():
		t += "[color=#a0a4aa]Point at a setting to see what it does. Make one change at a time and drive a few laps to feel the difference.[/color]"
	else:
		var f: Dictionary = sel.field
		t += "[b]%s[/b]\n" % f.label
		if f.get("axle", false):
			t += "[b]Front ▲[/b] %s\n[b]Front ▼[/b] %s\n" % [_effect(f, "front", "up"), _effect(f, "front", "down")]
			if f.help.has("upRear") or f.help.has("downRear"):
				t += "[b]Rear ▲[/b] %s\n[b]Rear ▼[/b] %s\n" % [_effect(f, "rear", "up"), _effect(f, "rear", "down")]
		else:
			t += "[b]▲[/b] %s\n[b]▼[/b] %s\n" % [_effect(f, "", "up"), _effect(f, "", "down")]
		if f.help.has("note"):
			t += "\n[color=#a0a4aa]%s[/color]" % f.help.note
	_info.text = t


# --- Saved setups -------------------------------------------------------------------

func _load_saved() -> Array:
	if not FileAccess.file_exists(SAVED_PATH):
		return []
	var list = JSON.parse_string(FileAccess.get_file_as_string(SAVED_PATH))
	if not (list is Array):
		return []
	var out := []
	for item in list:
		out.append(CarSetup.normalise(item))
	return out


func _store_saved() -> void:
	var f := FileAccess.open(SAVED_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(saved, "  "))


func _refresh_tools() -> void:
	var popup := _load.get_popup()
	popup.clear()
	for i in saved.size():
		popup.add_item(str(saved[i].name), i)
	_load.disabled = saved.is_empty()
	_load.text = "Load…" if not saved.is_empty() else "No saved setups"
	var exists := false
	for item in saved:
		exists = exists or str(item.name) == str(setup.name)
	_delete.visible = exists


func _save_current() -> void:
	var setup_name := str(setup.name).strip_edges()
	if setup_name == "":
		setup_name = "My setup"
	var entry := setup.duplicate(true)
	entry.name = setup_name
	var list := []
	for item in saved:
		if str(item.name) != setup_name:
			list.append(item)
	list.append(entry)
	list.sort_custom(func(a, b) -> bool: return str(a.name).naturalnocasecmp_to(str(b.name)) < 0)
	saved = list
	_store_saved()
	_apply(entry)
	_flash('Saved "%s"' % setup_name)
	_push_cloud()


func _load_index(i: int) -> void:
	if i < 0 or i >= saved.size():
		return
	_last = {}
	_apply(saved[i].duplicate(true))
	_flash('Loaded "%s"' % saved[i].name)


func _delete_current() -> void:
	var setup_name := str(setup.name)
	var list := []
	for item in saved:
		if str(item.name) != setup_name:
			list.append(item)
	if list.size() == saved.size():
		return
	saved = list
	_store_saved()
	_refresh_tools()
	_flash('Deleted "%s" from saved setups' % setup_name)
	_push_cloud()


func _signed_in() -> bool:
	return client != null and client.is_signed_in()


## After signing in: your account's setups, plus any only on this computer
## (which are then uploaded). From then on every save and delete goes to both.
func sync_cloud() -> void:
	if not _signed_in() or _synced_uid == client.uid:
		return
	_synced_uid = client.uid
	var r: Dictionary = await client.firestore_get("setups/" + client.uid)
	if r.code != 200 and r.code != 404:
		_synced_uid = "" # try again next time
		return
	var cloud: Array = []
	if r.data is Dictionary and r.data.get("setups") is Array:
		for item in r.data.setups:
			if item is Dictionary:
				cloud.append(CarSetup.normalise(item))
	var names := cloud.map(func(item) -> String: return str(item.name))
	var merged := cloud.duplicate()
	for item in saved:
		if not names.has(str(item.name)):
			merged.append(item)
	merged.sort_custom(func(a, b) -> bool: return str(a.name).naturalnocasecmp_to(str(b.name)) < 0)
	saved = merged
	_store_saved()
	if is_node_ready():
		_refresh_tools()
	if merged.size() != cloud.size():
		_push_cloud()


## Forget which account was synced (signed out).
func signed_out() -> void:
	_synced_uid = ""


func _push_cloud() -> void:
	if not _signed_in() or _synced_uid != client.uid:
		return
	var code: int = await client.firestore_write("setups/" + client.uid,
		{"setups": saved, "updatedAt": {"__timestamp": int(Time.get_unix_time_from_system() * 1000.0)}})
	if code != 200:
		_flash("Saved on this computer only (account: error %d)" % code)


func _flash(text: String) -> void:
	_message = text
	_message_until = Time.get_ticks_msec() + 2500
	_refresh_hint()
