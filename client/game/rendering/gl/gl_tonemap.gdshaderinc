// The tone mapping OpenGL 3.3 Core runs on a surface before it encodes it (rendering/gl/README.md), forward and undone,
// for the shaders that must hand the engine the value its own steps turn into Vulkan's picture. Compiled for that
// renderer alone (CURRENT_RENDERER), never on Vulkan.
//
// The curves are the engine's (drivers/gles3/shaders/tonemap_inc.glsl, Godot 4.7.2: the exposure bias baked into the
// Filmic and ACES constants, the result divided by the curve at the white point, the exposure applied first), with the
// same numbers and the same inverses as rendering/tonemap_inverse.gdshaderinc, read from the arena_gl_tonemap global
// (GlRenderer writes it every frame from the Environment in view) instead of from material uniforms.
#ifndef GL_TONEMAP_INCLUDED
#define GL_TONEMAP_INCLUDED
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// x: the Environment.ToneMapper (0 Linear, 2 Filmic, 3 ACES; the others are taken as Linear), y: the exposure, z: the
// white point. The battle is Linear at exposure 1; the garage Filmic.
global uniform vec4 arena_gl_tonemap;

float gl_tonemap_filmic(float v) {
	return (v * (0.88 * v + 0.06) + 0.002) / (v * (0.88 * v + 0.6) + 0.06) - 0.01 / 0.3;
}

float gl_tonemap_filmic_inverse(float y) {
	float g = min(max(y, 0.0) * gl_tonemap_filmic(arena_gl_tonemap.z) + 0.01 / 0.3, 0.999);
	float qa = 0.88 * (1.0 - g);
	float qb = 0.6 * (0.1 - g);
	float qc = 0.2 * (0.01 - g * 0.3);
	return (-qb + sqrt(max(qb * qb - 4.0 * qa * qc, 0.0))) / (2.0 * qa);
}

float gl_tonemap_aces_rrt(float v) {
	return (v * (v + 0.0245786) - 0.000090537) / (v * (0.983729 * v + 0.432951) + 0.238081);
}

float gl_tonemap_aces_rrt_inverse(float y) {
	float t = min(y, 1.0 / 0.983729 - 0.001);
	float qa = 1.0 - t * 0.983729;
	float qb = 0.0245786 - t * 0.432951;
	float qc = -(0.000090537 + t * 0.238081);
	return (-qb + sqrt(max(qb * qb - 4.0 * qa * qc, 0.0))) / (2.0 * qa);
}

// The engine's tone mapping of the radiance [param c], exposure included (scene.glsl: `*= exposure`, then
// apply_tonemapping()).
vec3 gl_tonemap(vec3 c) {
	c = max(c * arena_gl_tonemap.y, vec3(0.0));
	if (arena_gl_tonemap.x == 2.0) {
		return vec3(gl_tonemap_filmic(c.r), gl_tonemap_filmic(c.g), gl_tonemap_filmic(c.b)) / gl_tonemap_filmic(arena_gl_tonemap.z);
	}
	if (arena_gl_tonemap.x == 3.0) {
		const mat3 rgb_to_rrt = mat3(
			vec3(0.59719 * 1.8, 0.35458 * 1.8, 0.04823 * 1.8),
			vec3(0.07600 * 1.8, 0.90834 * 1.8, 0.01566 * 1.8),
			vec3(0.02840 * 1.8, 0.13383 * 1.8, 0.83777 * 1.8));
		const mat3 odt_to_rgb = mat3(
			vec3(1.60475, -0.53108, -0.07367),
			vec3(-0.10208, 1.10813, -0.00605),
			vec3(-0.00327, -0.07276, 1.07602));
		c *= rgb_to_rrt;
		c = (c * (c + 0.0245786) - 0.000090537) / (c * (0.983729 * c + 0.432951) + 0.238081);
		c *= odt_to_rgb;
		return c / gl_tonemap_aces_rrt(arena_gl_tonemap.z * 1.8);
	}
	return c;
}

// gl_tonemap() undone: the radiance whose tone-mapped value is [param display].
vec3 gl_tonemap_inverse(vec3 display) {
	vec3 c = display;
	if (arena_gl_tonemap.x == 2.0) {
		c = vec3(gl_tonemap_filmic_inverse(display.r), gl_tonemap_filmic_inverse(display.g), gl_tonemap_filmic_inverse(display.b));
	} else if (arena_gl_tonemap.x == 3.0) {
		vec3 t = display * gl_tonemap_aces_rrt(arena_gl_tonemap.z * 1.8);
		vec3 u = vec3(
			dot(t, vec3(0.64303825, 0.31118675, 0.04577546)),
			dot(t, vec3(0.05926869, 0.93143649, 0.00929492)),
			dot(t, vec3(0.00596190, 0.06392902, 0.93011838)));
		vec3 v = vec3(gl_tonemap_aces_rrt_inverse(u.r), gl_tonemap_aces_rrt_inverse(u.g), gl_tonemap_aces_rrt_inverse(u.b));
		c = max(vec3(
			dot(v, vec3(0.98041165, -0.37543204, -0.04942405)),
			dot(v, vec3(-0.08168214, 0.64458417, -0.00734648)),
			dot(v, vec3(-0.02018713, -0.09024246, 0.66598515))), vec3(0.0));
	}
	return c / max(arena_gl_tonemap.y, 0.0001);
}
#endif
#endif
