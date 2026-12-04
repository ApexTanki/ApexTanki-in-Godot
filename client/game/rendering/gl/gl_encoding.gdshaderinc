// How OpenGL 3.3 Core (Godot's Compatibility renderer) encodes and decodes colour, and what to hand it so a shader
// lands on the value it means (rendering/gl/README.md). Plain functions, no uniforms and no built-ins, so any shader
// type may include it; everything is compiled for that renderer alone (CURRENT_RENDERER), never on Vulkan.
//
// From the engine's source (Godot 4.7.2, drivers/gles3/shaders/tonemap_inc.glsl and scene.glsl / sky.glsl): it takes
// ALBEDO, EMISSION and a sky's COLOR as sRGB-encoded and decodes them with a cubic, works in linear light, and encodes
// what it writes with a power curve — so an unshaded surface writes back about what it was given, and a lit one is lit
// from the decoded value. Both curves are approximations, off by up to a few 8-bit levels near black.

#ifndef GL_ENCODING_INCLUDED
#define GL_ENCODING_INCLUDED
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// The engine's own decode (tonemap_inc.glsl srgb_to_linear) and encode (linear_to_srgb).
vec3 gl_engine_decode(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

vec3 gl_engine_encode(vec3 c) {
	return max(vec3(1.055) * pow(max(c, vec3(0.0)), vec3(0.416666667)) - vec3(0.055), vec3(0.0));
}

// The linear value gl_engine_encode() turns into [param y]: its exact inverse, so a pass that hands it in lands on y.
vec3 gl_engine_encode_inverse(vec3 y) {
	return pow((max(y, vec3(0.0)) + vec3(0.055)) / 1.055, vec3(2.4));
}

// What to write to ALBEDO or EMISSION so the engine's decode gives back [param lin]: two Newton steps on its cubic,
// from the encoded value (which the cubic was fitted to invert). Exact to well under an 8-bit level on 0 … 4.
vec3 gl_from_linear(vec3 lin) {
	vec3 x = gl_engine_encode(lin);
	for (int i = 0; i < 2; i++) {
		vec3 slope = x * (x * 0.915918033 + 1.364342222) + 0.012522878;
		x -= (gl_engine_decode(x) - lin) / slope;
	}
	return max(x, vec3(0.0));
}

// What an UNSHADED surface writes to ALBEDO so the frame receives exactly the encoded [param display] value: the decode
// and the encode the engine puts it through, both undone (with Linear tone mapping at exposure 1, the battle's).
vec3 gl_from_display(vec3 display) {
	return gl_from_linear(gl_engine_encode_inverse(display));
}

// The exact sRGB curves, as Vulkan's sRGB views decode a texel and its frame encodes a pixel (material.cpp's own
// formulas): what an OpenGL branch uses to get back the values Vulkan works with.
vec3 gl_exact_decode(vec3 c) {
	return mix(pow((c + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), c * (1.0 / 12.92), lessThan(c, vec3(0.04045)));
}

vec3 gl_exact_encode(vec3 c) {
	c = max(c, vec3(0.0));
	return mix(1.055 * pow(c, vec3(1.0 / 2.4)) - vec3(0.055), c * 12.92, lessThan(c, vec3(0.0031308)));
}

// A source_color texel as Vulkan's sampler hands it over: its colour decoded, its alpha as it is.
vec4 gl_exact_decode_texel(vec4 texel) {
	return vec4(gl_exact_decode(texel.rgb), texel.a);
}
#endif
#endif
