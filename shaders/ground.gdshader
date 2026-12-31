shader_type canvas_item;
// Draws the map in a single rectangle. layer 0: ground, layer 1: walls (above the vehicles).
uniform sampler2DArray tiles : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D map_tex : filter_nearest, repeat_disable;
uniform vec2 map_size;
uniform int layer = 0;
void fragment() {
	vec2 w = UV * map_size;
	ivec2 c = ivec2(clamp(floor(w), vec2(0.0), map_size - 1.0));
	vec4 m = texelFetch(map_tex, c, 0);
	bool is_wall = int(m.g * 255.0 + 0.5) == 2;
	if (is_wall != (layer == 1)) discard;
	vec2 f = w - vec2(c);
	int v = int(m.r * 255.0 + 0.5);
	int k = v % 4;
	vec2 t = f;
	if (k == 1) t = vec2(1.0 - f.y, f.x);
	else if (k == 2) t = 1.0 - f;
	else if (k == 3) t = vec2(f.y, 1.0 - f.x);
	COLOR = vec4(textureGrad(tiles, vec3(t, float(v / 4)), dFdx(w), dFdy(w)).rgb, 1.0);
}
