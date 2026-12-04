class_name GarageFormat
extends RefCounted
## Pure formatting / lookup helpers shared by the garage screens (docs/GARAGE_SPEC.md §3 "Helpers").
## Every function tolerates {} items, {} state, missing keys, JSON nulls and JSON floats.

## U+2009 THIN SPACE between thousands groups: "17 600".
const THOUSANDS_SEPARATOR: String = " "
## The RSC client's Money.numToString groups with a plain space (RSCD controls/Money.as:37-59); the modification table prints
## its prices so (the widest price places the rank and badge columns, ModTable.as:124-136).
const RSC_MONEY_SEPARATOR: String = " "
const SECONDS_PER_DAY: int = 86400
const SECONDS_PER_HOUR: int = 3600
const FALLBACK_LOCALE: String = "en"
## The 31 rank ids in ladder order (docs/RANKS.md §1): index 0 = recruit … 30 = legend, the top rank.
const RANK_IDS: Array[String] = [
	"recruit",
	"private",
	"gefreiter",
	"corporal",
	"master_corporal",
	"sergeant",
	"staff_sergeant",
	"master_sergeant",
	"first_sergeant",
	"sergeant_major",
	"warrant_officer_1",
	"warrant_officer_2",
	"warrant_officer_3",
	"warrant_officer_4",
	"warrant_officer_5",
	"third_lieutenant",
	"second_lieutenant",
	"first_lieutenant",
	"captain",
	"major",
	"lieutenant_colonel",
	"colonel",
	"brigadier",
	"major_general",
	"lieutenant_general",
	"general",
	"marshal",
	"field_marshal",
	"commander",
	"generalissimo",
	"legend",
]
## "YYYY-MM-DDTHH:MM:SS" — everything after (fraction, Z, offset) is dropped by parse_utc().
const ISO_DATETIME_LENGTH: int = 19
const ISO_DATE_LENGTH: int = 10
## Paint previews: the TankiVerse container paints (PNG) and the paints of the paints folder (WebP, owner request of 2026-10-06).
const PAINT_PREVIEW_FOLDER: String = "res://assets/tankiverse/paints/"
const TLVK_PREVIEW_FOLDER: String = "res://assets/tankiverse/paints/tlvk/"
## paint_swatch(): the size of a folder-paint thumbnail and the width of its darker frame; one texture per colour.
const PAINT_SWATCH_SIZE: Vector2i = Vector2i(166, 106)
const PAINT_SWATCH_FRAME: int = 3
static var _paint_swatches: Dictionary[String, Texture2D] = {}


# --- Prices ------------------------------------------------------------------------------------


## "17 600" (thousands separated by a thin space, or by [param separator]); negative values keep their sign.
static func price(value: int, separator: String = THOUSANDS_SEPARATOR) -> String:
	var digits: String = str(absi(value))
	var grouped: String = ""
	var count: int = 0
	var index: int = digits.length() - 1
	while index >= 0:
		grouped = digits[index] + grouped
		count += 1
		if count % 3 == 0 and index > 0:
			grouped = separator + grouped
		index -= 1
	if value < 0:
		return "-" + grouped
	return grouped


## ceil(price * (100 - d) / 100) while the item's sale is active, else [param price] (server rule).
static func discounted_price(price_value: int, item: Dictionary, now_unix: float) -> int:
	if price_value <= 0:
		return maxi(price_value, 0)
	if not discount_active(item, now_unix):
		return price_value
	var percent: int = clampi(_read_int(item, "discountPercent", 0), 0, 100)
	# Integer ceiling division keeps 199 300 · 50 % = 99 650 exact (no float rounding).
	@warning_ignore("integer_division")
	var discounted: int = (price_value * (100 - percent) + 99) / 100
	return discounted


## True when discountPercent > 0 and discountEndsAtUtc lies in the future (server clock).
static func discount_active(item: Dictionary, now_unix: float) -> bool:
	var percent: int = _read_int(item, "discountPercent", 0)
	if percent <= 0:
		return false
	var ends_at: float = parse_utc(_read_string(item, "discountEndsAtUtc"))
	if ends_at <= 0.0:
		return false
	return ends_at > now_unix


## "6d 18h" via GARAGE_TIME_LEFT_FORMAT while the sale is active, "" otherwise (floors to whole
## hours). Inside the last day only the hours are shown ("5h" via GARAGE_TIME_LEFT_HOURS_FORMAT,
## never below "1h") instead of "0d 5h" / "0d 0h".
static func time_left(item: Dictionary, now_unix: float) -> String:
	if not discount_active(item, now_unix):
		return ""
	var ends_at: float = parse_utc(_read_string(item, "discountEndsAtUtc"))
	var remaining: int = int(floor(ends_at - now_unix))
	if remaining <= 0:
		return ""
	@warning_ignore("integer_division")
	var days: int = remaining / SECONDS_PER_DAY
	@warning_ignore("integer_division")
	var hours: int = (remaining % SECONDS_PER_DAY) / SECONDS_PER_HOUR
	# Static context: no Object.tr(); TranslationServer returns a StringName, so convert before format().
	if days <= 0:
		var hours_template: String = String(TranslationServer.translate("GARAGE_TIME_LEFT_HOURS_FORMAT"))
		return hours_template.format({"hours": maxi(hours, 1)})
	var template: String = String(TranslationServer.translate("GARAGE_TIME_LEFT_FORMAT"))
	return template.format({"days": days, "hours": hours})


# --- Localised server text -----------------------------------------------------------------------


## {en, ru} → text for [param locale] ("en", "ru", "ru_RU"…), falling back to en, then to the
## first non-empty value; a plain String is returned as is; null → ""; anything else → str().
static func localized(text: Variant, locale: String) -> String:
	match typeof(text):
		TYPE_NIL:
			return ""
		TYPE_STRING, TYPE_STRING_NAME:
			return str(text)
		TYPE_DICTIONARY:
			var texts: Dictionary = text
			var wanted: String = locale.strip_edges()
			var candidates: Array[String] = []
			if not wanted.is_empty():
				candidates.append(wanted)
				var language: String = wanted.substr(0, 2).to_lower()
				if language != wanted:
					candidates.append(language)
			candidates.append(FALLBACK_LOCALE)
			for candidate: String in candidates:
				var found: String = _read_string(texts, candidate)
				if not found.is_empty():
					return found
			for key: Variant in texts.keys():
				var any_value: Variant = texts[key]
				if typeof(any_value) == TYPE_STRING and not str(any_value).is_empty():
					return str(any_value)
			return ""
		_:
			return str(text)


# --- GarageState lookups -------------------------------------------------------------------------


## Modification level of an owned item, -1 when the item is not in state.items.
static func owned_level(state: Dictionary, item_id: String) -> int:
	if item_id.is_empty():
		return -1
	var items_value: Variant = state.get("items", [])
	if typeof(items_value) != TYPE_ARRAY:
		return -1
	var items: Array = items_value
	for entry: Variant in items:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var entry_dict: Dictionary = entry
		if _read_string(entry_dict, "itemId") == item_id:
			return maxi(_read_int(entry_dict, "modification", 0), 0)
	return -1


## True when state.equipped names this item in the slot of its category (turret/hull/paint), or — a protection module
## (owner request of 2026-10-25) — when one of the three `resistances` slots holds it.
static func is_equipped(state: Dictionary, item: Dictionary) -> bool:
	var item_id: String = _read_string(item, "id")
	if item_id.is_empty():
		return false
	if ResistanceModules.is_module(item):
		return ResistanceModules.slot_of(state, item_id) >= 0
	var equipped_value: Variant = state.get("equipped", {})
	if typeof(equipped_value) != TYPE_DICTIONARY:
		return false
	var equipped: Dictionary = equipped_value
	var slot_key: String = ""
	match _read_string(item, "category").strip_edges().to_lower():
		GarageStats.CATEGORY_TURRET:
			slot_key = "turretId"
		GarageStats.CATEGORY_HULL:
			slot_key = "hullId"
		GarageStats.CATEGORY_PAINT:
			slot_key = "paintId"
		_:
			return false
	return _read_string(equipped, slot_key) == item_id


## Quantity of a supply in state.supplies, 0 when absent.
static func supply_count(state: Dictionary, item_id: String) -> int:
	if item_id.is_empty():
		return 0
	var supplies_value: Variant = state.get("supplies", {})
	if typeof(supplies_value) != TYPE_DICTIONARY:
		return 0
	var supplies: Dictionary = supplies_value
	return maxi(_read_int(supplies, item_id, 0), 0)


## The `stats` object of [param item]'s [param modification] — the catalog's `modifications[n].stats` of the entry whose
## `level` is [param modification] (an entry without `level` counts as its index) — as a copy, so nothing written to it
## reaches the catalog. {} when the item has no such modification or the modification no stats.
## The highest modification [param item] lists (its `modifications` size − 1): 4 for a turret (M4), 30 for a hull (levels
## 0..30 since the owner's rebalance of 2026-11-05); [param fallback] when the entry lists none (the catalog not loaded).
static func max_modification(item: Dictionary, fallback: int) -> int:
	var entries: Variant = item.get("modifications")
	if entries is Array and not (entries as Array).is_empty():
		return (entries as Array).size() - 1
	return fallback


## True for a hull: it has levels (0..30) where a turret has modifications (M0..M4), owner rebalance of 2026-11-05.
static func has_levels(item: Dictionary) -> bool:
	return _read_string(item, "category").strip_edges().to_lower() == "hull"


static func modification_stats(item: Dictionary, modification: int) -> Dictionary:
	var entries: Variant = item.get("modifications")
	if not (entries is Array):
		return {}
	var list: Array = entries
	for index: int in list.size():
		if list[index] is Dictionary and _read_int(list[index] as Dictionary, "level", index) == modification:
			var stats: Variant = (list[index] as Dictionary).get("stats")
			return (stats as Dictionary).duplicate() if stats is Dictionary else {}
	return {}


## What is mounted on [param item_id] in a state map of docs/GARAGE_2017_2019_SPEC.md §6.2 of the shape
## `{ owned: [id], mounted: { <itemId>: id } }` — [param map_key] is "skins" (turrets and hulls). "" is the standard
## look: nothing mounted, or no such map.
static func mounted_id(state: Dictionary, map_key: String, item_id: String) -> String:
	var map_value: Variant = state.get(map_key)
	if typeof(map_value) != TYPE_DICTIONARY:
		return ""
	var mounted_value: Variant = (map_value as Dictionary).get("mounted")
	if typeof(mounted_value) != TYPE_DICTIONARY:
		return ""
	return _read_string(mounted_value as Dictionary, item_id)


## True when [param owned_id] is in `owned` of such a state map ([param map_key]: "skins").
static func is_owned_in(state: Dictionary, map_key: String, owned_id: String) -> bool:
	var map_value: Variant = state.get(map_key)
	if owned_id.is_empty() or typeof(map_value) != TYPE_DICTIONARY:
		return false
	var owned_value: Variant = (map_value as Dictionary).get("owned")
	if typeof(owned_value) != TYPE_ARRAY:
		return false
	for entry: Variant in (owned_value as Array):
		if (entry is String or entry is StringName) and String(entry) == owned_id:
			return true
	return false


## The skins the catalog lists for a turret or hull — `GarageItemDto.skins`, each
## `{ id, type: "xt"|"lc"|"tx", name {en,ru}, description {en,ru}, price: int|null }`
## (docs/GARAGE_2017_2019_SPEC.md §6.1) — in catalog order; [] for an item without the field (a paint, a supply, an older
## server).
static func skins_of(item: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var skins_value: Variant = item.get("skins")
	if typeof(skins_value) != TYPE_ARRAY:
		return result
	for entry: Variant in (skins_value as Array):
		if entry is Dictionary and not _read_string(entry as Dictionary, "id").is_empty():
			result.append(entry)
	return result


## The catalog skin [param skin_id] of [param item], {} when the item lists no such skin.
static func find_skin(item: Dictionary, skin_id: String) -> Dictionary:
	if skin_id.is_empty():
		return {}
	for skin: Dictionary in skins_of(item):
		if _read_string(skin, "id") == skin_id:
			return skin
	return {}


## The 64 × 64 type icon of a skin: XT and Legacy (LC), the two types of the owner's icon library
## (`forms.itemscategory.skin.SkinContainer_gg6` and `_gg2`, docs/GARAGE_2017_2019_SPEC.md §5.10), and Tanki X XT (TX), TL's
## `images/skin_tx_icon` as `_tx` (not from the SWF, so not named gg<n>). Prime, Demonic, Ultra and Dark were removed on 2026-10-15
## (owner: "leave only Legacy, XT and Tanki X XT"); "" for a type that is not shipped.
const SKIN_TYPE_ICONS: Dictionary[String, String] = {
	"xt": "forms.itemscategory.skin.SkinContainer_gg6",
	"lc": "forms.itemscategory.skin.SkinContainer_gg2",
	"tx": "forms.itemscategory.skin.SkinContainer_tx",
}


static func skin_icon_symbol(skin: Dictionary) -> String:
	return SKIN_TYPE_ICONS.get(_read_string(skin, "type").to_lower(), "")


## The type icon of a skin known only by its id — a container's reward names nothing else — read from the id itself:
## skin ids are `<item>_<type>`. "" for an id without a shipped type.
static func skin_icon_symbol_of_id(skin_id: String) -> String:
	var split: int = skin_id.rfind("_")
	return SKIN_TYPE_ICONS.get(skin_id.substr(split + 1).to_lower(), "") if split > 0 else ""


## How many containers of [param container_id] state.containers holds, 0 when absent
## (docs/GARAGE_SPEC.md §10; the server lists only kinds with a count above zero, like supplies).
static func container_count(state: Dictionary, container_id: String) -> int:
	if container_id.is_empty():
		return 0
	var containers_value: Variant = state.get("containers", {})
	if typeof(containers_value) != TYPE_DICTIONARY:
		return 0
	var containers: Dictionary = containers_value
	return maxi(_read_int(containers, container_id, 0), 0)


## The catalog item's `purchasable` flag (the server refuses a buy of such an item with `not_for_sale`): false for an
## item that is only ever granted, never sold; an absent flag — any other item, and any older server — is true.
## PROJECT_POLICY: the reference sells every colormap it lists.
static func is_purchasable(item: Dictionary) -> bool:
	var value: Variant = item.get("purchasable", true)
	return not (value is bool and not value)


# --- Product kits (docs/KITS_SPEC.md) -------------------------------------------------------------------------------

## The category the Kits tab lists. A kit is not a catalog item: its definition comes from the catalog's `kits` and its
## price from the state's `kits` offers, and [method kit_view] joins the two into a card-shaped dictionary.
const CATEGORY_KIT: String = "kit"
## A kit view's id: the kit ids share no namespace with the items' ("striker" is a kit and a turret), so the views are named
## `kit_<id>` and nothing that looks an item up by id can take one for the other.
const KIT_ID_PREFIX: String = "kit_"
## The kit pictures (164 x 106, RGBA): RSC's own where RSC has the kit, rendered from this game's tanks otherwise
## (tools/build_kit_previews.gd).
const KIT_PREVIEW_FOLDER: String = "res://assets/kits/"


## The kits on offer to the player ([param state].kits, in the server's order: rank, then price) joined with their
## definitions ([param definitions], the catalog's `kits`): one [method kit_view] each. A definition the client does not know
## (a newer server) is skipped.
static func kit_views(definitions: Array, catalog: Array, state: Dictionary) -> Array:
	var by_id: Dictionary = {}
	for definition: Variant in definitions:
		if definition is Dictionary:
			by_id[_read_string(definition, "id")] = definition
	var views: Array = []
	var offers_value: Variant = state.get("kits", [])
	if typeof(offers_value) != TYPE_ARRAY:
		return views
	for offer: Variant in (offers_value as Array):
		if not (offer is Dictionary):
			continue
		var kit_id: String = _read_string(offer, "kitId")
		if by_id.has(kit_id):
			views.append(kit_view(by_id[kit_id], offer, catalog, state))
	return views


## One kit as the strip and the information panel read it: a catalog-item-shaped dictionary (`id` is
## [constant KIT_ID_PREFIX] + the kit id, `category` "kit", one modification whose `price` is the kit's price now and whose
## `minRankId` is the rank the kit asks for, so the rank lock reads like an item's) plus `kitId`, `kind`, `fullPrice`
## (the items' sum, the kit's discount not yet taken off) and `lines` (what is in it, see [method kit_lines]). The sale
## fields carry the kit's OWN discount: `discountEndsAtUtc` is the end of the rotation period, null for a supply kit.
static func kit_view(definition: Dictionary, offer: Dictionary, catalog: Array, state: Dictionary) -> Dictionary:
	var kit_id: String = _read_string(definition, "id")
	var price: int = maxi(_read_int(offer, "price", 0), 0)
	var ends_at: String = _read_string(offer, "expiresAtUtc")
	var rank_id: String = _read_string(definition, "minRankId")
	return {
		"id": KIT_ID_PREFIX + kit_id,
		"kitId": kit_id,
		"category": CATEGORY_KIT,
		"kind": _read_string(definition, "kind"),
		"name": definition.get("name", kit_id),
		"description": definition.get("description", ""),
		"discountPercent": _read_int(definition, "discountPercent", 0),
		"discountEndsAtUtc": ends_at if not ends_at.is_empty() else null,
		"fullPrice": maxi(_read_int(offer, "fullPrice", price), 0),
		"price": price,
		"modifications": [{
			"level": 0,
			"price": price,
			"minRankId": rank_id if not rank_id.is_empty() else "recruit",
			"stats": {},
		}],
		"lines": kit_lines(definition, catalog, state),
	}


## What a kit holds, one dictionary per item in the kit's order: `name` (the catalog's {locale: text}), `category`,
## `level` (the modification the kit gives), `quantity` and `owned` (a turret, hull or paint the player has at that
## modification or higher). An item the catalog does not list keeps its id for a name.
static func kit_lines(definition: Dictionary, catalog: Array, state: Dictionary) -> Array:
	var by_id: Dictionary = {}
	for entry: Variant in catalog:
		if entry is Dictionary:
			by_id[_read_string(entry, "id")] = entry
	var lines: Array = []
	var items_value: Variant = definition.get("items", [])
	if typeof(items_value) != TYPE_ARRAY:
		return lines
	for entry: Variant in (items_value as Array):
		if not (entry is Dictionary):
			continue
		var item_id: String = _read_string(entry, "itemId")
		var level: int = maxi(_read_int(entry, "modification", 0), 0)
		var item: Dictionary = by_id.get(item_id, {})
		var category: String = _read_string(item, "category")
		lines.append({
			"itemId": item_id,
			"name": item.get("name", item_id),
			"category": category,
			"level": level,
			"quantity": maxi(_read_int(entry, "quantity", 1), 1),
			"owned": category != "supply" and owned_level(state, item_id) >= level,
		})
	return lines


## "Thunder M2", "Rustle", "Repair Kit ×100": one [method kit_lines] entry as a line of text in [param locale].
static func kit_line_text(line: Dictionary, locale: String) -> String:
	var text: String = localized(line.get("name", ""), locale)
	if text.is_empty():
		text = _read_string(line, "itemId")
	var category: String = _read_string(line, "category")
	if category == "turret":
		text += " M%d" % maxi(_read_int(line, "level", 0), 0)
	elif category == "hull":
		# A hull has levels since 2026-11-05: "Mammoth Level 8".
		text += " " + TranslationServer.translate("GARAGE_LEVEL_FORMAT").format({"n": maxi(_read_int(line, "level", 0), 0)})
	elif _read_int(line, "quantity", 1) > 1:
		text += " ×%d" % _read_int(line, "quantity", 1)
	return text


## The picture of a kit: `res://assets/kits/<kit id>.png` when it exists; otherwise the classic picture of the first turret
## or hull it holds at its modification, or a supply kit's repair kit. "" when nothing fits.
static func kit_image_path(view: Dictionary) -> String:
	var kit_id: String = _read_string(view, "kitId")
	if kit_id.is_empty() or not kit_id.is_valid_filename():
		return ""
	var path: String = KIT_PREVIEW_FOLDER + kit_id + ".png"
	if ResourceLoader.exists(path):
		return path
	var lines_value: Variant = view.get("lines", [])
	if typeof(lines_value) == TYPE_ARRAY:
		for line: Variant in (lines_value as Array):
			if not (line is Dictionary):
				continue
			var item_id: String = _read_string(line, "itemId")
			var category: String = _read_string(line, "category")
			if (category == "turret" or category == "hull") and item_id.is_valid_filename():
				# The model's picture: a turret's M3, a hull its level's band (TankModel.art_level_of).
				var art: int = TankModel.art_level_of(category, _read_int(line, "level", 0))
				var classic: String = "res://assets/classic_garage/%s_m%d.png" % [item_id, art]
				if ResourceLoader.exists(classic):
					return classic
	return supply_image_path("repair_kit") if _read_string(view, "kind") == "supply" else ""


## The item picture of a kit view's id, "" for anything that is not one.
static func kit_id_of(item_id: String) -> String:
	return item_id.substr(KIT_ID_PREFIX.length()) if item_id.begins_with(KIT_ID_PREFIX) else ""


## A random UUID v4 ("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"), the container opening's request id
## (docs/GARAGE_SPEC.md §10; ASSUMPTION: the reference has no request ids). 16 bytes from the OS
## cryptographic generator with the version and variant bits set.
static func new_request_id() -> String:
	var bytes: PackedByteArray = Crypto.new().generate_random_bytes(16)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	var hex: String = bytes.hex_encode()
	return "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20, 12)]


## The TankiVerse picture of a garage item that has no original classic_garage art: the paints the
## container pool added (res://assets/tankiverse/paints/<id>.png), the containers
## (res://assets/tankiverse/containers/<id>.png) — docs/GARAGE_SPEC.md §10 — and the Gold Box supply
## (res://assets/tankiverse/supplies/gold.png, the goldbox port). "" when there is none.
static func tankiverse_item_image_path(item_id: String) -> String:
	if item_id.is_empty() or not item_id.is_valid_filename():
		return ""
	var paint_path: String = paint_preview_path(item_id)
	if not paint_path.is_empty():
		return paint_path
	# supplies/: the Gold Box's reference preview (goldbox port, assets/tankiverse/supplies/README.md).
	for folder: String in ["res://assets/tankiverse/containers/", "res://assets/tankiverse/supplies/"]:
		var path: String = folder + item_id + ".png"
		if ResourceLoader.exists(path):
			return path
	return ""


## The picture of a paint that has no original classic_garage art: the TankiVerse container paints' PNG
## (res://assets/tankiverse/paints/<id>.png) or, for the paints of the paints folder (owner request of 2026-10-06, docs/GARAGE_SPEC.md §12),
## the lossy WebP the import tool made of the folder's banner (res://assets/tankiverse/paints/tlvk/<id>.webp, about 8 KB
## each: the previews live inside Arena.exe). "" when the paint has neither - the garage then draws a swatch of its colour.
static func paint_preview_path(paint_id: String) -> String:
	if paint_id.is_empty() or not paint_id.is_valid_filename():
		return ""
	# The Holiday paint's picture of the occasion in force (HolidayOccasion), before the plain one.
	var occasion_path: String = HolidayOccasion.preview_path(paint_id)
	if not occasion_path.is_empty() and ResourceLoader.exists(occasion_path):
		return occasion_path
	for path: String in [PAINT_PREVIEW_FOLDER + paint_id + ".png", TLVK_PREVIEW_FOLDER + paint_id + ".webp"]:
		if ResourceLoader.exists(path):
			return path
	return ""


## The picture of a paint that has no thumbnail at all (a paint a newer server added than this client knows): a flat swatch
## of the catalog colour with a darker frame, the size of the folder-paint thumbnails (166 x 106). One texture per colour, kept for
## the session. [param color_text] is the catalog's "#rrggbb"; unusable text gives the default paint colour.
static func paint_swatch(color_text: String) -> Texture2D:
	var color: Color = Color.from_string(color_text.strip_edges(), TankParts.DEFAULT_PAINT_COLOR)
	var key: String = color.to_html(false)
	if _paint_swatches.has(key):
		return _paint_swatches[key]
	var image: Image = Image.create_empty(PAINT_SWATCH_SIZE.x, PAINT_SWATCH_SIZE.y, false, Image.FORMAT_RGB8)
	image.fill(color.darkened(0.45))
	image.fill_rect(Rect2i(PAINT_SWATCH_FRAME, PAINT_SWATCH_FRAME, PAINT_SWATCH_SIZE.x - 2 * PAINT_SWATCH_FRAME,
		PAINT_SWATCH_SIZE.y - 2 * PAINT_SWATCH_FRAME), color)
	var texture: ImageTexture = ImageTexture.create_from_image(image)
	_paint_swatches[key] = texture
	return texture


## Position of [param rank_id] in RANK_IDS: recruit 0 … legend 30; unknown / empty → 0.
static func rank_index(rank_id: String) -> int:
	var index: int = RANK_IDS.find(rank_id.strip_edges().to_lower())
	if index < 0:
		return 0
	return index


# --- Time --------------------------------------------------------------------------------------


## ISO-8601 → unix seconds (as float). Fractional seconds, "Z" and numeric offsets are dropped by
## truncating to "YYYY-MM-DDTHH:MM:SS" and the value is treated as UTC. A bare date is accepted.
## Returns 0.0 for empty / malformed input (never logs an engine error).
static func parse_utc(iso: String) -> float:
	var text_value: String = iso.strip_edges()
	if text_value.length() > ISO_DATETIME_LENGTH:
		text_value = text_value.substr(0, ISO_DATETIME_LENGTH)
	if text_value.length() == ISO_DATETIME_LENGTH:
		# Time.get_unix_time_from_datetime_string wants a "T" between date and time.
		text_value = text_value.substr(0, ISO_DATE_LENGTH) + "T" + text_value.substr(ISO_DATE_LENGTH + 1)
	if not _is_iso_shape(text_value):
		return 0.0
	return float(Time.get_unix_time_from_datetime_string(text_value))


## [method parse_utc] plus the fraction of a second the text carries ("…:05.250Z" → +0.25). 0.0 for empty / malformed
## input.
static func parse_utc_precise(iso: String) -> float:
	var text_value: String = iso.strip_edges()
	var whole: float = parse_utc(text_value)
	if whole <= 0.0 or text_value.length() <= ISO_DATETIME_LENGTH or text_value[ISO_DATETIME_LENGTH] != ".":
		return whole
	var digits: String = ""
	for index: int in range(ISO_DATETIME_LENGTH + 1, text_value.length()):
		if not text_value[index].is_valid_int():
			break
		digits += text_value[index]
	return whole + (("0." + digits).to_float() if not digits.is_empty() else 0.0)


## A time span the way the reference's countdowns print it (`TimeFormatter.format`, RSCD utils/TimeFormatter.as:23-80):
## the largest non-zero unit and the unit right below it, separated by a space, the second left out when it is zero —
## "11h 3m", "2d 4h", "45m 12s", "30s", and "2d" for 2 days 0 hours 30 minutes. "" for zero or less
## (`CountDownTimerLabel.formatTime`, RSCD controls/labels/CountDownTimerLabel.as). The unit letters are TIME_DAY /
## TIME_HOUR / TIME_MINUTE / TIME_SECOND (LANG `TIME_LABEL_*`).
static func duration(seconds: int) -> String:
	var left: int = maxi(seconds, 0)
	@warning_ignore("integer_division")
	var days: int = left / SECONDS_PER_DAY
	left %= SECONDS_PER_DAY
	@warning_ignore("integer_division")
	var hours: int = left / SECONDS_PER_HOUR
	left %= SECONDS_PER_HOUR
	@warning_ignore("integer_division")
	var minutes: int = left / 60
	left %= 60
	var parts: Array = []
	if days > 0:
		parts = [[days, "TIME_DAY"], [hours, "TIME_HOUR"]]
	elif hours > 0:
		parts = [[hours, "TIME_HOUR"], [minutes, "TIME_MINUTE"]]
	elif minutes > 0:
		parts = [[minutes, "TIME_MINUTE"], [left, "TIME_SECOND"]]
	else:
		parts = [[left, "TIME_SECOND"]]
	var text_value: String = ""
	for part: Array in parts:
		if int(part[0]) <= 0:
			continue
		if not text_value.is_empty():
			text_value += " "
		text_value += "%d%s" % [int(part[0]), String(TranslationServer.translate(String(part[1])))]
	return text_value


## "YYYY-MM-DD" or "YYYY-MM-DDTHH:MM:SS" with digits in every numeric slot.
static func _is_iso_shape(text_value: String) -> bool:
	var length: int = text_value.length()
	if length != ISO_DATE_LENGTH and length != ISO_DATETIME_LENGTH:
		return false
	for index: int in range(length):
		var character: String = text_value[index]
		match index:
			4, 7:
				if character != "-":
					return false
			10:
				if character != "T":
					return false
			13, 16:
				if character != ":":
					return false
			_:
				if not character.is_valid_int():
					return false
	return true


# --- Supplies (supplies rebuild, docs/GARAGE_SPEC.md "Supplies"; owner request of 2026-09-24: TankiVerse parity) ------

## `ItemInfoPanel.INVENTORY_MAX_VALUE` 9999 (client-main ItemInfoPanel.as:154-155): the most one purchase buys, the
## quantity stepper's maximum; the server takes 1..9999 (LobbyManager.java:1146).
const SUPPLY_MAX_QUANTITY: int = 9999


## The garage picture of a supply: the TankiVerse preview (assets/tankiverse/supplies/<id>.png, design D14 — this folder
## wins, P6), else the older classic_garage extraction of the same art; "" when neither exists.
static func supply_image_path(item_id: String) -> String:
	if item_id.is_empty() or not item_id.is_valid_filename():
		return ""
	var tankiverse_path: String = "res://assets/tankiverse/supplies/%s.png" % item_id
	if ResourceLoader.exists(tankiverse_path):
		return tankiverse_path
	var classic_path: String = "res://assets/classic_garage/%s_m0.png" % item_id
	return classic_path if ResourceLoader.exists(classic_path) else ""


## The rank id a catalog item's level-0 modification asks for ("recruit" when it names none).
static func min_rank_id(item: Dictionary) -> String:
	var modifications_value: Variant = item.get("modifications", [])
	if typeof(modifications_value) == TYPE_ARRAY:
		for entry: Variant in modifications_value:
			if typeof(entry) == TYPE_DICTIONARY and _read_int(entry, "level", 0) == 0:
				var rank_id: String = _read_string(entry, "minRankId").strip_edges().to_lower()
				return rank_id if not rank_id.is_empty() else RANK_IDS[0]
	return RANK_IDS[0]


## The listed (undiscounted) level-0 price of a catalog item, 0 when it has none.
static func listed_price(item: Dictionary) -> int:
	var modifications_value: Variant = item.get("modifications", [])
	if typeof(modifications_value) == TYPE_ARRAY:
		for entry: Variant in modifications_value:
			if typeof(entry) == TYPE_DICTIONARY and _read_int(entry, "level", 0) == 0:
				return maxi(_read_int(entry, "price", 0), 0)
	return 0


## The Buy matrix of a supply for [param quantity] units (client-main ItemInfoPanel.as:1603-1656, the INVENTORY branch):
##   unit      = the sale price of one unit (`price − price·sales/100`, :1607-1613 — the server's rounding rule,
##               [method discounted_price]);
##   total     = quantity × unit (`cost`, :1617); affordable = total ≤ crystals (a negative cost in the reference);
##   rank_ok   = the player's rank reaches the item's (`rank = own ≥ req ? req : −req`, :1614);
##   acceptable = min(9999, floor(crystals / unit)) (:1619);
##   stepper_enabled = rank_ok and acceptable > 0 (:1620-1637), buy_enabled = affordable and rank_ok (:1645).
static func supply_offer(item: Dictionary, player_rank_id: String, crystals: int, quantity: int, now_unix: float) -> Dictionary:
	var unit: int = discounted_price(listed_price(item), item, now_unix)
	var total: int = unit * maxi(quantity, 0)
	var required: String = min_rank_id(item)
	var rank_ok: bool = rank_index(player_rank_id) >= rank_index(required)
	@warning_ignore("integer_division")
	var acceptable: int = mini(SUPPLY_MAX_QUANTITY, crystals / unit) if unit > 0 else SUPPLY_MAX_QUANTITY
	var affordable: bool = total <= crystals
	return {
		"unit": unit,
		"total": total,
		"required_rank_id": required,
		"rank_ok": rank_ok,
		"affordable": affordable,
		"acceptable": maxi(acceptable, 0),
		"stepper_enabled": rank_ok and acceptable > 0,
		"buy_enabled": affordable and rank_ok,
	}


## The garage strip's order, every tab (owner request of 2026-10-15: "in Tanki Online what you bought or had moved to the
## left"). The original client sorts its garage list with `sortOn(["appearanceTime", "garageElement", "rank",
## "showLockPremium", "sort"], [DESC, DESC, NUMERIC, NUMERIC, NUMERIC])` (client-to-original
## alternativa/tanks/gui/garagelist/GarageList.as:705; client-main's PartsList.as:214, :242 has the same with `sto` /
## `accessable` / `rang`): everything in the player's garage first — a bought item joins that group at once, so it
## moves to the LEFT of the strip (GarageListController.addItemToDepot :586-603 re-sorts and scrolls to it) — then what the
## rank allows, then what a higher rank unlocks, by the rank it asks for; catalog order (`sort`, the item's position)
## inside each group. [param items] are catalog entries of one tab; what "in the garage" means is
## [method is_held]. The HUD keeps catalog order; this is the strip's view only.
static func sort_by_possession(items: Array, state: Dictionary, player_rank_id: String) -> Array:
	return sort_supplies(items, state, player_rank_id)


## True when [param item] is in the player's garage: a supply with a count above 0, anything else once it is owned (at
## any modification).
static func is_held(item: Dictionary, state: Dictionary) -> bool:
	var item_id: String = _read_string(item, "id")
	if _read_string(item, "category") == "supply":
		return supply_count(state, item_id) > 0
	return owned_level(state, item_id) >= 0


## The Supplies tab's order, and — through [method sort_by_possession] — every other tab's: see there. Kept under this name
## for the checks that already call it (client-main PartsList.as:214, :242).
static func sort_supplies(items: Array, state: Dictionary, player_rank_id: String) -> Array:
	var keyed: Array = []
	var player_index: int = rank_index(player_rank_id)
	for index: int in range(items.size()):
		var entry: Variant = items[index]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = entry
		var owned: bool = is_held(item, state)
		var required_index: int = rank_index(min_rank_id(item))
		var allowed: bool = not owned and player_index >= required_index
		var group: int = 0 if owned else (1 if allowed else 2)
		keyed.append([group, required_index if group == 2 else -1, index, item])
	keyed.sort_custom(func(a: Array, b: Array) -> bool:
		if int(a[0]) != int(b[0]):
			return int(a[0]) < int(b[0])
		if int(a[1]) != int(b[1]):
			return int(a[1]) < int(b[1])
		return int(a[2]) < int(b[2]))
	var result: Array = []
	for row: Array in keyed:
		result.append(row[3])
	return result


# --- Defensive readers -------------------------------------------------------------------------


## JSON numbers arrive as float; ints, floats and numeric strings are accepted, anything else → fallback.
static func _read_int(source: Dictionary, key: String, fallback: int) -> int:
	var value: Variant = source.get(key, null)
	match typeof(value):
		TYPE_INT, TYPE_FLOAT:
			return int(value)
		TYPE_STRING:
			var text_value: String = value
			if text_value.is_valid_int():
				return text_value.to_int()
			if text_value.is_valid_float():
				return int(text_value.to_float())
			return fallback
		_:
			return fallback


## Missing key, JSON null or a non-string value → "".
static func _read_string(source: Dictionary, key: String) -> String:
	var value: Variant = source.get(key, null)
	match typeof(value):
		TYPE_STRING:
			return value
		TYPE_STRING_NAME:
			return String(value)
		_:
			return ""
