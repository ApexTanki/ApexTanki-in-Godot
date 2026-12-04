class_name GarageScreen
extends Control
## Garage shell (docs/GARAGE_SPEC.md §3 "Garage shell"). Also the in-battle garage ([member in_battle]).
##
## The single orchestrator of the garage screen. It
##   - loads the catalog (once per session) and the player's GarageState through NetClient
##     into AppState, showing the loading overlay (with Retry on failure) meanwhile,
##   - owns the UI state: current category, selected item id and the busy flag,
##   - drives the child panels by calling their methods (TankPreview.show_tank,
##     GarageInfoPanel.show_item/show_empty/set_busy, GarageItemStrip.set_items/select/
##     set_enabled, GarageCategoryTabs.select_category) and reacts to their signals,
##   - opens the skins window (§5.6) from slot 0 of the information panel's "Skins" block, asks before a skin is
##     bought (§5.8) and shows the mounted skins on the tank of the preview (§4.4 item 5),
##   - asks before every purchase the player can pay for — a turret, hull or paint, the next modification, a supply, a
##     kit, a skin (owner decision r12; RSC's ConfirmAlert, [method _ask_before_purchase]),
##   - in a battle, seeds RSC's re-mount countdowns once per visit from GET /api/garage/me `remountDelay` and stops them
##     at a round restart (G-22, owner decision r12; [method _seed_remount_countdowns]),
##   - runs the buy / upgrade / equip / buy-supply / skin actions: busy → await NetClient → on ok
##     NetClient has already applied AppState.update_profile + AppState.set_garage (the re-render
##     comes back through EventBus.garage_updated), on error EventBus.server_error (server codes,
##     toasted by main.gd) or an ERROR_CONNECTION_LOST toast (transport failures — the request may
##     have been committed, so the garage and the profile are read again before Buy / Upgrade /
##     Equip come back: [member _needs_resync]).
## The children never touch NetClient or AppState for garage data.
##
## Preview composition rule: the tank shows the equipped hull / turret / paint, except that
## the selected item replaces the equipped one of its own category (turret / hull / paint).
## Hull and turret are shown at the modification the player owns (GarageFormat.owned_level);
## an item that is not owned yet is shown at M0. Each of the two wears the skin mounted on it
## (state.skins.mounted, docs/GARAGE_2017_2019_SPEC.md §6.2): "After Equip the garage's 3D preview shows the skin"
## (§5.6). A skin that is not owned is never tried on (ASSUMPTION A-UI-4).
##
## With [member offline_preview] (tools/ui_shot.gd) NetClient is never touched: everything is
## rendered from AppState.garage_catalog / AppState.garage and actions are no-ops.

const CATEGORY_TURRET: String = "turret"
const CATEGORY_HULL: String = "hull"
const CATEGORY_PAINT: String = "paint"
## Pixels between the last category tab and the Paints tab's search.
const PAINT_SEARCH_GAP: float = 5.0
const CATEGORY_SUPPLY: String = "supply"
## The Kits tab (docs/KITS_SPEC.md): its entries are GarageFormat.kit_view()s, not catalog items.
const CATEGORY_KIT: String = "kit"
## The Protection tab (owner request of 2026-10-25, the 2018 garage; [ResistanceModules]): modules are bought and upgraded
## like turrets and sit in the three slots of [GarageResistanceSlots], shown while this tab is pressed.
const CATEGORY_RESISTANCE: String = "resistance"
## The protection slots sit this far in from the information panel and the parts window (the preview's lower-right corner).
const RESISTANCE_SLOTS_MARGIN: float = 8.0
const DEFAULT_CATEGORY: String = CATEGORY_TURRET
## Category -> key of that category's equipped item id inside GarageState.equipped.
const EQUIPPED_ID_KEYS: Dictionary[String, String] = {
	"turret": "turretId",
	"hull": "hullId",
	"paint": "paintId",
}
## Overlay label texts are translation keys; Label.text auto-translates and follows locale changes.
const LOADING_KEY: String = "GARAGE_LOADING"
## Whether the hangar tank also wears the turret / hull that is only SELECTED in the strip (see [method _render_preview]).
const PREVIEW_SHOWS_SELECTED_PARTS: bool = false
const LOAD_FAILED_KEY: String = "GARAGE_LOAD_FAILED"
## Containers (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10): the dialog and its
## requests live in ContainerFlow, added as the garage's last child so its overlay covers the whole screen.
const CONTAINER_FLOW_SCENE: PackedScene = preload("res://scenes/garage/containers/container_flow.tscn")
## The top bar's Settings dialog, made the first time SETTINGS is pressed (perf pass): as a node of garage.tscn it was
## built with every garage — 26 ms of the in-battle overlay's opening frame, for a dialog most visits never open
## (scratchpad pcb_probe garage_parts: instantiate 1.7-2.5 ms + ready 23.4 ms).
const SETTINGS_DIALOG_SCENE: PackedScene = preload("res://scenes/lobby/dialogs/settings_dialog.tscn")
## Supplies rebuild (docs/GARAGE_SPEC.md "ConfirmAlert"; owner request of 2026-09-24: TankiVerse parity, design D11): a supply
## purchase asks first (GarageModel.onBuyClick → showConfirmAlert, client-main GarageModel.as:492-606). Added as the
## garage's last child so its black overlay covers the whole garage (and, in battle, the dim behind it).
const CONFIRM_ALERT_SCENE: PackedScene = preload("res://scenes/garage/garage_confirm_alert.tscn")
## Skins (docs/GARAGE_2017_2019_SPEC.md §5.6; TASK 5): the skins window — a modal of the garage screen, added under the
## purchase confirmation, which a row's Buy opens over it (§5.8).
const DEVICES_WINDOW_SCENE: PackedScene = preload("res://scenes/garage/devices_window.tscn")
## The information panel's clock is redrawn every second: the in-battle re-mount countdown on Equip (the original's
## `CountDownTimer` ticks once a second, RSCD controls/timer/CountDownTimer.as).
const CLOCK_TICK_SECONDS: float = 1.0
## Server refusals that say the state on screen is stale (§6.3): the garage is read again once.
const STALE_UPGRADE_CODES: PackedStringArray = [
	"upgrade_state_changed",
	# a kit that left the offers or changed its price while its card was on screen (docs/KITS_SPEC.md §5)
	"kit_unavailable", "kit_price_changed",
]
## The two purchases the confirmation asks about ([member _pending_purchase]): a new item, the next modification.
const PURCHASE_BUY: String = "buy"
const PURCHASE_UPGRADE: String = "upgrade"
## The picture of a turret or hull modification (the information panel's own pictures).
const PURCHASE_PREVIEW_PATH: String = "res://assets/classic_garage/%s_m%d.png"

## When true (set by tools/ui_shot.gd before the scene enters the tree) the garage never
## calls NetClient and renders from AppState only.
@export var offline_preview: bool = false

# --- Garage in battle (docs/GARAGE_SPEC.md "In-battle mode"; owner request of 2026-09-24: TankiVerse parity) -----------

## The red return arrow or Esc in the in-battle garage: the battle screen closes this garage and asks the server about the
## equipment — `closeGarageInBattle` (client-main PanelModel.as:382-386, reached from Esc and the arrow via
## `showQuitDialog`, :417-422, :1644-1650).
signal return_to_battle_requested
## BATTLES in the in-battle garage: the battle screen drops this garage WITHOUT asking about the equipment and shows its
## "Leave the battle?" question — `showBattleSelect` calls `closeGarage()`, not `closeGarageInBattle()`, while the
## garage is open in a battle (PanelModel.as:1500-1510).
signal leave_battle_requested

## Set by the battle screen before the scene enters the tree: the garage opens over the running battle the way the
## reference's does in a battle (docs/GARAGE_SPEC.md "In-battle mode") — no tank preview (`if (!isInBattle) tankPreview =
## new TankPreview(...)`, client-main GarageWindow.as:83-92), no background of its own (the dimmed battle shows through
## where the preview would be, and a click there reaches the battle's dim), and the top bar in the in-battle garage's
## mode: GARAGE off, BATTLES on (`partSelected(1)`, PanelModel.as:853-858), QUIT replaced by the return arrow.
## Set before the garage enters the tree, it removes the preview at once (_discard_tank_preview), so the preview's _ready —
## which builds the hangar room, a main-thread hitch in a running battle — never runs for a preview nobody sees.
@export var in_battle: bool = false:
	set(value):
		in_battle = value
		if value and not is_inside_tree():
			_discard_tank_preview()
			_discard_chat_panel()

@onready var _top_bar: TopBar = %TopBar
## Null in the in-battle garage (no preview there, [member in_battle]).
@onready var _tank_preview: TankPreview = get_node_or_null(^"%TankPreview") as TankPreview
@onready var _info_panel: GarageInfoPanel = %InfoPanel
@onready var _item_strip: GarageItemStrip = %ItemStrip
@onready var _category_tabs: GarageCategoryTabs = %CategoryTabs
## The Paints tab's search (owner request of 2026-10-25, with the ~330 paints of the container): right of the tabs, Paints only.
@onready var _paint_search: LineEdit = %PaintSearch
@onready var _loading_overlay: PanelContainer = %LoadingOverlay
@onready var _loading_label: Label = %LoadingLabel
@onready var _retry_button: Button = %RetryButton
@onready var _placeholder_dialog: PlaceholderDialog = %PlaceholderDialog
## Null until SETTINGS is first pressed ([constant SETTINGS_DIALOG_SCENE]).
var _settings_dialog: SettingsDialog = null

## Category shown in the strip: turret | hull | paint | supply | kit | special.
var _category: String = DEFAULT_CATEGORY
## Id of the selected catalog item; "" when the category is empty.
var _selected_id: String = ""
## What the Paints tab's search holds, lower case and trimmed; "" lists every paint.
var _paint_query: String = ""
## True while a buy / upgrade / equip / supply request is in flight.
var _busy: bool = false
## True while _load() is awaiting the catalog / garage requests (renders are deferred).
var _is_loading: bool = false
## True after an indeterminate failure (no answer, a timeout, an answer that could not be read) of a buy / upgrade / equip / supply
## request: the server may have committed it, so the crystals and the garage on screen cannot be trusted. Buy / Upgrade / Equip stay
## locked until _load() has read the garage and the profile again (the Retry button asks again while that fails).
var _needs_resync: bool = false
## Prevents a second SceneRouter transition if GARAGE/LOBBY is pressed twice.
var _is_leaving: bool = false
## Prevents a second quit sequence if the button is pressed again before the tree quits.
var _is_quitting: bool = false
## True once _ready() finished; NOTIFICATION_TRANSLATION_CHANGED can arrive earlier.
var _is_initialized: bool = false
## "hull|mod|turret|mod|paintId" of the last show_tank() call; the 3D rig is only rebuilt on change.
var _preview_key: String = ""
## The container dialog (docs/GARAGE_SPEC.md §10), created in _ready().
var _containers: ContainerFlow = null
## The purchase confirmation (supplies rebuild), created in _ready() after the container flow.
var _confirm_alert: GarageConfirmAlert = null
## The one-second tick of the information panel's clock, created in _ready().
var _clock_tick: Timer = null
## True while the quiet re-read of the garage ([method _reread_garage]) is in flight.
var _is_rereading: bool = false
## Counts the garage states this screen has seen (EventBus.garage_updated): a re-read that was overtaken is dropped.
var _garage_revision: int = 0
## The skins window (docs/GARAGE_2017_2019_SPEC.md §5.6), created in _ready().
var _devices_window: GarageDevicesWindow = null
## The three protection slots (the Protection tab only), created in _ready().
var _resistance_slots: GarageResistanceSlots = null
## The battle's `equipmentChange` is off ([method set_equip_locked]): the protection slots take no click either.
var _equip_locked: bool = false
## The skin the purchase confirmation is asking about ("" = it asks about a catalog item): "Yes" then buys the skin.
var _pending_skin_id: String = ""
## The turret, hull or paint purchase the confirmation is asking about (owner decision r12): `{ item_id, action:
## PURCHASE_BUY | PURCHASE_UPGRADE, expected }` — "Yes" sends it ([method _on_confirm_alert_purchase_confirmed]); {} = none.
var _pending_purchase: Dictionary = {}
## Garage in battle: true once this visit's re-mount countdowns were seeded ([method _seed_remount_countdowns]), and the
## round they were seeded in.
var _remount_seeded: bool = false
var _remount_round: int = 0
## The item whose purchase is in flight: its card is revealed in the strip when the answer is applied (a bought item
## moves to the left group, GarageFormat.sort_by_possession).
var _reveal_after_action: String = ""


func _ready() -> void:
	ClassicSkin.apply_window($Body/PartsWindow)
	$Body/PartsWindow/PartsInner.add_theme_stylebox_override("panel", ClassicSkin.inner_window())
	_top_bar.set_garage_button_mode(true)
	_top_bar.garage_pressed.connect(_on_top_bar_garage_pressed)
	_top_bar.shop_pressed.connect(_on_top_bar_shop_pressed)
	_top_bar.missions_pressed.connect(_on_top_bar_missions_pressed)
	_top_bar.friends_pressed.connect(_on_top_bar_friends_pressed)
	_top_bar.clan_pressed.connect(_on_top_bar_clan_pressed)
	_top_bar.settings_pressed.connect(_on_top_bar_settings_pressed)
	_top_bar.quit_pressed.connect(_on_top_bar_quit_pressed)
	# Garage in battle: before the first render, so the preview is never built.
	if in_battle:
		_apply_in_battle_mode()

	_category_tabs.category_changed.connect(_on_category_tabs_category_changed)
	_paint_search.text_changed.connect(_on_paint_search_text_changed)
	_item_strip.item_selected.connect(_on_item_strip_item_selected)
	_info_panel.buy_requested.connect(_on_info_panel_buy_requested)
	_info_panel.upgrade_requested.connect(_on_info_panel_upgrade_requested)
	_info_panel.equip_requested.connect(_on_info_panel_equip_requested)
	_info_panel.unequip_requested.connect(_on_info_panel_unequip_requested)
	_info_panel.buy_supply_requested.connect(_on_info_panel_buy_supply_requested)
	_retry_button.pressed.connect(_on_retry_button_pressed)
	# containers (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10)
	_install_container_flow()
	_info_panel.open_container_requested.connect(_on_info_panel_open_container_requested)
	_info_panel.shop_requested.connect(_on_info_panel_shop_requested)
	_item_strip.item_activated.connect(_on_item_strip_item_activated)
	# the information panel's clock: one tick a second (the in-battle re-mount countdown on Equip)
	_clock_tick = Timer.new()
	_clock_tick.name = "ClockTick"
	_clock_tick.wait_time = CLOCK_TICK_SECONDS
	_clock_tick.autostart = true
	add_child(_clock_tick)
	_clock_tick.timeout.connect(_on_clock_tick_timeout)
	# skins (docs/GARAGE_2017_2019_SPEC.md §5.2, §5.6): the skins window and the slot that opens it
	_devices_window = DEVICES_WINDOW_SCENE.instantiate() as GarageDevicesWindow
	add_child(_devices_window)
	_devices_window.mount_requested.connect(_on_devices_window_mount_requested)
	_devices_window.buy_requested.connect(_on_devices_window_buy_requested)
	_info_panel.skins_requested.connect(_on_info_panel_skins_requested)
	_info_panel.shot_effects_requested.connect(_on_info_panel_shot_effects_requested)
	# protection modules (owner request of 2026-10-25): the three slots, over the preview's lower-right corner
	_install_resistance_slots()
	# supplies rebuild: the purchase confirmation, above everything the garage draws
	_confirm_alert = CONFIRM_ALERT_SCENE.instantiate() as GarageConfirmAlert
	add_child(_confirm_alert)
	_confirm_alert.purchase_confirmed.connect(_on_confirm_alert_purchase_confirmed)
	_confirm_alert.purchase_cancelled.connect(_on_confirm_alert_purchase_cancelled)

	EventBus.garage_updated.connect(_on_event_bus_garage_updated)
	EventBus.garage_catalog_updated.connect(_on_event_bus_garage_catalog_updated)
	EventBus.profile_updated.connect(_on_event_bus_profile_updated)
	EventBus.locale_changed.connect(_on_event_bus_locale_changed)
	EventBus.auth_state_changed.connect(_on_event_bus_auth_state_changed)
	EventBus.round_state_updated.connect(_on_event_bus_round_state_updated)

	_is_initialized = true
	_load()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		if _is_initialized:
			_render_all()


## DECISIONS U4 (owner request of 2026-09-24): a wheel notch that no garage control used (over the
## window frames, the category tabs, the top bar) stops at the garage, so the garage's scrolling never
## reaches _unhandled_input behind it. The scrolling itself lives in the item strip, the information
## panel and the preview (docs/GARAGE_SPEC.md §3).
func _gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button == null:
		return
	match button.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
			accept_event()
		_:
			pass


## Unix time in seconds as the server sees it (local clock + measured offset), used for
## discount countdowns.
func now_unix() -> float:
	return Time.get_unix_time_from_system() + AppState.garage_server_time_offset


## Switches to [param category] (turret | hull | paint | supply | kit | special) and selects
## [param item_id] ("" = the category's default selection) as if the user had clicked them.
## Used by tools/ui_shot.gd (--category / --item) to capture the other garage views; a request
## that arrives before _ready() is applied by the first render.
func show_category(category: String, item_id: String = "") -> void:
	_category = category
	_selected_id = item_id
	if _is_initialized and not _is_loading:
		_render_all()


# --- Garage in battle (docs/GARAGE_SPEC.md "In-battle mode"; owner request of 2026-09-24: TankiVerse parity) -----------

## The in-battle layout (see [member in_battle]): the preview freed, the garage's own background and dim hidden, the root
## and the body letting clicks through to the battle's dim wherever no panel is (the reference's empty area left of the
## info panel, GarageModel.alignWindow :930-944 and GarageWindow.resize :304-338), and the top bar in the in-battle
## garage's mode. The wheel isolation of _gui_input (DECISIONS U4) moves to the battle's dim, which takes every event
## that falls through.
func _apply_in_battle_mode() -> void:
	# Normally gone already ([member in_battle] set before the garage entered the tree); set later, it goes here.
	if _tank_preview != null and is_instance_valid(_tank_preview):
		_tank_preview.queue_free()
	_tank_preview = null
	# No general chat over a battle, and the parts window takes the whole width the chat column leaves it in the
	# normal garage (the reference's in-battle garage is the parts window and the information panel, nothing left of them).
	_discard_chat_panel()
	($Body/PartsWindow as Control).anchor_left = 0.0
	($Background as CanvasItem).visible = false
	($Dim as CanvasItem).visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	($Body as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_bar.set_battle_mode(true)
	_top_bar.set_garage_button_mode(true)
	_top_bar.set_garage_overlay_mode(true)
	_top_bar.return_pressed.connect(_on_top_bar_return_pressed)


## The in-battle garage has no preview (`if (!isInBattle) tankPreview = new TankPreview(...)`, GarageWindow.as:83-92): it is
## taken out of the instance and freed before the garage enters the tree, so it never enters it and never builds its room.
func _discard_tank_preview() -> void:
	var preview: Node = get_node_or_null(^"%TankPreview")
	if preview == null:
		return
	preview.get_parent().remove_child(preview)
	preview.free()


## The garage's general chat (the lobby's ChatPanel, the left third of the stage, owner request of 2026-10-09 reversing the
## 2026-09-15 removal) is not part of the in-battle garage: taken out of the instance and freed, like the preview.
func _discard_chat_panel() -> void:
	var chat: Node = get_node_or_null(^"%ChatPanel")
	if chat == null:
		return
	chat.get_parent().remove_child(chat)
	chat.free()


## True while a buy / upgrade / equip / supply / container request is in flight: the battle screen does not close the
## garage then, so the answer that is on its way is not lost (garage.gd's own rule for leaving,
## _on_top_bar_garage_pressed). ASSUMPTION: the reference has no such wait (its garage requests are fire-and-forget).
## The first load does not count: it only reads, and the reference closes during its loader too.
func is_busy() -> bool:
	return _busy or (_containers != null and _containers.is_busy())


## True while one of the garage's own dialogs is up (its Settings, a placeholder, the container dialog, the purchase
## confirmation, the skins window).
func has_open_dialog() -> bool:
	return (is_instance_valid(_placeholder_dialog) and _placeholder_dialog.visible) \
		or (is_instance_valid(_settings_dialog) and _settings_dialog.visible) \
		or (_containers != null and _containers.is_open()) \
		or (_confirm_alert != null and _confirm_alert.is_open()) \
		or (_devices_window != null and _devices_window.is_open())


## The purchase confirmation (tools/ui_shot.gd, tools/garage_ui_check.gd, tools/garage_overlay_check.gd).
func confirm_alert() -> GarageConfirmAlert:
	return _confirm_alert


## The skins window (tools/ui_shot.gd, tools/garage_windows_check.gd, tools/garage_overlay_check.gd).
func devices_window() -> GarageDevicesWindow:
	return _devices_window


## The battle's `equipmentChange` (docs/BATTLE_SPEC.md §8): off locks Equip (GarageInfoPanel.set_equip_locked); a skin is not
## an equipment change (rule S7).
func set_equip_locked(locked: bool) -> void:
	_info_panel.set_equip_locked(locked)
	_equip_locked = locked
	_sync_resistance_slots_busy()


## Esc closes the in-battle garage — the reference's `onKey` keyCode 27 → `showQuitDialog(true)` →
## `closeGarageInBattle()` while the garage is open in a battle (PanelModel.as:417-422, :1644-1650). Only here: in the
## battle itself Esc still does nothing (the owner's decision of 2026-09-23). ASSUMPTION: while one of the garage's own
## dialogs is up, Esc is left to it and the garage stays.
func _unhandled_input(event: InputEvent) -> void:
	if not in_battle or not event.is_action_pressed(&"ui_cancel") or event.is_echo():
		return
	get_viewport().set_input_as_handled()
	if has_open_dialog():
		return
	return_to_battle_requested.emit()


func _on_top_bar_return_pressed() -> void:
	return_to_battle_requested.emit()


# --- Loading ---------------------------------------------------------------------------------

## Fetches the catalog (only when AppState has none yet) and then the player's garage state.
## Any failure keeps the overlay up with GARAGE_LOAD_FAILED and a Retry button.
func _load() -> void:
	if offline_preview:
		_loading_overlay.visible = false
		_render_all()
		return
	if _is_loading:
		return
	_is_loading = true
	_show_overlay(LOADING_KEY, false)

	var failure: Dictionary = {}
	# The battle screen may have fetched the catalog without keeping its container kinds (GARAGE_SPEC.md §10).
	if AppState.garage_catalog.is_empty() or AppState.garage_containers.is_empty() or AppState.garage_kits.is_empty():
		var catalog_result: Dictionary = await NetClient.fetch_garage_catalog()
		if not is_instance_valid(self) or not is_inside_tree():
			return
		if _is_ok(catalog_result):
			var catalog: Dictionary = _read_dictionary(catalog_result, "data")
			AppState.set_garage_containers(_read_array(catalog, "containers"))
			AppState.set_garage_kits(_read_array(catalog, "kits"))
			AppState.set_garage_catalog(_read_array(catalog, "items"), _read_string(catalog, "serverTimeUtc"))
		else:
			failure = catalog_result

	if failure.is_empty():
		var garage_result: Dictionary = await NetClient.fetch_garage()
		if not is_instance_valid(self) or not is_inside_tree():
			return
		if _is_ok(garage_result):
			AppState.set_garage(_read_dictionary(garage_result, "data"))
			# The re-mount countdowns are read from this answer once per visit, never from a later one.
			if in_battle and not _remount_seeded:
				_seed_remount_countdowns(_read_dictionary(garage_result, "data"))
		else:
			failure = garage_result

	# After an indeterminate failure of a purchase the crystals on screen are suspect as well: read the profile again too.
	if failure.is_empty() and _needs_resync:
		var profile_result: Dictionary = await NetClient.fetch_profile()
		if not is_instance_valid(self) or not is_inside_tree():
			return
		if _is_ok(profile_result):
			AppState.update_profile(_read_dictionary(profile_result, "data"))
			_needs_resync = false
		else:
			failure = profile_result

	_is_loading = false
	if failure.is_empty():
		_loading_overlay.visible = false
		_render_all()
		# containers: resend an unanswered opening or replay an unfinished reveal (GARAGE_SPEC.md §10).
		_containers.resume()
		return
	_report_load_failure(failure)
	_show_overlay(LOAD_FAILED_KEY, true)


## The RSC re-mount countdowns of an in-battle visit (G-22, owner decision r12): `remountDelay` of the first GET
## /api/garage/me this garage reads (`{turretSec, hullSec}`, the server's counters, K/client/UserSocket.kt:722) becomes one
## deadline per category — RSC seeds its timers when the garage object is created in a battle and only then
## (RSCD obfuscation/dylum/Tazywe.as:43-51 → alternativa/tanks/service/delaymountcategory/Mylafisu.as:34-47:
## `CountDownTimer.start(sec · 1000 + getTimer())`). Equips and purchases inside the visit seed nothing (the server
## restarts its counters, the client does not learn of it until the next visit); a round restart stops them
## ([method _on_event_bus_round_state_updated]). The round they belong to is the one running now.
func _seed_remount_countdowns(state: Dictionary) -> void:
	var delay: Dictionary = _read_dictionary(state, "remountDelay")
	var now_ms: int = Time.get_ticks_msec()
	var deadlines: Dictionary = {}
	for entry: Array in [[CATEGORY_TURRET, "turretSec"], [CATEGORY_HULL, "hullSec"]]:
		var seconds: Variant = delay.get(entry[1])
		if (seconds is int or seconds is float) and int(seconds) > 0:
			deadlines[entry[0]] = now_ms + int(seconds) * 1000
	_remount_round = int(AppState.round_state.get("round", 0))
	_remount_seeded = true
	_info_panel.set_remount_deadlines(deadlines)


## BATTLE_RESTART stops the re-mount countdowns (RSCD obfuscation/dylum/Tazywe.as:33-41 → Mylafisu.kutaneq, :65-76 →
## `CountDownTimer.stop`: nothing left): a newer round than the one they were seeded in.
func _on_event_bus_round_state_updated(state: Dictionary) -> void:
	if not in_battle or not _remount_seeded:
		return
	var round_number: int = int(state.get("round", 0))
	if round_number > _remount_round:
		_remount_round = round_number
		_info_panel.set_remount_deadlines({})


func _show_overlay(text_key: String, show_retry: bool) -> void:
	_loading_label.text = text_key
	_retry_button.visible = show_retry
	_loading_overlay.visible = true


## Server error codes go through EventBus.server_error (main.gd maps them to ERROR_<CODE>
## toasts); transport / parse failures get a generic toast.
func _report_load_failure(result: Dictionary) -> void:
	var code: String = _read_string(result, "error_code")
	if _is_transport_failure(code):
		EventBus.toast_requested.emit(tr("ERROR_GENERIC"))
	else:
		EventBus.server_error.emit(code, _read_string(result, "error_message"))


# --- Rendering -------------------------------------------------------------------------------

## Full refresh from AppState: tabs, strip, info panel and the 3D preview.
func _render_all() -> void:
	# While _load() is still fetching, the catalog may be empty and _resolve_selection() would
	# wipe a selection stored by show_category(); the load completion path renders itself.
	if not _is_initialized or _is_loading:
		return
	var items: Array = _items_of(_category)
	var state: Dictionary = AppState.garage
	_selected_id = _resolve_selection(items, state)
	var now: float = now_unix()
	_category_tabs.select_category(_category)
	_layout_paint_search()
	_item_strip.set_empty_text("GARAGE_PAINT_SEARCH_NONE" if _category == CATEGORY_PAINT and not _paint_query.is_empty() else "GARAGE_EMPTY_CATEGORY")
	_item_strip.set_items(items, state, _selected_id, now)
	_item_strip.set_enabled(not _busy)
	_render_info(state, now)
	_render_preview(state)
	# So does an open skins window: a skin bought or mounted, the crystals behind the prices.
	_devices_window.refresh(state, AppState.player)
	_devices_window.set_busy(_busy or _needs_resync)
	_render_resistance_slots(state)


## The search shows on the Paints tab only; the tabs then leave its width free and fit into the rest (icons only when narrow).
func _layout_paint_search() -> void:
	var shown: bool = _category == CATEGORY_PAINT
	_paint_search.visible = shown
	_category_tabs.set_reserved_width(_paint_search.offset_right - _paint_search.offset_left + PAINT_SEARCH_GAP if shown else 0.0)


## Every keystroke filters the Paints tab by name (English or Russian) or id; the selection moves to the first match when
## the selected paint no longer matches (_resolve_selection), so the tank tries that one on.
func _on_paint_search_text_changed(text: String) -> void:
	_paint_query = text.strip_edges().to_lower()
	_render_all()


## True when [param entry]'s id, English or Russian name contains [param query] (lower case).
static func _matches_query(entry: Dictionary, query: String) -> bool:
	if query.is_empty() or _read_string(entry, "id").to_lower().contains(query):
		return true
	var names: Dictionary = _read_dictionary(entry, "name")
	return _read_string(names, "en").to_lower().contains(query) or _read_string(names, "ru").to_lower().contains(query)


## Cheaper refresh after a click in the strip: the cards already exist, only the
## highlight, the info panel and the preview change.
func _render_selection() -> void:
	var state: Dictionary = AppState.garage
	_item_strip.select(_selected_id)
	_render_info(state, now_unix())
	_render_preview(state)


func _render_info(state: Dictionary, now: float) -> void:
	_info_panel.set_catalog(AppState.garage_catalog)
	var item: Dictionary = _find_item(_selected_id)
	if item.is_empty():
		_info_panel.show_empty()
	else:
		_info_panel.show_item(item, state, AppState.player, now)
	_info_panel.set_busy(_busy or _needs_resync)


## The tank in the hangar: the MOUNTED loadout, each part at the modification the player owns. Only a PAINT being looked at
## is tried on it (the original's "Fitting" button: ItemInfoPanel.as:982-996, ItemFitting.fit(), Item3DModel.as:48-69, which
## split the mounted and the previewed model for paints alone); a turret or hull being looked at is shown in the
## information panel and changes the tank only when it is mounted (GarageModel.as:676, :692). With
## [constant PREVIEW_SHOWS_SELECTED_PARTS] true the selected turret / hull replaces its own slot too (M0 for an item the
## player does not own), the screen's behaviour until 2026-10-15.
func _render_preview(state: Dictionary) -> void:
	var equipped: Dictionary = _read_dictionary(state, "equipped")
	var hull_id: String = _read_string(equipped, "hullId")
	var turret_id: String = _read_string(equipped, "turretId")
	var paint_id: String = _read_string(equipped, "paintId")

	var selected: Dictionary = _find_item(_selected_id)
	match _read_string(selected, "category"):
		CATEGORY_TURRET:
			if PREVIEW_SHOWS_SELECTED_PARTS:
				turret_id = _selected_id
		CATEGORY_HULL:
			if PREVIEW_SHOWS_SELECTED_PARTS:
				hull_id = _selected_id
		CATEGORY_PAINT:
			paint_id = _selected_id
		_:
			pass

	# owned_level() is -1 for an item the player does not own yet; that one is shown as M0, the
	# modification the Buy button would give them. The upper clamp is the same one TankModel.build()
	# applies, so the preview's mesh level can never differ from the level this screen reports.
	var hull_modification: int = TankModel.clamp_hull_level(GarageFormat.owned_level(state, hull_id)) # levels 0..30
	var turret_modification: int = clampi(GarageFormat.owned_level(state, turret_id), 0, TankModel.MAX_MODIFICATION)
	# The skins mounted on the two items shown (docs/GARAGE_2017_2019_SPEC.md §4.4 item 5, §5.6).
	var hull_skin: String = GarageFormat.mounted_id(state, "skins", hull_id)
	var turret_skin: String = GarageFormat.mounted_id(state, "skins", turret_id)
	var preview_key: String = "%s|%d|%s|%d|%s|%s|%s" % [hull_id, hull_modification, turret_id,
		turret_modification, paint_id, hull_skin, turret_skin]
	if preview_key == _preview_key:
		return
	_preview_key = preview_key
	# Garage in battle: there is no preview (freed by _apply_in_battle_mode).
	if _tank_preview == null or not is_instance_valid(_tank_preview):
		return
	var paint: Dictionary = _read_dictionary(_find_item(paint_id), "paint")
	_tank_preview.show_tank(hull_id, turret_id, paint_id, paint, hull_modification,
		turret_modification, hull_skin, turret_skin)


## Keeps the current selection when it is still listed; otherwise the equipped item of the
## category (turret / hull / paint), else the first item, else "" (empty category).
func _resolve_selection(items: Array, state: Dictionary) -> String:
	if _contains_item(items, _selected_id):
		return _selected_id
	var equipped_key: String = EQUIPPED_ID_KEYS.get(_category, "")
	if not equipped_key.is_empty():
		var equipped_id: String = _read_string(_read_dictionary(state, "equipped"), equipped_key)
		if _contains_item(items, equipped_id):
			return equipped_id
	if items.is_empty():
		return ""
	var first: Variant = items[0]
	if first is Dictionary:
		return _read_string(first, "id")
	return ""


func _set_busy(value: bool) -> void:
	_busy = value
	_info_panel.set_busy(value or _needs_resync)
	_item_strip.set_enabled(not value)
	_devices_window.set_busy(value or _needs_resync)
	_sync_resistance_slots_busy()


# --- Actions ---------------------------------------------------------------------------------

func _on_info_panel_buy_requested(item_id: String) -> void:
	# A kit is bought for a sum of several items' worth: the confirmation first, like a supply (docs/KITS_SPEC.md §6).
	if _read_string(_find_item(item_id), "category") == CATEGORY_KIT:
		_open_kit_confirmation(item_id)
		return
	_ask_before_purchase(item_id, PURCHASE_BUY)


## "Buy M{n}": the next modification, asked about first like every purchase (owner decision r12).
func _on_info_panel_upgrade_requested(item_id: String) -> void:
	_ask_before_purchase(item_id, PURCHASE_UPGRADE)


## Every purchase of a turret, hull or paint asks first (owner decision r12; `GarageModel.onBuyClick`,
## RSCD alternativa/tanks/model/garage/GarageModel.as:689-730): the BUY question for a new item, the UPGRADE one for the
## next modification (`showConfirmAlert`, :438-447), at the price of the Buy button ([method GarageInfoPanel.purchase_offer]),
## named and pictured as the modification bought (" M<n>" and the `IconGarageMod` indicator for a turret or hull, its
## classic_garage preview). A price the player cannot pay opens no question (`moneyService.dic`, :697) and the request goes
## out at once; the server answers not_enough_crystals (ASSUMPTION A-UI-7, lead ruling D8 — RSC opens its BuyCrystalsAlert
## there, RSCD alternativa/tanks/service/money/Hocok.as:26-29, :60-68). So does a purchase the Buy button would not offer
## (a rank lock; only a tool asks for one): the server is the gate. An item that is not the one shown is brought up first
## (RSC buys the selected item). Nothing while the garage is loading, busy or already asking.
func _ask_before_purchase(item_id: String, action: String) -> void:
	if item_id.is_empty() or _busy or _is_loading or _needs_resync or _confirm_alert.is_open():
		return
	var item: Dictionary = _find_item(item_id)
	if item.is_empty():
		return
	var category: String = _read_string(item, "category")
	if item_id != _selected_id:
		show_category(category, item_id)
	var offer: Dictionary = _info_panel.purchase_offer()
	var price: int = int(offer.get("price", 0))
	var expected: int = GarageFormat.owned_level(AppState.garage, item_id)
	if price > _player_crystals() or not bool(offer.get("allowed", false)):
		_send_purchase(item_id, action, expected)
		return
	var mod_index: int = int(offer.get("level", 0)) \
		if category == CATEGORY_TURRET or category == CATEGORY_RESISTANCE else -1
	# A hull buys a level (owner rebalance of 2026-11-05): "Level <n>" in the name, its one (M3) picture, no M indicator.
	var hull_level: int = int(offer.get("level", 0)) if category == CATEGORY_HULL else -1
	_pending_purchase = {"item_id": item_id, "action": action, "expected": expected}
	# The picture of what is bought: a hull's level band, a turret's M3 (one model for every modification), a module its own.
	var picture_level: int = mod_index
	if category == CATEGORY_HULL or category == CATEGORY_TURRET:
		picture_level = TankModel.art_level_of(category, hull_level if hull_level >= 0 else mod_index)
	var preview: Texture2D = _purchase_preview(item_id, picture_level)
	# The catalog's {locale: text} name, as for a supply: the alert names the item again after a language change.
	_confirm_alert.open(item_id, item.get("name", ""), 1, price, preview, mod_index,
		GarageConfirmAlert.QUESTION_UPGRADE_KEY if action == PURCHASE_UPGRADE else GarageConfirmAlert.QUESTION_BUY_KEY,
		hull_level)


## `POST /api/garage/buy`, or `POST /api/garage/upgrade` with the modification the panel showed when it was asked for
## ([param expected]): a request that arrives twice must not buy two modifications (§6.3).
func _send_purchase(item_id: String, action: String, expected: int) -> void:
	if not _begin_action(item_id):
		return
	var result: Dictionary = {}
	if action == PURCHASE_UPGRADE:
		result = await NetClient.garage_upgrade(item_id, expected)
		if not is_instance_valid(self) or not is_inside_tree():
			return
	else:
		_reveal_after_action = item_id
		result = await NetClient.garage_buy(item_id)
		if not is_instance_valid(self) or not is_inside_tree():
			return
	_finish_action(result)


## The picture of the modification bought: `itemService.getPreviewResource` of that modification (GarageModel.as:711-721),
## the classic_garage picture of a turret or hull at [param mod_index]; otherwise (a paint, a missing picture) the one the
## information panel shows.
func _purchase_preview(item_id: String, mod_index: int) -> Texture2D:
	# A protection module has its own picture for every modification, M4 included (no TankModel.art_level clamp).
	if mod_index >= 0 and ResistanceModules.is_module(_find_item(item_id)):
		var card: Texture2D = ResistanceModules.card_texture(item_id, mod_index)
		return card if card != null else _info_panel.preview_texture()
	if mod_index >= 0:
		var path: String = PURCHASE_PREVIEW_PATH % [item_id, TankModel.art_level(mod_index)]
		if ResourceLoader.exists(path):
			return load(path) as Texture2D
	return _info_panel.preview_texture()


func _player_crystals() -> int:
	var value: Variant = AppState.player.get("crystals", 0)
	return int(value) if value is int or value is float else 0


func _on_info_panel_equip_requested(item_id: String) -> void:
	if not _begin_action(item_id):
		return
	# A protection module goes into the leftmost free slot (the server picks it: `slot` left out).
	var result: Dictionary
	if ResistanceModules.is_module(_find_item(item_id)):
		result = await NetClient.garage_equip_resistance(item_id)
	else:
		result = await NetClient.garage_equip(item_id)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_finish_action(result)


## The info panel's Buy on a supply: the confirmation first (GarageModel.onBuyClick → showConfirmAlert, GarageModel.as:492-566;
## ignored while a request is in flight, the reference's `lockBuy`). The cost it names is the one the server will charge:
## the unit sale price × quantity (GarageFormat.supply_offer; ASSUMPTION: one rounding rule for the alert and the button).
func _on_info_panel_buy_supply_requested(item_id: String, quantity: int) -> void:
	if quantity <= 0 or _busy or _is_loading or _needs_resync or item_id.is_empty() or _confirm_alert.is_open():
		return
	var item: Dictionary = _find_item(item_id)
	var player_rank_id: String = _read_string(_read_dictionary(AppState.player, "rank"), "id")
	var crystals_value: Variant = AppState.player.get("crystals", 0)
	var crystals: int = int(crystals_value) if crystals_value is int or crystals_value is float else 0
	var offer: Dictionary = GarageFormat.supply_offer(item, player_rank_id, crystals, quantity, now_unix())
	var preview_path: String = GarageFormat.supply_image_path(item_id)
	var preview: Texture2D = load(preview_path) as Texture2D if not preview_path.is_empty() else null
	# The catalog's {locale: text} name, not a localised copy: the alert names the item again after a language change.
	_confirm_alert.open(item_id, item.get("name", ""), quantity, int(offer.get("total", 0)), preview)


## "Yes" (GarageModel.onBuyAlertConfirm, :589-606): the purchase goes out. NetClient.garage_buy_supply applies the answer
## to AppState itself (design C11), so only the busy state and a failure are handled here. A turret, hull or paint
## ([method _ask_before_purchase], its Buy button or a double-click) is bought or upgraded as it was asked about.
func _on_confirm_alert_purchase_confirmed(item_id: String, quantity: int) -> void:
	var pending: Dictionary = _pending_purchase
	_pending_purchase = {}
	# The question was about a kit (_open_kit_confirmation): "Yes" buys it at the price the player was shown.
	var kit: Dictionary = _find_item(item_id)
	if _read_string(kit, "category") == CATEGORY_KIT:
		_pending_skin_id = ""
		if not _begin_action(item_id):
			return
		var kit_result: Dictionary = await NetClient.garage_buy_kit(_read_string(kit, "kitId"), int(kit.get("price", 0)))
		if not is_instance_valid(self) or not is_inside_tree():
			return
		_finish_action(kit_result)
		return
	# The question was about a skin (_on_devices_window_buy_requested): "Yes" buys it.
	var is_skin: bool = not _pending_skin_id.is_empty() and item_id == _pending_skin_id
	_pending_skin_id = ""
	# The question was about a turret, hull or paint: "Yes" sends the purchase it named.
	if not is_skin and _read_string(pending, "item_id") == item_id:
		_send_purchase(item_id, _read_string(pending, "action"), int(pending.get("expected", -1)))
		return
	var is_supply: bool = not is_skin and _read_string(_find_item(item_id), "category") == CATEGORY_SUPPLY
	if not is_skin and not is_supply:
		return
	if not _begin_action(item_id):
		return
	var result: Dictionary = {}
	if is_skin:
		# The answer carries the new owned lists; a skin is bought, not mounted (§6.3).
		result = await NetClient.garage_buy_skin(item_id)
		if not is_instance_valid(self) or not is_inside_tree():
			return
		_finish_action(result)
		return
	_reveal_after_action = item_id
	result = await NetClient.garage_buy_supply(item_id, quantity)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_finish_action(result)


## "No": nothing was sent; a question about a skin or an item is forgotten.
func _on_confirm_alert_purchase_cancelled() -> void:
	_pending_skin_id = ""
	_pending_purchase = {}


## The purchase question of a kit: its name, the price now and its picture (the confirmation's 164 x 106 frame is the size of
## the kit pictures). Nothing while the garage is loading, busy or already asking.
func _open_kit_confirmation(item_id: String) -> void:
	if _busy or _is_loading or _needs_resync or item_id.is_empty() or _confirm_alert.is_open() or offline_preview:
		return
	var kit: Dictionary = _find_item(item_id)
	if kit.is_empty():
		return
	var picture_path: String = GarageFormat.kit_image_path(kit)
	var picture: Texture2D = load(picture_path) as Texture2D if not picture_path.is_empty() else null
	_confirm_alert.open(item_id, kit.get("name", ""), 1, int(kit.get("price", 0)), picture)


# --- Skins (docs/GARAGE_2017_2019_SPEC.md §4, §5.2, §5.6, §5.8) --------------------------------------------------------

## Slot 0 of the information panel's "Skins" block (`onDeviceButtonClick` → `new ItemSkinsWindow(item)`,
## ORIG alternativa/tanks/gui/device/ItemInfoDevicesPanel.as:206-216).
func _on_info_panel_skins_requested(item_id: String) -> void:
	_open_skins_window(item_id)


func _on_info_panel_shot_effects_requested(item_id: String) -> void:
	if _is_loading or item_id.is_empty() or has_open_dialog():
		return
	var item: Dictionary = _find_item(item_id)
	if GarageFormat.owned_level(AppState.garage, item_id) < 0 or ShotEffects.profiles(item_id).size() <= 1:
		return
	_devices_window.open_shot_effects(item, AppState.garage, AppState.player)
	_devices_window.set_busy(_busy or _needs_resync)


## Opens the skins window for an owned turret or hull the catalog lists skins for. Nothing while the garage is loading
## or another of its dialogs is up. "The window is reached from an owned item's panel only" (§4.3).
func _open_skins_window(item_id: String) -> void:
	if _is_loading or item_id.is_empty() or has_open_dialog():
		return
	var item: Dictionary = _find_item(item_id)
	var category: String = _read_string(item, "category")
	if (category != CATEGORY_TURRET and category != CATEGORY_HULL) or GarageFormat.owned_level(AppState.garage, item_id) < 0 \
			or GarageFormat.skins_of(item).is_empty():
		return
	_devices_window.open_skins(item, AppState.garage, AppState.player)
	_devices_window.set_busy(_busy or _needs_resync)


## A row's "Equip": `POST /api/garage/skins/mount` with the skin, or with null for the "Standard settings" row
## ([param skin_id] ""), which takes the skin off (§5.6, §6.3; `MountSkin.mount`,
## ORIG alternativa/tanks/gui/skins/SkinDescription.as:118-122). NetClient applies the answer to AppState; the re-render
## turns the row into "Equipped" and puts the skin on the tank of the preview. Allowed in a battle whatever its
## `equipmentChange` says (§4.5, rule S7: [method set_equip_locked] does not reach the skins).
func _on_devices_window_mount_requested(item_id: String, entry_id: String) -> void:
	if not _begin_action(item_id):
		return
	var result: Dictionary
	if _devices_window.is_shot_effects():
		result = await NetClient.garage_mount_shot_effect(item_id, entry_id)
	else:
		result = await NetClient.garage_mount_skin(item_id, entry_id)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_finish_action(result)


## A row's "Buy": the purchase confirmation first (§5.8) — the original's `DeviceConfirmAlert`, the 85 × 85 slot frame
## behind the icon — naming the skin and the catalog's price, which is what the server charges (§6.3; skins are not
## discounted). ASSUMPTION A-UI-7: a price the player cannot afford is still asked about and the server answers
## `not_enough_crystals`, the rule of the information panel's Buy button.
func _on_devices_window_buy_requested(item_id: String, skin_id: String) -> void:
	if _busy or _is_loading or _needs_resync or skin_id.is_empty() or _confirm_alert.is_open():
		return
	var skin: Dictionary = GarageFormat.find_skin(_find_item(item_id), skin_id)
	var price: Variant = skin.get("price")
	if skin.is_empty() or not (price is int or price is float):
		return
	_pending_skin_id = skin_id
	var symbol: String = GarageFormat.skin_icon_symbol(skin)
	# The catalog's {locale: text} name, as for a supply: the alert names the skin again after a language change.
	_confirm_alert.open_device(skin_id, skin.get("name", ""), int(price),
		ClassicSkin.texture(symbol) if not symbol.is_empty() else null)


# --- Protection modules (owner request of 2026-10-25, the 2018 garage; ResistanceModules) -------------------------------

## The three slots, made here and put in the body over the preview's lower-right corner: left of the information panel,
## above the parts window, grown up and to the left from that corner to their own size. In the in-battle garage the place
## is the dimmed battle; the slots take their clicks there too.
func _install_resistance_slots() -> void:
	_resistance_slots = GarageResistanceSlots.new()
	_resistance_slots.name = "ResistanceSlots"
	_resistance_slots.visible = false
	var body: Control = $Body as Control
	body.add_child(_resistance_slots)
	var info: Control = _info_panel as Control
	var parts: Control = $Body/PartsWindow as Control
	_resistance_slots.anchor_left = 1.0
	_resistance_slots.anchor_right = 1.0
	_resistance_slots.anchor_top = 1.0
	_resistance_slots.anchor_bottom = 1.0
	_resistance_slots.offset_right = info.offset_left - RESISTANCE_SLOTS_MARGIN
	_resistance_slots.offset_left = _resistance_slots.offset_right
	_resistance_slots.offset_bottom = parts.offset_top - RESISTANCE_SLOTS_MARGIN
	_resistance_slots.offset_top = _resistance_slots.offset_bottom
	_resistance_slots.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_resistance_slots.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_resistance_slots.slot_pressed.connect(_on_resistance_slots_slot_pressed)


## Shown on the Protection tab only, drawn from the GarageState of this render.
func _render_resistance_slots(state: Dictionary) -> void:
	_resistance_slots.visible = _category == CATEGORY_RESISTANCE
	if _resistance_slots.visible:
		_resistance_slots.refresh(state, AppState.garage_catalog, TranslationServer.get_locale())
	_sync_resistance_slots_busy()


func _sync_resistance_slots_busy() -> void:
	if _resistance_slots != null:
		_resistance_slots.set_busy(_busy or _needs_resync or _equip_locked)


## The protection slots (tools).
func resistance_slots() -> GarageResistanceSlots:
	return _resistance_slots


## A click on slot [param slot] (the 2018 wiki's rules): with an owned module selected that is not the one in the slot, the
## module goes there (`POST /api/garage/resistances/equip` with the slot; the server refuses a module that sits in another
## slot with `resistance_already_equipped`); otherwise an occupied slot is emptied (no module selected, the same module, or
## one the player does not own). An empty slot with nothing to put in it does nothing.
func _on_resistance_slots_slot_pressed(slot: int) -> void:
	if _busy or _is_loading or _needs_resync or has_open_dialog():
		return
	var occupant: String = ResistanceModules.slots(AppState.garage)[slot]
	var selected: Dictionary = _find_item(_selected_id)
	var can_place: bool = ResistanceModules.is_module(selected) and GarageFormat.owned_level(AppState.garage, _selected_id) >= 0
	if can_place and _selected_id != occupant:
		_send_resistance_equip(_selected_id, slot)
	elif not occupant.is_empty():
		_send_resistance_unequip(slot)


## The information panel's Unequip of a module that sits in a slot: that slot is emptied.
func _on_info_panel_unequip_requested(item_id: String) -> void:
	var slot: int = ResistanceModules.slot_of(AppState.garage, item_id)
	if slot >= 0:
		_send_resistance_unequip(slot)


func _send_resistance_equip(item_id: String, slot: int) -> void:
	if not _begin_action(item_id):
		return
	var result: Dictionary = await NetClient.garage_equip_resistance(item_id, slot)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_finish_action(result)


func _send_resistance_unequip(slot: int) -> void:
	if not _begin_action("slot_%d" % slot):
		return
	var result: Dictionary = await NetClient.garage_unequip_resistance(slot)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_finish_action(result)


# --- The clock and the quiet re-read ------------------------------------------------------------------------------------


## Once a second: the information panel's clock is drawn again from the server-corrected clock — the in-battle re-mount
## countdown on Equip ([method GarageInfoPanel.update_clock]).
func _on_clock_tick_timeout() -> void:
	if not _is_initialized or _is_loading:
		return
	_info_panel.update_clock(now_unix())


## Reads the garage state again without the loading overlay: after a refusal that says the state on screen is stale
## ([constant STALE_UPGRADE_CODES]). A failure is silent — the screen keeps what it has, and every later garage answer
## carries the whole state anyway. An answer that a newer garage state overtook (a purchase answered meanwhile) is
## dropped: it may be the older of the two.
func _reread_garage() -> void:
	if offline_preview or _is_loading or _is_rereading:
		return
	_is_rereading = true
	var revision: int = _garage_revision
	var result: Dictionary = await NetClient.fetch_garage()
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_is_rereading = false
	if _is_ok(result) and not _is_loading and not _busy and revision == _garage_revision:
		AppState.set_garage(_read_dictionary(result, "data"))


## A double-click on a card. A turret, hull or paint follows RSC's `onGarageItemDoubleClick`
## (RSCD alternativa/tanks/gui/GarageWindow.as:261-275): Equip when the Equip button is enabled, else Buy when the Buy
## button is enabled — "Buy" or "Buy M{n}", which asks first ([method _ask_before_purchase]). A supply or a kit asks
## what its Buy button asks. The strip has selected the card already (GarageItemStrip.item_activated follows
## item_selected), so the information panel shows this item and its own button matrix answers what is enabled: exactly
## what its buttons would do now.
func _on_item_strip_item_activated(item_id: String) -> void:
	if _busy or _is_loading or _needs_resync or item_id != _selected_id or has_open_dialog():
		return
	var item: Dictionary = _find_item(item_id)
	var category: String = _read_string(item, "category")
	if category == CATEGORY_TURRET or category == CATEGORY_HULL or category == CATEGORY_PAINT or category == CATEGORY_RESISTANCE:
		var equip_face: Dictionary = _info_panel.equip_button_state()
		# A module already in a slot: its button is Unequip, which a double-click does not press (a double-click equips); it
		# goes on to the next modification like an equipped turret.
		var in_slot: bool = category == CATEGORY_RESISTANCE and ResistanceModules.slot_of(AppState.garage, item_id) >= 0
		if not in_slot and bool(equip_face.get("visible", false)) and not bool(equip_face.get("disabled", true)):
			# What its Equip button does, the in-battle lock included (GarageInfoPanel.set_equip_locked).
			_info_panel.press_equip()
			return
		var item_offer: Dictionary = _info_panel.purchase_offer()
		if not bool(item_offer.get("allowed", false)):
			return
		match int(item_offer.get("action", GarageInfoPanel.BuyAction.NONE)):
			GarageInfoPanel.BuyAction.BUY:
				_ask_before_purchase(item_id, PURCHASE_BUY)
			GarageInfoPanel.BuyAction.UPGRADE:
				_ask_before_purchase(item_id, PURCHASE_UPGRADE)
			_:
				pass
		return
	elif category == CATEGORY_KIT:
		# A double-click on a kit asks the same question its Buy button does.
		if bool(_info_panel.purchase_offer().get("allowed", false)):
			_open_kit_confirmation(item_id)
		return
	elif category != CATEGORY_SUPPLY:
		return
	var offer: Dictionary = _info_panel.purchase_offer()
	if bool(offer.get("allowed", false)) and int(offer.get("action", GarageInfoPanel.BuyAction.NONE)) == GarageInfoPanel.BuyAction.BUY_SUPPLY:
		_on_info_panel_buy_supply_requested(item_id, int(offer.get("quantity", 1)))


## Rejects double clicks, preview mode and empty ids; otherwise enters the busy state.
func _begin_action(item_id: String) -> bool:
	if _busy or _is_loading or _needs_resync or offline_preview or item_id.is_empty():
		return false
	_set_busy(true)
	return true


## Leaves the busy state and surfaces an error. A success was already applied to AppState by NetClient (garage_buy / garage_upgrade /
## garage_equip / garage_buy_supply; the garage_updated signal re-rendered). After an INDETERMINATE failure — no answer, a timeout,
## an answer that could not be read — the server may have committed the request: Buy / Upgrade / Equip stay locked
## ([member _needs_resync]) while _load() reads the garage and the profile again, instead of coming back on stale state
## (a retried upgrade would otherwise be charged twice).
func _finish_action(result: Dictionary) -> void:
	var failed: bool = not _is_ok(result)
	if failed and _is_transport_failure(_read_string(result, "error_code")):
		_needs_resync = true
	_set_busy(false)
	var reveal_id: String = _reveal_after_action
	_reveal_after_action = ""
	if failed:
		_report_action_failure(result)
	if _needs_resync:
		_load()
		return
	_render_all()
	# A purchase moved its card into the left group (GarageFormat.sort_by_possession): the strip shows it, the way the
	# original selects and scrolls to what it just put in the depot (GarageListController.addItemToDepot :598-602).
	if not failed and not reveal_id.is_empty() and reveal_id == _selected_id:
		_item_strip.scroll_to(reveal_id)
	# A refusal that says the state on screen is stale (another session bought the modification, a kit left the offers):
	# the garage is read again, so the screen shows what the server has.
	if failed and STALE_UPGRADE_CODES.has(_read_string(result, "error_code")):
		_reread_garage()


func _report_action_failure(result: Dictionary) -> void:
	var code: String = _read_string(result, "error_code")
	if _is_transport_failure(code):
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))
	else:
		EventBus.server_error.emit(code, _read_string(result, "error_message"))


## "network" / "bad_response" (NetClient transport or parse failure) or no code at all.
func _is_transport_failure(code: String) -> bool:
	return code.is_empty() or code == NetClient.ERROR_CODE_NETWORK or code == NetClient.ERROR_CODE_BAD_RESPONSE


# --- Child signal handlers -------------------------------------------------------------------

func _on_category_tabs_category_changed(category: String) -> void:
	if category == _category:
		return
	_category = category
	# Selection is per category: let _resolve_selection() pick the default for the new one.
	_selected_id = ""
	_render_all()


func _on_item_strip_item_selected(item_id: String) -> void:
	if item_id == _selected_id:
		return
	if _find_item(item_id).is_empty():
		push_warning("Garage: strip selected unknown item '%s'." % item_id)
		return
	_selected_id = item_id
	_render_selection()


func _on_retry_button_pressed() -> void:
	_load()


# --- Containers (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10) ---------

func _install_container_flow() -> void:
	_containers = CONTAINER_FLOW_SCENE.instantiate() as ContainerFlow
	_containers.offline_preview = offline_preview
	add_child(_containers)
	_containers.busy_changed.connect(_on_containers_busy_changed)


## The info panel's "Open" (ItemInfoPanel.as:1555-1570 → GarageModel.openContainerWindow).
func _on_info_panel_open_container_requested(item_id: String) -> void:
	if _busy or _is_loading:
		return
	_containers.open_window(item_id)


## A container's "Buy" opens the shop (GarageWindow.as:557-560), the same place as the top bar's SHOP.
func _on_info_panel_shop_requested() -> void:
	_on_top_bar_shop_pressed()


## An opening in flight locks the garage exactly like a buy (leaving included).
func _on_containers_busy_changed(is_busy: bool) -> void:
	_set_busy(is_busy)


## The container dialog (tools/ui_shot.gd, tools/containers_check.gd).
func container_flow() -> ContainerFlow:
	return _containers


# --- EventBus handlers -----------------------------------------------------------------------

func _on_event_bus_garage_updated(_state: Dictionary) -> void:
	_garage_revision += 1
	if _is_loading:
		return
	_render_all()


func _on_event_bus_garage_catalog_updated(_items: Array) -> void:
	# Paint colours may have changed with the catalog: force the next preview rebuild.
	_preview_key = ""
	if _is_loading:
		return
	_render_all()


func _on_event_bus_profile_updated(_profile: Dictionary) -> void:
	if _is_loading:
		return
	# Crystals / rank changed: prices and rank locks in the info panel and the strip follow.
	_render_all()


func _on_event_bus_locale_changed(_locale: String) -> void:
	_render_all()


func _on_event_bus_auth_state_changed(is_authenticated: bool) -> void:
	if is_authenticated:
		return
	# SceneRouter already navigates to the auth screen; just make sure no modal dialog
	# stays visible on top of it while this screen is being freed.
	_close_dialogs()


# --- TopBar handlers -------------------------------------------------------------------------

func _on_top_bar_garage_pressed() -> void:
	# In the garage the GARAGE button reads TOP_LOBBY and leads back. While a buy / upgrade /
	# equip request is in flight the screen must stay alive: leaving would free this node
	# before _finish_action() leaves the busy state and reports a failure (NetClient applies
	# a success to AppState itself).
	if _is_leaving or _busy:
		return
	# Garage in battle: BATTLES asks the battle screen to leave the battle (PanelModel.as:1500-1510); nothing routes here.
	if in_battle:
		leave_battle_requested.emit()
		return
	_is_leaving = true
	SceneRouter.go_to_lobby()


func _on_top_bar_shop_pressed() -> void:
	preload("res://scenes/lobby/dialogs/shop_dialog.gd").show_for(self)


func _on_top_bar_missions_pressed() -> void:
	_placeholder_dialog.open(tr("TOP_MISSIONS"))


func _on_top_bar_friends_pressed() -> void:
	_placeholder_dialog.open(tr("TOP_FRIENDS"))


func _on_top_bar_clan_pressed() -> void:
	_placeholder_dialog.open(tr("TOP_CLAN"))


func _on_top_bar_settings_pressed() -> void:
	if _settings_dialog == null or not is_instance_valid(_settings_dialog):
		_settings_dialog = SETTINGS_DIALOG_SCENE.instantiate() as SettingsDialog
		_settings_dialog.name = "SettingsDialog"
		add_child(_settings_dialog)
	# The garage screen has the screen's own backdrop behind it; the in-battle garage is over a running battle, and
	# there the game stays visible, blurred (the owner's rule of 2026-10-13, docs/UI_SPEC.md "SettingsDialog").
	_settings_dialog.backdrop = SettingsDialog.Backdrop.BLURRED_GAME if in_battle else SettingsDialog.Backdrop.OWN_BACKGROUND
	_settings_dialog.open()


func _on_top_bar_quit_pressed() -> void:
	if _is_quitting:
		return
	_is_quitting = true
	NetClient.disconnect_realtime()
	get_tree().quit()


func _close_dialogs() -> void:
	if is_instance_valid(_placeholder_dialog) and _placeholder_dialog.visible:
		_placeholder_dialog.hide()
	if is_instance_valid(_settings_dialog) and _settings_dialog.visible:
		_settings_dialog.close()
	# containers: the overlay / reveal too; a reveal cut short stays pending and is replayed on the next garage load
	# (docs/GARAGE_SPEC.md §10.4).
	if is_instance_valid(_containers) and _containers.is_open():
		_containers.close_dialog()
	# supplies rebuild: an unanswered purchase question is simply dropped (nothing was sent).
	if is_instance_valid(_confirm_alert) and _confirm_alert.is_open():
		_confirm_alert.close()
	if is_instance_valid(_devices_window) and _devices_window.is_open():
		_devices_window.close()
	_pending_skin_id = ""
	_pending_purchase = {}


# --- Catalog lookups -------------------------------------------------------------------------

## Catalog entries of one category. "kit" yields the kits on offer to the player (GarageFormat.kit_views, in the server's
## order: rank, then price); "special" the container kinds (category "special",
## docs/GARAGE_SPEC.md §10), in catalog order. Turrets, hulls, paints and supplies come in the original garage's order
## (GarageFormat.sort_by_possession, GarageList.as:705 / PartsList.as:242): what the player has first, then what the rank
## allows, then the rank-locked ones by rank, catalog order inside each — re-sorted on every render, so a purchase moves its
## card to the left at once and the strip reveals it (owner request of 2026-10-15; the original's addItemToDepot,
## GarageListController.as:586-603). The HUD keeps catalog order.
##
## An item the catalog marks `purchasable: false` (only ever granted, never sold) is listed only once the player owns it
## — it can then be equipped like any other — and never offered for sale (GarageInfoPanel).
func _items_of(category: String) -> Array:
	if category == CATEGORY_KIT:
		return GarageFormat.kit_views(AppState.garage_kits, AppState.garage_catalog, AppState.garage)
	var items: Array = []
	# The paints only a container gives (owner request of 2026-10-06), once owned, lead the Paints tab: with the ~610 folder
	# paints a player's few would otherwise sit behind every paint of the shop. Catalog order inside each group.
	var granted: Array = []
	for entry: Variant in AppState.garage_catalog + AppState.garage_containers:
		if entry is Dictionary and _read_string(entry, "category") == category:
			if category == CATEGORY_PAINT and not _matches_query(entry, _paint_query):
				continue
			if not GarageFormat.is_purchasable(entry):
				if GarageFormat.owned_level(AppState.garage, _read_string(entry, "id")) < 0:
					continue
				if category == CATEGORY_PAINT:
					granted.append(entry)
					continue
			items.append(entry)
	if category == CATEGORY_SUPPLY or category == CATEGORY_TURRET or category == CATEGORY_HULL or category == CATEGORY_PAINT \
			or category == CATEGORY_RESISTANCE:
		var player_rank_id: String = _read_string(_read_dictionary(AppState.player, "rank"), "id")
		# `granted` (the container-only paints the player owns) first, as the owner asked on 2026-10-06: the sort is stable
		# on that order inside each group.
		return GarageFormat.sort_by_possession(granted + items, AppState.garage, player_rank_id)
	return granted + items if not granted.is_empty() else items


## The catalog entry with [param item_id], or {} when unknown / empty id.
func _find_item(item_id: String) -> Dictionary:
	if item_id.is_empty():
		return {}
	# A kit view (docs/KITS_SPEC.md): its id has a prefix no catalog item or container carries.
	if item_id.begins_with(GarageFormat.KIT_ID_PREFIX):
		for view: Variant in GarageFormat.kit_views(AppState.garage_kits, AppState.garage_catalog, AppState.garage):
			if view is Dictionary and _read_string(view, "id") == item_id:
				return view
		return {}
	for entry: Variant in AppState.garage_catalog + AppState.garage_containers:
		if entry is Dictionary and _read_string(entry, "id") == item_id:
			return entry
	return {}


static func _contains_item(items: Array, item_id: String) -> bool:
	if item_id.is_empty():
		return false
	for entry: Variant in items:
		if entry is Dictionary and _read_string(entry, "id") == item_id:
			return true
	return false


# --- Defensive readers -----------------------------------------------------------------------

static func _is_ok(result: Dictionary) -> bool:
	var value: Variant = result.get("ok", false)
	return value is bool and value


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


static func _read_string(source: Dictionary, key: String) -> String:
	var value: Variant = source.get(key)
	if value is String:
		return value
	if value is StringName:
		return String(value)
	return ""
