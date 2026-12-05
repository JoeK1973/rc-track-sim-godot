// Painted blockwork for the hall walls: the photo blocks, broken up so they
// don't look printed. Large soft patches where the paint has aged unevenly,
// grime and scuffs along the bottom, faint streaks under the roof, and a
// harder-wearing painted band round the lower wall, as many sports halls
// have. Variation is in world space, so no two walls match.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D macro_noise : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec2 uv_scale = vec2(1.0);
uniform vec3 paint = vec3(1.3, 1.27, 1.2); // linear colour factor on the photo
uniform vec3 band_paint = vec3(0.16, 0.25, 0.42); // linear colour of the band paint
uniform float band_height = 1.2;
uniform float wall_height = 7.5;

varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = UV * uv_scale;
	vec3 photo = texture(albedo_tex, uv).rgb * texture(ao_tex, uv).r;
	// Along the wall (each wall runs along x or z) and up it, in metres.
	vec2 p = vec2(world.x + world.z, world.y);

	float big = texture(macro_noise, p / 9.0).r;
	float mid = texture(macro_noise, p / 2.3 + vec2(0.37, 0.71)).r;
	float stain = smoothstep(0.2, 0.85, big * 0.65 + mid * 0.35);

	// The lower band, with a soft-edged line where the two paints meet. Its
	// colour takes the blocks' light and shade, not their beige.
	float band = 1.0 - smoothstep(band_height - 0.004, band_height + 0.004, world.y);
	float shade = dot(photo, vec3(0.3, 0.59, 0.11)) / max(0.05, dot(textureLod(albedo_tex, vec2(0.5), 12.0).rgb, vec3(0.3, 0.59, 0.11)));
	vec3 albedo = mix(photo * paint, band_paint * shade, band) * mix(0.8, 1.05, stain);

	// Grime and scuffs from feet, tables and boxes along the bottom.
	float scuff = texture(macro_noise, vec2(p.x / 0.9, p.y / 0.25) + vec2(0.13, 0.4)).r;
	float low = (1.0 - smoothstep(0.0, 0.7, world.y)) * smoothstep(0.35, 0.75, scuff);
	albedo *= 1.0 - 0.22 * low;
	// Faint streaks running down from the roof.
	float streak = texture(macro_noise, vec2(p.x / 0.6, p.y / 14.0) + vec2(0.6, 0.2)).r;
	albedo *= 1.0 - 0.1 * smoothstep(0.55, 0.85, streak) * smoothstep(wall_height * 0.45, wall_height, world.y);
	ALBEDO = albedo;

	NORMAL_MAP = texture(normal_tex, uv).rgb;
	// Eggshell paint on the band, flat emulsion above; scuffs are shinier.
	ROUGHNESS = mix(0.86, 0.62, band) - 0.08 * low + (mid - 0.5) * 0.06;
}
