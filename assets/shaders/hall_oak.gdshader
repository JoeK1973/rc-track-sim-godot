// Oak veneer for the hall's doors: vertical grain from the shared noise.
// UV is metres across and up the door.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, shadows_disabled;

uniform sampler2D macro_noise : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

varying vec3 paint;

void vertex() {
	paint = pow(COLOR.rgb, vec3(2.2));
}

void fragment() {
	float wander = texture(macro_noise, UV * vec2(0.5, 0.35)).r;
	float broad = texture(macro_noise, vec2(UV.x * 1.6 + wander * 0.12, UV.y * 0.11)).r;
	float fine = texture(macro_noise, vec2(UV.x * 9.0 + wander * 0.5, UV.y * 0.3)).r;
	ALBEDO = paint * (0.72 + 0.34 * broad + 0.22 * fine);
	ROUGHNESS = 0.45;
}
