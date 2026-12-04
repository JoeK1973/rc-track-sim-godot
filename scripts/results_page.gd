## Multiplayer → Results: race events saved by their hosts (raceEvents, the
## same results the website shows). Pick one to see its tables.
extends VBoxContainer

## "back", "open" (event dictionary)
signal request(what: String, arg)

const RaceEvent = preload("res://scripts/online/race_event.gd")
const UiStyle = preload("res://scripts/ui_style.gd")
const DIM := Color(0.62, 0.64, 0.68)

var client # FirebaseClient
var _list: VBoxContainer
var _status: Label
var _loading := false


func _ready() -> void:
	add_theme_constant_override("separation", 10)
	var top := UiStyle.header(self, "Results", "trophy", func() -> void: request.emit("back", null))
	var reload := Button.new()
	reload.text = "Refresh"
	reload.icon = UiStyle.icon("refresh")
	reload.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	reload.pressed.connect(load_events)
	top.add_child(reload)
	top.move_child(reload, top.get_child_count() - 2)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 18)
	_status.add_theme_color_override("font_color", DIM)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_list)


static func _date(stamp) -> String:
	var ms: int = load("res://scripts/firebase_client.gd").timestamp_ms(stamp)
	if ms <= 0:
		return ""
	var d := Time.get_date_dict_from_unix_time(ms / 1000)
	return "%d %s %d" % [d.day, ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][d.month - 1], d.year]


func load_events() -> void:
	if _loading:
		return
	_loading = true
	for c in _list.get_children():
		c.queue_free()
	if client == null or not client.is_signed_in():
		_status.text = "Sign in to see results."
		_loading = false
		return
	_status.text = "Loading…"
	var r: Dictionary = await client.fetch_events()
	_loading = false
	_status.text = r.error if r.error != "" else ("No race events yet. Host a room and set one up from Race event." if r.events.is_empty() else "Race events from the game and the website, newest first.")
	for ev in r.events:
		var b := Button.new()
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var winner := ""
		if ev.stage == "done":
			var all := RaceEvent.overall(ev)
			if not all.is_empty():
				winner = "   ·   Winner: " + all[0].name
		var track_name: String = str(ev.get("trackName", "")) if str(ev.get("trackName", "")) != "" else "Unnamed track"
		b.text = "%s   ·   %s   ·   hosted by %s   ·   %d drivers   ·   %s%s" % [_date(ev.get("updatedAt")), track_name,
			str(ev.get("hostName", "?")), ev.entries.size(), "Finished" if ev.stage == "done" else "Qualifying done", winner]
		b.add_theme_font_size_override("font_size", 19)
		b.icon = UiStyle.icon("trophy" if ev.stage == "done" else "flag")
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.pressed.connect(func() -> void: request.emit("open", ev))
		_list.add_child(b)
