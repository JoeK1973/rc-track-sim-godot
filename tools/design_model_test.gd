## Checks the designer's model against hand-worked layouts: snapping,
## connectors, picking list, validation, inventory, undo and save/load.
##   godot --path . --headless -s res://tools/design_model_test.gd
extends SceneTree

const DesignModel = preload("res://scripts/designer/design_model.gd")
const HallMargins = preload("res://scripts/hall_margins.gd")
const TrackGeometry = preload("res://scripts/track_geometry.gd")
const TrackLoader = preload("res://scripts/track_loader.gd")

var failures := 0


func _init() -> void:
	_run.call_deferred()


func check(what: String, ok: bool, detail = "") -> void:
	print(("ok    " if ok else "FAIL  ") + what + ("" if ok else "   " + str(detail)))
	if not ok:
		failures += 1


func _run() -> void:
	var m := DesignModel.new()
	m.track_length = 10.0
	m.track_width = 10.0
	# A 2 m straight at the centre, horizontal: ends at x 4 and 6 m.
	var a := m.add_piece({"type": "straight", "length": 2.0}, Vector2(50, 50))
	var ea := m.endpoints(m.find(a))
	check("endpoints", ea[0].is_equal_approx(Vector2(4, 5)) and ea[1].is_equal_approx(Vector2(6, 5)), ea)
	# Drop another 2 m straight 0.2 m past the right end: it snaps end to end.
	var b := m.add_piece({"type": "straight", "length": 2.0}, Vector2(72, 50))
	var pb = m.find(b)
	check("snaps to the end", is_equal_approx(pb.x, 70.0) and is_equal_approx(pb.y, 50.0), [pb.x, pb.y])
	check("straight join", m.connector_requirements().straight_join == 1, m.connector_requirements())
	check("no overlap when touching", m.collisions().is_empty(), m.collisions())
	check("two open ends", m.disconnected_endpoints().size() == 2, m.disconnected_endpoints())
	# Turn b 90° about... set it vertical, hanging down from (6,5): centre (6,6).
	pb.rotation = 90.0
	pb.x = 60.0
	pb.y = 60.0
	m.touch()
	var req := m.connector_requirements()
	check("90° join", req.ninety_degree_join == 1 and req.straight_join == 0, req)
	check("90° only listed when the set has them", not m.picking_list([]).any(func(r) -> bool: return r.key == "ninety-degree-join")
		and m.picking_list(["ninety-degree-join"]).any(func(r) -> bool: return r.key == "ninety-degree-join"))
	pb.rotation = 45.0
	var d := Vector2(cos(deg_to_rad(45.0)), sin(deg_to_rad(45.0)))
	var c := Vector2(6, 5) + d
	pb.x = c.x * 10.0
	pb.y = c.y * 10.0
	m.touch()
	check("45° join", m.connector_requirements().forty_five == 1, m.connector_requirements())
	# Overlap: a straight across the middle of a.
	var x := m.add_piece({"type": "straight", "length": 2.0}, Vector2(45, 40))
	m.find(x).rotation = 90.0
	m.find(x).x = 45.0
	m.find(x).y = 50.0
	m.touch()
	check("crossing pieces collide", m.collisions().has(x) and m.collisions().has(a), m.collisions())
	m.undo()
	check("undo removes it", m.find(x) == null and m.pieces.size() == 2)
	m.redo()
	check("redo brings it back", m.find(x) != null)
	m.delete_pieces([x])
	# Boundary: a straight poking out of the left edge.
	var out := m.add_piece({"type": "straight", "length": 2.0}, Vector2(50, 90))
	var po = m.find(out)
	po.x = 5.0 # centre 0.5 m: start at -0.5 m
	m.touch()
	check("boundary violation", m.boundary_violations().size() == 1 and is_equal_approx(m.boundary_violations()[0].amount, 0.5), m.boundary_violations())
	# Snap to the boundary: drop near the left wall.
	m.delete_pieces([out])
	var w := m.add_piece({"type": "straight", "length": 2.0}, Vector2(12, 90))
	check("snaps to the wall", is_equal_approx(m.find(w).x, 10.0), m.find(w).x)
	check("an end on the wall needs no connection", not m.disconnected_endpoints().any(func(e) -> bool: return e.id == w and e.point.x < 0.5))
	# Yellow marker caps a straight end.
	var before := m.disconnected_endpoints().filter(func(e) -> bool: return e.id == w).size()
	var y := m.add_piece({"type": "yellow-marker", "length": 0.3}, Vector2(22, 90))
	var py = m.find(y)
	check("yellow marker snaps beyond the end", is_equal_approx(py.x, 21.5), [py.x, py.y])
	check("and connects it", m.disconnected_endpoints().filter(func(e) -> bool: return e.id == w).size() == before - 1)
	# Oval with a red marker at its round end.
	var o := m.add_piece({"type": "oval", "length": 1.0}, Vector2(50, 20))
	var r := m.add_piece({"type": "red-marker", "length": 0.3}, Vector2(56, 20))
	check("red marker snaps past the oval end", is_equal_approx(m.find(r).x, 56.5), m.find(r).x)
	check("an oval needs only its open end", m.required_endpoints(m.find(o)).size() == 1)
	# Inventory.
	var set := {"pieces": [{"type": "straight", "length": 2.0, "quantity": 2}, {"type": "oval", "length": 1.0, "quantity": 0},
		{"type": "yellow-marker", "length": 0.3}, {"type": "straight-join", "quantity": 5}]}
	var issues := m.inventory_issues(set)
	check("inventory: 3 straights, 2 in the set; red marker missing; no 45s", issues.size() == 3, issues)
	print("   ", issues)
	var rows := m.picking_list()
	print("   picking: ", rows.map(func(row) -> String: return "%s %d" % [row.label, row.quantity]))
	check("picking list", rows[0].label == "2m Straight" and rows[0].quantity == 3)
	# Group rotation keeps the joint.
	m.load_dict({"trackLength": 12, "trackWidth": 8, "placedPieces": []})
	var g1 := m.add_piece({"type": "straight", "length": 2.0}, Vector2(50, 50))
	var g2 := m.add_piece({"type": "straight", "length": 2.0}, Vector2(68, 50))
	m.rotate([g1, g2], 1, 45.0)
	var e1 := m.endpoints(m.find(g1))
	var e2 := m.endpoints(m.find(g2))
	check("group rotation keeps the joint", e1[1].distance_to(e2[0]) < 0.001, [e1, e2])
	# Save and load round trip.
	m.name = "Test"
	m.add_measurement(Vector2(1, 1), Vector2(4, 5))
	m.direction_arrow = {"x": 50.0, "y": 20.0, "rotation": 45.0}
	var data := m.to_dict()
	var n := DesignModel.new()
	n.load_dict(JSON.parse_string(JSON.stringify(data)))
	check("round trip", n.pieces.size() == 2 and n.measurements.size() == 1 and is_equal_approx(n.measurements[0].distance, 5.0)
		and n.direction_arrow.rotation == 45.0 and n.track_length == 12.0 and n.name == "Test")
	# Margins: kept only once set, and what the hall makes of them.
	check("no margins until set", not data.has("hallMargins") and n.hall_margins == null)
	m.hall_margins = HallMargins.none()
	m.rostrum = "left"
	m.set_margin("top", 1.0, true)
	m.set_margin("right", 2.0, true)
	n.load_dict(JSON.parse_string(JSON.stringify(m.to_dict())))
	check("margins round trip", n.hall_margins == m.hall_margins, n.hall_margins)
	var loaded: Dictionary = TrackLoader.normalise(JSON.parse_string(JSON.stringify(m.to_dict())))
	var real := HallMargins.effective(loaded.hallMargins, "left")
	check("a 0 m rostrum side still fits the rostrum", real.left.gap == HallMargins.ROSTRUM_ROOM and real.bottom.gap == 0.0, real)
	check("tables only where they fit", real.right.pitTables and not real.top.pitTables and not real.left.pitTables, real)
	for side in HallMargins.SIDES:
		for size in [Vector2(12, 8), Vector2(3, 2), Vector2(1, 1), Vector2(50, 10)]:
			var stand: Dictionary = TrackGeometry.rostrum_placement(side, size.x, size.y, HallMargins.none())
			var front := Vector2(stand.x, stand.y) + Vector2(cos(stand.facing), sin(stand.facing)) * 0.665
			check("rostrum at the %s of %s is off the track" % [side, size], not Rect2(Vector2.ZERO, size).has_point(front), front)
	var tight := TrackGeometry.build_track([], 12.0, 8.0, null, HallMargins.none(), "left")
	check("the fence is the wall where there's no gap", TrackGeometry.clearance_at(6.0, 0.1, tight.segments, tight.circles) < 0.101)
	check("format_length", DesignModel.format_length(0.3) == "30cm" and DesignModel.format_length(2.5) == "2.5m" and DesignModel.format_length(1.0) == "1m",
		[DesignModel.format_length(0.3), DesignModel.format_length(2.5), DesignModel.format_length(1.0)])
	print("%d failure%s" % [failures, "" if failures == 1 else "s"])
	quit(1 if failures > 0 else 0)
