@tool
class_name ClassicSkin
extends RefCounted
## Original SWF linkage names remain the identity of the extracted art.

const ASSET_ROOT: String = "res://assets/legacy/"
const SYMBOL_INDEX: String = ASSET_ROOT + "symbols.json"
static var _symbols: Dictionary = {}
static var _textures: Dictionary[String, Texture2D] = {}


static func texture(symbol: String) -> Texture2D:
	if _textures.has(symbol):
		return _textures[symbol]
	if _symbols.is_empty() and FileAccess.file_exists(SYMBOL_INDEX):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SYMBOL_INDEX))
		if parsed is Dictionary:
			_symbols = parsed
	var filename: String = str(_symbols.get(symbol, symbol + ".png"))
	var path: String = ASSET_ROOT + filename
	if not ResourceLoader.exists(path):
		push_warning("Original UI texture is missing: " + symbol)
		return null
	var result: Texture2D = load(path) as Texture2D
	_textures[symbol] = result
	return result


## [param premium] (premium account port, owner request of 2026-10-25: premium rank icons are shown to everyone): the
## small icon becomes `PremiumRankBitmaps.smallRanks[rank - 1]` and the big one `PremiumRankBitmaps.bigRanks[rank - 1]`
## (client-main forms/ranks/SmallRankIcon.as, BigRankIcon.as `createPremiumRankBitmap`). The top bar does NOT take the
## big premium art: it keeps RangIconNormal over [constant PREMIUM_BG_SYMBOL] (RangIconNormal.as `premiumR`).
static func rank_texture(rank_id: String, small: bool = false, premium: bool = false) -> Texture2D:
	var rank_number: int = GarageFormat.rank_index(rank_id) + 1
	if premium:
		return texture((PREMIUM_SMALL_RANK_SYMBOL if small else PREMIUM_BIG_RANK_SYMBOL) % clampi(rank_number, 1, RANK_COUNT))
	if small:
		return texture("controls.rangicons.RangIcon_p%d" % rank_number)
	return texture("controls.rangicons.RangIconNormal_p%d" % rank_number)


# --- Premium account (owner request of 2026-10-25; docs/UI_SPEC.md "Premium account") --------------------------------

const RANK_COUNT: int = 31
## forms/ranks/SmallRankIcon.as: DefaultRanksBitmaps.smallRanks (12 × 12) / PremiumRankBitmaps.smallRanks (18 × 18).
const DEFAULT_SMALL_RANK_SYMBOL: String = "forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d"
const PREMIUM_SMALL_RANK_SYMBOL: String = "forms.ranks.PremiumRankBitmaps_bitmapSmallRank%02d"
## forms/ranks/BigRankIcon.as: PremiumRankBitmaps.bigRanks (74 × 74).
const PREMIUM_BIG_RANK_SYMBOL: String = "forms.ranks.PremiumRankBitmaps_bitmapBigRank%02d"
## controls/rangicons/PremiumBG.as (74 × 74): the plate RangIconNormal.premiumR lays under the top bar's rank.
const PREMIUM_BG_SYMBOL: String = "controls.rangicons.PremiumBG"


## The `SmallRankIcon(rank, premium)` art symbol for a rank index 1..31 (an index outside it shows the last rank, as
## SmallRankIcon.createDefaultRankBitmap / createPremiumRankBitmap do).
static func small_rank_symbol(rank: int, premium: bool = false) -> String:
	var index: int = rank if rank >= 1 and rank <= RANK_COUNT else RANK_COUNT
	return (PREMIUM_SMALL_RANK_SYMBOL if premium else DEFAULT_SMALL_RANK_SYMBOL) % index


## The `SmallRankIcon(rank, premium)` texture (the battle HUD's rank icon: chat, kill feed, titles, results).
static func small_rank_texture(rank: int, premium: bool = false) -> Texture2D:
	return texture(small_rank_symbol(rank, premium))


## Whether a PlayerRef / result row / chat message says its player has premium (`premium: true`; an absent key, a null
## or anything else is not premium — docs/PROTOCOL.md).
static func is_premium(entry: Dictionary) -> bool:
	var value: Variant = entry.get("premium", false)
	return value is bool and bool(value)


static func strip(prefix: String, state: String = "UP", border: int = 7) -> ClassicStyleBox:
	var box: ClassicStyleBox = ClassicStyleBox.new()
	box.horizontal_strip = true
	box.edge_size = Vector2(border, 0)
	box.left_texture = texture(prefix + state + "_LEFT")
	box.center_texture = texture(prefix + state + "_CENTER")
	box.right_texture = texture(prefix + state + "_RIGHT")
	box.set_content_margin_all(0)
	box.content_margin_left = border
	box.content_margin_right = border
	return box


static func window(inner: bool = false) -> ClassicStyleBox:
	var box: ClassicStyleBox = ClassicStyleBox.new()
	var prefix: String = "assets.windowinner.bitmaps.WindowInner" if inner else "assets.window.bitmaps.Window"
	var corner_ids: Array[int] = []
	corner_ids.assign([441, 426, 422, 437] if inner else [139, 145, 149, 152])
	box.edge_size = Vector2.ONE * (6 if inner else 11)
	box.background_inset = 1 if inner else 7
	box.set_content_margin_all(box.edge_size.x)
	box.center_texture = texture(prefix + "BGTile")
	box.top_texture = texture(prefix + "Top")
	box.bottom_texture = texture(prefix + "Bottom")
	box.left_texture = texture(prefix + "Left")
	box.right_texture = texture(prefix + "Right")
	box.top_left_texture = texture("character_%d" % corner_ids[0])
	box.top_right_texture = texture("character_%d" % corner_ids[1])
	box.bottom_left_texture = texture("character_%d" % corner_ids[2])
	box.bottom_right_texture = texture("character_%d" % corner_ids[3])
	return box


static func inner_window(tint: String = "green") -> ClassicStyleBox:
	var box: ClassicStyleBox = window(true)
	box.center_texture = null
	match tint:
		"red":
			box.fill_color = Color.hex(0x621700ff)
			box.glow_texture = texture("character_433")
		"blue":
			box.fill_color = Color.hex(0x002c59ff)
			box.glow_texture = texture("character_431")
		"green":
			box.fill_color = Color.hex(0x0c220dff)
			box.glow_texture = texture("character_429")
	return box


static func apply_window(panel: Control, title_key: String = "") -> void:
	var box: ClassicStyleBox = window()
	var caption_ids: Dictionary = {
		"LOBBY_CHAT_HEADER": [16, 60], "BATTLE_LIST_HEADER": [18, 62],
		"MAP_PANEL_HEADER": [20, 64], "GARAGE_YOUR_TANK": [24, 68],
		"GARAGE_INFORMATION": [26, 70], "BATTLE_CREATE": [22, 66],
		"SETTINGS_TITLE": [40, 86], "AUTH_TAB_LOGIN": [8, 54],
		"AUTH_TAB_REGISTER": [6, 52],
		"SHOP_WINDOW_TITLE": [34, 80],
	}
	if caption_ids.has(title_key):
		var ids: Array = caption_ids[title_key]
		var locale_index: int = 1 if TranslationServer.get_locale().begins_with("ru") else 0
		box.header_texture = texture("character_%d" % int(ids[locale_index]))
		box.header_background = texture("character_3" if box.header_texture.get_width() > 166 else "character_14")
	panel.add_theme_stylebox_override("panel", box)


## The DefaultButton look (controls/DefaultButton.as → ColorButton.setStyle("def"), ColorButton.as:215-236): the button_def_
## UP / OVER / DOWN strips and the shared button_OFF strip while disabled, a white 12 px label with the DropShadowFilter
## (1, 45°, black, 0.7) of ColorButton.as:57, the label 1 px lower while held (:95-98). Hoisted here for the garage's
## purchase confirmation (supplies rebuild, docs/GARAGE_SPEC.md "ConfirmAlert"); the same look as
## ContainerWindow.style_default_button, which predates this helper.
static func style_default_button(button: Button) -> void:
	button.begin_bulk_theme_override()
	var states: Dictionary = {"normal": "UP", "hover": "OVER", "pressed": "DOWN", "hover_pressed": "DOWN"}
	for state: String in states:
		var style: ClassicStyleBox = strip("assets.button.button_def_", String(states[state]), 7)
		style.content_margin_top = 2 if state == "pressed" or state == "hover_pressed" else 0
		button.add_theme_stylebox_override(state, style)
	button.add_theme_stylebox_override("disabled", strip("assets.button.button_", "OFF", 7))
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_font_size_override("font_size", 12)
	for color_name: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"font_focus_color", "font_disabled_color"]:
		button.add_theme_color_override(color_name, Color.WHITE)
	button.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.7))
	button.add_theme_constant_override("shadow_offset_x", 1)
	button.add_theme_constant_override("shadow_offset_y", 1)
	button.focus_mode = Control.FOCUS_NONE
	button.clip_text = true
	button.end_bulk_theme_override()
