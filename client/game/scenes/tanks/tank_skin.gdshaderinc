// The RSC tank skin's own math, pure functions: included by tank_paint, tank_track and tank_barrel, by the ambient tank
// shadow (scenes/battle/tank_shadow.gdshader) and by the GPU probe of tools/tank_check.gd, a canvas_item shader -- which
// is why nothing here may declare a uniform or read a built-in.
//
// RSC's paint (AS/alternativa/tanks/materials/PaintFragmentShader.as:22-42, fc[23] = (0, 0.5, 1, 2) from
// PaintMaterial.as:43) composites three maps read as stored 8-bit values, in gamma space:
//     ft2   = 2 * colormap * lightmap                          (:24-25)
//     ft3   = 1 - 2 * (1 - colormap) * (1 - lightmap)          (:26-30)
//     sel   = sge(lightmap.r, 1.0)                             (:31-32, the RED channel decides for all three)
//     paint = sel * ft3 + (1 - sel) * ft2                      (:33-35, no saturate)
//     rgb   = paint * (1 - details.a) + details.rgb            (:37-42, Flash's premultiplied details; DEST's
//                                                                details.png is straight alpha: mix(paint, d.rgb, d.a))
//     rgb   = rgb * multiplier + offset / 255                  (:59-63, the TankSkin temperature transform, before
//                                                                the lighting -- tank_color_transform)
// The result is decoded to linear once for ALBEDO (tank_srgb_to_linear), so Godot's lighting takes the place of the
// shader's own (:153-189). docs/TANK_MODELS.md §2.

// PaintFragmentShader.as:22-36, fc[23] = (0, 0.5, 1, 2) (PaintMaterial.as:43): sge(lightmap.r, 1.0) picks the screen.
vec3 tank_paint_rgb(vec3 colormap, vec3 lightmap) {
	vec3 multiply = 2.0 * colormap * lightmap;
	vec3 screen = 1.0 - 2.0 * (1.0 - colormap) * (1.0 - lightmap);
	return mix(multiply, screen, step(1.0, lightmap.r));
}

// PaintFragmentShader.as:59-63 (Flash ColorTransform: multiplier, offset / 255), applied before lighting. Clamped at 0:
// a dark paint under the hot transform goes below 0, which Flash's output clamped and the sRGB decode cannot take.
vec3 tank_color_transform(vec3 rgb, vec3 multiplier, vec3 offset) {
	return max(rgb * multiplier + offset, vec3(0.0));
}

// The sRGB decode of the composited 8-bit colour (the maps are sampled raw, no source_color).
vec3 tank_srgb_to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

