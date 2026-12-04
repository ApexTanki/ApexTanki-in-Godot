// One mine's surface (docs/MINES_SPEC.md "Look"; owner request of 2026-09-24: TankiVerse parity).
//
// The reference draws a mine with its team texture, fades it through `mesh.alpha` (the unarmed blink, the 15 / 5 m
// fade of an armed enemy mine — ProximityMine.as:124-127, :184-230) and flashes it when it arms through a Flash
// ColorTransform whose red / green / blue OFFSETS rise 0 -> 204 over 100 ms and fall back over 300 ms
// (ProximityMine.as:231-266, BattleMinesModel.as:119-121): an additive brightening of the whole mesh.
//
// ASSUMPTION (no Godot material has a colour-transform offset): the offset is added as EMISSION, `flash_offset` being
// the reference's offset / 255, so it brightens the lit texture the way the offset brightened Flash's pixels; the
// surface itself is lit like the objective pedestals the same folder's art is drawn with (roughness 0.7,
// objective_field.gd `_pedestal`), and alpha-blended so the blink and the fade can show.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

#include "res://rendering/world_texture_sampling.gdshaderinc"
// OpenGL 3.3 Core only: the encoded inputs and outputs and the sun's own pass (nothing on Vulkan). The mine draws the
// engine's default modes, Burley diffuse and Schlick-GGX specular.
#define GL_LIT_BURLEY
#define GL_LIT_GGX
#include "res://rendering/gl/gl_lit.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
// 0..1: the mesh's alpha (blink, distance fade).
uniform float mine_alpha : hint_range(0.0, 1.0) = 1.0;
// 0..204/255: the arming flash's channel offset.
uniform float flash_offset : hint_range(0.0, 1.0) = 0.0;
// No texture on this machine: a neutral grey stands in for it, so the mine is still where it is.
uniform bool has_texture = false;

void fragment() {
	vec3 base = has_texture ? sample_world_texture(albedo_texture, UV).rgb : vec3(0.5);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// OpenGL hands the texture over encoded (rendering/gl/gl_lit.gdshaderinc); the grey stand-in is a linear value.
	base = has_texture ? GL_LIT_DECODE(base) : base;
#endif
	ALBEDO = base;
	ROUGHNESS = 0.7;
	EMISSION = vec3(flash_offset);
	ALPHA = mine_alpha;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	GL_LIT_FRAGMENT(EMISSION);
	ALBEDO = gl_from_linear(ALBEDO);
	EMISSION = gl_from_linear(EMISSION);
#endif
}
