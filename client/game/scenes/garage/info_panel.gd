class_name GarageInfoPanel
extends PanelContainer
## Right garage column ("INFORMATION"): the selected item's name, its modification table (the RSC ModTable,
## [GarageModTable]: the property icons over M0–M4 rows, the shown modification selected, no muted rows), image and
## localised description, the supply quantity stepper and the Buy / Upgrade + Equip buttons.
##
## SUPPLIES (supplies rebuild, owner request of 2026-09-24: TankiVerse parity; docs/GARAGE_SPEC.md "InfoPanel"): the
## reference ItemInfoPanel's INVENTORY face. The quantity is NumStepper `inventoryNumStepper` (value 1, 1..9999,
## ItemInfoPanel.as:154-155, :501-507) — a [ClassicNumStepper] without a caption at x −7, y = buttonY + 10 (field 12..67,
## arrow 68..88), Buy moved to x 98 (`posButtons`, :1915-1931); the value is kept while the panel lives (a new garage is a
## new panel with 1). The Buy matrix is GarageFormat.supply_offer (:1603-1656): Buy DISABLED when the total exceeds the
## crystals or the rank is too low (D12, supplies only), the stepper disabled at alpha 0.7 when the rank is too low or
## not even one unit is affordable; the face (GarageButton.setInfo, forms/garage/GarageButton.as:26-90) shows the total
## in 0xFF4E00 when unaffordable, and "Rank" in 0xFF4E00 with the small rank icon when rank-locked. The mine shows the
## reference properties strip (ItemInfoPanel_bitmapProperties* + the damage icon ItemInfoPanel_bitmapArmorWear with its
## value "800-1800" under it, ItemPropertyIcon.as:57-63 — design D15). The invented "Owned: N" row and ×1 / ×10 toggles
## are gone (the reference shows the count on the card only).
##
## THE FOOTER (docs/GARAGE_2017_2019_SPEC.md §5.4). The footer of an owned turret or hull has "Buy M{n}" at x 11 (the NEXT
## MODIFICATION — `GARAGE_INFO_PANEL_BUTTON_BUY_TEXT + " M" + (mod + 1)`, RSCD alternativa/tanks/gui/ItemInfoPanel.as:646-653)
## and Equip at x 281.
##
## RE-MOUNT COUNTDOWN (G-22, owner decision r12; garage in battle). The garage seeds one countdown per category from GET
## /api/garage/me `remountDelay` when it is created in a battle ([method set_remount_deadlines]; RSCD
## alternativa/tanks/service/delaymountcategory/Mylafisu.as:34-47, obfuscation/dylum/Tazywe.as:43-51): an owned turret or
## hull that is not mounted, of a category whose countdown has seconds left, shows RSC's `TimerButton` face — Equip
## disabled, its caption at y 8 and the countdown under it — and enables at 0 (RSCD alternativa/tanks/gui/ItemInfoPanel.as
## :988-1025; TimerButton.as:41-89). Paints never count (COLOR is seeded 0). A battle without equipment change locks Equip
## without a countdown (:991-995).
##
## THE "SKINS" BLOCK (docs/GARAGE_2017_2019_SPEC.md §5.2, §5.3; TASK 5). Between the modification table and the
## description an owned turret or hull shows the original client's devices panel
## (ORIG alternativa/tanks/gui/device/ItemInfoDevicesPanel.as:42-45, :72-90, :111-157; its place in the panel,
## ORIG alternativa/tanks/gui/ItemInfoPanel.as:231-239, :1228-1238): an 18-px green caption "Skins", then, 4 px
## below it, a row of 85 × 85 slot buttons ([GarageDeviceButton]) — slot 0 the SKIN (turrets and hulls); the original's
## other slots are not built (decision G-10) — and under the block the 18-px green caption "Description"
## (`descriptionCaptionLabel`, shown only with the block, ItemInfoPanel.as:551). A hull has "a separate slot"
## ([NEWS-XT], rule S3). The block is shown for an OWNED turret or hull — RSC's condition
## (RSCD alternativa/tanks/gui/ItemInfoPanel.as:630, :638-642) — and hidden for an item of the shop row, a paint, a
## supply, a container and the empty panel.
##   - Slot 0 is clickable when the catalog lists at least one skin for the item; it shows the mounted skin's 64 × 64
##     type icon, or the 66 × 66 default skin icon with the standard look (ItemInfoDevicesPanel.as:119-127, :165-168,
##     :182-186). A click asks the garage for the skins window ([signal skins_requested], §5.6).
##   - A slot that is not clickable shows the padlock (DeviceButton.setUnclickable).
## The caption and the slots start at the Box's left edge, x 21 (the modification table 3 px right of it); the original
## puts the caption 3 px left of the slots (ItemInfoDevicesPanel.as:76), and the Box keeps its 9-px separation between the
## blocks where the original has 5 (ASSUMPTION A-UI-1).
##
## Purely presentational: garage.gd feeds it through show_item() / show_empty() / set_busy()
## and reacts to the *_requested signals; this script never touches NetClient or AppState.
## Every catalog / state / profile field is read defensively ({} item, [] modifications, missing
## keys, JSON floats, nulls) so nothing here can raise. The last inputs are cached so the whole
## panel can be rebuilt on NOTIFICATION_TRANSLATION_CHANGED.
##
## PROTECTION MODULES (owner request of 2026-10-25, the 2018 garage; [ResistanceModules]). A module is bought and upgraded
## M0..M4 like a turret (Buy / "Buy M{n}"); its table shows the weapon's resistance icon over the percent of every
## modification, the description starts with "Protection against <weapon>: N %" for the modification shown, and the right
## button is Equip (into the leftmost free slot, [signal equip_requested]) or, for a module that sits in a slot, Unequip
## ([signal unequip_requested]). The picture is the module's own card of that modification, M4 included.
##
## SCROLLING (owner request of 2026-09-24: TankiVerse parity). The text sits in client-main's fl
## ScrollPane (ItemInfoPanel.as:395-403: horizontal policy OFF, vertical AUTO, focusEnabled false, the
## green skins of :635-653): the pane is (margin + 1, margin + 1 + spaceModule) = (12, 15), sized
## (w - 18) x (h - 83) (:2182, margin 11 / bottomMargin 64 / spaceModule 3, :259-260, :344), so its
## ClassicScrollBar spans x w-21 .. w-6, y 15 .. h-68. The wheel over the pane (text or bar) scrolls
## `delta * verticalLineScrollSize` = delta * 4 px, only while the text is taller than the pane
## (fl BaseScrollPane.handleWheel, BaseScrollPane.as:181-190): 12 px a notch with the ASSUMED Windows
## delta of 3. There is no content drag (fl ScrollPane.scrollDrag defaults to false and is never set).

signal buy_requested(item_id: String)
signal upgrade_requested(item_id: String)
signal equip_requested(item_id: String)
## A protection module that sits in a slot: its Equip button reads Unequip and empties that slot.
signal unequip_requested(item_id: String)
signal buy_supply_requested(item_id: String, quantity: int)
## Containers (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10): the "Open" button of a
## container (ItemInfoPanel.as:473, 1555-1570, 1938-1941) and its "Buy" button, which opens the shop
## (GarageWindow.as:557-560; ItemInfoPanel.as:474, 1567-1569, 1933-1936).
signal open_container_requested(item_id: String)
signal shop_requested()
## Slot 0 of the "Skins" block: the garage opens the skins window for the item (§5.2, §5.6).
signal skins_requested(item_id: String)
signal shot_effects_requested(item_id: String)

## What a click on the Buy button means for the item currently shown.
enum BuyAction { NONE, BUY, UPGRADE, BUY_SUPPLY, OPEN_SHOP }
## The slots of the "Skins" block (`SLOT_SKIN = 0`, ORIG ItemInfoDevicesPanel.as:43).
enum DeviceSlot { SKIN, SHOT_EFFECT }

const DEVICE_BUTTON_SCENE: PackedScene = preload("res://scenes/garage/device_button.tscn")
const CATEGORY_TURRET: String = "turret"
const CATEGORY_HULL: String = "hull"
const CATEGORY_PAINT: String = "paint"
const CATEGORY_SUPPLY: String = "supply"
const CATEGORY_SPECIAL: String = "special"
## A protection module (see "PROTECTION MODULES" in the header).
const CATEGORY_RESISTANCE: String = "resistance"
## A product kit (docs/KITS_SPEC.md §6): Buy only; its text lists what is in it.
const CATEGORY_KIT: String = "kit"
## The one container whose panel also offers "Buy" (ItemInfoPanel.as:1567: `itemId == "container_0"`).
const SHOP_CONTAINER_ID: String = "container_0"
const DEFAULT_RANK_ID: String = "recruit"
const EMPTY_VALUE: String = "—"
## Supplies: the stepper's origin in the panel (`inventoryNumStepper.x = −7`, y = buttonY + round((50 − 31) / 2) = buttonY
## + 10 with buttonY = height − 11 − 50 + 1, ItemInfoPanel.as:1915-1931) and the Buy button's x after it (stepper.x +
## stepper.width + 10 = 98).
const SUPPLY_STEPPER_X: float = -7.0
const SUPPLY_STEPPER_BOTTOM_OFFSET: float = -50.0
const SUPPLY_BUY_X: float = 98.0
## The footer's usual left edge (the window margin, ItemInfoPanel.as:1920).
const FOOTER_X: float = 11.0
## GarageButton.as:47, :53: the price / "Rank" colour when the player cannot buy.
const COLOR_BUY_REFUSED: Color = Color(1.0, 78.0 / 255.0, 0.0, 1.0)
## The caption's y with one row and with two (`ThreeLineBigButton.showInOneRow` / `showInTwoRows`,
## RSCD controls/base/ThreeLineBigButton.as), and the second row.
const BUTTON_CAPTION_Y_ONE_ROW: float = 15.0
const BUTTON_CAPTION_Y_TWO_ROWS: float = 8.0
const BUTTON_SECOND_ROW_Y: float = 25.0
## The Equip button's re-mount countdown: 14 px (RSC `TimerButton`, RSCD alternativa/tanks/gui/buttons/TimerButton.as:34), the
## label at (2, 25), width − 4, 24 high (:31-33).
const EQUIP_TIMER_FONT_SIZE: int = 14
const EQUIP_TIMER_HEIGHT: float = 24.0
## GarageButton.as:61: DropShadowFilter(1, 45°, black, 0.7) on the price and the "Rank" label.
const BUY_INFO_SHADOW: Color = Color(0.0, 0.0, 0.0, 0.7)
## GarageButton `set width` (:91-101): the info block sits at y 25, centred; the Buy button is 120 px wide (:261).
const BUY_BUTTON_WIDTH: float = 120.0
## forms/ranks/SmallRankIcon (DefaultRanksBitmaps small ranks 1..31), the icon GarageButton.setInfo draws (:76-83).
const SMALL_RANK_ICON_SYMBOL: String = "forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d"
const COLOR_DANGER: Color = Color(0.937, 0.267, 0.267, 1.0)
## Buy button font colours overridden while the shown price exceeds the player's crystals.
const PRICE_TONE_COLORS: Array[StringName] = [
	&"font_color", &"font_hover_color", &"font_focus_color", &"font_pressed_color", &"font_hover_pressed_color",
]
## Buy button backgrounds while the price is unaffordable: the danger-red caption on the green
## AccentButton face is ~2:1 contrast, so the face switches to these dark grounds (UI_SPEC
## background / a red-tinted hover and pressed shade) with a 1 px danger border — the node keeps
## its AccentButton variation and the theme's content margins, only the styleboxes are overridden.
const PRICE_TONE_STYLES: Dictionary[StringName, Color] = {
	&"normal": Color(0.059, 0.078, 0.125, 1.0),
	&"hover": Color(0.16, 0.09, 0.11, 1.0),
	&"pressed": Color(0.22, 0.1, 0.12, 1.0),
	&"hover_pressed": Color(0.22, 0.1, 0.12, 1.0),
}
const PRICE_TONE_BORDER_WIDTH: int = 1
## The slot's default image (spec §5.10): `DevicesIcons.iconDefaultSkinBitmap`, 66 × 66
## (ORIG alternativa/tanks/gui/device/DevicesIcons.as; DeviceButton.as:66-77).
const DEFAULT_SKIN_ICON: String = "alternativa.tanks.gui.device.DevicesIcons_iconDefaultSkinClass"
## The item name (A-UI-1): RSC's 18 px `itemNameLabel` TextField sits at pane (HORIZONTAL_MARGIN − 3, VERTICAL_MARGIN − 7)
## = panel (21, 17), the BoxMargin's (9, 2), and a Flash TextField draws its text inside a 2 px gutter: the glyphs start
## at x 23, the baseline at 17 + 2 + 18 × 910 / 1024 (RSCD alternativa/tanks/gui/ItemInfoPanel.as:126-130, :306, :314-315;
## MyriadPro hhea as in [GarageModTable]). The properties panel — the table frame — follows at pane y round(2 ×
## VERTICAL_MARGIN + textHeight − 7) (:381-382) with textHeight = 18 × (910 + 256) / 1024 = 20.5: 31, i.e. the name's box
## is 20 px tall before the Box's 9 px separation. Godot's MyriadPro line at 18 px is 16 + 5 = 21 whole pixels, so the
## name draws through a FontVariation 2 px taller at the top (the gutter) and 3 px shorter at the bottom, with a 2 px left
## content margin. On the 16 reference PNGs the name's flat capitals start 23 px over the frame, within a pixel of its
## left edge.
const NAME_TEXT_GUTTER: int = 2
const NAME_LINE_HEIGHT: int = 20
## Content margins used only when the theme's AccentButton normal style is not a StyleBoxFlat.
const PRICE_TONE_FALLBACK_MARGIN: Vector2 = Vector2(20.0, 8.0)

@onready var _item_name_label: Label = %ItemNameLabel
@onready var _mod_table: GarageModTable = %ModTable
@onready var _devices_panel: VBoxContainer = %DevicesPanel
@onready var _device_slots: HBoxContainer = %DeviceSlots
@onready var _description_caption: Label = %DescriptionCaption
@onready var _description_row: HBoxContainer = %DescriptionRow
@onready var _item_image: TextureRect = %ItemImage
@onready var _description_label: Label = %DescriptionLabel
@onready var _spacer: Control = %Spacer
@onready var _empty_label: Label = %EmptyLabel
@onready var _footer: HBoxContainer = %Footer
@onready var _buy_button: Button = %BuyButton
@onready var _equip_button: Button = %EquipButton
@onready var _scroll: ScrollContainer = %Scroll
@onready var _info_scroll_bar: ClassicScrollBar = %InfoScrollBar

## Cached show_item() inputs (GARAGE_SPEC: GarageItem, GarageState, PlayerProfile, server-corrected unix time).
var _item: Dictionary = {}
var _state: Dictionary = {}
var _profile: Dictionary = {}
var _now_unix: float = 0.0
## The garage catalog ([method set_catalog]): a protection module names its weapon as the weapon's own entry is named.
var _catalog: Array = []
var _has_item: bool = false
var _busy: bool = false
## Supply quantity of the stepper; remembered across items and categories for the panel's life (NumStepper keeps its
## value; only a new garage window starts at 1, ItemInfoPanel.as:501-507).
var _quantity: int = 1
## The supply quantity stepper (created in _ready()) and the mine's properties strip.
var _supply_stepper: ClassicNumStepper = null
var _property_strip: PropertyStrip = null
## A hull's level-up tab, in the modification table's place (owner rebalance of 2026-11-05); created in _ready().
var _hull_levels: GarageHullLevelPanel = null
## The last supply offer (GarageFormat.supply_offer) — tools read it through [method supply_offer_state].
var _supply_offer: Dictionary = {}
## The slot buttons of the "Skins" block, by [enum DeviceSlot]; created in _ready().
var _device_buttons: Array[GarageDeviceButton] = []
## Result of the button matrix for the current item (what the Buy click does and whether the
## rules — not the busy flag — allow each button).
var _buy_action: BuyAction = BuyAction.NONE
var _buy_text: String = ""
var _buy_allowed: bool = false
var _buy_unaffordable: bool = false
## The rank a turret / hull / paint buy or upgrade waits for ("" when the rank allows it): the face then shows the price,
## "Rank" and the small rank icon, disabled (GarageButton.setInfo(cost, −rank), ItemInfoPanel.as:1644-1645, :1669-1671).
var _locked_rank_id: String = ""
var _equip_allowed: bool = false
## True while the right-hand button is a container's "Open" instead of Equip (docs/GARAGE_SPEC.md §10).
var _equip_opens_container: bool = false
## True while the right-hand button is a protection module's Unequip (the module sits in a slot).
var _equip_unequips: bool = false
## Garage in battle: Equip is locked by the battle's `equipmentChange` (set_equip_locked).
var _equip_locked: bool = false
## Garage in battle: the RSC re-mount countdown (see "RE-MOUNT COUNTDOWN" in the header) — category ("turret" | "hull") ->
## the Time.get_ticks_msec() deadline of its countdown ([method set_remount_deadlines]); {} = none.
var _remount_deadlines: Dictionary = {}
## The Equip button's two-row face while a countdown runs: its caption and the countdown; created in _ready().
var _equip_caption: Label = null
var _equip_timer: Label = null
## Dark Buy button styleboxes (PRICE_TONE_STYLES) built once in _ready() from the theme style.
var _price_tone_styles: Dictionary[StringName, StyleBox] = {}
var _window_skin: StyleBox
## True once _ready() finished; notifications before that must not touch @onready vars.
var _is_initialized: bool = false


func _ready() -> void:
	_apply_window_skin()
	$Content/Inner.add_theme_stylebox_override("panel", ClassicSkin.inner_window())
	# The pane starts at (12, 15); its BoxMargin keeps the text where it was measured: ItemInfoPanel's
	# text starts at margin + 1 + horizMargin - 3 = 21 and ends at width - 27 (areaRect2 is
	# width - 2 * 11 - 2 - 2 * 12 = width - 48), i.e. 9 px in from the pane's left and 6 px in from its
	# right edge at width - 21, where the bar begins.
	_scroll.gui_input.connect(_on_scroll_gui_input)
	_info_scroll_bar.gui_input.connect(_on_info_scroll_bar_gui_input)
	_info_scroll_bar.scroll_requested.connect(_on_info_scroll_bar_scroll_requested)
	var v_scroll_bar: VScrollBar = _scroll.get_v_scroll_bar()
	v_scroll_bar.changed.connect(_on_v_scroll_bar_changed)
	v_scroll_bar.value_changed.connect(_on_v_scroll_bar_value_changed)
	_build_name_label()
	_build_price_tone_styles()
	_build_supply_controls()
	_build_equip_timer()
	_build_device_slots()
	_hull_levels = GarageHullLevelPanel.new()
	_hull_levels.name = "HullLevels"
	_hull_levels.visible = false
	_mod_table.add_sibling(_hull_levels)

	_buy_button.pressed.connect(_on_buy_button_pressed)
	_equip_button.pressed.connect(_on_equip_button_pressed)

	_is_initialized = true
	if _has_item:
		_render()
	else:
		_apply_empty()
	_sync_info_scroll_bar()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _is_initialized:
		_apply_window_skin()
		# Rebuild every composed string (and the rows) from the cached inputs.
		if _has_item:
			_render()


## The name's Flash TextField gutter and RSC line height ([constant NAME_TEXT_GUTTER], [constant NAME_LINE_HEIGHT]).
func _build_name_label() -> void:
	var font: Font = _item_name_label.get_theme_font("font")
	var font_size: int = _item_name_label.get_theme_font_size("font_size")
	var name_font: FontVariation = FontVariation.new()
	name_font.base_font = font
	name_font.spacing_top = NAME_TEXT_GUTTER
	name_font.spacing_bottom = NAME_LINE_HEIGHT - NAME_TEXT_GUTTER - roundi(font.get_height(font_size))
	_item_name_label.add_theme_font_override("font", name_font)
	var style: StyleBoxEmpty = StyleBoxEmpty.new()
	style.content_margin_left = NAME_TEXT_GUTTER
	_item_name_label.add_theme_stylebox_override("normal", style)


func _apply_window_skin() -> void:
	ClassicSkin.apply_window(self, "GARAGE_INFORMATION")
	_window_skin = get_theme_stylebox("panel")
	# The native 11px border is artwork, not an additional inset for Content's
	# explicit source margins. StyleBox's minimum size still subtracts that border
	# in PanelContainer even when its content margins are zero.
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	queue_redraw()


func _draw() -> void:
	if _window_skin != null:
		_window_skin.draw(get_canvas_item(), Rect2(Vector2.ZERO, size))


# --- Public API (GARAGE_SPEC "InfoPanel") ----------------------------------------------------


## Shows one catalog item. item: GarageItem; state: GarageState; profile: PlayerProfile;
## now_unix: garage.now_unix() (server-corrected) used for the sale price. Safe before _ready().
func show_item(item: Dictionary, state: Dictionary, profile: Dictionary, now_unix: float) -> void:
	_item = item
	_state = state
	_profile = profile
	_now_unix = now_unix
	_has_item = true
	if _is_initialized:
		_render()


## The garage catalog (AppState.garage_catalog), read for the weapon names of the protection modules. Set before
## [method show_item]; it does not render by itself.
func set_catalog(items: Array) -> void:
	_catalog = items


## Empty category (Kits / Special): only the header and the GARAGE_EMPTY_CATEGORY label remain.
func show_empty() -> void:
	_has_item = false
	_item = {}
	_buy_action = BuyAction.NONE
	_buy_allowed = false
	_equip_allowed = false
	if _is_initialized:
		_apply_empty()


## While a garage request is in flight both action buttons are disabled; releasing the flag
## restores whatever the button matrix decided for the current item.
func set_busy(is_busy: bool) -> void:
	_busy = is_busy
	if _is_initialized:
		_apply_button_states()


## Garage in battle (docs/GARAGE_SPEC.md "In-battle mode"; owner request of 2026-09-24: TankiVerse parity): in a battle whose
## `equipmentChange` is off the Equip button of a turret, hull or paint is locked — `lockMountButton()` for ARMOR, WEAPON,
## COLOR and RESISTANCE items (client-main GarageModel.as:395-420). A container's "Open" is not an equip and stays as it
## is. The server refuses the request too (equipment_change_disabled, DECISIONS G3).
func set_equip_locked(locked: bool) -> void:
	_equip_locked = locked
	if _is_initialized:
		_apply_button_states()


func is_equip_locked() -> bool:
	return _equip_locked


## What a click on the Buy button would do for the item shown — `{ action: BuyAction, allowed, price, quantity, level }`
## — and the picture the panel shows for it. The garage's purchase confirmation and its double-click rule read both
## (owner decision r12: every purchase asks first, RSCD GarageModel.as:689-730). `price` is what the button's face shows:
## the first modification's sale price (BUY), the next modification's (UPGRADE, "Buy M{n}"), or the supply total for the
## stepper's quantity; `level` the modification bought (0 for BUY, the owned one + 1 for UPGRADE).
func purchase_offer() -> Dictionary:
	var price: int = 0
	var level: int = 0
	match _buy_action:
		BuyAction.BUY:
			price = _effective_price(_mod_for_level(0))
		BuyAction.UPGRADE:
			level = maxi(GarageFormat.owned_level(_state, _item_id()), 0) + 1
			price = _effective_price(_mod_for_level(level))
		BuyAction.BUY_SUPPLY:
			price = int(_supply_offer.get("total", 0))
		_:
			price = 0
	return {
		"action": _buy_action,
		"allowed": _has_item and _buy_allowed and not _busy,
		"price": price,
		"quantity": _quantity if _buy_action == BuyAction.BUY_SUPPLY else 1,
		"level": level,
	}


## A hull's level-up tab as drawn ([method GarageHullLevelPanel.layout_state]), {} when the panel shows no hull.
func hull_level_state() -> Dictionary:
	if not _is_initialized or not _hull_levels.visible:
		return {}
	return _hull_levels.layout_state()


func preview_texture() -> Texture2D:
	return _item_image.texture if _has_item and _is_initialized else null


## What a click on the Equip button does for the item shown (the garage's double-click on an owned item, R9; tools):
## nothing while the button is disabled, busy or locked by the battle.
func press_equip() -> void:
	_on_equip_button_pressed()


## The Equip button as drawn (the garage's double-click rule, tools): `{ visible, disabled, caption, caption_y, timer,
## timer_visible }` — the caption at y 8 over the re-mount countdown while one runs, at y 15 otherwise (TimerButton.resize).
func equip_button_state() -> Dictionary:
	var counting: bool = _equip_timer.visible
	return {
		"visible": _equip_button.visible,
		"disabled": _equip_button.disabled,
		"caption": _equip_caption.text if counting else _equip_button.text,
		"caption_y": _equip_caption.position.y if counting else BUTTON_CAPTION_Y_ONE_ROW,
		"timer": _equip_timer.text if counting else "",
		"timer_visible": counting,
	}


## Garage in battle: the RSC re-mount countdowns the garage seeded from GET /api/garage/me (`remountDelay`) — `{"turret":
## deadline, "hull": deadline}` in Time.get_ticks_msec(), a category left out counts nothing; {} stops every countdown
## (a round restart). See "RE-MOUNT COUNTDOWN" in the header.
func set_remount_deadlines(deadlines: Dictionary) -> void:
	_remount_deadlines = deadlines.duplicate()
	if _is_initialized and _has_item:
		_render()


# --- Rendering -------------------------------------------------------------------------------


func _apply_empty() -> void:
	_item_name_label.visible = false
	_mod_table.visible = false
	_hull_levels.visible = false
	_devices_panel.visible = false
	_description_caption.visible = false
	_description_row.visible = false
	_supply_stepper.visible = false
	_property_strip.visible = false
	_render_equip_timer(0)
	_footer.offset_left = FOOTER_X
	# Without the spacer the expanding label centres itself in the free space.
	_spacer.visible = false
	_footer.visible = false
	_empty_label.visible = true


func _render() -> void:
	var category: String = _category()
	var item_id: String = _item_id()

	_empty_label.visible = false
	_item_name_label.visible = true
	_description_row.visible = true
	_spacer.visible = true
	_footer.visible = true

	_item_name_label.text = _display_name(item_id)
	_description_label.text = _kit_text() if category == CATEGORY_KIT else _localized(_item.get("description"))
	if category == CATEGORY_RESISTANCE:
		_description_label.text = _protection_text(item_id)
	_apply_image(item_id)
	_render_stats(category, item_id)
	_render_devices(category, item_id)
	_render_supply_controls(category)
	_render_buttons(category, item_id)


## A kit's text (docs/KITS_SPEC.md §6): its description, what is in it (what the player already has is marked), what the items
## cost together, the kit's discount and — a tank kit — the time its rotation period has left.
func _kit_text() -> String:
	var rows: PackedStringArray = PackedStringArray()
	var description: String = _localized(_item.get("description"))
	if not description.is_empty():
		rows.append(description)
		rows.append("")
	rows.append(tr("GARAGE_KIT_CONTENTS"))
	for line: Variant in _read_array(_item, "lines"):
		if not (line is Dictionary):
			continue
		var text: String = "• " + GarageFormat.kit_line_text(line, TranslationServer.get_locale())
		if bool((line as Dictionary).get("owned", false)):
			text += "  (" + tr("GARAGE_OWNED") + ")"
		rows.append(text)
	rows.append("")
	rows.append(tr("GARAGE_KIT_FULL_PRICE").format({"price": GarageFormat.price(_read_int(_item, "fullPrice", 0))}))
	rows.append(tr("GARAGE_KIT_DISCOUNT").format({"percent": _read_int(_item, "discountPercent", 0)}))
	var time_left: String = GarageFormat.time_left(_item, _now_unix)
	if not time_left.is_empty():
		rows.append(tr("GARAGE_KIT_TIME_LEFT").format({"time": time_left}))
	return "\n".join(rows)


## A protection module's text: "Protection against <weapon>: N %" for the modification shown (the owned one, M0 when not
## owned), then the catalog's description. The weapon is named as its own catalog entry is (the turret, or the mine).
func _protection_text(item_id: String) -> String:
	var rows: PackedStringArray = PackedStringArray()
	var weapon: String = ResistanceModules.weapon_of(item_id)
	var percent: int = ResistanceModules.protection_percent(_mod_for_level(maxi(GarageFormat.owned_level(_state, item_id), 0)))
	if not weapon.is_empty() and percent >= 0:
		var weapon_name: String = ResistanceModules.weapon_name(weapon, _catalog, TranslationServer.get_locale())
		rows.append(tr("GARAGE_PROTECTION_AGAINST").format({"weapon": weapon_name, "percent": percent}))
	var description: String = _localized(_item.get("description"))
	if not description.is_empty():
		if not rows.is_empty():
			rows.append("")
		rows.append(description)
	return "\n".join(rows)


func _apply_image(item_id: String) -> void:
	var texture: Texture2D = null
	# A kit: its own picture (docs/KITS_SPEC.md §6; the same 164 x 106 frame as an item's).
	if _category() == CATEGORY_KIT:
		var kit_path: String = GarageFormat.kit_image_path(_item)
		_item_image.texture = load(kit_path) as Texture2D if not kit_path.is_empty() else null
		_item_image.visible = _item_image.texture != null
		return
	# A supply: the TankiVerse preview first (design D14, GarageFormat.supply_image_path).
	if _category() == CATEGORY_SUPPLY:
		var supply_path: String = GarageFormat.supply_image_path(item_id)
		if not supply_path.is_empty():
			texture = load(supply_path) as Texture2D
	var modification: int = maxi(GarageFormat.owned_level(_state, item_id), 0)
	# A protection module: its own card of this modification, M4 included (no TankModel.art_level clamp), else the
	# weapon's 2018 resistance icon.
	if _category() == CATEGORY_RESISTANCE:
		texture = ResistanceModules.card_texture(item_id, modification)
	var original_path: String = "res://assets/classic_garage/%s_m%d.png" % [item_id, TankModel.art_level_of(_category(), modification)]
	if texture == null and ResourceLoader.exists(original_path):
		texture = load(original_path) as Texture2D
	var supplies: Array[String] = ["repair_kit", "double_armor", "double_damage", "nitro", "mine"]
	if texture == null and supplies.has(item_id):
		texture = ClassicSkin.texture("controls.InventoryIcon@%d" % (supplies.find(item_id) + 8))
	# The TankiVerse paints and the containers (docs/GARAGE_SPEC.md §10).
	var tankiverse_path: String = GarageFormat.tankiverse_item_image_path(item_id) if texture == null else ""
	if not tankiverse_path.is_empty():
		texture = load(tankiverse_path) as Texture2D
	# A paint with no picture of its own: a swatch of its colour (the card shows the same).
	if texture == null and _category() == CATEGORY_PAINT:
		texture = GarageFormat.paint_swatch(_read_string(_read_dictionary(_item, "paint"), "color", ""))
	_item_image.texture = texture
	# A module's 32 x 32 fallback icon is centred at its own size, not blown up to the 164 x 106 frame.
	var small_icon: bool = texture != null and _category() == CATEGORY_RESISTANCE \
		and texture.get_width() <= int(_item_image.custom_minimum_size.x) and texture.get_height() <= int(_item_image.custom_minimum_size.y) \
		and texture.get_height() < 64
	_item_image.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED if small_icon else TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	# Missing artwork: the description takes the full row width.
	_item_image.visible = texture != null


## The modification table of a turret or a hull (ItemInfoPanel.as:775-836): the 16 RSC items draw the server's `properties`
## of each modification (GarageStats.rsc_row_texts, RSC glyphs); hammer, vulcan and the striker their columns. Every row shows the LIST price (`Money.numToString(
## getPriceWithoutDiscount(mod), false)`, :813: plain-space groups, [constant GarageFormat.RSC_MONEY_SEPARATOR]), the
## small rank of the modification (:819) and the shown modification — the owned one, M0 when not owned — is selected
## (:781). Nothing is muted (ModInfoRow.as:90-106).
func _render_stats(category: String, item_id: String) -> void:
	var mods: Array[Dictionary] = _modifications()
	var owned_level: int = GarageFormat.owned_level(_state, item_id)
	# A hull: the level-up tab (levels 0..30) instead of the M0..M4 table (owner rebalance of 2026-11-05).
	_hull_levels.visible = category == CATEGORY_HULL and not mods.is_empty()
	if _hull_levels.visible:
		_mod_table.visible = false
		_hull_levels.set_data(mods, owned_level, _player_rank_id(), _effective_price)
		return
	var icons: Array[Texture2D] = []
	var texts: Array = []
	# A protection module draws its one `<WEAPON>_RESISTANCE` property the same way: the resistance icon over "N%".
	if (category == CATEGORY_TURRET or category == CATEGORY_HULL or category == CATEGORY_RESISTANCE) \
			and GarageStats.has_rsc_properties(_item):
		for property: String in GarageStats.rsc_property_ids(_item):
			icons.append(GarageStats.glyph_texture(property))
		for mod: Dictionary in mods:
			texts.append(Array(GarageStats.rsc_row_texts(mod)))
	else:
		var columns: Array[Dictionary] = GarageStats.columns_for(category, item_id)
		for column: Dictionary in columns:
			icons.append(GarageStats.glyph_texture(str(column.get("icon", ""))))
		for mod: Dictionary in mods:
			var stats: Dictionary = _read_dictionary(mod, "stats")
			var values: Array = []
			for column: Dictionary in columns:
				values.append(GarageStats.format_value(column, stats))
			texts.append(values)
	_mod_table.visible = not mods.is_empty() and not icons.is_empty()
	if not _mod_table.visible:
		return
	# ModTable.correctNonintegralValues: "89" next to "103.3" reads "89.0".
	var padded: Array = GarageStats.pad_columns(texts)
	var rows: Array[Dictionary] = []
	for index: int in range(mods.size()):
		var mod: Dictionary = mods[index]
		rows.append({
			"level": _read_int(mod, "level", index),
			"texts": PackedStringArray(padded[index]),
			"rank_number": GarageFormat.rank_index(_read_rank_requirement(mod)) + 1,
			"price_text": GarageFormat.price(maxi(_read_int(mod, "price", 0), 0), GarageFormat.RSC_MONEY_SEPARATOR),
		})
	_mod_table.set_data(icons, rows, maxi(owned_level, 0))


## Supplies: the stepper (and the Buy button moved after it) and, for an item with a damage range, the properties strip.
func _render_supply_controls(category: String) -> void:
	var is_supply: bool = category == CATEGORY_SUPPLY
	_supply_stepper.visible = is_supply
	_footer.offset_left = SUPPLY_BUY_X if is_supply else FOOTER_X
	var stats: Dictionary = _read_dictionary(_mod_for_level(0), "stats")
	var has_damage: bool = is_supply and stats.has("damageMin") and stats.has("damageMax")
	_property_strip.visible = has_damage
	if has_damage:
		# ItemPropertyIcon.labelText (:42-65) shows the value alone for the mine, "min-max" like inventory.json's
		# "1200-2400", here with the catalog's real roll (D15).
		_property_strip.value_text = "%d-%d" % [_read_int(stats, "damageMin", 0), _read_int(stats, "damageMax", 0)]


## Button matrix (GARAGE_SPEC "InfoPanel"). L = owned modification (-1 when not owned).
func _render_buttons(category: String, item_id: String) -> void:
	_buy_action = BuyAction.NONE
	_buy_text = ""
	_buy_allowed = false
	_buy_unaffordable = false
	_locked_rank_id = ""
	_equip_allowed = false
	_equip_opens_container = false
	_equip_unequips = false
	var buy_visible: bool = true
	var equip_visible: bool = true

	var owned_level: int = GarageFormat.owned_level(_state, item_id)
	var is_owned: bool = owned_level >= 0
	var is_equipped: bool = GarageFormat.is_equipped(_state, _item)
	var player_rank: String = _player_rank_id()
	var crystals: int = _read_int(_profile, "crystals", 0)
	# An item the catalog marks `purchasable: false` (only ever granted) is never offered for sale; the server would
	# refuse it with not_for_sale anyway.
	var purchasable: bool = GarageFormat.is_purchasable(_item)

	match category:
		CATEGORY_TURRET, CATEGORY_HULL, CATEGORY_RESISTANCE:
			var max_level: int = GarageStats.max_level(category)
			if category == CATEGORY_HULL:
				max_level = GarageFormat.max_modification(_item, max_level) # levels 0..30
			if not is_owned and not purchasable:
				buy_visible = false
			elif not is_owned:
				_offer_purchase(0, "GARAGE_BUY_FORMAT", BuyAction.BUY, player_rank, crystals)
			elif owned_level < max_level:
				_offer_purchase(owned_level + 1, "GARAGE_BUY_FORMAT", BuyAction.UPGRADE, player_rank, crystals)
			else:
				# The last modification has no next one to buy: no Buy button (docs/GARAGE_2017_2019_SPEC.md §5.4, "owned
				# turret or hull below M3"). Equip keeps its place at x 281.
				buy_visible = false
			_equip_allowed = is_owned and not is_equipped
			# A protection module in a slot: the button reads Unequip and empties that slot (the 2018 garage).
			if category == CATEGORY_RESISTANCE and is_owned and is_equipped:
				_equip_unequips = true
				_equip_allowed = true
		CATEGORY_PAINT:
			if is_owned or not purchasable:
				buy_visible = false
			else:
				_offer_purchase(0, "GARAGE_BUY_PAINT_FORMAT", BuyAction.BUY, player_rank, crystals)
			_equip_allowed = is_owned and not is_equipped
		CATEGORY_SUPPLY:
			equip_visible = false
			_offer_supply(crystals)
		CATEGORY_KIT:
			# A product kit (docs/KITS_SPEC.md §6): Buy at the price the server quoted, nothing to equip. The rank lock
			# reads like an item's (the kit's own rank is its one modification's).
			equip_visible = false
			_offer_purchase(0, "GARAGE_BUY_KIT_FORMAT", BuyAction.BUY, player_rank, crystals)
		CATEGORY_SPECIAL:
			# A container (docs/GARAGE_SPEC.md §10): "Open" on the right, shown whatever the count — TankiVerse left
			# the count check commented out (ItemInfoPanel.as:1555-1565); the window then disables what cannot be
			# opened. "Buy" on the left for container_0 only, leading to the shop (ItemInfoPanel.as:1567-1569).
			buy_visible = item_id == SHOP_CONTAINER_ID
			if buy_visible:
				_buy_action = BuyAction.OPEN_SHOP
				_buy_text = tr("GARAGE_BUY")
				_buy_allowed = true
			_equip_opens_container = true
			_equip_allowed = true
		_:
			# Kits / Special / unknown categories have nothing to buy or equip.
			buy_visible = false
			equip_visible = false

	# The re-mount countdown (ItemInfoPanel.as:988-1025): an owned item that is not mounted, of a category whose countdown
	# has seconds left, cannot be equipped yet; a battle without equipment change locks Equip without one (:991-995).
	var remount_left: int = 0
	if (category == CATEGORY_TURRET or category == CATEGORY_HULL) and _equip_allowed and not _equip_locked:
		remount_left = _remount_seconds_left(category)
		if remount_left > 0:
			_equip_allowed = false
	_buy_button.visible = buy_visible
	_equip_button.visible = equip_visible
	# An owned paint has no Buy button: let Equip / Equipped take the whole footer instead of
	# sitting alone at its 150 px minimum on the left.
	_equip_button.size_flags_horizontal = Control.SIZE_FILL
	_render_purchase_face(item_id)
	_equip_button.text = tr("GARAGE_EQUIPPED") if is_equipped else tr("GARAGE_EQUIP")
	if _equip_unequips:
		_equip_button.text = tr("GARAGE_UNEQUIP")
	if _equip_opens_container:
		_equip_button.text = tr("GARAGE_OPEN")
	_render_equip_timer(remount_left)
	_apply_price_tone(_buy_allowed and _buy_unaffordable)
	_apply_button_states()


func _render_purchase_face(item_id: String) -> void:
	_buy_button.tooltip_text = _buy_text
	# A container's shop "Buy" is a plain caption like the no-action face (docs/GARAGE_SPEC.md §10).
	var plain: bool = _buy_action == BuyAction.NONE or _buy_action == BuyAction.OPEN_SHOP
	%BuyCaption.visible = not plain
	%BuyPriceRow.visible = not plain
	_buy_button.text = _buy_text if plain else ""
	if plain:
		return
	var level: int = maxi(GarageFormat.owned_level(_state, item_id), 0) + 1 if _buy_action == BuyAction.UPGRADE else 0
	# The next modification is BOUGHT: "Buy M{n}" (`GARAGE_INFO_PANEL_BUTTON_BUY_TEXT + " M" + (mod + 1)`,
	# RSCD alternativa/tanks/gui/ItemInfoPanel.as:646-653).
	%BuyCaption.text = tr("GARAGE_BUY_MOD_FORMAT").format({"n": level}) if _buy_action == BuyAction.UPGRADE else tr("GARAGE_BUY")
	if _buy_action == BuyAction.UPGRADE and _category() == CATEGORY_HULL:
		%BuyCaption.text = tr("GARAGE_BUY_LEVEL_FORMAT").format({"n": level}) # a hull buys its next level
	var price: int = _effective_price(_mod_for_level(level))
	var locked_rank_id: String = _locked_rank_id
	if _buy_action == BuyAction.BUY_SUPPLY:
		price = int(_supply_offer.get("total", price * _quantity))
		if not bool(_supply_offer.get("rank_ok", true)):
			locked_rank_id = str(_supply_offer.get("required_rank_id", ""))
	_layout_buy_info(price, _buy_unaffordable, locked_rank_id)
	# GarageButton.setInfo (:36-41): no info bitmap for a free, allowed item — the caption then sits at y 15.
	var has_info: bool = price > 0 or not locked_rank_id.is_empty()
	%BuyPriceRow.visible = has_info
	%BuyCaption.position.y = BUTTON_CAPTION_Y_TWO_ROWS if has_info else BUTTON_CAPTION_Y_ONE_ROW


## GarageButton.setInfo(cost, rank) (forms/garage/GarageButton.as:26-90) and `set width` (:91-101): the price text with the
## Diamond 5 px after it and 4 px down; rank-locked, "Rank" 4 px after the Diamond and the small rank icon 1 px into the
## label's right edge, 3 px down; price and "Rank" in 0xFF4E00 when refused, with the 0.7 black drop shadow; the block
## centred on the 120-px button at y 25.
func _layout_buy_info(price: int, unaffordable: bool, locked_rank_id: String) -> void:
	var price_label: Label = %BuyPriceLabel
	var diamond: TextureRect = %BuyDiamond
	var rank_label: Label = %BuyRankLabel
	var rank_icon: TextureRect = %BuyRankIcon
	var width: float = 0.0
	price_label.visible = price > 0
	diamond.visible = price > 0
	if price > 0:
		price_label.text = GarageFormat.price(price)
		_style_buy_info_label(price_label, COLOR_BUY_REFUSED if unaffordable else Color.WHITE)
		price_label.position = Vector2.ZERO
		price_label.reset_size()
		diamond.texture = ClassicSkin.texture("assets.Diamond@1")
		diamond.size = diamond.texture.get_size() if diamond.texture != null else Vector2(9, 11)
		diamond.position = Vector2(_label_text_width(price_label) + 5.0, 4.0)
		width = diamond.position.x + diamond.size.x
	var locked: bool = not locked_rank_id.is_empty()
	rank_label.visible = locked
	rank_icon.visible = locked
	if locked:
		rank_label.text = tr("GARAGE_BUY_BUTTON_RANK_LABEL")
		_style_buy_info_label(rank_label, COLOR_BUY_REFUSED)
		rank_label.position = Vector2(width + 4.0, 0.0)
		rank_label.reset_size()
		width = rank_label.position.x + _label_text_width(rank_label)
		var rank_number: int = clampi(GarageFormat.rank_index(locked_rank_id) + 1, 1, GarageFormat.RANK_IDS.size())
		rank_icon.texture = ClassicSkin.texture(SMALL_RANK_ICON_SYMBOL % rank_number)
		rank_icon.size = rank_icon.texture.get_size() if rank_icon.texture != null else Vector2.ZERO
		rank_icon.position = Vector2(width - 1.0, 3.0)
		width = rank_icon.position.x + rank_icon.size.x
	var row: Control = %BuyPriceRow
	row.size = Vector2(width, 20.0)
	row.position = Vector2(float(int(BUY_BUTTON_WIDTH - width) >> 1), 25.0)


func _style_buy_info_label(label: Label, color: Color) -> void:
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", BUY_INFO_SHADOW)
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)


static func _label_text_width(label: Label) -> float:
	var font: Font = label.get_theme_font("font")
	var font_size: int = label.get_theme_font_size("font_size")
	return ceilf(font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x) if font != null else 0.0


## Fills the Buy description for buying / upgrading to `level` with the sale price. Rank-locked, the button keeps its
## Buy / Upgrade face with the price, then "Rank" in 0xFF4E00 and the small rank icon, disabled — `setInfo(cost, rank)`
## with a negative rank (ItemInfoPanel.as:1644-1645, :1669-1671; GarageButton.setInfo :26-90), the same face the supply
## buttons show — and the tooltip names the rank (GARAGE_REQUIRES_RANK). The earlier caption "REQUIRES <RANK>" was cut
## to a few letters in the 120 px button (final review fix of 2026-09-24).
func _offer_purchase(level: int, format_key: String, action: BuyAction, player_rank: String, crystals: int) -> void:
	var mod_text: String = tr("GARAGE_MOD_FORMAT").format({"level": level})
	var mod: Dictionary = _mod_for_level(level)
	if mod.is_empty():
		# Malformed catalog entry: show the offer without a price and never send the request.
		_buy_text = tr(format_key).format({"mod": mod_text, "price": EMPTY_VALUE})
		return
	var rank_id: String = _read_rank_requirement(mod)
	var price: int = _effective_price(mod)
	if _is_rank_locked(rank_id, player_rank):
		_buy_text = tr("GARAGE_REQUIRES_RANK").format({"rank": _rank_display_name(rank_id)})
		_buy_action = action
		_buy_allowed = false
		_buy_unaffordable = price > crystals
		_locked_rank_id = rank_id
		return
	_buy_text = tr(format_key).format({"mod": mod_text, "price": GarageFormat.price(price)})
	_buy_allowed = true
	_buy_action = action
	_buy_unaffordable = price > crystals


## The INVENTORY branch of the reference Buy matrix (GarageFormat.supply_offer, ItemInfoPanel.as:1603-1656): Buy only when
## the rank allows it AND the total is affordable (D12); the stepper only when the rank allows it and one unit is.
func _offer_supply(crystals: int) -> void:
	_buy_action = BuyAction.BUY_SUPPLY
	_buy_text = tr("GARAGE_BUY")
	if _mod_for_level(0).is_empty():
		_supply_offer = {}
		_supply_stepper.enabled = false
		return
	_supply_offer = GarageFormat.supply_offer(_item, _player_rank_id(), crystals, _quantity, _now_unix)
	_supply_stepper.enabled = bool(_supply_offer.get("stepper_enabled", false))
	_buy_allowed = bool(_supply_offer.get("buy_enabled", false))
	_buy_unaffordable = not bool(_supply_offer.get("affordable", true))


## Insufficient crystals never disables Buy (the server answers not_enough_crystals); the
## price text turns danger red instead, the button face goes dark so the red stays readable,
## and the tooltip says why.
func _apply_price_tone(unaffordable: bool) -> void:
	for color_name: StringName in PRICE_TONE_COLORS:
		if unaffordable:
			_buy_button.add_theme_color_override(color_name, COLOR_DANGER)
		else:
			_buy_button.remove_theme_color_override(color_name)
	for style_name: StringName in _price_tone_styles:
		if unaffordable:
			_buy_button.add_theme_stylebox_override(style_name, _price_tone_styles[style_name])
		else:
			_buy_button.add_theme_stylebox_override(style_name, _price_tone_styles[style_name])
	# Keep the full disabled caption available when the native 120px button truncates it.
	_buy_button.tooltip_text = "ERROR_NOT_ENOUGH_CRYSTALS" if unaffordable else _buy_text


## Derives the dark "unaffordable" styleboxes from the theme's AccentButton normal style so
## corner radius and content margins stay identical and the caption never shifts.
func _build_price_tone_styles() -> void:
	_price_tone_styles.clear()
	var states: Dictionary = {"normal": "UP", "hover": "OVER", "pressed": "DOWN", "hover_pressed": "DOWN", "disabled": "OFF"}
	for state: String in states:
		var style: StyleBox = ClassicSkin.strip("assets.button.bigbutton_", states[state], 7)
		_price_tone_styles[state] = style
		_buy_button.add_theme_stylebox_override(state, style)
		_equip_button.add_theme_stylebox_override(state, style)

func _apply_button_states() -> void:
	_buy_button.disabled = _busy or not _buy_allowed
	_equip_button.disabled = _busy or not _equip_allowed or (_equip_locked and not _equip_opens_container)
	# The slots of the "Skins" block are locked while a garage request is in flight like the two buttons.
	for button: GarageDeviceButton in _device_buttons:
		button.set_busy(_busy)


# --- The Equip button's re-mount countdown (see the header) -------------------------------------------------------------


## The Equip button's countdown face (RSC `TimerButton`, RSCD alternativa/tanks/gui/buttons/TimerButton.as:24-39): a
## caption Label laid out like the Buy button's (BuyCaption) and the timer Label at (2, 25), (width − 4) × 24, 14 px, centred,
## white with `DropShadowFilter(1, 45, 0, 0.7)`. Both stay hidden — the button draws its own caption — until a countdown
## runs ([method _render_equip_timer]).
func _build_equip_timer() -> void:
	var buy_caption: Label = %BuyCaption
	_equip_caption = Label.new()
	_equip_caption.name = "EquipCaption"
	_equip_caption.visible = false
	_equip_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_equip_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_equip_caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_equip_caption.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_equip_button.add_child(_equip_caption)
	_equip_caption.position = Vector2(buy_caption.offset_left, BUTTON_CAPTION_Y_TWO_ROWS)
	_equip_caption.size = Vector2(BUY_BUTTON_WIDTH - 2.0 * buy_caption.offset_left,
		buy_caption.offset_bottom - buy_caption.offset_top)
	_equip_timer = Label.new()
	_equip_timer.name = "EquipTimer"
	_equip_timer.visible = false
	_equip_timer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_equip_timer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_equip_timer.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_equip_timer.add_theme_font_size_override("font_size", EQUIP_TIMER_FONT_SIZE)
	_style_buy_info_label(_equip_timer, Color.WHITE)
	_equip_button.add_child(_equip_timer)
	_equip_timer.position = Vector2(2.0, BUTTON_SECOND_ROW_Y)
	_equip_timer.size = Vector2(BUY_BUTTON_WIDTH - 4.0, EQUIP_TIMER_HEIGHT)


## `TimerButton.startTimer` / `hideTime` (:41-82): with [param seconds_left] > 0 the caption moves into the label at y 8 and
## the countdown, `TimeFormatter.format` of the whole seconds left ([method GarageFormat.duration]), shows under it;
## otherwise the button's own caption, no timer.
func _render_equip_timer(seconds_left: int) -> void:
	var counting: bool = seconds_left > 0
	_equip_caption.visible = counting
	_equip_timer.visible = counting
	if not counting:
		_equip_timer.text = ""
		return
	_equip_caption.text = _equip_button.text
	_equip_button.text = ""
	_equip_timer.text = GarageFormat.duration(seconds_left)


## The whole seconds left of [param category]'s re-mount countdown, counted up (`CountDownTimer.getRemainingSeconds`,
## RSCD controls/timer/CountDownTimer.as:68-73: `Math.ceil((endTime − getTimer()) / 1000)`); 0 without one (a paint: COLOR
## is seeded 0, Mylafisu.as:38).
func _remount_seconds_left(category: String) -> int:
	var deadline: Variant = _remount_deadlines.get(category)
	if not (deadline is int or deadline is float):
		return 0
	return maxi(ceili((float(deadline) - float(Time.get_ticks_msec())) / 1000.0), 0)


## The garage's one-second tick: the same item and state at [param now_unix]. The re-mount countdown on Equip is drawn again,
## and at 0 the button enables, which renders the whole panel.
func update_clock(now_unix: float) -> void:
	_now_unix = now_unix
	if not _is_initialized or not _has_item:
		return
	# The re-mount countdown on Equip: redrawn every tick; at 0 the button enables (`onCompleteAfter` → `hideTime`, the
	# panel's `updateEquipButton`, TimerButton.as:84-88).
	if _equip_timer.visible:
		var left: int = _remount_seconds_left(_category())
		if left <= 0:
			_render()
			return
		_equip_timer.text = GarageFormat.duration(left)


# --- The "Skins" block (see the header) --------------------------------------------------------------------------------


## The slot button of [param slot] (tools).
func device_button(slot: DeviceSlot) -> GarageDeviceButton:
	return _device_buttons[slot]


## What the block shows (tools): `{ visible, rect (panel coordinates), caption, caption_rect, description_caption,
## description_caption_visible, slots: [{ slot, visible, locked, rect, image }] }`.
func devices_state() -> Dictionary:
	var caption: Label = %DevicesCaption
	var slots: Array = []
	for slot: int in _device_buttons.size():
		var button: GarageDeviceButton = _device_buttons[slot]
		slots.append({
			"slot": slot,
			"visible": button.visible,
			"locked": button.is_locked(),
			"rect": Rect2(button.global_position - global_position, button.size),
			"image": button.image(),
		})
	return {
		"visible": _devices_panel.visible,
		"rect": Rect2(_devices_panel.global_position - global_position, _devices_panel.size),
		"caption": tr(caption.text),
		"caption_rect": Rect2(caption.global_position - global_position, caption.size),
		"description_caption": tr(_description_caption.text),
		"description_caption_visible": _description_caption.visible,
		"description_caption_rect": Rect2(_description_caption.global_position - global_position, _description_caption.size),
		"slots": slots,
	}


## The slot buttons, in the row under the caption.
func _build_device_slots() -> void:
	for slot: int in DeviceSlot.size():
		var button: GarageDeviceButton = DEVICE_BUTTON_SCENE.instantiate() as GarageDeviceButton
		button.name = "SkinSlot" if slot == DeviceSlot.SKIN else "ShotEffectsSlot"
		_device_slots.add_child(button)
		button.slot_pressed.connect(_on_device_button_pressed.bind(slot))
		_device_buttons.append(button)


## `ItemInfoDevicesPanel.updateGradeButton` (ORIG :111-157) for the slot that is built, and the block's own
## visibility (see the header).
func _render_devices(category: String, item_id: String) -> void:
	var shown: bool = (category == CATEGORY_TURRET or category == CATEGORY_HULL) and GarageFormat.owned_level(_state, item_id) >= 0
	_devices_panel.visible = shown
	# `descriptionCaptionLabel.visible = divicesPanelVisible && itemDescriptionLabel.visible` (ItemInfoPanel.as:551).
	_description_caption.visible = shown
	if not shown:
		return
	# Slot 0, the skin: every turret and hull has it; clickable with at least one skin in the catalog.
	var skin_button: GarageDeviceButton = _device_buttons[DeviceSlot.SKIN]
	skin_button.visible = true
	if GarageFormat.skins_of(_item).is_empty():
		skin_button.show_locked()
	else:
		var mounted: Dictionary = GarageFormat.find_skin(_item, GarageFormat.mounted_id(_state, "skins", item_id))
		var symbol: String = GarageFormat.skin_icon_symbol(mounted)
		skin_button.show_image(ClassicSkin.texture(symbol if not symbol.is_empty() else DEFAULT_SKIN_ICON))
	var shot_button: GarageDeviceButton = _device_buttons[DeviceSlot.SHOT_EFFECT]
	shot_button.visible = category == CATEGORY_TURRET
	if shot_button.visible:
		if ShotEffects.profiles(item_id).size() <= 1:
			shot_button.show_locked()
		else:
			shot_button.show_image(ShotEffects.icon(item_id, GarageFormat.mounted_id(_state, "shotEffects", item_id)))


func _on_device_button_pressed(slot: int) -> void:
	if _busy or not _has_item or not _devices_panel.visible:
		return
	var item_id: String = _item_id()
	if item_id.is_empty():
		return
	if slot == DeviceSlot.SKIN:
		skins_requested.emit(item_id)
	elif slot == DeviceSlot.SHOT_EFFECT and ShotEffects.profiles(item_id).size() > 1:
		shot_effects_requested.emit(item_id)


# --- Button handlers -------------------------------------------------------------------------


func _on_buy_button_pressed() -> void:
	if _busy or not _has_item or not _buy_allowed:
		return
	var item_id: String = _item_id()
	if item_id.is_empty():
		return
	match _buy_action:
		BuyAction.BUY:
			buy_requested.emit(item_id)
		BuyAction.UPGRADE:
			upgrade_requested.emit(item_id)
		BuyAction.BUY_SUPPLY:
			buy_supply_requested.emit(item_id, _quantity)
		BuyAction.OPEN_SHOP:
			shop_requested.emit()
		_:
			pass


func _on_equip_button_pressed() -> void:
	if _busy or not _has_item or not _equip_allowed:
		return
	var item_id: String = _item_id()
	if item_id.is_empty():
		return
	if _equip_opens_container:
		open_container_requested.emit(item_id)
		return
	if _equip_locked:
		return
	if _equip_unequips:
		unequip_requested.emit(item_id)
		return
	equip_requested.emit(item_id)


## NumStepper CHANGE → `inventoryNumChanged` (ItemInfoPanel.as:2268-2294): the Buy face follows the quantity live.
func _on_supply_stepper_number_changed(new_value: int) -> void:
	_quantity = clampi(new_value, 1, GarageFormat.SUPPLY_MAX_QUANTITY)
	if _has_item and _category() == CATEGORY_SUPPLY:
		_render_buttons(_category(), _item_id())


# --- Supplies (see the header) ---------------------------------------------------------------------------------------


## The supply quantity stepper (tools).
func supply_stepper() -> ClassicNumStepper:
	return _supply_stepper


## Sets the supply quantity as typing it into the stepper does (tools): clamped to 1..9999, the Buy face follows.
func set_supply_quantity(quantity: int) -> void:
	_supply_stepper.set_value_no_signal(quantity)
	_on_supply_stepper_number_changed(_supply_stepper.value)


## The last supply Buy matrix (GarageFormat.supply_offer) plus what the panel shows for it (tools).
func supply_offer_state() -> Dictionary:
	var result: Dictionary = _supply_offer.duplicate()
	var price_label: Label = %BuyPriceLabel
	var rank_label: Label = %BuyRankLabel
	result["quantity"] = _quantity
	result["buy_disabled"] = _buy_button.disabled
	result["buy_visible"] = _buy_button.visible
	result["stepper_visible"] = _supply_stepper.visible
	result["stepper_enabled"] = _supply_stepper.enabled
	result["stepper_alpha"] = _supply_stepper.modulate.a
	result["price_text"] = price_label.text if price_label.visible else ""
	result["price_color"] = price_label.get_theme_color("font_color")
	result["rank_label_visible"] = rank_label.visible
	result["rank_label_text"] = rank_label.text
	result["rank_icon_visible"] = (%BuyRankIcon as TextureRect).visible
	result["caption_text"] = (%BuyCaption as Label).text
	result["property_strip_visible"] = _property_strip.visible
	result["property_text"] = _property_strip.value_text
	result["buy_rect"] = Rect2(_buy_button.global_position - global_position, _buy_button.size)
	result["stepper_rect"] = Rect2(_supply_stepper.global_position - global_position, _supply_stepper.size)
	return result


## Builds the stepper (a caption-less ClassicNumStepper at the reference place) and the mine's properties strip.
func _build_supply_controls() -> void:
	_supply_stepper = ClassicNumStepper.new()
	_supply_stepper.name = "SupplyStepper"
	_supply_stepper.show_caption = false
	_supply_stepper.min_value = 1
	_supply_stepper.max_value = GarageFormat.SUPPLY_MAX_QUANTITY
	_supply_stepper.value = _quantity
	_supply_stepper.visible = false
	$Content.add_child(_supply_stepper)
	_supply_stepper.anchor_left = 0.0
	_supply_stepper.anchor_right = 0.0
	_supply_stepper.anchor_top = 1.0
	_supply_stepper.anchor_bottom = 1.0
	_supply_stepper.offset_left = SUPPLY_STEPPER_X
	_supply_stepper.offset_right = SUPPLY_STEPPER_X + ClassicNumStepper.WIDTH
	_supply_stepper.offset_top = SUPPLY_STEPPER_BOTTOM_OFFSET
	_supply_stepper.offset_bottom = SUPPLY_STEPPER_BOTTOM_OFFSET + ClassicNumStepper.HEIGHT - ClassicNumStepper.TOP
	_supply_stepper.number_changed.connect(_on_supply_stepper_number_changed)
	_property_strip = PropertyStrip.new()
	_property_strip.name = "PropertyStrip"
	_property_strip.visible = false
	var box: Node = _item_name_label.get_parent()
	box.add_child(_property_strip)
	box.move_child(_property_strip, _item_name_label.get_index() + 1)


## The reference's properties panel for one property (ItemInfoPanel.as:508-520, :2033-2096 with ItemPropertyIcon.as):
## the Left / Center / Right strip across the text width, the damage icon (`damageBd` = ItemInfoPanel_bitmapArmorWear,
## :81) centred at y 6, and its value under it — white, 12 px, 2 px below the icon, centred on it minus Flash's 3 px
## (`posLabel`, ItemPropertyIcon.as:66-83). The label's thickness 100 has no Godot counterpart (the action feed's note).
class PropertyStrip:
	extends Control
	const LEFT: String = "alternativa.tanks.gui.ItemInfoPanel_bitmapPropertiesLeft"
	const CENTER: String = "alternativa.tanks.gui.ItemInfoPanel_bitmapPropertiesCenter"
	const RIGHT: String = "alternativa.tanks.gui.ItemInfoPanel_bitmapPropertiesRight"
	const ICON: String = "alternativa.tanks.gui.ItemInfoPanel_bitmapArmorWear"
	const ICON_Y: float = 6.0
	const LABEL_GAP: float = 2.0
	const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
	const FONT_SIZE: int = 12
	var value_text: String = "":
		set(value):
			value_text = value
			queue_redraw()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		var left: Texture2D = ClassicSkin.texture(LEFT)
		custom_minimum_size = Vector2(0, left.get_height() if left != null else 72)

	func _draw() -> void:
		var left: Texture2D = ClassicSkin.texture(LEFT)
		var center: Texture2D = ClassicSkin.texture(CENTER)
		var right: Texture2D = ClassicSkin.texture(RIGHT)
		var icon: Texture2D = ClassicSkin.texture(ICON)
		if left == null or center == null or right == null or icon == null:
			return
		var height: float = left.get_height()
		draw_texture(left, Vector2.ZERO)
		draw_texture_rect(center, Rect2(left.get_width(), 0, size.x - left.get_width() - right.get_width(), height), false)
		draw_texture(right, Vector2(size.x - right.get_width(), 0))
		var icon_x: float = roundf((size.x - icon.get_width()) * 0.5)
		draw_texture(icon, Vector2(icon_x, ICON_Y))
		var text_width: float = FONT.get_string_size(value_text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
		var label_x: float = -3.0
		if icon.get_width() > text_width:
			label_x = roundf((icon.get_width() - text_width) * 0.5) - 3.0
		elif text_width > icon.get_width():
			label_x = -roundf((text_width - icon.get_width()) * 0.5) - 3.0
		# The TextField's 2 px gutter, then the ascent down to the baseline.
		var baseline: Vector2 = Vector2(icon_x + label_x + 2.0,
			ICON_Y + icon.get_height() + LABEL_GAP + 2.0 + FONT.get_ascent(FONT_SIZE))
		draw_string(FONT, baseline, value_text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, Color.WHITE)


# --- Scrolling (fl ScrollPane, see the header) ------------------------------------------------


## The pane's scroll position in pixels (tools).
func scroll_position() -> float:
	return float(_scroll.scroll_vertical)


## contentHeight - availableHeight, at least 0 (fl BaseScrollPane.as:163).
func max_scroll_position() -> float:
	var v_scroll_bar: VScrollBar = _scroll.get_v_scroll_bar()
	return maxf(0.0, v_scroll_bar.max_value - v_scroll_bar.page)


## Moves the pane to [param new_position] (clamped). tools/ui_shot.gd uses it for --info-scroll.
func set_scroll_position(new_position: float) -> void:
	_scroll.scroll_vertical = roundi(clampf(new_position, 0.0, max_scroll_position()))


func scroll_bar() -> ClassicScrollBar:
	return _info_scroll_bar


## Wheel over the text: the reference's step replaces Godot's own (gui_input fires before the
## ScrollContainer's handler, so accepting the event there replaces it).
func _on_scroll_gui_input(event: InputEvent) -> void:
	if _scroll_by_wheel(event):
		_scroll.accept_event()


## Wheel over the bar: the bar is part of the fl pane, so it scrolls the text too.
func _on_info_scroll_bar_gui_input(event: InputEvent) -> void:
	if _scroll_by_wheel(event):
		_info_scroll_bar.accept_event()


func _on_info_scroll_bar_scroll_requested(new_position: float) -> void:
	_scroll.scroll_vertical = roundi(new_position)


func _on_v_scroll_bar_changed() -> void:
	_sync_info_scroll_bar()


func _on_v_scroll_bar_value_changed(_value: float) -> void:
	_sync_info_scroll_bar()


## BaseScrollPane.handleWheel (FL BaseScrollPane.as:181-190): pos -= delta * 4 (verticalLineScrollSize,
## :81, :335), only while the text is taller than the pane. Returns true for every wheel event, which
## is then taken so it reaches nothing behind the garage (DECISIONS U4); horizontal wheels do nothing.
func _scroll_by_wheel(event: InputEvent) -> bool:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button == null:
		return false
	var notches: float = 0.0
	match button.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			notches = 1.0
		MOUSE_BUTTON_WHEEL_DOWN:
			notches = -1.0
		MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
			return true
		_:
			return false
	var max_position: float = max_scroll_position()
	if not button.pressed or max_position <= 0.0:
		return true
	# ASSUMPTION A-UI-8: a precision device's fractional factor scales the step (Flash had whole notches only).
	var factor: float = button.factor if button.factor > 0.0 else 1.0
	var step: float = notches * factor * ClassicScrollBar.wheel_delta_per_notch() * ClassicScrollBar.LINE_SCROLL_SIZE
	set_scroll_position(float(_scroll.scroll_vertical) - step)
	return true


func _sync_info_scroll_bar() -> void:
	var v_scroll_bar: VScrollBar = _scroll.get_v_scroll_bar()
	_info_scroll_bar.configure(v_scroll_bar.value, v_scroll_bar.page, max_scroll_position())


# --- Item helpers ----------------------------------------------------------------------------


func _category() -> String:
	return _read_string(_item, "category", "").strip_edges().to_lower()


func _item_id() -> String:
	return _read_string(_item, "id", "").strip_edges()


func _display_name(item_id: String) -> String:
	var display_name: String = _localized(_item.get("name"))
	if display_name.is_empty():
		display_name = item_id.capitalize()
	if display_name.is_empty():
		display_name = EMPTY_VALUE
	# A turret or a hull is named with its modification, "Railgun M1": `itemService.getName` appends
	# " " + getModificationIndexText for every modification item (ORIG alternativa/tanks/service/item/ItemServiceImpl.as:
	# 115-123, read by ItemInfoPanel.as:549; RSCD alternativa/tanks/gui/ItemInfoPanel.as:651) — the owned modification,
	# M0 for one that is not owned yet, as its card in the strip reads (GarageItemCard).
	var category: String = _category()
	if category == CATEGORY_TURRET or category == CATEGORY_RESISTANCE:
		display_name += " M%d" % maxi(GarageFormat.owned_level(_state, item_id), 0)
	elif category == CATEGORY_HULL:
		# A hull has levels (owner rebalance of 2026-11-05): "Hunter Level 12", Level 0 for one not owned yet.
		display_name += " " + tr("GARAGE_LEVEL_FORMAT").format({"n": maxi(GarageFormat.owned_level(_state, item_id), 0)})
	return display_name


## {en, ru} → current locale (GarageFormat handles the en fallback); null → "".
func _localized(value: Variant) -> String:
	if value == null:
		return ""
	return GarageFormat.localized(value, TranslationServer.get_locale()).strip_edges()


func _modifications() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Variant in _read_array(_item, "modifications"):
		if entry is Dictionary:
			result.append(entry)
	return result


## The modification with the given level; an entry without "level" counts as its index.
func _mod_for_level(level: int) -> Dictionary:
	var mods: Array[Dictionary] = _modifications()
	for index: int in range(mods.size()):
		if _read_int(mods[index], "level", index) == level:
			return mods[index]
	return {}


## Sale-adjusted price of one modification (GarageFormat mirrors the server rule).
func _effective_price(mod: Dictionary) -> int:
	# A kit's price is the server's quote (the items at their prices of the moment, the kit's discount already off).
	if _category() == CATEGORY_KIT:
		return maxi(_read_int(mod, "price", 0), 0)
	var listed: int = maxi(_read_int(mod, "price", 0), 0)
	return maxi(GarageFormat.discounted_price(listed, _item, _now_unix), 0)


func _read_rank_requirement(mod: Dictionary) -> String:
	var rank_id: String = _read_string(mod, "minRankId", "").strip_edges().to_lower()
	if rank_id.is_empty():
		return DEFAULT_RANK_ID
	return rank_id


func _is_rank_locked(required_rank_id: String, player_rank_id: String) -> bool:
	return GarageFormat.rank_index(player_rank_id) < GarageFormat.rank_index(required_rank_id)


func _player_rank_id() -> String:
	var rank_id: String = _read_string(_read_dictionary(_profile, "rank"), "id", "").strip_edges().to_lower()
	if rank_id.is_empty():
		return DEFAULT_RANK_ID
	return rank_id


func _rank_display_name(rank_id: String) -> String:
	var key: String = "RANK_" + rank_id.to_upper()
	var translated: String = tr(key)
	if translated == key:
		# Unknown rank id (no translation): show the id itself rather than a raw key.
		return rank_id.capitalize()
	return translated


# --- Defensive readers -----------------------------------------------------------------------


static func _read_dictionary(source: Dictionary, key: String) -> Dictionary:
	var value: Variant = source.get(key)
	if value is Dictionary:
		return value
	return {}


static func _read_array(source: Dictionary, key: String) -> Array:
	var value: Variant = source.get(key)
	if value is Array:
		return value
	return []


static func _read_string(source: Dictionary, key: String, fallback: String) -> String:
	var value: Variant = source.get(key)
	if value is String:
		return value
	if value is StringName:
		return String(value)
	return fallback


## JSON numbers arrive as float; tolerate ints, floats, numeric strings and anything else (null).
static func _read_int(source: Dictionary, key: String, fallback: int) -> int:
	var value: Variant = source.get(key)
	match typeof(value):
		TYPE_INT, TYPE_FLOAT:
			return int(value)
		TYPE_STRING:
			var value_text: String = value
			if value_text.is_valid_int():
				return int(value_text)
			return fallback
		_:
			return fallback
