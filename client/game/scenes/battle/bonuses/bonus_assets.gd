class_name BonusAssets
extends RefCounted
## The original game's drop-zone art, read at runtime from the owner's extracted client data
## (docs/DROP_ZONES_SPEC.md §1). Nothing is copied into res://: the folder is the [game]
## bonuses/data_folder setting, exactly as the maps, the skyboxes and the tank models are read
## (docs/ARCHITECTURE.md "[game]").
##
## What that folder holds, and what each piece is used for:
##   bonuses.json                the light colour and the lifetime of every bonus kind
##   <kind>/object.3ds + box.jpg the crate that falls (five kinds: medkit, armor, damage, nitro,
##                               gold) — now only the FALLBACK: the crates are drawn from the
##                               classic HD folder first (SETTING_CLASSIC_FOLDER, all five kinds),
##                               then from the owner's reload-resources pack (SETTING_MODEL_FOLDER)
##   para/, para_in/             the parachute canopy and its inner face, with their own JPEGs
##   regions/<name>.png          the drop-zone decal painted on the ground under a bonus region —
##                               the five icons the owner asked for
##   ../sounds/bonus.mp3         the pickup sound (the sounds folder is a sibling of this one)
##
## The map JSON names a bonus by its own spelling (`health`, `double_armor`, `double_damage`,
## `nitro`, `gold` — MapData "bonuses"), and the art folders and the decals use two other spellings
## again. [constant TYPES] is the one table that ties the three together, so every other script only
## ever deals with the map's name.
##
## The crystal box is not in this table either (owner request of 2026-09-24: TankiVerse parity, DECISIONS X1): MapData still
## drops a region's `crystal` type on load, so no client-side zone ever drops one. Since the owner request of 2026-11-04 (the
## Christmas map: "crystal boxes must fall every 15 seconds in the zones outlined in blue … 10 crystals each") the SERVER drops it
## as the wire kind [constant KIND_CRYSTAL], each box at its own random point with no ground icon; its model is the owner's
## classic "10 crystals" crate (`crystal_10/object.3ds` + `box.jpg`). The old `crystal/` folder and `regions/crystal.png` go unused.
##
## The other kind outside that table is the container (owner request of 2026-10-14, [constant KIND_CONTAINER]): the server
## drops it like a gold box (announced, then dropped into a gold region, at random one or the other), no map names it, and its
## model is the owner's own `container/object.3ds` + `box.jpg`.
##
## Everything is cached statically and shared by every drop zone of every battle;
## [method clear_cache] releases it the way MapLoader.clear_asset_cache() releases prop libraries.

const DATA_FOLDER_SETTING: String = "game/bonuses/data_folder"
const CONFIG_FILE: String = "bonuses.json"
const MODEL_FILE: String = "object.3ds"
## The pictures' decoder and the packed-file reader every reader of game data shares (pictures decoded by content: PNG,
## JPEG, WebP, BMP, DDS; a file the release's pack holds ZSTD-wrapped is found as <path>.zst).
const GameDataImage: GDScript = preload("res://scenes/battle/map/game_data_image.gd")
const GameDataFile: GDScript = preload("res://scenes/battle/map/game_data_file.gd")
const BOX_TEXTURE_FILE: String = "box.jpg"
const REGIONS_FOLDER: String = "regions"
const SOUNDS_FOLDER: String = "sounds"
const PICKUP_SOUND_FILE: String = "bonus.mp3"
## The parachute is two separate models: the canopy seen from outside and the inner face seen from
## below, each with its own texture. They are the SAME 60 triangles wound opposite ways, and the
## original draws both, each one-sided (ORIG `Parachute.as:18-24`), which is why a bonus overhead
## shows its dark lining from below and its light canopy from outside — see [method _make_material].
const PARACHUTE_FOLDERS: Array[String] = ["para", "para_in"]
const PARACHUTE_TEXTURES: Array[String] = ["para.jpg", "para_in.jpg"]
## The cord texture (the original's resource 1000065, `image.jpg` + `alpha.jpg` combined into one
## PNG). It has no model of its own, and it is NOT an atlas to cut a strand out of: the original
## stretches the whole 100 x 100 file over each of the twelve triangles of the cord cone, because the
## file is transparent everywhere except its left column and its top and bottom rows. A triangle's
## left edge is therefore one rope and its bottom edge is the next one — see [BonusCords].
const CORDS_TEXTURE_FILE: String = "cords.png"

## Tanki models are in centimetres, as everywhere else (TankiSpace).
const UNITS_TO_METERS: float = 0.01
## Fallbacks used when bonuses.json cannot be read; the values are that file's own.
const DEFAULT_LIGHT_COLOR: Color = Color(1.0, 1.0, 1.0)
const DEFAULT_LIFETIME_SECONDS: float = 30.0
## [b]Owner request, not the original's number — OFFLINE preview only now.[/b] The four supplies live 30 s in
## `bonuses.json`, and on this game's maps that was not long enough to drive to one: crates were going before players
## could reach them. Every kind the JSON gives a short life waits this long instead. ONLINE a crate's life is the
## server's `lifetimeMs` (the reference's 9 999 000 − 1 250 = 9 997 750 ms: it stays until it is taken,
## BonusesSpawnService.java:190-191), set by [method BonusBox.set_server_driven] — the 45 s existed because the old
## client-side crates vanished before players arrived (owner request of 2026-09-24: TankiVerse parity;
## docs/SUPPLIES_SPEC.md D2, docs/DROP_ZONES_SPEC.md §3.2).
const SUPPLY_LIFETIME_SECONDS: float = 45.0
## Above this the JSON's own number is kept as it is, because a lifetime that long is already the
## data saying "this one stays": a gold box waits 8 h.
const LONG_LIFETIME_THRESHOLD_SECONDS: float = 60.0
## bonuses.json gives the light an attenuation end in Tanki units (500 = 5 m for every kind).
const DEFAULT_LIGHT_RANGE_METERS: float = 5.0
## Multiplies the JSON's `intensity` (1 for every kind) into a Godot light energy. Picked so the
## crate glows in its own colour at night without washing out its faces in daylight.
const LIGHT_ENERGY_SCALE: float = 2.0

## Below these a keyframer rotation key is treated as no rotation (TankParts uses the same bounds).
const DEGENERATE_FRAME_EPSILON: float = 1e-8
const SMOOTH_GROUP_BITS: int = 32
const NORMAL_WELD_UNITS: float = 0.01

## Map bonus type -> where its art lives and what it does.
##   folder  the art folder, which is also its key in bonuses.json
##   region  the decal file below regions/
##   supply  the garage supply whose effect it grants (GARAGE_SPEC §1), "" for the gold box, which
##           pays out instead
##   hd      the HD crate's folder in the owner's reload-resources pack (see SETTING_MODEL_FOLDER),
##           drawn when the kind has no classic HD crate; the low-poly `folder` model above is the
##           fallback of both
##   classic the roughness of the classic HD crate (see SETTING_CLASSIC_FOLDER), which is drawn
##           first when present; a kind without this key has none
##   server  true for the ANNOUNCED kind — the gold box, whose zone is hidden until it is announced. In the
##           reference the SERVER announces it and drops it into the first free gold region
##           (BonusesSpawnService.java:199-217), and the gold drop-zone icon exists only from that
##           announcement until the pickup (`create_graffiti` :231-234, `remove_graffiti`
##           BonusTakeModel.java:55; the on-join `displayAllDroppzones` :262-342 sends only the four
##           supplies). A region of this kind gets a zone of its own with its icon hidden, which waits
##           to be told (ServerBonusField online; BonusField.show_gold_zone_icon / drop_gold_box for the
##           offline tools) — DECISIONS X1/X2. The four supply crates are the server's too since the
##           supplies rebuild (docs/SUPPLIES_SPEC.md §4.5), but their zones show their icons for good.
const TYPES: Dictionary = {
	"health": { "folder": "medkit", "region": "repair_kit", "supply": "repair_kit", "hd": "bonus_repair_kit_hd", "classic": 0.78 },
	"double_armor": { "folder": "armor", "region": "double_armor", "supply": "double_armor", "hd": "bonus_boosted_armor_hd", "classic": 0.78 },
	"double_damage": { "folder": "damage", "region": "double_damage", "supply": "double_damage", "hd": "bonus_boosted_damage_hd", "classic": 0.78 },
	"nitro": { "folder": "nitro", "region": "speed_boost", "supply": "nitro", "hd": "bonus_speed_boost_hd", "classic": 0.78 },
	"gold": { "folder": "gold", "region": "gold", "supply": "", "hd": "bonus_gold_hd", "classic": 0.42, "server": true },
}

# --- The classic HD crates (owner request, 2026-09-24) -------------------------------------------
## The owner's own 256 px textures of the release-284 crates (the wooden supply boxes and the
## "1000" gold box) rebuilt at 2048 px in Blender, on the same models with a 1.8 cm / 0.8 cm bevel
## added to their edges: `<folder>/crate.glb` + `albedo.png` + `normal.png` under this setting, each
## texture with the pre-compressed `.dds` twin the game loads first (`albedo.dds`, `normal.dds`; see
## [method _get_hd_texture]).
## Like every other piece of original art the folder is game data beside the project (client/gamedata)
## (docs/DROP_ZONES_SPEC.md §1), and its README records how each texture was rebuilt. The roughness
## per kind is the TYPES "classic" value — the one the Blender material uses: bare wood 0.78, the
## polished gold 0.42.
const SETTING_CLASSIC_FOLDER: String = "game/bonuses/classic_hd_folder"
const DEFAULT_CLASSIC_FOLDER: String = ""
const CLASSIC_MODEL_FILE: String = "crate.glb"
const CLASSIC_ALBEDO_FILE: String = "albedo.png"
const CLASSIC_NORMAL_FILE: String = "normal.png"

# --- The HD crates (owner request) ---------------------------------------------------------------
## The crates are drawn from the owner's reload-resources pack instead of the extracted 2017 client's
## own art. The originals are 582-byte `.3ds` boxes with a 12 KB texture; the pack's `*_hd` folders
## are 19–26 KB models with 65–83 KB textures, and they are what the modern game shows.
##
## SAME [game] SETTING as VegetationModels reads — it is the same pack, and there is one folder
## setting for it rather than one per thing that uses it. Declared here as well rather than reached
## for through that class, because the two have nothing else to do with each other.
const SETTING_MODEL_FOLDER: String = "game/models/reload_folder"
const DEFAULT_MODEL_FOLDER: String = ""
## The pack names every crate texture `bonus.jpg`; the extracted client called it `box.jpg`. Each
## folder's `images.xml` says so, and it is the same single-entry file for all six.
const HD_TEXTURE_FILE: String = "bonus.jpg"

# --- The container (owner request of 2026-10-14) -----------------------------------------------
## The sixth thing that falls: a container, dropped by the server in the gold box's place (at each fund trigger it picks at
## random one or the other, and announces either with the same siren) beside the four supplies
## (docs/DROP_ZONES_SPEC.md §11). It is a WIRE kind, not one of the map's: no region of a map file names it (the
## server drops it into regions that list `gold`), so it is deliberately not in [constant TYPES] — that table stays
## FlashTanki's five map kinds and `known_types()` the list a map may name. Its model is the owner's own 3DS,
## `<data folder>/container/object.3ds` (the file name [constant MODEL_FILE] every bonus uses) with its `box.jpg`
## ([constant BOX_TEXTURE_FILE]), read by the same loader as every other bonus model, exactly as the Halloween pumpkin is.
## Since 2026-11-06 that is the detailed New Year container (1.86 x 1.21 x 1.59 m, string lights, one 2048 px atlas; not a
## cube, so [method _chamfered] leaves it as built). It is shown on every map, whatever its theme.
const KIND_CONTAINER: String = "container"
const CONTAINER_FOLDER: String = "container"
## The 1.5 m cube of the supply crates and of the server's pickup box (`CrateHalfSizeMetres` 0.75, and so
## [constant BonusCrate.HALF_SIZE]); the owner's model is exactly that (150 units), so its base needs no lowering — it is
## still measured and lowered by the same rule as the pumpkin, which is how a model of another height would stand.
## The number is also the edge of the fallback cube.
const CONTAINER_EDGE: float = 1.5
## How deep every edge and corner of the container is cut, as a share of its half edge (owner request of 2026-10-14: "the
## container must have rounded cuts at its corners, like the gold box has"). MEASURED on the classic HD gold box
## (`bonus_classic_hd/gold/crate.glb`, plain skin, 1.5332 m, half edge h = 0.7666 m) by rays through its triangles: its
## faces are flat out to 0.6045 m from their centre, then a 45 degree flat chamfer (z = 1.3711 - x) runs to the neighbouring
## face, so each edge is cut 0.1621 m deep in both faces (d = 0.2115 h, 10.6 % of the side); its corners are flat triangles
## through the three faces' corner points (x + y + z = 1.9756 = 3 x 0.6045 + d); a 0.8 cm, two-segment rounding at the rim
## of each face is the only curve. That is 6 + 12 + 8 = 26 flat facets with hardened normals, 24 vertices (every
## permutation of (+-0.6045, +-0.6045, +-0.7666)). The container is cut the same way, flat facets and the same share,
## by [method _chamfered]; the rim's 0.8 cm rounding (0.5 % of the side) is not copied.
const CONTAINER_CHAMFER_SHARE: float = 0.2115
## Rusty, worn metal: matt-ish, a quarter metallic. The factory art already carries its own highlights.
const CONTAINER_ROUGHNESS: float = 0.6
const CONTAINER_METALLIC: float = 0.25
## The pumpkin faces glow a little on a dark map: the texture itself, at this strength (a lit crate would otherwise be
## a black square at night). A fraction of the albedo, never a lamp.
const CONTAINER_EMISSION_ENERGY: float = 0.5
## The glow of the OmniLight3D over a container and the colour its dissolve crumbles in: the pumpkin's orange.
const CONTAINER_LIGHT_COLOR: Color = Color8(0xFF, 0x8C, 0x1A)
## What the cube is when `object.3ds` or `box.jpg` is not there: a plain cube of dark metal that glows orange, so a
## container is still seen (and the battle is never stopped).
const CONTAINER_FALLBACK_ALBEDO: Color = Color(0.14, 0.13, 0.12)
const CONTAINER_FALLBACK_EMISSION: Color = Color(1.0, 0.42, 0.04)
const CONTAINER_FALLBACK_EMISSION_ENERGY: float = 0.4

# --- The crystal box (owner request of 2026-11-04) ---------------------------------------------
## The crystal box of the Christmas map's blue-outlined zones ("crystal boxes must fall every 15 seconds … 10 crystals each, not
## 1000; do not touch the gold boxes"). Like the container it is a WIRE kind and not one of [constant TYPES]: the server drops it
## (`battle.bonus.spawned` kind `crystal`, a crate-sized region of its own at a random point of the zone, ServerBonusField), no
## client-side zone does. The model is the owner's own classic crate, `<data folder>/crystal_10/object.3ds` — the 1.5 m cube of
## the BoxViewer (`BoxViewer/data/models/box.3ds`) — with the "10 crystals" texture (`textures/crystals/10Kr.jpg`) as its
## `box.jpg`, built like the container ([method _crystal_mesh]): no HD crate, no fallback chain. Its light and its life are
## bonuses.json's own "crystal" block (0x42AAFF, 900 000 ms), read through [constant CRYSTAL_ENTRY].
const KIND_CRYSTAL: String = "crystal"
const CRYSTAL_FOLDER: String = "crystal_10"
## What [method _type_entry] answers for [constant KIND_CRYSTAL]: its bonuses.json block is "crystal", and it is no supply and
## no announced kind. Not in [constant TYPES], so [method has_type] stays false for it.
const CRYSTAL_ENTRY: Dictionary = { "folder": "crystal", "region": "crystal", "supply": "" }

# --- Seasonal skins (owner request of 2026-10-14) ----------------------------------------------
## A battle can dress its bonuses in a seasonal skin: [constant SKIN_NONE] is the plain art above,
## [constant SKIN_HALLOWEEN] is the Halloween one, which [BattleScreen] selects for the Halloween maps
## ([method MapAmbience.is_halloween_map]) with [method set_skin] before any crate is built. What it
## replaces, kind by kind:
##
##   * the GOLD BOX becomes the original's Halloween pumpkin - `pumpkin.3ds` with `22_10_Halloween_3000Kr.jpg`,
##     the pair ProTLVK's BoxViewer lists for it (BoxViewer/config.xml, the "golds" block). The model is
##     1.97 x 1.68 x 2.08 m, wider than the 1.5 m cube, with its own origin 8 cm above its base, so the
##     mesh is lowered until its base rests on the crate's floor (-0.75 m) and the pumpkin stands on the
##     ground exactly where the cube would have;
##   * the PARACHUTE's two canopy textures become `para_halloween.jpg` / `para_in_halloween.jpg`
##     (the original's canopy rebuilt in orange and black with the spider-web pattern, built by
##     tools/build_halloween_bonus_art.gd; no original Halloween canopy exists on this machine);
##   * the CORDS become the original's `textures/cords/halloween.png` (the cobweb), as `cords_halloween.png`;
##   * the gold DROP ZONE's ground picture becomes the Halloween event's jack-o'-lantern (`regions/gold_halloween.png`),
##     and the gold SIREN BattleNotifications plays is the Halloween one (`assets/sfx/gold_siren_halloween.mp3`).
##
## The supply crates keep their classic HD wood in every skin: the original's Halloween supply skins
## (`MK_23_10_Halloween.jpg` and kin) are 240 px textures of the 3DS box, which the 2048 px HD crates
## replace, and the owner asked for the gold box alone.
## Every file is optional: a missing one falls back to the plain art of its kind, so a build without
## the skin's folder draws what it drew before.
const SKIN_NONE: String = ""
const SKIN_HALLOWEEN: String = "halloween"
const HALLOWEEN_GOLD_FOLDER: String = "gold_pumpkin"
const HALLOWEEN_GOLD_TEXTURE: String = "box.png"
const HALLOWEEN_PARACHUTE_TEXTURES: Array[String] = ["para_halloween.jpg", "para_in_halloween.jpg"]
const HALLOWEEN_CORDS_FILE: String = "cords_halloween.png"
## The gold drop zone's ground picture on a Halloween map: the original's Halloween event texture (a jack-o'-lantern in a
## frame of bones, 100 x 100) in place of the diamond, under regions/ (owner request of 2026-10-14).
const HALLOWEEN_GOLD_REGION_FILE: String = "gold_halloween.png"
## The crate's floor in its own space: a crate's centre stands HALF_SIZE (0.75 m) over the ground.
## Written out here because BonusCrate reads this class, and the two should not read each other.
const CRATE_FLOOR_Y: float = -0.75

## The skin in force, set per battle by [method set_skin].
static var _skin: String = SKIN_NONE

## Cache key ("box|nitro", "para|0") -> ArrayMesh, or null when the files are missing.
static var _meshes: Dictionary = {}
## Absolute file path -> ImageTexture, or null when the file is missing or undecodable.
static var _textures: Dictionary = {}
## bonuses.json, parsed once; {} until the first read, and left {} when the file cannot be read.
static var _config: Dictionary = {}
## Data folder _config was read from ("" = not read yet), so a tool that repoints the folder re-reads.
static var _config_root: String = ""
## The pickup sound, decoded once.
static var _pickup_sound: AudioStreamMP3 = null
## The parachute cords' material, built once from the strand column of cords.png.
static var _cords_material: StandardMaterial3D = null
## Set by the dev tools to read another data folder than the project setting's.
static var _data_folder_override: String = ""
## The same, for the reload-resources pack the HD crates come from.
static var _model_folder_override: String = ""
## The same, for the classic HD crates.
static var _classic_folder_override: String = ""


## The owner's bonus art folder: the [game] bonuses/data_folder setting, or the tools' override.
static func data_folder() -> String:
	if not _data_folder_override.is_empty():
		return _data_folder_override
	return String(ProjectSettings.get_setting(DATA_FOLDER_SETTING, ""))


## Points the loader at another data folder (dev tools only). Drops the cache, which would otherwise
## keep handing out meshes and textures built from the previous folder.
static func set_data_folder(folder_path: String) -> void:
	if _data_folder_override == folder_path:
		return
	_data_folder_override = folder_path
	clear_cache()


## True when [param bonus_type] is one of the five kinds the map data and this table both know.
static func has_type(bonus_type: String) -> bool:
	return TYPES.has(bonus_type.strip_edges().to_lower())


## True for every kind the server can drop and this build can draw: the map's five ([method has_type]) and the
## container ([constant KIND_CONTAINER]) and the crystal box ([constant KIND_CRYSTAL]), which no map's drop zone names.
static func has_kind(kind: String) -> bool:
	var lower: String = kind.strip_edges().to_lower()
	return has_type(lower) or lower == KIND_CONTAINER or lower == KIND_CRYSTAL


## True for the kind a drop zone never drops on a timer of its own — the gold box (TYPES `server`).
static func is_server_driven(bonus_type: String) -> bool:
	return bool(_type_entry(bonus_type).get("server", false))


## The map's bonus types this build can draw, in TYPES order. Anything else a map names is dropped
## by BonusField with one warning, rather than spawning a crate with no model.
static func known_types() -> PackedStringArray:
	var names: PackedStringArray = PackedStringArray()
	for bonus_type: String in TYPES:
		names.append(bonus_type)
	return names


## The seasonal skin in force ([constant SKIN_NONE] or [constant SKIN_HALLOWEEN]).
static func skin() -> String:
	return _skin


## Dresses this battle's bonuses in [param skin_name] ([constant SKIN_NONE] for the plain art). The
## caches hold one skin's art at a time, so a change drops them; calling it with the skin already in
## force is free, which is what makes it safe to call at the start of every battle.
static func set_skin(skin_name: String) -> void:
	var wanted: String = skin_name if skin_name == SKIN_HALLOWEEN else SKIN_NONE
	if wanted == _skin:
		return
	_skin = wanted
	clear_cache()


## The crate of [param bonus_type]: the classic HD crate when this kind has one and its folder is on
## this machine, else the HD model from the owner's reload-resources pack, else — when neither is —
## the extracted client's own low-poly box. Null when none is readable, and [BonusBox] then drops a
## crate with no mesh rather than failing the map.
##
## The fallbacks are deliberate and not dead code: both HD sources are game data outside the Godot
## project (client/gamedata), exactly like the map and tank data, so a build without them has to keep working.
static func box_mesh(bonus_type: String) -> ArrayMesh:
	if bonus_type.strip_edges().to_lower() == KIND_CONTAINER:
		return _container_mesh()
	if bonus_type.strip_edges().to_lower() == KIND_CRYSTAL:
		return _crystal_mesh()
	var entry: Dictionary = _type_entry(bonus_type)
	if entry.is_empty():
		return null
	if _skin == SKIN_HALLOWEEN and String(entry["folder"]) == "gold":
		var pumpkin: ArrayMesh = _halloween_gold_mesh()
		if pumpkin != null:
			return pumpkin
	if entry.has("classic"):
		var classic: ArrayMesh = _classic_mesh(String(entry["folder"]), float(entry["classic"]))
		if classic != null:
			return classic
	var hd_name: String = String(entry.get("hd", ""))
	if not hd_name.is_empty():
		var hd_mesh: ArrayMesh = _model_mesh("hd|" + hd_name, model_folder().path_join(hd_name),
			HD_TEXTURE_FILE, false)
		if hd_mesh != null:
			return hd_mesh
	var folder: String = String(entry["folder"])
	return _model_mesh("box|" + folder, data_folder().path_join(folder), BOX_TEXTURE_FILE, true)


## The reload-resources `models` folder the HD crates come from ([constant SETTING_MODEL_FOLDER]),
## or the dev tools' override.
static func model_folder() -> String:
	if not _model_folder_override.is_empty():
		return _model_folder_override
	return str(ProjectSettings.get_setting(SETTING_MODEL_FOLDER, DEFAULT_MODEL_FOLDER))


## Points the HD crates at another pack folder (dev tools only), the twin of [method set_data_folder].
## Passing a folder that does not exist is how tools/bonus_check.gd renders the A/B against the
## extracted client's own low-poly crates — it is the only way to see the fallback, which every
## machine without the pack gets.
static func set_model_folder(folder_path: String) -> void:
	if _model_folder_override == folder_path:
		return
	_model_folder_override = folder_path
	clear_cache()


## The classic HD crates' folder ([constant SETTING_CLASSIC_FOLDER]), or the dev tools' override.
static func classic_folder() -> String:
	if not _classic_folder_override.is_empty():
		return _classic_folder_override
	return str(ProjectSettings.get_setting(SETTING_CLASSIC_FOLDER, DEFAULT_CLASSIC_FOLDER))


## Points the classic HD crates at another folder (dev tools only), the twin of
## [method set_model_folder]: a folder that does not exist is how tools/bonus_check.gd renders the
## crates underneath them for an A/B.
static func set_classic_folder(folder_path: String) -> void:
	if _classic_folder_override == folder_path:
		return
	_classic_folder_override = folder_path
	clear_cache()


## The parachute, [canopy, inner face]. Either entry is null when that model is missing; the box
## then simply falls without it.
static func parachute_meshes() -> Array[ArrayMesh]:
	var meshes: Array[ArrayMesh] = []
	for index: int in PARACHUTE_FOLDERS.size():
		var folder: String = data_folder().path_join(PARACHUTE_FOLDERS[index])
		var texture_file: String = PARACHUTE_TEXTURES[index]
		var cache_key: String = "para|%d" % index
		if _skin == SKIN_HALLOWEEN and FileAccess.file_exists(folder.path_join(HALLOWEEN_PARACHUTE_TEXTURES[index])):
			texture_file = HALLOWEEN_PARACHUTE_TEXTURES[index]
			cache_key += "|halloween"
		meshes.append(_model_mesh(cache_key, folder, texture_file, true))
	return meshes


## The ground decal of [param bonus_type] (regions/<name>.png), or null when the file is missing.
static func region_texture(bonus_type: String) -> Texture2D:
	var entry: Dictionary = _type_entry(bonus_type)
	if entry.is_empty():
		return null
	var regions: String = data_folder().path_join(REGIONS_FOLDER)
	# Owner request of 2026-11-06: the gold drop zone shows the snowflake (regions/gold.png) on EVERY map, so the
	# Halloween jack-o'-lantern (HALLOWEEN_GOLD_REGION_FILE) is no longer swapped in here.
	return _get_texture(regions.path_join(String(entry["region"]) + ".png"))


## The gold box's light, TankiVerse's own: `colorLight = 16777088` (0xFFFF80) for a bonus id containing "gold", in
## `new OmniLight(colorLight, 150, 500)` (client-main alternativa/tanks/models/effects/common/bonuscommon/ParaBonus.as:
## 221-225) — owner request of 2026-09-24: TankiVerse parity for the gold box (DECISIONS P1). The data file's white
## (`bonuses.json` "gold" 0xFFFFFF) is overridden; its 500-unit reach is the reference's attenuation end already.
const GOLD_LIGHT_COLOR: Color = Color8(0xFF, 0xFF, 0x80)


## The colour bonuses.json gives this kind's light (green medkit, tan armour, red damage, yellow
## nitro) — and the gold box's TankiVerse colour ([constant GOLD_LIGHT_COLOR]). DEFAULT_LIGHT_COLOR when the file has
## no entry for it.
static func light_color(bonus_type: String) -> Color:
	if bonus_type.strip_edges().to_lower() == "gold":
		return GOLD_LIGHT_COLOR
	if bonus_type.strip_edges().to_lower() == KIND_CONTAINER:
		return CONTAINER_LIGHT_COLOR
	var settings: Dictionary = _kind_config(bonus_type)
	var light: Variant = settings.get("light")
	if not (light is Dictionary):
		return DEFAULT_LIGHT_COLOR
	var text: String = str((light as Dictionary).get("color", "")).strip_edges()
	if text.begins_with("0x") or text.begins_with("0X"):
		text = text.substr(2)
	if not text.is_valid_hex_number():
		return DEFAULT_LIGHT_COLOR
	return Color.hex((text.hex_to_int() << 8) | 0xFF)


## Godot light energy for this kind, from the JSON's `intensity` (1 everywhere) — see
## LIGHT_ENERGY_SCALE.
static func light_energy(bonus_type: String) -> float:
	var light: Variant = _kind_config(bonus_type).get("light")
	var intensity: float = 1.0
	if light is Dictionary:
		intensity = float((light as Dictionary).get("intensity", 1.0))
	return intensity * LIGHT_ENERGY_SCALE


## Light radius in metres, from the JSON's `attenuationEnd` (Tanki units).
static func light_range(bonus_type: String) -> float:
	var light: Variant = _kind_config(bonus_type).get("light")
	if not (light is Dictionary):
		return DEFAULT_LIGHT_RANGE_METERS
	var value: float = float((light as Dictionary).get("attenuationEnd", 0.0)) * UNITS_TO_METERS
	return value if value > 0.0 else DEFAULT_LIGHT_RANGE_METERS


## How long a landed bonus of this kind waits to be taken, in seconds. The JSON's own
## `lifeTimeMs`: 30 s for the four supplies and, for a gold box, a number so large (8 h) that it
## means "until someone takes it".
##
## [b]The short one is overridden at the owner's request[/b] — see [constant SUPPLY_LIFETIME_SECONDS].
## The override lives here rather than in `bonuses.json` because that file is the extracted original's
## own data, and a departure from it belongs in this project's code where it can be read alongside
## the reason for it.
static func lifetime_seconds(bonus_type: String) -> float:
	var value: float = float(_kind_config(bonus_type).get("lifeTimeMs", 0.0)) / 1000.0
	if value <= 0.0:
		value = DEFAULT_LIFETIME_SECONDS
	return SUPPLY_LIFETIME_SECONDS if value <= LONG_LIFETIME_THRESHOLD_SECONDS else value


## The original pickup sound (assets/sounds/bonus.mp3), or null when the file is missing. One stream
## is shared: BonusField duplicates it per player so two pickups can overlap.
static func pickup_sound() -> AudioStreamMP3:
	if _pickup_sound != null:
		return _pickup_sound
	var folder: String = data_folder().get_base_dir().path_join(SOUNDS_FOLDER)
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(folder.path_join(PICKUP_SOUND_FILE))
	if bytes.is_empty():
		return null
	var stream: AudioStreamMP3 = AudioStreamMP3.new()
	stream.data = bytes
	_pickup_sound = stream
	return _pickup_sound


## Material for the parachute's cord cone: the whole of cords.png, alpha and all, exactly as the
## original's `TextureMaterial` over its Cords mesh. Null when the file is missing, and the parachute
## then simply has no visible ropes.
static func cords_material() -> StandardMaterial3D:
	if _cords_material != null:
		return _cords_material
	var cords_file: String = CORDS_TEXTURE_FILE
	if _skin == SKIN_HALLOWEEN and FileAccess.file_exists(data_folder().path_join(HALLOWEEN_CORDS_FILE)):
		cords_file = HALLOWEEN_CORDS_FILE
	var texture: ImageTexture = _get_texture(data_folder().path_join(cords_file))
	if texture == null:
		return null
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_texture = texture
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.resource_name = cords_file
	_cords_material = material
	return _cords_material


## Drops every cached mesh, texture, sound and the parsed bonuses.json.
static func clear_cache() -> void:
	_meshes.clear()
	_textures.clear()
	_config.clear()
	_config_root = ""
	_pickup_sound = null
	_cords_material = null


# --- Configuration --------------------------------------------------------------------------------


static func _type_entry(bonus_type: String) -> Dictionary:
	var key: String = bonus_type.strip_edges().to_lower()
	if key == KIND_CRYSTAL:
		return CRYSTAL_ENTRY
	var entry: Variant = TYPES.get(key)
	return entry if entry is Dictionary else {}


## The bonuses.json block of this kind, keyed by its art folder name; {} when the file or the block
## is missing.
static func _kind_config(bonus_type: String) -> Dictionary:
	var entry: Dictionary = _type_entry(bonus_type)
	if entry.is_empty():
		return {}
	_read_config()
	var block: Variant = _config.get(String(entry["folder"]))
	return block if block is Dictionary else {}


static func _read_config() -> void:
	var root: String = data_folder()
	if _config_root == root:
		return
	_config_root = root
	_config = {}
	if root.is_empty():
		push_warning("BonusAssets: %s is not set" % DATA_FOLDER_SETTING)
		return
	var text: String = FileAccess.get_file_as_string(root.path_join(CONFIG_FILE))
	if text.is_empty():
		push_warning("BonusAssets: %s is missing" % root.path_join(CONFIG_FILE))
		return
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		_config = parsed
	else:
		push_warning("BonusAssets: %s is not a JSON object" % CONFIG_FILE)


# --- Meshes and textures --------------------------------------------------------------------------


## The container: [constant CONTAINER_FOLDER]'s `object.3ds` with its `box.jpg`, built by [method _model_mesh] like the
## pumpkin (the same loader, the 0.01 unit scale, the 3DS z-up to Godot y-up conversion, the face winding and the normals),
## lowered until its base rests on the crate floor (a no-op for the owner's centred 1.5 m cube), cut at every edge and corner
## like the gold box ([method _chamfered], [constant CONTAINER_CHAMFER_SHARE]) and dressed with the glow
## and the metal of a container. Cached under "container"; the same mesh is handed to every container of every battle
## (BonusCrate copies the material into one of its own). A missing or undecodable model or texture is the documented
## fallback and never a fault: [method _fallback_container_mesh].
static func _container_mesh() -> ArrayMesh:
	var cache_key: String = KIND_CONTAINER
	if _meshes.has(cache_key):
		return _meshes[cache_key]
	var folder: String = data_folder().path_join(CONTAINER_FOLDER)
	var mesh: ArrayMesh = null
	# The texture first: a missing one warns once here and sends the whole kind to the fallback cube, rather than
	# drawing the model in the loader's flat grey.
	if _get_texture(folder.path_join(BOX_TEXTURE_FILE)) != null:
		var source: ArrayMesh = _model_mesh("container|3ds", folder, BOX_TEXTURE_FILE, false)
		if source != null:
			mesh = _chamfered(_lowered_to_floor(source), CONTAINER_CHAMFER_SHARE)
			var material: StandardMaterial3D = mesh.surface_get_material(0) as StandardMaterial3D
			if material != null:
				material.roughness = CONTAINER_ROUGHNESS
				material.metallic = CONTAINER_METALLIC
				material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
				material.emission_enabled = true
				material.emission = Color.WHITE
				material.emission_texture = material.albedo_texture
				material.emission_energy_multiplier = CONTAINER_EMISSION_ENERGY
	if mesh == null:
		mesh = _fallback_container_mesh()
	mesh.resource_name = KIND_CONTAINER
	_meshes[cache_key] = mesh
	return mesh


## The crystal box (owner request of 2026-11-04): [constant CRYSTAL_FOLDER]'s `object.3ds` with its "10 crystals" `box.jpg`, built
## exactly as the container is ([method _container_mesh]: [method _model_mesh], the 0.01 scale, lowered to the crate floor, cut at
## every edge and corner like the gold box, the same faint texture glow so it is not a black square at night). Cached under
## "crystal". Null when the model or its texture is missing ([BonusBox] then warns and draws no crate); there is no other crate
## to fall back to.
static func _crystal_mesh() -> ArrayMesh:
	var cache_key: String = KIND_CRYSTAL
	if _meshes.has(cache_key):
		return _meshes[cache_key]
	var folder: String = data_folder().path_join(CRYSTAL_FOLDER)
	if _get_texture(folder.path_join(BOX_TEXTURE_FILE)) == null:
		return null
	var source: ArrayMesh = _model_mesh("crystal|3ds", folder, BOX_TEXTURE_FILE, false)
	if source == null:
		return null
	var mesh: ArrayMesh = _chamfered(_lowered_to_floor(source), CONTAINER_CHAMFER_SHARE)
	var material: StandardMaterial3D = mesh.surface_get_material(0) as StandardMaterial3D
	if material != null:
		material.roughness = CONTAINER_ROUGHNESS
		material.metallic = CONTAINER_METALLIC
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		material.emission_enabled = true
		material.emission = Color.WHITE
		material.emission_texture = material.albedo_texture
		material.emission_energy_multiplier = CONTAINER_EMISSION_ENERGY
	mesh.resource_name = KIND_CRYSTAL
	_meshes[cache_key] = mesh
	return mesh


## [param source] (a cube: six flat faces, a corner UV on each) cut the way the classic HD gold box is cut: every edge and
## every corner is chamfered, each by [param share] of the cube's half edge. The result is the 26-facet convex solid
## `cube(+-(h - d)) + octahedron(d)` (the Minkowski sum of the inner cube and an L1 ball of radius d = share * h):
##
##   * the six faces stay flat over their middle square (|x|, |y| <= h - d);
##   * the twelve edges become 45 degree rectangles, d wide in each of the two faces they join;
##   * the eight corners become triangles through the three faces' corner points.
##
## The outer size is untouched (a face's middle still reaches +-h, so the box is the same 1.5 m cube and the same pickup
## box), and so is the face texture: each face is tessellated on the 4 x 4 grid -h, -(h - d), +(h - d), +h, and every vertex
## keeps the UV of its place in the FLAT face (the corner UVs of [param source], bilinear), then is pushed onto the solid by
## `inner + v * d / |v|_1` with inner = clamp(p, -(h - d), +(h - d)) and v = p - inner. A face's outer band therefore wraps
## onto its half of each chamfer and its corner square onto its third of each corner triangle: the net's frame rails flow
## round the cut and meet the neighbouring face's rail on the chamfer's middle line, exactly as they meet on a sharp edge,
## and the picture on the flat middle is not touched.
##
## Facets are flat-shaded (their own vertices, one normal each - the gold box's normals are hardened too): 9 quads, 18
## triangles and 36 vertices a face, 108 triangles in all. Triangles wind clockwise seen from outside. [param source] is
## returned as it is when it is not such a cube (no face with four corner UVs).
static func _chamfered(source: ArrayMesh, share: float) -> ArrayMesh:
	var arrays: Array = source.surface_get_arrays(0)
	var source_positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var source_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var source_uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	if source_positions.is_empty() or source_normals.size() != source_positions.size() or source_uvs.size() != source_positions.size():
		return source
	var bounds: AABB = source.get_aabb()
	var centre: Vector3 = bounds.get_center()
	var half: float = (bounds.size.x + bounds.size.y + bounds.size.z) / 6.0
	var cut: float = half * clampf(share, 0.0, 0.5)
	var flat: float = half - cut
	var grid: Array[float] = [-half, -flat, flat, half]
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var indices: PackedInt32Array = PackedInt32Array()
	for axis: int in 3:
		for facing: int in [-1, 1]:
			var face_normal: Vector3 = Vector3.ZERO
			face_normal[axis] = float(facing)
			var along_a: Vector3 = Vector3.ZERO
			along_a[(axis + 1) % 3] = 1.0
			var along_b: Vector3 = Vector3.ZERO
			along_b[(axis + 2) % 3] = 1.0
			# The face's four corner UVs, from the vertices of the source that stand on its corners.
			var corner_uvs: Dictionary = {}
			for corner_a: int in [-1, 1]:
				for corner_b: int in [-1, 1]:
					var target: Vector3 = centre + (face_normal + along_a * float(corner_a) + along_b * float(corner_b)) * half
					for index: int in source_positions.size():
						if source_normals[index].dot(face_normal) > 0.9 and source_positions[index].distance_to(target) < half * 0.02:
							corner_uvs[Vector2i(corner_a, corner_b)] = source_uvs[index]
							break
			if corner_uvs.size() != 4:
				return source
			for i: int in 3:
				for j: int in 3:
					var quad_positions: Array[Vector3] = []
					var quad_uvs: Array[Vector2] = []
					for step: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
						var s: float = grid[i + step.x]
						var t: float = grid[j + step.y]
						var flat_point: Vector3 = face_normal * half + along_a * s + along_b * t
						var inner: Vector3 = flat_point.clamp(Vector3.ONE * -flat, Vector3.ONE * flat)
						var offset: Vector3 = flat_point - inner
						var length1: float = absf(offset.x) + absf(offset.y) + absf(offset.z)
						quad_positions.append(centre + inner + offset * (cut / length1 if length1 > cut else 1.0))
						var sa: float = s / half
						var sb: float = t / half
						quad_uvs.append(
							(corner_uvs[Vector2i(-1, -1)] as Vector2) * ((1.0 - sa) * (1.0 - sb) * 0.25)
							+ (corner_uvs[Vector2i(1, -1)] as Vector2) * ((1.0 + sa) * (1.0 - sb) * 0.25)
							+ (corner_uvs[Vector2i(-1, 1)] as Vector2) * ((1.0 - sa) * (1.0 + sb) * 0.25)
							+ (corner_uvs[Vector2i(1, 1)] as Vector2) * ((1.0 + sa) * (1.0 + sb) * 0.25))
					# The facet's outward normal from its own corners.
					var facet: Vector3 = (quad_positions[1] - quad_positions[0]).cross(quad_positions[2] - quad_positions[0]).normalized()
					var middle: Vector3 = (quad_positions[0] + quad_positions[2]) * 0.5 - centre
					if facet.dot(middle) < 0.0:
						facet = -facet
					var first: int = vertices.size()
					for corner: int in 4:
						vertices.append(quad_positions[corner])
						normals.append(facet)
						uvs.append(quad_uvs[corner])
					# Clockwise seen from outside: the geometric normal (b-a)x(c-a) of such a triangle points inward.
					var winding: bool = (quad_positions[1] - quad_positions[0]).cross(quad_positions[2] - quad_positions[0]).dot(facet) < 0.0
					if winding:
						indices.append_array(PackedInt32Array([first, first + 1, first + 2, first, first + 2, first + 3]))
					else:
						indices.append_array(PackedInt32Array([first, first + 2, first + 1, first, first + 3, first + 2]))
	var cut_arrays: Array = []
	cut_arrays.resize(Mesh.ARRAY_MAX)
	cut_arrays[Mesh.ARRAY_VERTEX] = vertices
	cut_arrays[Mesh.ARRAY_NORMAL] = normals
	cut_arrays[Mesh.ARRAY_TEX_UV] = uvs
	cut_arrays[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cut_arrays)
	mesh.surface_set_material(0, source.surface_get_material(0))
	mesh.resource_name = source.resource_name
	return mesh


## The container when its model or texture is missing: a plain [constant CONTAINER_EDGE] cube centred on the origin (so
## its base is on the crate floor, as the model's is) in dark metal that glows orange, cut the same way as the model
## ([method _chamfered]) so it has the same outline and the same pickup box.
static func _fallback_container_mesh() -> ArrayMesh:
	var cube: BoxMesh = BoxMesh.new()
	cube.size = Vector3.ONE * CONTAINER_EDGE
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cube.get_mesh_arrays())
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.resource_name = KIND_CONTAINER
	material.albedo_color = CONTAINER_FALLBACK_ALBEDO
	material.roughness = CONTAINER_ROUGHNESS
	material.metallic = CONTAINER_METALLIC
	material.emission_enabled = true
	material.emission = CONTAINER_FALLBACK_EMISSION
	material.emission_energy_multiplier = CONTAINER_FALLBACK_EMISSION_ENERGY
	mesh.surface_set_material(0, material)
	return _chamfered(mesh, CONTAINER_CHAMFER_SHARE)


## The Halloween gold box: [constant HALLOWEEN_GOLD_FOLDER]'s `object.3ds` with its texture, lowered
## so its base rests on the crate floor. Cached under "skin|halloween|gold"; null (cached too) when
## the folder is not there, and [method box_mesh] then falls through to the plain gold box.
static func _halloween_gold_mesh() -> ArrayMesh:
	var cache_key: String = "skin|halloween|gold"
	if _meshes.has(cache_key):
		return _meshes[cache_key]
	var source: ArrayMesh = _model_mesh("skin|halloween|pumpkin", data_folder().path_join(HALLOWEEN_GOLD_FOLDER),
		HALLOWEEN_GOLD_TEXTURE, false)
	var mesh: ArrayMesh = null
	if source != null:
		mesh = _lowered_to_floor(source)
	_meshes[cache_key] = mesh
	return mesh


## [param mesh] moved straight down until its lowest point is [constant CRATE_FLOOR_Y], material kept.
static func _lowered_to_floor(mesh: ArrayMesh) -> ArrayMesh:
	var lift: float = CRATE_FLOOR_Y - mesh.get_aabb().position.y
	if absf(lift) < 0.0001:
		return mesh
	var surface: SurfaceTool = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.append_from(mesh, 0, Transform3D(Basis.IDENTITY, Vector3(0.0, lift, 0.0)))
	surface.set_material(mesh.surface_get_material(0))
	var lowered: ArrayMesh = surface.commit()
	if lowered == null or lowered.get_surface_count() == 0:
		return mesh
	lowered.resource_name = mesh.resource_name
	return lowered


## One <folder>/object.3ds built into a single textured mesh, cached under [param cache_key].
## [param folder] is absolute, because the crates now come from a different root than the parachute
## and the decals. [param required] false means "this one is allowed not to be here" — the HD pack,
## whose absence is a fallback and not a fault — so nothing is pushed and the caller tries the next
## source; a null is still cached, so a missing folder is looked at once and never opened again.
static func _model_mesh(cache_key: String, folder: String, texture_file: String,
		required: bool) -> ArrayMesh:
	if _meshes.has(cache_key):
		return _meshes[cache_key]
	var mesh: ArrayMesh = null
	if folder.strip_edges().is_empty():
		if required:
			push_warning("BonusAssets: %s is not set" % DATA_FOLDER_SETTING)
	else:
		var model_path: String = folder.path_join(MODEL_FILE)
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(model_path)
		if bytes.is_empty():
			if required:
				push_warning("BonusAssets: %s is missing" % model_path)
		else:
			var report: MapLoadReport = MapLoadReport.new()
			var model: Model3DS = Model3DS.parse(bytes, folder.get_file() + "/" + MODEL_FILE, report)
			for message: String in report.warnings:
				push_warning("BonusAssets: " + message)
			if model != null:
				mesh = _build_mesh(model, _make_material(folder.path_join(texture_file)), cache_key)
			if mesh == null and required:
				push_warning("BonusAssets: %s has no drawable faces" % model_path)
	_meshes[cache_key] = mesh
	return mesh


## One classic HD crate: `<folder>/crate.glb`, read with [GLTFDocument] at runtime because the folder
## is not under res:// and the import pipeline never sees it, with its albedo and normal map beside
## it. Cached under "classic|<folder>"; a null is cached too, without a warning, when the model is not
## there — the folder is optional, and the caller falls back to the next source.
##
## The .glb holds the mesh alone, in the model's own space: centred in X and Z, its bottom face at
## -[constant BonusCrate.HALF_SIZE] and +Y up, which is the space [method _build_mesh] brings a 3DS
## crate into (TankiSpace's (x, z, -y)). The wooden crates are therefore centred on the origin; the
## 1.53 m gold box's centre sits 1.66 cm above it. Nothing is transformed here, and
## tools/bonus_check.gd measures the bottom face of every crate it loads.
static func _classic_mesh(folder_name: String, roughness: float) -> ArrayMesh:
	var cache_key: String = "classic|" + folder_name
	if _meshes.has(cache_key):
		return _meshes[cache_key]
	var mesh: ArrayMesh = null
	var folder: String = classic_folder().path_join(folder_name)
	var model_path: String = folder.path_join(CLASSIC_MODEL_FILE)
	if FileAccess.file_exists(model_path):
		var document: GLTFDocument = GLTFDocument.new()
		var state: GLTFState = GLTFState.new()
		var result: Error = document.append_from_file(model_path, state,
			GLTFDocument.IMPORT_FLAG_GENERATE_TANGENT_ARRAYS)
		var meshes: Array[GLTFMesh] = state.meshes
		if result != OK or meshes.is_empty() or meshes[0].mesh == null:
			push_warning("BonusAssets: %s could not be read (error %d)" % [model_path, result])
		else:
			mesh = meshes[0].mesh.get_mesh()
			if mesh == null or mesh.get_surface_count() == 0:
				push_warning("BonusAssets: %s has no drawable faces" % model_path)
				mesh = null
			else:
				mesh.surface_set_material(0, _make_classic_material(folder, roughness))
				mesh.resource_name = cache_key
	_meshes[cache_key] = mesh
	return mesh


## The classic crate's lit material: albedo, normal map and the kind's roughness. The crate script
## copies all three into its own dissolve material ([method BonusCrate._own_material]).
static func _make_classic_material(folder: String, roughness: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_texture = _get_hd_texture(folder.path_join(CLASSIC_ALBEDO_FILE), false)
	if material.albedo_texture == null:
		material.albedo_color = Color(0.7, 0.7, 0.7)
	var normal_map: ImageTexture = _get_hd_texture(folder.path_join(CLASSIC_NORMAL_FILE), true)
	if normal_map != null:
		material.normal_enabled = true
		material.normal_texture = normal_map
	material.roughness = roughness
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.resource_name = folder.get_file() + "/" + CLASSIC_ALBEDO_FILE
	return material


## A classic HD texture, decoded once and cached like [method _get_texture]. Mip-mapped (a normal map
## renormalised at every level).
##
## Both textures are VRAM-compressed: the 2048 px albedo to S3TC (16.8 MB -> 2.8 MB per crate) and the
## 1024 px normal map to RGTC/BC5 (its X and Y alone; Godot's NORMAL_MAP path rebuilds Z, and its importer
## uses the same format for normal maps: 5.6 MB uploaded as RGBA8 -> 1.4 MB). Image.compress only exists in
## editor builds of Godot (an export gets ERR_UNAVAILABLE and an engine error), so the crate folder carries
## `albedo.dds` and `normal.dds`, compressed and mip-mapped beside their PNGs by
## client/deploy/windows/packer/make_dds.gd at release build time (docs/DROP_ZONES_SPEC.md §1); those are loaded
## first ([method load_dds_beside]) and need no compressor. Without them, an editor build compresses the
## albedo PNG itself (58 ms on the owner's machine) and keeps the normal map uncompressed (RGTC needs the
## tool's normal-map source hint), and an export keeps both uncompressed — a machine without the `.dds`
## files looks as it did before.
static func _get_hd_texture(file_path: String, is_normal_map: bool) -> ImageTexture:
	if _textures.has(file_path):
		return _textures[file_path]
	var texture: ImageTexture = null
	var image: Image = load_dds_beside(file_path)
	if image == null:
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(file_path)
		if bytes.is_empty():
			push_warning("BonusAssets: %s is missing" % file_path)
		else:
			image = _decode_image(bytes)
			if image == null:
				push_warning("BonusAssets: %s could not be decoded" % file_path)
			else:
				image.generate_mipmaps(is_normal_map)
				if not is_normal_map and OS.has_feature("editor"):
					var compressed: Image = image.duplicate() as Image
					if compressed.compress(Image.COMPRESS_S3TC) == OK:
						image = compressed
	if image != null:
		texture = ImageTexture.create_from_image(image)
		texture.resource_name = file_path.get_file()
	_textures[file_path] = texture
	return texture


## The pre-compressed `.dds` twin of [param source_path] — the same name with `.dds` for its extension,
## beside it (`normal.png` -> `normal.dds`) — decoded with the mip chain it was saved with, or null when
## there is none: the file is optional and the caller falls back to the source. Written at release build
## time by client/deploy/windows/packer/make_dds.gd (its `dds_targets.json` lists every such file). Shared with
## GarageHangar (the garage's sky face), so the one rule of where a `.dds` lives is in one place. A `.dds`
## that exists but does not decode is reported and skipped, so a broken file costs the compression and
## never the texture.
static func load_dds_beside(source_path: String) -> Image:
	var dds_path: String = source_path.get_basename() + ".dds"
	# The release's pack may hold it ZSTD-wrapped as <name>.dds.zst (BC blocks compress well): GameDataFile reads either.
	if not GameDataFile.exists(dds_path):
		return null
	var bytes: PackedByteArray = GameDataFile.read_bytes(dds_path)
	if bytes.is_empty():
		push_warning("%s could not be read (%s); %s is used instead" % [dds_path, GameDataFile.read_problem(dds_path), source_path.get_file()])
		return null
	var image: Image = Image.new()
	if image.load_dds_from_buffer(bytes) != OK or image.is_empty():
		push_warning("%s could not be decoded; %s is used instead" % [dds_path, source_path.get_file()])
		return null
	return image


## Unshaded-free, plain lit material: the crates and the parachute are lit by the map's own sun and
## by the bonus light, exactly as every prop is.
static func _make_material(texture_path: String) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_texture = _get_texture(texture_path)
	if material.albedo_texture == null:
		material.albedo_color = Color(0.7, 0.7, 0.7)
	# One-sided, as every Alternativa material is: the original has no double-sided flag and builds a
	# double-sided look out of geometry instead (each cord triangle twice, one per winding, ORIG
	# `Cords.as:126-127`). The parachute is TWO coincident models — `para` facing out and `para_in`,
	# the same 60 triangles wound inward (measured: identical positions and UVs,
	# docs/DROP_ZONES_SPEC.md §3) — and the original shows each from its own side only
	# (ORIG `Parachute.as:18-24`). Drawn double-sided (CULL_DISABLED, as this was until 2026-09-24)
	# every canopy pixel got two fragments at one depth, light `para.jpg` against dark `para_in.jpg`,
	# and the winner changed as the canopy fell and turned: the flicker and "colour change" the owner
	# reported (DECISIONS X5). The crate only copies textures and roughness out of this material
	# ([method BonusCrate._own_material]), so this line is the parachute's alone.
	material.cull_mode = BaseMaterial3D.CULL_BACK
	material.resource_name = texture_path.get_file()
	return material


## Every object of the file in one surface, in Godot metres. The rules are the ones TankParts uses
## for hulls and turrets, which were proven against the maps' own collision (docs/MAP_LOADER.md §1):
## vertices live in the modelling scene's space, so each object is brought back into its own space
## with translate(-pivot) x inverse(0x4160 frame); 3DS faces wind counter-clockwise from the front
## and Godot's wind clockwise; V is flipped; normals are averaged per smoothing group over welded
## positions, which is what keeps a crate's edges hard and the parachute's cone smooth.
## Shared legacy 3DS mesh conversion for bonus crates and battle objectives.
static func build_textured_model(model: Model3DS, material: Material, mesh_name: String) -> ArrayMesh:
	return _build_mesh(model, material, mesh_name)


static func _build_mesh(model: Model3DS, material: Material, mesh_name: String) -> ArrayMesh:
	var surface: SurfaceTool = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wrote_any: bool = false
	for part: Model3DS.Part in model.parts:
		var local: Transform3D = _object_space(part)
		var normals: Dictionary = _vertex_normals(part, local)
		var reverse: bool = local.basis.determinant() >= 0.0
		var corner_order: PackedInt32Array = PackedInt32Array([0, 2, 1]) if reverse else PackedInt32Array([0, 1, 2])
		var vertex_count: int = part.vertices.size()
		var has_uvs: bool = part.uvs.size() == vertex_count and vertex_count > 0
		for face: int in part.face_count():
			var base: int = face * 3
			if part.indices[base] >= vertex_count or part.indices[base + 1] >= vertex_count or part.indices[base + 2] >= vertex_count:
				continue
			var group: int = _smooth_group(part, face)
			for corner: int in corner_order:
				var index: int = part.indices[base + corner]
				var vertex: Vector3 = part.vertices[index]
				surface.set_normal(normals.get(_normal_key(vertex, group), Vector3.UP))
				if has_uvs:
					surface.set_uv(Vector2(part.uvs[index].x, 1.0 - part.uvs[index].y))
				surface.add_vertex(TankiSpace.to_godot_vector(local * vertex) * UNITS_TO_METERS)
			wrote_any = true
	if not wrote_any:
		return null
	surface.index()
	surface.set_material(material)
	var mesh: ArrayMesh = ArrayMesh.new()
	surface.commit(mesh)
	mesh.resource_name = mesh_name
	return mesh


## Scene space -> the object's own space: translate(-pivot) x inverse(own frame).
static func _object_space(object_part: Model3DS.Part) -> Transform3D:
	var frame: Transform3D = object_part.object_transform
	var frame_inverse: Transform3D = frame.affine_inverse()
	if absf(frame.basis.determinant()) < DEGENERATE_FRAME_EPSILON:
		frame_inverse = Transform3D(Basis.IDENTITY, -frame.origin)
	return Transform3D(Basis.IDENTITY, -object_part.pivot) * frame_inverse


## "<welded position>|<smoothing bit>" -> averaged normal, the original's
## Mesh.calculateVerticesNormalsBySmoothingGroups(0.01).
static func _vertex_normals(object_part: Model3DS.Part, local: Transform3D) -> Dictionary:
	var accumulated: Dictionary = {}
	var reverse: bool = local.basis.determinant() >= 0.0
	var corner_order: PackedInt32Array = PackedInt32Array([0, 2, 1]) if reverse else PackedInt32Array([0, 1, 2])
	var vertex_count: int = object_part.vertices.size()
	for face: int in object_part.face_count():
		var base: int = face * 3
		if object_part.indices[base] >= vertex_count or object_part.indices[base + 1] >= vertex_count or object_part.indices[base + 2] >= vertex_count:
			continue
		var points: PackedVector3Array = PackedVector3Array()
		for corner: int in corner_order:
			points.append(TankiSpace.to_godot_vector(local * object_part.vertices[object_part.indices[base + corner]]) * UNITS_TO_METERS)
		var normal: Vector3 = (points[0] - points[2]).cross(points[0] - points[1])
		if normal.length_squared() <= 0.0:
			continue
		normal = normal.normalized()
		var group: int = _smooth_group(object_part, face)
		for corner: int in 3:
			var key: String = _normal_key(object_part.vertices[object_part.indices[base + corner]], group)
			accumulated[key] = Vector3(accumulated.get(key, Vector3.ZERO)) + normal
	var normals: Dictionary = {}
	for key: String in accumulated:
		var total: Vector3 = accumulated[key]
		normals[key] = total.normalized() if total.length_squared() > 0.0 else Vector3.UP
	return normals


## A flat face (smoothing mask 0) gets its own bucket, so it is never averaged with a neighbour;
## otherwise the lowest set smoothing bit decides the group.
static func _smooth_group(object_part: Model3DS.Part, face: int) -> int:
	if face >= object_part.smoothing.size():
		return -1 - face
	var mask: int = object_part.smoothing[face] & 0xFFFFFFFF
	if mask == 0:
		return -1 - face
	for bit: int in SMOOTH_GROUP_BITS:
		if mask & (1 << bit):
			return bit
	return -1 - face


static func _normal_key(vertex: Vector3, group: int) -> String:
	var weld: float = 1.0 / NORMAL_WELD_UNITS
	return "%d_%d_%d|%d" % [roundi(vertex.x * weld), roundi(vertex.y * weld), roundi(vertex.z * weld), group]


## Decoded texture with mipmaps, cached by absolute path. Null when missing or unreadable.
static func _get_texture(file_path: String) -> ImageTexture:
	if _textures.has(file_path):
		return _textures[file_path]
	var texture: ImageTexture = null
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(file_path)
	if bytes.is_empty():
		push_warning("BonusAssets: %s is missing" % file_path)
	else:
		var image: Image = _decode_image(bytes)
		if image == null:
			push_warning("BonusAssets: %s could not be decoded" % file_path)
		else:
			image.generate_mipmaps()
			texture = ImageTexture.create_from_image(image)
			texture.resource_name = file_path.get_file()
	_textures[file_path] = texture
	return texture


## Decodes by content (GameDataImage: PNG / JPEG / WebP signature), not by extension, as PropLibrary and TankParts do.
static func _decode_image(bytes: PackedByteArray) -> Image:
	return GameDataImage.decode(bytes)
