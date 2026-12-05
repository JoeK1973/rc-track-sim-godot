// The race carpet: grey needle-punch with the photo texture for colour,
// fibre detail you can see up close, darker and smoother rubber laid down
// along the racing line, a slightly different shade on each 2 m roll with a
// fine gap at the seams, and a soft sheen at low angles. Everything is
// mapped in world space (metres on x and z).
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fibre_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D fibre_nor : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D macro_noise : hint_default_white, filter_linear_mipmap, repeat_enable;
// Rubber on the racing line (red, 0–1) over groove_rect (x, z, width, depth).
uniform sampler2D groove_tex : hint_default_black, filter_linear, repeat_disable;
uniform vec4 groove_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform float groove_strength = 0.0;
// Baked contact shadows from things standing on the carpet.
uniform sampler2D ao_tex : hint_default_white, filter_linear, repeat_disable;
uniform vec4 ao_rect = vec4(0.0, 0.0, 1.0, 1.0);

uniform float brightness = 0.42;
uniform float photo_tile = 2.0;
uniform float fibre_tile = 0.25;
uniform float fibre_contrast = 1.1;
uniform float normal_strength = 0.8;
uniform float fibre_normal_strength = 1.0;
// Where the first roll starts (its edge on z) and how wide the rolls are.
uniform float roll_origin = 0.0;
uniform float roll_width = 2.0;

varying vec3 world;

float hash(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 w = world.xz;
	vec3 base = texture(albedo_tex, w / photo_tile).rgb * brightness;

	// Fibres: two samples at different scales and angles so the tile
	// doesn't repeat visibly; far away the mipmaps average them to 1.
	float fibre_mean = textureLod(fibre_tex, vec2(0.5), 12.0).r;
	float f1 = texture(fibre_tex, w / fibre_tile).r;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	float f2 = texture(fibre_tex, rot * w / (fibre_tile * 1.37) + vec2(0.31, 0.17)).r;
	float fib = mix(f1, f2, 0.4) - fibre_mean;

	float groove = clamp(texture(groove_tex, (w - groove_rect.xy) / groove_rect.zw).r * groove_strength, 0.0, 1.0);

	// Each roll a touch lighter or darker (the pile lies a different way),
	// and a fine dark gap where two rolls meet.
	float s = (w.y - roll_origin) / roll_width;
	float roll = 1.0 + (hash(floor(s) + 3.0) - 0.5) * 0.07;
	float seam_d = abs(s - round(s)) * roll_width;
	float seam = 1.0 - 0.25 * (1.0 - smoothstep(0.0006, 0.003, seam_d));
	// Big soft patches: wear, cleaning, slightly uneven dye.
	float macro = mix(0.92, 1.06, texture(macro_noise, w / 3.5).r);

	// Fibres flatten and matt together under the rubber.
	float detail = 1.0 + fib * fibre_contrast * mix(1.0, 0.45, groove);
	vec3 albedo = base * detail * roll * macro * seam;
	albedo = mix(albedo, albedo * vec3(0.42, 0.41, 0.4), groove);
	ALBEDO = albedo;

	vec3 n1 = texture(normal_tex, w / photo_tile).rgb * 2.0 - 1.0;
	vec3 n2 = texture(fibre_nor, w / fibre_tile).rgb * 2.0 - 1.0;
	n1.xy *= normal_strength;
	n2.xy *= fibre_normal_strength * mix(1.0, 0.4, groove);
	vec3 n = normalize(vec3(n1.xy + n2.xy, n1.z * n2.z));
	NORMAL_MAP = n * 0.5 + 0.5;

	ROUGHNESS = clamp(mix(0.93, 0.86, groove) - fib * 0.06, 0.0, 1.0);
	// Low: pile scatters light; on dark carpet a high value just reflects the
	// ambient evenly and hides the rubber and fibres.
	SPECULAR = mix(0.1, 0.06, groove);
	// Cloth-like sheen at grazing angles; less where it's matted down.
	RIM = 0.3 * (1.0 - groove * 0.7);
	RIM_TINT = 0.6;

	AO = texture(ao_tex, (w - ao_rect.xy) / ao_rect.zw).r;
	AO_LIGHT_AFFECT = 0.0;
}
