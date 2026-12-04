// Shared by textured world shaders so the graphics switch takes effect without rebuilding
// their material or changing the sampler's authored colour space, wrapping or filter.
global uniform bool arena_mipmapping_enabled;

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core (rendering/gl/README.md "Anisotropic filtering") reads the anisotropy once, at start-up, from
// project.godot (4×), and ignores Viewport.anisotropic_filtering_level, which is how Vulkan switches it. With the switch
// off the sample is taken with isotropic derivatives instead: both of the footprint's axes as long as its longest, which
// is the level-of-detail plain trilinear filtering picks and leaves the hardware no anisotropy to resolve.
// GlSunBridge writes the flag from GraphicsSettings.texture_filtering().
global uniform bool arena_anisotropy_enabled;
#define gl_isotropic_texture(source_texture, uv) textureGrad(source_texture, uv, vec2(max(length(dFdx(uv)), length(dFdy(uv))), 0.0), vec2(0.0, max(length(dFdx(uv)), length(dFdy(uv)))))
#define sample_world_texture(source_texture, uv) (arena_mipmapping_enabled ? (arena_anisotropy_enabled ? texture(source_texture, uv) : gl_isotropic_texture(source_texture, uv)) : textureLod(source_texture, uv, 0.0))
#else
// A macro keeps each sampler's hints at the call site. Godot forbids passing samplers with
// different wrapping/filter hints through the same sampler2D function parameter.
#define sample_world_texture(source_texture, uv) (arena_mipmapping_enabled ? texture(source_texture, uv) : textureLod(source_texture, uv, 0.0))
#endif
