shader_type canvas_item;
render_mode blend_mix, unshaded;

// Animated launcher backdrop: vertical gradient + drifting aurora ribbons + dot matrix
// + light sweep + vignette + dither. Fully procedural - samples no texture, so it costs
// one full-screen pass and nothing else. Colours come from assets/themes/clean_dark.tres.

// ---- palette -------------------------------------------------------------
uniform vec3 color_top      : source_color = vec3(0.008, 0.012, 0.020);
uniform vec3 color_bottom   : source_color = vec3(0.016, 0.040, 0.068);
uniform vec3 color_aurora_a : source_color = vec3(0.106, 0.682, 0.949); // #1BAEF2 mid sky blue
uniform vec3 color_aurora_b : source_color = vec3(0.627, 0.937, 0.988); // #A0EFFC ice
uniform vec3 color_glow     : source_color = vec3(0.031, 0.494, 0.820); // #087ED1

// ---- motion / intensity --------------------------------------------------
uniform float speed             : hint_range(0.0, 1.00, 0.005) = 0.055;
uniform float aurora_strength   : hint_range(0.0, 2.00, 0.01)  = 0.30;
uniform float glow_strength     : hint_range(0.0, 2.00, 0.01)  = 0.20;
uniform float grid_strength     : hint_range(0.0, 1.00, 0.01)  = 0.16;
uniform float sweep_strength    : hint_range(0.0, 1.00, 0.01)  = 0.08;
uniform float vignette_strength : hint_range(0.0, 2.00, 0.01)  = 1.05;
uniform float grain_strength    : hint_range(0.0, 0.08, 0.001) = 0.016;

// ---- layout --------------------------------------------------------------
// Centre of the radial glow, in UV. Sits behind the logo.
uniform vec2  focus  = vec2(0.5, 0.44);
// width / height of the rect. animated_background.gd keeps this in sync on resize.
uniform float aspect = 1.7777778;


float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		v += amp * vnoise(p);
		p = p * 2.03 + vec2(7.3, 11.1);
		amp *= 0.5;
	}
	return v;
}

// One flowing band. y0 = rest height, amp = how far it wanders, thickness = soft
// falloff, freq = horizontal detail. Squared so the core stays tight and the edge soft.
float ribbon(vec2 p, float t, float y0, float amp, float thickness, float freq) {
	float warp   = fbm(vec2(p.x * freq, t)) - 0.5;
	float wobble = fbm(vec2(p.x * freq * 2.7 + 19.0, t * 1.6)) - 0.5;
	float y = y0 + warp * amp + wobble * amp * 0.35;
	float band = 1.0 - smoothstep(0.0, thickness, abs(p.y - y));
	return band * band;
}

void fragment() {
	vec2 uv = UV;
	vec2 p  = vec2(uv.x * aspect, uv.y); // aspect-corrected, so nothing squashes
	float t = TIME * speed;

	// 1. base vertical gradient
	vec3 col = mix(color_top, color_bottom, smoothstep(0.0, 1.0, uv.y));

	// 2. radial glow behind the logo
	float glow = 1.0 - smoothstep(0.0, 0.85, length((uv - focus) * vec2(aspect, 1.0)));
	col += color_glow * glow * glow * glow_strength;

	// 3. aurora ribbons, faded away from the top and bottom chrome
	float r1 = ribbon(p, t,               0.30, 0.20, 0.085, 1.70);
	float r2 = ribbon(p, t * 0.73 +  5.0, 0.60, 0.24, 0.110, 1.20);
	float r3 = ribbon(p, t * 1.31 + 12.0, 0.82, 0.16, 0.060, 2.30);
	vec3 aurora = color_aurora_a * (r1 * 0.85 + r3 * 0.45)
	            + color_aurora_b * (r2 * 0.70 + r3 * 0.30);
	float edge = smoothstep(0.0, 0.18, uv.y) * (1.0 - smoothstep(0.86, 1.0, uv.y));
	col += aurora * aurora_strength * edge;

	// 4. dot matrix - reads at the edges, disappears behind the logo
	vec2 cell = fract(p * 52.0) - 0.5;
	float dots = 1.0 - smoothstep(0.26, 0.40, length(cell));
	col += vec3(0.70, 0.86, 0.92) * dots * grid_strength * (1.0 - glow) * 0.25;

	// 5. slow diagonal light sweep
	float sweep = sin((uv.x + uv.y * 0.35) * 2.2 - TIME * speed * 3.4);
	col += color_aurora_a * pow(max(sweep, 0.0), 24.0) * sweep_strength;

	// 6. vignette
	float vig = 1.0 - vignette_strength * pow(length((uv - 0.5) * vec2(aspect * 0.62, 1.0)), 2.4);
	col *= clamp(vig, 0.0, 1.0);

	// 7. dither - a dark gradient bands badly on 8-bit displays without it
	col += (hash12(uv * 2048.0 + fract(TIME) * 71.0) - 0.5) * grain_strength;

	COLOR = vec4(col, 1.0);
}
