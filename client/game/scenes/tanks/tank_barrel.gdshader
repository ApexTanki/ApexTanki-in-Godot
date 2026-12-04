// The spinning barrel of a turret that has one -- the vulcan's `barrel` face group, built by
// TankParts.make_barrel_material() for the surface TankParts split out of the turret mesh.
//
// The original never rotates this geometry: alternativa.tanks.vehicles.tanks.dynamic.CylinderDynamicSkin
// keeps the group's vertices where they are and slides their U by
//     rotation * radius * real2UVratio  (mod one texture period)
// while MachineGunEffects.updateBarrelSkin adds `15 rad/s * spin state * dt` to the rotation
// (MachineGunEffects.as:309-317). The striped strip of details.png under the barrel repeats every
// 17 px (TankTurretDynamicSkin.as:78) and so does the lightmap under it, which is why sliding the U
// looks like a cylinder turning. barrel_scroll is that shift in UV units, already wrapped into one
// period by VulcanEffects, per instance.
//
// Everything else is tank_paint.gdshader, line for line, so that at a scroll of 0 -- a vulcan that is
// not firing -- the barrel is pixel-identical to the turret around it. The paint colormap is NOT
// scrolled: under the strip details.a is at least 234/255 (measured on all four modifications), so
// the paint mask hides the colormap there and only the tint ever peeks through the seams.
shader_type spatial;
render_mode diffuse_lambert, specular_disabled, cull_back;
// Every living tank surface marks the stencil buffer: RSC draws its ambient tank shadows on the map alone (the
// receivers are the map KDContainer's static geometry, AS/alternativa/engine3d/containers/KDContainer.as:3520-3550),
// so scenes/battle/tank_shadow.gdshader skips what a tank covers. The `_phantom` alpha variant marks nothing.
stencil_mode write, compare_always, 1;

// The body -- uniforms, vertex() and fragment() -- is tank_barrel.gdshaderinc, shared with
// tank_barrel_phantom.gdshader, which compiles the same body alpha blended (TankParts.alpha_shader_for). This file
// defines nothing, so it is opaque and has no discard.
#include "res://scenes/tanks/tank_barrel.gdshaderinc"
