// The vertex half every particle of a burning tank shares (TankBurnEffect): a camera-facing quad per
// particle, rolled by the particle's own angle, showing one cell of a sprite sheet chosen by the particle's
// animation phase. It is the code StandardMaterial3D generates for BILLBOARD_PARTICLES with
// particles_anim_*; it is written out here because the flame, smoke and ember shaders need things a
// StandardMaterial3D cannot do (HDR colour over life, smoke that takes only the SHAPE of its texture, a
// smoke tint that follows the heat, the depth fade against the hull).
//
// ParticleProcessMaterial writes INSTANCE_CUSTOM as x = rotation (radians), y = age 0..1, z = animation
// phase (anim_offset + anim_speed x age; 1 = the whole sheet once), w = lifetime.

#include "res://rendering/gl/gl_depth.gdshaderinc"

uniform sampler2D sprite_texture : source_color, filter_linear, repeat_disable;
// The sheet's grid: columns x rows equal cells, read left to right, top to bottom.
uniform int anim_columns = 1;
uniform int anim_rows = 1;
// Soft particles: how far in front of an opaque surface the quad fades to nothing, metres (0 = off). Set
// from GraphicsSettings.soft_particles_enabled() when the material is built.
uniform float fade_distance = 0.0;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

void vertex() {
	mat4 mat_world = mat4(normalize(INV_VIEW_MATRIX[0]), normalize(INV_VIEW_MATRIX[1]), normalize(INV_VIEW_MATRIX[2]), MODEL_MATRIX[3]);
	mat_world = mat_world * mat4(vec4(cos(INSTANCE_CUSTOM.x), -sin(INSTANCE_CUSTOM.x), 0.0, 0.0),
			vec4(sin(INSTANCE_CUSTOM.x), cos(INSTANCE_CUSTOM.x), 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * mat_world;
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
			vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
			vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
	float columns = float(max(anim_columns, 1));
	float rows = float(max(anim_rows, 1));
	float cells = columns * rows;
	float cell = mod(floor(INSTANCE_CUSTOM.z * cells), cells);
	UV /= vec2(columns, rows);
	UV += vec2(mod(cell, columns) / columns, floor((cell + 0.5) / columns) / rows);
}

// 1 far from any surface, falling to 0 as the quad reaches the opaque surface behind it (the hull a flame
// rises from, the ground a spark lands on). The built-ins are passed in: a helper cannot read them.
float burn_particle_depth_fade(vec2 screen_uv, float view_z, mat4 inv_projection) {
	if (fade_distance <= 0.0) {
		return 1.0;
	}
	float depth_raw = textureLod(depth_texture, screen_uv, 0.0).r;
	vec4 depth_view = inv_projection * ARENA_DEPTH_NDC(screen_uv, depth_raw);
	depth_view.xyz /= depth_view.w;
	return clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, view_z), 0.0, 1.0);
}
