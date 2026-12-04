shader_type spatial;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light mix, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, blend_premul_alpha;
#else
render_mode unshaded;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"

uniform vec3 primary_color : source_color;
uniform vec3 tertiary_color : source_color;
uniform float emission : hint_range(0.0, 10.0, 0.01) = 3.0;

uniform float flash_amount : hint_range(0.0, 1.0, 0.01) = 0.0;
uniform float flash_emission : hint_range(0.0, 10.0, 0.01) = 1.0;

void vertex() {
	// Called for every vertex the material is visible on.
}

void fragment() {
	float gradient = min(UV.y * 2.0, 1.0);
	
	vec3 tertiary = tertiary_color;
	vec3 primary = primary_color;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	tertiary = gl_exact_decode(tertiary);
	primary = gl_exact_decode(primary);
#endif
	vec3 color = mix(tertiary * emission, primary * flash_emission, flash_amount);

	ALBEDO = color;

	ALPHA = COLOR.a;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_mix(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}

//void light() {
//	// Called for every pixel for every light affecting the material.
//	// Uncomment to replace the default light processing function with this one.
//}
