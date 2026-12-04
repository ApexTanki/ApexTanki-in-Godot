class_name MineAssets
extends RefCounted
## Where the mine's art and sounds come from (docs/MINES_SPEC.md "Assets"; owner request of 2026-09-24: TankiVerse
## parity, DECISIONS P6, SUPPLIES_SPEC D32).
##
## Everything but the crater is read at run time from the TankiVerse resource folder, the configured
## `[game] weapons/data_folder` the battle already reads the CTF / CP pedestals, the weapon sprites and their sounds from
## ([WeaponAssets]) — `resourceserver-main/mines/`, the files `ServerBattleMinesModel.as:31` names through the manifests
## (research supplies_mines §1.6): the four team textures, the two explosion sheets, the three sounds and the model. A
## machine without that folder gets no mine model, sprite or sound — warned once by [WeaponAssets], never a made-up
## stand-in. The crater (`BattleMinesModel_DECAL.png`, embedded in the reference client and absent from the resource
## server) is a copy in `res://assets/tankiverse/mines/` (see its README).
##
## Nothing here caches a GPU object in a static member: the model is parsed per [MineField] (a 3.5 KB file, once per
## battle) and the textures / sheets / sounds sit in [WeaponAssets]' own caches, which that class releases.

## `mines/model/mine.3ds` (resourceModels.json:512-515, `modelId_mine`).
const MODEL_PATH: String = "mines/model/mine.3ds"
## The four textures by owner colour (resourceImages.json:5650-5673): `redMineTexture_mine`, `blueMineTexture`,
## `friendlyMineTexture_mine` (green), `enemyMineTexture` (yellow).
const TEXTURE_PATHS: Dictionary = {
	"red": "mines/mine_red.jpg",
	"blue": "mines/mine_blue.jpg",
	"green": "mines/mine_green.jpg",
	"yellow": "mines/mine_yellow.jpg",
}
## `mainExplosionTextureId_mine`: 6900 × 250, cut `MAIN_EXPLOSION_FRAME_WIDTH = 300` wide and the texture's full height
## (BattleMinesModel.as:66, getExplosionMaterialSequence :540-557) → 23 frames of 300 × 250, at `mine_main_fps` 30 (:71).
const MAIN_EXPLOSION_PATH: String = "mines/main_explosion.png"
const MAIN_EXPLOSION_FRAME: Vector2i = Vector2i(300, 250)
## `idleExplosionTexture_mine`: 3000 × 100 cut `IDLE_EXPLOSION_FRAME_WIDTH = 100` (:67) → 30 frames of 100 × 100 at
## `mine_idle_fps` 30 (:72).
const IDLE_EXPLOSION_PATH: String = "mines/idle_explosion.png"
const IDLE_EXPLOSION_FRAME: Vector2i = Vector2i(100, 100)
const EXPLOSION_FPS: float = 30.0
## `activationSound_mine`, `deactivationSound_mine`, `explosionSound_mine` (resourceSound.json:172-183).
const SOUND_ARMED_PATH: String = "mines/mine_activation.mp3"
const SOUND_REMOVED_PATH: String = "mines/mine_deactivation.mp3"
const SOUND_EXPLOSION_PATH: String = "mines/mine_explosion.mp3"
## The crater, copied from client-main (`BattleMinesModel_DECAL`, BattleMinesModel.as:73, :115).
const DECAL_PATH: String = "res://assets/tankiverse/mines/mine_decal.png"


## The mine model as a mesh (metres, Godot axes), or null when the file is not on this machine or does not parse. Parsed
## on every call: the caller keeps it for its battle.
static func load_mesh() -> ArrayMesh:
	var file: String = WeaponAssets.data_folder().path_join(MODEL_PATH)
	if not FileAccess.file_exists(file):
		push_warning("MineAssets: %s is missing; mines are drawn without a model." % file)
		return null
	var report: MapLoadReport = MapLoadReport.new()
	var model: Model3DS = Model3DS.parse(FileAccess.get_file_as_bytes(file), MODEL_PATH, report)
	if model == null:
		push_warning("MineAssets: %s does not parse; mines are drawn without a model." % file)
		return null
	# The material is the mine's own (per mine, [ProximityMine]); the mesh carries none.
	return BonusAssets.build_textured_model(model, null, MODEL_PATH)


## The texture of a mine of [param colour] ("red" | "blue" | "green" | "yellow"), or null.
static func texture(colour: String) -> Texture2D:
	return WeaponAssets.texture(str(TEXTURE_PATHS.get(colour, TEXTURE_PATHS["yellow"])))


static func main_explosion() -> WeaponAssets.Sheet:
	return WeaponAssets.sheet(MAIN_EXPLOSION_PATH, MAIN_EXPLOSION_FRAME.x, MAIN_EXPLOSION_FRAME.y, EXPLOSION_FPS)


static func idle_explosion() -> WeaponAssets.Sheet:
	return WeaponAssets.sheet(IDLE_EXPLOSION_PATH, IDLE_EXPLOSION_FRAME.x, IDLE_EXPLOSION_FRAME.y, EXPLOSION_FPS)


static func armed_sound() -> AudioStream:
	return WeaponAssets.sound(SOUND_ARMED_PATH)


static func removed_sound() -> AudioStream:
	return WeaponAssets.sound(SOUND_REMOVED_PATH)


static func explosion_sound() -> AudioStream:
	return WeaponAssets.sound(SOUND_EXPLOSION_PATH)


## The crater texture, or null when the copy is missing (a broken checkout).
static func decal() -> Texture2D:
	if not ResourceLoader.exists(DECAL_PATH):
		push_warning("MineAssets: %s is missing; mine explosions leave no crater." % DECAL_PATH)
		return null
	return load(DECAL_PATH) as Texture2D
