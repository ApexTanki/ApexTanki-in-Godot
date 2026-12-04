class_name GarageItemCard
extends Button
## One tile of the garage item strip (GARAGE_SPEC "Card"): item name, three modification pips
## (gold for every upgrade level M1..M3 the player owns), the item icon, a status line
## (EQUIPPED / OWNED / "17 600 ◈" / "×count" for supplies) and the red sale badge.
## The card is a toggle Button; GarageItemStrip decides which single card is selected and
## calls set_selected() (the TileButton "pressed" style is the selection highlight).
## Every field of the item / state dictionaries is read defensively, so {} items, missing
## modifications, JSON floats and nulls never raise.

## Emitted when the user clicks this card. The strip turns it into item_selected(item_id).
signal selected(item_id: String)

## Crystal glyph (U+25C8) after the price, as in GARAGE_SPEC.
const PRICE_FORMAT: String = "%s ◈"
const COUNT_FORMAT: String = "×%d"
const DISCOUNT_PERCENT_FORMAT: String = "-%d%%"

const CATEGORY_TURRET: String = "turret"
const CATEGORY_HULL: String = "hull"
const CATEGORY_PAINT: String = "paint"
const CATEGORY_SUPPLY: String = "supply"
const CATEGORY_SPECIAL: String = "special"
## A protection module (owner request of 2026-10-25): M0..M4 like a turret, with its own M4 card (ResistanceModules).
const CATEGORY_RESISTANCE: String = "resistance"
## A product kit (docs/KITS_SPEC.md): its card shows the kit's price as it is — the server already took the kit's discount
## off — and the kit's own discount in the ribbon.
const CATEGORY_KIT: String = "kit"
const RANK_KEY_PREFIX: String = "RANK_"

## Green accent / muted / white (UI_SPEC + GARAGE_SPEC §3 palette).
const COLOR_EQUIPPED: Color = Color(0.322, 0.839, 0.353, 1.0)
const COLOR_MUTED: Color = Color(0.592, 0.639, 0.635, 1.0)
const COLOR_PRICE: Color = Color(1.0, 1.0, 1.0, 1.0)
## Modification pips: stars gold when the level is owned, dim otherwise.
const COLOR_PIP_LIT: Color = Color(0.984, 0.749, 0.141, 1.0)
const COLOR_PIP_DIM: Color = Color(1.0, 1.0, 1.0, 0.15)
const ICON_MODULATE_NORMAL: Color = Color(1.0, 1.0, 1.0, 1.0)
## Unowned items whose M0 rank requirement is above the player's rank are drawn dimmed.
const ICON_MODULATE_LOCKED: Color = Color(1.0, 1.0, 1.0, 0.45)
## PartsList.myIcon text colours (client-main forms/garage/PartsList.as:389-411): rank-locked 0xC0C0C0, owned 11194766 =
## 0xAAD18E (the value was 0xAAD48E here before the supplies rebuild — a transcription slip, fixed for every category),
## on sale / buyable 5898034 = 0x59FF32.
const COLOR_TEXT_LOCKED: Color = Color8(0xC0, 0xC0, 0xC0)
const COLOR_TEXT_OWNED: Color = Color8(0xAA, 0xD1, 0x8E)
const COLOR_TEXT_MARKET: Color = Color8(0x59, 0xFF, 0x32)
## A rank-locked card's `RangIconNormal(rank)` at (135, 60) (PartsList.as:389-399) — supplies (supplies rebuild).
const RANK_ICON_POSITION: Vector2 = Vector2(135, 60)

## Id of the bound GarageItem ("" until bind() is called).
var item_id: String = ""

var _item: Dictionary = {}
var _state: Dictionary = {}
var _profile_rank_id: String = ""
var _now_unix: float = 0.0
var _is_bound: bool = false

## One StyleBoxTexture per GarageItemBackground frame, shared by every card: a style only carries its texture and
## nothing writes to it afterwards (perf pass). With one object per frame an override that is already in place is
## recognised and not set again: every theme override re-reads the whole theme cache of the control it is set on, and a
## card set eight of them twice per render — 0.48 ms a background, most of a 50-card render's 77 ms (scratchpad
## pcb_probe card / garage_render).
static var _background_styles: Dictionary = {}

@onready var _name_label: Label = %NameLabel
@onready var _pips: TextureRect = %Pips
@onready var _icon: TextureRect = %Icon
@onready var _status_label: Label = %StatusLabel
@onready var _discount_badge: Control = %DiscountBadge
@onready var _discount_label: Label = %DiscountLabel


func _ready() -> void:
	pressed.connect(_on_pressed)
	if _is_bound:
		_render()


func _notification(what: int) -> void:
	# TRANSLATION_CHANGED is also delivered on ENTER_TREE, before the @onready references exist.
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_texts()


# --- Public API (GARAGE_SPEC "Card") --------------------------------------------------------


## Fills the card from a GarageItem, the player's GarageState, the player's rank id and the
## server-corrected "now" (unix seconds) used for the sale badge. Safe to call before the
## card enters the tree: rendering is then deferred to _ready().
func bind(item: Dictionary, state: Dictionary, profile_rank_id: String, now_unix: float) -> void:
	_item = item
	_state = state
	_profile_rank_id = profile_rank_id.strip_edges().to_lower()
	_now_unix = now_unix
	_is_bound = true
	item_id = _read_string(item, "id")
	if is_node_ready():
		_render()


## Reflects the strip's selection state without emitting `selected`.
func set_selected(value: bool) -> void:
	set_pressed_no_signal(value)
	if is_node_ready():
		_render_background()
	_refresh_disabled_style()


## True while the card is the strip's selected one (what [method set_selected] last said, or a click).
func is_selected() -> bool:
	return button_pressed


## Enables / disables the card (the strip calls this while a garage request is in flight).
## A disabled card keeps its selection highlight instead of falling back to the plain style.
func set_card_enabled(enabled: bool) -> void:
	disabled = not enabled
	_refresh_disabled_style()


# --- Signal handlers -----------------------------------------------------------------------


func _on_pressed() -> void:
	# A card can only be selected by clicking; clicking the selected card again keeps it
	# selected instead of toggling it off.
	set_pressed_no_signal(true)
	_refresh_disabled_style()
	selected.emit(item_id)


# --- Rendering -----------------------------------------------------------------------------


func _refresh_texts() -> void:
	if _is_bound:
		_render()


func _render() -> void:
	var category: String = _read_string(_item, "category").strip_edges().to_lower()
	# A container (Special tab, docs/GARAGE_SPEC.md §10) is drawn like a supply: PartsList's default
	# branch shows its "×count" and no price (PartsList.as:444-457, 483).
	var is_supply: bool = category == CATEGORY_SUPPLY or category == CATEGORY_SPECIAL
	var upgradable: bool = category == CATEGORY_TURRET or category == CATEGORY_HULL or category == CATEGORY_RESISTANCE
	var owned_level: int = GarageFormat.owned_level(_state, item_id)
	var is_owned: bool = owned_level >= 0
	var locked: bool = not is_owned and not is_supply and _is_rank_too_low()
	# Supplies rebuild (docs/GARAGE_SPEC.md "Card"): a supply is owned while the player holds one or more, and a supply the
	# player does not hold is rank-locked like any market item (PartsList.addItem / myIcon, :212-240, :389-411).
	var supply_locked: bool = category == CATEGORY_SUPPLY and _supply_state() == SupplyCardState.LOCKED

	var item_name: String = _display_name()
	_name_label.text = item_name + (" M%d" % maxi(owned_level, 0) if upgradable else "")
	# A hull has levels since the owner's rebalance of 2026-11-05: "Hunter Level 12", and no M0..M3 pips.
	var is_hull: bool = category == CATEGORY_HULL
	if is_hull:
		_name_label.text = item_name + " " + tr("GARAGE_LEVEL_FORMAT").format({"n": maxi(owned_level, 0)})

	_pips.visible = upgradable and is_owned and not is_hull
	if upgradable and not is_hull:
		_render_pips(owned_level)

	# A missing icon shows nothing: the texture is cleared but the node keeps its place so
	# the status row stays pinned to the bottom of the card.
	_icon.texture = _load_item_icon(item_id)
	_icon.modulate = ICON_MODULATE_LOCKED if locked else ICON_MODULATE_NORMAL
	_render_rank_icon(supply_locked)

	_render_status(is_supply, is_owned)
	_render_background()
	_render_discount()
	_render_tooltip(item_name, locked or supply_locked)


func _render_pips(owned_level: int) -> void:
	_pips.texture = ClassicSkin.texture("assets.icons.IconGarageMod@%d" % (TankModel.art_level(owned_level) + 1))


func _render_background() -> void:
	# A container (docs/GARAGE_SPEC.md §10) takes the supply look: counted, never "not owned".
	var owned: bool = GarageFormat.owned_level(_state, item_id) >= 0 or _read_string(_item, "category") == CATEGORY_SPECIAL
	var category: String = _read_string(_item, "category")
	var locked: bool = not owned and category != CATEGORY_SUPPLY and _is_rank_too_low()
	if category == CATEGORY_SUPPLY:
		# Supplies rebuild: owned (count > 0) 9/10, rank-locked 1/2 (`GarageItemBackground(select ? 2 : 0)`, frame 0 = 1),
		# buyable 7/8 (PartsList.as:389-411).
		var supply_state: SupplyCardState = _supply_state()
		owned = supply_state == SupplyCardState.OWNED
		locked = supply_state == SupplyCardState.LOCKED
	var frame: int = 1 if locked else (5 if GarageFormat.is_equipped(_state, _item) else (9 if owned else 7))
	var normal: StyleBoxTexture = _background_style(frame)
	var selected_style: StyleBoxTexture = _background_style(frame + 1)
	# One theme notification for the five, whichever of them changes.
	begin_bulk_theme_override()
	for state: String in ["normal", "hover", "disabled"]:
		_set_stylebox(self, state, selected_style if button_pressed else normal)
	for state: String in ["pressed", "hover_pressed"]:
		_set_stylebox(self, state, selected_style)
	end_bulk_theme_override()
	var tone: Color = COLOR_TEXT_LOCKED if locked else (COLOR_TEXT_OWNED if owned else COLOR_TEXT_MARKET)
	_set_font_color(_name_label, tone)
	_set_font_color(%PriceLabel, tone)
	_set_font_color(_status_label, tone)


## The shared style of GarageItemBackground frame [param frame] (see [member _background_styles]).
static func _background_style(frame: int) -> StyleBoxTexture:
	var style: StyleBoxTexture = _background_styles.get(frame, null) as StyleBoxTexture
	if style == null:
		style = StyleBoxTexture.new()
		style.texture = ClassicSkin.texture("assets.icons.GarageItemBackground@%d" % frame)
		_background_styles[frame] = style
	return style


## add_theme_stylebox_override(), unless [param control] already carries [param style] there.
static func _set_stylebox(control: Control, style_name: StringName, style: StyleBox) -> void:
	if not control.has_theme_stylebox_override(style_name) or control.get_theme_stylebox(style_name) != style:
		control.add_theme_stylebox_override(style_name, style)


## add_theme_color_override("font_color", …), unless [param control] already carries [param color] there.
static func _set_font_color(control: Control, color: Color) -> void:
	if not control.has_theme_color_override(&"font_color") or control.get_theme_color(&"font_color") != color:
		control.add_theme_color_override(&"font_color", color)


func _render_status(is_supply: bool, is_owned: bool) -> void:
	# PartsList.as: only supply quantity is drawn at (90,100); price lives at top right.
	var is_kit: bool = _read_string(_item, "category") == CATEGORY_KIT
	# A supply kit shows how many of each supply it holds, in a supply's "×100" look.
	var kit_count: int = _kit_supply_count() if is_kit else 0
	_status_label.visible = is_supply or kit_count > 0
	%PriceLabel.visible = not is_owned or is_supply
	%Crystal.visible = not is_owned or is_supply
	%Crystal.texture = ClassicSkin.texture("assets.Diamond@1")
	var listed_price: int = _base_price()
	# A supply card shows the LISTED price (PartsList.as:465-477, crystalPrice = itemParams.price) and the sale badge next to
	# it; the other categories keep the sale price (GARAGE_SPEC "Card").
	var shown_price: int = listed_price if _read_string(_item, "category") == CATEGORY_SUPPLY or is_kit \
		else GarageFormat.discounted_price(listed_price, _item, _now_unix)
	%PriceLabel.text = GarageFormat.price(shown_price) if listed_price > 0 else ""
	%Crystal.visible = %Crystal.visible and listed_price > 0
	var status_text: String = ""
	var status_color: Color = COLOR_PRICE
	if is_kit:
		status_text = COUNT_FORMAT % kit_count if kit_count > 0 else ""
	elif is_supply and _read_string(_item, "category") == CATEGORY_SPECIAL:
		# PartsList.as:444-457: "×" + count, and nothing when the player holds none.
		var containers: int = GarageFormat.container_count(_state, item_id)
		status_text = COUNT_FORMAT % containers if containers > 0 else ""
	elif is_supply:
		# PartsList.as:455: "×" + count, and " " (nothing) for a supply the player holds none of.
		var supplies: int = GarageFormat.supply_count(_state, item_id)
		status_text = COUNT_FORMAT % supplies if supplies > 0 else " "
	elif GarageFormat.is_equipped(_state, _item):
		status_text = tr("GARAGE_EQUIPPED")
		status_color = COLOR_EQUIPPED
	elif is_owned:
		status_text = tr("GARAGE_OWNED")
		status_color = COLOR_MUTED
	else:
		var base_price: int = _base_price()
		if base_price >= 0:
			var price: int = GarageFormat.discounted_price(base_price, _item, _now_unix)
			status_text = PRICE_FORMAT % GarageFormat.price(price)
		# The price is always white (GARAGE_SPEC "Card"); a rank lock is conveyed by the dimmed
		# icon and the tooltip, never by a muted price that would read like OWNED at a glance.
		status_color = COLOR_PRICE
	_status_label.text = status_text
	_set_font_color(_status_label, status_color)


func _render_discount() -> void:
	var percent: int = _read_int(_item, "discountPercent", 0)
	var active: bool = percent > 0 and GarageFormat.discount_active(_item, _now_unix)
	# A kit's discount is its own and always applies (docs/KITS_SPEC.md §1): a supply kit has no end at all, a tank kit's end
	# is the end of its rotation period, which the tooltip counts down.
	if percent > 0 and _read_string(_item, "category") == CATEGORY_KIT and _read_string(_item, "discountEndsAtUtc").is_empty():
		active = true
	_discount_badge.visible = active
	if not active:
		return
	%DiscountRibbon.texture = ClassicSkin.texture("forms.garage.PartsList__discountImage")
	_discount_label.text = DISCOUNT_PERCENT_FORMAT % percent
	var time_left: String = GarageFormat.time_left(_item, _now_unix)
	_discount_badge.tooltip_text = time_left


## The full name (cards trim long names with an ellipsis) plus the rank requirement when
## the item is locked. Control tooltips run through tr(), which leaves non-keys untouched.
func _render_tooltip(item_name: String, locked: bool) -> void:
	var lines: PackedStringArray = PackedStringArray([item_name])
	# A kit lists what is in it.
	if _read_string(_item, "category") == CATEGORY_KIT:
		var kit_lines: Variant = _item.get("lines")
		if kit_lines is Array:
			for line: Variant in (kit_lines as Array):
				if line is Dictionary:
					lines.append("• " + GarageFormat.kit_line_text(line, LocaleManager.get_locale()))
	if locked:
		var rank_name: String = _rank_name(_read_string(_first_modification(), "minRankId"))
		lines.append(tr("GARAGE_REQUIRES_RANK").format({"rank": rank_name}))
	tooltip_text = "\n".join(lines)


## While the strip is disabled (a request is in flight) the theme draws every card with its
## "disabled" style, which would drop the selection highlight; keep the pressed look instead.
func _refresh_disabled_style() -> void:
	var keep_highlight: bool = disabled and button_pressed
	if keep_highlight:
		_set_stylebox(self, &"disabled", get_theme_stylebox("pressed"))
	else:
		_set_stylebox(self, &"disabled", get_theme_stylebox("normal"))


# --- Item readers --------------------------------------------------------------------------


func _display_name() -> String:
	var raw_name: Variant = _item.get("name")
	if raw_name == null:
		return item_id
	var localized: String = GarageFormat.localized(raw_name, LocaleManager.get_locale())
	if localized.strip_edges().is_empty():
		return item_id
	return localized


## Listed (undiscounted) price of the level-0 modification, -1 when the item has none.
func _base_price() -> int:
	var modification: Dictionary = _first_modification()
	if modification.is_empty():
		return -1
	return maxi(_read_int(modification, "price", 0), 0)


## The level-0 modification, or the first well-formed one, or {} when there are none.
func _first_modification() -> Dictionary:
	var modifications: Variant = _item.get("modifications")
	if not (modifications is Array):
		return {}
	var first: Dictionary = {}
	for entry: Variant in (modifications as Array):
		if not (entry is Dictionary):
			continue
		var modification: Dictionary = entry
		if _read_int(modification, "level", -1) == 0:
			return modification
		if first.is_empty():
			first = modification
	return first


## How many of EACH supply a supply kit holds (the kit's lines are all the same count); 0 for a tank kit.
func _kit_supply_count() -> int:
	if _read_string(_item, "kind") != "supply":
		return 0
	var lines: Variant = _item.get("lines")
	if lines is Array and not (lines as Array).is_empty() and (lines as Array)[0] is Dictionary:
		return maxi(_read_int((lines as Array)[0] as Dictionary, "quantity", 0), 0)
	return 0


## A supply card's three looks (PartsList.as:389-411): held (count > 0), buyable (rank allows it), rank-locked.
enum SupplyCardState { OWNED, MARKET, LOCKED }


func _supply_state() -> SupplyCardState:
	if GarageFormat.supply_count(_state, item_id) > 0:
		return SupplyCardState.OWNED
	return SupplyCardState.LOCKED if _is_rank_too_low() else SupplyCardState.MARKET


## The rank-locked supply's `RangIconNormal(rank)` at (135, 60) (PartsList.as:389-399), made on first use.
func _render_rank_icon(show_icon: bool) -> void:
	var rank_icon: TextureRect = get_node_or_null(^"RankIcon") as TextureRect
	if not show_icon:
		if rank_icon != null:
			rank_icon.visible = false
		return
	if rank_icon == null:
		rank_icon = TextureRect.new()
		rank_icon.name = "RankIcon"
		rank_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rank_icon.position = RANK_ICON_POSITION
		add_child(rank_icon)
		move_child(rank_icon, _icon.get_index() + 1)
	rank_icon.texture = ClassicSkin.rank_texture(_read_string(_first_modification(), "minRankId").strip_edges().to_lower())
	rank_icon.size = rank_icon.texture.get_size() if rank_icon.texture != null else Vector2.ZERO
	rank_icon.visible = true


## The supply look this card shows (tools): "owned" | "market" | "locked"; "" for another category.
func supply_card_state() -> String:
	if _read_string(_item, "category") != CATEGORY_SUPPLY:
		return ""
	return ["owned", "market", "locked"][_supply_state()]


func _is_rank_too_low() -> bool:
	var min_rank_id: String = _read_string(_first_modification(), "minRankId").strip_edges().to_lower()
	if min_rank_id.is_empty():
		return false
	return GarageFormat.rank_index(_profile_rank_id) < GarageFormat.rank_index(min_rank_id)


func _rank_name(rank_id: String) -> String:
	var normalized: String = rank_id.strip_edges().to_lower()
	if normalized.is_empty():
		return ""
	var key: String = RANK_KEY_PREFIX + normalized.to_upper()
	var translated: String = tr(key)
	# Unknown rank id (no translation): show the raw id rather than the key.
	return normalized if translated == key else translated


func _load_item_icon(id: String) -> Texture2D:
	if _read_string(_item, "category") == CATEGORY_KIT:
		var kit_path: String = GarageFormat.kit_image_path(_item)
		return load(kit_path) as Texture2D if not kit_path.is_empty() else null
	if id.is_empty() or not id.is_valid_filename():
		return null
	# A supply: the TankiVerse preview first (supplies rebuild, design D14; GarageFormat.supply_image_path).
	if _read_string(_item, "category") == CATEGORY_SUPPLY:
		var supply_path: String = GarageFormat.supply_image_path(id)
		if not supply_path.is_empty():
			return load(supply_path) as Texture2D
	var modification: int = maxi(GarageFormat.owned_level(_state, id), 0)
	# A protection module has its own picture for every modification, M4 included (no art_level clamp), and the 2018
	# resistance icon of its weapon while those pictures are not in the project yet.
	if _read_string(_item, "category") == CATEGORY_RESISTANCE:
		return ResistanceModules.card_texture(id, modification)
	var original_path: String = "res://assets/classic_garage/%s_m%d.png" % [id, TankModel.art_level_of(_read_string(_item, "category"), modification)]
	if ResourceLoader.exists(original_path):
		return load(original_path) as Texture2D
	# No gold here: controls.InventoryIcon has no Gold Box frame (@13 is another repair kit); gold always has
	# assets/tankiverse/supplies/gold.png above.
	var supplies: Array[String] = ["repair_kit", "double_armor", "double_damage", "nitro", "mine"]
	if supplies.has(id):
		return ClassicSkin.texture("controls.InventoryIcon@%d" % (supplies.find(id) + 8))
	# The TankiVerse paints and the containers (docs/GARAGE_SPEC.md §10).
	var tankiverse_path: String = GarageFormat.tankiverse_item_image_path(id)
	if not tankiverse_path.is_empty():
		return load(tankiverse_path) as Texture2D
	# A paint with no picture of its own (one a newer server added): a swatch of its colour, not an empty box.
	if _read_string(_item, "category") == CATEGORY_PAINT:
		return GarageFormat.paint_swatch(_read_string(_read_dictionary(_item, "paint"), "color"))
	return null


# --- Defensive readers ---------------------------------------------------------------------


static func _read_string(data: Dictionary, key: String) -> String:
	var value: Variant = data.get(key)
	if value is String:
		return value
	if value is StringName:
		return String(value)
	return ""


static func _read_dictionary(data: Dictionary, key: String) -> Dictionary:
	var value: Variant = data.get(key)
	if value is Dictionary:
		return value
	return {}


## JSON numbers arrive as float; tolerate ints, floats and numeric strings, else `fallback`.
static func _read_int(data: Dictionary, key: String, fallback: int) -> int:
	var value: Variant = data.get(key)
	if value is int or value is float:
		return int(value)
	if value is String:
		var value_text: String = value
		if value_text.is_valid_int():
			return int(value_text)
	return fallback
