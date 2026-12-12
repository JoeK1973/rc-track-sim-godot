## The car as drawn: port of buildCarModel() in components/drive/carModel.ts
## (the Blender-made parts) and poseWheels() in TrackDriveSim.tsx.
##
## Local frame: +x forward, +y up, +z to the car's right (same as the web sim).
## The web sim paints the livery onto a canvas at run time; here it is a PNG
## baked from that same code (tools/bake_livery/). Without it the body
## falls back to the livery's base colour.
extends Node3D

const Assets = preload("res://scripts/assets.gd")
const CarPhysics = preload("res://scripts/car_physics.gd")
const Liveries = preload("res://scripts/liveries.gd")

const WHEEL_TRACK := 0.082
## Base colours of the website's liveries (carModel.ts LIVERIES), used when a
## livery's baked texture is missing.
const LIVERY_BASES := {"blaze": Color("#1f56d1"), "venom": Color("#2bd13e"), "silver": Color("#c3c8ce"),
	"scarlet": Color("#d91f26"), "sunburst": Color("#ffcc12")}

## Set before adding to the scene, or later with set_livery(): a stock id or
## a custom livery's ("custom:<file>", scripts/liveries.gd).
var livery := "blaze"
## Set before adding to the scene: the detailed body (touring_car_hi.glb, the
## Livery Viewer's) in place of the game's.
var hi_detail := false
var _body_material: StandardMaterial3D
var _body_atlas := true # the converted body (atlas) rather than the Blender one
var _touring := false # the touring car model (touring_car.glb)
var _touring_blaze: Texture2D # its own body texture (the blaze livery)
var front_pivots: Array[Node3D] = []
var pivots: Array[Node3D] = [] # FR, FL, RR, RL
var pivot_heights: Array[float] = []
## pivots[i] uses the physics' wheel travel[TRAVEL_INDEX[i]] (FL, FR, RL, RR).
const TRAVEL_INDEX := [1, 0, 3, 2]
var spinners: Array[Node3D] = []


func _ready() -> void:
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.roughness = 0.32
	paint.metallic = 0.05
	paint.clearcoat_enabled = true
	paint.clearcoat = 1.0
	paint.clearcoat_roughness = 0.05
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	paint.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC

	var wing_lexan := StandardMaterial3D.new()
	wing_lexan.albedo_color = Color(0xf4 / 255.0, 0xf8 / 255.0, 1.0, 0.32)
	wing_lexan.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wing_lexan.roughness = 0.05
	wing_lexan.clearcoat_enabled = true
	wing_lexan.clearcoat = 1.0
	wing_lexan.cull_mode = BaseMaterial3D.CULL_DISABLED
	wing_lexan.render_priority = 2

	var car := Assets.scene("res://assets/models/car.glb")
	# The touring car (website tools/blender/convert_touring_car.py) is
	# preferred: body only, plus the wheel pivots WheelFR/FL/RR/RL.
	var touring: Node3D = Assets.scene("res://assets/models/touring_car_hi.glb") if hi_detail else null
	if touring == null:
		touring = Assets.scene("res://assets/models/touring_car.glb")
	var converted := Assets.scene("res://assets/models/car_body.glb") if touring == null else null
	if car == null:
		push_error("car.glb missing")
		return
	_vertex_colours(car)

	# Body: the converted body (car_body.glb) with the livery atlas is
	# preferred; the Blender-built body (car.glb) stands in if it's missing.
	var body: Node3D = null
	var wheel_points := {}
	if touring != null:
		body = touring.find_child("Body", true, false) as Node3D
		if body != null:
			for n in ["WheelFR", "WheelFL", "WheelRR", "WheelRL"]:
				var point := touring.find_child(n, true, false) as Node3D
				if point != null:
					wheel_points[n] = point.position
			var mi := Assets.meshes(body)[0] as MeshInstance3D
			# The painted surface; the underside ("Underside", plain dark grey)
			# and the windows ("Glass", tinted see-through) keep their own.
			var paint_surface := 0
			for s in mi.mesh.get_surface_count():
				var sm := Assets.surface_material(mi, s)
				if sm != null and not UNPAINTED.has(sm.resource_name):
					paint_surface = s
					break
			var source := Assets.surface_material(mi, paint_surface) as StandardMaterial3D
			var m := (source.duplicate() if source != null else StandardMaterial3D.new()) as StandardMaterial3D
			# Painted Lexan: the model's metalness map reads as chrome.
			m.metallic_texture = null
			m.metallic = 0.05
			m.clearcoat_enabled = true
			m.clearcoat = 1.0
			m.clearcoat_roughness = 0.06
			m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			# No normal map: Tripo's has its own paint scheme in it as bumps,
			# which shows through every livery. The mesh carries the shape.
			m.normal_enabled = false
			m.normal_texture = null
			_touring_blaze = m.albedo_texture
			_body_material = m
			_touring = true
			for mesh in Assets.meshes(body):
				var mesh_instance := mesh as MeshInstance3D
				for s in mesh_instance.mesh.get_surface_count():
					var sm := Assets.surface_material(mesh_instance, s)
					if sm == null or not UNPAINTED.has(sm.resource_name):
						mesh_instance.set_surface_override_material(s, m)
	if body == null and converted != null:
		body = converted.find_child("Body", true, false) as Node3D
		if body != null:
			var m := paint.duplicate() as StandardMaterial3D
			_body_material = m
			_set_all(body, m)
	if body == null:
		body = car.find_child("Body", true, false) as Node3D
		var m := paint.duplicate() as StandardMaterial3D
		m.cull_mode = BaseMaterial3D.CULL_BACK
		_body_material = m
		_body_atlas = false
		_set_all(body, m)
	set_livery(livery)
	_adopt(body)

	for part_name in ([] if _touring else ["Chassis", "Wing"]):
		var part := car.find_child(part_name, true, false) as Node3D
		if part == null:
			continue
		if part_name == "Wing":
			# The clear Lexan parts get the transparent material; the stands
			# keep their black plastic.
			for mi in Assets.meshes(part):
				var mesh_instance: MeshInstance3D = mi
				for s in mesh_instance.mesh.get_surface_count():
					var mat := Assets.surface_material(mesh_instance, s)
					if mat != null and mat.resource_name.begins_with("WingLexan"):
						mesh_instance.set_surface_override_material(s, wing_lexan)
						mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_adopt(part)

	# Wheels.
	var wheel_model := car.find_child("Wheel", true, false) as Node3D
	_real_rims(wheel_model)
	var places := [
		[CarPhysics.CAR_A, WHEEL_TRACK, true],
		[CarPhysics.CAR_A, -WHEEL_TRACK, true],
		[-CarPhysics.CAR_B, WHEEL_TRACK, false],
		[-CarPhysics.CAR_B, -WHEEL_TRACK, false],
	]
	var point_names := ["WheelFR", "WheelFL", "WheelRR", "WheelRL"]
	for i in places.size():
		var place: Array = places[i]
		var pivot := Node3D.new()
		pivot.position = wheel_points.get(point_names[i], Vector3(place[0], CarPhysics.WHEEL_RADIUS, place[1]))
		var spinner := Node3D.new()
		var wheel := Node3D.new()
		if place[1] < 0:
			# Outer face away from the car: turned round, not mirrored (a mirrored
			# wheel shades itself, its shadow pass culling the wrong faces).
			wheel.rotation.y = PI
		if wheel_model != null:
			var w := wheel_model.duplicate() as Node3D
			w.position = Vector3.ZERO
			wheel.add_child(w)
		spinner.add_child(wheel)
		pivot.add_child(spinner)
		add_child(pivot)
		spinners.append(spinner)
		pivots.append(pivot)
		pivot_heights.append(pivot.position.y)
		if place[2]:
			front_pivots.append(pivot)

	car.free()
	if converted != null:
		converted.free()
	if touring != null:
		touring.free()

	_add_contact_shadow()


## The real wheels: 53 mm rims in 64 mm tyres. car.glb's tyre is right
## (64 mm) but its rim is 47 mm, so the rim's parts (everything but the
## rubber) are widened about the axle (the mesh's z axis).
const RIM_DIAMETER := 0.053
const MODEL_RIM_DIAMETER := 0.0472


## The touring body's surfaces no livery paints over.
const UNPAINTED := ["Underside", "Glass"]


func _real_rims(model: Node3D) -> void:
	if model == null:
		return
	var k := RIM_DIAMETER / MODEL_RIM_DIAMETER
	for mi in Assets.meshes(model):
		var mesh_instance := mi as MeshInstance3D
		var src := mesh_instance.mesh
		var out := ArrayMesh.new()
		for s in src.get_surface_count():
			var arrays := src.surface_get_arrays(s)
			var mat := Assets.surface_material(mesh_instance, s)
			if mat == null or not mat.resource_name.begins_with("Rubber"):
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				for i in verts.size():
					verts[i] = Vector3(verts[i].x * k, verts[i].y * k, verts[i].z)
				arrays[Mesh.ARRAY_VERTEX] = verts
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.surface_set_material(s, src.surface_get_material(s))
		mesh_instance.mesh = out


func _adopt(node: Node3D) -> void:
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.owner = null
	add_child(node)
	for mi in Assets.meshes(node):
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _set_all(node: Node, material: Material) -> void:
	for mi in Assets.meshes(node):
		(mi as MeshInstance3D).material_override = material


## three.js's glTF loader uses COLOR_0 (baked shading) as vertex colours.
func _vertex_colours(root: Node) -> void:
	for mi in Assets.meshes(root):
		var m: MeshInstance3D = mi
		if m.mesh == null:
			continue
		for s in m.mesh.get_surface_count():
			var mat := Assets.surface_material(m, s)
			if mat is StandardMaterial3D and not (mat as StandardMaterial3D).vertex_color_use_as_albedo:
				var copy := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
				copy.vertex_color_use_as_albedo = true
				m.set_surface_override_material(s, copy)


## Soft contact shadow so the car sits on the carpet.
func _add_contact_shadow() -> void:
	var w := 256
	var h := 160
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	# A rounded rectangle (40, 38, 176 × 84, radius 30) blurred by ~14 px.
	var rx0 := 40.0 + 30.0
	var rx1 := 216.0 - 30.0
	var ry0 := 38.0 + 30.0
	var ry1 := 122.0 - 30.0
	for y in h:
		for x in w:
			var dx := maxf(0.0, maxf(rx0 - x, x - rx1))
			var dy := maxf(0.0, maxf(ry0 - y, y - ry1))
			var sd := sqrt(dx * dx + dy * dy) - 30.0
			var a := 0.75 / (1.0 + exp(1.702 * sd / 14.0))
			img.set_pixel(x, y, Color(0, 0, 0, a))
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.render_priority = 1
	var plane := PlaneMesh.new()
	plane.size = Vector2(0.62, 0.36)
	var mi := MeshInstance3D.new()
	mi.mesh = plane
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position.y = 0.0025
	add_child(mi)


## Positive Ackermann: the inside wheel turns more than the outside one (25°
## and 18° at full lock). front_pivots[0] is the right wheel, [1] the left.
## One of the website's liveries: blaze, venom, silver, scarlet, sunburst.
func set_livery(id: String) -> void:
	livery = id if LIVERY_BASES.has(id) or Liveries.is_custom(id) else "blaze"
	if _body_material == null:
		return
	if Liveries.is_custom(livery):
		# The player's own design: only the touring car has its layout.
		var custom := Liveries.texture(livery, Liveries.MAX_SIZE if hi_detail else Liveries.TRACK_SIZE) if _touring else null
		if custom != null:
			_body_material.albedo_texture = custom
			_body_material.metallic = 0.05
			return
		livery = "blaze"
	if _touring:
		var tex: Texture2D = Assets.texture("res://assets/textures/livery/touring_%s.jpg" % livery)
		_body_material.albedo_texture = tex if tex != null else _touring_blaze
		_body_material.metallic = 0.55 if livery == "silver" else 0.05
		return
	var file := ("body_atlas_%s.png" if _body_atlas else "body_livery_%s.png") % livery
	var tex := Assets.texture("res://assets/textures/livery/" + file)
	_body_material.albedo_texture = tex
	_body_material.albedo_color = Color.WHITE if tex != null else LIVERY_BASES[livery]
	_body_material.metallic = 0.55 if livery == "silver" else 0.05
	_body_material.roughness = 0.38 if livery == "silver" else 0.32


## travel: each wheel's suspension travel from ride height (m, FL FR RL RR),
## or empty to leave them at ride height.
func pose_wheels(steer: float, wheel_spin: float, travel: Array = []) -> void:
	if front_pivots.size() < 2:
		return
	if travel.size() == 4:
		for i in pivots.size():
			pivots[i].position.y = pivot_heights[i] + float(travel[TRAVEL_INDEX[i]])
	var lock_ratio := minf(1.0, absf(steer) / CarPhysics.MAX_STEER)
	var sgn := signf(steer)
	var inner := sgn * lock_ratio * CarPhysics.MAX_STEER_INNER
	var outer := sgn * lock_ratio * CarPhysics.MAX_STEER_OUTER
	front_pivots[0].rotation.y = -(inner if steer > 0.0 else outer)
	front_pivots[1].rotation.y = -(outer if steer > 0.0 else inner)
	for spinner in spinners:
		spinner.rotation.z = -wheel_spin
