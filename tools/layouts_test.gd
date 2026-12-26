## Checks the outdoor track layouts: the maps they're made from, their
## barriers for the cars and the racing line, the editor, and saving them
## (with a pretend account: nothing goes online).
##   godot --path . --headless --script res://tools/layouts_test.gd
extends SceneTree

const OutdoorLayout = preload("res://scripts/outdoor_layout.gd")
const OutdoorTrack = preload("res://scripts/outdoor_track.gd")
const TrackLoader = preload("res://scripts/track_loader.gd")
const LayoutStore = preload("res://scripts/layout_store.gd")
const StartSpots = preload("res://scripts/start_spots.gd")
const LayoutEditor = preload("res://scripts/layout_editor.gd")
const SinglePlayerPage = preload("res://scripts/single_player_page.gd")
const LayoutsPage = preload("res://scripts/layouts_page.gd")
const PublicLayoutsPage = preload("res://scripts/public_layouts_page.gd")
const FirebaseClient = preload("res://scripts/firebase_client.gd")
const Ghost = preload("res://scripts/ghost.gd")
const Ai = preload("res://scripts/ai_driver.gd")

var failures := 0
var made: Array = [] # ids to clear away


## A signed-in account whose writes are only counted.
class Account:
	extends Node
	var uid := "me"
	var username := "Sam"
	var writes: Array = []
	var answer := 200
	var mine: Array = []
	var shared: Array = []
	var asked: Array = []
	func is_signed_in() -> bool: return uid != ""
	func save_layout(l: Dictionary, first: bool) -> int:
		await Engine.get_main_loop().process_frame
		writes.append([l.duplicate(true), first])
		return answer
	func firestore_delete(path: String) -> int:
		writes.append(path)
		return answer
	func fetch_layouts(which: String) -> Dictionary:
		asked.append(which)
		await Engine.get_main_loop().process_frame
		return {"layouts": mine if which == "mine" else shared, "error": ""}


func _init() -> void:
	_run.call_deferred()


func check(what: String, ok: bool, detail = "") -> void:
	print(("ok    " if ok else "FAIL  ") + what + ("" if ok else "   " + str(detail)))
	if not ok:
		failures += 1


func _run() -> void:
	for name in OutdoorLayout.TRACKS:
		_track(name)
	_built_in()
	_cleaning()
	await _editor()
	await _saving()
	await _browser()
	await _page()
	await _public_page()
	for id in made:
		LayoutStore.remove(id)
	print("%d failures" % failures)
	quit(1 if failures > 0 else 0)


## The club's other layouts, listed with the tracks: Mendip's shorter one, and Eastbourne's.
func _built_in() -> void:
	var every := TrackLoader.outdoor_tracks().filter(func(t) -> bool: return t.has("layout"))
	var club := every.filter(func(t) -> bool: return t.name == "Eastbourne: Club")
	check("Eastbourne's Club is built in", every.size() == 3 and club.size() == 1 and club[0].layout.barriers.size() == 4 and club[0].official, every.size())
	var short := LayoutEditor.find_lap(OutdoorTrack.open(str(club[0].outdoor)), "eastbourne", club[0].layout.barriers)
	check("round the shorter way (%.1f m)" % short.length, not short.blocked and short.length > 120.0 and short.length < 137.0, short.length)
	# A layout that closes off part of a track: only the painted places left on its lap are used.
	var c = OutdoorTrack.open(OutdoorLayout.path_of("carlisle"))
	var shut := {"track": "carlisle", "name": "Test", "barriers": [{"pts": [26.95, 9.58, 26.699, 10.328, 26.492, 11.09, 26.396, 11.872, 26.365, 12.661, 26.35, 13.45]}, {"pts": [26.55, 8.28, 26.945, 7.627, 27.324, 6.965, 27.647, 6.274, 27.892, 5.551, 28.099, 4.816, 28.3, 4.08]}, {"pts": [27.12, 26.0, 27.636, 26.423, 28.101, 26.901, 28.52, 27.42]}]}
	var round_ := LayoutEditor.find_lap(c, "carlisle", shut.barriers)
	check("round part of Carlisle (%.1f m)" % round_.length, not round_.blocked and round_.length > 75.0 and round_.length < 95.0, round_.length)
	var laid = c.with_layout(shut)
	check("only the painted places on its lap are used", laid.meta.grid.size() == 6 and c.meta.grid.size() == 10 and laid.meta.grid[0] == c.meta.grid[4], laid.meta.grid)
	var long := every.filter(func(t) -> bool: return t.name == "Brookland: Long straight")
	check("Brookland's long straight is built in", long.size() == 1 and long[0].layout.barriers.size() == 5 and long[0].official, long.size())
	var b = OutdoorTrack.open(str(long[0].outdoor))
	var whole := LayoutEditor.find_lap(b, "brookland", long[0].layout.barriers)
	check("past the infield loop (%.1f m)" % whole.length, not whole.blocked and whole.length > 240.0 and whole.length < 285.0, whole.length)
	check("with all ten painted places", b.with_layout(long[0].layout).meta.grid.size() == 10)
	var list := every.filter(func(t) -> bool: return not club.has(t) and not long.has(t))
	check("Mendip's Standard is built in", list.size() == 1 and list[0].name == "Mendip Raceway: Standard" and list[0].layout.barriers.size() == 3 and list[0].official, list)
	var t = OutdoorTrack.open(str(list[0].outdoor))
	var lap := LayoutEditor.find_lap(t, "mendip", list[0].layout.barriers)
	check("round the shorter way (%.1f m)" % lap.length, not lap.blocked and lap.length > 190.0 and lap.length < 230.0, lap.length)


func _track(name: String) -> void:
	var t = OutdoorTrack.open(OutdoorLayout.path_of(name))
	var own := OutdoorLayout.standard(name)
	check(name + ": its own barriers", own.size() == {"cmcc": 10, "snetterton": 17, "mendip": 3, "wlrc": 5, "eastbourne": 4, "ulster": 13, "carlisle": 2, "brookland": 4}[name], own.size())
	# Laid as a layout, they give the track as it came.
	var t0 := Time.get_ticks_msec()
	var same = t.with_layout({"track": name, "barriers": own})
	var ms := Time.get_ticks_msec() - t0
	check(name + ": laid quickly (%d ms)" % ms, ms < 1500)
	var a: PackedFloat32Array = t._field_grid
	var b: PackedFloat32Array = same._field_grid
	var worst := 0.0
	var bad := 0
	for k in a.size():
		if a[k] > 0.05 or b[k] > 0.05:
			var d := absf(a[k] - b[k])
			worst = maxf(worst, d)
			bad += 1 if d > 0.08 else 0
	check(name + ": the driving surface matches the track's (worst %.3f m, %d cells over 8 cm)" % [worst, bad], worst < 0.13, [worst, bad])
	check(name + ": terrain is shared", same.terrain == t.terrain)
	check(name + ": the track itself is untouched", t.built().segments.size() / 5 == t.meta.colliders.size() and t._layout == null)
	var fixed: int = t.meta.colliders.filter(func(c) -> bool: return not OutdoorLayout.is_loose(c)).size()
	check(name + ": fences stay", same.meta.colliders.size() == fixed and same.built().segments.size() / 5 > fixed)
	var std := Ai.RacingLine.new()
	std.build(t.lane_field(), t.built(), true)
	var lap := LayoutEditor.find_lap(t, name, own)
	check(name + ": the same lap (%.1f m, %.1f m)" % [std.length, lap.length], absf(std.length - lap.length) < 2.0)
	# The other way round.
	var back := LayoutEditor.find_lap(t, name, own, true)
	var turned = t.with_layout({"track": name, "barriers": own, "reverse": true})
	var b1 = same.built()
	var b2 = turned.built()
	var way := Vector2(b2.line_dx, b2.line_dy)
	check(name + ": in reverse, the same lap the other way (%.1f m)" % back.length, absf(back.length - lap.length) < 4.0 and (lap.points[5] - lap.points[0]).normalized().dot((back.points[5] - back.points[0]).normalized()) < -0.8, back.length)
	check(name + ": over the same line, facing back", absf(b1.line_cx - b2.line_cx) < 0.001 and Vector2(b1.line_dx, b1.line_dy).dot(way) < -0.999 and (t.meta.start_line.dir as float) == same.meta.start_line.dir)
	var stand := Vector2(b2.start_x, b2.start_y)
	check(name + ": practice starts behind it", (stand - Vector2(b2.line_cx, b2.line_cy)).dot(way) < -0.8 and Vector2.from_angle(b2.start_heading).dot(way) > 0.8 and turned.lane_field().at(stand.x, stand.y) > 0.12)
	var grid := StartSpots.grid_poses(turned.lane_field(), b2, 10)
	var queue := StartSpots.queue_poses(turned.lane_field(), b2, 6)
	# (Carlisle's and Brookland's grids are round the bend from their lines)
	check(name + ": room for ten on the grid, and a heat of six", grid.size() == 10 and grid.all(func(g) -> bool: return (name == "brookland" or (Vector2(g.x - b2.line_cx, g.y - b2.line_cy).dot(way) > 0.4) == b2.grid_marks.is_empty()) and (name in ["carlisle", "brookland"] or Vector2.from_angle(g.heading).dot(way) > 0.8) and turned.lane_field().at(g.x, g.y) > 0.1) and queue.all(func(q) -> bool: return Vector2(q.x - b2.line_cx, q.y - b2.line_cy).dot(way) < -0.4 and turned.lane_field().at(q.x, q.y) > 0.1), [grid, queue])
	# With none, the way round is short; one across the line closes it.
	var open := LayoutEditor.find_lap(t, name, [])
	check(name + ": no barriers, a shorter lap (%.1f m)" % open.length, open.length > 20.0 and open.length < lap.length - 20.0, open.length)
	var sl: Dictionary = t.meta.start_line
	var mid := (Vector2(sl.a[0], sl.a[1]) + Vector2(sl.b[0], sl.b[1])) / 2.0
	var along := Vector2.from_angle(sl.dir)
	var on_line := {"pts": OutdoorLayout.flat(PackedVector2Array([mid - along, mid + along]))}
	check(name + ": one across the start line is noticed", LayoutEditor.find_lap(t, name, [on_line]).blocked)
	var side := along.orthogonal()
	var wall := {"pts": OutdoorLayout.flat(PackedVector2Array([mid + along * 3.0 - side * 4.0, mid + along * 3.0 + side * 4.0]))}
	check(name + ": blocked off, no way round", LayoutEditor.find_lap(t, name, [wall]).points.is_empty())
	# What the cars hit is where it's drawn.
	var f: Object = OutdoorLayout.field(name, [wall])
	check(name + ": the surface stops at it", f.at((mid + along * 3.0).x, (mid + along * 3.0).y) < 0.0 and absf(f.at((mid + along * 2.0).x, (mid + along * 2.0).y) - 0.94) < 0.08, f.at((mid + along * 2.0).x, (mid + along * 2.0).y))
	check(name + ": the bare track is kept bare", OutdoorLayout.base_field(name).at((mid + along * 3.0).x, (mid + along * 3.0).y) > 0.5)
	# Drawn.
	var scenery: Node3D = same.scene()
	for n in OutdoorLayout.TRACKS[name].nodes:
		var node := scenery.find_child(n, true, false) as Node3D
		check(name + ": its own %s hidden" % n, node != null and not node.visible)
	var mi: MeshInstance3D = same.layout_barriers(scenery)
	var box: AABB = mi.mesh.get_aabb()
	check(name + ": drawn in %d pieces, on the ground" % mi.mesh.get_surface_count(), mi.mesh.get_surface_count() == (2 if name in ["snetterton", "wlrc", "ulster"] else 1) and box.position.y > {"mendip": -0.35, "wlrc": -0.35, "ulster": -0.65, "carlisle": -0.45, "brookland": -0.55}.get(name, -0.05) and box.end.y < 0.4 and mi.mesh.surface_get_material(0) != null, box)
	check(name + ": and only on this copy", t.layout_barriers(scenery) == null)
	mi.free()
	scenery.free()
	# Ends jump to a kerb, or stay.
	var base := OutdoorLayout.base_field(name)
	var tried := 0
	var on := 0
	for l in own:
		var p := OutdoorLayout.points(l.pts)
		var q := p[0].lerp(p[-1], minf(0.45, 0.45 / p[0].distance_to(p[-1])))
		if base.at(q.x, q.y) < 0.1 or base.at(q.x, q.y) > 0.6:
			continue
		tried += 1
		if base.at(OutdoorLayout.snap_end(q, base, [], t).x, OutdoorLayout.snap_end(q, base, [], t).y) < 0.0:
			on += 1
	check(name + ": ends near a kerb go on to it (%d of %d)" % [on, tried], tried > {"mendip": 0, "eastbourne": 2, "carlisle": 1, "brookland": 1}.get(name, 3) and on == tried)
	var far := OutdoorLayout.snap_end(mid, base, [], t)
	check(name + ": far from one, they stay", far == mid, [far, mid])


func _cleaning() -> void:
	check("not a layout", OutdoorLayout.clean({"track": "ashby", "barriers": []}) == null and OutdoorLayout.clean("x") == null and OutdoorLayout.clean({"track": "cmcc"}) == null)
	var many: Array = []
	for i in 60:
		many.append({"pts": [i * 0.1, 1.0, i * 0.1, 5.0]})
	var l = OutdoorLayout.clean({"track": "cmcc", "name": "x".repeat(99), "barriers": [{"pts": [1, 1]}, {"pts": ["a", 1, 2, 2]}, {"pts": [NAN, 1.0, 2.0, 2.0]}, {"pts": [1, 1, 1.01, 1]}, 7, {"pts": [-50, 3, 900, 3], "low": true, "junk": 1}] + many})
	check("bad barriers dropped, the rest kept in bounds", l.barriers.size() == 40 and l.barriers[0].pts[0] == 0.0 and l.barriers[0].pts[2] == OutdoorLayout.size_of("cmcc").x and l.barriers[0].keys() == ["pts", "low"], l.barriers[0])
	check("name kept short", l.name.length() == 60)
	# There and back through the database's form, and a restart's file.
	var fields: Dictionary = FirebaseClient.to_firestore({"track": "cmcc", "name": "Club", "barriers": OutdoorLayout.standard("cmcc"), "ownerUsername": "Sam", "visibility": "public"}).mapValue.fields
	var back := FirebaseClient.layouts_from([{"readTime": "x"}, {"document": {"name": "a/b/c123", "fields": JSON.parse_string(JSON.stringify(fields))}}])
	check("through the database", back.size() == 1 and back[0].id == "c123" and back[0].owner == "Sam" and back[0].public and back[0].barriers.size() == 10, back)
	var base: Dictionary = TrackLoader.load_file(OutdoorLayout.path_of("cmcc"))[0]
	var e := OutdoorLayout.entry(base, back[0])
	check("its name and map", e.name == "Colchester: Club" and e.outline.size() > 3 and e.owner == "Sam", e.name)
	var f := FileAccess.open("user://layouts_test.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(e))
	f.close()
	var again := TrackLoader.load_file("user://layouts_test.json")
	check("a restart comes back to it", again.size() == 1 and again[0].outdoor == base.outdoor and again[0].layout == e.layout and again[0].name == e.name, again)
	f = FileAccess.open("user://layouts_test.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(base))
	f.close()
	again = TrackLoader.load_file("user://layouts_test.json")
	check("and to a track without one", again.size() == 1 and again[0].get("outdoor") == base.outdoor and not again[0].has("layout"))
	DirAccess.remove_absolute("user://layouts_test.json")
	# Run in reverse.
	var r = OutdoorLayout.clean(back[0].merged({"reverse": true}, true))
	fields = FirebaseClient.to_firestore({"track": "cmcc", "name": "Club", "barriers": OutdoorLayout.packed(r), "ownerUsername": "Sam", "visibility": "public"}).mapValue.fields
	var online := FirebaseClient.layouts_from([{"document": {"name": "a/b/c123", "fields": JSON.parse_string(JSON.stringify(fields))}}])
	check("in reverse, through the database", online.size() == 1 and online[0].reverse and online[0].barriers == r.barriers and not back[0].reverse, online)
	var er := OutdoorLayout.entry(base, r)
	check("named so, its arrow turned", er.name == "Colchester: Club (reverse)" and absf(absf(er.start_line.dir - base.start_line.dir) - PI) < 0.001, er.name)
	check("a ghost of its own, and saved again when turned", Ghost.key_for(er, "club") != Ghost.key_for(e, "club") and LayoutStore.stamp(r) != LayoutStore.stamp(back[0]))
	var moved := e.duplicate(true)
	moved.layout.barriers[0].pts[0] += 1.0
	check("a ghost of its own", Ghost.key_for(e, "club") != Ghost.key_for(base, "club") and Ghost.key_for(e, "club") != Ghost.key_for(moved, "club"))


func _editor() -> void:
	var ed := LayoutEditor.new()
	root.add_child(ed)
	ed.size = Vector2(1500, 900)
	var base: Dictionary = TrackLoader.load_file(OutdoorLayout.path_of("snetterton"))[0]
	ed.open(base)
	await process_frame
	await process_frame
	var c := ed.canvas
	check("opens on the standard lap", c.barriers.size() == 17 and not ed.dirty)
	await _settled(ed)
	check("the way round is found", c.lap.size() > 100 and ed._lap.text.begins_with("One lap"), ed._lap.text)
	# Lay one, by hand, from open ground.
	c.replace([])
	check("cleared", c.barriers.is_empty() and ed.dirty)
	var mid := Vector2(22.0, 15.0)
	c.zoom(2.0, c.to_px(mid))
	c.press(c.to_px(mid))
	c.motion(c.to_px(mid + Vector2(1, 1)))
	c.motion(c.to_px(mid + Vector2(3, 0)))
	c.release(c.to_px(mid + Vector2(3, 0)))
	check("a new one, picked", c.barriers.size() == 1 and c.selected == 0, c.barriers)
	var p := OutdoorLayout.points(c.barriers[0].pts)
	# Bend it at its small handle.
	var half := c._between(0)
	c.press(c.to_px(half))
	c.motion(c.to_px(half + Vector2(0, 1.0)))
	c.release(c.to_px(half + Vector2(0, 1.0)))
	check("bent", c.barriers[0].pts.size() == 6 and absf(c.barriers[0].pts[3] - half.y - 1.0) < 0.05, c.barriers[0])
	c.straighten()
	check("straightened", c.barriers[0].pts.size() == 4)
	# Move it.
	var from := (p[0] + p[1]) / 2.0 + (p[1] - p[0]) * 0.28
	c.press(c.to_px(from))
	c.motion(c.to_px(from + Vector2(0, 2)))
	c.release(c.to_px(from + Vector2(0, 2)))
	check("moved", absf(c.barriers[0].pts[1] - p[0].y) > 1.0, [c.barriers[0].pts, p])
	c.press(c.to_px(Vector2(1, 1)))
	c.release(c.to_px(Vector2(1, 1)))
	check("a click on the ground lays nothing", c.barriers.size() == 1 and c.selected == -1)
	for i in 5:
		c.undo()
	check("undone to the start", c.barriers.size() == 17 and not c.can_undo(), c.barriers.size())
	for i in 5:
		c.redo()
	check("and redone", c.barriers.size() == 1 and not c.can_redo())
	c._pick(0)
	c.delete_selected()
	check("deleted", c.barriers.is_empty())
	c.zoom(1.5)
	check("zoomed, the mouse still finds its place", c.to_m(c.to_px(mid)).distance_to(mid) < 0.001)
	# An end at the outer kerb reaches the tyres, so nothing gets round it.
	c.zoom(0.1)
	var out := OutdoorLayout.snap_end(Vector2(4.95, 12.0), OutdoorLayout.base_field("snetterton"), [], ed._outdoor)
	check("an end runs on to the tyre wall", out.x < 4.6 and out.x > 3.5, out)
	ed._reverse.button_pressed = true
	check("turned round", ed.layout.reverse and ed.as_track().layout.reverse and absf(absf(c.start_line.dir - ed._outdoor.meta.start_line.dir) - PI) < 0.001)
	ed._reverse.button_pressed = false
	check("and back", not ed.layout.reverse and c.start_line == ed._outdoor.meta.start_line)
	var laid := ed.as_track()
	check("drives what's on the screen", laid.layout.barriers.is_empty() and laid.layout.track == "snetterton")
	# Someone else's opens as a copy.
	ed.open(OutdoorLayout.entry(base, {"id": "x", "name": "Theirs", "track": "snetterton", "barriers": [], "owner": "Jo", "public": true}))
	check("a copy of someone else's", ed.layout.id == "" and ed.layout.name == "Theirs (copy)" and not ed.layout.public)
	# Saving from the screen.
	var acc := Account.new()
	root.add_child(acc)
	ed.client = acc
	ed.layout.name = " "
	await ed.save()
	check("a name is needed", acc.writes.is_empty() and ed._message.text.contains("name"))
	ed.layout.name = "Mine"
	ed.layout.public = true
	ed.dirty = true
	await ed.save()
	made.append(ed.layout.id)
	check("saved and shared", acc.writes.size() == 1 and acc.writes[0][0].public and not ed.dirty and ed._message.text.contains("Public Layouts"), ed._message.text)
	await _settled(ed)
	ed.queue_free()
	acc.queue_free()


func _settled(ed) -> void:
	for i in 2000:
		await process_frame
		if not ed.checking():
			return
	check("the check finished", false)


func _saving() -> void:
	var acc := Account.new()
	root.add_child(acc)
	acc.uid = ""
	var l = OutdoorLayout.clean({"track": "cmcc", "name": "One", "barriers": OutdoorLayout.standard("cmcc")})
	var r: Dictionary = await LayoutStore.save(l, acc)
	made.append(l.id)
	check("signed out: kept here only", r.ok and not r.online and acc.writes.is_empty() and l.id != "")
	acc.uid = "me"
	r = await LayoutStore.save(l, acc)
	check("signed in: created online", r.online and acc.writes.size() == 1 and acc.writes[0][1] == true)
	r = await LayoutStore.save(l, acc)
	check("nothing changed, nothing written", r.online and acc.writes.size() == 1)
	l.barriers.remove_at(0)
	acc.answer = 0
	r = await LayoutStore.save(l, acc)
	check("no connection: kept here", r.ok and not r.online and r.error == "no connection" and acc.writes[-1][1] == false)
	# The old copy from the profile mustn't undo that.
	var old: Dictionary = l.duplicate(true)
	old.barriers = OutdoorLayout.standard("cmcc")
	var both := LayoutStore.merge([old], "me").filter(func(x) -> bool: return x.id == l.id)
	check("changes here outlast the old copy online", both.size() == 1 and both[0].barriers.size() == 9)
	acc.answer = 200
	r = await LayoutStore.save(l, acc)
	check("and go up next time", r.online)
	var newer: Dictionary = l.duplicate(true)
	newer.name = "From my other computer"
	both = LayoutStore.merge([newer], "me").filter(func(x) -> bool: return x.id == l.id)
	check("changed elsewhere: brought here", both[0].name == "From my other computer")
	var before: String = l.id
	acc.uid = "someone"
	r = await LayoutStore.save(l, acc)
	made.append(l.id)
	check("another account gets its own copy", l.id != before and acc.writes[-1][1] == true)
	check("and can't delete the first", not await LayoutStore.delete({"id": before}, acc))
	acc.uid = "me"
	check("its owner can", await LayoutStore.delete({"id": before}, acc) and acc.writes[-1] == "outdoorLayouts/" + before and not LayoutStore.list().any(func(x) -> bool: return x.id == before))
	acc.queue_free()


func _browser() -> void:
	var acc := Account.new()
	root.add_child(acc)
	acc.mine = [{"id": "test-online", "name": "Club final", "track": "cmcc", "barriers": OutdoorLayout.standard("cmcc"), "owner": "Sam", "public": true}]
	made.append("test-online")
	var page := SinglePlayerPage.new()
	page.client = acc
	page.local_tracks = TrackLoader.outdoor_tracks()
	root.add_child(page)
	await process_frame
	var asked := []
	page.request.connect(func(what: String, arg) -> void: asked.append([what, arg]))
	var seen := {}
	for i in page._shown.size():
		page._list.select(i)
		page._show_track()
		seen[page._shown[i].name] = page._edit_layout.visible
	check("only the tracks with loose barriers offer it", seen == {"Tibshelf": false, "Ashby": false, "Colchester": true, "Crystal Palace": false, "Snetterton": true, "Cotswold": false, "Aldershot": false, "Mendip Raceway: Long": true, "Mendip Raceway: Standard": true, "West London Racing Centre": true, "Adur": false, "Stafford": false, "Eastbourne: GP": true, "Eastbourne: Club": true, "Ulster": true, "Bedworth": false, "Carlisle": true, "Craigavon": false, "Brookland: Short straight": true, "Brookland: Long straight": true}, seen)
	page.show_layout("test-online")
	for i in 6:
		await process_frame
	check("listed under Layouts, and picked", page._selected_track() != null and page._selected_track().name == "Colchester: Club final", page._shown.map(func(t) -> String: return t.name))
	check("ready to drive or change", page._edit_layout.text == "Change it" and not page._start.disabled)
	page._edit_layout_pressed()
	check("changes yours", asked[-1][0] == "layout" and asked[-1][1].mine)
	page._start_pressed()
	check("starts on it", asked[-1][0] == "start" and asked[-1][1].track.layout.id == "test-online" and not asked[-1][1].leaderboard)
	page._layouts_public = true
	page.refresh()
	for i in 6:
		await process_frame
	check("nobody's shared", page._shown.is_empty() and page._status.text.begins_with("Nobody"), page._status.text)
	page.queue_free()
	acc.queue_free()


## The main menu's Layout editor page.
func _page() -> void:
	var acc := Account.new()
	root.add_child(acc)
	acc.mine = [{"id": "test-page", "name": "Page test", "track": "snetterton", "barriers": OutdoorLayout.standard("snetterton"), "owner": "Sam", "public": true}]
	acc.shared = [{"id": "test-shared", "name": "Theirs", "track": "cmcc", "barriers": OutdoorLayout.standard("cmcc"), "owner": "Alex", "public": true}]
	made.append("test-page")
	var page := LayoutsPage.new()
	page.client = acc
	root.add_child(page)
	var asked := []
	page.request.connect(func(what: String, arg) -> void: asked.append([what, arg]))
	check("a tile for every track that has layouts", page._bases.keys().all(func(k) -> bool: return OutdoorLayout.TRACKS.has(k)) and page._bases.size() == OutdoorLayout.TRACKS.size(), page._bases.keys())
	(page.find_child("cmcc", true, false) as Button).pressed.emit()
	check("a new one starts from the track", asked[-1][0] == "edit" and asked[-1][1].track.name == "Colchester" and not asked[-1][1].track.has("layout") and not asked[-1][1].mine)
	page.refresh()
	for i in 4:
		await process_frame
	var row := _row_with(page, "Page test")
	check("yours are listed", row != null)
	if row != null:
		(row.get_child(1) as Button).pressed.emit()
		check("and open to change", asked[-1][1].mine and asked[-1][1].track.layout.id == "test-page")
		var del := row.get_child(2) as Button
		del.pressed.emit()
		check("deleting asks first", del.text == "Really delete it?" and acc.writes.is_empty())
		LayoutStore.write(acc.mine[0], "me")
		del.pressed.emit()
		for i in 4:
			await process_frame
		check("then deletes it", asked[-1][0] == "deleted" and _row_with(page, "Page test") == null and acc.writes == ["outdoorLayouts/test-page"], acc.writes)
	page._public = true
	page.refresh()
	for i in 4:
		await process_frame
	row = _row_with(page, "Theirs")
	check("shared ones can only be copied", row != null and row.get_child_count() == 2)
	if row != null:
		(row.get_child(1) as Button).pressed.emit()
		check("as a copy", not asked[-1][1].mine and asked[-1][1].track.layout.id == "test-shared")
	page.refresh()
	page._public = false
	page.refresh()
	check("each list is asked for once", acc.asked == ["mine", "public"], acc.asked)
	acc.uid = ""
	page._public = true
	page.clear_online()
	check("nothing shared when signed out", _row_with(page, "Theirs") == null and page._status.text.begins_with("Sign in"), page._status.text)
	page.queue_free()

	# Unsaved changes aren't lost by opening another.
	var ed := LayoutEditor.new()
	root.add_child(ed)
	ed.open(TrackLoader.load_file(OutdoorLayout.path_of("cmcc"))[0])
	ed.dirty = true
	ed.open_after_check(TrackLoader.load_file(OutdoorLayout.path_of("snetterton"))[0])
	check("unsaved changes are asked about", ed.layout.track == "cmcc")
	ed._confirm.confirmed.emit()
	check("then the other opens", ed.layout.track == "snetterton" and not ed.dirty)
	while ed.checking():
		await process_frame
	ed.queue_free()
	acc.queue_free()


## The main menu's Public Layouts page.
func _public_page() -> void:
	var acc := Account.new()
	root.add_child(acc)
	for i in 15:
		var on: String = ["cmcc", "ulster", "snetterton"][i % 3]
		acc.shared.append(OutdoorLayout.clean({"id": "p%d" % i, "name": "Layout %d" % i, "track": on, "barriers": OutdoorLayout.standard(on), "owner": "Alex" if i < 9 else "Priya", "public": true}))
	var page := PublicLayoutsPage.new()
	page.client = acc
	root.add_child(page)
	var asked := []
	page.request.connect(func(what: String, arg) -> void: asked.append([what, arg]))
	page.refresh()
	page.refresh() # (while it's loading)
	for i in 4:
		await process_frame
	page.refresh()
	check("shared layouts are asked for once", acc.asked == ["public"], acc.asked)
	check("a card each, some at a time", page._grid.get_child_count() == 12 and page._more.visible, page._grid.get_child_count())
	page._more.pressed.emit()
	check("then the rest", page._grid.get_child_count() == 15 and not page._more.visible)
	check("only tracks with some are offered", page._tracks.item_count == 4 and page._tracks.get_item_text(0) == "All tracks (15)")
	for i in page._tracks.item_count:
		if page._tracks.get_item_metadata(i) == "ulster":
			page._tracks.select(i)
			page._tracks.item_selected.emit(i)
	check("one track's", page._grid.get_children().map(func(c) -> String: return c.get_meta("id")) == ["p1", "p4", "p7", "p10", "p13"])
	page._search.text = "priya"
	page._search.text_changed.emit("priya")
	check("and by who made it", page._grid.get_children().map(func(c) -> String: return c.get_meta("id")) == ["p10", "p13"])
	var buttons := page._grid.get_child(0).find_children("*", "Button", true, false)
	(buttons[0] as Button).pressed.emit()
	check("race it", asked[-1][0] == "race" and asked[-1][1].id == "p10")
	var single := SinglePlayerPage.new()
	single.client = acc
	single.local_tracks = TrackLoader.outdoor_tracks()
	root.add_child(single)
	await process_frame
	single.show_public_layout(asked[-1][1].layouts, asked[-1][1].id)
	for i in 4:
		await process_frame
	var picked = single._selected_track()
	check("it's picked in Single player, ready to start", picked != null and picked.layout.id == "p10" and not single._start.disabled and single._steps.visible)
	check("without asking for them again", acc.asked == ["public"], acc.asked)
	single.queue_free()
	(buttons[1] as Button).pressed.emit()
	check("copy it", asked[-1][0] == "edit" and asked[-1][1].track.layout.id == "p10" and not asked[-1][1].mine)
	page.can_copy = false
	page.refresh()
	check("no copying in VR", page._grid.get_child(0).find_children("*", "Button", true, false).size() == 1)
	acc.uid = ""
	page.clear_online()
	check("signed out: none, and a way to sign in", page._grid.get_child_count() == 0 and page._sign_in.visible and page._status.text.begins_with("Sign in"))
	acc.uid = "me"
	acc.shared = []
	page.clear_online()
	for i in 4:
		await process_frame
	check("nobody's shared one", page._status.text.begins_with("Nobody") and page._grid.get_child_count() == 0)
	page.queue_free()
	acc.queue_free()


func _row_with(page, text: String) -> Control:
	for row in page._list.get_children():
		if (row.get_child(0) as Label).text.contains(text):
			return row
	return null
