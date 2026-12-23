shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
// Nose and lip relief, painted in atlas space so it follows every face morph.
// Shadows fall to +U: the look 1.5 key light comes from -U and above.
uniform sampler2D face_atlas : source_color, filter_linear_mipmap, repeat_enable;
uniform float nose : hint_range(0.0, 2.0) = 0.8;
uniform float lips : hint_range(0.0, 2.0) = 0.9;
uniform float relief : hint_range(0.0, 2.0) = 0.85;

float blob(vec2 p, vec2 c, vec2 r) { vec2 d = (p - c) / r; return exp(-dot(d, d) * 2.0); }
void over(inout vec4 acc, vec3 c, float a) {
	a = clamp(a, 0.0, 1.0);
	acc = vec4(c * a + acc.rgb * (1.0 - a), a + acc.a * (1.0 - a));
}
void fragment() {
	vec4 acc = vec4(0.0);
	vec2 p = UV;
	float x = p.x - 0.5;
	// Atlas units covered by one screen pixel: keeps thin marks visible at desktop size.
	float px = max(length(vec2(dFdx(p.y), dFdy(p.y))), 1e-5);
	const vec3 WARM = vec3(0.76, 0.36, 0.29);
	const vec3 PEACH = vec3(0.80, 0.47, 0.37);
	const vec3 ROSE = vec3(0.82, 0.25, 0.22);
	const vec3 INK = vec3(0.34, 0.075, 0.055);
	const vec3 LIGHT_C = vec3(1.0, 0.95, 0.88);

	// Relief: inner eye sockets and the plane under the lower lip.
	float socket = blob(p, vec2(0.545, 0.405), vec2(0.026, 0.040)) + 0.6 * blob(p, vec2(0.455, 0.405), vec2(0.026, 0.040));
	over(acc, WARM, socket * 0.12 * relief);
	over(acc, WARM, blob(p, vec2(0.502, 0.5945), vec2(0.026, 0.0075)) * 0.30 * relief);

	// Nose: shaded side plane, underside, then light on the ridge and the tip.
	float down = smoothstep(0.415, 0.488, p.y) * (1.0 - smoothstep(0.482, 0.496, p.y));
	float w = mix(0.010, 0.022, smoothstep(0.42, 0.485, p.y));
	float side = smoothstep(0.000, 0.006, x) * (1.0 - smoothstep(0.3 * w, w, x));
	over(acc, PEACH, side * down * 0.62 * nose);
	float nw = 0.014;
	float bow = 0.0022 * (x * x) / (nw * nw);
	float uh = max(0.0042, px * 0.9);
	float under = blob(vec2(p.x, p.y + bow), vec2(0.5025, 0.4925), vec2(nw, uh));
	over(acc, WARM, under * 0.62 * nose);
	over(acc, INK, blob(vec2(p.x, p.y + bow), vec2(0.502, 0.4905), vec2(0.0070, max(0.0013, px * 0.50))) * 0.34 * nose);
	over(acc, LIGHT_C, blob(p, vec2(0.4955, 0.455), vec2(0.0045, 0.032)) * 0.30 * nose);
	over(acc, LIGHT_C, blob(p, vec2(0.4965, 0.4775), vec2(0.0055, 0.0060)) * 0.55 * nose);

	// Lips: tinted upper lip with a shallow bow, lighter lower lip, parting line.
	float mx = clamp(abs(x) / 0.031, 0.0, 1.0);
	float taper = 1.0 - mx * mx;
	float line_y = 0.5645;
	float top_h = 0.0088 * taper * (1.0 - 0.22 * exp(-x * x / 0.00004));
	float low_h = 0.0145 * taper;
	// A closed mouth folds the painted opening away, so the lips start at its rim.
	float up = (line_y - 0.0050 * taper) - p.y;
	float lo = p.y - (line_y + 0.0040 * taper);
	float in_x = 1.0 - smoothstep(0.55, 0.95, mx);
	float upper = smoothstep(-0.001, 0.001, up) * (1.0 - smoothstep(top_h * 0.40, top_h + 0.0010, up)) * in_x;
	float lower = smoothstep(-0.001, 0.001, lo) * (1.0 - smoothstep(low_h * 0.35, low_h + 0.0015, lo)) * in_x;
	over(acc, ROSE, upper * 0.34 * lips);
	over(acc, ROSE, lower * 0.30 * lips);
	over(acc, LIGHT_C, blob(p, vec2(0.4950, 0.5755), vec2(0.0090, 0.0026)) * 0.50 * lips);
	vec3 tex = texture(face_atlas, UV).rgb;
	float pigment = smoothstep(0.10, 0.32, tex.r - tex.g) * blob(p, vec2(0.5, line_y), vec2(0.040, 0.013));
	float hw = max(0.0011, px * 0.60);
	float off = (p.y - line_y) / hw;
	float seam = exp(-off * off) * (1.0 - smoothstep(0.75, 1.02, abs(x) / 0.0265));
	over(acc, INK, max(pigment * 0.45, seam * 0.50) * lips);

	// Same ear definition as face_detail_v14.
	float ear = blob(p, vec2(0.078, 0.080), vec2(0.060, 0.087)) * smoothstep(0.065, 0.16, tex.r - tex.g);
	over(acc, vec3(0.40, 0.21, 0.15), ear * 0.12);
	ALBEDO = acc.rgb / max(acc.a, 1e-5);
	ALPHA = clamp(acc.a, 0.0, 0.85);
}
