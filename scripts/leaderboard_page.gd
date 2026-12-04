## Single player → Leaderboard: everyone's best lap on a website track, per
## speed class (lapRecords, written by the game when a driver beats their
## own record). A page of the in-app menu (desktop and VR).
extends VBoxContainer

## "back"
signal request(what: String, arg)

const UiStyle = preload("res://scripts/ui_style.gd")
const CarPhysics = preload("res://scripts/car_physics.gd")

var client # FirebaseClient
var track: Dictionary = {}
var speed_class := "club"

var _top: HBoxContainer
var _sub: Label
var _class_buttons := {}
var _table: RichTextLabel
var _records: Array = []
var _loading := false


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	_top = UiStyle.header(self, "Leaderboard", "trophy", func() -> void: request.emit("back", null))
	var reload := Button.new()
	reload.text = "Refresh"
	reload.icon = UiStyle.icon("refresh")
	reload.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	reload.pressed.connect(load_records)
	_top.add_child(reload)
	_top.move_child(reload, _top.get_child_count() - 2)
	_sub = Label.new()
	_sub.add_theme_font_size_override("font_size", 19)
	_sub.add_theme_color_override("font_color", UiStyle.DIM)
	_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_sub)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	add_child(row)
	var cap := UiStyle.section("Speed class")
	cap.custom_minimum_size = Vector2(130, 0)
	row.add_child(cap)
	for c in ["beginner", "club", "modified"]:
		var b := Button.new()
		b.text = CarPhysics.SPEED_CLASSES[c].label
		b.toggle_mode = true
		b.pressed.connect(func() -> void:
			speed_class = c
			_show())
		row.add_child(b)
		_class_buttons[c] = b
	var card := UiStyle.card(self, 16)
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_table = RichTextLabel.new()
	_table.bbcode_enabled = true
	_table.scroll_active = true
	_table.add_theme_font_size_override("normal_font_size", 21)
	_table.add_theme_font_size_override("bold_font_size", 21)
	_table.add_theme_font_override("bold_font", UiStyle.FONT_BOLD)
	card.add_child(_table)


## Shows the leaderboard for a track (from the website) and speed class.
func open_for(t: Dictionary, cls: String) -> void:
	track = t
	speed_class = cls
	_records = []
	for c in _class_buttons:
		_class_buttons[c].set_pressed_no_signal(c == speed_class)
	var track_name := str(t.get("name", "")).strip_edges()
	UiStyle.set_title(_top, "Leaderboard")
	_sub.text = (track_name if track_name != "" else "Unnamed track") + "   ·   your best lap counts when you beat your own record, in practice or a race vs AI."
	load_records()


func load_records() -> void:
	if _loading or str(track.get("id", "")) == "":
		return
	_loading = true
	_table.text = "Loading…"
	var r: Dictionary = await client.fetch_lap_records(str(track.id))
	_loading = false
	_records = r.records
	if r.error != "":
		_table.text = r.error
		return
	_show()


func _show() -> void:
	for c in _class_buttons:
		_class_buttons[c].set_pressed_no_signal(c == speed_class)
	if _loading:
		return
	var rows := _records.filter(func(rec) -> bool: return str(rec.get("speedClass", "")) == speed_class)
	if rows.is_empty():
		_table.text = "No lap records in this class yet. Set one!"
		return
	var me: String = client.uid if client != null else ""
	var t := "[table=4][cell][b]Pos    [/b][/cell][cell][b]Driver    [/b][/cell][cell][b]Best lap    [/b][/cell][cell][b]Setup[/b][/cell]"
	for i in mini(rows.size(), 50):
		var rec: Dictionary = rows[i]
		var c := "[color=#ffb066]" if str(rec.get("uid", "")) == me else ("[color=#ffd479]" if i == 0 else "[color=#e8e8ea]")
		t += "[cell]%s%d[/color][/cell][cell]%s%s    [/color][/cell][cell]%s%.3f    [/color][/cell][cell][color=#a0a4aa]%s[/color][/cell]" % [
			c, i + 1, c, str(rec.get("name", "?")), c, float(rec.time), str(rec.get("setupName", ""))]
	t += "[/table]"
	_table.text = t
