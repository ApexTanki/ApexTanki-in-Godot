class_name MapPreviews
extends RefCounted
## Static helpers shared by the lobby panels (and the battle HUD) to present a MapInfo
## Dictionary (docs/BATTLE_SPEC.md §1.1): preview texture from the map data folder,
## localized map name, and a battle's theme label and night badge. Never instantiated.

## The maps folder (server/maps, docs/MAP_LOADER.md "The map XML"). A map's preview is, first, the picture this
## game shot of it in the battle's own look — `<data_folder>/previews/<map folder>/<look>.jpg`, look = summer |
## autumn | storm | winter | summer_night | winter_night (get_look_texture(); tools/map_preview.gd --previews writes
## them) — and otherwise the picture that sits beside the map's XML under the same name,
## `<data_folder>/<MapInfo.preview>` ("Garadoki/map_garadoki.jpg"; the server names it when the file is there).
const SETTING_DATA_FOLDER: String = "game/maps/data_folder"
## Empty on purpose: project.godot [game] maps/data_folder (server/maps) is the one source.
const DEFAULT_DATA_FOLDER: String = ""
const LOOK_SUBPATH: String = "previews"
const LOOK_EXTENSION: String = ".jpg"
## Between a map's name and the battle's theme, as the battle list prints it ("Sandbox Autumn").
const LABEL_SEPARATOR: String = " "
## Wider preview images are downscaled to this width (aspect kept) before mipmaps are built. The sources
## are 750 x 500 and the create form draws them up to a third of the window wide (about 610 px at
## 1920 x 1080), so the cap is the source's own width: a smaller one would only be magnified again.
const MAX_PREVIEW_WIDTH: int = 750

## The four themes a battle can be created with (MapEnvironment.THEMES) → translation key.
##
## A catalog entry's theme (SUMMER / WINTER / SUMMER_NIGHT / SPACE) is an internal detail — it only says which map
## file a battle loads — and nothing user-facing names it, so it is not in this table at all.
const THEME_KEYS: Dictionary = {
	"HALLOWEEN": "MAP_THEME_HALLOWEEN",
	"SUMMER": "MAP_THEME_SUMMER",
	"AUTUMN": "MAP_THEME_AUTUMN",
	"WINTER": "MAP_THEME_WINTER",
	"STORM": "MAP_THEME_STORM",
}

## The moon badge the battle list puts after the map + theme caption when a battle is at night. It is
## the whole of how night mode shows in the list, which is why it is a picture rather than a word:
## the caption is already two words long and a third would push the map's name out of the row.
const NIGHT_ICON_PATH: String = "res://assets/icons/weather/night.svg"

## Absolute image path -> Texture2D (or null when the file is missing / unreadable).
static var _texture_cache: Dictionary = {}
## The night badge, loaded once per process; false = not looked up yet, null = the file is missing.
static var _night_icon: Variant = false


## A map's preview picture: the catalog entry's `preview` file below the maps folder and nowhere else. null when the
## entry names none (the server leaves it empty for a map with no picture beside its XML) or the file is unreadable —
## the panels then draw their own empty state. Both hits and misses are cached per absolute path.
static func get_texture(map: Dictionary) -> Texture2D:
	var path: String = preview_path(map)
	if path.is_empty():
		return null
	return _load_cached(path)


## A map's preview in a battle's look: the picture shot for [param theme] (one of MapEnvironment.THEMES) and
## [param night], or get_texture()'s when there is none for that look. [param map] is the catalog entry the look
## loads (the winter variant for WINTER, the night variant for a night that has one): its folder names the map.
static func get_look_texture(map: Dictionary, theme: String, night: bool) -> Texture2D:
	var path: String = look_preview_path(map, theme, night)
	if path.is_empty():
		return get_texture(map)
	return _load_cached(path)


## The absolute path of the look picture get_look_texture() would load, "" when there is none.
static func look_preview_path(map: Dictionary, theme: String, night: bool) -> String:
	var map_file: String = _read_string(map, "mapFile").replace("\\", "/")
	if map_file.is_empty() or map_file.contains("..") or map_file.contains(":") or map_file.is_absolute_path():
		return ""
	var root: String = _read_setting(SETTING_DATA_FOLDER, DEFAULT_DATA_FOLDER).replace("\\", "/").trim_suffix("/")
	if root.is_empty():
		return ""
	var path: String = root.path_join(LOOK_SUBPATH).path_join(map_file.get_base_dir()).path_join(look_name(theme, night) + LOOK_EXTENSION)
	return path if FileAccess.file_exists(path) else ""


## The file name of a battle's look: its theme in lower case, "_night" after it for a night battle on a theme that
## allows night (STORM does not), and a missing or unknown theme as "summer".
static func look_name(theme: String, night: bool) -> String:
	var look: String = MapEnvironment.normalize_theme(theme)
	var base: String = look.to_lower()
	return base + "_night" if night and MapEnvironment.theme_allows_night(look) else base


## The absolute path get_texture() would load for [param map], "" when there is none — the same decision without
## decoding anything, for the tools that check it. mapFile and preview come from the server catalog, so a path with a
## ".." or a drive stays out.
static func preview_path(map: Dictionary) -> String:
	var preview: String = _read_string(map, "preview").replace("\\", "/")
	if preview.is_empty() or preview.contains("..") or preview.contains(":") or preview.is_absolute_path():
		return ""
	var root: String = _read_setting(SETTING_DATA_FOLDER, DEFAULT_DATA_FOLDER).replace("\\", "/").trim_suffix("/")
	if root.is_empty():
		return ""
	var path: String = root.path_join(preview)
	return path if FileAccess.file_exists(path) else ""


## names[<UI language>] → names.en → name → id ("" when none is set).
static func display_name(map: Dictionary) -> String:
	var names_value: Variant = map.get("names")
	if names_value is Dictionary:
		var names: Dictionary = names_value
		var language: String = TranslationServer.get_locale().get_slice("_", 0).to_lower()
		var localized: String = _read_string(names, language)
		if not localized.is_empty():
			return localized
		localized = _read_string(names, "en")
		if not localized.is_empty():
			return localized
	var english: String = _read_string(map, "name")
	if not english.is_empty():
		return english
	return _read_string(map, "id")


## Translated theme label ("" for an unknown one).
static func theme_label(theme: String) -> String:
	var key: String = str(THEME_KEYS.get(theme.strip_edges().to_upper(), ""))
	if key.is_empty():
		return ""
	return TranslationServer.translate(key)


## The battle list's night badge, or null when its .svg is not in the project yet. Loaded once per
## process; a miss is remembered as null so the warning is pushed once and not once per drawn row.
static func night_icon() -> Texture2D:
	if _night_icon is Texture2D or _night_icon == null:
		return _night_icon as Texture2D
	# ResourceLoader.exists() rather than a bare load(): a freshly added .svg that Godot has not
	# imported yet must leave the row without a badge, not spam an error every time it is drawn.
	var texture: Texture2D = load(NIGHT_ICON_PATH) as Texture2D if ResourceLoader.exists(NIGHT_ICON_PATH) else null
	if texture == null:
		push_warning("MapPreviews: no night icon at %s" % NIGHT_ICON_PATH)
	_night_icon = texture
	return texture


## "Sandbox Autumn" — the map's localized name and the battle's theme, which is what the battle list
## and the map panel print. [param theme] is the BATTLE's theme (MapEnvironment.THEMES), not the
## catalog entry's own theme field; an empty or unknown one leaves just the name.
static func full_label(map: Dictionary, theme: String = "") -> String:
	var map_name: String = display_name(map)
	var label: String = theme_label(theme)
	if label.is_empty():
		return map_name
	if map_name.is_empty():
		return label
	return map_name + LABEL_SEPARATOR + label


## "Sandbox Autumn" for a BATTLE: full_label() of its catalog entry and its own theme, except that a battle
## whose map the catalog does not list (the list is still being fetched, or the map was removed since) prints
## the map name the SERVER sent — battle.mapName, then battle.mapId — with the theme after it. full_label()
## alone would print just the theme there ("Autumn"), because an empty map has no name to put it after.
static func battle_map_caption(battle: Dictionary, map_info: Dictionary) -> String:
	# "look", not "theme": a variable named `theme` is refused by the validator (it shadows Control.theme's name).
	var look: String = _read_string(battle, "theme")
	if not display_name(map_info).is_empty():
		return full_label(map_info, look)
	var caption: String = _read_string(battle, "mapName")
	if caption.is_empty():
		caption = _read_string(battle, "mapId")
	var label: String = theme_label(look)
	if caption.is_empty():
		return label
	return caption if label.is_empty() else caption + LABEL_SEPARATOR + label


## The battle's own title — [code]name[/code] on the Battle record (PROTOCOL.md → Battle), what its host
## typed into the create form or "<map> <MODE>" when they typed nothing — or "" when the record has none,
## which is what a server that predates the field sends. Every caller falls back to its old caption on ""
## instead of showing an empty title, so the field is optional on the client exactly as it is on the wire.
## The server already trims and caps it; the trim here only guards a hand-built record.
static func battle_name(battle: Dictionary) -> String:
	return _read_string(battle, "name").strip_edges()


static func clear_cache() -> void:
	_texture_cache.clear()



static func _load_cached(path: String) -> Texture2D:
	if _texture_cache.has(path):
		return _texture_cache[path] as Texture2D
	var texture: Texture2D = _load_texture(path)
	_texture_cache[path] = texture
	return texture


static func _load_texture(path: String) -> Texture2D:
	# The relative parts come from the server catalog: never step out of the configured folders.
	if path.contains(".."):
		return null
	if not FileAccess.file_exists(path):
		return null
	var image: Image = _load_image_by_content(path)
	if image == null or image.is_empty():
		push_warning("MapPreviews: cannot read preview image %s" % path)
		return null
	# A source wider than the cap is brought down to it to keep memory and mipmap time down.
	var image_width: int = image.get_width()
	if image_width > MAX_PREVIEW_WIDTH:
		var scaled_height: int = maxi(1, int(float(MAX_PREVIEW_WIDTH) * float(image.get_height()) / float(image_width)))
		image.resize(MAX_PREVIEW_WIDTH, scaled_height, Image.INTERPOLATE_LANCZOS)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## Decodes [param path] by WHAT IS IN THE FILE, not by its extension.
##
## Image.load_from_file() picks its decoder from the extension, so a picture saved as PNG and named
## .jpg fails to load with nothing but "cannot read" to go on. That is not hypothetical: the first two
## previews the owner put in a map folder — Garadoki's preview.jpg and preview_winter.jpg — are both
## PNG files (they start with the 89 50 4E 47 signature), which every image viewer opens happily
## because viewers sniff the content. A preview is a picture somebody dropped into a folder, so this
## sniffs the four signatures Image can decode and only falls back to the extension when none matches.
static func _load_image_by_content(path: String) -> Image:
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(path)
	if bytes.size() < 12:
		return Image.load_from_file(path)
	var image: Image = Image.new()
	var error: Error = ERR_FILE_UNRECOGNIZED
	if bytes[0] == 0x89 and bytes[1] == 0x50 and bytes[2] == 0x4E and bytes[3] == 0x47:
		error = image.load_png_from_buffer(bytes)
	elif bytes[0] == 0xFF and bytes[1] == 0xD8 and bytes[2] == 0xFF:
		error = image.load_jpg_from_buffer(bytes)
	elif bytes.slice(0, 4).get_string_from_ascii() == "RIFF" and bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
		error = image.load_webp_from_buffer(bytes)
	elif bytes[0] == 0x42 and bytes[1] == 0x4D:
		error = image.load_bmp_from_buffer(bytes)
	else:
		return Image.load_from_file(path)
	return image if error == OK else null


static func _read_setting(setting: String, default_value: String) -> String:
	var value: Variant = ProjectSettings.get_setting(setting, default_value)
	if value is String and not (value as String).is_empty():
		return value as String
	return default_value


static func _read_string(data: Dictionary, key: String) -> String:
	var value: Variant = data.get(key)
	if value is String:
		return value as String
	return ""
