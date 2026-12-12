// Things in the hall that give off light (lamps, exit signs): vertex colour,
// with the brightness in its alpha (1 = 8 times white).
shader_type spatial;
render_mode unshaded, shadows_disabled;

varying vec3 light_colour;

void vertex() {
	light_colour = pow(COLOR.rgb, vec3(2.2)) * COLOR.a * 8.0;
}

void fragment() {
	ALBEDO = light_colour;
}
