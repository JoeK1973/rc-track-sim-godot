## An outdoor track built in Blender (outdoor-tracks/add_scenery.py writes it):
## the scenery GLB plus what the sim needs to drive it, in the usual track
## frame (metres, x right, y down the map, the grass at height 0):
##   track.json   start line, grid pose, rostrum, timing board, colliders, outline
##   height.bin   ground height (m), float32 on a `grid` m grid, row-major in y
##   surface.bin  uint8 per cell: 0 grass, 1 asphalt, 2 kerb
##   field.bin    float32 signed distance (m) to the racing surface's edge,
##                positive on it: the marshal's and the racing line's field
## Collider radius conventions (CarPhysics.barrier_height): 0.04 is a tall wall
## (catch fence, hoarding); 0.1 m and over a tall solid that thick (water
## barriers, posts).
extends RefCounted

const TrackGeometry = preload("res://scripts/track_geometry.gd")
const LaneLine = preload("res://scripts/lane_line.gd")

## Asphalt against the carpet the cars are set up for: 80% grip, enough to
## lift into turn 1 and hold full throttle through it. ASPHALT_FRONT shifts the
## front tyres' share on top: above 1 the cars snap-spin in quick flicks
## (1.067 with 0.75 did), below 1 they push wide under power.
const ASPHALT_GRIP := 0.8
const ASPHALT_FRONT := 1.025 # (+2.5%: a little more steering on and off power)
## Kerbs (surface code 2): raised this much (m), with ridges this tall (m)
## every KERB_WAVE m in three directions (60 degrees apart, so every kerb,
## whichever way it runs and whichever way it is crossed, is equally rough),
## and a little less grip than the asphalt, so a car on them jumps about.
const KERB := 2
const KERB_LIFT := 0.006
const KERB_RIPPLE := 0.014
const KERB_WAVE := 0.15
const KERB_GRIP := 0.82
## Grip on thick grass against asphalt, its extra drag (share of the car's
## weight), and how much lateral grip a spinning tyre keeps there.
const GRASS_GRIP := 0.38
const GRASS_DRAG := 0.38
const GRASS_SPIN := 0.45

var meta: Dictionary = {}
var dir := ""
var terrain: Terrain
var _field_grid := PackedFloat32Array()

static var _cache := {}


## The ground under the cars: height, slope and surface.
class Terrain:
	var cell := 0.05
	var nx := 0
	var ny := 0
	var height := PackedFloat32Array()
	var surface := PackedByteArray()
	## Ridges added on kerbs; off where height.bin already has the kerbs' shape.
	var kerb_bumps := true
	const KERB_DIRS := [Vector2(1.0, 0.0), Vector2(0.5, 0.8660254), Vector2(-0.5, 0.8660254)]

	## Height (m) at x, y, bilinear between grid points; 0 off the grid.
	func height_at(x: float, y: float) -> float:
		var fx := x / cell
		var fy := y / cell
		if fx < 0.0 or fy < 0.0 or fx >= nx - 1 or fy >= ny - 1:
			return 0.0
		var i := int(fx)
		var j := int(fy)
		var tx := fx - i
		var ty := fy - j
		var k := j * nx + i
		var h00 := height[k]
		var h10 := height[k + 1]
		var h01 := height[k + nx]
		var h11 := height[k + nx + 1]
		return (h00 * (1.0 - tx) + h10 * tx) * (1.0 - ty) + (h01 * (1.0 - tx) + h11 * tx) * ty

	## [height, how fast it rises under something moving at vx, vy, dh/dx,
	## dh/dy] (CarPhysics' ground: the first two are what ground_at gives).
	func ground(x: float, y: float, vx: float, vy: float) -> PackedFloat64Array:
		var fx := x / cell
		var fy := y / cell
		if fx < 0.0 or fy < 0.0 or fx >= nx - 1 or fy >= ny - 1:
			return PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
		var i := int(fx)
		var j := int(fy)
		var tx := fx - i
		var ty := fy - j
		var k := j * nx + i
		var h00 := height[k]
		var h10 := height[k + 1]
		var h01 := height[k + nx]
		var h11 := height[k + nx + 1]
		var h := (h00 * (1.0 - tx) + h10 * tx) * (1.0 - ty) + (h01 * (1.0 - tx) + h11 * tx) * ty
		var gx := ((h10 - h00) * (1.0 - ty) + (h11 - h01) * ty) / cell
		var gy := ((h01 - h00) * (1.0 - tx) + (h11 - h10) * tx) / cell
		# Kerbs: a ridged, raised strip, so each wheel that runs over one is
		# kicked up and down (bilinear share of kerb cells, so it ramps in).
		var m00 := 1.0 if surface[k] == KERB else 0.0
		var m10 := 1.0 if surface[k + 1] == KERB else 0.0
		var m01 := 1.0 if surface[k + nx] == KERB else 0.0
		var m11 := 1.0 if surface[k + nx + 1] == KERB else 0.0
		if kerb_bumps and m00 + m10 + m01 + m11 > 0.0:
			var m := (m00 * (1.0 - tx) + m10 * tx) * (1.0 - ty) + (m01 * (1.0 - tx) + m11 * tx) * ty
			var mx := ((m10 - m00) * (1.0 - ty) + (m11 - m01) * ty) / cell
			var my := ((m01 - m00) * (1.0 - tx) + (m11 - m10) * tx) / cell
			var w := TAU / KERB_WAVE
			# three plane waves 60 degrees apart: 3 - sum(cos) runs 0..4.5
			var r := 3.0
			var rgx := 0.0
			var rgy := 0.0
			for d in KERB_DIRS:
				var ph: float = (x * d.x + y * d.y) * w
				r -= cos(ph)
				rgx += sin(ph) * w * d.x
				rgy += sin(ph) * w * d.y
			var bump := KERB_LIFT + KERB_RIPPLE * r / 4.5
			h += m * bump
			gx += mx * bump + m * KERB_RIPPLE * rgx / 4.5
			gy += my * bump + m * KERB_RIPPLE * rgy / 4.5
		return PackedFloat64Array([h, gx * vx + gy * vy, gx, gy])

	## Grip against carpet: ASPHALT_GRIP on asphalt, less on kerbs and grass
	## (nearest cell).
	func grip_at(x: float, y: float) -> float:
		var c := _code(x, y)
		return ASPHALT_GRIP * (GRASS_GRIP if c == 0 else KERB_GRIP if c == KERB else 1.0)

	## Lateral grip a tyre keeps while it spins here.
	func spin_grip_at(x: float, y: float) -> float:
		return GRASS_SPIN if _grass(x, y) else 0.75

	## Extra factor on the front tyres' grip (on top of grip_at).
	func front_grip_at(_x: float, _y: float) -> float:
		return ASPHALT_FRONT

	## Extra rolling drag (share of the car's weight) on grass.
	func drag_at(x: float, y: float) -> float:
		return GRASS_DRAG if _grass(x, y) else 0.0

	func _grass(x: float, y: float) -> bool:
		return _code(x, y) == 0

	func _code(x: float, y: float) -> int:
		var i := int(round(x / cell))
		var j := int(round(y / cell))
		if i < 0 or j < 0 or i >= nx or j >= ny:
			return 0
		return surface[j * nx + i]


## The track at `path` (its track.json), loaded once and kept.
static func open(path: String):
	if _cache.has(path):
		return _cache[path]
	var t = new()
	if not t._load(path):
		return null
	_cache[path] = t
	return t


func _load(path: String) -> bool:
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (data is Dictionary) or not (data.get("outdoor") is Dictionary):
		push_warning("Not an outdoor track: %s" % path)
		return false
	meta = data
	dir = path.get_base_dir()
	var o: Dictionary = data.outdoor
	terrain = Terrain.new()
	terrain.cell = float(o.grid)
	terrain.nx = int(o.nx)
	terrain.ny = int(o.ny)
	terrain.kerb_bumps = bool(o.get("kerb_bumps", true))
	var count := terrain.nx * terrain.ny
	terrain.height = FileAccess.get_file_as_bytes(dir.path_join("height.bin")).to_float32_array()
	terrain.surface = FileAccess.get_file_as_bytes(dir.path_join("surface.bin"))
	_field_grid = FileAccess.get_file_as_bytes(dir.path_join("field.bin")).to_float32_array()
	if terrain.height.size() != count or terrain.surface.size() != count or _field_grid.size() != count:
		push_warning("Outdoor track data is the wrong size in %s" % dir)
		return false
	return true


## The track's entry for menus and _build_world (TrackLoader's shape, plus
## "outdoor": the path of its track.json and "outline" for maps).
static func entry(path: String, data: Dictionary) -> Dictionary:
	var outline: Array = []
	for loop in data.get("outline", []):
		var pts := PackedVector2Array()
		for p in loop:
			pts.append(Vector2(float(p[0]), float(p[1])))
		outline.append(pts)
	return {
		"name": str(data.get("name", "Outdoor track")),
		"trackLength": float(data.get("trackLength", 40.0)),
		"trackWidth": float(data.get("trackWidth", 50.0)),
		"rostrum": "bottom",
		"directionArrow": null,
		"pieces": [],
		"outdoor": path,
		"outline": outline,
		"start_line": data.get("start_line"),
		"id": "",
		"owner": "",
		"official": true,
		"club": str(data.get("club", "")),
		"updated": "",
	}


## Colliders, start line and grid pose as a TrackGeometry.Built (no pipes or
## markers; the outline is drawn as "pipes" on maps).
func built() -> TrackGeometry.Built:
	var b := TrackGeometry.Built.new()
	var segs := PackedFloat64Array()
	for c in meta.get("colliders", []):
		segs.append_array(PackedFloat64Array([float(c[0]), float(c[1]), float(c[2]), float(c[3]), float(c[4])]))
	b.segments = segs
	var sl: Dictionary = meta.start_line
	b.has_start_line = true
	b.line_ax = float(sl.a[0])
	b.line_ay = float(sl.a[1])
	b.line_bx = float(sl.b[0])
	b.line_by = float(sl.b[1])
	b.line_dx = cos(float(sl.dir))
	b.line_dy = sin(float(sl.dir))
	b.line_cx = (b.line_ax + b.line_bx) / 2.0
	b.line_cy = (b.line_ay + b.line_by) / 2.0
	b.start_x = float(meta.start.pos[0])
	b.start_y = float(meta.start.pos[1])
	b.start_heading = float(meta.start.heading)
	b.release_back = float(meta.get("release_back", -1.0))
	b.grid_marks = meta.get("grid", [])
	return b


## The marshal's distance field, ready (no build needed).
func lane_field() -> LaneLine:
	var f := LaneLine.new()
	f.x0 = 0.0
	f.y0 = 0.0
	f.nx = terrain.nx
	f.ny = terrain.ny
	f.grid = _field_grid
	f.is_built = true
	return f


## Where the drivers stand: {x, y, facing, span} like
## TrackGeometry.rostrum_placement, plus the deck's height.
func rostrum() -> Dictionary:
	var r: Dictionary = meta.rostrum
	return {"x": float(r.pos[0]), "y": float(r.pos[1]), "facing": float(r.facing), "span": 6.0, "deck": float(r.deck), "eye_raise": float(r.get("eye_raise", 0.0))}


## The scenery, placed in the track frame.
func scene() -> Node3D:
	var o: Dictionary = meta.outdoor
	var packed = load(dir.path_join(str(o.glb)))
	if packed == null:
		push_warning("Could not load the scenery for %s" % meta.get("name", dir))
		return Node3D.new()
	var node: Node3D = packed.instantiate()
	var s := float(o.glb_scale)
	node.scale = Vector3(s, s, s)
	node.position = Vector3(float(o.glb_offset[0]), float(o.glb_offset[1]), float(o.glb_offset[2]))
	return node
