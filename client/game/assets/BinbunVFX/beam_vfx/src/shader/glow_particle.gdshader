shader_type spatial;
render_mode unshaded;
// OpenGL 3.3 Core only: the encoded input and output (rendering/gl/gl_encoding.gdshaderinc).
#include "res://rendering/gl/gl_encoding.gdshaderinc"

uniform vec3 tertiary_color : source_color;
uniform float emission : hint_range(0.0, 10.0, 0.01) = 3.0;

void fragment() {
	ALBEDO = tertiary_color * emission * 5.0;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ALBEDO = gl_from_linear(gl_exact_decode(tertiary_color) * emission * 5.0);
#endif
}

