## Bakes soft "ambient occlusion" for the ground (hall floor and race carpet):
## how much of the sky above each point is blocked by nearby things such as
## barrier pipes, tables, the rostrum and the timing board. Port of
## components/drive/groundBake.ts, same directions and weighting.
##
## The web version renders depth maps itself and compares them in a shader.
## Here Godot's shadow maps do that part: a private scene holds copies of the
## occluders and a white "receiver" plane just above the floor, seen from
## straight above. Four directional lights at a time shine from the bake
## directions; the receiver's light() function adds up how lit each point is,
## and the rounds are summed into a float texture. A few dozen frames after
## the track loads the result becomes the floor and carpet ambient-occlusion
## map.
extends Node

const HallBuilder = preload("res://scripts/hall_builder.gd")

const SAMPLES := 96
const LIGHTS_PER_ROUND := 4
const TEXELS_PER_METRE := 80.0
const MAX_SIZE := 4096
const MIN_ELEVATION := deg_to_rad(12.0)

const RECEIVER_SHADER := """
shader_type spatial;
render_mode specular_disabled, ambient_light_disabled;
uniform float weight;
void fragment() { ALBEDO = vec3(1.0); }
void light() { DIFFUSE_LIGHT += vec3(ATTENUATION * weight); }
"""

## Adds each round into the float accumulation target, undoing the sRGB
## encoding of the 8-bit 3D output first.
const ACCUMULATE_SHADER := """
shader_type canvas_item;
render_mode %s;
uniform float weight;
uniform sampler2D round_tex : filter_nearest;
void fragment() {
	vec3 c = texture(round_tex, UV).rgb;
	vec3 lin = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
	COLOR = vec4(lin * weight, 1.0);
}
"""

signal finished(texture: Texture2D)


## occluder_roots: nodes whose meshes block light (not the floor, walls or
## ceiling: those are skipped). bounds: {minX, maxX, minZ, maxZ}.
func bake(occluder_roots: Array, bounds: Dictionary) -> void:
	var size_x: float = bounds.maxX - bounds.minX
	var size_z: float = bounds.maxZ - bounds.minZ
	var px := Vector2i(mini(MAX_SIZE, ceili(size_x * TEXELS_PER_METRE)), mini(MAX_SIZE, ceili(size_z * TEXELS_PER_METRE)))
	var centre := Vector3((bounds.minX + bounds.maxX) / 2.0, 0.0, (bounds.minZ + bounds.maxZ) / 2.0)

	# The private scene: occluders, receiver, camera looking straight down.
	var view := SubViewport.new()
	view.size = px
	view.own_world_3d = true
	view.world_3d = World3D.new()
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(view)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	var cam := Camera3D.new()
	cam.environment = env
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = size_z
	cam.near = 1.0
	cam.far = 40.0
	# Looking down with "up" towards -z: image x = world x, image y = world z.
	cam.transform = Transform3D(Basis(Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)), centre + Vector3(0, 30, 0))
	view.add_child(cam)
	cam.current = true

	var occluders := 0
	for root in occluder_roots:
		occluders += _copy_occluders(root, view)
	var receiver := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(size_x, size_z)
	receiver.mesh = plane
	receiver.position = centre + Vector3(0, 0.004, 0)
	receiver.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var receiver_mat := ShaderMaterial.new()
	var receiver_shader := Shader.new()
	receiver_shader.code = RECEIVER_SHADER
	receiver_mat.shader = receiver_shader
	receiver_mat.set_shader_parameter("weight", 1.0 / LIGHTS_PER_ROUND)
	receiver.material_override = receiver_mat
	view.add_child(receiver)

	var lights: Array[DirectionalLight3D] = []
	for i in LIGHTS_PER_ROUND:
		var light := DirectionalLight3D.new()
		light.shadow_enabled = true
		light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		light.directional_shadow_max_distance = 45.0
		light.shadow_blur = 1.0
		light.shadow_bias = 0.03
		light.shadow_normal_bias = 0.5
		view.add_child(light)
		lights.append(light)

	# Float target the rounds are added into.
	var acc := SubViewport.new()
	acc.size = px
	acc.use_hdr_2d = true
	acc.transparent_bg = false
	acc.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	acc.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(acc)
	var rect := ColorRect.new()
	rect.size = Vector2(px)
	var first_mat := _accumulate_material("blend_mix", view.get_texture())
	var add_mat := _accumulate_material("blend_add", view.get_texture())
	rect.material = first_mat
	acc.add_child(rect)

	var rounds := SAMPLES / LIGHTS_PER_ROUND
	for r in rounds:
		for j in LIGHTS_PER_ROUND:
			var dir := _direction(r * LIGHTS_PER_ROUND + j)
			var up := Vector3(0, 0, 1) if absf(dir.y) > 0.999 else Vector3.UP
			# A directional light shines along its -Z.
			lights[j].transform = Transform3D(Basis.looking_at(-dir, up), centre + dir * 20.0)
		view.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		rect.material = first_mat if r == 0 else add_mat
		(rect.material as ShaderMaterial).set_shader_parameter("weight", 1.0 / rounds)
		acc.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		if not is_inside_tree():
			return

	var image := acc.get_texture().get_image()
	image.convert(Image.FORMAT_RGBH)
	image.generate_mipmaps()
	var texture := ImageTexture.create_from_image(image)
	view.queue_free()
	acc.queue_free()
	print("Ground occlusion baked: %d × %d, %d occluders" % [px.x, px.y, occluders])
	finished.emit(texture)


func _accumulate_material(mode: String, round_tex: Texture2D) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = ACCUMULATE_SHADER % mode
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("round_tex", round_tex)
	return mat


## Cosine-weighted directions over the hemisphere (Hammersley sequence),
## skipping the lowest elevations, which the hall walls would block anyway.
static func _direction(i: int) -> Vector3:
	var bits := i
	bits = ((bits << 16) | (bits >> 16)) & 0xffffffff
	bits = (((bits & 0x55555555) << 1) | ((bits & 0xaaaaaaaa) >> 1)) & 0xffffffff
	bits = (((bits & 0x33333333) << 2) | ((bits & 0xcccccccc) >> 2)) & 0xffffffff
	bits = (((bits & 0x0f0f0f0f) << 4) | ((bits & 0xf0f0f0f0) >> 4)) & 0xffffffff
	bits = (((bits & 0x00ff00ff) << 8) | ((bits & 0xff00ff00) >> 8)) & 0xffffffff
	var u := (i + 0.5) / SAMPLES
	var v := float(bits) / 4294967296.0
	var sin_min := sin(MIN_ELEVATION)
	var cos_theta := sqrt(1.0 - u * (1.0 - sin_min * sin_min))
	var sin_theta := sqrt(1.0 - cos_theta * cos_theta)
	var phi := TAU * v
	return Vector3(sin_theta * cos(phi), cos_theta, sin_theta * sin(phi))


## Copies the meshes under root into the bake scene (sharing their meshes),
## skipping walls, windows, ceiling and roof as the web version does.
func _copy_occluders(root: Node, view: SubViewport) -> int:
	var count := 0
	for child in root.get_children():
		count += _copy_occluders(child, view)
	if not (root is GeometryInstance3D) or root.has_meta("no_bake"):
		return count
	var gi := root as GeometryInstance3D
	if not gi.is_visible_in_tree() or (gi.layers & HallBuilder.ROOF_LAYER) != 0:
		return count
	if gi.get_aabb().size != Vector3.ZERO and (gi.global_transform * gi.get_aabb()).position.y > 4.0:
		return count # windows, ceiling, light fittings
	var copy: GeometryInstance3D = null
	if gi is MeshInstance3D and (gi as MeshInstance3D).mesh != null:
		var mi := MeshInstance3D.new()
		mi.mesh = (gi as MeshInstance3D).mesh
		copy = mi
	elif gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh != null:
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = (gi as MultiMeshInstance3D).multimesh
		copy = mmi
	if copy == null:
		return count
	copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	view.add_child(copy)
	copy.global_transform = gi.global_transform
	return count + 1
