class_name HitscanWeapon
extends Weapon
## The instant-fire gun: one sector-aimed ray, one hit, one explosion — smoky (docs/RSC_PORT_SPEC.md §3.2),
## and the template thunder ([SplashWeapon], §3.6) varies rather than replaces.
##
## MECHANICS are the RSC client's (spec §0.6 P-CLIENT): the smoky model `WP/smoky/Riqicuso.as` builds the weapon
## `WP/smoky/Fiwyge.as` with the shots-data `reload`, `WeaponForces(impact_force × 5e6, kickback × 5e6)`, the
## targeting `Qibakid(1e6 cm)` and the shots-data distance weakening (`Riqicuso.as:138-149`). The PRESENTATION is
## unchanged — `SmokySFXModel.as` of the TankiVerse client, the constants below (spec §0.4: visuals stay).
##
## The clock (`Fiwyge.as:97-118`): the shot goes off when the trigger is held, the weapon enabled and
## `now ≥ nextTime`; `nextTime = now + reload` is stamped BEFORE the shot resolves (`:124`), so a shot that finds
## nothing still costs a full reload; the HUD status is `1 − (nextTime − now)/reload`, capped at 1 (`:102-106`);
## `reset` makes the weapon ready at once (`:97-100`). That is [method Weapon.tick] / [method Weapon.get_indicator].
##
## One shot, in the RSC order (`Fiwyge.as:120-150`):
##   1. the gun frame is read (`:125`) and the kickback is applied at the **barrel origin**
##      (`addWorldForceScaled(hiwanu, direction, −kickback)`, `:126`; spec §3.1.7), then the shot effects
##      (`:127-128`) — the shooter is shoved whether or not the shot hits anything;
##   2. only when the turret is above ground ([method Weapon.is_turret_above_ground], `BattleUtils.cetyryju`,
##      `:130`; spec §3.1.3) does the sector targeting run ([method Weapon.auto_aim], spec §3.1.4); a turret in a
##      wall fires a plain `fire` with no hit (`:146-149`);
##   3. the explosion effects play at the hit (`:132`); a TANK takes `impact × W(t)` along the WINNING ray at the
##      hit point (`coeff = weakening.sygyta(distance)`, `tyvedyz(position, direction, impact × coeff)`,
##      `:133-137`) — `W` is the shots-data distance weakening of spec §1.7 ([method WeaponStats.weakening]) and
##      `t` the ray length from the barrel origin; the MAP takes the crater (`:140-144`).
##
## Critical hits are rolled by the server only (spec §4.2, O-W1). The RSC client draws a crit effect at the victim
## when the server's echo says so (`WP/smoky/Tujepeku.as:83-86` → `O/kevidery/Luga.as:104-111`); this port has no
## such effect yet — its size and frame rate are presentation data the spec does not supply (§0.4) — so nothing
## here draws one.
##
## The presentation constants below are `SmokySFXModel`'s own. They are constants and not data
## because they are code in the original too — a family that differs (thunder's 50 ms burst, twins'
## two barrels) overrides the small virtual methods at the bottom rather than editing a table.

# --- Shot presentation (SmokySFXModel.as:41-115) -----------------------------------------------

## `EXPLOSION_BASE_SIZE = 350` centimetres (SmokySFXModel.as:42): the explosion sprite is square and
## this wide. The original multiplies it by the weakening coefficient, which is 1 for every weapon
## in this build (docs/WEAPONS_SPEC.md §3, decision D-5).
const EXPLOSION_SIZE_M: float = 3.50
## `EXPLOSION_OFFSET_TO_CAMERA = 135` centimetres (SmokySFXModel.as:43): the sprite is pushed this
## far toward the camera every frame, so it is never buried in the wall it went off against.
const EXPLOSION_OFFSET_TO_CAMERA_M: float = 1.35
## The explosion sheet's cell, `getTextureAnimation(null, explosionTexture, 102, 102)`
## (SmokySFXModel.as:84) over the 512×512 `fire.png` — 25 frames, left to right then top to bottom.
const EXPLOSION_FRAME: Vector2i = Vector2i(102, 102)
## `animExpl.fps = 30` (SmokySFXModel.as:85): 25 frames at 30 fps is 833.33 ms of explosion.
const EXPLOSION_FPS: float = 30.0
## The muzzle flash: `graphicEffect.init(localMuzzlePosition, turret, material, 100, 60, 210)`
## (SmokySFXModel.as:104) — 100 ms, 60 cm across, 210 cm down the barrel.
const MUZZLE_FLASH_LIFE_MS: int = 100
const MUZZLE_FLASH_WIDTH_M: float = 0.60
const MUZZLE_FLASH_LENGTH_M: float = 2.10
## `SHOT_SOUND_VOLUME = 1` (SmokySFXModel.as:41). The gun report plays at the **turret mesh origin**,
## not at the muzzle (SmokySFXModel.as:99-102).
const SHOT_SOUND_VOLUME: float = 1.0
## The impact sound is created with a 100 ms playback delay (the last argument of
## `Sound3DEffect.create`, SmokySFXModel.as:114), so it lands after the flash rather than with it.
const IMPACT_SOUND_VOLUME: float = 1.0
const IMPACT_SOUND_DELAY_MS: int = 100
## `addDecal(hitPos, barrelOrigin, 250, decalMaterial)` (SmokyModel.as:139): a 250 cm crater, dropped
## only where the shot hit the map.
const DECAL_RADIUS_M: float = 2.50
## The explosion light stands this far toward the camera from the hit point (SmokySFXModel.as:144,
## 30 cm), for the same reason the sprite does.
const EXPLOSION_LIGHT_OFFSET_M: float = 0.30

## The sprite sheet of the explosion, resolved once per turret modification.
var _explosion_sheet: WeaponAssets.Sheet = null
## The muzzle-flash texture (`shot.png`).
var _muzzle_texture: Texture2D = null
## The crater texture, the one piece of weapon art that lives beside the ActionScript rather than on
## the resource server (docs/WEAPONS_SPEC.md §4).
var _decal_texture: Texture2D = null
var _shot_sound: AudioStream = null
var _impact_sound: AudioStream = null


## Resolves this modification's art. Everything is cached inside [WeaponAssets], so a turret swap
## costs a dictionary lookup and a missing data folder costs one warning and a silent weapon.
func _on_setup() -> void:
	_explosion_sheet = WeaponAssets.sheet(_asset_path("fire.png"), EXPLOSION_FRAME.x, EXPLOSION_FRAME.y, EXPLOSION_FPS)
	_muzzle_texture = WeaponAssets.texture(_asset_path("shot.png"))
	_decal_texture = WeaponAssets.decal_texture(_decal_path())
	_shot_sound = WeaponAssets.sound(_sound_path("shot"))
	_impact_sound = WeaponAssets.sound(_sound_path("explosion"))


## One shot (`WP/smoky/Fiwyge.as:120-150`). The reload gate has already run in [method Weapon.tick] and stamped
## the next ready time (`:124`).
func _fire_shot(now_ms: int) -> void:
	var index: int = _barrel_index()
	var origin: Vector3 = barrel_origin(index)
	var direction: Vector3 = gun_direction()

	# Step 1 — what the shooter feels and hears, before anything is resolved: the kickback at the BARREL ORIGIN
	# (`addWorldForceScaled(gela.hiwanu, gela.direction, −razo())`, Fiwyge.as:126), then the shot effects (:128).
	apply_kickback(index, true)
	_play_shot_effects(index)
	shot_fired.emit(origin, direction, index)

	# Step 2 — `cetyryju(body, gela) && jyhyjip(gela, result)` (Fiwyge.as:130): a turret inside a wall fires a plain
	# `fire` with no hit (:146-149), and the targeting is never asked.
	if not is_turret_above_ground(index):
		return
	var hit: WeaponTargetSystem.Hit = _trace(origin, direction)
	if hit == null:
		return

	# Step 3 — the explosion at the hit (:132), then what the target gets. A tank is pushed along the WINNING
	# ray, not the gun axis, with the impact scaled by the distance weakening of the ray length:
	# `coeff = weakening.sygyta(distance)`, `tank.tyvedyz(position, direction, rokakop() × coeff)` (:136-137). The
	# damage is the server's (spec §0.6 P-SERVER); the amount reported here is only the client stand-in, the roll
	# scaled by the same `W(t)` the server applies (spec §4.2, crits excluded — they are the server's).
	_play_impact_effects(hit)
	if hit.victim != null:
		var coeff: float = stats.weakening(hit.distance)
		apply_impulse_coeff(hit.victim, hit.point, hit.direction, stats.impact_coeff * coeff)
		damage_dealt.emit(hit.victim, stats.roll_damage() * coeff, hit.point)
	elif _decal_texture != null and _field != null:
		WeaponDecal.drop(_field, hit.point, hit.normal, DECAL_RADIUS_M, _decal_texture, true)
	target_hit.emit(hit.point, hit.normal, hit.victim, hit.distance)


## The RSC sector auto-aim of smoky and thunder — `new Qibakid(owner, weapon, 1e6 cm)` (`WP/smoky/Riqicuso.as:49,143`;
## thunder `O/jihadufef/Mihadiwo.as:47,96`), i.e. [method Weapon.auto_aim] from this weapon's barrel, scored from the
## shooter's own side ([method Weapon.aim_team]; the evaluators of spec §3.1.4: `Kavem` / `Nubiwywyg` / `Lib` with
## `fullDist = max_damage_radius`, `Jig.as:26,36-39`), and read the way `Nypufejo.setResult` reads it
## (`O/mobakobup/Nypufejo.as:27-46`): the hit is `Sib.dopuneq` — the map hit that ended the winning line, else its
## tank hit (`TG/Sib.as:67-74`) — with the winning direction and the ray length `t` from the barrel origin. Null when
## the winning line met nothing (`Sib.mosylejib`, `:46-49`), which is the plain `fire` of `Fiwyge.as:146-149`.
##
## [param _origin] and [param _direction] are the barrel origin and the gun axis the shot was announced with; the
## targeting reads the same frame itself ([method Weapon.gun_frame]), so they are not read here (they bounded the
## removed smoke tunnel of a miss; the signature stays the one every subclass and caller uses).
func _trace(_origin: Vector3, _direction: Vector3) -> WeaponTargetSystem.Hit:
	if _tank == null or not _tank.is_inside_tree():
		return null
	var hit: WeaponTargetSystem.Hit = null
	var result: WeaponTargetSystem.Result = auto_aim(_barrel_index())
	if result != null:
		hit = result.first()
		if hit != null:
			hit.direction = result.direction
	return hit


## The muzzle flash, the muzzle light and the gun report.
func _play_shot_effects(index: int) -> void:
	var parent: Node3D = _effect_parent()
	if _muzzle_texture != null:
		# The flash is anchored to the TURRET, not to the field: it lives 100 ms and must follow the
		# barrel for every one of them (PlaneMuzzleFlashEffect keeps its turret reference too).
		MuzzleFlash.play(_turret, _tank.get_muzzle_local(index), MUZZLE_FLASH_WIDTH_M,
			MUZZLE_FLASH_LENGTH_M, MUZZLE_FLASH_LIFE_MS, _muzzle_texture)
	var muzzle_light: Dictionary = WeaponLights.animation(_light_id("muzzle"))
	if not muzzle_light.is_empty() and parent != null:
		WeaponLight.play(parent, muzzle_light, muzzle_transform(index).origin, _turret,
			_tank.get_muzzle_local(index))
	if _shot_sound != null and parent != null:
		WeaponAudio.play_3d(parent, _shot_sound, _turret.global_position, SHOT_SOUND_VOLUME, 0)


## The explosion sprite, its light and the impact report, at the point the shot resolved onto.
func _play_impact_effects(hit: WeaponTargetSystem.Hit) -> void:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	if _explosion_sheet != null:
		# blendMode "normal": `explosion.init(…)` passes no blend (SmokySFXModel.as:124), so
		# AnimatedSpriteEffectNew.as:28's default holds (docs/WEAPONS_SPEC.md §4.3).
		BillboardSheet.play(parent, _explosion_sheet, hit.point, EXPLOSION_SIZE_M,
			EXPLOSION_OFFSET_TO_CAMERA_M, false)
	var explosion_light: Dictionary = WeaponLights.animation(_light_id("explosion"))
	if not explosion_light.is_empty():
		WeaponLight.play(parent, explosion_light, _toward_camera(hit.point, EXPLOSION_LIGHT_OFFSET_M),
			null, Vector3.ZERO)
	if _impact_sound != null:
		WeaponAudio.play_3d(parent, _impact_sound, hit.point, IMPACT_SOUND_VOLUME, IMPACT_SOUND_DELAY_MS)


# --- The small overridable bits ----------------------------------------------------------------

## Which barrel fires. Smoky has one and `currBarrel` is never incremented (WeaponCommonModel.as);
## twins alternates, which is the whole of its override.
func _barrel_index() -> int:
	return 0


## `turret/<asset id>/m<N>/<file>` under the weapons data folder.
func _asset_path(file_name: String) -> String:
	return ShotEffects.legacy_path(stats.turret_id, shot_effect_id, file_name, "turret/%s/m%d/%s" % [stats.asset_id, stats.art_modification, file_name])


## The shot and impact sounds. They sit one level above the modification folders, because every
## modification shares them (`turret/smoky/smoky_shot.mp3`, `smoky_exp.mp3`, named `smoky_shot` and
## `smoky_exp` in manifests/resourceSound.json:93-99).
func _sound_path(event: String) -> String:
	var suffix: String = "shot" if event == "shot" else "exp"
	return "turret/%s/%s_%s.mp3" % [stats.asset_id, stats.asset_id, suffix]


## The crater PNG, relative to the decal folder. Each weapon `[Embed]`s its own next to its
## ActionScript (`gun/SmokyModel_DECAL.as:6-7`).
func _decal_path() -> String:
	return "gun/SmokyModel_DECAL.png"


## The `sfx_data.json` key for one of this turret's light animations: `<turret>_m<N>_<event>`,
## exactly as `LightDataManager` keys them.
func _light_id(event: String) -> String:
	return ShotEffects.event_light(stats.turret_id, shot_effect_id, event, "%s_m%d_%s" % [stats.asset_id, stats.art_modification, event])


## Where a world-space effect goes: the battle's [WeaponField], or — in a dev tool that built a tank
## with no field in the tree — the tank's own parent, which is the nearest node that does not turn
## with the turret.
func _effect_parent() -> Node3D:
	if _field != null and is_instance_valid(_field):
		return _field
	_field = WeaponField.for_node(self)
	if _field != null:
		return _field
	if _tank != null and _tank.get_parent() is Node3D:
		return _tank.get_parent() as Node3D
	return _tank


## [param point] pushed [param distance] metres toward the active camera — the original's
## `StaticObject3DPositionProvider`, which does the same every frame for the sprite itself.
func _toward_camera(point: Vector3, distance: float) -> Vector3:
	var parent: Node3D = _effect_parent()
	var field: WeaponField = parent as WeaponField
	var camera: Camera3D = field.active_camera() if field != null else null
	if camera == null and is_inside_tree():
		camera = get_viewport().get_camera_3d()
	if camera == null:
		return point
	return point + (camera.global_position - point).normalized() * distance
