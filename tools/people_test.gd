## godot --headless --path . --script res://tools/people_test.gd
extends SceneTree
const People = preload("res://scripts/people.gd")
const OutdoorTrack = preload("res://scripts/outdoor_track.gd")
## Marshals at each outdoor track, and which sit (from 1).
const MARSHALS := {"adur": [10, []], "stafford": [7, []], "eastbourne": [10, []], "ulster": [5, []], "bedworth": [10, []], "carlisle": [6, []], "craigavon": [6, []], "brookland": [6, []], "aldershot": [10, [7, 8, 9, 10]], "mendip": [10, [10]], "wlrc": [9, [9]], "ashby": [10, []], "cmcc": [10, []], "crystal_palace": [10, []], "cotswold": [10, [4, 5, 6, 8]],
	"snetterton": [10, [1, 2]], "tibshelf": [8, [4, 5]]}
var fails := 0

func check(what: String, ok: bool) -> void:
	if not ok:
		fails += 1
	print("%s  %s" % ["ok  " if ok else "FAIL", what])

func _init() -> void:
	for count in range(1, 12):
		for mine in [null, 0.0, 1.1, -2.6, 2.6]:
			var at := People.places(count, mine, 2.6)
			var everyone := at.duplicate()
			if mine != null:
				everyone.append(mine)
			everyone.sort()
			var gap := INF
			for i in range(1, everyone.size()):
				gap = minf(gap, everyone[i] - everyone[i - 1])
			check("%d drivers, you at %s" % [count, mine], at.size() == count and everyone[0] >= -2.61 and everyone[-1] <= 2.61 and gap > (0.5 if count < 8 else 0.28))
	check("nobody else", People.places(0, 0.0, 2.6).is_empty())
	check("a tiny rostrum", People.places(5, 0.0, 0.1).size() == 5)
	# In the order of the room's cars, with the website's places.
	check("as in a room", absf(People.places(2, 0.0, 2.6)[0] + 0.715) < 1e-6 and absf(People.places(2, 0.0, 2.6)[1] - 0.715) < 1e-6)
	var people := People.new()
	root.add_child(people)
	people.setup({"x": -1.3, "y": 6.0, "facing": 0.0, "span": 6.0}, 1.0, false, [{"x": 5.0, "y": 13.0, "height": 0.0, "facing": -PI / 2}])
	var cars := []
	for i in 5:
		cars.append({"key": "ai%d" % i, "livery": ["venom", "custom:x", "silver"][i % 3], "at": Vector3(8, 0, i * 3)})
	var all := cars.map(func(c) -> Vector3: return c.at)
	people.update(0.016, cars, 0.0, 2.6, all, {})
	check("five drivers and a marshal", people.drivers.size() == 5 and people.marshals.size() == 1)
	var p = people.drivers["ai0"]
	var nose: Vector3 = p.head.global_transform.basis.x
	var to: Vector3 = (cars[0].at - p.head.global_position).normalized()
	check("looking at their car (%.2f)" % nose.dot(to), nose.dot(to) > 0.97)
	people.update(0.016, cars.slice(0, 2), 0.0, 2.6, all, {"x": 5.0, "y": 13.0})
	check("two left", people.drivers.size() == 2)
	check("the marshal you watch from is out of the way", not people.marshals[0].node.visible)
	people.update(0.016, [], null, 2.6, [], {})
	check("none left", people.drivers.is_empty() and people.marshals[0].node.visible)
	var sat := People.new()
	root.add_child(sat)
	sat.setup({}, 0.0, true, [{"x": 1.0, "y": 1.0, "height": 0.5, "facing": 0.0, "seated": true}, {"x": 3.0, "y": 1.0, "height": 0.5, "facing": 0.0}])
	check("one sits, on a chair", absf(sat.marshals[1].node.position.y - 0.5) < 1e-6 and sat.marshals[0].node.position.y < 0.12 and sat.get_child_count() == 3)
	for name: String in MARSHALS:
		var t = OutdoorTrack.open("res://tracks/%s/track.json" % name)
		var spots := People.outdoor_spots(t.dir, t.lane_field(), t.terrain)
		var sitting := []
		var off := INF
		var clear := INF
		for i in spots.size():
			var at := Vector2(spots[i].x, spots[i].y)
			if spots[i].seated:
				sitting.append(i + 1)
			for a in 16: # (nobody on the racing surface)
				var q := at + Vector2.from_angle(TAU * a / 16) * 0.3
				# (West London's islands are tarmac too, painted green: the field knows)
				if t.terrain._code(q.x, q.y) != 0 and t.terrain._code(at.x, at.y) != 0 and t.lane_field().at(q.x, q.y) > 0.0:
					off = 0.0
			for c in t.meta.colliders:
				clear = minf(clear, Geometry2D.get_closest_point_to_segment(at, Vector2(c[0], c[1]), Vector2(c[2], c[3])).distance_to(at) - c[4])
		check("%s: %d marshals, %s sitting, off the track and out of the fences (%.2f m)" % [name, spots.size(), sitting, clear],
			spots.size() == MARSHALS[name][0] and sitting == MARSHALS[name][1] and off > 0.0 and clear > 0.2)
	print("%d failed" % fails)
	quit(1 if fails else 0)
