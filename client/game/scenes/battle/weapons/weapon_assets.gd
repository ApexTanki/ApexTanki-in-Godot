class_name WeaponAssets
extends RefCounted
## Every piece of weapon art the eleven turrets draw, read at runtime from folders outside the Godot
## project: the copies of the owner's TankiVerse folders in client/gamedata (the folders themselves
## until the project moved to this layout on 2026-10-04). Nothing is imported into res://, so two
## [code][game][/code] settings say where they are, exactly as for the maps, the tank models and the
## drop zones:
##
##   [constant SETTING_DATA_FOLDER]   the `resourceserver-main` tree: the sprite sheets under
##                                    `turret/<id>/m<N>/` and the sounds under `turret/<id>/`.
##                                    Verified on this machine: `turret/smoky/` holds
##                                    `smoky_shot.mp3` (37 727 bytes) and `smoky_exp.mp3`
##                                    (50 466 bytes), and each of `m0`…`m3` holds `fire.png`
##                                    (512 x 512 pixels) and `shot.png` (128 x 32 pixels).
##   [constant SETTING_DECAL_FOLDER]  the ActionScript tree. The crater PNGs are the one class of
##                                    weapon art that is NOT on the resource server, because each
##                                    weapon `[Embed]`s its own next to its source — the smoky
##                                    crater is `gun/SmokyModel_DECAL.png`, 256 x 256 pixels,
##                                    22 877 bytes (models/weapon/gun/SmokyModel_DECAL.as:6-7).
##
## Nothing here knows what a weapon is: it hands out a [Texture2D], a [Sheet] or an [AudioStream]
## for a path and caches it statically, so a turret swap costs a dictionary lookup. [BonusAssets] is
## its twin for the drop zones and this class is modelled on it line for line — the project setting,
## the one-warning-per-miss rule, the static caches and the raw-bytes MP3 path
## (bonus_assets.gd:240-250). They are two classes and not one because they share no folder, no file
## format and no lifetime.
##
## Every miss degrades instead of failing: a machine with neither folder runs the battle with
## invisible, silent guns and one warning per distinct path, and every getter answers null so that
## `if texture == null` is the only check a caller ever needs. No path here is a res:// path, so
## CONVENTIONS.md:22's `ResourceLoader.exists()` guard has nothing to guard — the equivalent is
## [method has_data_folder] and the `FileAccess.file_exists` test inside [method _image_texture].
##
## The one piece here that is not plumbing is [method sheet]. Not one weapon sprite carries
## multiframe metadata (docs/WEAPONS_SPEC.md §4.3): every grid is a pair of integers hardcoded in
## ActionScript, and the slicing rule is `GraphicsUtils.getUVFramesFromTexture`
## (client-main/src/alternativa/tanks/utils/GraphicsUtils.as:64-100), transcribed in
## [method _build_sheet].

## The resource-server root (client/game/project.godot:52). Every [method texture], [method sheet] and
## [method sound] path is relative to it, e.g. "turret/smoky/m0/fire.png".
const SETTING_DATA_FOLDER: String = "game/weapons/data_folder"
## The ActionScript `models/weapon` root (client/game/project.godot:53). [method decal_texture] paths are
## relative to it, e.g. "gun/SmokyModel_DECAL.png".
const SETTING_DECAL_FOLDER: String = "game/weapons/decal_folder"
## The pictures' decoder, shared with every reader of game data (decoded by content: PNG, JPEG, WebP, BMP, DDS).
const GameDataImage: GDScript = preload("res://scenes/battle/map/game_data_image.gd")

# --- File signatures ----------------------------------------------------------------------------
# Content decides the decoder, never the extension, exactly as tank_parts.gd:646-654 does it — and
# here it is not defensive programming but a requirement of the data: `turret/snowman/m0..m3
# /details.jpg` are PNG files (magic `89 50 4E 47`, 256 x 256 pixels, 85 199 bytes for m0),
# `turret/shaft/{shot,zoomMode,targetingSound}.wav` are MP3 data (magic `FF FB 90 C4`) and
# `turret/snowman/expl.mp3` is a real RIFF/WAVE (163 858 bytes). All three were read off disk.

## "RIFF" — the container's own tag, at offset 0. Verified on `turret/snowman/expl.mp3`
## (`52 49 46 46 … 57 41 56 45`).
static var RIFF_SIGNATURE: PackedByteArray = PackedByteArray([0x52, 0x49, 0x46, 0x46])
## "WAVE" — the form tag that says the RIFF container holds audio rather than anything else.
static var WAVE_TAG: PackedByteArray = PackedByteArray([0x57, 0x41, 0x56, 0x45])
## Where the form tag sits: the 4-byte "RIFF" plus the 4-byte chunk length in front of it.
const WAVE_TAG_OFFSET: int = 8
## "ftyp" — an ISO/MP4 container. `turret/snowman/{expl,shot}.wav` are two of these (582 364 bytes
## each); no weapon references them and Godot has no AudioStream that reads one.
static var FTYP_TAG: PackedByteArray = PackedByteArray([0x66, 0x74, 0x79, 0x70])
## Where that tag sits: after the 4-byte box length that opens every ISO box.
const FTYP_OFFSET: int = 4


## One sprite sheet, already sliced. The slicing is `GraphicsUtils.getUVFramesFromTexture`
## (GraphicsUtils.as:64-100) and nothing about it is stored in the files — the caller passes the
## same two integers the ActionScript hardcodes, e.g. 102 x 102 for smoky's explosion
## (SmokySFXModel.as:81) over the 512 x 512 `fire.png`, which is 5 columns x 5 rows = 25 frames at
## 30 fps (SmokySFXModel.as:82) = 833.33 milliseconds.
##
## Sampler state is deliberately NOT here, because a [Texture2D] in Godot carries none of it: the
## filter and the repeat mode belong to whatever material draws the sheet. That material must set
## `filter_linear` and `repeat_disable` (in a shader: `uniform sampler2D tex : filter_linear,
## repeat_disable;`, on a [BaseMaterial3D]: `TEXTURE_FILTER_LINEAR` and
## `TEXTURE_REPEAT_DISABLED`) — [BaseMaterial3D]'s own defaults are mipmapped filtering and repeat
## ON, both of which are wrong for a flipbook. What this class can enforce it does: the texture is
## built with no mipmaps at all (see [method _image_texture]).
class Sheet extends RefCounted:

	## The whole sheet, one texture, mipmaps off. Never null on a [Sheet] that was handed out.
	var texture: Texture2D = null
	## The cell actually sampled, in pixels — already clamped by
	## `Math.min(frameWidth, texture.width)` / `Math.min(frameHeight, texture.height)`
	## (GraphicsUtils.as:72, :75). That clamp is not cosmetic: smoky's muzzle flash asks for a
	## 30 x 105 cell (SmokySFXModel.as:83) over a `shot.png` that is 128 x 32 pixels, so the cell
	## really sampled is 30 x 32.
	var frame_size: Vector2i = Vector2i.ZERO
	## `numColumns = textureWidth / actualFrameWidth`, integer division (GraphicsUtils.as:73).
	var columns: int = 0
	## `numRows = textureHeight / actualFrameHeight`, integer division (GraphicsUtils.as:76).
	var rows: int = 0
	## `numFrames = numColumns * numRows` (GraphicsUtils.as:77) — computed, never declared. The
	## remainder on the right and bottom edges is never sampled: 512 / 102 = 5 leaves 2 pixels of
	## smoky's `fire.png` unused on each edge, and 128 / 30 = 4 leaves 8 pixels of its `shot.png`.
	var frame_count: int = 0
	## Frames per second, the ActionScript's own `animation.fps` (30 for smoky's explosion,
	## SmokySFXModel.as:82; 1 for its muzzle flash, :85).
	var fps: float = 0.0

	## The texture's own pixel size, kept so [method frame_uv] divides without touching the texture
	## every rendered frame.
	var _texture_size: Vector2 = Vector2.ZERO

	## The 0..1 UV rectangle of frame [param index], row-major: left to right along a row, then down
	## to the next one (GraphicsUtils.as:84-93, rows outer and columns inner).
	##
	## An index outside 0..[member frame_count] - 1 gives an empty [Rect2] rather than a wrapped
	## frame, because a wrapped frame would quietly hide a caller's broken frame counter. Nothing is
	## pushed: this runs once per drawn frame and a warning here would be a flood.
	func frame_uv(index: int) -> Rect2:
		if index < 0 or index >= frame_count or _texture_size.x <= 0.0 or _texture_size.y <= 0.0:
			return Rect2()
		var column: int = index % columns
		var row: int = index / columns
		return Rect2(
			float(column * frame_size.x) / _texture_size.x,
			float(row * frame_size.y) / _texture_size.y,
			float(frame_size.x) / _texture_size.x,
			float(frame_size.y) / _texture_size.y)

	## How long one pass over every frame lasts, in seconds. Smoky's explosion is 25 / 30 =
	## 0.83333 s, i.e. the 833.33 milliseconds of docs/WEAPONS_SPEC.md §4.3. Zero when [member fps]
	## is zero, which is the caller's signal that the sheet is a still and has no duration.
	func duration_seconds() -> float:
		if fps <= 0.0:
			return 0.0
		return float(frame_count) / fps


## Absolute file path -> [Texture2D], or null when that path is missing or undecodable. Keyed by the
## absolute path, so the data folder and the decal folder share one cache without colliding and a
## repointed folder can never be served a stale texture.
static var _textures: Dictionary = {}
## "<absolute path>|<frame width>|<frame height>|<fps>" -> [Sheet], or null. The grid is part of the
## key because one file is sliced two ways in the original: ricochet's `ricochet_explosion.png` is
## the impact at 30 fps and the bounce flash at 45 fps (RicochetSFXModel.as:51-54).
static var _sheets: Dictionary = {}
## Absolute file path -> [AudioStream], or null. Keyed by FILE PATH and not by the original's
## resource id, because one file serves several ids: `plazma_shot.mp3` is both twins ids,
## `shaft/shot.wav` is both shaft ids, `snowman/shot.mp3` is four ids and the three isida MP3s are
## byte-identical (docs/WEAPONS_SPEC.md §4.5).
static var _sounds: Dictionary = {}
## Warning key -> true. One warning per distinct missing path, per absent folder and per unset
## setting, for a battle that would otherwise push the same line sixty times a second.
static var _warned: Dictionary = {}
## Folder path -> true, for every folder already found to exist (perf pass, research perf.md C12): the existence
## test is a file-system call on a OneDrive path, and it ran before every cache lookup — 95 us per cached hit
## (scratchpad pcb_probe). Only a folder that exists is remembered, so a missing folder is tested (and warned about)
## exactly as before; [method clear_cache] forgets them all.
static var _existing_folders: Dictionary = {}

## Off-thread image prefetch (perf pass, research perf.md C1): [method prefetch_turret] decodes, on WorkerThreadPool
## threads, the images of a turret's folders before the weapon build asks for them, and [method _image_texture] takes
## the decoded [Image] instead of decoding it on the frame that builds the tank — the first vulcan of a session spent
## 16 ms decoding its eight sheets there (scratchpad wa_probe). Absolute path -> task id.
static var _prefetch_tasks: Dictionary = {}
## Absolute path -> decoded [Image] (null when undecodable), written by the task under [member _prefetch_mutex].
static var _prefetched_images: Dictionary = {}
## Absolute path -> Time.get_ticks_msec() of the collection, for the images nobody asked for (see
## [constant PREFETCH_KEEP_MSEC]).
static var _prefetched_at: Dictionary = {}
static var _prefetch_mutex: Mutex = Mutex.new()
## Relative folder -> true once [method _prefetch_images_in] has listed it: its images are cached, decoding, or were
## decoded once, so a second listing (a directory walk on a OneDrive path) would find nothing to do.
static var _prefetched_folders: Dictionary = {}
## Absolute path -> true for the images of [method prefetch_files], which [method collect_prefetched] never expires.
static var _prefetch_pinned: Dictionary = {}
## How long a prefetched image nobody has asked for is kept after it was collected: the folder listing is wider than
## what a weapon reads, and the equipment change builds 500 ms after its prefetch. ASSUMPTION: a perf-pass bound, not
## game content — a dropped image is only decoded again when asked for, as before.
const PREFETCH_KEEP_MSEC: int = 2000
## File names in a turret folder that are tank-model files, not weapon art (TankParts reads those from the tank data
## folder): never prefetched.
const PREFETCH_SKIPPED_PREFIXES: PackedStringArray = ["details", "lightmap", "lighmap", "preview"]


## The resource-server root: the [code][game] weapons/data_folder[/code] setting, "" when unset.
static func data_folder() -> String:
	return str(ProjectSettings.get_setting(SETTING_DATA_FOLDER, "")).strip_edges()


## The crater-decal root: the [code][game] weapons/decal_folder[/code] setting, "" when unset.
static func decal_folder() -> String:
	return str(ProjectSettings.get_setting(SETTING_DECAL_FOLDER, "")).strip_edges()


## True when the resource-server folder is set and really is a folder on this machine. Silent — it
## is the probe a dev tool or a check uses to decide whether an art assertion is meaningful at all,
## so it must not consume the one warning the first real miss is owed.
static func has_data_folder() -> bool:
	var folder: String = data_folder()
	return not folder.is_empty() and _folder_exists(folder)


## The texture at [param relative_path] below the resource-server folder (e.g.
## "turret/smoky/m0/shot.png"), or null when anything at all is wrong with it. Mipmaps off — see
## [method _image_texture] for why that is the right default for every weapon sprite.
static func texture(relative_path: String) -> Texture2D:
	if relative_path.begins_with("res://assets/shot_effects_2019/"):
		return _image_texture(relative_path)
	return _image_texture(_absolute_path(data_folder(), SETTING_DATA_FOLDER, relative_path))


## The sheet at [param relative_path] below the resource-server folder, cut into
## [param frame_width] x [param frame_height] pixel cells and played at [param fps] frames per
## second. [param frames] caps the frame count at the resource's own `numFrames` — RSC's multiframe
## resources regularly have fewer frames than their grid holds (its firebird's sheet is 1024 / 128 = 8
## by 8 cells for 51 frames), and `getUVFramesFromTexture(…, numFrames)` stops after that many
## (GraphicsUtils.as:88-93); 0 keeps every cell of the grid. Null — never a half-built [Sheet] — when
## the file is missing, undecodable or the grid is not positive, so one `!= null` test at the call
## site covers every failure.
static func sheet(relative_path: String, frame_width: int, frame_height: int, fps: float,
		frames: int = 0) -> Sheet:
	var file_path: String = relative_path if relative_path.begins_with("res://assets/shot_effects_2019/") else _absolute_path(data_folder(), SETTING_DATA_FOLDER, relative_path)
	if file_path.is_empty():
		return null
	var key: String = "%s|%d|%d|%f|%d" % [file_path, frame_width, frame_height, fps, frames]
	if _sheets.has(key):
		return _sheets[key]
	var built: Sheet = null
	if frame_width <= 0 or frame_height <= 0:
		# The original divides by these without checking and would produce an infinite column count
		# (GraphicsUtils.as:73); refusing is the only sane reading of a caller's typo.
		_warn_once(key, "%s was asked for a %d x %d frame" % [file_path, frame_width, frame_height])
	else:
		var sheet_texture: Texture2D = _image_texture(file_path)
		if sheet_texture != null:
			built = sheet_of(sheet_texture, frame_width, frame_height, fps, frames)
	_sheets[key] = built
	return built


## A sheet cut from a texture that is already loaded, [param frame_width] x [param frame_height] pixel cells played at
## [param fps] — the same cutter as [method sheet], for art that ships inside the project (res://, imported) and not on
## the resource server: Shaft's RSC pictures. Null for a null texture or a cell that is not positive.
static func sheet_of(sheet_texture: Texture2D, frame_width: int, frame_height: int, fps: float,
		frames: int = 0) -> Sheet:
	if sheet_texture == null or frame_width <= 0 or frame_height <= 0:
		return null
	var authored: Dictionary = sheet_texture.get_meta(&"shot_frame", {})
	if not authored.is_empty():
		frame_width = int(authored.get("frameWidth", frame_width))
		frame_height = int(authored.get("frameHeight", frame_height))
		fps = float(authored.get("fps", fps)) if float(authored.get("fps", 0.0)) > 0.0 else fps
		frames = int(authored.get("numFrames", frames))
	return _build_sheet(sheet_texture, frame_width, frame_height, fps, frames)


## The crater texture at [param relative_path] below the DECAL folder (e.g.
## "gun/SmokyModel_DECAL.png"), or null. A separate entry point and not a flag on [method texture]
## because the two roots are two unrelated folders and a caller must not be able to confuse them.
static func decal_texture(relative_path: String) -> Texture2D:
	return _image_texture(_absolute_path(decal_folder(), SETTING_DECAL_FOLDER, relative_path))


## The sound at [param relative_path] below the resource-server folder (e.g.
## "turret/smoky/smoky_shot.mp3"), or null.
##
## The container is sniffed, not read off the extension, because the data lies in both directions:
## the three shaft files are named `.wav` and hold MP3, and `turret/snowman/expl.mp3` is named
## `.mp3` and holds RIFF/WAVE. MP3 is the fallback rather than a signature test on purpose —
## `smoky_shot.mp3` opens with 417 bytes of zeroes before its first `FF FA` frame sync, so there is
## no byte at offset 0 to test for, and minimp3 scans for the sync itself.
##
## Everything is returned with looping OFF, which is [AudioStreamMP3]'s own default: the fifteen
## looping rows of docs/WEAPONS_SPEC.md §4.5 (the two stream weapons, isida, the vulcan loops, the
## shaft charge) are the caller's business, because the same cached stream is shared and only the
## caller's `duplicate()` may carry a per-use loop flag.
static func sound(relative_path: String) -> AudioStream:
	var file_path: String = _absolute_path(data_folder(), SETTING_DATA_FOLDER, relative_path)
	if file_path.is_empty():
		return null
	if _sounds.has(file_path):
		return _sounds[file_path]
	var stream: AudioStream = null
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(file_path)
	if bytes.is_empty():
		_warn_once(file_path, "%s is missing" % file_path)
	elif _starts_with(bytes, RIFF_SIGNATURE, 0) and _starts_with(bytes, WAVE_TAG, WAVE_TAG_OFFSET):
		stream = _wav_stream(file_path, bytes)
	elif _starts_with(bytes, FTYP_TAG, FTYP_OFFSET):
		_warn_once(file_path, "%s is an MP4 container, which no AudioStream reads" % file_path)
	else:
		stream = _mp3_stream(file_path, bytes)
	_sounds[file_path] = stream
	return stream


## Drops every cached texture, sheet and sound, and lets every warning be said again. The twin of
## [method BonusAssets.clear_cache]: a dev tool that repoints a folder calls it to release the art
## built from the previous one. Correctness does not depend on it — every cache key is an absolute
## path, so a new folder simply misses — but memory does.
static func clear_cache() -> void:
	_textures.clear()
	_sheets.clear()
	_sounds.clear()
	_warned.clear()
	_existing_folders.clear()
	_prefetched_folders.clear()
	drop_prefetched()


## Starts decoding, on worker threads, every image of a turret's art folders — `turret/<asset_id>/` and its
## `m<modification>/`, [param asset_id] being [member WeaponStats.asset_id] — that is not cached or being decoded yet
## (see [member _prefetch_tasks]). Main thread only; a missing folder prefetches nothing.
static func prefetch_turret(asset_id: String, modification: int) -> void:
	var folder: String = data_folder()
	if asset_id.is_empty() or folder.is_empty() or not _folder_exists(folder):
		return
	var base: String = "turret".path_join(asset_id)
	_prefetch_images_in(folder, base)
	_prefetch_images_in(folder, base.path_join("m%d" % modification))


## Starts decoding, on worker threads, each of [param relative_paths] that is an image not cached or being decoded yet:
## a path below the resource-server folder, or a shot-effect sheet's own res:// path as [method texture] and
## [method sheet] take it ([ShotEffects]). Unlike [method prefetch_turret]'s these never expire: the caller names files
## it is about to ask for (the death effect's, [code]tank_death_effect.gd[/code]; a new tank's shot effect, battle.gd
## _prepare_look), and [method drop_prefetched] is the only other way out. Main thread only.
static func prefetch_files(relative_paths: PackedStringArray) -> void:
	var folder: String = data_folder()
	var has_folder: bool = not folder.is_empty() and _folder_exists(folder)
	for relative_path: String in relative_paths:
		var clean: String = relative_path.strip_edges()
		var file_path: String = ""
		if clean.begins_with("res://assets/shot_effects_2019/"):
			# A missing sheet is left to _image_texture(), which says so when it is asked for.
			file_path = clean if FileAccess.file_exists(clean) else ""
		elif not clean.is_empty() and has_folder:
			file_path = folder.path_join(clean)
		if file_path.is_empty() or _textures.has(file_path) or _is_prefetched(file_path):
			continue
		_prefetch_pinned[file_path] = true
		var task: Callable = Callable(WeaponAssets as Script, &"_prefetch_image_task").bind(file_path)
		_prefetch_tasks[file_path] = WorkerThreadPool.add_task(task, false, "WeaponAssets prefetch")


## True while a prefetch is running or holds images; [method collect_prefetched] then has work.
static func has_pending_prefetch() -> bool:
	return not _prefetch_tasks.is_empty() or not _prefetched_at.is_empty()


## Collects the prefetch tasks that have finished and forgets the images nobody asked for within
## [constant PREFETCH_KEEP_MSEC]. Main thread, once a frame while [method has_pending_prefetch].
static func collect_prefetched() -> void:
	var now: int = Time.get_ticks_msec()
	for file_path: String in _prefetch_tasks.keys():
		var task: int = int(_prefetch_tasks[file_path])
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
			_prefetch_tasks.erase(file_path)
			_prefetched_at[file_path] = now
	for file_path: String in _prefetched_at.keys():
		if not _prefetch_pinned.has(file_path) and now - int(_prefetched_at[file_path]) >= PREFETCH_KEEP_MSEC:
			_prefetched_at.erase(file_path)
			_prefetch_mutex.lock()
			_prefetched_images.erase(file_path)
			_prefetch_mutex.unlock()


## Waits for every running prefetch and drops every prefetched image (a battle ending, [method clear_cache]).
static func drop_prefetched() -> void:
	for task: Variant in _prefetch_tasks.values():
		WorkerThreadPool.wait_for_task_completion(int(task))
	_prefetch_tasks.clear()
	_prefetched_at.clear()
	_prefetch_pinned.clear()
	_prefetch_mutex.lock()
	_prefetched_images.clear()
	_prefetch_mutex.unlock()


static func _prefetch_images_in(folder: String, relative_folder: String) -> void:
	var absolute: String = folder.path_join(relative_folder)
	if _prefetched_folders.has(absolute):
		return
	_prefetched_folders[absolute] = true
	if not DirAccess.dir_exists_absolute(absolute):
		return
	for file_name: String in DirAccess.get_files_at(absolute):
		var lower: String = file_name.to_lower()
		if not (lower.ends_with(".png") or lower.ends_with(".jpg") or lower.ends_with(".jpeg")):
			continue
		var skipped: bool = false
		for prefix: String in PREFETCH_SKIPPED_PREFIXES:
			if lower.begins_with(prefix):
				skipped = true
				break
		if skipped:
			continue
		# The same string _absolute_path() builds for "<relative_folder>/<file>", so the cache lookup meets it.
		var file_path: String = folder.path_join(relative_folder.path_join(file_name))
		if _textures.has(file_path) or _prefetch_tasks.has(file_path) or _prefetched_at.has(file_path):
			continue
		var task: Callable = Callable(WeaponAssets as Script, &"_prefetch_image_task").bind(file_path)
		_prefetch_tasks[file_path] = WorkerThreadPool.add_task(task, false, "WeaponAssets prefetch")


## The WorkerThreadPool task of [method prefetch_turret]: [method _load_image], which reads and decodes and touches
## nothing shared, handed over under [member _prefetch_mutex].
static func _prefetch_image_task(file_path: String) -> void:
	var image: Image = _load_image(file_path)
	_prefetch_mutex.lock()
	_prefetched_images[file_path] = image
	_prefetch_mutex.unlock()


## True when [param file_path] was prefetched (or is being); [method _take_prefetched] then has its image.
static func _is_prefetched(file_path: String) -> bool:
	return _prefetch_tasks.has(file_path) or _prefetched_at.has(file_path)


## The prefetched image of [param file_path] (null when it could not be decoded), waiting for its task if it is still
## running, and forgotten here.
static func _take_prefetched(file_path: String) -> Image:
	if _prefetch_tasks.has(file_path):
		WorkerThreadPool.wait_for_task_completion(int(_prefetch_tasks[file_path]))
		_prefetch_tasks.erase(file_path)
	_prefetched_at.erase(file_path)
	_prefetch_pinned.erase(file_path)
	_prefetch_mutex.lock()
	var image: Image = _prefetched_images.get(file_path, null) as Image
	_prefetched_images.erase(file_path)
	_prefetch_mutex.unlock()
	return image


# --- Paths --------------------------------------------------------------------------------------


## [param relative_path] joined onto [param folder], or "" when there is nothing to join it to.
## [param setting] names the project setting in the warning, so a missing folder reads as an unset
## setting rather than as a mysterious absent file.
static func _absolute_path(folder: String, setting: String, relative_path: String) -> String:
	if folder.is_empty():
		_warn_once(setting, "%s is not set" % setting)
		return ""
	if not _folder_exists(folder):
		_warn_once(folder, "%s points at %s, which is not a folder on this machine" % [setting, folder])
		return ""
	var clean: String = relative_path.strip_edges()
	if clean.is_empty():
		_warn_once(setting + "|empty", "%s was asked for an empty path" % setting)
		return ""
	return folder.path_join(clean)


## [method DirAccess.dir_exists_absolute], remembered once true (see [member _existing_folders]).
static func _folder_exists(folder: String) -> bool:
	if _existing_folders.has(folder):
		return true
	if not DirAccess.dir_exists_absolute(folder):
		return false
	_existing_folders[folder] = true
	return true


# --- Images -------------------------------------------------------------------------------------


## Decoded texture, cached by absolute path, null when missing or unreadable. [param file_path] "" —
## the folder was unset or absent — is a silent null, because [method _absolute_path] has already
## said the one thing worth saying.
##
## Mipmaps are deliberately NOT generated. Every image this class loads is either a flipbook page or
## a decal: mipmapping a flipbook bleeds neighbouring frames across the frame rectangle at any
## distance where a lower level is picked, which is exactly the artefact docs/WEAPONS_SPEC.md §4.3
## rules out. [BonusAssets._get_texture] and [TankParts._get_texture] both call
## `generate_mipmaps()`; they load solid model skins, where it is right, and that is the one place
## this class parts company with them.
static func _image_texture(file_path: String) -> Texture2D:
	if file_path.is_empty():
		return null
	if _textures.has(file_path):
		return _textures[file_path]
	var result: Texture2D = null
	if _is_prefetched(file_path):
		# Decoded on a worker already ([method prefetch_turret], [method prefetch_files]); the file was there when its
		# folder was listed or it was named.
		var prefetched: Image = _take_prefetched(file_path)
		if prefetched == null:
			_warn_once(file_path, "%s could not be decoded" % file_path)
		else:
			result = ImageTexture.create_from_image(prefetched)
			result.resource_name = file_path.get_file()
	elif not FileAccess.file_exists(file_path):
		_warn_once(file_path, "%s is missing" % file_path)
	else:
		var image: Image = _load_image(file_path)
		if image == null:
			_warn_once(file_path, "%s could not be decoded" % file_path)
		else:
			result = ImageTexture.create_from_image(image)
			result.resource_name = file_path.get_file()
	if result != null and file_path.begins_with("res://assets/shot_effects_2019/"):
		result.set_meta(&"shot_frame", {"frameWidth": result.get_width(), "frameHeight": result.get_height(), "numFrames": 1, "fps": 0})
		var frame_path: String = file_path.get_base_dir().path_join("frame.json")
		if FileAccess.file_exists(frame_path):
			var authored: Variant = JSON.parse_string(FileAccess.get_file_as_string(frame_path))
			if authored is Dictionary:
				result.set_meta(&"shot_frame", authored)
	_textures[file_path] = result
	return result


## One image off disk, decoded by content first and by name second.
##
## The order matters. [method Image.load_from_file] picks its decoder from the extension and logs an
## engine error before failing, so the four `turret/snowman/m*/details.jpg` — PNG files with a
## `.jpg` name, 256 x 256 pixels, 63 513 to 90 528 bytes, read off disk — would log one error each
## on every load if it went first; and the release's pack holds the sheets re-encoded as WebP under their
## old names (client/deploy/windows/packer/content_converter.gd). Sniffing the magic bytes (GameDataImage)
## costs nothing and gets them all right, and `load_from_file` still covers what no signature names
## (tga, svg) and anything whose signature lied about its body.
static func _load_image(file_path: String) -> Image:
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(file_path)
	if bytes.is_empty():
		return null
	if not GameDataImage.sniff(bytes).is_empty():
		var image: Image = GameDataImage.decode(bytes)
		if image != null:
			return image
	var loaded: Image = Image.load_from_file(file_path)
	if loaded == null or loaded.is_empty():
		return null
	return loaded


## The slicing rule of `GraphicsUtils.getUVFramesFromTexture` (GraphicsUtils.as:64-100), transcribed:
## the cell is clamped to the texture (`Math.min`, :72 and :75), the counts are integer divisions
## (:73, :76) and the frame count is their product (:77). Nothing is hard-coded and nothing is
## rounded up, so a remainder on the right or bottom edge is simply never sampled.
##
## The texture is at least 1 x 1 pixel — [method _load_image] rejects an empty [Image] — so the two
## divisions below cannot divide by zero.
static func _build_sheet(sheet_texture: Texture2D, frame_width: int, frame_height: int,
		fps: float, frames: int = 0) -> Sheet:
	var texture_width: int = sheet_texture.get_width()
	var texture_height: int = sheet_texture.get_height()
	var cell_width: int = mini(frame_width, texture_width)
	var cell_height: int = mini(frame_height, texture_height)
	var built: Sheet = Sheet.new()
	built.texture = sheet_texture
	built.frame_size = Vector2i(cell_width, cell_height)
	built.columns = texture_width / cell_width
	built.rows = texture_height / cell_height
	built.frame_count = built.columns * built.rows
	if frames > 0:
		# `if (_arg_4 > 0 && _local_16 > _arg_4) _local_16 = _arg_4` (GraphicsUtils.as:78-81).
		built.frame_count = mini(built.frame_count, frames)
	built.fps = fps
	built._texture_size = Vector2(float(texture_width), float(texture_height))
	return built


# --- Sounds -------------------------------------------------------------------------------------


## An MP3 from raw bytes, exactly as [method BonusAssets.pickup_sound] does it
## (bonus_assets.gd:244-249) — the file is outside res:// so there is no importer and no
## `ResourceLoader` path to it. Setting `data` is also the decode: Godot clears it again when
## minimp3 cannot open the buffer, so an empty `data` afterwards is the failure test.
static func _mp3_stream(file_path: String, bytes: PackedByteArray) -> AudioStreamMP3:
	var stream: AudioStreamMP3 = AudioStreamMP3.new()
	stream.data = bytes
	if stream.data.is_empty():
		_warn_once(file_path, "%s is not readable as MP3 audio" % file_path)
		return null
	stream.loop = false
	stream.resource_name = file_path.get_file()
	return stream


## A RIFF/WAVE file. `AudioStreamWAV.load_from_buffer()` (Godot 4.4+) is the choice here rather than
## a bare warning, so that a `.wav` path works whatever is actually inside it; the alternative
## `AudioStreamMP3` cannot be made to read one. No weapon needs this today — the only RIFF file
## under `turret/` is the unreferenced `turret/snowman/expl.mp3` (163 858 bytes), and the three
## shaft `.wav` files hold MP3 and take [method _mp3_stream] instead — but the branch is what makes
## "a .wav path must also work" true rather than merely true by accident.
static func _wav_stream(file_path: String, bytes: PackedByteArray) -> AudioStreamWAV:
	var stream: AudioStreamWAV = AudioStreamWAV.load_from_buffer(bytes, {})
	if stream == null:
		_warn_once(file_path, "%s is a RIFF/WAVE file Godot could not read" % file_path)
		return null
	stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	stream.resource_name = file_path.get_file()
	return stream


# --- Helpers ------------------------------------------------------------------------------------


## True when [param bytes] carries [param signature] at [param offset]. A loop rather than
## `slice() == signature`, which would allocate a throwaway array on a path every single asset takes.
static func _starts_with(bytes: PackedByteArray, signature: PackedByteArray, offset: int) -> bool:
	if bytes.size() < offset + signature.size():
		return false
	for index: int in signature.size():
		if bytes[offset + index] != signature[index]:
			return false
	return true


## Pushes [param message] the first time [param key] is seen and never again, until
## [method clear_cache]. The texture and sound caches already cache their nulls, so a second lookup
## of a missing file is silent anyway; this exists for the misses that have no cache entry — an
## unset setting, an absent folder, a bad grid — and makes the rule uniform.
static func _warn_once(key: String, message: String) -> void:
	if _warned.has(key):
		return
	_warned[key] = true
	push_warning("WeaponAssets: " + message)
