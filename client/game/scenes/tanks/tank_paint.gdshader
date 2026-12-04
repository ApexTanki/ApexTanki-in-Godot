// Paint material of a real Tanki Online tank part -- docs/TANK_MODELS.md §2, built by
// TankParts.make_paint_material(). RSC's PaintFragmentShader (AS/alternativa/tanks/materials/
// PaintFragmentShader.as:22-42, fc[23] = (0, 0.5, 1, 2) from PaintMaterial.as:43) composites three maps
// per part, tank_skin.gdshaderinc:
//
//     paint  = lightmap.r >= 1 ? 1 - 2(1-colormap)(1-lightmap) : 2 * colormap * lightmap   // no saturate
//     albedo = mix(paint, details.rgb, details.a)  // details.a is the paint mask
//     colormap UV = UV * (details size / colormap size)
//
// The UV scale is what makes a 12x7 Carbon map tile into a weave and a 400x400 Jaguar map cover the
// body once; TankParts computes it from the two images and sets colormap_uv_scale.
//
// Colour space: the three maps are sampled RAW and composited in gamma space, as the Flash original
// blended its stored 8-bit values, and the result is decoded to linear once for ALBEDO
// (tank_paint.gdshaderinc). The map's textures are unchanged: they are a single multiply by light, where
// decoding first is exact.
shader_type spatial;
render_mode diffuse_lambert, specular_disabled, cull_back;
// Every living tank surface marks the stencil buffer: RSC draws its ambient tank shadows on the map alone (the
// receivers are the map KDContainer's static geometry, AS/alternativa/engine3d/containers/KDContainer.as:3520-3550),
// so scenes/battle/tank_shadow.gdshader skips what a tank covers. The `_phantom` alpha variant marks nothing.
stencil_mode write, compare_always, 1;

// The body -- uniforms, vertex() and fragment() -- is tank_paint.gdshaderinc, shared with
// tank_paint_phantom.gdshader, which compiles the same body alpha blended (TankParts.alpha_shader_for). This file
// defines nothing, so it is opaque and has no discard.
#include "res://scenes/tanks/tank_paint.gdshaderinc"
