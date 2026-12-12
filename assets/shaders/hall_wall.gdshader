// The club hall's blockwork, worked out from the wall's own measurements (UV is
// metres along and up the wall), so blocks are the same real size on a hall of
// any size: big tan and brown blocks with pale mortar, and a thin course of
// light grey bricks at door-head height. Mortar lines fade out with distance
// instead of shimmering.
//
// Vertex colour: r = a soldier-brick lintel instead of blocks, g = blocks
// drilled for climbing holds, b = light from the lamp above. UV2.x tells the
// walls apart.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D macro_noise : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 block = vec2(0.45, 0.225);
uniform float band_bottom = 2.025;
uniform float band_height = 0.075;
uniform float eaves = 6.4;

varying flat float wall_id;
varying vec4 tint;
varying vec3 right_dir;

void vertex() {
	wall_id = UV2.x;
	tint = COLOR;
	// Along the wall, for tilting the normal at the block edges.
	right_dir = cross(vec3(0.0, 1.0, 0.0), (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

// How much of a pixel (w wide, centred on x) the joint at each whole number
// covers; half is half the joint's width. All in block units.
float joint(float x, float w, float half_width) {
	float d = abs(fract(x + 0.5) - 0.5);
	return clamp((half_width - d) / w + 0.5, 0.0, 1.0) * min(1.0, 2.0 * half_width / w);
}

void fragment() {
	vec2 p = UV;
	float above = step(band_bottom + band_height, p.y);
	float in_band = step(band_bottom, p.y) * (1.0 - above) * (1.0 - step(0.5, tint.r));
	float lintel = step(0.5, tint.r);

	// Courses are counted from the floor, and again from the top of the band.
	vec2 size = block;
	vec2 q = vec2(p.x, p.y - above * (band_bottom + band_height));
	if (in_band > 0.5) {
		size = vec2(0.225, band_height);
		q.y = p.y - band_bottom;
	} else if (lintel > 0.5) {
		size = vec2(0.075, 0.225);
	}
	vec2 g = q / size;
	float row = floor(g.y);
	// Running bond; a lintel's bricks stand side by side.
	g.x += (1.0 - lintel) * (mod(row + above, 2.0) * 0.5 + in_band * 0.25);
	vec2 id = vec2(floor(g.x), row + above * 40.0 + in_band * 90.0 + wall_id * 131.0);

	vec2 w = max(fwidth(p) / size, vec2(1e-4));
	// Slightly ragged joints.
	float ragged = texture(macro_noise, p * 1.7 + wall_id * 0.3).r - 0.5;
	vec2 half_joint = vec2(0.0075) * (1.0 + ragged * 0.9) / size;
	float jx = joint(g.x, w.x, half_joint.x);
	float jy = joint(g.y, w.y, half_joint.y);
	float mortar = max(jx, jy);

	// Each block its own shade, between warm tan and dark brown.
	float h1 = hash(id);
	float h2 = hash(id + 17.3);
	float h3 = hash(id + 41.9);
	float big = texture(macro_noise, p / 11.0 + wall_id * 0.37).r;
	float mid = texture(macro_noise, p / 1.3 + vec2(0.37, 0.71) + h1).r;
	float grain = texture(macro_noise, p * 2.9 + h2).r;
	vec3 tan_block = vec3(0.425, 0.312, 0.178);
	vec3 brown_block = vec3(0.232, 0.160, 0.095);
	vec3 olive_block = vec3(0.275, 0.212, 0.112);
	vec3 base = mix(brown_block, tan_block, clamp(h1 * 0.75 + (big - 0.5) * 0.9 + 0.08, 0.0, 1.0));
	base = mix(base, olive_block, h2 * 0.5);
	base = mix(base, vec3(0.330, 0.195, 0.120), step(0.965, h3) * 0.5); // the odd reddish one
	vec3 grey = mix(vec3(0.38, 0.355, 0.33), vec3(0.52, 0.495, 0.465), h1);
	base = mix(base, grey, max(in_band, lintel));
	// Darker towards the edges of a block, mottled in the middle.
	vec2 e = abs(fract(g) - 0.5) * 2.0;
	float face = 1.0 - 0.16 * smoothstep(0.55, 1.0, max(e.x, e.y)) * (1.0 - smoothstep(0.1, 0.5, w.x));
	base *= face * (0.84 + 0.22 * mid + 0.16 * (grain - 0.5));
	// Holes for climbing holds, one in the middle of each block.
	vec2 centre = (fract(g) - 0.5) * size;
	float hole = (1.0 - smoothstep(0.004, 0.008 + fwidth(p.x), length(centre))) * tint.g * (1.0 - lintel) * (1.0 - in_band);
	base *= 1.0 - 0.6 * hole * clamp(0.008 / fwidth(p.x), 0.0, 1.0);

	vec3 mortar_colour = vec3(0.62, 0.55, 0.43) * (0.85 + 0.3 * grain);
	vec3 albedo = mix(base, mortar_colour, mortar);

	// Grime and scuffs along the bottom; brighter where the lamps catch the
	// top of the wall beside each column.
	float scuff = texture(macro_noise, vec2(p.x / 0.9, p.y / 0.25) + vec2(0.13, 0.4)).r;
	albedo *= 1.0 - 0.2 * (1.0 - smoothstep(0.0, 0.8, p.y)) * smoothstep(0.35, 0.75, scuff);
	float lamp = tint.b * tint.b * smoothstep(2.0, eaves - 0.6, p.y);
	albedo *= mix(0.94, 1.0, smoothstep(0.0, 4.0, p.y)) + 0.7 * lamp;
	ALBEDO = albedo;

	// Joints are raked back a little: tilt the normal at the block edges.
	float near = 1.0 - smoothstep(0.05, 0.3, w.y);
	vec2 tilt = vec2(0.0);
	if (near > 0.0) {
		vec2 c = fract(g) - 0.5;
		vec2 to_edge = (0.5 - abs(c)) * size;
		vec2 lip = smoothstep(vec2(0.016), vec2(0.008), to_edge) * smoothstep(vec2(0.003), vec2(0.008), to_edge);
		tilt = sign(c) * lip * 0.5 * near;
	}
	vec3 right_vs = (VIEW_MATRIX * vec4(right_dir, 0.0)).xyz;
	vec3 up_vs = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	NORMAL = normalize(NORMAL + right_vs * tilt.x + up_vs * tilt.y);
	ROUGHNESS = 0.92;
	SPECULAR = 0.3;
}
