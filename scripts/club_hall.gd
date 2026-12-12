## The indoor hall itself, modelled on the club's real one: blockwork walls, a
## pitched steel roof, and the doors, grills, hoops, painted corner numbers and
## so on in their real places. HallBuilder adds the floor, carpet, barriers,
## rostrum and pits.
##
## The four walls, clockwise as seen from above:
##   C  gable end behind the drivers' rostrum, whichever side the track has it
##   D  long side on the drivers' left as they face the track
##   A  gable end opposite the rostrum
##   B  long side on the drivers' right
##
## The hall's length (C to A) and width come from the track. Everything on the
## walls is real size and placed from the corners and the steel columns, so a
## bigger hall gets more bays of plain wall, not stretched doors.
##
## Nearly everything is merged into one mesh per material: the whole hall is
## about a dozen draw calls.
extends RefCounted

## Too short or narrow for the real hall's features below this (metres): tiny
## tracks stand in a hall this big.
const MIN_LENGTH := 16.0
const MIN_WIDTH := 10.0
## Where the walls of the long sides end and the roof starts.
const EAVES := 6.4
const PITCH := deg_to_rad(15.0)
const MAX_RISE := 5.0

## Courses, floor to door head: nine blocks, then the thin grey course level
## with the door heads. Door lintels stand on top of that.
const DOOR_TOP := 2.1
const LINTEL_TOP := 2.325
## The bay of wall D with two double doors side by side needs this much.
const DOOR_BAY := 4.2
const BAY := 4.0
const DOUBLE_DOOR := 1.6 # with its frame
const SINGLE_DOOR := 1.04
const DOOR_GAP := 0.6

const SAGE := Color8(0x8f, 0x9b, 0x7f)
const STEEL := Color8(0x6a, 0x6e, 0x64)
const PALE_STEEL := Color8(0x97, 0xa0, 0x92)
const LINER := Color8(0xd3, 0xcb, 0xbf)
const FRAME := Color8(0x23, 0x2a, 0x2f)
const OAK := Color8(0xc4, 0x98, 0x66)
const BLACK := Color8(0x17, 0x18, 0x1a)
const WHITE := Color8(0xe8, 0xe8, 0xe4)
const PLASTIC := Color8(0xd9, 0xd6, 0xca)
const STAINLESS := Color8(0xb4, 0xb9, 0xbe)
const SKIRTING := Color8(0x33, 0x25, 0x25)
const RED := Color8(0xb8, 0x22, 0x26)
const GREEN := Color8(0x14, 0x6b, 0x3c)

## Length of the hall from the rostrum wall to the far gable, its width, and
## the height of the ridge.
var length := 0.0
var width := 0.0
var ridge := 0.0
## Distances from the rostrum wall of the corners and the columns between.
var bays: Array[float] = []

## A frame for each wall: origin at its left-hand bottom corner as seen from
## inside the hall, x along it to the right, y up, z into the hall.
var wall_a: Transform3D
var wall_b: Transform3D
var wall_c: Transform3D
var wall_d: Transform3D

## Set before building: the hoop behind the rostrum is folded up, clear of the
## drivers' heads.
var hoop_folded := false
## Stretches of each wall, along it, where nothing can stand: its doors.
var keep_clear := {}

var _parent: Node3D
var _roof_layer := 1
var _materials := {}
var _batches := {}
var _shapes := {}
var _door_bay := true


## How high the ridge of a hall this wide is.
static func ridge_height(hall_width: float) -> float:
	return EAVES + minf(MAX_RISE, hall_width / 2.0 * tan(PITCH))


## bounds: {minX, maxX, minZ, maxZ}; facing: the way the drivers look (radians,
## from +x towards +z). track: for the sketch on the whiteboard.
func build(parent: Node3D, bounds: Dictionary, facing: float, noise: Texture2D, roof_layer: int, track, track_length: float, track_width: float) -> void:
	_parent = parent
	_roof_layer = roof_layer
	var f := Vector3(roundf(cos(facing)), 0, roundf(sin(facing)))
	var r := Vector3(-f.z, 0, f.x)
	var size := Vector3(bounds.maxX - bounds.minX, 0, bounds.maxZ - bounds.minZ)
	var centre := Vector3((bounds.minX + bounds.maxX) / 2.0, 0, (bounds.minZ + bounds.maxZ) / 2.0)
	length = absf(f.dot(size))
	width = absf(r.dot(size))
	ridge = ridge_height(width)
	var ahead := f * (length / 2.0)
	var right := r * (width / 2.0)
	wall_a = Transform3D(Basis(r, Vector3.UP, -f), centre + ahead - right)
	wall_b = Transform3D(Basis(-f, Vector3.UP, -r), centre + ahead + right)
	wall_c = Transform3D(Basis(-r, Vector3.UP, f), centre - ahead + right)
	wall_d = Transform3D(Basis(f, Vector3.UP, r), centre - ahead - right)

	keep_clear = {wall_a: [], wall_b: [], wall_c: [], wall_d: []}

	# Columns: five bays like the real hall, more if it's longer. The second
	# bay from the rostrum end is the one with the two double doors. Shorter
	# halls have fewer bays, and leave out what no longer fits.
	var count := maxi(5, roundi((length - DOOR_BAY) / BAY) + 1)
	if length < MIN_LENGTH:
		count = clampi(int((length - DOOR_BAY) / 2.6) + 1, 3, 5)
	_door_bay = length >= DOOR_BAY + 3.6
	if not _door_bay:
		count = 2
	var plain := (length - DOOR_BAY) / (count - 1) if _door_bay else length / 2.0
	bays = [0.0]
	for i in count:
		bays.append(bays[i] + (DOOR_BAY if i == 1 and _door_bay else plain))

	_make_materials(noise)
	_make_shapes()
	_build_walls()
	_build_roof()
	_build_wall_a()
	_build_wall_b()
	_build_wall_c()
	_build_wall_d(track, track_length, track_width)
	_commit()


# --- The shell ---------------------------------------------------------------

func _build_walls() -> void:
	# Long sides, in strips so the lamps by the columns light the wall.
	for side in [wall_b, wall_d]:
		var on_d: bool = side == wall_d
		var id := 3.0 if on_d else 1.0
		for i in bays.size() - 1:
			var from := bays[i] if on_d else length - bays[i + 1]
			var to := bays[i + 1] if on_d else length - bays[i]
			# Wall D's first bay is drilled for climbing holds.
			var drilled := 1.0 if on_d and i == 0 else 0.0
			var mid := (from + to) / 2.0
			_wall_strip(side, from, mid, EAVES, EAVES, id, drilled, 0.0 if from < 0.01 else 1.0, 0.0)
			_wall_strip(side, mid, to, EAVES, EAVES, id, drilled, 0.0, 0.0 if to > length - 0.01 else 1.0)
			if from > 0.01:
				_column(side, from, EAVES - 0.4)
		_box("matte", side, SAGE, Vector3(length / 2.0, EAVES - 0.5, 0.03), Vector3(length, 0.16, 0.06))
		_skirting(side, length)

	# Gables: an odd number of bays, so the hoop is in the middle of one.
	var gable_bays := maxi(3, int(width / 5.0) / 2 * 2 + 1) if width >= 6.0 else 1
	for side in [wall_a, wall_c]:
		var id := 0.0 if side == wall_a else 2.0
		var edges: Array[float] = []
		for i in gable_bays + 1:
			edges.append(width * i / gable_bays)
		edges.insert(gable_bays / 2 + 1, width / 2.0)
		for i in edges.size() - 1:
			_wall_strip(side, edges[i], edges[i + 1], _roof_at(edges[i]), _roof_at(edges[i + 1]), id, 1.0 if side == wall_c else 0.0, 0.0, 0.0)
		for i in range(1, gable_bays):
			_column(side, width * i / gable_bays, _roof_at(width * i / gable_bays) - 0.2)
		_box("matte", side, SAGE, Vector3(width / 2.0, EAVES - 0.7, 0.035), Vector3(width, 0.2, 0.07))
		_skirting(side, width)
		# Two small dark vents, high up under the rafters.
		for u in [width * 0.22, width * 0.78]:
			_box("matte", side, PLASTIC, Vector3(u, EAVES - 0.35, 0.02), Vector3(0.48, 0.46, 0.04))
			_box("matte", side, Color8(0x24, 0x27, 0x2c), Vector3(u, EAVES - 0.35, 0.03), Vector3(0.41, 0.39, 0.04))


## Height of the liner sheets above a point this far across the hall.
func _roof_at(across: float) -> float:
	return EAVES + (ridge - EAVES) * (1.0 - absf(2.0 * across / width - 1.0))


## Blockwork from u0 to u1 along a wall, with its top at h0 and h1.
func _wall_strip(side: Transform3D, u0: float, u1: float, h0: float, h1: float, id: float, drilled: float, lamp0: float, lamp1: float) -> void:
	var b := _batch("wall", false)
	var first: int = b.verts.size()
	for p in [[u0, 0.0, lamp0], [u0, h0, lamp0], [u1, h1, lamp1], [u1, 0.0, lamp1]]:
		b.verts.append(side * Vector3(p[0], p[1], 0))
		b.normals.append(side.basis.z)
		b.colours.append(Color(0, drilled, p[2], 1))
		b.uvs.append(Vector2(p[0], p[1]))
		b.uv2s.append(Vector2(id, 0))
	for i in [0, 1, 2, 0, 2, 3]:
		b.indices.append(first + i)


## Grey bricks on end over an opening.
func _lintel(side: Transform3D, u0: float, u1: float) -> void:
	var b := _batch("wall", false)
	var first: int = b.verts.size()
	for p in [Vector2(u0, DOOR_TOP), Vector2(u0, LINTEL_TOP), Vector2(u1, LINTEL_TOP), Vector2(u1, DOOR_TOP)]:
		b.verts.append(side * Vector3(p.x, p.y, 0.004))
		b.normals.append(side.basis.z)
		b.colours.append(Color(1, 0, 0, 1))
		b.uvs.append(Vector2(p.x - u0, p.y))
		b.uv2s.append(Vector2(5.0 + u0, 0))
	for i in [0, 1, 2, 0, 2, 3]:
		b.indices.append(first + i)


func _column(side: Transform3D, u: float, top: float) -> void:
	_box("matte", side, SAGE, Vector3(u, top / 2.0, 0.045), Vector3(0.16, top, 0.09))
	_box("matte", side, Color8(0x4a, 0x2c, 0x24), Vector3(u, 0.05, 0.05), Vector3(0.2, 0.1, 0.11))


func _skirting(side: Transform3D, long: float) -> void:
	_box("matte", side, SKIRTING, Vector3(long / 2.0, 0.055, 0.012), Vector3(long, 0.11, 0.024))


func _build_roof() -> void:
	var rise := ridge - EAVES
	var slope := Vector2(width / 2.0, rise).length()
	# A frame for each slope: x along the hall, y out through the roof, z up
	# the slope from the eaves. The right-hand one runs back from the far end.
	var up_left := Vector3(0, rise, width / 2.0).normalized()
	var up_right := Vector3(0, rise, -width / 2.0).normalized()
	var left := wall_d * Transform3D(Basis(Vector3.RIGHT, up_left.cross(Vector3.RIGHT), up_left), Vector3(0, EAVES, 0))
	var right := wall_d * Transform3D(Basis(Vector3.LEFT, up_right.cross(Vector3.LEFT), up_right), Vector3(length, EAVES, width))
	const PURLIN := 0.15
	const RAFTER := 0.36
	var purlins := maxi(4, roundi(slope / 1.15))
	var lamps := maxi(1, roundi(slope / 5.5))
	for s in 2:
		var t: Transform3D = [left, right][s]
		_sheet(t, 0.0, 0.0, length, slope, 0.0, LINER, 1.0)
		# Purlins, with a pair either side of the ridge.
		var at: Array[float] = [slope - 0.22]
		for i in purlins:
			at.append((slope - 0.22) * (i + 0.25) / purlins)
		for z in at:
			_roof_box(t, STEEL, Vector3(length / 2.0, -PURLIN / 2.0, z), Vector3(length, PURLIN, 0.055))
		for i in bays.size() - 1:
			var x0 := bays[i] if s == 0 else length - bays[i + 1]
			var x1 := bays[i + 1] if s == 0 else length - bays[i]
			var mid := (x0 + x1) / 2.0
			# Rooflights between the purlins on both slopes, and a joint.
			_sheet(t, mid - 0.95, slope * 0.36, mid + 0.05, slope * 0.8, -0.015, Color8(0xa2, 0xa1, 0x9a), 0.5)
			for x in [mid - 0.97, mid + 0.07]:
				_roof_box(t, STEEL, Vector3(x, -0.02, slope * 0.58), Vector3(0.04, 0.04, slope * 0.44))
			_roof_box(t, STEEL, Vector3(mid + 0.6, -PURLIN - 0.01, slope / 2.0), Vector3(0.02, 0.02, slope))
		# Portal frames: I-beams with a haunch at the eaves, paler on the gables.
		for i in bays.size():
			var v := clampf(bays[i], 0.1, length - 0.1)
			var x := v if s == 0 else length - v
			var gable := i == 0 or i == bays.size() - 1
			var paint := PALE_STEEL if gable else STEEL
			_roof_box(t, paint, Vector3(x, -PURLIN - RAFTER / 2.0, slope / 2.0), Vector3(0.14 if gable else 0.03, RAFTER, slope))
			for y in [-PURLIN - 0.01, -PURLIN - RAFTER]:
				_roof_box(t, paint, Vector3(x, y, slope / 2.0), Vector3(0.18, 0.02, slope))
			if gable:
				continue
			_bar("roof", t, paint, Vector3(x, -PURLIN - RAFTER - 0.3, 0.0), Vector3(x, -PURLIN - RAFTER, 1.5), Vector2(0.18, 0.02))
			_roof_box(t, paint, Vector3(x, -PURLIN - RAFTER - 0.1, 0.35), Vector3(0.03, 0.24, 0.7))
			# Lamps under the frames: a pair of LED panels on the ridge (shared
			# between the slopes) and more down each slope.
			if s == 0:
				_lamp(wall_d * Transform3D(Basis(), Vector3(v, ridge - 0.72, width / 2.0)))
			for n in lamps:
				_lamp(t * Transform3D(Basis(), Vector3(x, -PURLIN - RAFTER - 0.12, slope * (n + 0.42) / (lamps + 0.25))))
		# Cross bracing in the two end bays: two crosses up each slope.
		for end in [[bays[0], bays[1]], [bays[bays.size() - 2], bays[bays.size() - 1]]]:
			var x0: float = end[0] if s == 0 else length - end[1]
			var x1: float = end[1] if s == 0 else length - end[0]
			for k in 2:
				var z0 := slope * (0.03 + 0.47 * k)
				var z1 := slope * (0.5 + 0.47 * k)
				_bar("roof", t, STEEL, Vector3(x0, -0.2, z0), Vector3(x1, -0.2, z1), Vector2(0.06, 0.06))
				_bar("roof", t, STEEL, Vector3(x0, -0.27, z1), Vector3(x1, -0.27, z0), Vector2(0.06, 0.06))
	# Movement sensors on the frames, and two balls that never came down.
	for i in range(1, bays.size() - 1):
		var t: Transform3D = left if i % 2 == 1 else right
		var x := bays[i] if i % 2 == 1 else length - bays[i]
		_roof_box(t, WHITE, Vector3(x, -0.62, slope * 0.66), Vector3(0.16, 0.22, 0.12))
	var far := bays[bays.size() - 2]
	_ball(left, Vector3(far - 0.1, -0.36, slope * 0.86), 0.1, Color8(0xb5, 0x2e, 0x42))
	_ball(left, Vector3(far - 0.1, -0.36, slope * 0.74), 0.1, Color8(0xc9, 0xa8, 0x2a))


## Roof sheeting, seen from below.
func _sheet(t: Transform3D, x0: float, z0: float, x1: float, z1: float, y: float, colour: Color, kind: float) -> void:
	var b := _batch("roof", true)
	var first: int = b.verts.size()
	for p in [Vector2(x0, z0), Vector2(x0, z1), Vector2(x1, z1), Vector2(x1, z0)]:
		b.verts.append(t * Vector3(p.x, y, p.y))
		b.normals.append(-t.basis.y)
		b.colours.append(Color(colour, kind))
		b.uvs.append(p)
		b.uv2s.append(Vector2.ZERO)
	for i in [0, 1, 2, 0, 2, 3]:
		b.indices.append(first + i)


func _roof_box(t: Transform3D, colour: Color, pos: Vector3, size: Vector3) -> void:
	_box("roof", t, Color(colour, 0.0), pos, size, true)


func _lamp(t: Transform3D) -> void:
	_roof_box(t, PALE_STEEL, Vector3(0, 0.08, 0), Vector3(0.12, 0.16, 0.12))
	for x in [-0.17, 0.17]:
		_roof_box(t, Color8(0xb8, 0xbc, 0xbe), Vector3(x, 0, 0), Vector3(0.27, 0.06, 0.7))
		_box("glow", t, Color(0.96, 0.98, 1.0, 0.85), Vector3(x, -0.032, 0), Vector3(0.22, 0.012, 0.64), true)


func _ball(t: Transform3D, pos: Vector3, radius: float, colour: Color) -> void:
	_add("roof", t * Transform3D(Basis.from_scale(Vector3.ONE * radius), pos), _shapes.ball, Color(colour, 0.0), true)


# --- What's on the walls -------------------------------------------------------
# The 18 numbered features on the club's photos, clockwise from the hoop
# opposite the drivers.

## Gable opposite the rostrum: 1 hoop, 18 number 4.
func _build_wall_a() -> void:
	_hoop(wall_a, width / 2.0)
	_number(wall_a, "4", 0.45)
	_small_signs(wall_a, width - 0.36, -1.0)


## Long side on the drivers' right: 2 outside door, 3 number 1, 4 slatted
## grill, 5 number 5, 6 mesh grill, 7 double door, 8 number 2.
func _build_wall_b() -> void:
	var door := 0.72 + DOUBLE_DOOR / 2.0
	keep_clear[wall_b].append(Vector2(0.0, door + DOUBLE_DOOR / 2.0 + 0.1))
	_fire_action(wall_b, 0.17)
	_number(wall_b, "1", 0.5)
	_outside_door(wall_b, door)
	_lintel(wall_b, door - DOUBLE_DOOR / 2.0 - 0.05, door + DOUBLE_DOOR / 2.0 + 0.05)
	_exit_light(wall_b, door + 0.1)
	_fire_exit_sign(wall_b, door + 0.1)

	# The middle bay.
	if _door_bay:
		var i := (bays.size() - 1) / 2
		var mid := length - (bays[i] + bays[i + 1]) / 2.0
		_slatted_grill(wall_b, mid)
		_number(wall_b, "5", mid + 0.06)
		_mesh_grill(wall_b, mid)
		_socket(wall_b, mid - 1.1, 0.42, true)

	if length < 5.4:
		return
	keep_clear[wall_b].append(Vector2(length - 0.82 - DOUBLE_DOOR, length))
	door = length - 0.72 - DOUBLE_DOOR / 2.0
	_double_door(wall_b, door)
	_lintel(wall_b, door - DOUBLE_DOOR / 2.0 - 0.05, door + DOUBLE_DOOR / 2.0 + 0.05)
	_exit_light(wall_b, door + 0.05)
	_fire_exit_sign(wall_b, door + 0.05)
	_caged_fitting(wall_b, Vector2(door - 0.65, 2.7))
	_number(wall_b, "2", length - 0.52)
	_fire_action(wall_b, length - 0.2)


## Gable behind the rostrum: 9 hoop, 10 number 3, and the climbing wall.
func _build_wall_c() -> void:
	_small_signs(wall_c, 0.36, 1.0)
	_hoop(wall_c, width / 2.0, hoop_folded)
	_number(wall_c, "3", width - 0.45)
	if width >= 5.0:
		_climbing_holds(wall_c, width - minf(3.4, width / 2.0 - 1.6), width - 0.25, 26, 7)


## Long side on the drivers' left: 11 and 12 double doors, 13 and 14 grills,
## 15 whiteboard, 16 grill, 17 single door.
func _build_wall_d(track, track_length: float, track_width: float) -> void:
	_climbing_holds(wall_d, 0.25, bays[1] - 0.3, 20, 12)
	_socket(wall_d, bays[1] - 0.45, 0.62, true)
	_box("matte", wall_d, PLASTIC, Vector3(bays[1] - 0.46, 1.5, 0.03), Vector3(0.13, 0.13, 0.06))
	_box("matte", wall_d, BLACK, Vector3(bays[1] - 0.27, 1.5, 0.025), Vector3(0.09, 0.12, 0.05))

	var n := bays.size() - 1
	if _door_bay:
		# The two double doors, 60 cm apart, under one long lintel.
		var left := bays[1] + 0.08
		var right := bays[2] - 0.08
		keep_clear[wall_d].append(Vector2(left, right))
		var first := (left + right) / 2.0 - (DOOR_GAP + DOUBLE_DOOR) / 2.0 + 0.04
		var second := first + DOUBLE_DOOR + DOOR_GAP
		var panel := first - DOUBLE_DOOR / 2.0 - left
		_lintel(wall_d, left, right)
		_double_door(wall_d, first)
		_double_door(wall_d, second)
		_box("matte", wall_d, WHITE, Vector3(left + panel / 2.0, DOOR_TOP / 2.0, 0.01), Vector3(panel, DOOR_TOP, 0.03))
		_louvre_grill(wall_d, Vector2(second - 0.35, 2.84))
		_box("matte", wall_d, WHITE, Vector3(second + 0.06, 2.48, 0.035), Vector3(0.38, 0.11, 0.07))
		_box("glow", wall_d, Color(0.85, 0.95, 0.92, 0.11), Vector3(second + 0.06, 2.48, 0.071), Vector3(0.33, 0.07, 0.004))
		_box("glow", wall_d, Color(0.2, 1.0, 0.5, 0.3), Vector3(second + 0.19, 2.45, 0.074), Vector3(0.02, 0.012, 0.004))
		_disc(wall_d, WHITE, Vector3(second + 0.62, 2.62, 0.0), 0.065, 0.06)
		_disc(wall_d, WHITE, Vector3(second + 0.62, 2.62, 0.0), 0.05, 0.09)

	if n >= 5:
		# Next bay: a grill over a bricked-up opening, a switch, a dark vent up high.
		var w := bays[3] - bays[2]
		_louvre_grill(wall_d, Vector2(bays[2] + w * 0.62, 2.96))
		_lintel(wall_d, bays[2] + w * 0.42, bays[2] + w * 0.9)
		_socket(wall_d, bays[2] + 0.3, 1.4, false)
		_box("matte", wall_d, PLASTIC, Vector3(bays[2] + w * 0.55, 4.6, 0.02), Vector3(0.8, 0.6, 0.04))
		_box("matte", wall_d, Color8(0x2b, 0x2d, 0x30), Vector3(bays[2] + w * 0.55, 4.6, 0.03), Vector3(0.72, 0.52, 0.04))

	if n >= 4:
		# Last bay but one: the whiteboard, with a grill above.
		var board := (bays[n - 2] + bays[n - 1]) / 2.0 - 0.1
		_whiteboard(wall_d, board, track, track_length, track_width)
		_louvre_grill(wall_d, Vector2(board + 0.15, 2.9))
		_socket(wall_d, bays[n - 2] - 0.2, 1.3, false)

	# Last bay: the single door, right beside the column, then a caged fitting.
	var door := bays[n - 1] + 0.1 + SINGLE_DOOR / 2.0
	keep_clear[wall_d].append(Vector2(bays[n - 1], door + SINGLE_DOOR / 2.0 + 0.2))
	_single_door(wall_d, door)
	_lintel(wall_d, door - SINGLE_DOOR / 2.0, door + SINGLE_DOOR / 2.0 + 0.08)
	_box("matte", wall_d, BLACK, Vector3(door + SINGLE_DOOR / 2.0 + 0.12, 1.5, 0.03), Vector3(0.09, 0.14, 0.06))
	if length - door < 1.3:
		return
	_box("matte", wall_d, Color8(0x8d, 0x8c, 0x84), Vector3(door + 1.0, 2.36, 0.04), Vector3(0.12, 0.17, 0.08))
	_caged_fitting(wall_d, Vector2(length - 0.75, 3.75))


func _door_frame(side: Transform3D, u: float, wide: float) -> void:
	const T := 0.07
	for x in [u - wide / 2.0 + T / 2.0, u + wide / 2.0 - T / 2.0]:
		_box("satin", side, FRAME, Vector3(x, DOOR_TOP / 2.0, 0.035), Vector3(T, DOOR_TOP, 0.07))
	_box("satin", side, FRAME, Vector3(u, DOOR_TOP - T / 2.0, 0.035), Vector3(wide - 2 * T, T, 0.07))
	# The dark gap round the leaves.
	_box("matte", side, BLACK, Vector3(u, DOOR_TOP / 2.0, 0.015), Vector3(wide - T, DOOR_TOP - T, 0.03))


## Oak double door in a dark frame: two long narrow windows in each leaf, one
## above the other, push plates in the middle and steel kick plates.
func _double_door(side: Transform3D, u: float) -> void:
	_door_frame(side, u, DOUBLE_DOOR)
	var leaf := DOUBLE_DOOR / 2.0 - 0.07 - 0.005
	for s in [-1.0, 1.0]:
		var cu: float = u + s * (leaf / 2.0 + 0.003)
		_box("oak", side, OAK, Vector3(cu, 1.018, 0.028), Vector3(leaf, 2.016, 0.03))
		_box("metal", side, STAINLESS, Vector3(cu, 0.085, 0.044), Vector3(leaf - 0.01, 0.15, 0.006))
		var wu: float = u + s * 0.205
		for win in [[1.2, 1.88], [0.24, 0.94]]:
			var h: float = win[1] - win[0]
			var y: float = (win[0] + win[1]) / 2.0
			_box("oak", side, OAK.lightened(0.12), Vector3(wu, y, 0.034), Vector3(0.145, h + 0.035, 0.028))
			_box("satin", side, Color8(0x1b, 0x22, 0x29), Vector3(wu, y, 0.037), Vector3(0.11, h, 0.028))
		_box("metal", side, Color8(0x8b, 0x7f, 0x72), Vector3(u + s * 0.062, 1.16, 0.044), Vector3(0.07, 0.46, 0.006))
	_disc(side, STAINLESS, Vector3(u + 0.06, 0.82, 0.04), 0.025, 0.02, "metal")


## Dark double door to the outside: steel, two tall panels, push bars.
func _outside_door(side: Transform3D, u: float) -> void:
	_door_frame(side, u, DOUBLE_DOOR)
	var navy := Color8(0x34, 0x40, 0x4c)
	var leaf := DOUBLE_DOOR / 2.0 - 0.07 - 0.005
	for s in [-1.0, 1.0]:
		var cu: float = u + s * (leaf / 2.0 + 0.003)
		_box("satin", side, navy, Vector3(cu, 1.018, 0.022), Vector3(leaf, 2.016, 0.03))
		# A raised rim round each leaf leaves a tall sunk panel.
		for x in [-1.0, 1.0]:
			_box("satin", side, navy, Vector3(cu + x * (leaf / 2.0 - 0.06), 1.018, 0.033), Vector3(0.12, 2.016, 0.034))
		for y in [0.11, 1.93]:
			_box("satin", side, navy, Vector3(cu, y, 0.033), Vector3(leaf - 0.24, 0.2, 0.034))
		_box("metal", side, STAINLESS.darkened(0.25), Vector3(cu, 1.0, 0.085), Vector3(leaf - 0.14, 0.035, 0.03))
		for x in [-1.0, 1.0]:
			_box("metal", side, STAINLESS.darkened(0.25), Vector3(cu + x * (leaf / 2.0 - 0.08), 1.0, 0.065), Vector3(0.05, 0.08, 0.06))
		_box("matte", side, GREEN, Vector3(cu, 1.12, 0.041), Vector3(0.24, 0.05, 0.006))


## Plain oak leaf, no window.
func _single_door(side: Transform3D, u: float) -> void:
	_door_frame(side, u, SINGLE_DOOR)
	var leaf := SINGLE_DOOR - 0.15
	_box("oak", side, OAK, Vector3(u, 1.018, 0.028), Vector3(leaf, 2.016, 0.03))
	_box("metal", side, STAINLESS, Vector3(u, 0.085, 0.044), Vector3(leaf - 0.01, 0.15, 0.006))
	_box("metal", side, STAINLESS, Vector3(u + leaf / 2.0 - 0.08, 1.02, 0.044), Vector3(0.045, 0.2, 0.006))
	_box("metal", side, STAINLESS, Vector3(u + leaf / 2.0 - 0.13, 1.04, 0.085), Vector3(0.13, 0.02, 0.02))
	_box("metal", side, STAINLESS, Vector3(u + leaf / 2.0 - 0.08, 1.04, 0.065), Vector3(0.02, 0.02, 0.05))


## The black numbers painted on the blocks, one course high.
func _number(side: Transform3D, text: String, u: float) -> void:
	_text(side, text, BLACK, Vector3(u, 1.6875, 0.005), 0.23)


## Basketball hoop: clear backboard in a black frame on a folding bracket.
## Folded, the whole thing is up the wall with the board close against it.
func _hoop(side: Transform3D, u: float, folded := false) -> void:
	var t := side * Transform3D(Basis(), Vector3(u, 0.95 if folded else 0.0, 0))
	const W := 1.4
	const LOW := 2.95
	const HIGH := 3.75
	var Z := 0.2 if folded else 0.62
	var mid := (LOW + HIGH) / 2.0
	var pad := Color8(0x2c, 0x31, 0x37)
	for s in [-1.0, 1.0]:
		_box("satin", t, BLACK, Vector3(s * (W / 2.0 - 0.02), mid, Z), Vector3(0.04, HIGH - LOW, 0.04), true)
		# The bracket: rails on the wall, rails behind the board, arms between.
		_box("satin", t, BLACK, Vector3(s * 0.22, 3.5, 0.03), Vector3(0.06, 0.95, 0.06), true)
		_box("satin", t, BLACK, Vector3(s * 0.22, 3.43, Z - 0.05), Vector3(0.05, 0.8, 0.05), true)
		for y in [3.2, 3.7]:
			_bar("satin", t, BLACK, Vector3(s * 0.22, y + 0.12, 0.05), Vector3(s * 0.22, y, Z - 0.05), Vector2(0.04, 0.05), true)
		# Target square, and the pads on the bottom corners.
		_box("satin", t, BLACK, Vector3(s * 0.28, 3.31, Z), Vector3(0.04, 0.42, 0.03), true)
		_box("satin", t, pad, Vector3(s * (W / 2.0 - 0.01), LOW + 0.07, Z), Vector3(0.07, 0.16, 0.08), true)
	_box("satin", t, BLACK, Vector3(0, HIGH - 0.02, Z), Vector3(W, 0.04, 0.04), true)
	_box("satin", t, pad, Vector3(0, LOW + 0.02, Z), Vector3(W + 0.06, 0.06, 0.07), true)
	for y in [3.1, 3.52]:
		_box("satin", t, BLACK, Vector3(0, y, Z), Vector3(0.6, 0.04, 0.03), true)
	_box("satin", t, BLACK, Vector3(0, 3.84, Z - 0.06), Vector3(0.5, 0.04, 0.04), true)
	_box("satin", t, BLACK, Vector3(0, 3.45, Z - 0.06), Vector3(0.07, 0.75, 0.04), true)
	_box("clear", t, Color(0.85, 0.9, 0.95, 0.1), Vector3(0, mid, Z), Vector3(W - 0.08, HIGH - LOW - 0.06, 0.008), true)
	# Rim and net.
	const RIM := 0.228
	var yellow := Color8(0xff, 0xd2, 0x24)
	var hoop := Vector3(0, 3.05, Z + 0.11 + RIM)
	_box("satin", t, yellow, Vector3(0, 3.04, Z + 0.06), Vector3(0.16, 0.1, 0.1), true)
	const SIDES := 24
	for i in SIDES:
		var a := TAU * i / SIDES
		var b := TAU * (i + 1) / SIDES
		_bar("satin", t, yellow, hoop + Vector3(cos(a), 0, sin(a)) * RIM, hoop + Vector3(cos(b), 0, sin(b)) * RIM, Vector2(0.02, 0.02), true)
	const STRANDS := 12
	const ROWS := 5
	var radii := [RIM, 0.2, 0.17, 0.145, 0.13, 0.14]
	for k in ROWS:
		for i in STRANDS:
			for dir in [-0.5, 0.5]:
				var a := TAU * (i + 0.5 * (k % 2)) / STRANDS
				var b: float = a + dir * TAU / STRANDS
				_bar("matte", t, WHITE,
					hoop + Vector3(cos(a) * radii[k], -0.43 * k / ROWS, sin(a) * radii[k]),
					hoop + Vector3(cos(b) * radii[k + 1], -0.43 * (k + 1) / ROWS, sin(b) * radii[k + 1]), Vector2(0.007, 0.007), true)


## Stainless plate with two columns of seven slots.
func _slatted_grill(side: Transform3D, u: float) -> void:
	const Y := 2.64
	_box("metal", side, STAINLESS, Vector3(u, Y, 0.008), Vector3(0.68, 0.62, 0.016))
	for c in [-0.155, 0.155]:
		for r in 7:
			var y := Y + (r - 3) * 0.077
			_box("matte", side, BLACK, Vector3(u + c, y, 0.011), Vector3(0.24, 0.034, 0.016))
			for e in [-0.12, 0.12]:
				_disc(side, BLACK, Vector3(u + c + e, y, 0.003), 0.017, 0.016)
	for x in [-0.31, 0.31]:
		for y in [-0.28, 0.28]:
			_disc(side, Color8(0x70, 0x74, 0x78), Vector3(u + x, Y + y, 0.009), 0.006, 0.01)


## Expanded-metal grill at floor level in a wooden frame.
func _mesh_grill(side: Transform3D, u: float) -> void:
	const W := 0.74
	const H := 0.54
	var wood := Color8(0x7a, 0x45, 0x27)
	var grey := Color8(0x86, 0x84, 0x7e)
	for x in [-1.0, 1.0]:
		_box("satin", side, wood, Vector3(u + x * (W / 2.0 - 0.02), H / 2.0, 0.03), Vector3(0.04, H, 0.06))
		_box("satin", side, Color8(0x3a, 0x3f, 0x47), Vector3(u + x * (W / 2.0 - 0.065), H / 2.0, 0.02), Vector3(0.05, H - 0.08, 0.04))
		_box("matte", side, grey, Vector3(u + x * (W / 2.0 - 0.1), H / 2.0, 0.02), Vector3(0.025, H - 0.08, 0.03))
	for y in [0.02, H - 0.02]:
		_box("satin", side, wood, Vector3(u, y, 0.03), Vector3(W, 0.04, 0.06))
	for y in [0.055, H - 0.055]:
		_box("matte", side, grey, Vector3(u, y, 0.02), Vector3(W - 0.18, 0.03, 0.03))
	# The mesh itself: a texture that repeats every 16 cm.
	var b := _batch("mesh", false)
	var first: int = b.verts.size()
	for p in [Vector2(-1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1)]:
		var at := Vector2(p.x * (W / 2.0 - 0.09), p.y * (H / 2.0 - 0.04))
		b.verts.append(side * Vector3(u + at.x, H / 2.0 + at.y, 0.03))
		b.normals.append(side.basis.z)
		b.colours.append(grey)
		b.uvs.append(at / 0.16)
		b.uv2s.append(Vector2.ZERO)
	for i in [0, 1, 2, 0, 2, 3]:
		b.indices.append(first + i)


## Pale grill in two halves with sideways slats; some of them open.
func _louvre_grill(side: Transform3D, centre: Vector2) -> void:
	const W := 0.76
	const H := 0.36
	var pale := Color8(0xb9, 0xbd, 0xbf)
	_box("matte", side, Color8(0x25, 0x28, 0x2c), Vector3(centre.x, centre.y, 0.004), Vector3(W - 0.02, H - 0.02, 0.008))
	for y in [-1.0, 1.0]:
		_box("satin", side, pale, Vector3(centre.x, centre.y + y * (H / 2.0 - 0.015), 0.015), Vector3(W, 0.03, 0.03))
	for x in [-1.0, 0.0, 1.0]:
		_box("satin", side, pale, Vector3(centre.x + x * (W / 2.0 - 0.015), centre.y, 0.014), Vector3(0.03, H, 0.03))
	for half in [-1.0, 1.0]:
		for i in 13:
			var open: bool = half < 0 and i > 5
			_box("satin", side, pale.darkened(0.2) if open else pale, Vector3(centre.x + half * 0.18, centre.y + (i - 6) * 0.0235, 0.014),
				Vector3(0.33, 0.006 if open else 0.014, 0.02))


func _whiteboard(side: Transform3D, u: float, track, track_length: float, track_width: float) -> void:
	const W := 1.3
	const H := 0.86
	const Y := 1.42
	var pink := Color8(0x8c, 0x24, 0x52)
	_box("satin", side, Color8(0xee, 0xf0, 0xf1), Vector3(u, Y, 0.01), Vector3(W - 0.04, H - 0.04, 0.02))
	for s in [-1.0, 1.0]:
		_box("satin", side, pink, Vector3(u + s * (W / 2.0 - 0.015), Y, 0.015), Vector3(0.03, H, 0.03))
		_box("satin", side, pink, Vector3(u, Y + s * (H / 2.0 - 0.015), 0.015), Vector3(W, 0.03, 0.03))
	# Today's track, sketched in marker pen the way round the designer draws it.
	var k := minf((W - 0.3) / track_length, (H - 0.26) / track_width)
	var corner := Vector2(u - track_length * k / 2.0, Y + track_width * k / 2.0)
	var to_board := func(p: Vector2) -> Vector2:
		return corner + Vector2(p.x, -p.y) * k
	var ink := Color8(0x2c, 0x30, 0x3c)
	var edge := [Vector2(0, 0), Vector2(track_length, 0), Vector2(track_length, track_width), Vector2(0, track_width)]
	for i in 4:
		_pen(side, ink.lightened(0.3), to_board.call(edge[i]), to_board.call(edge[(i + 1) % 4]), 0.004)
	for pipe in track.pipes:
		_pen(side, ink, to_board.call(pipe.a), to_board.call(pipe.b), 0.007)


## A line drawn on the wall, or on something standing off it by z.
func _pen(side: Transform3D, colour: Color, a: Vector2, b: Vector2, wide: float, mat := "matte", z := 0.022) -> void:
	if a.distance_to(b) > 0.001:
		_bar(mat, side, colour, Vector3(a.x, a.y, z), Vector3(b.x, b.y, z), Vector2(wide, 0.002))


## Lit exit sign in a wire cage.
func _exit_light(side: Transform3D, u: float) -> void:
	const Y := 2.66
	var white := Color(0.95, 1.0, 1.0, 0.24)
	_box("matte", side, WHITE, Vector3(u, Y, 0.04), Vector3(0.42, 0.22, 0.08))
	_box("glow", side, Color(0.05, 0.68, 0.6, 0.17), Vector3(u, Y, 0.081), Vector3(0.38, 0.18, 0.004))
	_running_man(side, Vector2(u - 0.1, Y), 0.14, white, "glow", 0.085)
	_arrow(side, Vector2(u + 0.03, Y), 0.12, white, "glow", 0.085)
	_box("glow", side, white, Vector3(u + 0.13, Y, 0.084), Vector3(0.06, 0.13, 0.003))
	_cage(side, Vector2(u, Y), Vector3(0.5, 0.3, 0.13), Color8(0xc9, 0xce, 0xce))


func _caged_fitting(side: Transform3D, centre: Vector2) -> void:
	_box("matte", side, PLASTIC, Vector3(centre.x - 0.02, centre.y, 0.05), Vector3(0.15, 0.17, 0.1))
	_disc(side, BLACK, Vector3(centre.x + 0.03, centre.y + 0.02, 0.09), 0.035, 0.03)
	_cage(side, centre, Vector3(0.28, 0.28, 0.18), Color8(0x3c, 0x3b, 0x38))


func _cage(side: Transform3D, centre: Vector2, size: Vector3, colour: Color) -> void:
	const WIRE := 0.005
	var nx := roundi(size.x / 0.035)
	var ny := roundi(size.y / 0.035)
	for i in nx + 1:
		var x := centre.x + size.x * (float(i) / nx - 0.5)
		_box("satin", side, colour, Vector3(x, centre.y, size.z), Vector3(WIRE, size.y, WIRE))
		for s in [-1.0, 1.0]:
			_box("satin", side, colour, Vector3(x, centre.y + s * size.y / 2.0, size.z / 2.0), Vector3(WIRE, WIRE, size.z))
	for j in ny + 1:
		var y := centre.y + size.y * (float(j) / ny - 0.5)
		_box("satin", side, colour, Vector3(centre.x, y, size.z), Vector3(size.x, WIRE, WIRE))
		for s in [-1.0, 1.0]:
			_box("satin", side, colour, Vector3(centre.x + s * size.x / 2.0, y, size.z / 2.0), Vector3(WIRE, WIRE, size.z))


## Green "Fire exit" sign on the lintel.
func _fire_exit_sign(side: Transform3D, u: float) -> void:
	const Y := (DOOR_TOP + LINTEL_TOP) / 2.0
	var cream := Color8(0xd8, 0xdf, 0xb4)
	_box("matte", side, cream, Vector3(u, Y, 0.008), Vector3(0.46, 0.17, 0.008))
	_box("matte", side, GREEN, Vector3(u, Y, 0.01), Vector3(0.45, 0.16, 0.01))
	_text(side, "Fire", cream, Vector3(u - 0.15, Y + 0.037, 0.018), 0.05)
	_text(side, "exit", cream, Vector3(u - 0.15, Y - 0.033, 0.018), 0.05)
	_running_man(side, Vector2(u + 0.05, Y), 0.12, cream, "matte", 0.018)
	_arrow(side, Vector2(u + 0.17, Y), 0.11, cream, "matte", 0.018)


## The running figure on exit signs, this tall, heading left.
func _running_man(side: Transform3D, at: Vector2, height: float, colour: Color, mat: String, z: float) -> void:
	var k := height / 10.0
	var strokes := [
		[Vector2(-1.2, 2.6), Vector2(0.6, -0.8), 2.0], # body
		[Vector2(0.4, -0.6), Vector2(-1.8, -1.9), 1.2], [Vector2(-1.7, -1.6), Vector2(-1.4, -4.4), 1.1], # front leg
		[Vector2(0.6, -0.6), Vector2(1.6, -3.0), 1.2], [Vector2(1.4, -2.8), Vector2(3.8, -3.6), 1.1], # back leg
		[Vector2(-1.2, 2.6), Vector2(-3.4, 1.0), 0.9], [Vector2(-0.6, 2.6), Vector2(2.2, 1.2), 0.9], # arms
	]
	for s in strokes:
		_pen(side, colour, at + (s[0] as Vector2) * k, at + (s[1] as Vector2) * k, s[2] * k, mat, z)
	_box(mat, side, colour, Vector3(at.x - 1.9 * k, at.y + 4.2 * k, z), Vector3(1.7 * k, 1.7 * k, 0.002))


func _arrow(side: Transform3D, at: Vector2, height: float, colour: Color, mat: String, z: float) -> void:
	var tip := at + Vector2(0, -height / 2.0)
	_pen(side, colour, at + Vector2(0, height / 2.0), tip, height * 0.12, mat, z)
	for s in [-1.0, 1.0]:
		_pen(side, colour, tip, tip + Vector2(s * height * 0.28, height * 0.3), height * 0.12, mat, z)


## "Fire action" notice: blue heading, red and green panels.
func _fire_action(side: Transform3D, u: float) -> void:
	_box("matte", side, WHITE, Vector3(u, 1.66, 0.004), Vector3(0.21, 0.36, 0.008))
	_box("matte", side, Color8(0x23, 0x4a, 0x9a), Vector3(u, 1.79, 0.006), Vector3(0.19, 0.06, 0.008))
	for p in [[1.725, RED], [1.67, GREEN], [1.615, GREEN], [1.55, RED]]:
		_box("matte", side, p[1], Vector3(u, p[0], 0.006), Vector3(0.19, 0.045, 0.008))
		_box("matte", side, WHITE, Vector3(u + 0.02, p[0], 0.008), Vector3(0.11, 0.006, 0.008))
	_box("matte", side, WHITE, Vector3(u - 0.03, 1.38, 0.004), Vector3(0.09, 0.13, 0.008))
	_box("matte", side, RED, Vector3(u - 0.03, 1.41, 0.006), Vector3(0.07, 0.05, 0.008))


## Light switch, notice and fire call point beside a corner. dir: 1 at a
## wall's left-hand end, -1 at its right.
func _small_signs(side: Transform3D, u: float, dir: float) -> void:
	_box("metal", side, STAINLESS.darkened(0.3), Vector3(u - dir * 0.2, 1.42, 0.012), Vector3(0.09, 0.09, 0.024))
	_box("matte", side, WHITE, Vector3(u, 1.38, 0.004), Vector3(0.16, 0.24, 0.008))
	_box("matte", side, Color8(0xc0, 0x3a, 0x7c), Vector3(u, 1.285, 0.006), Vector3(0.15, 0.035, 0.008))
	for i in 4:
		_box("matte", side, Color8(0x7c, 0x86, 0x9c), Vector3(u + 0.01, 1.46 - i * 0.035, 0.006), Vector3(0.1, 0.008, 0.008))
	_box("matte", side, RED, Vector3(u, 1.18, 0.025), Vector3(0.1, 0.1, 0.05))
	_box("matte", side, WHITE, Vector3(u, 1.18, 0.027), Vector3(0.055, 0.035, 0.052))


func _socket(side: Transform3D, u: float, y: float, double: bool) -> void:
	_box("metal", side, STAINLESS.darkened(0.25), Vector3(u, y, 0.015), Vector3(0.15 if double else 0.09, 0.09, 0.03))
	if double:
		for x in [-0.038, 0.038]:
			_box("matte", side, WHITE, Vector3(u + x, y - 0.008, 0.018), Vector3(0.045, 0.05, 0.032))
	else:
		_box("matte", side, BLACK, Vector3(u, y, 0.018), Vector3(0.02, 0.035, 0.034))


## Climbing holds, bolted to the drilled blocks from above door height up.
func _climbing_holds(side: Transform3D, u0: float, u1: float, count: int, rng_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var colours := [Color8(0x2b, 0x2d, 0x31), Color8(0x3c, 0x3e, 0x42), Color8(0x9b, 0x96, 0x8a), Color8(0xc2, 0xbd, 0xae), Color8(0x9a, 0x84, 0x3c), Color8(0x6b, 0x67, 0x5d)]
	var columns := int((u1 - u0) / 0.45)
	var used := {}
	for i in count:
		var row := rng.randi_range(2, 14)
		var col := rng.randi_range(0, maxi(0, columns - 1))
		var at := Vector2i(col, row)
		# The holes are in the middle of the blocks, half a block along on
		# every other course.
		var u := (ceilf(u0 / 0.45) + col + (0.5 if row % 2 == 1 else 0.0)) * 0.45
		if used.has(at) or u > u1:
			continue
		used[at] = true
		var r := rng.randf_range(0.035, 0.07)
		var shape := Basis(Vector3(0, 0, 1), rng.randf() * TAU) * Basis.from_scale(Vector3(r * rng.randf_range(0.8, 1.5), r, r * rng.randf_range(0.7, 1.1)))
		_add("matte", side * Transform3D(shape, Vector3(u, DOOR_TOP + (row + 0.5) * 0.225, 0.015)), _shapes.ball, colours[rng.randi() % colours.size()], false)


# --- Merged geometry -----------------------------------------------------------

func _make_materials(noise: Texture2D) -> void:
	for shader_name in ["wall", "roof", "glow", "oak"]:
		var m := ShaderMaterial.new()
		m.shader = load("res://assets/shaders/hall_%s.gdshader" % shader_name)
		if shader_name in ["wall", "oak"]:
			m.set_shader_parameter("macro_noise", noise)
		_materials[shader_name] = m
	(_materials.wall as ShaderMaterial).set_shader_parameter("eaves", EAVES)
	for spec in [["matte", 0.85, 0.0], ["satin", 0.42, 0.0], ["metal", 0.36, 0.6], ["clear", 0.08, 0.0], ["mesh", 0.7, 0.0]]:
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true
		m.roughness = spec[1]
		m.metallic = spec[2]
		_materials[spec[0]] = m
	var clear: StandardMaterial3D = _materials.clear
	clear.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var mesh: StandardMaterial3D = _materials.mesh
	mesh.albedo_texture = _expanded_metal()
	mesh.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC


static var _metal_tex: ImageTexture
## Expanded-metal mesh: pale strands round flat diamond holes.
static func _expanded_metal() -> ImageTexture:
	if _metal_tex == null:
		const N := 128
		var img := Image.create(N, N, false, Image.FORMAT_RGB8)
		for y in N:
			for x in N:
				var a := fposmod(x / 32.0 + y / 16.0, 1.0)
				var b := fposmod(x / 32.0 - y / 16.0, 1.0)
				var d := minf(minf(a, 1.0 - a), minf(b, 1.0 - b))
				img.set_pixel(x, y, Color.WHITE.darkened(0.85 * smoothstep(0.1, 0.18, d)))
		img.generate_mipmaps()
		_metal_tex = ImageTexture.create_from_image(img)
	return _metal_tex


func _make_shapes() -> void:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	_shapes["box"] = box.get_mesh_arrays()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.0
	cyl.bottom_radius = 1.0
	cyl.height = 1.0
	cyl.radial_segments = 16
	cyl.rings = 0
	_shapes["disc"] = cyl.get_mesh_arrays()
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 10
	ball.rings = 5
	_shapes["ball"] = ball.get_mesh_arrays()


## What's being collected for one material; roof things go on the layer the
## top-down camera doesn't see.
func _batch(mat: String, roof: bool) -> Dictionary:
	var key := mat + ("_roof" if roof else "")
	if not _batches.has(key):
		_batches[key] = {"mat": mat, "roof": roof, "verts": [], "normals": [], "colours": [], "uvs": [], "uv2s": [], "indices": []}
	return _batches[key]


func _commit() -> void:
	for key: String in _batches:
		var b: Dictionary = _batches[key]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(b.verts)
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(b.normals)
		arrays[Mesh.ARRAY_COLOR] = PackedColorArray(b.colours)
		arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array(b.uvs)
		if b.mat == "wall":
			arrays[Mesh.ARRAY_TEX_UV2] = PackedVector2Array(b.uv2s)
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(b.indices)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mi := MeshInstance3D.new()
		mi.name = "Club_" + key
		mi.mesh = mesh
		mi.material_override = _materials[b.mat]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta("no_bake", true) # walls and roof don't shade the floor
		if b.roof:
			mi.layers = _roof_layer
		_parent.add_child(mi)
	_batches.clear()


## Adds a mesh's arrays to a batch.
func _add(mat: String, t: Transform3D, arrays: Array, colour: Color, roof: bool, uv_offset := Vector2.ZERO, uv_scale := Vector2.ONE) -> void:
	var b := _batch(mat, roof)
	var first: int = b.verts.size()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var turn := t.basis.inverse().transposed()
	for i in verts.size():
		b.verts.append(t * verts[i])
		b.normals.append((turn * normals[i]).normalized())
		b.colours.append(colour)
		b.uvs.append(uv_offset + Vector2(verts[i].x, verts[i].y) * uv_scale)
		b.uv2s.append(Vector2.ZERO)
	for i: int in arrays[Mesh.ARRAY_INDEX]:
		b.indices.append(first + i)


func _box(mat: String, side: Transform3D, colour: Color, pos: Vector3, size: Vector3, roof := false) -> void:
	_add(mat, side * Transform3D(Basis.from_scale(size), pos), _shapes.box, colour, roof, Vector2(pos.x, pos.y), Vector2(size.x, size.y))


## A square bar between two points; size is how wide and how deep.
func _bar(mat: String, side: Transform3D, colour: Color, a: Vector3, b: Vector3, size: Vector2, roof := false) -> void:
	var along := (b - a).normalized()
	# Lines drawn on a wall lie flat on it; anything else has its width level.
	var across := along.cross(Vector3.BACK if absf(b.z - a.z) < 1e-5 else Vector3.UP)
	if across.length() < 1e-3:
		across = Vector3.RIGHT
	across = across.normalized()
	var deep := across.cross(along).normalized()
	var paint := Color(colour, 0.0) if mat == "roof" else colour
	_add(mat, side * Transform3D(Basis(across * size.x, along * a.distance_to(b), deep * size.y), (a + b) / 2.0), _shapes.box, paint, roof or mat == "roof")


## A disc standing this deep off pos.
func _disc(side: Transform3D, colour: Color, pos: Vector3, radius: float, deep: float, mat := "matte") -> void:
	var lie := Basis(Vector3.RIGHT, PI / 2) * Basis.from_scale(Vector3(radius, deep, radius))
	_add(mat, side * Transform3D(lie, pos + Vector3(0, 0, deep / 2.0)), _shapes.disc, colour, false)


## Painted lettering centred on pos, its capitals and figures this tall.
func _text(side: Transform3D, text: String, colour: Color, pos: Vector3, height: float) -> void:
	var mesh := TextMesh.new()
	mesh.font = load("res://assets/fonts/Rajdhani-Bold.ttf")
	mesh.font_size = 64
	mesh.depth = 0.0
	mesh.curve_step = 4.0
	mesh.text = "8"
	var k := height / mesh.get_aabb().size.y
	mesh.text = text
	var centre := mesh.get_aabb().get_center()
	_add("matte", side * Transform3D(Basis.from_scale(Vector3(k, k, 1.0)), pos - Vector3(centre.x * k, centre.y * k, 0)), mesh.get_mesh_arrays(), colour, false)
