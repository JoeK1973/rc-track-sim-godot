## Layouts for the outdoor tracks whose lap is made with loose barriers:
## Colchester's sand-filled hoses and Snetterton's plastic pipes. A layout is
## only its barriers; everything else (islands, kerbs, start line, rostrum)
## stays the track's own.
##   {id, name, track: "cmcc", barriers: [{pts: [x, y, x, y, ...], low?}],
##    reverse?, owner?, public?}      (reverse: the lap is run the other way; pts in metres, in the track's frame)
## tools/make_layout_maps.gd makes what this needs in assets/layouts:
##   <track>.bin   the driving surface's field without any loose barrier (mm)
##   <track>.json  its outline, and the barriers the track comes with
##   <track>.png   a picture from above, without them (the editor's background)
extends RefCounted

const LaneLine = preload("res://scripts/lane_line.gd")

const DIR := "res://assets/layouts"
## What each track's barriers are made of. nodes: the scenery's own, hidden
## when a layout is laid (Rubber is the standard lap's dark line).
const TRACKS := {
	"cmcc": {"piece": "hose", "nodes": ["Hoses"], "width": 0.12, "height": 0.075, "smooth": true},
	"snetterton": {"piece": "pipe", "nodes": ["Lane_pipes", "Rubber"], "width": 0.09, "height": 0.09, "smooth": false},
	"wlrc": {"piece": "pipe", "nodes": ["Lane_hoses", "Rubber"], "width": 0.12, "height": 0.075, "smooth": true, "bands": 0.33},
	"brookland": {"piece": "pipe", "nodes": ["Lane_hoses", "Rubber"], "width": 0.07, "height": 0.07, "smooth": true},
	"carlisle": {"piece": "pipe", "nodes": ["Lane_hoses", "Rubber"], "width": 0.07, "height": 0.07, "smooth": true},
	"ulster": {"piece": "pipe", "nodes": ["Lane_hoses", "Rubber"], "width": 0.07, "height": 0.07, "smooth": true, "bands": 0.33},
	"eastbourne": {"piece": "pipe", "nodes": ["Lane_hoses", "Rubber"], "width": 0.11, "height": 0.1, "smooth": true},
	"mendip": {"piece": "hose", "nodes": ["Lane_hoses", "Rubber"], "width": 0.12, "height": 0.075, "smooth": true},
}
## The clubs' other layouts, listed with the tracks. (Mendip's track.json has
## the long one; the barriers here come from its build's log.)
const BUILT_IN := {
	"brookland": [{"name": "Long straight", "barriers": [{"pts": [60.85, 8.9, 63.0, 8.8, 65.3, 8.78, 67.72, 8.98]}, {"pts": [73.35, 9.0, 75.4, 8.8, 77.6, 8.78, 79.75, 8.9]}, {"pts": [63.45, 23.22, 64.972, 22.761, 66.62, 21.8]}, {"pts": [43.28, 15.8, 40.639, 15.782, 38.0, 15.9]}, {"pts": [49.82, 22.42, 50.915, 24.373, 51.515, 25.122, 52.62, 26.28]}]}],
	"eastbourne": [{"name": "Club", "barriers": [{"pts": [30.75, 24.08, 29.6, 24.16, 28.4, 23.98, 27.2, 24.12, 26.05, 24.03]}, {"pts": [36.62, 14.02, 36.6, 12.25, 36.58, 10.38]}, {"pts": [19.3636, 19.7441, 18.6175, 20.5878, 17.6191, 21.2557, 16.8576, 22.0322]}, {"pts": [27.3994, 11.095, 27.2844, 10.0219, 27.4697, 8.8852, 27.4145, 7.8449]}]}],
	"mendip": [{"name": "Standard", "barriers": [{"pts": [34.8824, 4.8891, 35.8813, 5.7769, 37.0959, 7.014, 38.0356, 8.3643, 38.8219, 9.8085, 39.395, 11.2539, 39.8082, 12.6852, 40.0934, 14.2064, 40.2553, 15.3679]}, {"pts": [40.2236, 18.8761, 40.2124, 20.719, 40.137, 23.2056, 39.874, 26.0514, 39.6219, 28.356]}, {"pts": [27.8909, 21.7087, 24.849, 26.1821]}]}],
}
const RADIUS := 0.06 # to the cars (CarPhysics.barrier_height: a low beam)
const LOW := 0.39 # a "low" one's height, against the others'
const MOST_BARRIERS := 40
const MOST_LAID := 39 # in the editor (the database takes 40 entries, one of which can be REVERSED)
## Goes with the barriers of a layout run in reverse, online and in rooms.
const REVERSED := {"reverse": true}
const MOST_POINTS := 12
const SHORTEST := 0.3 # m
const SNAP := 0.7 # m: an end this near an edge is put on it
const FIELD_CAP := 3.0

static var _cache := {}


## The track's short name if its barriers can be moved ("" if not).
static func track_of(track) -> String:
	if not (track is Dictionary):
		return ""
	var name := str(track.get("outdoor", "")).get_base_dir().get_file()
	return name if TRACKS.has(name) else ""


## The track's menu entries for its club's other layouts.
static func built_in(track: Dictionary) -> Array:
	var name := track_of(track)
	return BUILT_IN.get(name, []).map(func(b: Dictionary) -> Dictionary:
		var t := entry(track, clean({"track": name, "name": b.name, "barriers": b.barriers}))
		t["official"] = true
		return t)


static func path_of(name: String) -> String:
	return "res://tracks/%s/track.json" % name


## A barrier as the editor and the saved files have it; null if it's no good.
static func clean_barrier(b, size: Vector2):
	if not (b is Dictionary) or not (b.get("pts") is Array or b.get("pts") is PackedFloat64Array or b.get("pts") is PackedFloat32Array):
		return null
	var pts: Array = []
	var last := Vector2.INF
	for i in range(0, mini(b.pts.size() - 1, MOST_POINTS * 2), 2):
		var x = b.pts[i]
		var y = b.pts[i + 1]
		if not (x is float or x is int) or not (y is float or y is int) or not is_finite(x) or not is_finite(y):
			return null
		var p := Vector2(clampf(x, 0.0, size.x), clampf(y, 0.0, size.y))
		if p.distance_to(last) < 0.05:
			continue
		last = p
		pts.append(snappedf(p.x, 0.001))
		pts.append(snappedf(p.y, 0.001))
	if pts.size() < 4 or length_of(points(pts)) < SHORTEST:
		return null
	var out := {"pts": pts}
	if b.get("low") == true:
		out["low"] = true
	return out


## A layout from a file or the database, made safe; null if it isn't one.
static func clean(data):
	if not (data is Dictionary) or not TRACKS.has(str(data.get("track", ""))) or not (data.get("barriers") is Array):
		return null
	var size := size_of(str(data.track))
	var barriers: Array = []
	for b in data.barriers:
		var c = clean_barrier(b, size)
		if c != null and barriers.size() < MOST_BARRIERS:
			barriers.append(c)
	return {
		"id": str(data.get("id", "")).left(60),
		"name": str(data.get("name", "")).strip_edges().left(60),
		"track": str(data.track),
		"barriers": barriers,
		"reverse": data.get("reverse") == true or data.barriers.any(_is_reversed),
		"owner": str(data.get("owner", data.get("ownerUsername", ""))).left(40),
		"public": data.get("public", data.get("visibility") == "public") == true,
	}


static func _is_reversed(b) -> bool:
	return b is Dictionary and b.get("reverse") == true


## A layout's barriers as the database and rooms have them. Versions from
## before layouts could be reversed won't open a room with REVERSED in it.
static func packed(l: Dictionary) -> Array:
	return l.barriers + [REVERSED] if l.get("reverse", false) else l.barriers


## How many of packed()'s are barriers.
static func count_packed(barriers: Array) -> int:
	return barriers.filter(func(b) -> bool: return not _is_reversed(b)).size()


## track.json's start line, crossed the other way.
static func turned(start_line: Dictionary) -> Dictionary:
	var l := start_line.duplicate()
	l["dir"] = wrapf(float(l.dir) + PI, -PI, PI)
	return l


static func size_of(name: String) -> Vector2:
	var m := _maps(name)
	return Vector2(m.nx, m.ny) * float(m.grid)


static func points(pts) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, pts.size() - 1, 2):
		out.append(Vector2(pts[i], pts[i + 1]))
	return out


static func flat(line: PackedVector2Array) -> Array:
	var out: Array = []
	for p in line:
		out.append(snappedf(p.x, 0.001))
		out.append(snappedf(p.y, 0.001))
	return out


static func length_of(line: PackedVector2Array) -> float:
	var l := 0.0
	for i in line.size() - 1:
		l += line[i].distance_to(line[i + 1])
	return l


## Where a barrier runs: a hose bends smoothly through its points, a pipe
## goes straight from one to the next.
static func run_of(b: Dictionary, name: String) -> PackedVector2Array:
	var p := points(b.pts)
	if p.size() < 3 or not TRACKS[name].smooth:
		return p
	var out := PackedVector2Array()
	for i in p.size() - 1:
		var p1 := p[i]
		var p2 := p[i + 1]
		var p0 := p[i - 1] if i > 0 else p1 * 2.0 - p2
		var p3 := p[i + 2] if i + 2 < p.size() else p2 * 2.0 - p1
		# Centripetal Catmull-Rom: no loops or overshoots between uneven points.
		var d1 := maxf(1e-3, sqrt(p0.distance_to(p1)))
		var d2 := maxf(1e-3, sqrt(p1.distance_to(p2)))
		var d3 := maxf(1e-3, sqrt(p2.distance_to(p3)))
		var m1 := (p1 - p0) / d1 - (p2 - p0) / (d1 + d2) + (p2 - p1) / d2
		var m2 := (p2 - p1) / d2 - (p3 - p1) / (d2 + d3) + (p3 - p2) / d3
		m1 *= d2
		m2 *= d2
		var n := maxi(2, int(ceil(p1.distance_to(p2) / 0.15)))
		for k in n:
			var t := float(k) / n
			var t2 := t * t
			var t3 := t2 * t
			out.append(p1 * (2.0 * t3 - 3.0 * t2 + 1.0) + m1 * (t3 - 2.0 * t2 + t) + p2 * (3.0 * t2 - 2.0 * t3) + m2 * (t3 - t2))
	out.append(p[p.size() - 1])
	return out


## The fewest points that keep within `slack` m of a line.
static func thin(line: PackedVector2Array, slack: float) -> PackedVector2Array:
	if line.size() < 3:
		return line
	var worst := 0.0
	var at := 0
	for i in range(1, line.size() - 1):
		var d := Geometry2D.get_closest_point_to_segment(line[i], line[0], line[-1]).distance_to(line[i])
		if d > worst:
			worst = d
			at = i
	if worst <= slack:
		return PackedVector2Array([line[0], line[-1]])
	var a := thin(line.slice(0, at + 1), slack)
	a.remove_at(a.size() - 1)
	return a + thin(line.slice(at), slack)


static func distance_to(line: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for i in line.size() - 1:
		best = minf(best, Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1]).distance_squared_to(p))
	return sqrt(best)


static func nearest_on(line: PackedVector2Array, p: Vector2) -> Vector2:
	var best := INF
	var at := p
	for i in line.size() - 1:
		var q := Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1])
		if q.distance_squared_to(p) < best:
			best = q.distance_squared_to(p)
			at = q
	return at


# --- The track without its barriers ----------------------------------------------------

static func _maps(name: String) -> Dictionary:
	if not _cache.has(name):
		var m = JSON.parse_string(FileAccess.get_file_as_string("%s/%s.json" % [DIR, name]))
		m["outline"] = (m.outline as Array).map(func(l) -> PackedVector2Array: return points(l))
		_cache[name] = m
	return _cache[name]


## The barriers the track comes with, as a layout to start from.
static func standard(name: String) -> Array:
	return _maps(name).barriers.duplicate(true)


static func outline(name: String) -> Array:
	return _maps(name).outline


## The driving surface with no loose barriers on it (a fresh LaneLine).
static func base_field(name: String) -> LaneLine:
	var m := _maps(name)
	if not m.has("field"):
		var count := int(m.nx) * int(m.ny)
		var mm := FileAccess.get_file_as_bytes("%s/%s.bin" % [DIR, name]).decompress(count * 2, FileAccess.COMPRESSION_ZSTD)
		var g := PackedFloat32Array()
		g.resize(count)
		for i in count:
			g[i] = mm.decode_s16(i * 2) * 0.001
		m["field"] = g
	var f := LaneLine.new()
	f.x0 = 0.0
	f.y0 = 0.0
	f.nx = int(m.nx)
	f.ny = int(m.ny)
	f.grid = m.field
	f.is_built = true
	return f


## The driving surface with these barriers on it.
static func field(name: String, barriers: Array) -> LaneLine:
	var f := base_field(name)
	var g := f.grid.duplicate() # (the bare track's is kept for the next one)
	var cell := LaneLine.CELL
	const B := 8
	for b in barriers:
		var line := thin(run_of(b, name), 0.004)
		var box := Rect2(line[0], Vector2.ZERO)
		for p in line:
			box = box.expand(p)
		box = box.grow(FIELD_CAP + RADIUS)
		var bi0 := maxi(0, int(box.position.x / cell) / B)
		var bj0 := maxi(0, int(box.position.y / cell) / B)
		var bi1 := mini((f.nx - 1) / B, int(box.end.x / cell) / B)
		var bj1 := mini((f.ny - 1) / B, int(box.end.y / cell) / B)
		var half := cell * B * 0.7072
		for bj in range(bj0, bj1 + 1):
			for bi in range(bi0, bi1 + 1):
				var ci := mini(bi * B + B / 2, f.nx - 1)
				var cj := mini(bj * B + B / 2, f.ny - 1)
				var c := Vector2(ci * cell, cj * cell)
				var dc := distance_to(line, c)
				# (Neither distance changes by more than the block's size across it.)
				if dc - RADIUS - half >= g[cj * f.nx + ci] + half:
					continue
				var near := PackedVector2Array()
				for i in line.size() - 1:
					if Geometry2D.get_closest_point_to_segment(c, line[i], line[i + 1]).distance_to(c) <= dc + half * 2.0:
						near.append(line[i])
						near.append(line[i + 1])
				for j in range(bj * B, mini(bj * B + B, f.ny)):
					for i in range(bi * B, mini(bi * B + B, f.nx)):
						var k := j * f.nx + i
						var old := g[k]
						if old <= -RADIUS:
							continue
						var p := Vector2(i * cell, j * cell)
						var best := INF
						for s in range(0, near.size(), 2):
							best = minf(best, Geometry2D.get_closest_point_to_segment(p, near[s], near[s + 1]).distance_squared_to(p))
						g[k] = minf(old, sqrt(best) - RADIUS)
	f.grid = g
	return f


## [ax, ay, bx, by, r, ...] for the cars to hit.
static func colliders(name: String, barriers: Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for b in barriers:
		var line := thin(run_of(b, name), 0.01)
		for i in line.size() - 1:
			out.append_array([line[i].x, line[i].y, line[i + 1].x, line[i + 1].y, RADIUS])
	return out


## Is this one of the barriers the track came with (a collider in track.json)?
static func is_loose(collider: Array) -> bool:
	return absf(float(collider[4]) - RADIUS) < 1e-4


## Where an end belongs: on the edge of an island, a kerb or the track, or on
## another barrier, if one is close; else where it is. outdoor: the track, so an
## end at Snetterton's outer kerb runs on over the run-off to the tyre wall.
static func snap_end(p: Vector2, base: LaneLine, others: Array, outdoor = null) -> Vector2:
	var best := p
	var nearest := SNAP
	for line in others:
		var q := nearest_on(line, p)
		if q.distance_to(p) < nearest * 0.6:
			nearest = q.distance_to(p)
			best = q
	var q := p
	var out := Vector2.ZERO
	for k in 40:
		var d := base.at(q.x, q.y)
		if absf(d + 0.03) < 0.012 and out != Vector2.ZERO:
			break
		var h := 0.06
		var up := Vector2(base.at(q.x + h, q.y) - base.at(q.x - h, q.y), base.at(q.x, q.y + h) - base.at(q.x, q.y - h))
		if up.length() < 1e-5:
			return best
		out = -up.normalized()
		q += out * clampf(d + 0.03, -0.1, 0.1)
		if q.distance_to(p) > nearest:
			# (Already out at the wall?)
			return best
	return _on_to_wall(q, out, outdoor)


static func _on_to_wall(q: Vector2, out: Vector2, outdoor) -> Vector2:
	if outdoor == null:
		return q
	for k in range(4, 32):
		var p := q + out * (k * 0.05)
		if k > 8 and outdoor.terrain._code(p.x, p.y) != 1:
			return q
		for c in outdoor.meta.colliders:
			if not is_loose(c) and Geometry2D.get_closest_point_to_segment(p, Vector2(c[0], c[1]), Vector2(c[2], c[3])).distance_to(p) < float(c[4]):
				return p
	return q


# --- To drive and to list --------------------------------------------------------------

## The track (its menu entry) with this layout on it.
static func entry(track: Dictionary, layout: Dictionary) -> Dictionary:
	var t := track.duplicate()
	var title: String = layout.name if layout.name != "" else "Untitled layout"
	t["name"] = "%s: %s" % [str(track.name).get_slice(": ", 0), title]
	if layout.get("reverse", false):
		t["name"] += " (reverse)"
		t["start_line"] = turned(track.start_line)
	t["layout"] = layout
	t["outline"] = outline(layout.track)
	t["owner"] = layout.owner
	t["official"] = false
	return t


## A word for a player: "hose" or "pipe".
static func piece(name: String, count := 1) -> String:
	return str(TRACKS[name].piece) + ("" if count == 1 else "s")


## The same line in equal steps of about this many metres.
static func _evenly(line: PackedVector2Array, step: float) -> PackedVector2Array:
	var total := 0.0
	for i in line.size() - 1:
		total += line[i].distance_to(line[i + 1])
	var n := maxi(1, roundi(total / step))
	var out := PackedVector2Array([line[0]])
	var gone := 0.0
	for i in line.size() - 1:
		var d := line[i].distance_to(line[i + 1])
		while out.size() < n and gone + d >= total * out.size() / n:
			out.append(line[i].lerp(line[i + 1], (total * out.size() / n - gone) / maxf(d, 1e-6)))
		gone += d
	out.append(line[-1])
	return out


## The barriers as a mesh, lying on the ground, in the scenery's own materials.
static func build(name: String, barriers: Array, terrain, scenery: Node) -> MeshInstance3D:
	var kind: Dictionary = TRACKS[name]
	var mats: Array = []
	var own := scenery.find_child(kind.nodes[0], true, false) as MeshInstance3D if scenery != null else null
	if own != null and own.mesh != null:
		for i in own.mesh.get_surface_count():
			mats.append(own.mesh.surface_get_material(i))
	var tools: Array = []
	for i in maxi(1, mats.size()):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		tools.append(st)
	const SIDES := 10
	for b in barriers:
		var line := run_of(b, name)
		if kind.has("bands"): # (even bands of colour, round its bends too)
			line = _evenly(line, kind.bands)
		if not kind.smooth: # (coloured blocks along a pipe)
			var blocks := PackedVector2Array()
			for i in line.size() - 1:
				var n := maxi(1, int(round(line[i].distance_to(line[i + 1]) / 0.3)))
				for k in n:
					blocks.append(line[i].lerp(line[i + 1], float(k) / n))
			blocks.append(line[-1])
			line = blocks
		var half_w: float = kind.width / 2.0
		var half_h: float = kind.height / 2.0 * (LOW if b.get("low", false) else 1.0)
		var rings: Array = []
		var normals: Array = []
		for i in line.size():
			var along := (line[mini(i + 1, line.size() - 1)] - line[maxi(i - 1, 0)]).normalized()
			var side := Vector3(-along.y, 0, along.x)
			# (wider at a pipe's corner, so it keeps its thickness)
			var mitre := 1.0
			if i > 0 and i + 1 < line.size():
				mitre = 1.0 / maxf(0.5, along.dot((line[i + 1] - line[i]).normalized()))
			var ground: float = terrain.height_at(line[i].x, line[i].y) if terrain != null else 0.0
			var c := Vector3(line[i].x, ground + half_h, line[i].y)
			var ring := PackedVector3Array()
			var norm := PackedVector3Array()
			for s in SIDES:
				var a := TAU * s / SIDES
				ring.append(c + side * (cos(a) * half_w * mitre) + Vector3.UP * (sin(a) * half_h))
				norm.append((side * (cos(a) / half_w) + Vector3.UP * (sin(a) / half_h)).normalized())
			rings.append(ring)
			normals.append(norm)
		for i in line.size() - 1:
			var st: SurfaceTool = tools[i % tools.size()]
			for s in SIDES:
				var s2 := (s + 1) % SIDES
				for q in [[i, s], [i, s2], [i + 1, s], [i + 1, s], [i, s2], [i + 1, s2]]:
					st.set_normal(normals[q[0]][q[1]])
					st.set_uv(Vector2(float(q[1]) / SIDES, q[0]))
					st.add_vertex(rings[q[0]][q[1]])
		for end in [0, line.size() - 1]:
			var st: SurfaceTool = tools[0 if end == 0 else (line.size() - 2) % tools.size()]
			var other: int = 1 if end == 0 else line.size() - 2
			var out := line[end] - line[other]
			var n := Vector3(out.x, 0, out.y).normalized()
			for s in range(1, SIDES - 1):
				for v in ([0, s + 1, s] if end == 0 else [0, s, s + 1]):
					st.set_normal(n)
					st.set_uv(Vector2.ZERO)
					st.add_vertex(rings[end][v])
	var mesh := ArrayMesh.new()
	for i in tools.size():
		var before := mesh.get_surface_count()
		tools[i].commit(mesh)
		if mesh.get_surface_count() > before and i < mats.size():
			mesh.surface_set_material(before, mats[i])
	var mi := MeshInstance3D.new()
	mi.name = "LayoutBarriers"
	mi.mesh = mesh
	return mi
