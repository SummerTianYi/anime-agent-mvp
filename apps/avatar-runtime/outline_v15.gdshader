shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled, ambient_light_disabled;
// Look 1.5 ink line: inverted hull, constant in pixels up close and capped in
// world size so that it stays fine at desktop scale.
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float width_px = 2.0;
uniform float push = 0.0;
uniform vec3 tint = vec3(0.35, 0.33, 0.45);
void vertex() {
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	v.xyz *= 1.0 + push / max(length(v.xyz), 0.001);
	vec4 clip = PROJECTION_MATRIX * v;
	vec3 vn = normalize(MODELVIEW_NORMAL_MATRIX * NORMAL);
	vec2 dir = (PROJECTION_MATRIX * vec4(vn, 0.0)).xy;
	float l = length(dir);
	if (l > 1e-5) clip.xy += dir / l * min(width_px, 0.0009 * abs(PROJECTION_MATRIX[1][1]) / clip.w * VIEWPORT_SIZE.y * 0.5) * min(l, 1.0) / VIEWPORT_SIZE * 2.0 * clip.w;
	POSITION = clip;
}
void fragment() { ALBEDO = texture(tex, UV).rgb * tint; }
