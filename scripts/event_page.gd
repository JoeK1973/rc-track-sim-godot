## A race event in a multiplayer room (heats, qualifying, finals): the host
## sets it up and runs it race by race; everyone else follows along. Also
## shows a saved event's results (Multiplayer → Results). A page of the in-app
## menu (desktop and VR). The rules are in online/race_event.gd.
extends VBoxContainer

## "back", "drive"
signal request(what: String, arg)

const RaceEvent = preload("res://scripts/online/race_event.gd")
const RoomConnection = preload("res://scripts/online/room_connection.gd")
const DIM := Color(0.62, 0.64, 0.68)
const ACCENT := Color(1.0, 0.69, 0.4)
const STAGES := {"setup": "Setting up", "seeding": "Seeding run", "qualifying": "Qualifying",
	"break": "Comfort break", "finals": "Finals", "done": "Finished"}

var race # OnlineRace while in a room
var saved = null # a stored event to show (results view), when not in a room

var _title: Label
var _sub: Label
var _room: Label # the room code, while in a live room
var _content: VBoxContainer
var _break_label: Label
var _key := ""


func _ready() -> void:
	add_theme_constant_override("separation", 10)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	add_child(top)
	_title = _label("Race event", 32, Color.WHITE)
	_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_title)
	_button("Back", func() -> void: request.emit("back", null), top)
	_room = _label("", 30, ACCENT)
	add_child(_room)
	_sub = _label("", 19, DIM)
	add_child(_sub)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 10)
	scroll.add_child(_content)
	refresh()


func _process(_delta: float) -> void:
	if _break_label != null and is_instance_valid(_break_label) and race != null and race.break_ends_at > 0.0:
		var left := maxf(0.0, (race.break_ends_at - RoomConnection.now_ms()) / 1000.0)
		_break_label.text = "Finals start in %d:%02d" % [int(left) / 60, int(left) % 60]


func _ev():
	if race != null:
		return race.event
	return saved


func _host() -> bool:
	return race != null and race.is_host()


# --- building blocks -----------------------------------------------------------------------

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


func _row(parent: Control) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 8)
	parent.add_child(r)
	return r


func _section(text: String) -> void:
	var l := _label(text.to_upper(), 16, ACCENT)
	_content.add_child(l)


## "Caption  [−] value [+]" for a whole-number setting (host only).
func _stepper(parent: Control, caption: String, key: String, lo: int, hi: int, unit := "") -> void:
	var cfg: Dictionary = _ev().config
	var r := _row(parent)
	var c := _label(caption, 18, DIM)
	c.custom_minimum_size = Vector2(230, 0)
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(c)
	if not _host() or _ev().stage != "setup":
		r.add_child(_label("%s%s" % [cfg[key], unit], 18))
		return
	_button("−", func() -> void: _set_config(key, maxi(lo, int(cfg[key]) - 1)), r).disabled = int(cfg[key]) <= lo
	var v := _label("%s%s" % [cfg[key], unit], 18)
	v.custom_minimum_size = Vector2(90, 0)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(v)
	_button("+", func() -> void: _set_config(key, mini(hi, int(cfg[key]) + 1)), r).disabled = int(cfg[key]) >= hi


## On/off (or two choices) setting.
func _choice(parent: Control, caption: String, key: String, options: Array, labels: Array) -> void:
	var cfg: Dictionary = _ev().config
	var r := _row(parent)
	var c := _label(caption, 18, DIM)
	c.custom_minimum_size = Vector2(230, 0)
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(c)
	for i in options.size():
		var b := _button(labels[i], func() -> void: _set_config(key, options[i]), r)
		b.toggle_mode = true
		b.set_pressed_no_signal(cfg[key] == options[i])
		b.disabled = not _host() or _ev().stage != "setup"


func _set_config(key: String, value) -> void:
	var cfg: Dictionary = _ev().config.duplicate()
	cfg[key] = value
	race.set_event_config(cfg)


func _names(ids: Array) -> String:
	return ", ".join(ids.map(func(id) -> String: return _name(id)))


func _name(id: String) -> String:
	return RaceEvent.entry_name(_ev(), id)


static func short_result(r) -> String:
	if not (r is Dictionary):
		return "—"
	var t := float(r.time)
	return "%d/%d:%05.2f" % [int(r.laps), int(t / 60.0), t - int(t / 60.0) * 60.0]


## A table: [[cells]] with the first row as the header.
func _table(rows: Array, highlight := "") -> void:
	var grid := GridContainer.new()
	grid.columns = rows[0].size()
	grid.add_theme_constant_override("h_separation", 22)
	grid.add_theme_constant_override("v_separation", 4)
	for i in rows.size():
		for cell in rows[i]:
			var me: bool = i > 0 and highlight != "" and rows[i][1] == highlight
			var l := _label(str(cell), 17, DIM if i == 0 else (ACCENT if me else Color(0.92, 0.92, 0.92)))
			l.autowrap_mode = TextServer.AUTOWRAP_OFF
			grid.add_child(l)
	_content.add_child(grid)


# --- the page ------------------------------------------------------------------------------

## Shows the current state (call when anything changes).
func refresh() -> void:
	if not is_node_ready():
		return
	var ev = _ev()
	_room.visible = race != null
	if race != null:
		_room.text = "Room %s   ·   give your drivers this code" % race.connection.code if _host() else "Room %s" % race.connection.code
	var key := JSON.stringify([ev, race.phase if race != null else "", _host(), race.players.keys() if race != null else []])
	if key == _key:
		return
	_key = key
	for c in _content.get_children():
		c.queue_free()
	_break_label = null
	if ev == null:
		_title.text = "Race event"
		if _host():
			_sub.text = "Run a race meeting in this room: heats, qualifying rounds and A to Z finals. Everyone in the room is entered; anyone who joins during setup is added."
			_button("Set up a race event", func() -> void: race.create_event(), _row(_content)).custom_minimum_size = Vector2(300, 56)
		else:
			_sub.text = "No race event in this room. The host can set one up."
		return
	_title.text = "Race event" + (" · " + str(ev.trackName) if str(ev.get("trackName", "")) != "" else "")
	_sub.text = STAGES.get(ev.stage, ev.stage) + "   ·   %d driver%s" % [ev.entries.size(), "" if ev.entries.size() == 1 else "s"]
	if ev.stage == "setup":
		_setup(ev)
	else:
		_running(ev)


func _setup(ev: Dictionary) -> void:
	var cfg: Dictionary = ev.config
	_section("Qualifying")
	_stepper(_content, "Rounds", "rounds", 1, 10)
	_stepper(_content, "Heat length", "heatMinutes", 1, 30, " min")
	_choice(_content, "Ranking", "ranking", ["split", "rounds"], ["Split (laps + time)", "Round by round"])
	if cfg.ranking == "rounds":
		_stepper(_content, "Rounds that count", "countBest", 1, cfg.rounds)
	_choice(_content, "Seeding run", "seeding", [false, true], ["Off", "On"])
	if cfg.seeding:
		_stepper(_content, "Seeding run length", "seedMinutes", 1, 10, " min")
		_content.add_child(_label("A seeding run in random heats comes first; its results set the qualifying heats.", 16, DIM))
	_section("Finals")
	_stepper(_content, "Drivers per final", "finalSize", 2, 6)
	_stepper(_content, "Final length", "finalMinutes", 1, 30, " min")
	_choice(_content, "Bump-ups", "bumpUps", [false, true], ["Off", "On"])
	if cfg.bumpUps:
		_stepper(_content, "Drivers bumped up", "bumpCount", 1, cfg.finalSize - 1)
	_stepper(_content, "A final legs", "aLegs", 1, 5)
	if cfg.aLegs > 1:
		_stepper(_content, "A final legs that count", "aCountBest", 1, cfg.aLegs)
	_content.add_child(_label("Finals run from the lowest letter up; the A final is last. Other finals are one leg.", 16, DIM))
	_section("Comfort break before the finals")
	_choice(_content, "Break", "breakOn", [false, true], ["Host starts the finals", "Timed"])
	if cfg.breakOn:
		_stepper(_content, "Break length", "breakMinutes", 1, 60, " min")
	_section("Qualifying heats" + (" (set by the seeding run)" if cfg.seeding else ""))
	if not cfg.seeding:
		_heats(ev)
	if _host():
		var r := _row(_content)
		if not cfg.seeding:
			_button("Random heats", func() -> void: race.event_allocate_random(), r)
		var start := _button("Start the event", func() -> void: race.event_start(), r)
		start.disabled = ev.entries.is_empty() or race.phase in ["countdown", "racing"]
		_button("Cancel event", func() -> void: race.end_event(), r)
	else:
		_content.add_child(_label("Waiting for the host to start the event.", 18, DIM))


## Heats with ◀ ▶ to move drivers (host, while the heats can change).
func _heats(ev: Dictionary) -> void:
	var edit := _host() and RaceEvent.can_edit_heats(ev)
	for h in ev.heats.size():
		var r := _row(_content)
		var cap := _label("Heat %d" % (h + 1), 18, DIM)
		cap.custom_minimum_size = Vector2(90, 0)
		cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		r.add_child(cap)
		for id in ev.heats[h]:
			var chip := HBoxContainer.new()
			chip.add_theme_constant_override("separation", 2)
			r.add_child(chip)
			if edit and h > 0:
				_button("◀", func() -> void: race.event_move(id, h - 1), chip)
			var n := _label(_name(id), 18)
			n.autowrap_mode = TextServer.AUTOWRAP_OFF
			n.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			chip.add_child(n)
			if edit:
				_button("▶", func() -> void: race.event_move(id, h + 1), chip)
	if edit:
		_content.add_child(_label("◀ ▶ move a driver to the heat before or after (past the last heat makes a new one). Up to 6 a heat.", 16, DIM))


func _running(ev: Dictionary) -> void:
	var me: String = race.self_id if race != null else ""
	# What's next.
	var next = RaceEvent.next_race(ev)
	if race != null and ev.stage != "done":
		var busy: bool = race.phase in ["countdown", "racing"]
		if busy:
			_content.add_child(_label("On track: " + (race.race_title if race.race_title != "" else "a race"), 22, Color.WHITE))
			_button("Back to the car" if race.is_racing(me) else "Watch", func() -> void: request.emit("drive", null), _row(_content))
		elif ev.stage == "break":
			_content.add_child(_label("Comfort break. The finals are next.", 22, Color.WHITE))
			if race.break_ends_at > 0.0:
				_break_label = _label("", 20, ACCENT)
				_content.add_child(_break_label)
			if _host():
				_button("Start the finals now", func() -> void: race.event_start_finals(), _row(_content)).custom_minimum_size = Vector2(300, 56)
			else:
				_content.add_child(_label("Waiting for the host to start the finals.", 18, DIM))
		elif next != null:
			var mine: bool = next.drivers.has(me)
			_content.add_child(_label("Next: " + RaceEvent.race_title(next) + ("  (you're in it)" if mine else ""), 22, ACCENT if mine else Color.WHITE))
			_content.add_child(_label(_names(next.drivers) + "   ·   %d min" % next.minutes, 18, DIM))
			if _host():
				_button("Start " + RaceEvent.race_title(next), func() -> void: race.start_event_race(), _row(_content)).custom_minimum_size = Vector2(300, 56)
			else:
				_content.add_child(_label("Waiting for the host to start it.", 18, DIM))
		if ev.stage == "qualifying" and RaceEvent.can_edit_heats(ev):
			_section("Qualifying heats (from the seeding run)")
			_heats(ev)
	# Results so far.
	if ev.stage in ["done"]:
		_section("Overall")
		var rows: Array = [["Pos", "Driver", "Final"]]
		for r in RaceEvent.overall(ev):
			rows.append([str(r.position), r.name, r.letter])
		_table(rows, _name(me) if me != "" else "")
	if ev.stage in ["finals", "done"]:
		for f in ev.finals:
			if not ev.races.any(func(r) -> bool: return r.kind == "final" and r.letter == f.letter and r.results != null):
				continue
			_final_table(ev, f.letter, me)
	if ev.stage in ["break", "finals", "done"]:
		_section("Finals")
		for f in ev.finals:
			_content.add_child(_label("%s Final: %s" % [f.letter, _names(f.drivers)], 17))
	if ev.races.any(func(r) -> bool: return r.kind == "qual" and r.results != null):
		_qualifying_table(ev, me)
	if ev.races.any(func(r) -> bool: return r.kind == "seed" and r.results != null):
		_section("Seeding run")
		var rows: Array = [["Pos", "Driver", "Result"]]
		var pos := 1
		for id in RaceEvent.seeding_order(ev):
			var res = null
			for race_ in ev.races:
				if race_.kind == "seed":
					for x in (race_.results if race_.results != null else []):
						if x.id == id:
							res = x
			rows.append([str(pos), _name(id), short_result(res)])
			pos += 1
		_table(rows, _name(me) if me != "" else "")
	if _host():
		var r := _row(_content)
		_button("End event" if ev.stage == "done" else "Abandon event", func() -> void: race.end_event(), r)


func _qualifying_table(ev: Dictionary, me: String) -> void:
	var rounds_mode: bool = ev.config.ranking == "rounds"
	_section("Qualifying · " + ("round by round, best %d of %d count" % [ev.config.countBest, ev.config.rounds] if rounds_mode else "split (best result)"))
	var head: Array = ["Pos", "Driver"]
	for i in ev.config.rounds:
		head.append("R%d" % (i + 1))
	head.append("Points" if rounds_mode else "Best")
	var rows: Array = [head]
	var pos := 1
	for row in RaceEvent.qualifying_table(ev):
		var cells: Array = [str(pos), row.name]
		for i in row.results.size():
			var text := short_result(row.results[i])
			if rounds_mode and row.positions[i] > 0:
				text += " (%d)" % row.positions[i]
			cells.append(text)
		cells.append(str(row.points) if rounds_mode else short_result(row.best))
		rows.append(cells)
		pos += 1
	_table(rows, _name(me) if me != "" else "")


func _final_table(ev: Dictionary, letter: String, me: String) -> void:
	var legs: int = ev.config.aLegs if letter == "A" else 1
	_section("%s Final" % letter + (" · %d legs, best %d count" % [legs, ev.config.aCountBest] if legs > 1 else ""))
	var head: Array = ["Pos", "Driver"]
	if legs > 1:
		for i in legs:
			head.append("Leg %d" % (i + 1))
		head.append("Points")
	else:
		head.append("Result")
	var rows: Array = [head]
	var pos := 1
	for row in RaceEvent.final_table(ev, letter):
		var cells: Array = [str(pos), row.name]
		if legs > 1:
			for i in legs:
				var res = row.results[i] if i < row.results.size() else null
				cells.append(short_result(res) + (" (%d)" % row.positions[i] if i < row.positions.size() and row.positions[i] > 0 else ""))
			cells.append(str(row.points))
		else:
			cells.append(short_result(row.results[0] if not row.results.is_empty() else null))
		rows.append(cells)
		pos += 1
	_table(rows, _name(me) if me != "" else "")
