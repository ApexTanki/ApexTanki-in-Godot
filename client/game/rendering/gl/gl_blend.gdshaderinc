// Vulkan's blending of an UNSHADED transparent surface, reproduced on OpenGL 3.3 Core (rendering/gl/README.md
// "Blending"). Vulkan's Mobile renderer blends in linear light, in its own buffer, and encodes the frame afterwards;
// OpenGL blends on the frame's encoded values, so the same additive glow comes out far brighter there (an add of two
// mid-greys: 0.68 on Vulkan, 1.0 on OpenGL) and a half-transparent puff darker. A shader that includes this keeps its
// own Vulkan code, computes the linear colour and alpha it means, and on OpenGL hands them to gl_vulkan_add() /
// gl_vulkan_mix() / gl_vulkan_premul(), which read the opaque frame under the pixel and return what to write — for
// `render_mode blend_premul_alpha`, which the shader uses on OpenGL in place of its own blend — so the frame receives
// the encoded result of Vulkan's linear blend. This is effect_colour.gdshaderinc's composite run the other way.
//
// What it shares with that composite: the screen copy holds the opaque frame only (the engine copies it once, before
// the transparent pass), so a surface over another transparent layer blends against the frame behind both of them, and
// a dense stack lands a little darker than Vulkan's sequential blend. Compiled for OpenGL alone (CURRENT_RENDERER); on
// Vulkan this include declares nothing and costs nothing.
#ifndef GL_BLEND_INCLUDED
#define GL_BLEND_INCLUDED
#include "res://rendering/gl/gl_encoding.gdshaderinc"
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
uniform sampler2D gl_blend_screen : hint_screen_texture, filter_nearest, repeat_disable;

// What the frame shows under [param screen_uv], as the linear light Vulkan's buffer holds there.
vec3 gl_blend_behind(vec2 screen_uv) {
	return gl_exact_decode(textureLod(gl_blend_screen, screen_uv, 0.0).rgb);
}

// The premultiplied output that turns the frame [param behind] (linear) into [param target] (linear) while keeping
// [param keep] of what is drawn: the encoded difference, never negative.
vec4 gl_blend_output(vec3 behind, vec3 target, float keep) {
	vec3 shown_behind = gl_exact_encode(behind);
	vec3 shown_target = min(gl_exact_encode(target), vec3(1.0));
	return vec4(gl_from_display(max(shown_target - shown_behind * keep, vec3(0.0))), 1.0 - keep);
}

// blend_add: Vulkan adds [param colour] × [param alpha] (linear) to what is drawn.
vec4 gl_vulkan_add(vec3 colour, float alpha, vec2 screen_uv) {
	vec3 behind = gl_blend_behind(screen_uv);
	return gl_blend_output(behind, behind + colour * clamp(alpha, 0.0, 1.0), 1.0);
}

// blend_mix: Vulkan mixes what is drawn toward [param colour] (linear) by [param alpha].
vec4 gl_vulkan_mix(vec3 colour, float alpha, vec2 screen_uv) {
	vec3 behind = gl_blend_behind(screen_uv);
	float a = clamp(alpha, 0.0, 1.0);
	return gl_blend_output(behind, mix(behind, colour, a), 1.0 - a);
}

// blend_premul_alpha: Vulkan adds [param colour] (linear, premultiplied) to what is drawn times (1 − [param alpha]).
vec4 gl_vulkan_premul(vec3 colour, float alpha, vec2 screen_uv) {
	vec3 behind = gl_blend_behind(screen_uv);
	float a = clamp(alpha, 0.0, 1.0);
	return gl_blend_output(behind, behind * (1.0 - a) + colour, 1.0 - a);
}
#endif
#endif
