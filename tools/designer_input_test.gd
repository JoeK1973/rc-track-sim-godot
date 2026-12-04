## Drives the track designer with real mouse and keyboard events: drag pieces
## from the palette, snap, move, box-select, rotate, undo, measure, save,
## then drive the layout and come back.
##   godot --path . --resolution 1600x900 -s res://tools/designer_input_test.gd -- [shot.png]
extends SceneTree

const DesignStore = preload("res://scripts/designer/design_store.gd")

var failures := 0
var main
var d


func _init() -> void:
	_run.call_deferred()


func check(what: String, ok: bool, detail = "") -> void:
	print(("ok    " if ok else "FAIL  ") + what + ("" if ok else "   " + str(detail)))
	if not ok:
		failures += 1


func _frames(n := 3) -> void:
	for i in n:
		await process_frame


func _mouse(pos: Vector2, button := -1, pressed := false, ctrl := false) -> void:
	var e: InputEvent
	if button < 0:
		e = InputEventMouseMotion.new()
	else:
		e = InputEventMouseButton.new()
		e.button_index = button
		e.pressed = pressed
	e.position = pos
	e.global_position = pos
	e.ctrl_pressed = ctrl
	root.push_input(e)
	await _frames(2)


func _key(code: int, ctrl := false) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		e.ctrl_pressed = ctrl
		root.push_input(e)
	await _frames(2)


func _card(label: String) -> Button:
	for c in d._palette.get_children():
		if c.text.contains(label):
			return c
	return null


## Screen position of a point in metres on the track area.
func _px(m: Vector2) -> Vector2:
	return d.canvas.global_position + d.canvas.m_to_px(m)


func _drag_card(label: String, to: Vector2) -> void:
	var card := _card(label)
	var from := card.global_position + card.size / 2.0
	await _mouse(from)
	await _mouse(from, MOUSE_BUTTON_LEFT, true)
	await _mouse(from + Vector2(80, 0))
	await _mouse(to)
	await _mouse(to, MOUSE_BUTTON_LEFT, false)


func _run() -> void:
	var shot: String = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else ""
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(20)
	main._open_designer()
	d = main.designer
	await _frames(30) # track sets load
	d.new_design()
	# Use the built-in pieces so the test doesn't depend on the account.
	d.track_sets = [DesignStore.BUILT_IN_SET]
	d._pick_default_set("built-in")
	await _frames(3)
	check("designer open over the menu", d.visible and main.designer_open and not main.menu_centre.visible)
	check("palette lists the built-in pieces", d._palette.get_child_count() == 15, d._palette.get_child_count())
	# Drop a 2 m straight in the middle, then another just past its right end.
	await _drag_card("2m   Straight", _px(Vector2(6, 4)))
	check("dropped a piece", d.model.pieces.size() == 1, d.model.pieces.size())
	var a: Dictionary = d.model.pieces[0]
	await _drag_card("2m   Straight", _px(Vector2(8.2, 4.1)))
	var b: Dictionary = d.model.pieces[1]
	var ea = d.model.endpoints(a)
	var eb = d.model.endpoints(b)
	check("second piece snapped end to end", ea[1].distance_to(eb[0]) < 0.001, [ea, eb])
	check("one straight join", d.model.connector_requirements().straight_join == 1)
	check("the dropped piece is selected", d.canvas.selected == [b.instanceId])
	# Drag piece b away: it follows, then undo puts it back.
	var b_before: Vector2 = Vector2(b.x, b.y)
	await _mouse(_px(d.model.centre(b)))
	await _mouse(_px(d.model.centre(b)), MOUSE_BUTTON_LEFT, true)
	await _mouse(_px(Vector2(7.5, 6.5)))
	await _mouse(_px(Vector2(7.5, 6.5)), MOUSE_BUTTON_LEFT, false)
	check("moved the piece", d.model.centre(b).distance_to(Vector2(7.5, 6.5)) < 0.05, d.model.centre(b))
	await _key(KEY_Z, true)
	b = d.model.find(b.instanceId)
	check("Ctrl+Z undoes the move", Vector2(b.x, b.y).is_equal_approx(b_before), [b.x, b.y])
	# Box-select both, rotate the group with the arrow key.
	await _mouse(_px(Vector2(3.5, 2.5)))
	await _mouse(_px(Vector2(3.5, 2.5)), MOUSE_BUTTON_LEFT, true)
	await _mouse(_px(Vector2(10, 5.5)))
	await _mouse(_px(Vector2(10, 5.5)), MOUSE_BUTTON_LEFT, false)
	check("box selects both", d.canvas.selected.size() == 2, d.canvas.selected)
	await _key(KEY_RIGHT)
	a = d.model.find(a.instanceId)
	b = d.model.find(b.instanceId)
	ea = d.model.endpoints(a)
	eb = d.model.endpoints(b)
	check("→ rotates the group 45° and keeps the joint", is_equal_approx(a.rotation, 45.0) and ea[1].distance_to(eb[0]) < 0.001, [a.rotation, ea, eb])
	await _key(KEY_L)
	check("L locks", d.model.find(a.instanceId).get("locked", false))
	await _key(KEY_DELETE)
	check("locked pieces aren't deleted", d.model.pieces.size() == 2)
	await _key(KEY_L)
	await _key(KEY_Z, true)
	await _key(KEY_Z, true)
	await _key(KEY_Z, true)
	check("undo back to the straight line", is_equal_approx(d.model.find(a.instanceId).rotation, 0.0))
	# Length: select b, ↑ makes it the next longer piece.
	await _mouse(_px(d.model.centre(d.model.find(b.instanceId))), MOUSE_BUTTON_LEFT, true)
	await _mouse(_px(d.model.centre(d.model.find(b.instanceId))), MOUSE_BUTTON_LEFT, false)
	await _key(KEY_UP)
	check("↑ uses the next longer piece", is_equal_approx(d.model.find(b.instanceId).length, 2.5), d.model.find(b.instanceId).length)
	await _key(KEY_DOWN)
	# Measure between two points.
	d._tools.measure.emit_signal("pressed")
	await _frames()
	await _mouse(_px(Vector2(1, 1)), MOUSE_BUTTON_LEFT, true)
	await _mouse(_px(Vector2(1, 1)), MOUSE_BUTTON_LEFT, false)
	await _mouse(_px(Vector2(4, 5)))
	await _mouse(_px(Vector2(4, 5)), MOUSE_BUTTON_LEFT, true)
	await _mouse(_px(Vector2(4, 5)), MOUSE_BUTTON_LEFT, false)
	check("measured 5 m", d.model.measurements.size() == 1 and absf(d.model.measurements[0].distance - 5.0) < 0.05, d.model.measurements)
	d._tools.measure.emit_signal("pressed")
	# Arrow: add, drag it.
	d._tools.arrow.emit_signal("pressed")
	await _frames()
	var arrow_at: Vector2 = d.canvas.pct_to_px(Vector2(50, 20)) + d.canvas.global_position
	await _mouse(arrow_at)
	await _mouse(arrow_at, MOUSE_BUTTON_LEFT, true)
	await _mouse(arrow_at + Vector2(0, 100))
	await _mouse(arrow_at + Vector2(0, 100), MOUSE_BUTTON_LEFT, false)
	check("arrow dragged down", d.model.direction_arrow != null and d.model.direction_arrow.y > 25.0, d.model.direction_arrow)
	if shot != "":
		root.get_viewport().get_texture().get_image().save_png(shot)
	# Save on this computer; it shows up as a track to drive.
	d._name.text = "Input test"
	d._name.text_changed.emit("Input test")
	var account = d.client
	d.client = null # save on this computer, as when signed out
	d.save_design()
	d.client = account
	var id: String = d.model.local_id
	check("saved", id != "" and DesignStore.read(id) != null, d._message.text)
	check("listed under This computer", main._design_tracks().any(func(t) -> bool: return t.get("design") == id))
	# Drive it, then back to the designer from the pause menu.
	d._drive_pressed()
	await _frames(5)
	check("driving the layout", main.session_mode == "open" and not main.designer_open and main.current_track.pieces.size() == 2, main.session_mode)
	main._set_menu(true, "pause")
	check("pause menu offers Back to designer", main.menu._pause_designer.visible)
	main._on_menu_action("designer", null)
	await _frames(3)
	check("back in the designer with the design", main.designer_open and d.model.local_id == id and main.session_mode == "none")
	DesignStore.remove(id)
	print("%d failure%s" % [failures, "" if failures == 1 else "s"])
	quit(1 if failures > 0 else 0)
