shader_type spatial;
render_mode cull_disabled, ambient_light_disabled, specular_disabled;
// Look 1.5: soft-edged cel shading with real volume, from the official textures.
// A cel step alone reads flat under a frontal light, so the lit side also follows
// the curve of the surface, and surfaces darken when they face down or turn away.
// Output is composed in sRGB: base pass = shadowed colour, key-light pass adds the lit delta.
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 shade = vec3(0.8);
uniform vec3 lit = vec3(1.0);
uniform float saturation = 1.0;
uniform float edge = 0.0;
uniform float soft = 0.08;
uniform float form = 1.0;   // 0 = ignore N.L (face), only cast shadows
uniform float cast = 1.0;
uniform float rim = 0.0;
uniform vec3 rim_color = vec3(0.75, 0.88, 1.0);
uniform float gloss = 0.0;
uniform vec3 neutral_shade = vec3(0.86, 0.87, 0.94);
uniform float neutral_mix = 0.0;
uniform float push = 0.0;
uniform float graze = 0.0;
uniform float volume = 0.5;  // 0 = flat two-tone, 1 = fully continuous light
uniform float under = 0.12;  // darkening of surfaces that face the floor
uniform float turn = 0.2;    // darkening towards the outline
uniform vec3 turn_tint = vec3(0.62, 0.62, 0.78);
varying vec3 base_s;
varying vec3 shade_v;
void vertex() {
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	v.xyz *= 1.0 + push / max(length(v.xyz), 0.001);
	POSITION = PROJECTION_MATRIX * v;
}
vec3 to_l(vec3 c){ return mix(pow((c+0.055)/1.055, vec3(2.4)), c/12.92, vec3(lessThan(c, vec3(0.04045)))); }
void fragment() {
	vec3 s = texture(tex, UV).rgb;
	float g = dot(s, vec3(0.299, 0.587, 0.114));
	s = clamp(mix(vec3(g), s, saturation), 0.0, 1.0);
	vec3 up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	s *= 1.0 - under * smoothstep(0.35, -0.85, up.y);
	s *= mix(vec3(1.0), turn_tint, turn * pow(1.0 - facing, 1.6));
	base_s = s;
	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	// neutral pixels (eye whites, cloth) keep a cool shade, pigmented skin keeps the warm one
	shade_v = mix(shade, neutral_shade, neutral_mix * (1.0 - smoothstep(0.02, 0.10, s.r - s.b)));
	EMISSION = s * shade_v;
}
void light() {
	float ndl = dot(NORMAL, LIGHT);
	float cel = smoothstep(edge - soft, edge + soft, ndl);
	float k = mix(1.0, cel * mix(1.0, smoothstep(-0.15, 0.95, ndl), volume), form);
	float sh = smoothstep(0.2, 0.8, ATTENUATION);
	sh = mix(sh, 1.0, graze * (1.0 - smoothstep(0.25, 0.5, ndl)));
	k *= mix(1.0, sh, cast);
	vec3 add = base_s * max(lit - shade_v, vec3(0.0)) * k;
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	add += rim * smoothstep(0.35, 0.6, f) * rim_color * k;
	vec3 h = normalize(LIGHT + VIEW);
	add += gloss * smoothstep(0.93, 0.985, dot(NORMAL, h)) * k * base_s;
	DIFFUSE_LIGHT += to_l(clamp(add, 0.0, 1.0)) ;
}
