// The Halloween night sky (AtmosphereSky): a sky shader, so there are no cube faces and so no seams — the horizon is
// one continuous function of the view direction.
//
//   * a muted violet-grey gradient: zenith to horizon, and a ground colour under the horizon that the map's fog colour
//     matches, so the far haze meets the sky with no step;
//   * a moon — a soft disc with a halo — drawn BEFORE the clouds, so the cloud deck covers it where it is thick and lets
//     it through where it is thin: the moon is partly obscured, by real clouds that move;
//   * a heavy, two-layer cloud deck from `cloud_noise.png`, projected on a plane so it recedes into the horizon, scrolled
//     by `cloud_scroll` (integrated on the CPU from the one shared wind, so a gust speeds the clouds up without a jump),
//     the lower layer faster than the upper for parallax; thick cloud is darker, thin cloud takes the moon's light;
//   * a faint orange glow low on the horizon in the directions of the burning stands (`glow_dirs`, built from the fire
//     sources), as the underside of the smoke would catch distant firelight.
//
// There are no stars: a deck this heavy hides them.
shader_type sky;
// OpenGL 3.3 Core: the colours arrive encoded and COLOR is decoded by the engine (rendering/gl/README.md "Sky").
#include "res://rendering/gl/gl_encoding.gdshaderinc"

uniform vec3 zenith_color : source_color = vec3(0.04, 0.04, 0.10);
uniform vec3 horizon_color : source_color = vec3(0.20, 0.17, 0.27);
uniform vec3 ground_color : source_color = vec3(0.07, 0.06, 0.09);
uniform vec3 cloud_color : source_color = vec3(0.15, 0.13, 0.20);
uniform vec3 moon_color : source_color = vec3(0.80, 0.82, 1.0);
uniform vec3 glow_color : source_color = vec3(1.0, 0.42, 0.10);
uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;

// Unit vector toward the moon, and its angular radius in radians (stylised, much larger than the real one).
uniform vec3 moon_dir = vec3(0.0, 0.6, -0.8);
uniform float moon_size = 0.05;
// 0..1: how heavy the sky is, and how much the deck leans over the moon in particular.
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.8;
uniform float moon_cover : hint_range(0.0, 1.0) = 0.55;
// Accumulated drift in cloud-texture units (wind heading, integrated).
uniform vec2 cloud_scroll = vec2(0.0);
uniform float glow_strength = 0.55;
// xyz = horizontal unit direction toward a burning stand (y = 0), w = its weight.
uniform vec4 glow_dirs[16];
uniform int glow_count = 0;
uniform float exposure = 1.0;

void sky() {
	vec3 dir = normalize(EYEDIR);
	float h = dir.y;
	vec3 zenith = zenith_color;
	vec3 horizon = horizon_color;
	vec3 ground = ground_color;
	vec3 cloud_tint = cloud_color;
	vec3 moon = moon_color;
	vec3 fire_glow = glow_color;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	zenith = gl_exact_decode(zenith);
	horizon = gl_exact_decode(horizon);
	ground = gl_exact_decode(ground);
	cloud_tint = gl_exact_decode(cloud_tint);
	moon = gl_exact_decode(moon);
	fire_glow = gl_exact_decode(fire_glow);
#endif

	// Gradient. Above the horizon it eases quickly from the haze to the zenith colour; below it, to the ground colour.
	vec3 col;
	if (h >= 0.0) {
		col = mix(horizon, zenith, pow(clamp(h, 0.0, 1.0), 0.42));
	} else {
		col = mix(horizon, ground, smoothstep(0.0, -0.20, h));
	}

	// Distant fire glow, low on the horizon, hugging the directions of the stands. The strongest direction wins (a sum
	// over sixteen directions would add up to a wall of orange all along the horizon) and it falls off quickly with height.
	float low = exp(-max(h, 0.0) * 15.0) * smoothstep(-0.10, 0.015, h);
	vec3 flat_dir = normalize(vec3(dir.x, 0.0001, dir.z));
	float glow = 0.0;
	for (int i = 0; i < 16; i++) {
		if (i >= glow_count) {
			break;
		}
		float alignment = max(dot(flat_dir, glow_dirs[i].xyz), 0.0);
		glow = max(glow, glow_dirs[i].w * pow(alignment, 26.0));
	}
	col += fire_glow * glow * low * glow_strength * 0.75;

	// The moon, behind the clouds.
	float md = clamp(dot(dir, normalize(moon_dir)), -1.0, 1.0);
	float angle = acos(md);
	float disc = 1.0 - smoothstep(moon_size * 0.90, moon_size, angle);
	float halo = exp(-angle * 5.5) * 0.30 + exp(-angle * 22.0) * 0.45;
	float maria = texture(cloud_noise, dir.xz * 7.0 / max(moon_size * 40.0, 1.0) + 0.5).g;
	col += moon * (disc * (1.25 + 0.30 * maria) + halo * (1.0 - disc * 0.5));

	// The deck: a plane projection, compressed toward the horizon.
	float above = smoothstep(-0.04, 0.05, h);
	if (above > 0.0) {
		vec2 uv = dir.xz / (max(h, 0.0) + 0.20);
		float c_low = texture(cloud_noise, uv * 0.30 + cloud_scroll * 1.00).r;
		float c_mid = texture(cloud_noise, uv * 0.62 + cloud_scroll * 1.60 + vec2(0.37, 0.11)).g;
		float c_hi = texture(cloud_noise, uv * 1.50 + cloud_scroll * 2.30 + vec2(0.71, 0.53)).b;
		float density = c_low * 0.52 + c_mid * 0.32 + c_hi * 0.16;
		// The deck leans over the moon by `moon_cover`: more or less cloud right around it.
		// (0.75 is the cover at which the deck neither thickens nor thins round the moon: below it the moon shows through.)
		density += (moon_cover - 0.75) * 0.9 * exp(-angle * 6.0);
		float threshold = 1.0 - cloud_cover;
		float cloud = smoothstep(threshold - 0.10, threshold + 0.24, density);
		// Thin cloud lets the moon through and glows with it; thick cloud is dark. `rim` is the thin edge.
		float thickness = smoothstep(threshold, threshold + 0.40, density);
		float moonlit = pow(max(md, 0.0), 5.0);
		vec3 body = cloud_tint * mix(1.10, 0.62, thickness) * (0.85 + 0.30 * c_mid);
		body += moon * 0.30 * moonlit * (1.0 - thickness * 0.7);
		// Toward the horizon the deck takes the haze colour, so the join is not a line.
		body = mix(body, horizon * 1.05, smoothstep(0.30, 0.0, h) * 0.65);
		col = mix(col, body, cloud * above * 0.94);
	}

	COLOR = col * exposure;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	COLOR = gl_from_linear(COLOR);
#endif
}
