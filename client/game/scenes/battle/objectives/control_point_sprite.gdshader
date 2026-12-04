// The CP point's billboard (objectives port, owner request of 2026-09-24: TankiVerse parity; docs/OBJECTIVE_MODES.md
// "Points"): client-main dom/cp/ControlPointSprite.as + DrawMask.as, drawn per pixel instead of rebuilding a BitmapData
// every frame.
//  - At 0 the neutral image `noneC` alone; at ±100 the red (score < 0) or blue (> 0) image ALONE, never over the neutral
//    one (redraw :121-155); in between the neutral image and over it the red / blue image inside the sector DrawMask
//    fills: from 12 o'clock back counter-clockwise by |score| / 100 of the circle, clipped to the square
//    (drawMaskPoint(bitmap, 1 ∓ score / 100), :156-172).
//  - The sector's two straight edges are a coverage ramp about one screen pixel wide, as Flash rasterised the vector
//    mask, instead of a per-pixel yes / no, and a sector or gap narrower than a pixel covers only its width — no seam
//    on the 12 o'clock ray (CP visuals, owner request of 2026-09-24).
//  - The letter is cell `letter_index` of the letter strip (the strip's width / `letter_cells` per cell) drawn into
//    (96, 96, 64, 64) of the 256 px image (drawChar :115-120), over the rest with its own alpha.
//  - Camera-facing like Alternativa's Sprite3D; unlit like its TextureMaterial, which put the texels on the screen 1:1
//    (Flash has no tone mapper). The frame here is tone-mapped (ACES, exposure 1.2), so the colour is run backwards
//    through that tone mapper first — the sky's own inverse, tonemap_inverse.gdshaderinc — and reaches the screen as the
//    texel instead of lifted and oversaturated (CP visuals, owner request of 2026-09-24). The colour grade
//    (rendering/color_grade.gd) is not undone.
//  - `progress` is the fill as drawn this frame (ObjectiveField's CpProgressPredictor), not the raw snapshot score.
//
// OWNER-DIRECTED DEPARTURE (2026-09-24): the art is the owner's own (client/game/assets/cp/point_*.png), and each of its three
// images carries its OWN straight alpha, so the original's separate `alphaC` mask — whose blue channel gave all three
// images one hard circle-and-arrows silhouette (prepareAbd / getTexture :66-113) — is no longer sampled. It could not be:
// measured on this art, that mask cuts 28 % of the red and blue images' ink, which is the glow around their ball. The
// original's `alphaC` stays in assets/legacy as the record of the extracted original.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never;

#include "res://rendering/tonemap_inverse.gdshaderinc"
#include "res://rendering/world_texture_sampling.gdshaderinc"
#include "res://rendering/gl/gl_encoding.gdshaderinc"

// On OpenGL 3.3 Core (rendering/gl/README.md "Pictures") a texel arrives encoded: decoded exactly here, so everything
// below works on the values Vulkan's sampler gives; the picture is handed over at the end as what the engine's decode,
// tone mapper and encode turn back into it.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
#define CP_SAMPLE(source, uv) gl_exact_decode_texel(sample_world_texture(source, uv))
#else
#define CP_SAMPLE(source, uv) sample_world_texture(source, uv)
#endif

uniform sampler2D none_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D red_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D blue_texture : source_color, filter_linear_mipmap, repeat_disable;
// The letters, anisotropic so a glyph stays clean when the point is far off or seen at a grazing angle. Mipmapping a
// strip can bleed one cell into the next; measured on this one it cannot be seen, because every glyph keeps at least
// 8 px of empty margin on each side of its 64 px cell (the tightest are D and G), so the bleed is transparent against
// transparent until mip 3, where a cell is 8 px and no letter is legible anyway.
uniform sampler2D chars_texture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// The point's fill as drawn, −100..100 (blue positive).
uniform float progress = 0.0;
// The letter's cell in charsC (A = 0).
uniform float letter_index = 0.0;
// charsC holds this many 64 px cells (512 / 64).
uniform float letter_cells = 8.0;

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

// Source-over of a straight-alpha colour on a straight-alpha colour (flash.display.BitmapData.draw).
vec4 over(vec4 dst, vec4 src) {
	float a = src.a + dst.a * (1.0 - src.a);
	if (a <= 0.0) {
		return vec4(0.0);
	}
	return vec4((src.rgb * src.a + dst.rgb * dst.a * (1.0 - src.a)) / a, a);
}

void fragment() {
	vec2 uv = UV;
	vec4 colour = CP_SAMPLE(none_texture, uv);
	float p = clamp(abs(progress) / 100.0, 0.0, 1.0);
	if (p > 0.0) {
		vec4 team = progress < 0.0 ? CP_SAMPLE(red_texture, uv) : CP_SAMPLE(blue_texture, uv);
		if (p >= 1.0) {
			colour = team;
		} else {
			// DrawMask's sector covers the angles 2π(1 − p)..2π clockwise from 12 o'clock (atan(d.x, −d.y)): two
			// half-planes through the centre — c0 past the start ray, c1 left of the 12 o'clock ray — both of them up
			// to half a turn, either of them beyond. Each is a ramp across the edge, `px` (one screen pixel in uv) wide.
			vec2 d = uv - vec2(0.5);
			float a0 = TAU * (1.0 - p);
			float px = max(length(fwidth(uv)), 1e-5);
			float c0 = clamp(0.5 + dot(d, vec2(cos(a0), sin(a0))) / px, 0.0, 1.0);
			float c1 = clamp(0.5 - d.x / px, 0.0, 1.0);
			float cover = p <= 0.5 ? min(c0, c1) : max(c0, c1);
			// Where the sector (p ≤ ½) or the gap it leaves (p > ½) is narrower than a pixel — a capture just begun, or
			// the fill waiting a hair short of closed (CpProgressPredictor.CAPTURE_MARGIN) — each ramp half-covers the
			// pixel on its ray and the two together draw a seam: there the sliver covers only its own width, `arc` × its
			// share of the turn (screen pixels of arc per turn at this radius).
			float arc = length(d) * TAU / px;
			cover = p <= 0.5 ? min(cover, arc * p) : max(cover, 1.0 - arc * (1.0 - p));
			colour = over(colour, vec4(team.rgb, team.a * cover));
		}
	}
	vec2 cell = (uv - vec2(96.0 / 256.0)) / (64.0 / 256.0);
	if (cell.x >= 0.0 && cell.x < 1.0 && cell.y >= 0.0 && cell.y < 1.0) {
		vec4 letter = CP_SAMPLE(chars_texture, vec2((letter_index + cell.x) / letter_cells, cell.y));
		colour = over(colour, letter);
	}
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ALBEDO = gl_from_linear(tonemap_inverse(gl_engine_encode_inverse(gl_exact_encode(colour.rgb))));
#else
	ALBEDO = tonemap_inverse(colour.rgb);
#endif
	ALPHA = colour.a;
}
