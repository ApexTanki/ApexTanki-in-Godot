// Rain droplets, from the owner's godot-rainy-environment-shader-pack (shaders/rain-particles.gdshader),
// used verbatim. The draw material of the STORM rain and of the splash-back it kicks up:
// a Y-locked billboard whose fragment refracts the screen behind it and scatters the sun
// through it, which is what makes a drop read as water rather than a white streak.
//
// scenes/battle/weather/storm_weather.gd owns both particle systems.
shader_type spatial;
render_mode depth_draw_never, cull_disabled, blend_mix;
// OpenGL 3.3 Core only: the encoded screen copy, tint and emission (rendering/gl/gl_encoding.gdshaderinc).
#include "res://rendering/gl/gl_encoding.gdshaderinc"

uniform sampler2D SCREEN_TEXTURE : hint_screen_texture;

uniform vec4 water_tint : source_color = vec4(0.9, 0.95, 1.0, 0.85);
uniform float refraction_strength : hint_range(0.0, 0.25) = 0.08;
uniform float chromatic_aberration : hint_range(0.0, 0.15) = 0.01;
uniform bool chromatic_enabled = false;

uniform float drop_stretch : hint_range(0.5, 6.0) = 2.2;
uniform float edge_softness : hint_range(0.0, 1.0) = 0.25;

uniform float brightness_boost : hint_range(0.0, 2.0) = 1.0;
uniform float fresnel_strength : hint_range(0.0, 2.0) = 0.8;

uniform float backlight_intensity : hint_range(0.0, 10.0) = 5.0; 
uniform float backlight_focus : hint_range(1.0, 20.0) = 8.0;

varying vec2 v_centered_uv;

void vertex() {
    // cache the up vector so it isn't generated multiple times
    vec3 up_vec = vec3(0.0, 1.0, 0.0);
    
    // rebuild the ModelView matrix to point at the camera, but locked to the Y-axis.
    mat4 modified_model_view = VIEW_MATRIX * mat4(
        vec4(normalize(cross(up_vec, INV_VIEW_MATRIX[2].xyz)), 0.0),
        vec4(up_vec, 0.0),
        vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, up_vec)), 0.0),
        MODEL_MATRIX[3]
    );

    // keep the particle scale
    modified_model_view[0] *= length(MODEL_MATRIX[0].xyz);
    modified_model_view[1] *= length(MODEL_MATRIX[1].xyz);
    modified_model_view[2] *= length(MODEL_MATRIX[2].xyz);

    // applying the transformation
    MODELVIEW_MATRIX = modified_model_view;
    MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
    
    // calculating centered and stretched UVs per-vertex, not per-pixel
    v_centered_uv = (UV * 2.0) - 1.0;
    v_centered_uv.y /= drop_stretch;
}

void fragment() {
    // deoplet shape
    float dist = length(v_centered_uv);
    float alpha = 1.0 - smoothstep(1.0 - edge_softness, 1.0, dist);

    if (alpha <= 0.0) {
        discard;
    }

    // fake hemisphere normal for refraction
    float z = sqrt(max(0.0, 1.0 - (dist * dist)));
    vec3 drop_normal = vec3(v_centered_uv.x, v_centered_uv.y, z);
    NORMAL = drop_normal;

    // refraction with chromatic abberation
    vec2 distortion = drop_normal.xy * refraction_strength;
    vec2 ca_offset = drop_normal.xy * chromatic_aberration;
    vec2 base_screen_uv = SCREEN_UV + distortion;

    vec3 refracted = texture(SCREEN_TEXTURE, base_screen_uv).rgb;
    if (chromatic_enabled) {
        refracted.r = texture(SCREEN_TEXTURE, base_screen_uv + ca_offset).r;
        refracted.b = texture(SCREEN_TEXTURE, base_screen_uv - ca_offset).b;
    }

    // fresnel for edge highlight
    // dot(normal, vec3(0,0,1)) is just normal.z
    float fresnel = pow(1.0 - max(0.0, drop_normal.z), 4.0);

    vec3 tint = water_tint.rgb;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
    refracted = gl_exact_decode(refracted);
    tint = gl_exact_decode(tint);
#endif
    vec3 base_color = (refracted + (fresnel * fresnel_strength)) * tint;

    EMISSION = base_color * brightness_boost;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
    EMISSION = gl_from_linear(EMISSION);
#endif
    ALBEDO = vec3(0.0);
    ALPHA = alpha * water_tint.a;
}

void light() {
    // fake mie scattering for backlighting
    float scatter = pow(max(dot(VIEW, LIGHT), 0.0), backlight_focus);
    vec3 backlight = scatter * LIGHT_COLOR * backlight_intensity;

    // a tiny bit of front lighting so lights in front of the rain also cause a glint
    float NdotL = max(0.0, dot(NORMAL, LIGHT));
    vec3 front_light = LIGHT_COLOR * NdotL * 0.2;

    DIFFUSE_LIGHT += (backlight + front_light) * ATTENUATION;
}
