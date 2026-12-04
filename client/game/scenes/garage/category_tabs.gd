class_name GarageCategoryTabs
extends PanelContainer
## Garage category tab bar (docs/GARAGE_SPEC.md §3 "CategoryTabs").
##
## Seven toggle buttons (Turrets, Hulls, Paints, Protection, Supplies, Kits, Special) share one ButtonGroup
## created here, so exactly one tab is pressed at any time and the pressed one cannot be
## unpressed by clicking it again.
##
## [signal category_changed] fires only for user clicks; [method select_category] moves the
## pressed tab silently so the garage shell can re-sync the bar on every render without
## causing a feedback loop. Button texts are translation keys in the scene (auto-translated).
## Protection (owner request of 2026-10-25, the 2018 garage): the modules tab sits after Paints, where the 2018 garage had it.

signal category_changed(category: String)

const CATEGORY_TURRET: String = "turret"
const CATEGORY_HULL: String = "hull"
const CATEGORY_PAINT: String = "paint"
const CATEGORY_RESISTANCE: String = "resistance"
const CATEGORY_SUPPLY: String = "supply"
const CATEGORY_KIT: String = "kit"
const CATEGORY_SPECIAL: String = "special"
const DEFAULT_CATEGORY: String = CATEGORY_TURRET

@onready var _turrets_tab: Button = %TurretsTab
@onready var _hulls_tab: Button = %HullsTab
@onready var _paints_tab: Button = %PaintsTab
@onready var _resistance_tab: Button = %ResistanceTab
@onready var _supplies_tab: Button = %SuppliesTab
@onready var _kits_tab: Button = %KitsTab
@onready var _special_tab: Button = %SpecialTab

## Radio behaviour for the seven tabs; assigned to every button in _ready().
var _group: ButtonGroup = ButtonGroup.new()
## Category id -> its tab button, filled in _ready() (scene order).
var _tabs: Dictionary[String, Button] = {}
## Category whose tab is currently pressed.
var _current_category: String = DEFAULT_CATEGORY
## True while select_category() flips button_pressed; suppresses the toggled handlers.
var _is_syncing: bool = false
var _label_keys: Dictionary[String, String] = {}
## Pixels at the right end of the row the tabs leave free (the Paints tab's search sits there, garage.gd).
var _reserved_width: float = 0.0


## Leaves [param width] pixels free at the right end of the row and fits the tabs into the rest.
func set_reserved_width(width: float) -> void:
	if is_equal_approx(width, _reserved_width):
		return
	_reserved_width = width
	_layout_tabs()


func _ready() -> void:
	_group.allow_unpress = false
	_tabs[CATEGORY_TURRET] = _turrets_tab
	_tabs[CATEGORY_HULL] = _hulls_tab
	_tabs[CATEGORY_PAINT] = _paints_tab
	if ResistanceModules.ENABLED:
		_tabs[CATEGORY_RESISTANCE] = _resistance_tab
	else:
		_resistance_tab.visible = false
	_tabs[CATEGORY_SUPPLY] = _supplies_tab
	_tabs[CATEGORY_KIT] = _kits_tab
	_tabs[CATEGORY_SPECIAL] = _special_tab
	for category: String in _tabs:
		var tab: Button = _tabs[category]
		_label_keys[category] = tab.text
		tab.toggle_mode = true
		tab.button_group = _group
		# SWF bitmaps carry their own colour, at their native 20×20 size.
		tab.expand_icon = false
		tab.add_theme_color_override("icon_pressed_color", Color.WHITE)
		tab.add_theme_color_override("icon_hover_pressed_color", Color.WHITE)
		tab.toggled.connect(_on_tab_toggled.bind(category))
	# The scene presses TurretsTab; make the code state agree with it without emitting.
	select_category(_current_category)
	resized.connect(_layout_tabs)
	_layout_tabs()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_layout_tabs()


func _layout_tabs() -> void:
	# CategoryButtonsList.selectLod: equal-width buttons, five-pixel gaps, then
	# text-only or icon-only when the original icon+caption no longer fits.
	if _tabs.is_empty():
		return
	var text_width: float = 0
	for category: String in _tabs:
		var tab: Button = _tabs[category]
		text_width = maxf(text_width, tab.get_theme_font("font").get_string_size(tr(_label_keys[category]), HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 12)
	var available: float = floorf((size.x - _reserved_width - (_tabs.size() - 1) * 5) / _tabs.size())
	var icon_text_width: float = text_width + 21
	var button_width: float = available
	if available >= icon_text_width:
		button_width = minf(available, icon_text_width + 7)
	elif available >= text_width:
		button_width = minf(available, text_width + 14)
	else:
		button_width = 30
	for category: String in _tabs:
		var tab: Button = _tabs[category]
		tab.text = tr(_label_keys[category]) if available >= text_width else ""
		tab.custom_minimum_size = Vector2(button_width, 33)
		tab.icon = ClassicSkin.texture("alternativa.tanks.gui.category.ItemCategoryButton_%sIconClass" % {"turret": "weapon", "hull": "armor", "paint": "color", "resistance": "resistance", "supply": "inventory", "kit": "kit", "special": "special"}[category]) if available >= icon_text_width or available < text_width else null


## Presses the tab of [param category] ("turret" | "hull" | "paint" | "resistance" | "supply" | "kit" |
## "special") without emitting [signal category_changed]. Unknown ids are ignored with a warning.
func select_category(category: String) -> void:
	var tab: Button = _tabs.get(category, null)
	if tab == null:
		push_warning("GarageCategoryTabs: unknown category '%s' ignored." % category)
		return
	_current_category = category
	if tab.button_pressed:
		return
	_is_syncing = true
	# The ButtonGroup unpresses the previous tab; both toggled signals are suppressed.
	tab.button_pressed = true
	_is_syncing = false


## Category whose tab is pressed right now.
func selected_category() -> String:
	return _current_category


func _on_tab_toggled(toggled_on: bool, category: String) -> void:
	if _is_syncing or not toggled_on:
		return
	if category == _current_category:
		return
	_current_category = category
	category_changed.emit(category)
