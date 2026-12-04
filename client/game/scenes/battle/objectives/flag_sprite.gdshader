// The CTF flag's camera-facing sprite (objective_field.gd _make_flag; owner request of 2026-09-24, "Replace the flag
// textures"; docs/OBJECTIVE_MODES.md "Flags"): the owner's flag image as supplied. The original drew the flag as an
// AnimatedSprite3D on a TextureMaterial (client-to-original commonflag/Flag.as createSkin :88-97), unlit, which put the
// texels on the screen 1:1 (Flash has no tone mapper).
//  - The Sprite3D still builds the quad — the frame, 2 × 4 m, standing on its bottom edge, its modulate in the vertex
//    colour (half alpha for the local carrier) — and this material stands in for its own StandardMaterial3D: unlit,
//    alpha-blended, both sides, turned to the camera about the node as BILLBOARD_ENABLED turns it.
//  - The frame is tone-mapped (ACES, exposure 1.2), so the colour is run backwards through that tone mapper first — the
//    sky's own inverse, tonemap_inverse.gdshaderinc, as the CP sprite does — and reaches the screen as the texel instead of
//    lifted and washed out. The colour grade (rendering/color_grade.gd) is not undone.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix;

#include "res://rendering/tonemap_inverse.gdshaderinc"
#include "res://rendering/world_texture_sampling.gdshaderinc"
#include "res://rendering/gl/gl_encoding.gdshaderinc"

// The flag image (the Sprite3D's own texture, ObjectiveField.flag_texture).
uniform sampler2D flag_texture : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	vec4 texel = sample_world_texture(flag_texture, UV);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// OpenGL 3.3 Core (rendering/gl/README.md "Pictures"): the texel arrives encoded, and the engine decodes ALBEDO,
	// tone-maps it and encodes it again; the picture is handed over as what those steps turn back into it.
	vec3 picture = gl_exact_encode(gl_exact_decode(texel.rgb) * COLOR.rgb);
	ALBEDO = gl_from_linear(tonemap_inverse(gl_engine_encode_inverse(picture)));
#else
	ALBEDO = tonemap_inverse(texel.rgb * COLOR.rgb);
#endif
	ALPHA = texel.a * COLOR.a;
}
