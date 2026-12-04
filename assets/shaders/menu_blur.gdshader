// Behind the desktop menu: the live hall, blurred and darkened, with a vignette.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float blur_lod = 3.2;
uniform float brightness = 0.5;

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE * exp2(blur_lod) * 1.5;
	vec3 c = vec3(0.0);
	float w = 0.0;
	for (int y = -2; y <= 2; y++) {
		for (int x = -2; x <= 2; x++) {
			float k = exp(-float(x * x + y * y) / 4.0);
			c += textureLod(screen_tex, SCREEN_UV + vec2(float(x), float(y)) * px, blur_lod).rgb * k;
			w += k;
		}
	}
	c /= w;
	float d = distance(SCREEN_UV, vec2(0.5, 0.45));
	c *= brightness * mix(1.0, 0.45, smoothstep(0.25, 0.85, d));
	COLOR = vec4(c, 1.0);
}
