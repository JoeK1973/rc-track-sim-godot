## Broad phase for the car's collisions (new in the Godot port; the web sim
## tests every collider every step, which is too slow in GDScript at 500 Hz).
##
## The track is split into 0.5 m cells; each cell lists the colliders whose
## inflated bounds overlap it, in the web sim's order (segments, then circles).
## `near()` returns the list for the car's cell. The margin covers the car's
## hit circles (0.235 m from its centre) plus far more than one step of travel,
## so the result is the same as testing everything.
extends RefCounted

const CELL := 0.5
const MARGIN := 0.45

var segments := PackedFloat64Array()
var circles := PackedFloat64Array()
var seg_count := 0
var x0 := 0.0
var y0 := 0.0
var nx := 1
var ny := 1
var cells: Array = [] # Array[PackedInt32Array]
var _all := PackedInt32Array()
## Other drivers' cars (online): circles after the track's, tested everywhere.
var _static_circles := PackedFloat64Array()
var _dynamic := PackedInt32Array()
## Corner markers the cars drive over: x, y pairs (CarPhysics.ground_at).
var bumps := PackedFloat64Array()
## Outdoor tracks: the ground's height, slope and surface (an
## OutdoorTrack.Terrain), or null for a flat hall floor.
var terrain = null


func _init(segs: PackedFloat64Array, circs: PackedFloat64Array, marker_bumps := PackedFloat64Array()) -> void:
	bumps = marker_bumps
	set_colliders(segs, circs)


func set_colliders(segs: PackedFloat64Array, circs: PackedFloat64Array) -> void:
	segments = segs
	circles = circs
	_static_circles = circs
	_dynamic = PackedInt32Array()
	seg_count = segs.size() / 5
	var circle_count := circs.size() / 3
	var min_x := INF
	var min_y := INF
	var max_x := -INF
	var max_y := -INF
	var boxes: Array = [] # [minx, miny, maxx, maxy] per collider, in order
	for i in seg_count:
		var k := i * 5
		var r := segs[k + 4] + MARGIN
		var b := [minf(segs[k], segs[k + 2]) - r, minf(segs[k + 1], segs[k + 3]) - r,
			maxf(segs[k], segs[k + 2]) + r, maxf(segs[k + 1], segs[k + 3]) + r]
		boxes.append(b)
	for i in circle_count:
		var k := i * 3
		var r := circs[k + 2] + MARGIN
		boxes.append([circs[k] - r, circs[k + 1] - r, circs[k] + r, circs[k + 1] + r])
	_all = PackedInt32Array()
	for i in boxes.size():
		_all.append(i)
		var b: Array = boxes[i]
		min_x = minf(min_x, b[0])
		min_y = minf(min_y, b[1])
		max_x = maxf(max_x, b[2])
		max_y = maxf(max_y, b[3])
	if boxes.is_empty():
		cells = []
		return
	x0 = min_x
	y0 = min_y
	nx = int(ceil((max_x - min_x) / CELL)) + 1
	ny = int(ceil((max_y - min_y) / CELL)) + 1
	cells = []
	cells.resize(nx * ny)
	for c in cells.size():
		cells[c] = PackedInt32Array()
	for i in boxes.size():
		var b: Array = boxes[i]
		var i0 := clampi(int(floor((b[0] - x0) / CELL)), 0, nx - 1)
		var i1 := clampi(int(floor((b[2] - x0) / CELL)), 0, nx - 1)
		var j0 := clampi(int(floor((b[1] - y0) / CELL)), 0, ny - 1)
		var j1 := clampi(int(floor((b[3] - y0) / CELL)), 0, ny - 1)
		for j in range(j0, j1 + 1):
			for ii in range(i0, i1 + 1):
				var list: PackedInt32Array = cells[j * nx + ii]
				list.append(i)
				cells[j * nx + ii] = list


## Moving circles [x, y, r, ...] (other cars), replacing the last set.
func set_dynamic(dyn: PackedFloat64Array) -> void:
	if dyn.is_empty() and _dynamic.is_empty():
		return
	circles = _static_circles + dyn
	_dynamic = PackedInt32Array()
	var first := seg_count + _static_circles.size() / 3
	for i in dyn.size() / 3:
		_dynamic.append(first + i)


## Colliders that can touch a car centred at (x, y), in order.
func near(x: float, y: float) -> PackedInt32Array:
	var list := _all
	if not cells.is_empty():
		var i := int(floor((x - x0) / CELL))
		var j := int(floor((y - y0) / CELL))
		# Outside every collider's inflated bounds: nothing can be touched,
		# but fall back to everything to stay exact if something odd happens.
		if i >= 0 and j >= 0 and i < nx and j < ny:
			list = cells[j * nx + i]
	if _dynamic.is_empty():
		return list
	return list + _dynamic
