## Port of buildEnvironment() in components/drive/hallScene.ts: the sports
## hall, race carpet, barrier beams, markers, start line, rostrum and pits. The
## walls and roof are ClubHall's, modelled on the club's real hall.
##
## The web version draws several textures procedurally on canvases as a
## stand-in until the photo textures load; here the photo textures (same
## files, CC0) are used directly and the procedural extras are simplified.
extends RefCounted

const Assets = preload("res://scripts/assets.gd")
const TrackGeometry = preload("res://scripts/track_geometry.gd")
const CarPhysics = preload("res://scripts/car_physics.gd")
const ClubHall = preload("res://scripts/club_hall.gd")
const HallMargins = preload("res://scripts/hall_margins.gd")

## Height of the rostrum deck above the floor (metres).
const ROSTRUM_HEIGHT := 1.0
## Height of the rostrum handrail above the deck (metres).
const ROSTRUM_RAIL_HEIGHT := 1.0
const FLOOR_TILE := 1.7
const CARPET_TILE := 2.0
## Metres covered by one tile of the carpet's fibre detail.
const FIBRE_TILE := 0.25
## Scales the carpet photo's colour: race carpet is a very dark grey.
const CARPET_BRIGHTNESS := 0.42
## Barrier beam cross-section (m): square foam wrapped in tape.
const BEAM_W := 0.064
const BEAM_H := 0.05
const BEAM_CORNER := 0.008
## The tape texture covers once round the beam and 0.3 m along it.
const TAPE_TILE := 0.3

const TEX := "res://assets/textures/"
## Render layer for the roof, lamps and basketball hoops, which the top-down
## camera hides (it sits above the roof).
const ROOF_LAYER := 2

var hall: Node3D
var bounds := {}
var rostrum := {}
## The gap on each side of the track and whether it has pit tables, as built
## (see HallMargins).
var margins := {}
## The hall floor and the race carpet (they get the baked ground occlusion).
var ground: Array[MeshInstance3D] = []
## The race carpet's shader material and the area it covers (x, z), for the
## racing-line rubber.
var carpet_material: ShaderMaterial
var carpet_rect := Rect2()


## The race carpet's area (x, z): the track plus 0.45 m all round, or up to
## the wall. track_margins: the track's hallMargins, or null.
static func carpet_area(track_length: float, track_width: float, track_margins, rostrum_side: String) -> Rect2:
	var m := HallMargins.effective(track_margins, rostrum_side)
	var over := func(side: String) -> float: return minf(0.45, m[side].gap + HallMargins.WALL_DEPTH)
	return Rect2(0, 0, track_length, track_width).grow_individual(over.call("left"), over.call("top"), over.call("right"), over.call("bottom"))


## track_margins: the track's hallMargins, or null for the standard hall.
func build(parent: Node3D, track, track_length: float, track_width: float, rostrum_side: String, banner_text: String, track_margins = null) -> Node3D:
	hall = Node3D.new()
	hall.name = "Hall"
	parent.add_child(hall)
	var placement := TrackGeometry.rostrum_placement(rostrum_side, track_length, track_width, track_margins)
	rostrum = placement

	# Hall size: the track plus the gap on each side. A track with no gaps of
	# its own gets a hall with room for all of the club's doors and so on.
	margins = HallMargins.effective(track_margins, rostrum_side)
	var deep := HallMargins.WALL_DEPTH
	var area := Rect2(0, 0, track_length, track_width).grow_individual(margins.left.gap + deep, margins.top.gap + deep, margins.right.gap + deep, margins.bottom.gap + deep)
	var least := Vector2(ClubHall.MIN_LENGTH, ClubHall.MIN_WIDTH) if track_margins == null else Vector2.ONE * (HallMargins.MIN_HALL + 2 * deep)
	# Extra length goes on the far side from the rostrum, extra width on both.
	var ahead := Vector2(roundf(cos(placement.facing)), roundf(sin(placement.facing)))
	var across := Vector2(absf(ahead.y), absf(ahead.x))
	var short := maxf(0.0, least.x - absf(ahead.dot(area.size)))
	area = area.grow_individual(maxf(0.0, -ahead.x) * short, maxf(0.0, -ahead.y) * short, maxf(0.0, ahead.x) * short, maxf(0.0, ahead.y) * short)
	var narrow := across * maxf(0.0, least.y - across.dot(area.size)) / 2.0
	area = area.grow_individual(narrow.x, narrow.y, narrow.x, narrow.y)
	bounds = {
		"minX": area.position.x,
		"maxX": area.end.x,
		"minZ": area.position.y,
		"maxZ": area.end.y,
		"height": ClubHall.ridge_height(across.dot(area.size)),
	}
	var hall_w: float = bounds.maxX - bounds.minX
	var hall_d: float = bounds.maxZ - bounds.minZ
	var cx: float = (bounds.minX + bounds.maxX) / 2.0
	var cz: float = (bounds.minZ + bounds.maxZ) / 2.0

	# Wooden sports floor (Poly Haven "Wood Floor", CC0).
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_texture = Assets.texture(TEX + "wood_floor/wood_floor_diff_2k.jpg")
	floor_mat.albedo_color = Color8(0xff, 0xf4, 0xe6)
	floor_mat.normal_enabled = true
	floor_mat.normal_texture = Assets.texture(TEX + "wood_floor/wood_floor_nor_gl_2k.jpg")
	floor_mat.normal_scale = 0.6
	# Varnished: the texture's roughness (green channel), scaled down.
	floor_mat.roughness_texture = Assets.texture(TEX + "wood_floor/wood_floor_arm_2k.jpg")
	floor_mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	floor_mat.roughness = 0.55
	floor_mat.uv1_scale = Vector3(hall_w / FLOOR_TILE, hall_d / FLOOR_TILE, 1)
	floor_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(hall_w, hall_d)
	ground.append(_mesh(hall, floor_mesh, floor_mat, Vector3(cx, -0.003, cz)))

	# Court markings on the wood (only the parts outside the carpet show).
	var line_cols := [Color8(0xf5, 0xf5, 0xf0), Color8(0x25, 0x63, 0xeb), Color8(0xdc, 0x26, 0x26)]
	var insets := [0.9, 1.6, 2.2]
	for n in 3:
		var mat := _plain(line_cols[n], 0.4)
		var x0: float = bounds.minX + insets[n]
		var x1: float = bounds.maxX - insets[n]
		var z0: float = bounds.minZ + insets[n]
		var z1: float = bounds.maxZ - insets[n]
		var w := 0.05
		var y := -0.002 - 0.0001 * n
		_flat(hall, Vector2(x1 - x0, w), mat, Vector3((x0 + x1) / 2, y, z0))
		_flat(hall, Vector2(x1 - x0, w), mat, Vector3((x0 + x1) / 2, y, z1))
		_flat(hall, Vector2(w, z1 - z0), mat, Vector3(x0, y, (z0 + z1) / 2))
		_flat(hall, Vector2(w, z1 - z0), mat, Vector3(x1, y, (z0 + z1) / 2))

	# The club's hall round it: walls, roof and everything on them.
	var club := ClubHall.new()
	# Too close behind the drivers, the hoop is folded up out of their way.
	var behind: float = margins[rostrum_side].gap + deep - 0.665 - minf(1.3, margins[rostrum_side].gap - 0.685)
	club.hoop_folded = behind < 1.3
	club.build(hall, bounds, placement.facing, _macro_noise(), ROOF_LAYER, track, track_length, track_width)

	# Blue crash mats, stood in the corner by the single door.
	var mat_mat := _plain(Color8(0x1d, 0x3f, 0x7e), 0.6)
	var sides := {} # each wall's side of the track
	sides[club.wall_c] = rostrum_side
	sides[club.wall_a] = HallMargins.OPPOSITE[rostrum_side]
	sides[club.wall_b] = TrackGeometry.RIGHT_OF[rostrum_side]
	sides[club.wall_d] = HallMargins.OPPOSITE[sides[club.wall_b]]
	var mats: bool = margins[sides[club.wall_d]].gap >= 0.6 and margins[sides[club.wall_a]].gap >= 1.0 and club.length - club.bays[-2] > 2.6
	if mats:
		club.keep_clear[club.wall_d].append(Vector2(club.length - 1.5, club.length))
	for i in 3 if mats else 0:
		var crash := _box(hall, mat_mat, Vector3(1.25, 1.2, 0.05), Vector3.ZERO)
		crash.transform = club.wall_d * Transform3D(Basis(Vector3.RIGHT, -0.12), Vector3(club.length - 0.72 - i * 0.05, 0.6, 0.12 + i * 0.06))

	# Pit tables along the walls that have them (Blender models), clear of the
	# doors, the rostrum and each other.
	var back: float = placement.span / 2.0
	var pit_spots: Array[Transform3D] = []
	var with_tables := HallMargins.SIDES.filter(func(side: String) -> bool: return margins[side].pitTables).size()
	for wall: Transform3D in sides:
		if not margins[sides[wall]].pitTables:
			continue
		var long: float = club.width if wall in [club.wall_a, club.wall_c] else club.length
		var clear: Array = club.keep_clear[wall].duplicate()
		# The ends stay clear, for the corner numbers, signs and the next wall's.
		clear.append(Vector2(-1.0, 1.1 if with_tables == 1 else 1.6))
		clear.append(Vector2(long - (0.8 if with_tables == 1 else 1.6), long + 1.0))
		if wall == club.wall_c and margins[rostrum_side].gap < HallMargins.ROSTRUM_ROOM + HallMargins.TABLE_ROOM:
			var stand: float = (wall.affine_inverse() * Vector3(placement.x, 0, placement.y)).x
			clear.append(Vector2(stand - back - 1.35, stand + back + 0.1)) # with its steps
		elif wall == club.wall_b and club.width < 8.0:
			clear.append(Vector2(long - margins[rostrum_side].gap - 0.3, long))
		clear.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.x < q.x)
		var from: float = clear[0].y
		for c: Vector2 in clear:
			var room := c.x - from
			var tables := maxi(1, int(room / 2.2)) if room > 1.85 else 0
			for i in tables:
				pit_spots.append(wall * Transform3D(Basis(), Vector3(from + room * (i + 0.5) / tables, 0, 0.6)))
			from = maxf(from, c.y)
	var props := Assets.scene("res://assets/models/props.glb")
	var pit_models: Array = []
	var bay: Node3D = null
	var steps: Node3D = null
	if props != null:
		_tune_prop_materials(props)
		for model_name in ["PitA", "PitB"]:
			var n := props.find_child(model_name, true, false)
			if n != null:
				pit_models.append(n)
		bay = props.find_child("RostrumBay", true, false) as Node3D
		steps = props.find_child("RostrumSteps", true, false) as Node3D
	if not pit_models.is_empty():
		for i in pit_spots.size():
			var pit := (pit_models[i % pit_models.size()] as Node3D).duplicate() as Node3D
			pit.transform = pit_spots[i]
			hall.add_child(pit)
	else:
		var top_mat := _plain(Color8(0xe7, 0xe7, 0xe2), 0.6)
		for spot in pit_spots:
			_box(hall, top_mat, Vector3(1.8, 0.04, 0.75), Vector3.ZERO, true).transform = spot * Transform3D(Basis(), Vector3(0, 0.74, 0))

	# Race carpet ------------------------------------------------------------
	carpet_rect = carpet_area(track_length, track_width, track_margins, rostrum_side)
	var carpet_w := carpet_rect.size.x
	var carpet_d := carpet_rect.size.y
	# Photo colour, fibre detail, rubbered-in racing line (added once the
	# line is worked out), roll shading and seams: see carpet.gdshader.
	var carpet_mat := ShaderMaterial.new()
	carpet_mat.shader = load("res://assets/shaders/carpet.gdshader")
	carpet_mat.set_shader_parameter("albedo_tex", Assets.texture(TEX + "carpet/carpet_diff.jpg"))
	carpet_mat.set_shader_parameter("normal_tex", Assets.texture(TEX + "carpet/carpet_nor_gl.jpg"))
	carpet_mat.set_shader_parameter("fibre_tex", Assets.texture(TEX + "carpet/carpet_fibre.png"))
	carpet_mat.set_shader_parameter("fibre_nor", Assets.texture(TEX + "carpet/carpet_fibre_nor.png"))
	carpet_mat.set_shader_parameter("macro_noise", _macro_noise())
	carpet_mat.set_shader_parameter("brightness", CARPET_BRIGHTNESS)
	carpet_mat.set_shader_parameter("photo_tile", CARPET_TILE)
	carpet_mat.set_shader_parameter("fibre_tile", FIBRE_TILE)
	carpet_mat.set_shader_parameter("roll_origin", -0.45)
	carpet_mat.set_shader_parameter("roll_width", 2.0)
	carpet_material = carpet_mat
	var carpet := PlaneMesh.new()
	carpet.size = Vector2(carpet_w, carpet_d)
	ground.append(_mesh(hall, carpet, carpet_mat, Vector3(carpet_rect.get_center().x, 0, carpet_rect.get_center().y)))

	# Low black edging boards around the carpet, except where there's only
	# the wall: the others run up to it.
	var edge_mat := _plain(Color8(0x1c, 0x1e, 0x22), 0.55)
	var cap_mat := _plain(Color8(0xb8, 0xbe, 0xc6), 0.35, 0.7)
	var board := func(side: String) -> bool: return margins[side].gap >= 0.3
	var o := func(side: String) -> float: return 0.25 if board.call(side) else margins[side].gap + deep
	var edges := Rect2(0, 0, track_length, track_width).grow_individual(o.call("left"), o.call("top"), o.call("right"), o.call("bottom"))
	var mid := edges.get_center()
	for e in [
		["top", mid.x, edges.position.y, edges.size.x, 0.0],
		["bottom", mid.x, edges.end.y, edges.size.x, 0.0],
		["left", edges.position.x, mid.y, edges.size.y, PI / 2],
		["right", edges.end.x, mid.y, edges.size.y, PI / 2],
	]:
		if not board.call(e[0]):
			continue
		var b := _box(hall, edge_mat, Vector3(e[3], 0.18, 0.025), Vector3(e[1], 0.09, e[2]), true)
		b.rotation.y = e[4]
		var c := _box(hall, cap_mat, Vector3(e[3], 0.012, 0.035), Vector3(e[1], 0.186, e[2]))
		c.rotation.y = e[4]

	_build_barriers(track)
	_build_markers(track)
	_build_start_line(track)
	_build_rostrum(placement, bay, steps, banner_text)
	if props != null:
		props.free()
	return hall


func _tune_prop_materials(root: Node) -> void:
	for mi in Assets.meshes(root):
		var m: MeshInstance3D = mi
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if m.mesh == null:
			continue
		for s in m.mesh.get_surface_count():
			var mat := Assets.surface_material(m, s)
			if mat is StandardMaterial3D:
				var sm := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
				sm.vertex_color_use_as_albedo = true
				# Fully metallic tubes mirror the dark carpet; real staging reads as silver.
				if sm.resource_name == "Aluminium" or sm.resource_name == "Steel":
					sm.metallic = 0.55
					sm.roughness = 0.38
				m.set_surface_override_material(s, sm)


# Barrier pieces: square foam beams wrapped in glass-fibre filament tape,
# screwed together, with a translucent strap loop ("woggle") on the end of
# oval pieces.
func _build_barriers(track) -> void:
	var barrier_mat := StandardMaterial3D.new()
	barrier_mat.albedo_texture = Assets.texture(TEX + "tape/tape_diff.jpg")
	barrier_mat.albedo_color = Color(1.35, 1.35, 1.35).linear_to_srgb()
	barrier_mat.normal_enabled = true
	barrier_mat.normal_texture = Assets.texture(TEX + "tape/tape_nor_gl.jpg")
	barrier_mat.normal_scale = 0.35
	barrier_mat.roughness = 0.75
	barrier_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var woggle_mat := StandardMaterial3D.new()
	woggle_mat.albedo_color = Color(0xf1 / 255.0, 0xef / 255.0, 0xe8 / 255.0, 0.88)
	woggle_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
	woggle_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	woggle_mat.roughness = 0.45
	var woggle_mesh := CylinderMesh.new()
	woggle_mesh.top_radius = 1.0
	woggle_mesh.bottom_radius = 1.0
	woggle_mesh.height = BEAM_H * 0.9
	woggle_mesh.radial_segments = 48
	woggle_mesh.rings = 1
	woggle_mesh.cap_top = false
	woggle_mesh.cap_bottom = false

	# Where piece ends meet, and in which directions the pieces leave.
	var ends := {}
	for pipe in track.pipes:
		var a: Vector2 = pipe.a
		var b: Vector2 = pipe.b
		var seg_len := a.distance_to(b)
		if seg_len < 0.01:
			continue
		var d := (b - a) / seg_len
		_add_end(ends, a, d)
		_add_end(ends, b, -d)

	var fixings: Array = []
	var beam_index := 0
	for pipe in track.pipes:
		var a: Vector2 = pipe.a
		var b: Vector2 = pipe.b
		var full_length := a.distance_to(b)
		if full_length < 0.01:
			continue
		var u := (b - a) / full_length
		var angle := atan2(u.y, u.x)
		# Square beams overlap a little at the ends so corners close up; an
		# oval piece's beam stops where its strap loop begins.
		var start_extend := _extension(ends, a, -u)
		var start := a - u * start_extend
		var end_trim := TrackGeometry.OVAL_LOOP_RADIUS * 0.75 if pipe.oval else -_extension(ends, b, u)
		var finish := b - u * end_trim
		var length := start.distance_to(finish)

		var beam := MeshInstance3D.new()
		beam.mesh = _beam_mesh(length)
		beam.material_override = barrier_mat
		var mid := (start + finish) / 2.0
		beam.position = Vector3(mid.x, 0, mid.y)
		beam.rotation.y = -angle
		# Alternate beams are a fraction of a millimetre bigger, so faces that
		# still touch never sit exactly on top of each other.
		var grow := 1.0 if beam_index % 2 == 0 else 1.012
		beam.scale = Vector3(1, grow, grow)
		beam_index += 1
		hall.add_child(beam)

		# Screws with washers near each end, where the pieces are joined.
		for along in ([0.09] if pipe.oval else [0.09, full_length - 0.09]):
			if along <= 0.0 or along >= full_length:
				continue
			var p: Vector2 = a + u * along
			fixings.append(Transform3D(Basis.IDENTITY, Vector3(p.x, BEAM_H + 0.0008, p.y)))

		if pipe.oval:
			var woggle := MeshInstance3D.new()
			woggle.mesh = woggle_mesh
			woggle.material_override = woggle_mat
			woggle.position = Vector3(b.x, BEAM_H * 0.45, b.y)
			woggle.rotation.y = -angle
			woggle.scale = Vector3(TrackGeometry.OVAL_LOOP_RADIUS * 1.15, 1, TrackGeometry.OVAL_LOOP_RADIUS)
			hall.add_child(woggle)

	if not fixings.is_empty():
		var washer := CylinderMesh.new()
		washer.top_radius = 0.009
		washer.bottom_radius = 0.009
		washer.height = 0.0015
		washer.radial_segments = 16
		var screw := CylinderMesh.new()
		screw.top_radius = 0.0045
		screw.bottom_radius = 0.005
		screw.height = 0.0025
		screw.radial_segments = 12
		_multimesh(hall, washer, _plain(Color8(0xb9, 0xbc, 0xc0), 0.35, 0.8), fixings, false)
		var lifted: Array = []
		for t in fixings:
			lifted.append((t as Transform3D).translated(Vector3(0, 0.0018, 0)))
		_multimesh(hall, screw, _plain(Color8(0x3a, 0x3c, 0x40), 0.4, 0.6), lifted, false)


func _end_key(p: Vector2) -> String:
	return "%d,%d" % [roundi(p.x * 200.0), roundi(p.y * 200.0)]


func _add_end(ends: Dictionary, p: Vector2, dir: Vector2) -> void:
	var key := _end_key(p)
	if not ends.has(key):
		ends[key] = []
	ends[key].append(dir)


## How far to extend a beam past its end point: enough to close up an angled
## corner, but not where pieces carry straight on (coplanar faces flicker).
func _extension(ends: Dictionary, p: Vector2, outward: Vector2) -> float:
	var others: Array = []
	for dir in ends.get(_end_key(p), []):
		if absf(dir.x + outward.x) + absf(dir.y + outward.y) > 1e-6:
			others.append(dir)
	if others.is_empty():
		return 0.0
	for dir in others:
		if dir.x * outward.x + dir.y * outward.y > 0.985:
			return 0.0
	return BEAM_W * 0.35


## A square beam with rounded edges, lying along x, standing on y = 0.
func _beam_mesh(length: float) -> ArrayMesh:
	var section: Array = []
	var hw := BEAM_W / 2.0
	var corners := [
		[hw - BEAM_CORNER, BEAM_CORNER, -PI / 2],
		[hw - BEAM_CORNER, BEAM_H - BEAM_CORNER, 0.0],
		[-hw + BEAM_CORNER, BEAM_H - BEAM_CORNER, PI / 2],
		[-hw + BEAM_CORNER, BEAM_CORNER, PI],
	]
	for c in corners:
		for i in 5:
			var ang: float = c[2] + (i / 4.0) * (PI / 2)
			section.append(Vector2(c[0] + cos(ang) * BEAM_CORNER, c[1] + sin(ang) * BEAM_CORNER))
	section.append(section[0])
	var along := [0.0]
	for i in range(1, section.size()):
		along.append(along[i - 1] + (section[i] as Vector2).distance_to(section[i - 1]))
	var perimeter: float = along[along.size() - 1]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := section.size()
	for end in [-1.0, 1.0]:
		var x: float = end * length / 2.0
		for i in n:
			var s: Vector2 = section[i]
			st.set_uv(Vector2(along[i] / perimeter, x / TAPE_TILE))
			st.add_vertex(Vector3(x, s.y, s.x))
	# Godot's front faces wind clockwise (three.js: anticlockwise), so each
	# triangle of the web version is reversed.
	for i in n - 1:
		st.add_index(i)
		st.add_index(i + 1)
		st.add_index(n + i)
		st.add_index(i + 1)
		st.add_index(n + i + 1)
		st.add_index(n + i)
	# End caps.
	for cap in [[-1.0, true], [1.0, false]]:
		var start := 2 * n + (0 if cap[0] < 0 else n + 1)
		var x: float = cap[0] * length / 2.0
		st.set_uv(Vector2(0.5, x / TAPE_TILE))
		st.add_vertex(Vector3(x, BEAM_H / 2.0, 0))
		for i in n:
			var s: Vector2 = section[i]
			st.set_uv(Vector2(0.5 + s.x / BEAM_W, x / TAPE_TILE + s.y / TAPE_TILE))
			st.add_vertex(Vector3(x, s.y, s.x))
		for i in n - 1:
			if cap[1]:
				st.add_index(start)
				st.add_index(start + 2 + i)
				st.add_index(start + 1 + i)
			else:
				st.add_index(start)
				st.add_index(start + 1 + i)
				st.add_index(start + 2 + i)
	st.generate_normals()
	st.generate_tangents()
	return st.commit()


# Rubber corner markers: shallow dishes, flush at the rim and 10 mm high in
# the middle (the same shape the physics drives over).
func _build_markers(track) -> void:
	var r := CarPhysics.BUMP_RADIUS
	var profile := [Vector2(0, 0), Vector2(r, 0)]
	for k in range(1, 11):
		var rr := r * (1.0 - k / 10.0)
		profile.append(Vector2(rr, CarPhysics.BUMP_HEIGHT * (1.0 - rr * rr / (r * r))))
	var mesh := _lathe(profile, 40)
	var mats := {
		"yellow": _plain(Color8(0xf2, 0xc2, 0x18), 0.55),
		"red": _plain(Color8(0xd9, 0x53, 0x1e), 0.55),
	}
	for marker in track.markers:
		var c: Vector2 = marker.c
		_mesh(hall, mesh, mats[marker.colour], Vector3(c.x, 0.0005, c.y))


func _lathe(profile: Array, segments: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := profile.size()
	for k in segments + 1:
		var t := TAU * k / segments
		for i in rows:
			var p: Vector2 = profile[i]
			st.add_vertex(Vector3(p.x * cos(t), p.y, p.x * sin(t)))
	for k in segments:
		for i in rows - 1:
			var a := k * rows + i
			var b := k * rows + i + 1
			var c := (k + 1) * rows + i
			var d := (k + 1) * rows + i + 1
			# (a, b, c) and (b, d, c) are anticlockwise seen from outside.
			st.add_index(a)
			st.add_index(c)
			st.add_index(b)
			st.add_index(b)
			st.add_index(c)
			st.add_index(d)
	st.generate_normals()
	return st.commit()


# Start / finish line and a direction chevron.
func _build_start_line(track) -> void:
	if not track.has_start_line:
		return
	var a := Vector2(track.line_ax, track.line_ay)
	var b := Vector2(track.line_bx, track.line_by)
	var dir := Vector2(track.line_dx, track.line_dy)
	var centre := Vector2(track.line_cx, track.line_cy)
	var seg_len := a.distance_to(b)
	var img := Image.create(64, 16, false, Image.FORMAT_RGBA8)
	for x in 8:
		for y in 2:
			img.fill_rect(Rect2i(x * 8, y * 8, 8, 8), Color8(0xf4, 0xf4, 0xf4) if (x + y) % 2 == 0 else Color8(0x11, 0x11, 0x11))
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.roughness = 0.9
	mat.uv1_scale = Vector3(maxf(1.0, seg_len / 0.16), 1, 1)
	var plane := PlaneMesh.new()
	plane.size = Vector2(seg_len, 0.08)
	var mid := (a + b) / 2.0
	var line := _mesh(hall, plane, mat, Vector3(mid.x, 0.002, mid.y), false)
	line.rotation.y = -atan2(b.y - a.y, b.x - a.x)

	var arrow := ArrayMesh.new()
	var verts := PackedVector3Array([
		Vector3(0.22, 0, 0), Vector3(0.02, 0, 0), Vector3(-0.05, 0, -0.16),
		Vector3(0.22, 0, 0), Vector3(-0.05, 0, 0.16), Vector3(0.02, 0, 0),
	])
	var normals := PackedVector3Array()
	for i in 6:
		normals.append(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrow.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var chevron_mat := _plain(Color(1, 1, 1, 0.35), 0.9)
	chevron_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	chevron_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var chevron := _mesh(hall, arrow, chevron_mat, Vector3(centre.x + dir.x * 0.6, 0.002, centre.y + dir.y * 0.6), false)
	chevron.rotation.y = -atan2(dir.y, dir.x)


# Driver rostrum: aluminium staging (Blender model) with a club banner.
func _build_rostrum(placement: Dictionary, bay: Node3D, steps: Node3D, banner_text: String) -> void:
	var group := Node3D.new()
	group.name = "Rostrum"
	group.position = Vector3(placement.x, 0, placement.y)
	group.rotation.y = -placement.facing
	hall.add_child(group)
	# Local frame: +x faces the track, z runs along the rostrum.
	var span: float = placement.span
	if bay != null and steps != null:
		var bay_length := 1.5
		var count := maxi(1, int(ceil(span / bay_length - 0.15)))
		for i in count:
			var section := bay.duplicate() as Node3D
			section.transform = Transform3D.IDENTITY
			section.position = Vector3(0, 0, -span / 2 + ((i + 0.5) * span) / count)
			section.scale = Vector3(1, 1, span / (count * bay_length))
			group.add_child(section)
		var stairs := steps.duplicate() as Node3D
		stairs.transform = Transform3D.IDENTITY
		stairs.position = Vector3(-0.1, 0, span / 2)
		stairs.rotation.y = PI
		group.add_child(stairs)
	else:
		var alu := _plain(Color8(0xc4, 0xc9, 0xcf), 0.35, 0.8)
		var deck := _plain(Color8(0x3d, 0x3f, 0x42), 0.9)
		_box(group, deck, Vector3(1.3, 0.06, span), Vector3(0, ROSTRUM_HEIGHT - 0.03, 0), true)
		for x in [0.62, -0.62]:
			for h in [0.5, 1.0]:
				_tube(group, alu, 0.02, Vector3(x, ROSTRUM_HEIGHT + h, -span / 2), Vector3(x, ROSTRUM_HEIGHT + h, span / 2))
		var legs := maxi(2, roundi(span / 1.5) + 1)
		for i in legs:
			var z := -span / 2 + 0.05 + ((span - 0.1) * i) / (legs - 1)
			for x in [-0.6, 0.6]:
				_tube(group, alu, 0.024, Vector3(x, 0, z), Vector3(x, ROSTRUM_HEIGHT - 0.06, z))

	# Banner on the front rail, facing the track; plain back.
	var banner_w := minf(span * 0.6, 3.2)
	var banner := QuadMesh.new()
	banner.size = Vector2(banner_w, 0.42)
	var banner_mat := _plain(Color8(0x12, 0x2a, 0x5c), 0.7)
	banner_mat.cull_mode = BaseMaterial3D.CULL_BACK
	var front := _mesh(group, banner, banner_mat, Vector3(0.645, ROSTRUM_HEIGHT + 0.72, 0), false)
	front.rotation.y = PI / 2
	var back := _mesh(group, banner, _plain(Color8(0x2a, 0x2c, 0x2f), 0.8), Vector3(0.641, ROSTRUM_HEIGHT + 0.72, 0), false)
	back.rotation.y = -PI / 2
	var label := Label3D.new()
	label.text = banner_text
	label.font_size = 96
	label.pixel_size = 0.0025
	label.outline_size = 0
	label.modulate = Color(1, 1, 1)
	label.shaded = true
	label.double_sided = false
	label.position = Vector3(0.648, ROSTRUM_HEIGHT + 0.72, 0)
	label.rotation.y = PI / 2
	label.width = banner_w / label.pixel_size
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	group.add_child(label)


# --- Building blocks ---------------------------------------------------------

## Soft, seamless noise for large-scale unevenness (carpet patches, wall
## staining), shared by everything that uses it.
static var _noise_tex: NoiseTexture2D
static func _macro_noise() -> NoiseTexture2D:
	if _noise_tex == null:
		var noise := FastNoiseLite.new()
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.frequency = 0.012
		noise.fractal_octaves = 4
		_noise_tex = NoiseTexture2D.new()
		_noise_tex.width = 256
		_noise_tex.height = 256
		_noise_tex.seamless = true
		_noise_tex.normalize = true
		_noise_tex.generate_mipmaps = true
		_noise_tex.noise = noise
	return _noise_tex


func _plain(colour: Color, roughness: float, metallic := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.roughness = roughness
	m.metallic = metallic
	return m


func _mesh(parent: Node3D, mesh: Mesh, material: Material, position: Vector3, shadows := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = position
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


## Boxes don't cast shadows unless asked (as in the web sim).
func _box(parent: Node3D, material: Material, size: Vector3, position: Vector3, shadows := false) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	return _mesh(parent, box, material, position, shadows)


func _flat(parent: Node3D, size: Vector2, material: Material, position: Vector3) -> MeshInstance3D:
	var plane := PlaneMesh.new()
	plane.size = size
	return _mesh(parent, plane, material, position, false)


## A tube between two points.
func _tube(parent: Node3D, material: Material, radius: float, a: Vector3, b: Vector3) -> MeshInstance3D:
	var dir := b - a
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = dir.length()
	cyl.radial_segments = 10
	var mi := _mesh(parent, cyl, material, a + dir * 0.5, false)
	var up := dir.normalized()
	if up.dot(Vector3.UP) < -0.9999:
		mi.basis = Basis(Vector3.RIGHT, PI)
	elif up.dot(Vector3.UP) < 0.9999:
		mi.basis = Basis(Quaternion(Vector3.UP, up))
	return mi


func _multimesh(parent: Node3D, mesh: Mesh, material: Material, xforms: Array, shadows: bool) -> void:
	if xforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = material
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mmi)
