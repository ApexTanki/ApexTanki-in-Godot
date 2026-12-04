// The Anti-aliasing option's FXAA on OpenGL 3.3 Core (rendering/gl/README.md "FXAA"), drawn by GlFxaa over the
// viewport's 3D picture. The Compatibility renderer has no screen-space AA of its own: Godot 4.7.2 ignores
// Viewport.screen_space_aa there (drivers/gles3/storage/render_scene_buffers_gles3.cpp leaves it commented out, and
// renderer_viewport.cpp warns "Screen-space AA is only available when using the Forward+ or Mobile renderer").
//
// This is the Mobile renderer's own FXAA, line for line (servers/rendering/renderer_rd/shaders/effects/
// tonemap_mobile.glsl do_fxaa(), "FXAA 3.11 compact", Godot 4.7.2): the same thresholds, the same 12 search steps with the
// same QUALITY() step lengths, the same sub-pixel blend. Vulkan runs it on the linear frame before tone mapping; the
// frame here is already encoded (Linear tone mapping at exposure 1, RenderConstants.TONEMAP_MODE), so every sample is
// decoded first and the result encoded again, which gives back the very value a pixel had wherever the filter leaves it.
//
// Texel space (2026-10-23, CLIENT_OPTIMIZATION_REPORT.md): the filter walks in texels here, texel centres at whole numbers,
// and a sample fetches only the texels that weigh in it. The four neighbours and the four corners are texel centres (one
// texel each, where the uv version fetched and decoded four), the edge walk is half way between two texels (two), only a
// 1.5-texel step and the final sub-pixel sample take four. A bilinear sample with a zero weight is exactly its other
// texel, so this is the same filter; it only drops the float round trip uv -> texel the uv version made on every sample.
shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D screen_texture : hint_screen_texture, filter_nearest, repeat_disable;

vec3 fxaa_decode(vec3 c) {
	return mix(pow((c + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), c * (1.0 / 12.92), lessThan(c, vec3(0.04045)));
}

vec3 fxaa_encode(vec3 c) {
	c = max(c, vec3(0.0));
	return mix(1.055 * pow(c, vec3(1.0 / 2.4)) - vec3(0.055), c * 12.92, lessThan(c, vec3(0.0031308)));
}

// One texel decoded, its index clamped to the frame as the bilinear sampler clamps each of its four.
vec3 fxaa_texel(ivec2 at, ivec2 last) {
	return fxaa_decode(texelFetch(screen_texture, clamp(at, ivec2(0), last), 0).rgb);
}

// A bilinear sample in linear light at the texel-space point [param p], as Vulkan's sampler filters its linear frame:
// the texels decoded first, and only those with a weight fetched.
vec3 fxaa_sample(vec2 p, ivec2 last) {
	vec2 cell = floor(p);
	vec2 f = p - cell;
	ivec2 base = ivec2(cell);
	vec3 c00 = fxaa_texel(base, last);
	if (f.x == 0.0 && f.y == 0.0) {
		return c00;
	}
	if (f.y == 0.0) {
		return mix(c00, fxaa_texel(base + ivec2(1, 0), last), f.x);
	}
	if (f.x == 0.0) {
		return mix(c00, fxaa_texel(base + ivec2(0, 1), last), f.y);
	}
	vec3 c10 = fxaa_texel(base + ivec2(1, 0), last);
	vec3 c01 = fxaa_texel(base + ivec2(0, 1), last);
	vec3 c11 = fxaa_texel(base + ivec2(1, 1), last);
	return mix(mix(c00, c10, f.x), mix(c01, c11, f.x), f.y);
}

float fxaa_quality(float q) {
	return (q < 5.0 ? 1.0 : (q > 5.0 ? (q < 10.0 ? 2.0 : (q < 11.0 ? 4.0 : 8.0)) : 1.5));
}

float rgb2luma(vec3 rgb) {
	return sqrt(dot(rgb, vec3(0.299, 0.587, 0.114)));
}

// [param p] is the pixel's own texel (a texel centre), [param last] the frame's last texel.
vec3 do_fxaa(vec3 color, vec2 p, ivec2 last) {
	const float EDGE_THRESHOLD_MIN = 0.0312;
	const float EDGE_THRESHOLD_MAX = 0.125;
	const int ITERATIONS = 12;
	const float SUBPIXEL_QUALITY = 0.75;

	float lumaUp = rgb2luma(fxaa_sample(p + vec2(0.0, 1.0), last));
	float lumaDown = rgb2luma(fxaa_sample(p + vec2(0.0, -1.0), last));
	float lumaLeft = rgb2luma(fxaa_sample(p + vec2(-1.0, 0.0), last));
	float lumaRight = rgb2luma(fxaa_sample(p + vec2(1.0, 0.0), last));

	float lumaCenter = rgb2luma(color);

	float lumaMin = min(lumaCenter, min(min(lumaUp, lumaDown), min(lumaLeft, lumaRight)));
	float lumaMax = max(lumaCenter, max(max(lumaUp, lumaDown), max(lumaLeft, lumaRight)));

	float lumaRange = lumaMax - lumaMin;

	if (lumaRange < max(EDGE_THRESHOLD_MIN, lumaMax * EDGE_THRESHOLD_MAX)) {
		return color;
	}

	float lumaDownLeft = rgb2luma(fxaa_sample(p + vec2(-1.0, -1.0), last));
	float lumaUpRight = rgb2luma(fxaa_sample(p + vec2(1.0, 1.0), last));
	float lumaUpLeft = rgb2luma(fxaa_sample(p + vec2(-1.0, 1.0), last));
	float lumaDownRight = rgb2luma(fxaa_sample(p + vec2(1.0, -1.0), last));

	float lumaDownUp = lumaDown + lumaUp;
	float lumaLeftRight = lumaLeft + lumaRight;

	float lumaLeftCorners = lumaDownLeft + lumaUpLeft;
	float lumaDownCorners = lumaDownLeft + lumaDownRight;
	float lumaRightCorners = lumaDownRight + lumaUpRight;
	float lumaUpCorners = lumaUpRight + lumaUpLeft;

	float edgeHorizontal = abs(-2.0 * lumaLeft + lumaLeftCorners) + abs(-2.0 * lumaCenter + lumaDownUp) * 2.0 + abs(-2.0 * lumaRight + lumaRightCorners);
	float edgeVertical = abs(-2.0 * lumaUp + lumaUpCorners) + abs(-2.0 * lumaCenter + lumaLeftRight) * 2.0 + abs(-2.0 * lumaDown + lumaDownCorners);

	bool isHorizontal = (edgeHorizontal >= edgeVertical);

	// One texel, in texel space (the uv version's src_pixel_size.y or .x).
	float stepLength = 1.0;

	float luma1 = isHorizontal ? lumaDown : lumaLeft;
	float luma2 = isHorizontal ? lumaUp : lumaRight;
	float gradient1 = luma1 - lumaCenter;
	float gradient2 = luma2 - lumaCenter;

	bool is1Steepest = abs(gradient1) >= abs(gradient2);

	float gradientScaled = 0.25 * max(abs(gradient1), abs(gradient2));

	float lumaLocalAverage = 0.0;
	if (is1Steepest) {
		stepLength = -stepLength;
		lumaLocalAverage = 0.5 * (luma1 + lumaCenter);
	} else {
		lumaLocalAverage = 0.5 * (luma2 + lumaCenter);
	}

	vec2 currentP = p;
	if (isHorizontal) {
		currentP.y += stepLength * 0.5;
	} else {
		currentP.x += stepLength * 0.5;
	}

	vec2 offset = isHorizontal ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
	vec2 p1 = currentP - offset * fxaa_quality(0.0);
	vec2 p2 = currentP + offset * fxaa_quality(0.0);

	float lumaEnd1 = rgb2luma(fxaa_sample(p1, last));
	float lumaEnd2 = rgb2luma(fxaa_sample(p2, last));
	lumaEnd1 -= lumaLocalAverage;
	lumaEnd2 -= lumaLocalAverage;

	bool reached1 = abs(lumaEnd1) >= gradientScaled;
	bool reached2 = abs(lumaEnd2) >= gradientScaled;
	bool reachedBoth = reached1 && reached2;

	if (!reached1) {
		p1 -= offset * fxaa_quality(1.0);
	}
	if (!reached2) {
		p2 += offset * fxaa_quality(1.0);
	}

	if (!reachedBoth) {
		for (int i = 2; i < ITERATIONS; i++) {
			if (!reached1) {
				lumaEnd1 = rgb2luma(fxaa_sample(p1, last));
				lumaEnd1 = lumaEnd1 - lumaLocalAverage;
			}
			if (!reached2) {
				lumaEnd2 = rgb2luma(fxaa_sample(p2, last));
				lumaEnd2 = lumaEnd2 - lumaLocalAverage;
			}
			reached1 = abs(lumaEnd1) >= gradientScaled;
			reached2 = abs(lumaEnd2) >= gradientScaled;
			reachedBoth = reached1 && reached2;
			if (!reached1) {
				p1 -= offset * fxaa_quality(float(i));
			}
			if (!reached2) {
				p2 += offset * fxaa_quality(float(i));
			}
			if (reachedBoth) {
				break;
			}
		}
	}

	float distance1 = isHorizontal ? (p.x - p1.x) : (p.y - p1.y);
	float distance2 = isHorizontal ? (p2.x - p.x) : (p2.y - p.y);

	bool isDirection1 = distance1 < distance2;
	float distanceFinal = min(distance1, distance2);

	float edgeThickness = (distance1 + distance2);

	bool isLumaCenterSmaller = lumaCenter < lumaLocalAverage;

	bool correctVariation1 = (lumaEnd1 < 0.0) != isLumaCenterSmaller;
	bool correctVariation2 = (lumaEnd2 < 0.0) != isLumaCenterSmaller;

	bool correctVariation = isDirection1 ? correctVariation1 : correctVariation2;

	float pixelOffset = -distanceFinal / edgeThickness + 0.5;

	float finalOffset = correctVariation ? pixelOffset : 0.0;

	float lumaAverage = (1.0 / 12.0) * (2.0 * (lumaDownUp + lumaLeftRight) + lumaLeftCorners + lumaRightCorners);

	float subPixelOffset1 = clamp(abs(lumaAverage - lumaCenter) / lumaRange, 0.0, 1.0);
	float subPixelOffset2 = (-2.0 * subPixelOffset1 + 3.0) * subPixelOffset1 * subPixelOffset1;

	float subPixelOffsetFinal = subPixelOffset2 * subPixelOffset2 * SUBPIXEL_QUALITY;

	finalOffset = max(finalOffset, subPixelOffsetFinal);

	vec2 finalP = p;
	if (isHorizontal) {
		finalP.y += finalOffset * stepLength;
	} else {
		finalP.x += finalOffset * stepLength;
	}

	return fxaa_sample(finalP, last);
}

void fragment() {
	vec4 screen = textureLod(screen_texture, SCREEN_UV, 0.0);
	ivec2 size = textureSize(screen_texture, 0);
	// The pixel's own texel: SCREEN_UV is its centre, (i + 0.5) / size.
	vec2 p = floor(SCREEN_UV * vec2(size));
	vec3 filtered = do_fxaa(fxaa_decode(screen.rgb), p, size - ivec2(1));
	COLOR = vec4(fxaa_encode(filtered), screen.a);
}
