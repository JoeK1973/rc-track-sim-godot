## Port of buildEnvironment() in components/drive/hallScene.ts: the sports
## hall, race carpet, barrier beams, markers, start line, rostrum and pits.
##
## The web version draws several textures procedurally on canvases as a
## stand-in until the photo textures load; here the photo textures (same
## files, CC0) are used directly and the procedural extras are simplified.
extends RefCounted

const Assets = preload("res://scripts/assets.gd")
const TrackGeometry = preload("res://scripts/track_geometry.gd")

## Height of the rostrum deck above the floor (metres).
const ROSTRUM_HEIGHT := 1.0
## Height of the rostrum handrail above the deck (metres).
const ROSTRUM_RAIL_HEIGHT := 1.0
const HALL_HEIGHT := 7.5
const FLOOR_TILE := 1.7
const CARPET_TILE := 2.0
## Metres covered by one tile of the carpet's fibre detail.
const FIBRE_TILE := 0.25
const BLOCK_W := 0.44
const BLOCK_H := 0.215
## Barrier beam cross-section (m): square foam wrapped in tape.
const BEAM_W := 0.064
const BEAM_H := 0.05
const BEAM_CORNER := 0.008
## The tape texture covers once round the beam and 0.3 m along it.
const TAPE_TILE := 0.3

const TEX := "res://assets/textures/"
## Render layer for roof beams, lamps and backboards, which the top-down
## camera hides (it sits above the roof).
const ROOF_LAYER := 2

var _roof_after: Array = []

var hall: Node3D
var bounds := {}
var rostrum := {}
## The hall floor and the race carpet (they get the baked ground occlusion).
var ground: Array[MeshInstance3D] = []
## The race carpet's shader material and the area it covers (x, z), for the
## racing-line rubber.
var carpet_material: ShaderMaterial
var carpet_rect := Rect2()


## The race carpet's area (x, z): the track plus 0.45 m all round.
static func carpet_area(track_length: float, track_width: float) -> Rect2:
	return Rect2(-0.45, -0.45, track_length + 0.9, track_width + 0.9)


func build(parent: Node3D, track, track_length: float, track_width: float, rostrum_side: String, banner_text: String) -> Node3D:
	hall = Node3D.new()
	hall.name = "Hall"
	parent.add_child(hall)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var placement := TrackGeometry.rostrum_placement(rostrum_side, track_length, track_width)
	rostrum = placement

	# Hall size: the track plus a run-off margin, always containing the rostrum.
	var margin := 3.2
	bounds = {
		"minX": minf(-margin, placement.x - 2.6),
		"maxX": maxf(track_length + margin, placement.x + 2.6),
		"minZ": minf(-margin, placement.y - 2.6),
		"maxZ": maxf(track_width + margin, placement.y + 2.6),
		"height": HALL_HEIGHT,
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

	# Walls -----------------------------------------------------------------
	var tile_w := BLOCK_W * 10.0
	var tile_h := BLOCK_H * 20.0
	var walls := [
		[hall_w, cx, bounds.minZ, 0.0],
		[hall_w, cx, bounds.maxZ, PI],
		[hall_d, bounds.minX, cz, PI / 2],
		[hall_d, bounds.maxX, cz, -PI / 2],
	]
	var skirting_mat := _plain(Color8(0x3b, 0x3f, 0x45), 0.7)
	var wall_shader: Shader = load("res://assets/shaders/hall_wall.gdshader")
	for wall in walls:
		var length: float = wall[0]
		# Photo blocks with ambient occlusion multiplied in (as the web sim
		# does), aged and dirtied in world space: see hall_wall.gdshader.
		var mat := ShaderMaterial.new()
		mat.shader = wall_shader
		mat.set_shader_parameter("albedo_tex", Assets.texture(TEX + "wall/wall_diff.jpg"))
		mat.set_shader_parameter("ao_tex", Assets.texture(TEX + "wall/wall_ao.jpg"))
		mat.set_shader_parameter("normal_tex", Assets.texture(TEX + "wall/wall_nor_gl.jpg"))
		mat.set_shader_parameter("macro_noise", _macro_noise())
		mat.set_shader_parameter("uv_scale", Vector2(length / tile_w, HALL_HEIGHT / tile_h))
		mat.set_shader_parameter("wall_height", HALL_HEIGHT)
		var quad := QuadMesh.new()
		quad.size = Vector2(length, HALL_HEIGHT)
		var mi := _mesh(hall, quad, mat, Vector3(wall[1], HALL_HEIGHT / 2, wall[2]))
		mi.set_meta("no_bake", true) # as in the web sim: walls don't shade the floor
		mi.rotation.y = wall[3]
		var skirt := QuadMesh.new()
		skirt.size = Vector2(length, 0.12)
		var sk := _mesh(hall, skirt, skirting_mat, Vector3(wall[1], 0.06, wall[2]))
		sk.rotation.y = wall[3]
		sk.translate_object_local(Vector3(0, 0, 0.005))

	# High windows along one long wall and an end wall.
	var window_mat := _plain(Color8(0xdf, 0xe8, 0xf0), 0.2)
	window_mat.emission_enabled = true
	window_mat.emission = Color8(0xe8, 0xf0, 0xf8)
	window_mat.emission_energy_multiplier = 1.4
	var frame_mat := _plain(Color8(0x5b, 0x61, 0x68), 0.5, 0.4)
	var window_count := maxi(2, int(floor(hall_w / 3.2)))
	for i in window_count:
		var x: float = bounds.minX + (hall_w * (i + 0.5)) / window_count
		_box(hall, frame_mat, Vector3(2.3, 1.5, 0.06), Vector3(x, 5.6, bounds.minZ + 0.03))
		_box(hall, window_mat, Vector3(2.1, 1.3, 0.02), Vector3(x, 5.6, bounds.minZ + 0.07))
		_box(hall, frame_mat, Vector3(0.05, 1.3, 0.03), Vector3(x, 5.6, bounds.minZ + 0.085))
	_box(hall, frame_mat, Vector3(0.06, 1.8, 4.6), Vector3(bounds.maxX - 0.03, 5.8, cz))
	_box(hall, window_mat, Vector3(0.02, 1.6, 4.4), Vector3(bounds.maxX - 0.07, 5.8, cz))

	# Ceiling, steel roof beams and light fittings ---------------------------
	var ceiling_mat := _plain(Color8(0xc9, 0xcc, 0xd0), 0.9)
	# Lit by bounce light from the floor.
	ceiling_mat.emission_enabled = true
	ceiling_mat.emission = Color8(0x9a, 0x9d, 0xa2)
	ceiling_mat.emission_energy_multiplier = 0.55
	var ceiling := PlaneMesh.new()
	ceiling.size = Vector2(hall_w, hall_d)
	ceiling.flip_faces = true
	_mesh(hall, ceiling, ceiling_mat, Vector3(cx, HALL_HEIGHT, cz), false)
	var beam_mat := _plain(Color8(0x6b, 0x74, 0x80), 0.6, 0.5)
	var beam_count := maxi(2, roundi(hall_w / 5.0))
	for i in beam_count + 1:
		var x: float = bounds.minX + (hall_w * i) / beam_count
		_box(hall, beam_mat, Vector3(0.22, 0.55, hall_d), Vector3(x, HALL_HEIGHT - 0.28, cz)).layers = ROOF_LAYER
	var lamp_mat := _plain(Color.WHITE, 0.5)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color8(0xff, 0xf8, 0xee)
	lamp_mat.emission_energy_multiplier = 6.0
	var lamp_housing := _plain(Color8(0x9a, 0xa1, 0xa8), 0.4, 0.6)
	var lamps_x := maxi(2, roundi(hall_w / 4.5))
	var lamps_z := maxi(2, roundi(hall_d / 4.5))
	for i in lamps_x:
		for j in lamps_z:
			var x: float = bounds.minX + (hall_w * (i + 0.5)) / lamps_x
			var z: float = bounds.minZ + (hall_d * (j + 0.5)) / lamps_z
			_box(hall, lamp_housing, Vector3(0.7, 0.1, 0.7), Vector3(x, HALL_HEIGHT - 0.9, z)).layers = ROOF_LAYER
			_box(hall, lamp_mat, Vector3(0.6, 0.02, 0.6), Vector3(x, HALL_HEIGHT - 0.96, z)).layers = ROOF_LAYER
			_tube(hall, lamp_housing, 0.01, Vector3(x, HALL_HEIGHT - 0.85, z), Vector3(x, HALL_HEIGHT - 0.3, z)).layers = ROOF_LAYER

	# Basketball backboards on the end walls ---------------------------------
	var board_mat := _plain(Color(0.95, 0.95, 0.95), 0.3)
	var rim_mat := _plain(Color8(0xe0, 0x53, 0x1f), 0.4, 0.5)
	var net_mat := _plain(Color(1, 1, 1, 0.45), 0.8)
	net_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	net_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	for end in [[bounds.minX, 1.0], [bounds.maxX, -1.0]]:
		var group := Node3D.new()
		group.position = Vector3(end[0], 0, cz)
		group.rotation.y = PI / 2 if end[1] > 0 else -PI / 2
		hall.add_child(group)
		_roof_after.append(group)
		# In the group's frame +z points into the hall.
		_box(group, board_mat, Vector3(1.8, 1.05, 0.03), Vector3(0, 3.45, 1.2))
		_box(group, _plain(Color8(0xe0, 0x53, 0x1f), 0.5), Vector3(0.59, 0.45, 0.032), Vector3(0, 3.3, 1.2))
		_box(group, board_mat, Vector3(0.53, 0.39, 0.034), Vector3(0, 3.3, 1.2))
		_box(group, beam_mat, Vector3(0.08, 0.08, 1.2), Vector3(0.5, 3.6, 0.6))
		_box(group, beam_mat, Vector3(0.08, 0.08, 1.2), Vector3(-0.5, 3.6, 0.6))
		var torus := TorusMesh.new()
		torus.inner_radius = 0.22
		torus.outer_radius = 0.24
		_mesh(group, torus, rim_mat, Vector3(0, 3.05, 1.45), false)
		var net := CylinderMesh.new()
		net.top_radius = 0.23
		net.bottom_radius = 0.14
		net.height = 0.4
		net.cap_top = false
		net.cap_bottom = false
		_mesh(group, net, net_mat, Vector3(0, 2.85, 1.45), false)

	# Fire doors and exit sign on one end wall.
	var door_mat := _plain(Color8(0xb3, 0x20, 0x1c), 0.45)
	var exit_mat := _plain(Color8(0x16, 0xa3, 0x4a), 0.5)
	exit_mat.emission_enabled = true
	exit_mat.emission = Color8(0x22, 0xc5, 0x5e)
	exit_mat.emission_energy_multiplier = 1.2
	var door_z: float = bounds.minZ + minf(3.0, hall_d * 0.2)
	_box(hall, frame_mat, Vector3(0.08, 2.25, 1.95), Vector3(bounds.minX + 0.04, 1.12, door_z))
	_box(hall, door_mat, Vector3(0.05, 2.1, 0.88), Vector3(bounds.minX + 0.09, 1.05, door_z - 0.45))
	_box(hall, door_mat, Vector3(0.05, 2.1, 0.88), Vector3(bounds.minX + 0.09, 1.05, door_z + 0.45))
	_box(hall, exit_mat, Vector3(0.04, 0.16, 0.42), Vector3(bounds.minX + 0.08, 2.5, door_z))
	_build_wall_dressing(rng, door_z)

	# Blue crash mats against the far long wall.
	var mat_mat := _plain(Color8(0x1d, 0x3f, 0x9e), 0.8)
	for i in 2:
		_box(hall, mat_mat, Vector3(2, 1.2, 0.12), Vector3(bounds.maxX - 2.5 - i * 2.2, 0.6, bounds.maxZ - 0.07))

	# Pit tables along the long wall away from the rostrum (Blender models).
	var pit_z: float = bounds.maxZ - 0.6 if rostrum_side == "top" else bounds.minZ + 0.6
	var pit_facing := -1.0 if rostrum_side == "top" else 1.0
	var tables := maxi(2, int(floor((hall_w - 4.0) / 2.2)))
	var pit_spots: Array = []
	for i in tables:
		var x: float = bounds.minX + 2.0 + i * 2.2 + 1.0
		if x > bounds.maxX - 2.0:
			break
		pit_spots.append(x)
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
			pit.transform = Transform3D.IDENTITY
			pit.position = Vector3(pit_spots[i], 0, pit_z)
			pit.rotation.y = 0.0 if pit_facing > 0 else PI
			hall.add_child(pit)
	else:
		var top_mat := _plain(Color8(0xe7, 0xe7, 0xe2), 0.6)
		for x in pit_spots:
			_box(hall, top_mat, Vector3(1.8, 0.04, 0.75), Vector3(x, 0.74, pit_z), true)

	# Race carpet ------------------------------------------------------------
	carpet_rect = carpet_area(track_length, track_width)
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
	carpet_mat.set_shader_parameter("brightness", 1.8) # the baked colour is a touch dark
	carpet_mat.set_shader_parameter("photo_tile", CARPET_TILE)
	carpet_mat.set_shader_parameter("fibre_tile", FIBRE_TILE)
	carpet_mat.set_shader_parameter("roll_origin", -0.45)
	carpet_mat.set_shader_parameter("roll_width", 2.0)
	carpet_material = carpet_mat
	var carpet := PlaneMesh.new()
	carpet.size = Vector2(carpet_w, carpet_d)
	ground.append(_mesh(hall, carpet, carpet_mat, Vector3(track_length / 2, 0, track_width / 2)))

	# Taped carpet seams: the carpet comes in 2 m rolls running lengthways.
	var tape_mat := _plain(Color8(0x5f, 0x63, 0x6a), 0.7)
	var tape_mesh := PlaneMesh.new()
	tape_mesh.size = Vector2(0.14, 0.045)
	var tape_xforms: Array = []
	var z := 2.0
	while z < carpet_d - 0.45:
		var x := 0.3
		while x < carpet_w - 0.6:
			var basis := Basis(Vector3.UP, (rng.randf() - 0.5) * 0.12)
			tape_xforms.append(Transform3D(basis, Vector3(x - 0.45, 0.0012, z - 0.45 + (rng.randf() - 0.5) * 0.01)))
			x += 0.55 + rng.randf() * 0.5
		z += 2.0
	_multimesh(hall, tape_mesh, tape_mat, tape_xforms, false)

	# Low black edging boards around the carpet.
	var edge_mat := _plain(Color8(0x1c, 0x1e, 0x22), 0.55)
	var cap_mat := _plain(Color8(0xb8, 0xbe, 0xc6), 0.35, 0.7)
	var o := 0.25
	var sides := [
		[track_length / 2, -o, track_length + 2 * o, 0.0],
		[track_length / 2, track_width + o, track_length + 2 * o, 0.0],
		[-o, track_width / 2, track_width + 2 * o, PI / 2],
		[track_length + o, track_width / 2, track_width + 2 * o, PI / 2],
	]
	for side in sides:
		var b := _box(hall, edge_mat, Vector3(side[2], 0.18, 0.025), Vector3(side[0], 0.09, side[1]), true)
		b.rotation.y = side[3]
		var c := _box(hall, cap_mat, Vector3(side[2], 0.012, 0.035), Vector3(side[0], 0.186, side[1]))
		c.rotation.y = side[3]

	for group in _roof_after:
		for mi in Assets.meshes(group):
			(mi as MeshInstance3D).layers = ROOF_LAYER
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


# Rubber corner markers: flat bevelled discs.
func _build_markers(track) -> void:
	var r := TrackGeometry.MARKER_RADIUS
	var profile := [
		Vector2(0, 0), Vector2(r, 0), Vector2(r, 0.004), Vector2(r - 0.008, 0.011),
		Vector2(r * 0.3, 0.012), Vector2(r * 0.22, 0.016), Vector2(0, 0.017),
	]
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


## Things on the walls so they don't read as bare blockwork: club banners up
## high, radiators, fire extinguishers with their signs, notice boards and a
## clock. Each wall gets a frame with x along it, y up and +z into the hall.
func _build_wall_dressing(rng: RandomNumberGenerator, door_z: float) -> void:
	var hall_w: float = bounds.maxX - bounds.minX
	var hall_d: float = bounds.maxZ - bounds.minZ
	var cx: float = (bounds.minX + bounds.maxX) / 2.0
	var cz: float = (bounds.minZ + bounds.maxZ) / 2.0
	var long_walls := [_wall_frame(Vector3(cx, 0, bounds.minZ), 0.0), _wall_frame(Vector3(cx, 0, bounds.maxZ), PI)]

	# Vinyl banners, high on the long walls.
	var banners := [
		["CLUB RACE DAY", Color8(0x16, 0x2d, 0x6b), Color.WHITE],
		["1/10 ELECTRIC TOURING", Color8(0xc8, 0x1e, 0x1e), Color.WHITE],
		["NO FOOD OR DRINK ON THE CARPET", Color8(0xf2, 0xc2, 0x1b), Color8(0x14, 0x14, 0x14)],
		["MARSHALS: STAY ALERT", Color8(0xee, 0xee, 0xea), Color8(0x1c, 0x2f, 0x5e)],
		["TRANSPONDERS ON  ·  BATTERIES IN BAGS", Color8(0x1f, 0x6b, 0x3a), Color.WHITE],
		["JUNIOR TRAINING SATURDAYS", Color8(0x2a, 0x2c, 0x30), Color8(0xff, 0xb0, 0x66)],
	]
	var b := rng.randi() % banners.size()
	for wall in long_walls:
		var count := maxi(1, int(hall_w / 6.5))
		for i in count:
			var spec: Array = banners[b % banners.size()]
			b += 1
			var u := -hall_w / 2.0 + hall_w * (i + 0.5) / count + rng.randf_range(-0.6, 0.6)
			_banner(wall, spec[0], spec[1], spec[2], Vector3(u, 3.45 + rng.randf_range(-0.15, 0.15), 0.012))

	# Radiators along the long walls (not behind the crash mats).
	var rad_mat := _plain(Color8(0xec, 0xec, 0xe8), 0.45)
	var pipe_mat := _plain(Color8(0xd8, 0xd8, 0xd4), 0.4, 0.2)
	var fins := BoxMesh.new()
	fins.size = Vector3(0.012, 0.56, 0.05)
	for w in long_walls.size():
		var wall: Node3D = long_walls[w]
		var count := maxi(2, int(hall_w / 4.5))
		for i in count:
			var u := -hall_w / 2.0 + hall_w * (i + 0.5) / count
			var world_x: float = cx + (u if w == 0 else -u)
			if w == 1 and world_x > bounds.maxX - 5.8 and world_x < bounds.maxX - 1.2:
				continue
			_box(wall, rad_mat, Vector3(1.2, 0.6, 0.03), Vector3(u, 0.5, 0.045))
			var xforms: Array = []
			for f in 24:
				xforms.append(Transform3D(Basis(), Vector3(u - 0.575 + f * 0.05, 0.5, 0.075)))
			_multimesh(wall, fins, rad_mat, xforms, false)
			_tube(wall, pipe_mat, 0.011, Vector3(u - 0.66, 0.0, 0.06), Vector3(u - 0.66, 0.26, 0.06))
			_tube(wall, pipe_mat, 0.011, Vector3(u + 0.66, 0.0, 0.06), Vector3(u + 0.66, 0.26, 0.06))

	# End walls: extinguishers by the doors, notice boards, a clock.
	var west := _wall_frame(Vector3(bounds.minX, 0, cz), PI / 2)
	var east := _wall_frame(Vector3(bounds.maxX, 0, cz), -PI / 2)
	# In the west frame x runs towards -z, so the doors are at u = cz - door_z.
	var door_u := cz - door_z
	_extinguisher(west, door_u - 1.5)
	_extinguisher(east, hall_d * 0.3)
	_notice_board(west, door_u - 3.0 if door_u - 3.0 > -hall_d / 2.0 + 1.0 else hall_d * 0.25, rng)
	_notice_board(east, -hall_d * 0.28, rng)
	_clock(west, Vector3(0.0, 4.75, 0.03))


func _wall_frame(pos: Vector3, yaw: float) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = yaw
	hall.add_child(n)
	return n


func _banner(wall: Node3D, text: String, colour: Color, ink: Color, pos: Vector3) -> void:
	# Letters about 0.3 m tall, smaller if that would make it too long.
	var font := ThemeDB.fallback_font
	var text_w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 96).x
	var px := minf(0.0032, 3.8 / text_w)
	var w := maxf(1.8, text_w * px + 0.45)
	var quad := QuadMesh.new()
	quad.size = Vector2(w, 0.66)
	_mesh(wall, quad, _plain(colour, 0.75), pos, false)
	# Eyelets in the corners.
	var eyelet := _plain(Color8(0xc0, 0xc4, 0xc8), 0.3, 0.8)
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			_box(wall, eyelet, Vector3(0.025, 0.025, 0.004), pos + Vector3(sx * (w / 2.0 - 0.05), sy * 0.28, 0.002))
	var label := Label3D.new()
	label.text = text
	label.font = font
	label.font_size = 96
	label.pixel_size = px
	label.outline_size = 0
	label.modulate = ink
	label.shaded = true
	label.double_sided = false
	label.position = pos + Vector3(0, 0, 0.004)
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	wall.add_child(label)


func _extinguisher(wall: Node3D, u: float) -> void:
	var red := _plain(Color8(0xc4, 0x16, 0x16), 0.35)
	var black := _plain(Color8(0x1a, 0x1a, 0x1a), 0.5)
	var body := CylinderMesh.new()
	body.top_radius = 0.075
	body.bottom_radius = 0.075
	body.height = 0.5
	_mesh(wall, body, red, Vector3(u, 0.55, 0.09), false)
	var head := CylinderMesh.new()
	head.top_radius = 0.025
	head.bottom_radius = 0.04
	head.height = 0.08
	_mesh(wall, head, black, Vector3(u, 0.84, 0.09), false)
	_box(wall, black, Vector3(0.06, 0.08, 0.02), Vector3(u, 0.62, 0.01))
	# The sign above it.
	_box(wall, red, Vector3(0.24, 0.3, 0.004), Vector3(u, 1.45, 0.003))
	var label := Label3D.new()
	label.text = "FIRE\nEXTINGUISHER"
	label.font_size = 32
	label.pixel_size = 0.0008
	label.outline_size = 0
	label.shaded = true
	label.double_sided = false
	label.position = Vector3(u, 1.45, 0.006)
	wall.add_child(label)


func _notice_board(wall: Node3D, u: float, rng: RandomNumberGenerator) -> void:
	var frame := _plain(Color8(0x8a, 0x8f, 0x96), 0.4, 0.5)
	var cork := _plain(Color8(0xa8, 0x7e, 0x55), 0.95)
	_box(wall, frame, Vector3(1.24, 0.94, 0.02), Vector3(u, 1.6, 0.01))
	_box(wall, cork, Vector3(1.18, 0.88, 0.02), Vector3(u, 1.6, 0.013))
	var papers := [Color8(0xf6, 0xf6, 0xf2), Color8(0xfa, 0xf0, 0xa8), Color8(0xd8, 0xe8, 0xf6), Color8(0xf6, 0xd6, 0xd6)]
	for i in 7:
		var p := QuadMesh.new()
		p.size = Vector2(0.21, 0.297) if rng.randf() < 0.7 else Vector2(0.297, 0.21)
		var mi := _mesh(wall, p, _plain(papers[rng.randi() % papers.size()], 0.9),
			Vector3(u + rng.randf_range(-0.45, 0.45), 1.6 + rng.randf_range(-0.27, 0.27), 0.0245 + i * 0.0004), false)
		mi.rotation.z = rng.randf_range(-0.06, 0.06)


func _clock(wall: Node3D, pos: Vector3) -> void:
	var rim := CylinderMesh.new()
	rim.top_radius = 0.2
	rim.bottom_radius = 0.2
	rim.height = 0.04
	_mesh(wall, rim, _plain(Color8(0x22, 0x22, 0x24), 0.4), pos, false).rotation.x = PI / 2
	var face := CylinderMesh.new()
	face.top_radius = 0.18
	face.bottom_radius = 0.18
	face.height = 0.042
	_mesh(wall, face, _plain(Color8(0xf4, 0xf4, 0xf0), 0.6), pos, false).rotation.x = PI / 2
	var hand := _plain(Color8(0x14, 0x14, 0x14), 0.5)
	# Ten to two.
	for h in [[0.12, deg_to_rad(60.0), 0.012], [0.16, deg_to_rad(-60.0), 0.008]]:
		var bh := _box(wall, hand, Vector3(h[2], h[0], 0.004), pos + Vector3(0, 0, 0.024))
		bh.rotation.z = h[1]
		bh.translate_object_local(Vector3(0, h[0] / 2.0, 0))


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
