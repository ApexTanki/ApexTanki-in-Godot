class_name StrikerAssets
extends RefCounted
## Where the striker's art and sound come from (docs/STRIKER_SPEC.md section 3 "Assets").
##
## Everything is read at run time from the configured `[game] weapons/data_folder` ([WeaponAssets]), the folder
## `turret/striker/` that client/game/tools/import_striker_assets.ps1 fills from the two source packs and whose provenance
## (source path, SHA-256, size) is client/gamedata/striker_src/sources.json:
##
##   rocket.3ds          the missile mesh (ProTLVK `data/assets/rocketlauncher/rocket.3ds`; 73 vertices, 44 triangles)
##   rocket_texture.jpg  its texture, bound EXPLICITLY here — the 3DS names `LIGHTMAP.JPG` internally and a turret lightmap
##                       must never be loaded by accident
##   flame.png           the exhaust: 128 x 128 RGB with a black background and no alpha (Reload `shot_skin_striker_standard_flame`)
##   smoke.png           the trail puff: 128 x 128 RGBA, alpha 0..187 (Reload `..._smoke`, identical to ProTLVK's rocket_smoke.png)
##   explosion.png       the burst: 2048 x 1024, 8 columns x 4 rows of 256 x 256 = 32 frames at 30 fps, played once (Reload
##                       `multiframe_textures/shot_skin_striker_standard_explosion`; explosion.json is its frame.json)
##   aiming / target_lost / acquisition_complete / right_launch / left_launch / right_impact / left_impact / rocket_flight
##                       the eight sounds, Reload `sound_striker_aim_1` / `aim_2` / `aim_3` / `shot_1` / `shot_2` / `hit_1` /
##                       `hit_2` / `rocket_flight`
##
## The mark (`weapon_decals/striker/mark.png`, Reload `shot_skin_striker_standard_mark`, 256 x 256 RGBA) is a CANDIDATE: it is
## visually identical to thunder's crater but a different file, and "a Striker filename alone does not prove the correct
## historical decal" — docs/STRIKER_SPEC.md says so too.
##
## A machine without the folder gets no rocket mesh, sprite or sound — warned once by [WeaponAssets], never a stand-in —
## and the simulation (flight, homing, collision, damage reports) runs all the same: nothing that decides a hit reads art.

## The folder below the resource-server root.
const FOLDER: String = "turret/striker"

const ROCKET_MODEL: String = FOLDER + "/rocket.3ds"
const ROCKET_TEXTURE: String = FOLDER + "/rocket_texture.jpg"
const FLAME_TEXTURE: String = FOLDER + "/flame.png"
const SMOKE_TEXTURE: String = FOLDER + "/smoke.png"
const EXPLOSION_SHEET: String = FOLDER + "/explosion.png"
const EXPLOSION_META: String = FOLDER + "/explosion.json"
## The mark, relative to the DECAL folder ([method WeaponAssets.decal_texture]).
const MARK_DECAL: String = "striker/mark.png"

## The explosion atlas: 256 x 256 cells, 30 fps, 32 frames (explosion.json: numFrames 32, fps 30).
const EXPLOSION_FRAME: Vector2i = Vector2i(256, 256)
const EXPLOSION_FPS: float = 30.0
const EXPLOSION_FRAMES: int = 32
const EXPLOSION_COLUMNS: int = 8
const EXPLOSION_ROWS: int = 4

## The eight sounds by event name; a muzzle's side picks the launch and impact pair ([method launch_sound]).
const SOUND_FILES: Dictionary = {
	"aiming": FOLDER + "/aiming.mp3",
	"target_lost": FOLDER + "/target_lost.mp3",
	"acquisition_complete": FOLDER + "/acquisition_complete.mp3",
	"right_launch": FOLDER + "/right_launch.mp3",
	"left_launch": FOLDER + "/left_launch.mp3",
	"right_impact": FOLDER + "/right_impact.mp3",
	"left_impact": FOLDER + "/left_impact.mp3",
	"rocket_flight": FOLDER + "/rocket_flight.mp3",
}

## The rocket mesh, parsed once per process (4 KB file; [method clear_cache] drops it). Null when the file is not on this
## machine or does not parse — then [member _mesh_missing] stops it being tried again.
static var _rocket_mesh: ArrayMesh = null
static var _mesh_missing: bool = false


## The missile as a mesh in Godot metres: nose toward local −Z (the flight direction), about 1.17 m long and 0.30 m across,
## tail at the origin — measured 2026-10-13 from the staged file: AABB (±0.152, ±0.152, −1.171 .. 0.0004). The mesh carries
## no material; [method rocket_material] is the texture's.
static func rocket_mesh() -> ArrayMesh:
	if _rocket_mesh != null or _mesh_missing:
		return _rocket_mesh
	var file: String = WeaponAssets.data_folder().path_join(ROCKET_MODEL)
	if WeaponAssets.data_folder().is_empty() or not FileAccess.file_exists(file):
		_mesh_missing = true
		push_warning("StrikerAssets: %s is missing; rockets are drawn without a model." % file)
		return null
	var report: MapLoadReport = MapLoadReport.new()
	var model: Model3DS = Model3DS.parse(FileAccess.get_file_as_bytes(file), ROCKET_MODEL, report)
	if model == null:
		_mesh_missing = true
		push_warning("StrikerAssets: %s does not parse; rockets are drawn without a model." % file)
		return null
	_rocket_mesh = BonusAssets.build_textured_model(model, null, "striker_rocket")
	if _rocket_mesh == null:
		_mesh_missing = true
	return _rocket_mesh


## The material of one rocket: `rocket_texture.jpg` on an unshaded surface (the texture is the baked finish; scene lights
## would wash it out — the brief's "avoid added lighting that washes out baked details"). A new material per call: the
## caller owns it.
static func rocket_material() -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.resource_name = "striker_rocket"
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_BACK
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	material.albedo_texture = WeaponAssets.texture(ROCKET_TEXTURE)
	return material


## The exhaust's material: the flame image added to the picture — its black background adds nothing, so it needs no alpha
## ("an appropriate emissive/additive treatment for the RGB flame"). Camera-facing, unshaded, never written to depth.
static func flame_material() -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.resource_name = "striker_flame"
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	material.albedo_texture = WeaponAssets.texture(FLAME_TEXTURE)
	return material


## The smoke's material: alpha-blended (the PNG has alpha 0..187), per-instance colour for the fade, camera-facing.
static func smoke_material(effect_id: String = "") -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.resource_name = "striker_smoke"
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.billboard_keep_scale = true
	material.vertex_color_use_as_albedo = true
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	material.albedo_texture = ShotEffects.texture("striker", effect_id, "smoke")
	return material


## The laser beam's material: a thin unshaded surface in [param colour], alpha-blended (not added) so the beam keeps its
## hue on a bright ground — added to the picture a pale cyan line on grass reads as white — and fully readable on a dark one.
static func laser_material(colour: Color) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.resource_name = "striker_laser"
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.albedo_color = colour
	return material


## The explosion's flipbook (32 frames of 256 x 256 at 30 fps), or null without the file.
static func explosion_sheet() -> WeaponAssets.Sheet:
	return WeaponAssets.sheet(EXPLOSION_SHEET, EXPLOSION_FRAME.x, EXPLOSION_FRAME.y, EXPLOSION_FPS)


## The mark texture ([constant MARK_DECAL]), or null without the file.
static func mark_decal() -> Texture2D:
	return WeaponAssets.decal_texture(MARK_DECAL)


## One of the eight sounds by [param event] ([constant SOUND_FILES]'s keys), or null.
static func sound(event: String) -> AudioStream:
	var path: String = String(SOUND_FILES.get(event, ""))
	return WeaponAssets.sound(path) if not path.is_empty() else null


## The launch sound for a muzzle: the right pair's `sound_striker_shot_1` for a right-hand barrel, `shot_2` for a left-hand.
static func launch_sound(right_side: bool) -> AudioStream:
	return sound("right_launch" if right_side else "left_launch")


## The impact sound of the barrel a rocket left: `sound_striker_hit_1` (right) / `hit_2` (left).
static func impact_sound(right_side: bool) -> AudioStream:
	return sound("right_impact" if right_side else "left_impact")


## A looping copy of a cached stream: [WeaponAssets] hands every stream out with looping off and shares it, so the loop
## flag goes on a copy.
static func looping_copy(stream: AudioStream) -> AudioStream:
	if stream == null:
		return null
	var copy: AudioStream = stream.duplicate() as AudioStream
	if copy is AudioStreamMP3:
		(copy as AudioStreamMP3).loop = true
	elif copy is AudioStreamWAV:
		(copy as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
	return copy


## The muzzle light's curve (PROVISIONAL, an orange flash of the lights the other turrets use: "calibration work against
## period footage"): 0.9 → 0 over 200 ms, 3 m reach.
static func muzzle_light() -> Dictionary:
	return {
		WeaponLight.KEY_DURATION_MS: 200,
		WeaponLight.KEY_INTENSITY_FROM: 0.9, WeaponLight.KEY_INTENSITY_TO: 0.0,
		WeaponLight.KEY_ATTENUATION_BEGIN_FROM: 0.5, WeaponLight.KEY_ATTENUATION_BEGIN_TO: 0.5,
		WeaponLight.KEY_ATTENUATION_END_FROM: 3.0, WeaponLight.KEY_ATTENUATION_END_TO: 1.0,
		WeaponLight.KEY_COLOR: Color8(255, 170, 70),
	}


## The explosion's light (PROVISIONAL): 1.2 → 0 over 600 ms, 9 m reach, warm orange.
static func explosion_light() -> Dictionary:
	return {
		WeaponLight.KEY_DURATION_MS: 600,
		WeaponLight.KEY_INTENSITY_FROM: 1.2, WeaponLight.KEY_INTENSITY_TO: 0.0,
		WeaponLight.KEY_ATTENUATION_BEGIN_FROM: 1.0, WeaponLight.KEY_ATTENUATION_BEGIN_TO: 1.0,
		WeaponLight.KEY_ATTENUATION_END_FROM: 9.0, WeaponLight.KEY_ATTENUATION_END_TO: 3.0,
		WeaponLight.KEY_COLOR: Color8(255, 150, 60),
	}


## Drops the cached mesh (a dev tool that repoints the data folder).
static func clear_cache() -> void:
	_rocket_mesh = null
	_mesh_missing = false
