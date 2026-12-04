// RSC's track dust puff (tank_dust.gd): one instance of TankDust's MultiMesh ring per puff, the way Dust.pifukit
// draws it (AS/alternativa/tanks/battle/Dust.as:144-158) — an AnimatedSprite3D of 110001 (15 frames of 32 px at 30 fps,
// once: AS/obfuscation/rofa/Kekebeky.as:42-75) facing the camera with its own roll, moving at a constant velocity and
// growing by 0.01 of its size every rendered frame (AS/obfuscation/rofa/Kahaciw.as:40-49; 1 + 0.6 t at the SWF's
// 60 fps, ASSUMPTION A-V1-2), lit and shadowed (`useLight = useShadowMap = true`, Kekebeky.as:53-54), blended normally,
// faded out between the map's near and far distances (Kekebeky.as:77-96) and softened against the ground over 1.30 m
// (`softAttenuation` 130).
//
// Per instance: the transform's origin is where the puff was born and its first column the velocity (m/s, the other
// two columns zero); INSTANCE_CUSTOM = (birth on TankDust's clock s, size m, roll rad, alpha).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert, specular_disabled, skip_vertex_transform;

#include "res://rendering/gl/gl_depth.gdshaderinc"
// OpenGL 3.3 Core only: the encoded input and output and the sun's own pass (nothing on Vulkan).
#include "res://rendering/gl/gl_lit.gdshaderinc"

uniform sampler2D sheet_texture : source_color, filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// TankDust's clock, seconds: written once per rendered frame.
uniform float now_s = 0.0;
// The sheet: its frames, laid in one row of as many cells, played at fps once.
uniform float frames = 15.0;
uniform float cells = 15.0;
uniform float fps = 30.0;
uniform float growth_per_second = 0.6;
// The map's dustNearDistance / dustFarDistance, metres.
uniform float near_m = 50.0;
uniform float far_m = 70.0;
// Godot's proximity fade over the sprite's soft attenuation, metres (0 = off).
uniform float fade_distance = 1.3;
// The SNOW look (SnowSurface.DUST_LOOKS, written by TankDust._apply_look); every default is RSC's puff, so a map that is not
// snow draws what this shader drew before it had them. The sprite is a tan cloud, so snow powder is not a multiplier of it:
// the puff's colour moves tint_mix of the way to `tint` (linear; 0 = the sprite's own colour). Then a light gravity (m/s², the
// puff sinks by gravity x age² / 2) and the fade of its alpha: in over fade_in_s seconds (0 = off), out from that fraction of
// its life (1 = off).
uniform vec3 tint = vec3(1.0);
uniform float tint_mix = 0.0;
uniform float gravity = 0.0;
uniform float fade_in_s = 0.0;
uniform float fade_out_from = 1.0;

varying float puff_alpha;
varying float puff_frame;

void vertex() {
	float age = now_s - INSTANCE_CUSTOM.x;
	float life = frames / fps;
	if (age < 0.0 || age >= life) {
		// Not born yet or done: every corner on one point behind the camera, so the quad draws nothing.
		VERTEX = vec3(0.0, 0.0, 1.0);
		NORMAL = vec3(0.0, 0.0, 1.0);
		puff_alpha = 0.0;
		puff_frame = 0.0;
	} else {
		vec3 world = MODEL_MATRIX[3].xyz + MODEL_MATRIX[0].xyz * age;
		world.y -= 0.5 * gravity * age * age;
		vec3 centre = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		float side = INSTANCE_CUSTOM.y * (1.0 + growth_per_second * age);
		float c = cos(INSTANCE_CUSTOM.z);
		float s = sin(INSTANCE_CUSTOM.z);
		vec2 corner = vec2(c * VERTEX.x - s * VERTEX.y, s * VERTEX.x + c * VERTEX.y) * side;
		VERTEX = centre + vec3(corner, 0.0);
		NORMAL = vec3(0.0, 0.0, 1.0);
		// Kekebeky.as:77-96: hidden past the far distance, alpha x (far - d) / (far - near) past the near one.
		float distance_m = length(centre);
		float fade = 1.0;
		if (distance_m > far_m) {
			fade = 0.0;
		} else if (distance_m > near_m) {
			fade = (far_m - distance_m) / max(far_m - near_m, 0.0001);
		}
		float envelope = 1.0;
		if (fade_in_s > 0.0) {
			envelope *= smoothstep(0.0, fade_in_s, age);
		}
		if (fade_out_from < 1.0) {
			envelope *= 1.0 - smoothstep(fade_out_from, 1.0, age / life);
		}
		puff_alpha = INSTANCE_CUSTOM.w * fade * envelope;
		puff_frame = min(floor(age * fps), frames - 1.0);
	}
}

void fragment() {
	// One whole frame of the strip at a time, its sampling kept half a texel inside the cell so no neighbour bleeds in.
	vec2 texel = 1.0 / vec2(textureSize(sheet_texture, 0));
	float low = puff_frame / cells + 0.5 * texel.x;
	float high = (puff_frame + 1.0) / cells - 0.5 * texel.x;
	vec4 colour = texture(sheet_texture, vec2(clamp((puff_frame + UV.x) / cells, low, high), UV.y));
	float alpha = colour.a * puff_alpha;
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		alpha *= clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	ALBEDO = mix(colour.rgb, tint, tint_mix);
	ALPHA = alpha;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// OpenGL hands the sheet over encoded and decodes ALBEDO itself (rendering/gl/gl_lit.gdshaderinc).
	GL_LIT_FRAGMENT(vec3(0.0));
	ALBEDO = gl_from_linear(mix(GL_LIT_DECODE(colour.rgb), tint, tint_mix));
#endif
}
