// The body of the shader GlLitMaterials puts on a BaseMaterial3D on OpenGL 3.3 Core (rendering/gl/README.md "Lit
// surfaces", "Blending"). The generated code in front of it holds `shader_type`, the material's render modes and the
// defines of its variant: GL_ADAPTED_SAMPLER (the albedo sampler's hints), any of GL_ADAPTED_UNSHADED, _BLEND_ADD,
// _NO_FOG, _VERTEX_COLOR, _VERTEX_COLOR_SRGB, _ALPHA, _SCISSOR, _EMISSION, _PROXIMITY_FADE, _BILLBOARD, _BILLBOARD_Y,
// _BILLBOARD_PARTICLES, _KEEP_SCALE, and gl_lit.gdshaderinc's GL_LIT_BURLEY, GL_LIT_GGX and GL_LIT_BLEND_MIX (a lit
// surface that is alpha-blended).
//
// The shader takes the place of the engine's own on the material's RID, so its uniforms carry the engine's names
// (scene/resources/material.cpp, BaseMaterial3D::_update_shader(), Godot 4.7.2): every value the game sets on the
// material later — an albedo fading out, a UV offset stepping through an atlas — arrives here as it would there.
//
// What it draws is what the engine's own shader for that material draws on Vulkan: the albedo colour and texel decoded
// from sRGB exactly, as Vulkan's sRGB views decode them, and multiplied in linear light; vertex colour as albedo
// (decoded first when it is sRGB); UV1 scale and offset; the three billboard modes; the proximity fade, with OpenGL's
// depth convention. A lit material adds a plain emission colour × energy, the Decal nodes over it, which the OpenGL
// renderer does not draw, and gl_lit.gdshaderinc's light(): the engine's diffuse and specular with the sun's own pass
// corrected. An unshaded one (GL_ADAPTED_UNSHADED: additive, or alpha-blended) applies the fog Vulkan's transparent pass
// applies and hands the result to gl_blend.gdshaderinc, so it lands on the frame as Vulkan's linear-light blend would.
// Only ever compiled on OpenGL: GlLitMaterials runs nowhere else.

uniform vec4 albedo = vec4(1.0);
uniform sampler2D texture_albedo : GL_ADAPTED_SAMPLER, hint_default_white;
uniform float alpha_scissor_threshold = 0.5;
uniform float roughness = 1.0;
uniform float metallic = 0.0;
uniform float specular = 0.5;
uniform vec3 uv1_scale = vec3(1.0);
uniform vec3 uv1_offset = vec3(0.0);
#ifdef GL_ADAPTED_EMISSION
uniform vec4 emission = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_energy = 1.0;
#endif
#ifdef GL_ADAPTED_PROXIMITY_FADE
uniform float proximity_fade_distance = 1.0;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
#endif
#ifdef GL_ADAPTED_BILLBOARD_PARTICLES
uniform int particles_anim_h_frames = 1;
uniform int particles_anim_v_frames = 1;
uniform bool particles_anim_loop = false;
#endif

#define GL_LIT_SPECULAR specular
#ifdef GL_ADAPTED_UNSHADED
// No light() for an unshaded surface: gl_lit.gdshaderinc only lends it the fog.
#define GL_LIT_OWN_LIGHT
#include "res://rendering/gl/gl_blend.gdshaderinc"
#endif
#include "res://rendering/world_texture_sampling.gdshaderinc"
#include "res://rendering/gl/gl_lit.gdshaderinc"
#include "res://rendering/gl/gl_decals.gdshaderinc"
#include "res://rendering/gl/gl_depth.gdshaderinc"

void vertex() {
#ifdef GL_ADAPTED_VERTEX_COLOR_SRGB
	COLOR.rgb = gl_exact_decode(COLOR.rgb);
#endif
	UV = UV * uv1_scale.xy + uv1_offset.xy;
#ifdef GL_ADAPTED_BILLBOARD
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
			MAIN_CAM_INV_VIEW_MATRIX[0],
			MAIN_CAM_INV_VIEW_MATRIX[1],
			MAIN_CAM_INV_VIEW_MATRIX[2],
			MODEL_MATRIX[3]);
#endif
#ifdef GL_ADAPTED_BILLBOARD_Y
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
			vec4(normalize(cross(vec3(0.0, 1.0, 0.0), MAIN_CAM_INV_VIEW_MATRIX[2].xyz)), 0.0),
			vec4(0.0, 1.0, 0.0, 0.0),
			vec4(normalize(cross(MAIN_CAM_INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0),
			MODEL_MATRIX[3]);
#endif
#ifdef GL_ADAPTED_BILLBOARD_PARTICLES
	mat4 mat_world = mat4(
			normalize(INV_VIEW_MATRIX[0]),
			normalize(INV_VIEW_MATRIX[1]),
			normalize(INV_VIEW_MATRIX[2]),
			MODEL_MATRIX[3]);
	mat_world = mat_world * mat4(
			vec4(cos(INSTANCE_CUSTOM.x), -sin(INSTANCE_CUSTOM.x), 0.0, 0.0),
			vec4(sin(INSTANCE_CUSTOM.x), cos(INSTANCE_CUSTOM.x), 0.0, 0.0),
			vec4(0.0, 0.0, 1.0, 0.0),
			vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * mat_world;
#endif
#if defined(GL_ADAPTED_BILLBOARD) || defined(GL_ADAPTED_BILLBOARD_Y) || defined(GL_ADAPTED_BILLBOARD_PARTICLES)
#ifdef GL_ADAPTED_KEEP_SCALE
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(
			vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
			vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
			vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
			vec4(0.0, 0.0, 0.0, 1.0));
#endif
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
#endif
#ifdef GL_ADAPTED_BILLBOARD_PARTICLES
	float h_frames = float(particles_anim_h_frames);
	float v_frames = float(particles_anim_v_frames);
	float particle_total_frames = float(particles_anim_h_frames * particles_anim_v_frames);
	float particle_frame = floor(INSTANCE_CUSTOM.z * float(particle_total_frames));
	if (!particles_anim_loop) {
		particle_frame = clamp(particle_frame, 0.0, particle_total_frames - 1.0);
	} else {
		particle_frame = mod(particle_frame, particle_total_frames);
	}
	UV /= vec2(h_frames, v_frames);
	UV += vec2(mod(particle_frame, h_frames) / h_frames, floor((particle_frame + 0.5) / h_frames) / v_frames);
#endif
}

void fragment() {
#ifdef GL_ADAPTED_UNSHADED
	// An effect's texture is sampled as its material asks (its filter, its mipmaps), not as the world options say.
	vec4 texel = texture(texture_albedo, UV);
#else
	vec4 texel = sample_world_texture(texture_albedo, UV);
#endif
	texel.rgb = gl_lit_decode(texel.rgb);
#ifdef GL_ADAPTED_VERTEX_COLOR
	texel *= COLOR;
#endif
	float surface_alpha = 1.0;
#if defined(GL_ADAPTED_ALPHA) || defined(GL_ADAPTED_PROXIMITY_FADE)
	surface_alpha = albedo.a * texel.a;
#endif
#ifdef GL_ADAPTED_PROXIMITY_FADE
	float proximity_depth_tex = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 proximity_view_pos = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, proximity_depth_tex);
	proximity_view_pos.xyz /= proximity_view_pos.w;
	surface_alpha *= clamp(1.0 - smoothstep(proximity_view_pos.z + proximity_fade_distance, proximity_view_pos.z, VERTEX.z), 0.0, 1.0);
#endif
#ifdef GL_ADAPTED_UNSHADED
	vec3 colour = gl_lit_decode(albedo.rgb) * texel.rgb;
#ifndef GL_ADAPTED_NO_FOG
	colour = mix(colour, arena_gl_sun_fog_colour.rgb, gl_lit_fog_amount(length(VERTEX)));
#endif
#ifdef GL_ADAPTED_BLEND_ADD
	vec4 gl_out = gl_vulkan_add(colour, surface_alpha, SCREEN_UV);
#else
	vec4 gl_out = gl_vulkan_mix(colour, surface_alpha, SCREEN_UV);
#endif
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#else
	vec3 lit_albedo = gl_decals_over(gl_lit_decode(albedo.rgb) * texel.rgb, VERTEX, NORMAL, INV_VIEW_MATRIX);
	METALLIC = metallic;
	ROUGHNESS = roughness;
	SPECULAR = specular;
	vec3 lit_emission = vec3(0.0);
#ifdef GL_ADAPTED_EMISSION
	lit_emission = gl_lit_decode(emission.rgb) * emission_energy;
#endif
#if defined(GL_ADAPTED_ALPHA) || defined(GL_ADAPTED_PROXIMITY_FADE)
	ALPHA *= surface_alpha;
#endif
#ifdef GL_ADAPTED_SCISSOR
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor_threshold;
#endif
#ifdef GL_LIT_BLEND_MIX
	EMISSION = lit_emission;
	GL_LIT_BLEND_FRAGMENT(lit_albedo, metallic);
#else
	ALBEDO = gl_from_linear(lit_albedo);
	EMISSION = gl_from_linear(lit_emission);
	GL_LIT_FRAGMENT(lit_emission);
#endif
#endif
}
