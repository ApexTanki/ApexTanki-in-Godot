// Track material of a real Tanki Online hull -- docs/TANK_MODELS.md §2, built by
// TankParts.make_track_material() for the two track surfaces TankParts split out of the hull mesh.
//
// The original (alternativa.tanks.materials.TrackMaterial + TrackSkin) drew the track faces with the
// hull's own details.png and scrolled them by writing the travelled distance into the U column of a
// UV matrix (TrackSkin.move: distance += moved * ratio, uvMatrix.tx = distance) with the sampler set
// to WRAP. track_scroll is that distance in UV units; TankParts.Part.track_uv_per_metre is the
// ratio, and the two tracks scroll independently through set_instance_shader_parameter, so both
// surfaces of every tank on the map share this one material.
//
// Wrapping at the atlas edge is the original's own behaviour and is correct for this data: the tread
// band of details.png runs the full width of the atlas (measured over all 7 hulls: mean alpha 0.97 -
// 1.00 in every sixteenth of the band's rows), so U + scroll always lands back on tread.
//
// The treads are the details texture and nothing else, as in RSC: AS/obfuscation/zosehicat/Now.as
// `hidysyv` builds `new TrackMaterial(hull.details)` (AS/alternativa/tanks/materials/TrackMaterial.as, an
// opaque TextureMaterial) -- no lightmap and no colormap; the scene's lighting shades them (V-07).
shader_type spatial;
render_mode diffuse_lambert, specular_disabled, cull_back;
// Every living tank surface marks the stencil buffer: RSC draws its ambient tank shadows on the map alone (the
// receivers are the map KDContainer's static geometry, AS/alternativa/engine3d/containers/KDContainer.as:3520-3550),
// so scenes/battle/tank_shadow.gdshader skips what a tank covers. The `_phantom` alpha variant marks nothing.
stencil_mode write, compare_always, 1;

// The body -- uniforms, vertex() and fragment() -- is tank_track.gdshaderinc, shared with
// tank_track_phantom.gdshader, which compiles the same body alpha blended (TankParts.alpha_shader_for). This file
// defines nothing, so it is opaque and has no discard.
#include "res://scenes/tanks/tank_track.gdshaderinc"
