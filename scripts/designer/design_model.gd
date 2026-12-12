## A track design and everything the website's designer works out from it
## (port of rc-track-sim components/TrackDesigner.tsx): piece endpoints,
## snapping, connections and the connectors they need, the picking list,
## overlaps, disconnected ends, boundary and inventory checks, editing
## (rotate, length, duplicate, lock, delete) and undo/redo.
## Pieces are stored exactly as the website stores them (placedPieces):
## {instanceId, id, type, length, x, y, rotation, locked?} with x and y in
## percent of the track area and rotation in degrees.
extends RefCounted

signal changed

const HallMargins = preload("res://scripts/hall_margins.gd")

const MARKER_DIAMETER := 0.3
const MARKER_RADIUS := MARKER_DIAMETER / 2.0
const CONNECTION_TOLERANCE := 0.35
const SNAP_DISTANCE := 0.35
const COLLISION_WIDTH := 0.2
const TRACK_HALF_WIDTH := 0.1
const PIECE_TYPES := ["straight", "oval", "yellow-marker", "red-marker"]
const CONNECTOR_TYPES := ["forty-five", "ninety-degree-join", "t-piece", "straight-join"]

var name := ""
var track_length := 12.0
var track_width := 8.0
var rostrum := "bottom"
## The gaps between the track and the hall's walls (see HallMargins), or null
## for a track that has never had any set.
var hall_margins = null
var direction_arrow = null # {x, y, rotation} or null
var pieces: Array = []
var measurements: Array = [] # {start: Vector2 m, end: Vector2 m, distance}
var track_set_id := ""
var local_id := "" # file name on this computer once saved
var website_id := "" # when opened from the website

var undo_stack: Array = []
var redo_stack: Array = []

var _cache := {}


# --- Basics ------------------------------------------------------------------------------

func safe_length() -> float:
	return clampf(track_length if is_finite(track_length) else 1.0, 1.0, 50.0)


func safe_width() -> float:
	return clampf(track_width if is_finite(track_width) else 1.0, 1.0, 50.0)


static func normalise_rotation(r: float) -> float:
	return fposmod(r, 360.0)


static func is_marker(type: String) -> bool:
	return type == "yellow-marker" or type == "red-marker"


static func format_length(metres: float) -> String:
	if metres < 1.0:
		var cm := roundf(metres * 1000.0) / 10.0
		return _trim(cm, 1) + "cm"
	return _trim(metres, 3) + "m"


static func _trim(v: float, decimals: int) -> String:
	var s := String.num(v, decimals)
	if s.contains("."):
		s = s.rstrip("0").rstrip(".")
	return s


static func new_instance_id(prefix := "") -> String:
	var rnd := ""
	for i in 6:
		rnd += "abcdefghijklmnopqrstuvwxyz0123456789"[randi() % 36]
	return "%s%d-%s" % [prefix + "-" if prefix != "" else "", int(Time.get_unix_time_from_system() * 1000.0), rnd]


## Call after any change to pieces, measurements or settings.
func touch() -> void:
	_cache.clear()
	changed.emit()


func centre(p: Dictionary) -> Vector2:
	return Vector2(p.x / 100.0 * safe_length(), p.y / 100.0 * safe_width())


func to_percent(m: Vector2) -> Vector2:
	return Vector2(m.x / safe_length() * 100.0, m.y / safe_width() * 100.0)


func find(instance_id: String):
	for p in pieces:
		if p.instanceId == instance_id:
			return p
	return null


# --- Geometry ----------------------------------------------------------------------------

## [start, end] in metres; a marker's centre twice.
func endpoints(p: Dictionary) -> Array:
	var c := centre(p)
	if is_marker(p.type):
		return [c, c]
	var a := deg_to_rad(float(p.rotation))
	var half := float(p.length) / 2.0
	var d := Vector2(cos(a), sin(a)) * half
	return [c - d, c + d]


## The ends that must connect: both ends of a straight, the open end of an oval.
func required_endpoints(p: Dictionary) -> Array:
	if is_marker(p.type):
		return []
	var e := endpoints(p)
	return e if p.type == "straight" else [e[0]]


## Groups of connected ends: [{endpoints: [{id, piece, point}], point}] with 2+ pieces.
func connection_nodes(list: Array = pieces) -> Array:
	var nodes: Array = []
	for p in list:
		for e in required_endpoints(p):
			var ce := {"id": p.instanceId, "piece": p, "point": e}
			var found = null
			for n in nodes:
				for other in n.endpoints:
					if other.id != ce.id and other.point.distance_to(e) <= CONNECTION_TOLERANCE:
						found = n
						break
				if found != null:
					break
			if found == null:
				nodes.append({"endpoints": [ce], "point": e})
				continue
			found.endpoints.append(ce)
			var total := Vector2.ZERO
			for item in found.endpoints:
				total += item.point
			found.point = total / found.endpoints.size()
	return nodes.filter(func(n) -> bool:
		var ids := {}
		for item in n.endpoints:
			ids[item.id] = true
		return ids.size() >= 2)


## {t_piece, forty_five, straight_join, ninety_degree_join}
func connector_requirements(list: Array = pieces) -> Dictionary:
	var req := {"t_piece": 0, "forty_five": 0, "straight_join": 0, "ninety_degree_join": 0}
	for n in connection_nodes(list):
		var unique := {}
		for item in n.endpoints:
			unique[item.id] = item
		var items: Array = unique.values()
		if items.size() == 3:
			req.t_piece += 1
			continue
		if items.size() != 2:
			continue
		var d1: Vector2 = (centre(items[0].piece) - items[0].point).normalized()
		var d2: Vector2 = (centre(items[1].piece) - items[1].point).normalized()
		var angle := 0.0
		if d1 != Vector2.ZERO and d2 != Vector2.ZERO:
			angle = rad_to_deg(acos(clampf(d1.dot(d2), -1.0, 1.0)))
		if absf(angle - 180.0) <= 10.0:
			req.straight_join += 1
		elif absf(angle - 135.0) <= 10.0:
			req.forty_five += 1
		elif absf(angle - 90.0) <= 10.0:
			req.ninety_degree_join += 1
	return req


## [{key, label, quantity, section}] in the website's order.
## connector_types: the connector types the track set has.
func picking_list(connector_types: Array = []) -> Array:
	var straights := {}
	var ovals := {}
	var yellow := 0
	var red := 0
	for p in pieces:
		var l := float(p.length)
		match p.type:
			"straight":
				if is_finite(l) and l > 0.0:
					straights[l] = straights.get(l, 0) + 1
			"oval":
				if is_finite(l) and l > 0.0:
					ovals[l] = ovals.get(l, 0) + 1
			"yellow-marker":
				yellow += 1
			"red-marker":
				red += 1
	var req := connector_requirements()
	var rows: Array = []
	var desc := func(a, b) -> bool: return a > b
	var keys := straights.keys()
	keys.sort_custom(desc)
	for l in keys:
		rows.append({"key": "straight-%s" % l, "label": format_length(l) + " Straight", "quantity": straights[l], "section": "Track Pieces"})
	keys = ovals.keys()
	keys.sort_custom(desc)
	for l in keys:
		rows.append({"key": "oval-%s" % l, "label": format_length(l) + " (W)", "quantity": ovals[l], "section": "Track Pieces"})
	if yellow > 0:
		rows.append({"key": "yellow-marker", "label": "Yellow Marker", "quantity": yellow, "section": "Markers"})
	if red > 0:
		rows.append({"key": "red-marker", "label": "Red Marker", "quantity": red, "section": "Markers"})
	if req.t_piece > 0:
		rows.append({"key": "t-piece", "label": "T-Piece", "quantity": req.t_piece, "section": "Connectors"})
	if req.forty_five > 0:
		rows.append({"key": "forty-five", "label": "45°", "quantity": req.forty_five, "section": "Connectors"})
	if req.ninety_degree_join > 0 and connector_types.has("ninety-degree-join"):
		rows.append({"key": "ninety-degree-join", "label": "90° Join", "quantity": req.ninety_degree_join, "section": "Connectors"})
	if req.straight_join > 0:
		rows.append({"key": "straight-join", "label": "Straight Join", "quantity": req.straight_join, "section": "Connectors"})
	return rows


static func _orientation(a: Vector2, b: Vector2, c: Vector2) -> int:
	var v := (b.y - a.y) * (c.x - b.x) - (b.x - a.x) * (c.y - b.y)
	if absf(v) < 0.000001:
		return 0
	return 1 if v > 0.0 else 2


static func _on_segment(a: Vector2, b: Vector2, c: Vector2) -> bool:
	return b.x <= maxf(a.x, c.x) and b.x >= minf(a.x, c.x) and b.y <= maxf(a.y, c.y) and b.y >= minf(a.y, c.y)


static func segments_intersect(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> bool:
	var o1 := _orientation(a, b, c)
	var o2 := _orientation(a, b, d)
	var o3 := _orientation(c, d, a)
	var o4 := _orientation(c, d, b)
	if o1 != o2 and o3 != o4:
		return true
	return (o1 == 0 and _on_segment(a, c, b)) or (o2 == 0 and _on_segment(a, d, b)) \
		or (o3 == 0 and _on_segment(c, a, d)) or (o4 == 0 and _on_segment(c, b, d))


static func nearest_on_segment(p: Vector2, a: Vector2, b: Vector2) -> Vector2:
	var d := b - a
	if d == Vector2.ZERO:
		return a
	var t := clampf((p - a).dot(d) / d.length_squared(), 0.0, 1.0)
	return a + d * t


static func segment_distance(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> float:
	if segments_intersect(a, b, c, d):
		return 0.0
	return minf(minf(a.distance_to(nearest_on_segment(a, c, d)), b.distance_to(nearest_on_segment(b, c, d))),
		minf(c.distance_to(nearest_on_segment(c, a, b)), d.distance_to(nearest_on_segment(d, a, b))))


func pieces_collide(p: Dictionary, q: Dictionary) -> bool:
	if is_marker(p.type) or is_marker(q.type):
		return false
	var a := endpoints(p)
	var b := endpoints(q)
	if segment_distance(a[0], a[1], b[0], b[1]) > COLLISION_WIDTH:
		return false
	for x in a:
		for y in b:
			if x.distance_to(y) <= 0.02:
				return false # touching at an end is a connection
	return true


## instanceIds of overlapping pieces.
func collisions() -> Array:
	if _cache.has("collisions"):
		return _cache.collisions
	var hit := {}
	for i in pieces.size():
		for j in range(i + 1, pieces.size()):
			if pieces_collide(pieces[i], pieces[j]):
				hit[pieces[i].instanceId] = true
				hit[pieces[j].instanceId] = true
	_cache.collisions = hit.keys()
	return _cache.collisions


## [{id, point}] for track ends that connect to nothing.
func disconnected_endpoints() -> Array:
	if _cache.has("disconnected"):
		return _cache.disconnected
	var L := safe_length()
	var W := safe_width()
	var required: Array = []
	for p in pieces:
		for e in required_endpoints(p):
			required.append({"id": p.instanceId, "point": e, "piece": p})
	var out: Array = []
	for r in required:
		var e: Vector2 = r.point
		if e.x <= CONNECTION_TOLERANCE or e.x >= L - CONNECTION_TOLERANCE or e.y <= CONNECTION_TOLERANCE or e.y >= W - CONNECTION_TOLERANCE:
			continue
		var connected := false
		for o in required:
			if o.id != r.id and e.distance_to(o.point) <= CONNECTION_TOLERANCE:
				connected = true
				break
		if connected or _yellow_marker_at(r.piece, e):
			continue
		out.append({"id": r.id, "point": e})
	_cache.disconnected = out
	return out


func _yellow_marker_at(p: Dictionary, e: Vector2) -> bool:
	if p.type != "straight":
		return false
	var a := deg_to_rad(float(p.rotation))
	var d := Vector2(cos(a), sin(a)) * MARKER_RADIUS
	for m in pieces:
		if m.type != "yellow-marker":
			continue
		var c := centre(m)
		if c.distance_to(e - d) <= CONNECTION_TOLERANCE or c.distance_to(e + d) <= CONNECTION_TOLERANCE:
			return true
	return false


## [{id, amount}] for pieces sticking out of the track area.
func boundary_violations() -> Array:
	if _cache.has("boundary"):
		return _cache.boundary
	var L := safe_length()
	var W := safe_width()
	var out: Array = []
	for p in pieces:
		var amount := 0.0
		if is_marker(p.type):
			var c := centre(p)
			amount = maxf(maxf(-(c.x - MARKER_RADIUS), c.x + MARKER_RADIUS - L), maxf(-(c.y - MARKER_RADIUS), c.y + MARKER_RADIUS - W))
			amount = maxf(amount, 0.0)
		else:
			var e := endpoints(p)
			var d: Vector2 = e[1] - e[0]
			if d.length() == 0.0:
				continue
			var perp := Vector2(-d.y, d.x) / d.length() * TRACK_HALF_WIDTH
			for corner in [e[0] + perp, e[0] - perp, e[1] + perp, e[1] - perp]:
				amount = maxf(amount, maxf(maxf(-corner.x, corner.x - L), maxf(-corner.y, corner.y - W)))
		if amount > 0.000001:
			out.append({"id": p.instanceId, "amount": amount})
	_cache.boundary = out
	return out


# --- Track set inventory -----------------------------------------------------------------

static func _inventory_key(type: String, length) -> String:
	if is_marker(type) or type in CONNECTOR_TYPES:
		return type
	return "%s-%s" % [type, roundf(float(length) * 1000.0) / 1000.0]


## Messages for pieces and connectors the track set doesn't have enough of.
func inventory_issues(track_set) -> Array:
	if not (track_set is Dictionary):
		return []
	var available := {}
	for p in track_set.get("pieces", []):
		var key := _inventory_key(str(p.get("type", "")), p.get("length", 0))
		var q = p.get("quantity")
		var qty := 1.0 if q == null else float(q)
		if qty == 0.0:
			available[key] = INF
		elif is_finite(qty) and qty > 0.0 and available.get(key, 0.0) != INF:
			available[key] = available.get(key, 0.0) + floorf(qty)
	var used := {}
	var used_order: Array = []
	for p in pieces:
		var key := _inventory_key(p.type, p.length)
		if not used.has(key):
			used_order.append(key)
		used[key] = used.get(key, 0) + 1
	var issues: Array = []
	for key in used_order:
		var n: int = used[key]
		var have: float = available.get(key, 0.0)
		if have >= n:
			continue
		var sep: int = key.find("-") if not (is_marker(key)) else -1
		var type: String = key if sep == -1 else key.substr(0, sep)
		var label := "Yellow Marker" if type == "yellow-marker" else "Red Marker" if type == "red-marker" \
			else "%s %s" % [format_length(float(key.substr(sep + 1))), "Straight" if type == "straight" else "Oval end"]
		issues.append("%s: uses %d, but your track set has %s" % [label, n, "none" if have == 0.0 else str(int(have))])
	var req := connector_requirements()
	for c in [["t-piece", req.t_piece, "T-Piece"], ["forty-five", req.forty_five, "45° Join"],
			["ninety-degree-join", req.ninety_degree_join, "90° Join"], ["straight-join", req.straight_join, "Straight Join"]]:
		if c[1] <= 0:
			continue
		var have: float = available.get(c[0], 0.0)
		if have >= c[1]:
			continue
		issues.append("%s: requires %d, but your track set inventory has %s" % [c[2], c[1], "none" if have == 0.0 else str(int(have))])
	return issues


# --- Snapping ----------------------------------------------------------------------------

func _snap_yellow(p: Dictionary, others: Array) -> Dictionary:
	var c := centre(p)
	var best = null
	for o in others:
		if o.type != "straight":
			continue
		var e := endpoints(o)
		var a := deg_to_rad(float(o.rotation))
		var d := Vector2(cos(a), sin(a)) * MARKER_RADIUS
		for cand in [[e[0], e[0] - d], [e[1], e[1] + d]]:
			var dist: float = c.distance_to(cand[1])
			if dist <= SNAP_DISTANCE and (best == null or dist < best.distance):
				best = {"distance": dist, "at": cand[1], "target": cand[0]}
	if best == null:
		return {"x": p.x, "y": p.y, "target": null}
	var pc := to_percent(best.at)
	return {"x": pc.x, "y": pc.y, "target": best.target}


func _snap_red(p: Dictionary, others: Array) -> Dictionary:
	var c := centre(p)
	var best = null
	for o in others:
		if o.type != "oval":
			continue
		var end: Vector2 = endpoints(o)[1]
		var a := deg_to_rad(float(o.rotation))
		var at := end + Vector2(cos(a), sin(a)) * MARKER_RADIUS
		var dist := c.distance_to(at)
		if dist <= SNAP_DISTANCE and (best == null or dist < best.distance):
			best = {"distance": dist, "at": at, "target": end}
	if best == null:
		return {"x": p.x, "y": p.y, "target": null}
	var pc := to_percent(best.at)
	return {"x": pc.x, "y": pc.y, "target": best.target}


func _snap_boundary(p: Dictionary) -> Dictionary:
	var L := safe_length()
	var W := safe_width()
	var c := centre(p)
	if is_marker(p.type):
		var options := [
			[absf(c.y - MARKER_RADIUS), Vector2(c.x, MARKER_RADIUS), Vector2(c.x, 0.0)],
			[absf(W - c.y - MARKER_RADIUS), Vector2(c.x, W - MARKER_RADIUS), Vector2(c.x, W)],
			[absf(c.x - MARKER_RADIUS), Vector2(MARKER_RADIUS, c.y), Vector2(0.0, c.y)],
			[absf(L - c.x - MARKER_RADIUS), Vector2(L - MARKER_RADIUS, c.y), Vector2(L, c.y)],
		]
		var best = null
		for o in options:
			if o[0] <= SNAP_DISTANCE and (best == null or o[0] < best[0]):
				best = o
		if best == null:
			return {"x": p.x, "y": p.y, "target": null}
		var pc := to_percent(best[1])
		return {"x": pc.x, "y": pc.y, "target": best[2]}
	var closest = null
	for e in endpoints(p):
		for o in [[absf(e.y), Vector2(e.x, 0.0)], [absf(W - e.y), Vector2(e.x, W)],
				[absf(e.x), Vector2(0.0, e.y)], [absf(L - e.x), Vector2(L, e.y)]]:
			if o[0] <= SNAP_DISTANCE and (closest == null or o[0] < closest.distance):
				closest = {"distance": o[0], "endpoint": e, "target": o[1]}
	if closest == null:
		return {"x": p.x, "y": p.y, "target": null}
	var pc := to_percent(c + closest.target - closest.endpoint)
	return {"x": pc.x, "y": pc.y, "target": closest.target}


## Where a piece at p's position snaps to among `others` ({x, y} in percent).
func snap_position(p: Dictionary, others: Array) -> Vector2:
	if p.type == "yellow-marker":
		var s := _snap_yellow(p, others)
		if s.target != null:
			return Vector2(s.x, s.y)
		var b := _snap_boundary(p)
		return Vector2(b.x, b.y)
	if p.type == "red-marker":
		var s := _snap_red(p, others)
		return Vector2(s.x, s.y)
	var b := _snap_boundary(p)
	if b.target != null:
		return Vector2(b.x, b.y)
	var mine := endpoints(p)
	var closest = null
	for o in others:
		var theirs := endpoints(o)
		for m in mine:
			for t in theirs:
				var dist: float = m.distance_to(t)
				if dist <= SNAP_DISTANCE and (closest == null or dist < closest.distance):
					closest = {"distance": dist, "moving": m, "target": t}
	if closest == null:
		return Vector2(p.x, p.y)
	return to_percent(centre(p) + closest.target - closest.moving)


## The point a piece is snapping to (metres), for the snap indicator, or null.
func snap_target(p: Dictionary, others: Array):
	if p.type == "yellow-marker":
		return _snap_yellow(p, others).target
	if p.type == "red-marker":
		return _snap_red(p, others).target
	var mine := endpoints(p)
	var closest = null
	for o in others:
		for t in endpoints(o):
			for m in mine:
				var dist: float = m.distance_to(t)
				if dist <= SNAP_DISTANCE and (closest == null or dist < closest.distance):
					closest = {"distance": dist, "target": t}
	if closest != null:
		return closest.target
	return _snap_boundary(p).target


# --- Editing (each records an undo step) -------------------------------------------------

func snapshot() -> Dictionary:
	return {"pieces": pieces.duplicate(true), "measurements": measurements.duplicate(true)}


func record_history(state = null) -> void:
	undo_stack.append(state if state != null else snapshot())
	if undo_stack.size() > 200:
		undo_stack.pop_front()
	redo_stack.clear()


func undo() -> bool:
	if undo_stack.is_empty():
		return false
	redo_stack.append(snapshot())
	_restore(undo_stack.pop_back())
	return true


func redo() -> bool:
	if redo_stack.is_empty():
		return false
	undo_stack.append(snapshot())
	_restore(redo_stack.pop_back())
	return true


func _restore(s: Dictionary) -> void:
	pieces = s.pieces.duplicate(true)
	measurements = s.measurements.duplicate(true)
	touch()


## Adds a piece from the palette at a point (percent), snapped. Returns its id.
func add_piece(source: Dictionary, at: Vector2) -> String:
	var p := {"id": str(source.get("id", "")), "type": str(source.type), "length": float(source.get("length", 0.0)),
		"instanceId": new_instance_id(), "x": at.x, "y": at.y, "rotation": 0.0}
	var s := snap_position(p, pieces)
	p.x = s.x
	p.y = s.y
	record_history()
	pieces.append(p)
	touch()
	return p.instanceId


func rotate(ids: Array, direction: int, step: float) -> void:
	var sel := pieces.filter(func(p) -> bool: return ids.has(p.instanceId) and not p.get("locked", false))
	if sel.is_empty():
		return
	record_history()
	if sel.size() == 1:
		sel[0].rotation = normalise_rotation(float(sel[0].rotation) + direction * step)
		touch()
		return
	# Rotate the group about its centre, in metres (the area isn't square).
	var mid := Vector2.ZERO
	for p in sel:
		mid += centre(p)
	mid /= sel.size()
	var a := deg_to_rad(direction * step)
	for p in sel:
		var r := mid + (centre(p) - mid).rotated(a)
		var pc := to_percent(r)
		p.x = pc.x
		p.y = pc.y
		p.rotation = normalise_rotation(float(p.rotation) + direction * step)
	touch()


func set_rotation(id: String, rotation: float) -> void:
	var p = find(id)
	if p == null or p.get("locked", false):
		return
	var next := normalise_rotation(rotation)
	if absf(float(p.rotation) - next) < 0.000001:
		return
	record_history()
	p.rotation = next
	touch()


## Lengths the track set has for this piece's type (ascending).
static func available_lengths(p, track_set) -> Array:
	if p == null or not (track_set is Dictionary):
		return []
	var seen := {}
	for q in track_set.get("pieces", []):
		if str(q.get("type", "")) == p.type:
			var l := float(q.get("length", 0.0))
			if is_finite(l) and l > 0.0:
				seen[l] = true
	var out := seen.keys()
	out.sort()
	return out


func change_length(id: String, direction: int, lengths: Array) -> void:
	var p = find(id)
	if p == null or p.get("locked", false) or is_marker(p.type) or lengths.is_empty():
		return
	var i := -1
	for k in lengths.size():
		if absf(lengths[k] - float(p.length)) < 0.000001:
			i = k
	var next := clampi(maxi(i, 0) + direction, 0, lengths.size() - 1)
	record_history()
	p.length = lengths[next]
	touch()


## Returns the new pieces' ids.
func duplicate_pieces(ids: Array) -> Array:
	var sel := pieces.filter(func(p) -> bool: return ids.has(p.instanceId) and not p.get("locked", false))
	if sel.is_empty():
		return []
	record_history() # (the website forgets this one)
	var out: Array = []
	for p in sel:
		var q: Dictionary = p.duplicate(true)
		q.instanceId = new_instance_id(p.type)
		q.x = clampf(p.x + 2.0 / safe_length() * 100.0, 0.0, 100.0)
		q.y = clampf(p.y + 2.0 / safe_width() * 100.0, 0.0, 100.0)
		pieces.append(q)
		out.append(q.instanceId)
	touch()
	return out


func toggle_lock(ids: Array) -> void:
	var sel := pieces.filter(func(p) -> bool: return ids.has(p.instanceId))
	if sel.is_empty():
		return
	var unlock := sel.all(func(p) -> bool: return p.get("locked", false))
	record_history()
	for p in sel:
		p.locked = not unlock
	touch()


func delete_pieces(ids: Array) -> bool:
	var gone := pieces.filter(func(p) -> bool: return ids.has(p.instanceId) and not p.get("locked", false))
	if gone.is_empty():
		return false
	record_history()
	pieces = pieces.filter(func(p) -> bool: return not gone.has(p))
	touch()
	return true


## Moves the pieces in `ids` so the anchor piece sits at `at` (percent), then
## snaps the group by the anchor against the other pieces (as the website does).
func move_group(anchor_id: String, ids: Array, at: Vector2) -> void:
	var anchor = find(anchor_id)
	if anchor == null:
		return
	var delta := at - Vector2(anchor.x, anchor.y)
	for p in pieces:
		if ids.has(p.instanceId):
			p.x = clampf(p.x + delta.x, 0.0, 100.0)
			p.y = clampf(p.y + delta.y, 0.0, 100.0)
	var others := pieces.filter(func(p) -> bool: return not ids.has(p.instanceId))
	var s := snap_position(anchor, others)
	var snap_delta := s - Vector2(anchor.x, anchor.y)
	for p in pieces:
		if ids.has(p.instanceId):
			p.x = clampf(p.x + snap_delta.x, 0.0, 100.0)
			p.y = clampf(p.y + snap_delta.y, 0.0, 100.0)
	touch()


func add_measurement(a: Vector2, b: Vector2) -> void:
	record_history()
	measurements.append({"start": a, "end": b, "distance": a.distance_to(b)})
	touch()


func delete_measurement(i: int) -> void:
	if i < 0 or i >= measurements.size():
		return
	record_history()
	measurements.remove_at(i)
	touch()


## Sets a side's gap (metres, 0 for none) and whether it has pit tables.
func set_margin(side: String, gap: float, pit_tables: bool) -> void:
	if hall_margins == null:
		hall_margins = HallMargins.standard(rostrum)
	hall_margins[side] = {"gap": clampf(gap, 0.0, HallMargins.MAX_GAP), "pitTables": pit_tables}
	touch()


# --- Saving ------------------------------------------------------------------------------

## The website's trackDesigns shape (also what the drive and track files read).
func to_dict() -> Dictionary:
	var ms: Array = []
	for m in measurements:
		ms.append({"start": {"x": m.start.x, "y": m.start.y}, "end": {"x": m.end.x, "y": m.end.y}, "distance": m.distance})
	var out := {
		"name": name.strip_edges(),
		"trackLength": safe_length(),
		"trackWidth": safe_width(),
		"rostrum": rostrum,
		"trackSetId": track_set_id,
		"placedPieces": pieces.duplicate(true),
		"measurements": ms,
		"directionArrow": direction_arrow.duplicate() if direction_arrow is Dictionary else null,
	}
	if hall_margins != null:
		out["hallMargins"] = hall_margins.duplicate(true)
	if website_id != "":
		out["copiedFrom"] = website_id
	return out


## Loads the website's shape (placedPieces or pieces). Clears history.
func load_dict(d: Dictionary) -> void:
	name = str(d.get("name", "")) if d.get("name") != null else ""
	track_length = float(d.get("trackLength", 12.0)) if d.get("trackLength") != null else 12.0
	track_width = float(d.get("trackWidth", 8.0)) if d.get("trackWidth") != null else 8.0
	rostrum = str(d.get("rostrum", "bottom"))
	if rostrum not in ["top", "bottom", "left", "right"]:
		rostrum = "bottom"
	hall_margins = HallMargins.normalise(d.get("hallMargins"))
	track_set_id = str(d.get("trackSetId", "")) if d.get("trackSetId") != null else ""
	var arrow = d.get("directionArrow")
	direction_arrow = null
	if arrow is Dictionary and is_finite(float(arrow.get("x", NAN))) and is_finite(float(arrow.get("y", NAN))):
		direction_arrow = {"x": float(arrow.x), "y": float(arrow.y), "rotation": float(arrow.get("rotation", 0.0))}
	pieces = []
	var source = d.get("placedPieces", d.get("pieces", []))
	for p in (source if source is Array else []):
		if not (p is Dictionary) or str(p.get("type", "")) not in PIECE_TYPES:
			continue
		var q := {"id": str(p.get("id", "")), "type": str(p.type), "length": float(p.get("length", 0.0)),
			"x": float(p.get("x", 50.0)), "y": float(p.get("y", 50.0)), "rotation": float(p.get("rotation", 0.0)),
			"instanceId": str(p.get("instanceId", "")) if str(p.get("instanceId", "")) != "" else new_instance_id()}
		if p.get("locked", false) == true:
			q.locked = true
		pieces.append(q)
	measurements = []
	var ms = d.get("measurements", [])
	for m in (ms if ms is Array else []):
		if not (m is Dictionary) or not (m.get("start") is Dictionary) or not (m.get("end") is Dictionary):
			continue
		var a := Vector2(float(m.start.get("x", NAN)), float(m.start.get("y", NAN)))
		var b := Vector2(float(m.end.get("x", NAN)), float(m.end.get("y", NAN)))
		var dist := float(m.get("distance", NAN))
		if a.is_finite() and b.is_finite() and is_finite(dist):
			measurements.append({"start": a, "end": b, "distance": dist})
	undo_stack.clear()
	redo_stack.clear()
	touch()
