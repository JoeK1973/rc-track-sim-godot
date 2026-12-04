## The designer's track area: draws the design the way the website's canvas
## does (1 m grid, rostrum, dimensions, pieces with length labels, markers,
## race-direction arrow, measurements, validation marks) and handles the
## mouse: drop pieces from the palette, select (click, Ctrl/Shift-click,
## drag a box), move with snapping, move the arrow, measure.
extends Control

signal selection_changed
## The design was edited by the mouse (a move, a drop, a measurement...).
signal edited

const DesignModel = preload("res://scripts/designer/design_model.gd")

const DARK := Color("17212b")
const ACCENT := Color("e54b38")
const GRID := Color("d9e0e4")
const PAPER := Color("fbfcfd")
const BORDER := Color("9daab2")
const MUTED := Color("5f6b74")
const YELLOW := Color("f2c94c")
const YELLOW_EDGE := Color("d8a900")
const RED := Color("e4503b")
const RED_EDGE := Color("c93427")
const WARN := Color("d97706")
const PIECE_HALF_HEIGHT := 17.0 # px: the website's 34 px piece box
const MARGIN := {"left": 64.0, "top": 50.0, "right": 64.0, "bottom": 56.0}

var model: DesignModel
var read_only := false
var validation := true
var measure_mode := false:
	set(v):
		measure_mode = v
		_measure_start = null
		_measure_current = null
		_measure_snap = null
		selected_measurement = -1
		queue_redraw()

var selected: Array = [] # instanceIds
var primary := "" # the piece the inspector shows
var selected_measurement := -1

var _origin := Vector2.ZERO # px of the track's top-left corner
var _ppm := 50.0 # px per metre
var _palette = null # piece being dragged from the palette
var _preview = null # {type, length, x, y, rotation} (percent)
var _snap = null # metres
var _moving := "" # anchor instanceId
var _moving_ids: Array = []
var _move_start = null # snapshot before the move
var _move_changed := false
var _move_offset := Vector2.ZERO # percent, pointer minus anchor
var _arrow_drag = null # percent offset
var _marquee = null # {start, current (px), additive}
var _measure_start = null # metres
var _measure_current = null
var _measure_snap = null
var _time := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK


func _process(delta: float) -> void:
	_time += delta
	# The pulses (snap ring, open ends, overlaps) animate.
	if _snap != null or (validation and model != null and (not model.disconnected_endpoints().is_empty() or not model.collisions().is_empty())):
		queue_redraw()


# --- Coordinates -------------------------------------------------------------------------

func _fit() -> void:
	var L := model.safe_length()
	var W := model.safe_width()
	var avail := size - Vector2(MARGIN.left + MARGIN.right, MARGIN.top + MARGIN.bottom)
	_ppm = maxf(1.0, minf(avail.x / L, avail.y / W))
	var used := Vector2(L, W) * _ppm
	_origin = Vector2(MARGIN.left, MARGIN.top) + (avail - used) / 2.0


func m_to_px(m: Vector2) -> Vector2:
	return _origin + m * _ppm


func px_to_m(px: Vector2) -> Vector2:
	return (px - _origin) / _ppm


func pct_to_px(p: Vector2) -> Vector2:
	return _origin + Vector2(p.x / 100.0 * model.safe_length(), p.y / 100.0 * model.safe_width()) * _ppm


## Pointer → percent of the area, clamped; null when outside it.
func px_to_pct(px: Vector2, clamp_inside := false):
	var area := Rect2(_origin, Vector2(model.safe_length(), model.safe_width()) * _ppm)
	if not clamp_inside and not area.has_point(px):
		return null
	var m := px_to_m(px)
	return Vector2(clampf(m.x / model.safe_length() * 100.0, 0.0, 100.0), clampf(m.y / model.safe_width() * 100.0, 0.0, 100.0))


func _piece_length_px(p: Dictionary) -> float:
	if DesignModel.is_marker(p.type):
		return DesignModel.MARKER_DIAMETER * _ppm
	return minf(float(p.length), model.safe_length()) * _ppm


## Corners of a piece's on-screen box (as the website's rotated element).
func _piece_box(p: Dictionary) -> PackedVector2Array:
	var c := pct_to_px(Vector2(p.x, p.y))
	var half_len := _piece_length_px(p) / 2.0
	var half_h := half_len if DesignModel.is_marker(p.type) else PIECE_HALF_HEIGHT
	var a := deg_to_rad(float(p.rotation))
	var u := Vector2(cos(a), sin(a))
	var n := Vector2(-u.y, u.x)
	return PackedVector2Array([c - u * half_len - n * half_h, c + u * half_len - n * half_h,
		c + u * half_len + n * half_h, c - u * half_len + n * half_h])


func piece_at(px: Vector2):
	for i in range(model.pieces.size() - 1, -1, -1):
		var p: Dictionary = model.pieces[i]
		if Geometry2D.is_point_in_polygon(px, _piece_box(p)):
			return p
	return null


func _arrow_rect() -> Dictionary:
	var a = model.direction_arrow
	# 18% of the area's width, 110–260 px (as the website's).
	var w := clampf(model.safe_length() * _ppm * 0.18, 110.0, 260.0)
	return {"centre": pct_to_px(Vector2(a.x, a.y)), "width": w, "height": w * 0.28, "angle": deg_to_rad(float(a.rotation))}


func _arrow_hit(px: Vector2) -> bool:
	if model.direction_arrow == null:
		return false
	var r := _arrow_rect()
	var local: Vector2 = (px - r.centre).rotated(-r.angle)
	return absf(local.x) <= r.width / 2.0 and absf(local.y) <= maxf(r.height / 2.0, 12.0)


func _measurement_at(px: Vector2) -> int:
	for i in range(model.measurements.size() - 1, -1, -1):
		var m: Dictionary = model.measurements[i]
		var a := m_to_px(m.start)
		var b := m_to_px(m.end)
		if px.distance_to(Geometry2D.get_closest_point_to_segment(px, a, b)) <= 7.0:
			return i
	return -1


# --- Input -------------------------------------------------------------------------------

## The designer starts a drag from the palette (the mouse button is down).
func begin_palette_drag(source: Dictionary) -> void:
	if read_only:
		return
	_palette = source
	_preview = null
	_snap = null
	set_selection([], "")


func is_busy() -> bool:
	return _palette != null or _moving != "" or _marquee != null or _arrow_drag != null


func set_selection(ids: Array, primary_id: String) -> void:
	selected = ids.duplicate()
	primary = primary_id
	if not ids.is_empty():
		selected_measurement = -1
	queue_redraw()
	selection_changed.emit()


func _input(event: InputEvent) -> void:
	# A palette drag starts outside the canvas, so follow the mouse everywhere.
	if _palette == null or model == null or not (event is InputEventMouse):
		return
	var px: Vector2 = make_input_local(event).position
	if event is InputEventMouseMotion:
		_update_preview(px)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		var at = px_to_pct(px)
		if at != null:
			var id := model.add_piece(_palette, at)
			set_selection([id], id) # (the website selects it too)
			edited.emit()
		_palette = null
		_preview = null
		_snap = null
		queue_redraw()
		# (Not marked handled: the palette button needs its release too.)


func _update_preview(px: Vector2) -> void:
	var at = px_to_pct(px)
	if at == null:
		_preview = null
		_snap = null
	else:
		var cand := {"type": _palette.type, "length": float(_palette.get("length", 0.0)), "x": at.x, "y": at.y, "rotation": 0.0, "instanceId": "preview"}
		var s: Vector2 = model.snap_position(cand, model.pieces)
		cand.x = s.x
		cand.y = s.y
		_preview = cand
		_snap = model.snap_target(cand, model.pieces)
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if model == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press(event.position, event.ctrl_pressed or event.meta_pressed or event.shift_pressed)
		else:
			_release(event.position)
		accept_event()
	elif event is InputEventMouseMotion:
		_motion(event.position)


func _press(px: Vector2, multi: bool) -> void:
	grab_focus()
	if measure_mode:
		var hover = piece_at(px)
		var point = _measure_point(px, hover)
		if point == null:
			return
		if _measure_start == null:
			_measure_start = point
			_measure_current = point
			_measure_snap = point if hover != null else null
		else:
			model.add_measurement(_measure_start, point)
			_measure_start = null
			_measure_current = null
			_measure_snap = null
			selected_measurement = -1
			edited.emit()
		queue_redraw()
		return
	if read_only:
		return
	if _arrow_hit(px):
		var at = px_to_pct(px, true)
		_arrow_drag = at - Vector2(model.direction_arrow.x, model.direction_arrow.y)
		return
	var p = piece_at(px)
	if p != null:
		_start_moving(p, px, multi)
		return
	var mi := _measurement_at(px)
	if mi >= 0:
		selected_measurement = mi
		set_selection([], "")
		return
	if px_to_pct(px) == null:
		return
	_marquee = {"start": px, "current": px, "additive": multi}
	selected_measurement = -1
	if not multi:
		set_selection([], "")


func _start_moving(p: Dictionary, px: Vector2, multi: bool) -> void:
	selected_measurement = -1
	if multi: # Ctrl/Shift-click only selects
		var ids := selected.duplicate()
		if ids.has(p.instanceId):
			ids.erase(p.instanceId)
		else:
			ids.append(p.instanceId)
		set_selection(ids, p.instanceId)
		return
	if p.get("locked", false):
		set_selection([p.instanceId], p.instanceId)
		return
	var next := selected.duplicate() if selected.has(p.instanceId) else [p.instanceId]
	set_selection(next, p.instanceId)
	_moving_ids = model.pieces.filter(func(q) -> bool: return next.has(q.instanceId) and not q.get("locked", false)).map(func(q): return q.instanceId)
	_move_start = model.snapshot()
	_move_changed = false
	_moving = p.instanceId
	var at = px_to_pct(px, true)
	_move_offset = at - Vector2(p.x, p.y)


func _motion(px: Vector2) -> void:
	if _marquee != null:
		var area := Rect2(_origin, Vector2(model.safe_length(), model.safe_width()) * _ppm)
		_marquee.current = px.clamp(area.position, area.end)
		queue_redraw()
	if measure_mode and _measure_start != null:
		var hover = piece_at(px)
		var point = _measure_point(px, hover)
		if point != null:
			_measure_current = point
			_measure_snap = point if hover != null else null
			queue_redraw()
	if _arrow_drag != null and model.direction_arrow != null:
		var at = px_to_pct(px)
		if at != null:
			model.direction_arrow.x = clampf(at.x - _arrow_drag.x, 0.0, 100.0)
			model.direction_arrow.y = clampf(at.y - _arrow_drag.y, 0.0, 100.0)
			model.touch()
			edited.emit()
	if _moving != "":
		var at = px_to_pct(px)
		if at != null:
			var anchor = model.find(_moving)
			var before := Vector2(anchor.x, anchor.y)
			# (The website puts the anchor's centre under the pointer.)
			model.move_group(_moving, _moving_ids, at)
			if not before.is_equal_approx(Vector2(anchor.x, anchor.y)):
				_move_changed = true
			queue_redraw()


func _release(px: Vector2) -> void:
	if _marquee != null:
		var m: Dictionary = _marquee
		_marquee = null
		if m.start.distance_to(px) >= 4.0:
			var rect := Rect2(m.start, Vector2.ZERO).expand(px)
			var ids: Array = selected.duplicate() if m.additive else []
			for p in model.pieces:
				var box := _piece_box(p)
				var bounds := Rect2(box[0], Vector2.ZERO)
				for c in box:
					bounds = bounds.expand(c)
				if bounds.intersects(rect, true) and not ids.has(p.instanceId):
					ids.append(p.instanceId)
			set_selection(ids, ids.back() if not ids.is_empty() else "")
		elif not m.additive:
			set_selection([], "")
		queue_redraw()
	if _moving != "":
		if _move_changed and _move_start != null:
			model.record_history(_move_start)
			edited.emit()
		_moving = ""
		_moving_ids = []
		_move_start = null
	_arrow_drag = null


func _measure_point(px: Vector2, piece):
	if px_to_pct(px) == null:
		return null
	var m := px_to_m(px)
	if piece == null:
		return m
	var e := model.endpoints(piece)
	return DesignModel.nearest_on_segment(m, e[0], e[1])


# --- Drawing -----------------------------------------------------------------------------

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("eef1f3"))
	if model == null:
		return
	_fit()
	var L := model.safe_length()
	var W := model.safe_width()
	var area := Rect2(_origin, Vector2(L, W) * _ppm)
	var font := get_theme_default_font()
	draw_rect(Rect2(area.position + Vector2(0, 6), area.size), Color(0.09, 0.13, 0.17, 0.06))
	draw_rect(area, PAPER)
	for i in range(1, int(ceil(L))):
		var x := area.position.x + area.size.x * i / L
		draw_line(Vector2(x, area.position.y), Vector2(x, area.end.y), GRID, 1.0)
	for j in range(1, int(ceil(W))):
		var y := area.position.y + area.size.y * j / W
		draw_line(Vector2(area.position.x, y), Vector2(area.end.x, y), GRID, 1.0)
	draw_rect(area, BORDER, false, 2.0)
	if _palette != null:
		draw_rect(area.grow(5), Color(RED, 0.45), false, 2.0)
	_draw_frame_labels(area, font)
	if model.pieces.is_empty() and _preview == null:
		_centred(font, "+", area.get_center() + Vector2(0, -26), 32, Color("b6c0c6"))
		_centred(font, "Your track design starts here", area.get_center() + Vector2(0, 4), 16, Color("53616b"))
		_centred(font, "Drag a track piece from the left onto the grid.", area.get_center() + Vector2(0, 26), 12, Color("71808a"))
	if model.direction_arrow != null:
		_draw_arrow()
	var collisions: Array = model.collisions() if validation else []
	var disconnected_ids := {}
	var boundary_ids := {}
	if validation:
		for e in model.disconnected_endpoints():
			disconnected_ids[e.id] = true
		for b in model.boundary_violations():
			boundary_ids[b.id] = true
	var pulse := 0.65 + 0.35 * (0.5 + 0.5 * sin(_time * TAU / 1.4))
	for p in model.pieces:
		if not selected.has(p.instanceId):
			_draw_piece(p, collisions.has(p.instanceId), boundary_ids.has(p.instanceId), pulse, font)
	for p in model.pieces: # selected on top
		if selected.has(p.instanceId):
			_draw_piece(p, collisions.has(p.instanceId), boundary_ids.has(p.instanceId), pulse, font)
	for p in model.pieces:
		if not DesignModel.is_marker(p.type):
			_draw_length_label(p, font)
	if validation:
		var s := 1.0 + 0.12 * sin(_time * TAU)
		for e in model.disconnected_endpoints():
			var c := m_to_px(e.point)
			draw_circle(c, 11.0 * s, Color.WHITE)
			draw_arc(c, 9.5 * s, 0, TAU, 28, RED, 3.0, true)
			_centred(font, "!", c + Vector2(0, 1), 12, RED)
	if _preview != null:
		_draw_piece_shape(_preview, DARK, 0.55, false)
		if not DesignModel.is_marker(_preview.type):
			_centred(font, DesignModel.format_length(_preview.length), pct_to_px(Vector2(_preview.x, _preview.y)) + Vector2(0, -16), 12, Color("b43d2d"), true)
	if _snap != null:
		var c := m_to_px(_snap)
		var sc := 0.85 + 0.3 * (0.5 + 0.5 * sin(_time * TAU / 0.8))
		draw_arc(c, 11.0 * sc, 0, TAU, 28, ACCENT, 2.0, true)
		draw_circle(c, 3.0, ACCENT)
	for i in model.measurements.size():
		var m: Dictionary = model.measurements[i]
		_draw_measurement(m.start, m.end, m.distance, i == selected_measurement, font)
	if measure_mode and _measure_start != null:
		if _measure_current != null and _measure_current.distance_to(_measure_start) > 0.0:
			_draw_measurement(_measure_start, _measure_current, _measure_start.distance_to(_measure_current), false, font, 0.75)
		draw_circle(m_to_px(_measure_start), 6.0, ACCENT)
		draw_circle(m_to_px(_measure_start), 2.5, Color.WHITE)
	if measure_mode and _measure_snap != null:
		draw_arc(m_to_px(_measure_snap), 7.0, 0, TAU, 20, Color("2563eb"), 2.0, true)
	if _marquee != null:
		var r := Rect2(_marquee.start, Vector2.ZERO).expand(_marquee.current)
		draw_rect(r, Color(0.15, 0.39, 0.92, 0.1))
		draw_rect(r, Color(0.15, 0.39, 0.92, 0.8), false, 1.5)


func _centred(font: Font, text: String, at: Vector2, font_size: int, color: Color, boxed := false) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var asc := font.get_ascent(font_size)
	var h := font.get_height(font_size)
	if boxed:
		draw_rect(Rect2(at - Vector2(w / 2.0 + 5.0, h / 2.0 + 2.0), Vector2(w + 10.0, h + 4.0)), Color(1, 1, 1, 0.88))
	draw_string(font, at + Vector2(-w / 2.0, asc - h / 2.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _draw_frame_labels(area: Rect2, font: Font) -> void:
	# ROSTRUM: a dark tag outside the chosen side.
	var text := "R O S T R U M"
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 32.0
	var tag := Vector2(tw, 30.0)
	var centre := Vector2.ZERO
	var angle := 0.0
	match model.rostrum:
		"top":
			centre = Vector2(area.get_center().x, area.position.y - 23.0)
		"bottom":
			centre = Vector2(area.get_center().x, area.end.y + 23.0)
		"left":
			centre = Vector2(area.position.x - 23.0, area.get_center().y)
			angle = -PI / 2.0
		_:
			centre = Vector2(area.end.x + 23.0, area.get_center().y)
			angle = PI / 2.0
	draw_set_transform(centre, angle)
	draw_rect(Rect2(-tag / 2.0, tag), DARK)
	_centred(font, text, Vector2.ZERO, 11, Color.WHITE)
	draw_set_transform(Vector2.ZERO)
	# Dimensions (the top one is hidden when the rostrum is top or bottom).
	var L_text := DesignModel._trim(model.safe_length(), 3) + "m"
	var W_text := DesignModel._trim(model.safe_width(), 3) + "m"
	if model.rostrum != "top" and model.rostrum != "bottom":
		_centred(font, L_text, Vector2(area.get_center().x, area.position.y - 16.0), 12, MUTED)
	var side_x := area.position.x - 18.0 if model.rostrum != "left" else area.end.x + 18.0
	draw_set_transform(Vector2(side_x, area.get_center().y), -PI / 2.0)
	_centred(font, W_text, Vector2.ZERO, 12, MUTED)
	draw_set_transform(Vector2.ZERO)


func _draw_arrow() -> void:
	var r := _arrow_rect()
	var w: float = r.width
	var h: float = r.height
	draw_set_transform(r.centre, r.angle)
	var to := func(x: float, y: float) -> Vector2: return Vector2((x / 100.0 - 0.5) * w, (y / 28.0 - 0.5) * h)
	var col := Color("111820")
	draw_line(to.call(4, 14) + Vector2(0, 2), to.call(76, 14) + Vector2(0, 2), Color(col, 0.16), h * 7.0 / 28.0)
	draw_line(to.call(4, 14), to.call(76, 14), col, h * 7.0 / 28.0, true)
	draw_circle(to.call(4, 14), h * 3.5 / 28.0, col)
	draw_colored_polygon(PackedVector2Array([to.call(72, 4), to.call(98, 14), to.call(72, 24)]), col)
	draw_set_transform(Vector2.ZERO)


func _draw_piece_shape(p: Dictionary, color: Color, alpha: float, glow: bool) -> void:
	var c := pct_to_px(Vector2(p.x, p.y))
	var a := deg_to_rad(float(p.rotation))
	var u := Vector2(cos(a), sin(a))
	if p.type == "yellow-marker" or p.type == "red-marker":
		var rad := DesignModel.MARKER_RADIUS * _ppm
		var fill := YELLOW if p.type == "yellow-marker" else RED
		var edge := YELLOW_EDGE if p.type == "yellow-marker" else RED_EDGE
		if glow:
			draw_circle(c, rad + 4.0, Color(ACCENT, 0.3))
		draw_circle(c, rad, Color(fill, alpha))
		draw_arc(c, rad - 1.0, 0, TAU, 32, Color(edge, alpha), 2.0, true)
		return
	var half := _piece_length_px(p) / 2.0
	var s := c - u * half
	var e := c + u * half
	if glow:
		draw_line(s, e, Color(ACCENT, 0.25), 10.0, true)
	draw_line(s + Vector2(0, 1), e + Vector2(0, 1), Color(0, 0, 0, 0.18 * alpha), 4.0, true)
	draw_line(s, e, Color(color, alpha), 4.0, true)
	if p.type == "oval":
		# The hairpin: an upright oval sitting over the far end.
		var oc := e + u * 0.0
		draw_set_transform(oc, a)
		var pts := PackedVector2Array()
		for i in 33:
			var t := TAU * i / 32.0
			pts.append(Vector2(cos(t) * 7.5, sin(t) * 11.5))
		draw_colored_polygon(pts, Color(PAPER, alpha))
		draw_polyline(pts, Color(color, alpha), 2.0, true)
		draw_set_transform(Vector2.ZERO)


func _draw_piece(p: Dictionary, collision: bool, boundary: bool, pulse: float, font: Font) -> void:
	var sel := selected.has(p.instanceId)
	var color := DARK
	var alpha := 1.0
	if boundary:
		color = WARN
	if collision:
		color = ACCENT
		alpha = pulse
	if p.get("locked", false):
		alpha *= 0.78
	_draw_piece_shape(p, color, alpha, sel)
	var c := pct_to_px(Vector2(p.x, p.y))
	if sel:
		var box := _piece_box(p)
		var a := deg_to_rad(float(p.rotation))
		var u := Vector2(cos(a), sin(a))
		var half := _piece_length_px(p) / 2.0
		for end in [c - u * (half + 1.5), c + u * (half + 1.5)]:
			draw_circle(end, 6.5, Color.WHITE)
			draw_circle(end, 4.5, ACCENT)
	if collision:
		var top := c + Vector2(0, -18)
		draw_circle(top, 11.0, ACCENT)
		_centred(font, "!", top + Vector2(0, 1), 13, Color.WHITE)
	if p.get("locked", false):
		_draw_lock(c)


func _draw_lock(c: Vector2) -> void:
	draw_rect(Rect2(c + Vector2(-6, -2), Vector2(12, 9)), Color("8a6d1d"))
	draw_arc(c + Vector2(0, -2), 4.0, PI, TAU, 10, Color("8a6d1d"), 2.0, true)
	draw_circle(c + Vector2(0, 2.5), 1.4, Color.WHITE)


func _draw_length_label(p: Dictionary, font: Font) -> void:
	var w := model.safe_length() * _ppm
	var h := model.safe_width() * _ppm
	var at := pct_to_px(Vector2(p.x, p.y))
	var rot := DesignModel.normalise_rotation(float(p.rotation))
	if rot == 0.0 or rot == 180.0:
		at.y -= 0.04 * h
	elif p.x < 50.0:
		at.x -= 0.03 * w
	else:
		at.x += 0.03 * w
	_centred(font, DesignModel.format_length(float(p.length)), at, 12, DARK, true)


func _draw_measurement(a_m: Vector2, b_m: Vector2, distance: float, sel: bool, font: Font, alpha := 1.0) -> void:
	var a := m_to_px(a_m)
	var b := m_to_px(b_m)
	if a.distance_to(b) < 1.0:
		return
	var u := (b - a).normalized()
	var n := Vector2(-u.y, u.x)
	var col := Color(ACCENT, alpha)
	if sel:
		draw_line(a, b, Color(ACCENT, 0.25), 9.0, true)
	draw_line(a, b, col, 3.0, true)
	for end in [[a, -1.0], [b, 1.0]]:
		var tip: Vector2 = end[0]
		var base: Vector2 = tip - u * end[1] * 9.0
		draw_colored_polygon(PackedVector2Array([tip, base + n * 5.0, base - n * 5.0]), col)
	var label := "%.2f m" % distance
	var mid := (a + b) / 2.0
	var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	var box := Rect2(mid - Vector2(tw / 2.0 + 6.0, 10.0), Vector2(tw + 12.0, 20.0))
	if sel:
		draw_rect(box.grow(3.0), ACCENT)
	draw_rect(box, Color.WHITE)
	_centred(font, label, mid, 12, DARK)
