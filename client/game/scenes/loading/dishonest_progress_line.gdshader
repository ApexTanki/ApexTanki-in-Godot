shader_type canvas_item;
// DishonestProgressBar's green line, drawn over the empty bar with Flash's BlendMode.OVERLAY, as the original sets
// `_progressLine.blendMode = BlendMode.OVERLAY` (DishonestProgressBar.as init()). OVERLAY looks at the BACKGROUND: under
// 50 % grey the two colours multiply (2·base·blend), over it they screen (1 − 2·(1 − base)·(1 − blend)). The background
// is the empty bar itself — its left cap, its 1 px centre column stretched, its right cap — so it is read here from those
// three pictures at the pixel this fragment covers instead of from a copy of the screen.

uniform sampler2D bgd_left : filter_nearest;
uniform sampler2D bgd_center : filter_nearest;
uniform sampler2D bgd_right : filter_nearest;
// The line's width in pixels (DishonestProgressBar's _progressLine.width) and where it starts on the bar.
uniform float line_width = 0.0;
uniform vec2 line_offset = vec2(2.0, 2.0);
uniform float line_height = 26.0;
uniform int bar_width = 585;
uniform int cap_width = 6;

vec3 overlay(vec3 base, vec3 blend) {
	return mix(2.0 * base * blend, 1.0 - 2.0 * (1.0 - base) * (1.0 - blend), step(0.5, base));
}

void fragment() {
	vec3 line = texture(TEXTURE, UV).rgb;
	ivec2 p = ivec2(floor(line_offset + UV * vec2(line_width, line_height)));
	vec3 base;
	if (p.x < cap_width) {
		base = texelFetch(bgd_left, p, 0).rgb;
	} else if (p.x >= bar_width - cap_width) {
		base = texelFetch(bgd_right, ivec2(p.x - (bar_width - cap_width), p.y), 0).rgb;
	} else {
		base = texelFetch(bgd_center, ivec2(0, p.y), 0).rgb;
	}
	COLOR = vec4(overlay(base, line), 1.0);
}
