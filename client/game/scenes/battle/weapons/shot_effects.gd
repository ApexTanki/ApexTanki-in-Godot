class_name ShotEffects
extends RefCounted
## November 2018's independent cosmetic slot. Colors never modify WeaponStats or hit detection.
## The imported atlas metadata is authoritative: padded cells are never played as animation frames.

const CATALOG: String = "res://assets/shot_effects_2019/catalog.json"
static var _data: Dictionary = {}

static func data() -> Dictionary:
	if _data.is_empty() and FileAccess.file_exists(CATALOG):
		var decoded: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
		if decoded is Dictionary:
			_data = decoded
	return _data

static func profiles(turret_id: String) -> Dictionary:
	return data().get("profiles", {}).get(turret_id, {})

static func profile(turret_id: String, effect_id: String = "") -> Dictionary:
	var variants: Dictionary = profiles(turret_id)
	for variant: Dictionary in variants.values():
		if str(variant.get("effectId", "")) == effect_id or str(variant.get("id", "")) == effect_id:
			return variant
	return variants.get("standard", {})

static func asset(turret_id: String, effect_id: String, role: String) -> String:
	return str(profile(turret_id, effect_id).get("assets", {}).get(role, ""))

## Every picture the profile [method profile] picks for [param turret_id] and [param effect_id] names, once each: what that
## weapon's effects will ask [WeaponAssets] for (battle.gd _prepare_look prefetches them for a tank built during play).
static func asset_paths(turret_id: String, effect_id: String) -> PackedStringArray:
	var paths: PackedStringArray = PackedStringArray()
	for path: Variant in (profile(turret_id, effect_id).get("assets", {}) as Dictionary).values():
		if path is String and String(path).get_extension().to_lower() in ["png", "jpg", "jpeg", "webp"] and not paths.has(path):
			paths.append(path)
	return paths

static func texture(turret_id: String, effect_id: String, role: String) -> Texture2D:
	var path: String = asset(turret_id, effect_id, role)
	return WeaponAssets.texture(path) if not path.is_empty() else null

static func sheet(turret_id: String, effect_id: String, role: String) -> WeaponAssets.Sheet:
	var path: String = asset(turret_id, effect_id, role)
	return WeaponAssets.sheet(path, 1, 1, 30.0) if not path.is_empty() else null

static func light_id(turret_id: String, effect_id: String, role: String, fallback: String) -> String:
	var id: String = str(profile(turret_id, effect_id).get("lights", {}).get(role, ""))
	return "shot2019:" + id if not id.is_empty() else fallback

static func light_animation(id: String) -> Dictionary:
	var source: Array = data().get("lights", {}).get(id.trim_prefix("shot2019:"), [])
	var frames: Array[Dictionary] = []
	for entry: Dictionary in source:
		var rgb: int = int(entry.get("color", 16777215))
		frames.append({"time_ms": int(entry.get("time", 0)), "color": Color8((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255),
			"intensity": float(entry.get("intensity", 1.0)), "attenuation_begin": float(entry.get("attenuationBegin", 0)) * 0.01,
			"attenuation_end": float(entry.get("attenuationEnd", 1000)) * 0.01})
	if frames.is_empty():
		return {}
	return {"duration_ms": frames.back()["time_ms"], "keyframes": frames,
		"intensity_from": frames.front()["intensity"], "intensity_to": frames.back()["intensity"],
		"attenuation_begin_from": frames.front()["attenuation_begin"], "attenuation_begin_to": frames.back()["attenuation_begin"],
		"attenuation_end_from": frames.front()["attenuation_end"], "attenuation_end_to": frames.back()["attenuation_end"], "color": frames.front()["color"]}

## The hues a coloured shot effect draws a 3D beam in ([ZapShot]), read off its own `trail` picture: [glow, core] — the
## alpha-weighted mean colour of the picture, and the mean of its nearly opaque texels. Empty for no effect, for the
## `standard` profile (the weapon keeps its own colours) and for a profile without a trail.
static var _trail_tints: Dictionary = {}

static func trail_tints(turret_id: String, effect_id: String) -> Array[Color]:
	var tints: Array[Color] = []
	if effect_id.is_empty() or str(profile(turret_id, effect_id).get("id", "standard")) == "standard":
		return tints
	var path: String = asset(turret_id, effect_id, "trail")
	if path.is_empty():
		return tints
	if _trail_tints.has(path):
		tints.assign(_trail_tints[path])
		return tints
	var picture: Texture2D = WeaponAssets.texture(path)
	var image: Image = picture.get_image() if picture != null else null
	if image == null or image.is_empty():
		return tints
	if image.is_compressed():
		image.decompress()
	var sum: Color = Color(0, 0, 0, 0)
	var opaque: Color = Color(0, 0, 0, 0)
	var opaque_count: int = 0
	for y: int in image.get_height():
		for x: int in image.get_width():
			var texel: Color = image.get_pixel(x, y)
			sum += Color(texel.r * texel.a, texel.g * texel.a, texel.b * texel.a, texel.a)
			if texel.a > 0.78:
				opaque += texel
				opaque_count += 1
	if sum.a <= 0.0:
		return tints
	var glow: Color = Color(sum.r / sum.a, sum.g / sum.a, sum.b / sum.a)
	var core: Color = Color(opaque.r / opaque_count, opaque.g / opaque_count, opaque.b / opaque_count) if opaque_count > 0 else glow
	tints = [glow, core]
	_trail_tints[path] = tints
	return tints

static func color(turret_id: String, effect_id: String, role: String = "shotLight") -> Color:
	var id: String = light_id(turret_id, effect_id, role, "")
	var animation: Dictionary = light_animation(id)
	return animation.get("color", Color.WHITE)

static func legacy_path(turret_id: String, effect_id: String, file_name: String, fallback: String) -> String:
	var roles: Dictionary = {}
	match turret_id:
		"smoky", "thunder":
			roles = {"fire.png": "explosion", "shot.png": "flame"}
		"twins":
			roles = {"explosion.png": "explosion", "charge.png": "shot", "shot.png": "muzzle"}
		"ricochet":
			roles = {"ricochet_explosion.png": "explosion", "ricochet_shot.png": "shot", "ricochet_shot_flash.png": "muzzle"}
		"railgun":
			roles = {"charge_part1.png": "part1", "charge_part2.png": "part2", "charge_part3.png": "part3", "railgun.png": "trail", "sh.png": "smoke"}
	var path: String = asset(turret_id, effect_id, str(roles.get(file_name, "")))
	return path if not path.is_empty() else fallback

static func event_light(turret_id: String, effect_id: String, event: String, fallback: String) -> String:
	var roles: Dictionary = {"muzzle": "shotLight", "explosion": "hitLight", "shot": "shellLight", "ricochet": "ricochetLight"}
	if turret_id == "railgun":
		roles = {"muzzle": "chargeLight", "explosion": "hitLight", "shot": "railLight"}
	return light_id(turret_id, effect_id, str(roles.get(event, "")), fallback)

static func garage_rows(turret_id: String, state: Dictionary) -> Array[Dictionary]:
	var cosmetics: Dictionary = state.get("shotEffects", {})
	var mounted: String = str(cosmetics.get("mounted", {}).get(turret_id, ""))
	var rows: Array[Dictionary] = []
	for entry: Dictionary in profiles(turret_id).values():
		var id: String = str(entry.get("effectId", ""))
		rows.append({"id": id, "name": entry.get("name", {}), "description": entry.get("description", {}),
			"owned": true, "mounted": id == mounted, "price": 0,
			"shotEffect": true, "turretId": turret_id})
	return rows

## Actual logos linked from the Material Megathread's Shot Effects section.
## A fixed 66px canvas fits the original garage row, whatever the source artwork resolution.
static var _icons: Dictionary = {}

static func icon(turret_id: String, effect_id: String) -> Texture2D:
	var path: String = str(profile(turret_id, effect_id).get("icon", ""))
	if path.is_empty():
		path = "res://assets/shot_effects_2019/logos/standard.png"
	if _icons.has(path):
		return _icons[path]
	var source: Texture2D = WeaponAssets.texture(path)
	if source == null:
		return null
	var pixels: Image = source.get_image()
	pixels.convert(Image.FORMAT_RGBA8)
	var fit: float = minf(66.0 / float(pixels.get_width()), 66.0 / float(pixels.get_height()))
	pixels.resize(maxi(1, int(roundf(pixels.get_width() * fit))), maxi(1, int(roundf(pixels.get_height() * fit))), Image.INTERPOLATE_LANCZOS)
	var canvas: Image = Image.create(66, 66, false, Image.FORMAT_RGBA8)
	canvas.fill(Color.TRANSPARENT)
	canvas.blit_rect(pixels, Rect2i(Vector2i.ZERO, pixels.get_size()), (Vector2i(66, 66) - pixels.get_size()) / 2)
	var made: Texture2D = ImageTexture.create_from_image(canvas)
	_icons[path] = made
	return made
