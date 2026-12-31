shader_type canvas_item;
// The blue paint in the original graphics: the main colour, or the second colour under a pattern.
uniform vec4 c1 : source_color = vec4(1.0, 0.0, 0.0, 1.0);
uniform vec4 c2 : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform sampler2D pat : filter_linear_mipmap;
uniform bool has_pat = false;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float m = smoothstep(0.10, 0.45, (c.b - max(c.r, c.g)) / max(c.b, 0.001)) * step(0.05, c.b);
	vec3 p = c1.rgb;
	if (has_pat) p = mix(c2.rgb, c1.rgb, texture(pat, UV).r);
	COLOR = vec4(mix(c.rgb, p * c.b, m), c.a);
}
