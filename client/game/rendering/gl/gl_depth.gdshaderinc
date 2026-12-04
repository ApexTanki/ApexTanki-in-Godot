// The clip-space point of a depth-buffer sample, for a shader that finds the opaque surface behind it again (a soft
// fade, a projected shadow): INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth) is that surface in view space.
// Vulkan's clip space runs 0 … 1 in depth and OpenGL's −1 … 1 (rendering/gl/README.md "Depth"; Godot's own
// BaseMaterial3D writes the same two forms, scene/resources/material.cpp). On Vulkan the macro is exactly the expression
// these shaders wrote before it existed.
// ARENA_DEPTH_IS_FAR(depth) is true for a sample with nothing in front of the far plane (the sky): Vulkan's depth is
// reversed, the far plane 0; OpenGL's is not, the far plane 1.
#ifndef GL_DEPTH_INCLUDED
#define GL_DEPTH_INCLUDED
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
#define ARENA_DEPTH_NDC(uv, depth) vec4(vec3((uv), (depth)) * 2.0 - 1.0, 1.0)
#define ARENA_DEPTH_IS_FAR(depth) ((depth) > 0.99999)
#else
#define ARENA_DEPTH_NDC(uv, depth) vec4((uv) * 2.0 - 1.0, (depth), 1.0)
#define ARENA_DEPTH_IS_FAR(depth) ((depth) < 0.00001)
#endif
#endif
