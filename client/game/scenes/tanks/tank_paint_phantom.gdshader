// The spawn phantom's paint: the same body (tank_paint.gdshaderinc) with the phantom's alpha compiled
// in (owner request of 2026-10-14: "fix player spawns without phantom"). TankParts.phantom_material_for
// copies a living paint material onto this shader and keeps every parameter; the copy is alpha blended at
// phantom_alpha, the original's half-transparent newcome tank. The shader_type and render_mode are
// tank_paint.gdshader's, unchanged; it does not mark the stencil (the ground seen through it keeps
// its ambient shadow).
shader_type spatial;
render_mode diffuse_lambert, specular_disabled, cull_back;

#define TANK_PHANTOM
#include "res://scenes/tanks/tank_paint.gdshaderinc"
