extends Window
## The shop, in the original client's own look again (the owner's request of 2026-10-15, "bring back the legacy shop UI,
## but a corrected version like Shop-1.webp"; the flat shop in the settings screen's look of the same morning is archived
## under .work/settings_cod_and_flat_shop_backup_2026-10-15). A borderless transparent Window of the classic stone
## frame with its SHOP caption tab (ClassicSkin.apply_window), laid out as the picture lays it out:
##
##   * the header: the crystals picture and the shop's standing text, in an inner window;
##   * a row of category buttons (the catalog's categories: crystals, stars, battle pass, containers, premium);
##   * the list, on the green inner window: a SECTION is a title and a line of explanation, then the offers - the
##     "Special offer" banners (a crystals pack that also gives Premium days) and the cards, three to a row
##     (ShopOfferView, drawn from the original shop's own textures);
##   * the footer: the standing line about payments that did not arrive and the Report button.
##
## What the picture has and this game has no use for is left out: the country selector (the catalog has one price per
## offer) and the PayPal mark. Purchases are not wired (SHOP_PURCHASES_UNAVAILABLE): a click on an offer says so in the
## footer. The CLOSE button, Esc and the close request free the window; it stays modal.
##
## API (lobby.gd, garage.gd, battle.gd and tools/ui_shot.gd): show_for(parent), open_full_screen(), populate(catalog),
## load_catalog() - unchanged since the first shop.

## The window as the picture is: 905 x 673 with its 25 px caption tab above the 648 px body. A smaller host shrinks it
## (the list takes the difference).
const DESIGN_SIZE: Vector2i = Vector2i(905, 673)
const MIN_SIZE: Vector2i = Vector2i(640, 440)
const HOST_MARGIN: int = 8
const CAPTION_HEIGHT: int = 25
## Places inside the body (the picture's y minus the 25 px of the caption).
const MARGIN: float = 12.0
const HEADER_HEIGHT: float = 82.0
const HEADER_PICTURE_ORIGIN: Vector2 = Vector2(22.0, 11.0)
const HEADER_TEXT_LEFT: float = 126.0
const TAB_TOP: float = 101.0
const TAB_SIZE: Vector2 = Vector2(117.0, 27.0)
const TAB_GAP: float = 11.0
const LIST_TOP: float = 133.0
const FOOTER_HEIGHT: float = 51.0
const REPORT_SIZE: Vector2 = Vector2(95.0, 28.0)
## The list: the room kept round the scroll area, the offers' left margin, the gap between a section's rows.
const LIST_INSET: float = 6.0
const LIST_CONTENT_LEFT: float = 4.0
const SECTION_GAP: int = 22
const OFFER_GAP: int = 8
const GRID_COLUMNS: int = 3
const SECTION_TITLE_SIZE: int = 20
const SECTION_TEXT_COLOR: Color = Color(0.86, 0.92, 0.86, 1.0)
const FOOTER_TEXT_COLOR: Color = Color(0.85, 0.85, 0.85, 1.0)
const FOOTER_ALERT_COLOR: Color = Color(0.984, 0.749, 0.141, 1.0)
const EMBOLDEN: float = 0.5
## The banner skins a category's special offers take, by their place among them.
const BANNER_SKIN_ORDER: PackedStringArray = ["blue", "yellow", "red", "green"]
## The "Promo code" section (owner request of 2026-10-15): one more tab after the catalog's categories, not a catalog
## category (the server's catalog lists only what is for sale). Its tab text is SHOP_PROMO, like the others.
const PROMO_CATEGORY: String = "promo"
const PROMO_FIELD_WIDTH: float = 340.0
const PROMO_MAX_LENGTH: int = 64
const PROMO_OK_COLOR: Color = Color(0.55, 0.92, 0.55, 1.0)
const PROMO_ERROR_COLOR: Color = Color(0.984, 0.749, 0.141, 1.0)

## The category the next [method show_for] opens on ("" = the default), consumed by it (premium account, owner request
## of 2026-10-25: TopBar.open_premium_shop sets "premium").
static var requested_category: String = ""

var _catalog: Dictionary = {}
var _selected: String = "crystals"
var _frame: Panel
var _header: Panel
var _header_picture: TextureRect
var _header_text: Label
var _tab_row: HBoxContainer
var _list_panel: Panel
var _scroll: ScrollContainer
var _content: VBoxContainer
var _footer_text: Label
var _report_button: Button
var _close_button: Button
var _loading: bool = true
var _message_key: String = ""
var _promo_input: LineEdit
var _promo_button: Button
var _promo_result: Label
var _promo_busy: bool = false


## Opens the shop over [param parent] and fetches its catalog. The Window is kept by the caller if it needs it
## (BattleScreen._shop_dialog) and frees itself on Esc / close.
static func show_for(parent: Node) -> Window:
	var dialog: Window = Window.new()
	dialog.set_script(preload("res://scenes/lobby/dialogs/shop_dialog.gd"))
	# Premium account (owner request of 2026-10-25): the top bar's premium time and the "has expired" notification's
	# Extend open the shop on its premium category through the host's own SHOP handler, naming it here first.
	if not requested_category.is_empty():
		dialog.set(&"_selected", requested_category)
		requested_category = ""
	parent.add_child(dialog)
	dialog.open_full_screen()
	dialog.load_catalog()
	return dialog


func _ready() -> void:
	transient = true
	exclusive = true
	borderless = true
	unresizable = true
	transparent = true
	transparent_bg = true
	title = tr("TOP_SHOP")
	min_size = MIN_SIZE
	# The size first: a wrapping label laid out at a window's default 100 px would keep the tall minimum height it got there.
	size = _target_size()
	close_requested.connect(_on_close_requested)
	window_input.connect(_on_window_input)
	_build()
	var host: Viewport = _host_viewport()
	if host != null:
		host.size_changed.connect(_fit_to_host)
	size_changed.connect(_layout)
	_fit_to_host()
	_layout()


## Shows the shop centred over the window it sits in, as large as the picture's window when the host has room for it.
## (The name is the flat shop's: the owner's screens open it the same way.)
func open_full_screen() -> void:
	var target: Vector2i = _target_size()
	size = target
	popup(Rect2i((_host_size() - target) / 2, target))


func load_catalog() -> void:
	_loading = true
	_show_message("SHOP_LOADING")
	var result: Dictionary = await NetClient.fetch_shop_catalog()
	if not is_instance_valid(self) or not is_inside_tree():
		return
	if int(result.get("status", 0)) != 200 or not result.get("data") is Dictionary:
		_loading = false
		_show_message("SHOP_UNAVAILABLE")
		return
	populate(result["data"])


func populate(catalog: Dictionary) -> void:
	_catalog = catalog
	_loading = false
	for child: Node in _tab_row.get_children():
		_tab_row.remove_child(child)
		child.queue_free()
	var first: String = ""
	for category: Dictionary in catalog.get("categories", []):
		var category_id: String = str(category["id"])
		if first.is_empty():
			first = category_id
		var tab: Button = Button.new()
		tab.name = category_id.capitalize().replace(" ", "") + "Tab"
		tab.toggle_mode = true
		tab.focus_mode = Control.FOCUS_NONE
		tab.custom_minimum_size = TAB_SIZE
		tab.text = tr("SHOP_" + category_id.to_upper())
		# The selected tab wears the ordinary disabled button skin, as the settings window's does.
		var selected: ClassicStyleBox = ClassicSkin.strip("assets.button.button_", "OFF")
		tab.add_theme_stylebox_override(&"pressed", selected)
		tab.add_theme_stylebox_override(&"hover_pressed", selected)
		tab.pressed.connect(_select.bind(category_id))
		tab.set_meta(&"category", category_id)
		_tab_row.add_child(tab)
	if not first.is_empty():
		_tab_row.add_child(_category_tab(PROMO_CATEGORY))
	if first.is_empty():
		return
	if not _has_category(_selected):
		_selected = first
	_select(_selected)


func _on_close_requested() -> void:
	queue_free()


func _on_window_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		queue_free()


## Shows the offers of [param category_id] (what a click on its button does). False for a category the catalog lacks.
func select_category(category_id: String) -> bool:
	if not _has_category(category_id):
		return false
	_select(category_id)
	return true


## A category button of the row. The catalog's own are built inline by populate(); this one is the promo code tab.
func _category_tab(category_id: String) -> Button:
	var tab: Button = Button.new()
	tab.name = category_id.capitalize().replace(" ", "") + "Tab"
	tab.toggle_mode = true
	tab.focus_mode = Control.FOCUS_NONE
	tab.custom_minimum_size = TAB_SIZE
	tab.text = tr("SHOP_" + category_id.to_upper())
	var selected: ClassicStyleBox = ClassicSkin.strip("assets.button.button_", "OFF")
	tab.add_theme_stylebox_override(&"pressed", selected)
	tab.add_theme_stylebox_override(&"hover_pressed", selected)
	tab.pressed.connect(_select.bind(category_id))
	tab.set_meta(&"category", category_id)
	return tab


func _has_category(category_id: String) -> bool:
	if category_id == PROMO_CATEGORY:
		return true
	for category: Dictionary in _catalog.get("categories", []):
		if str(category["id"]) == category_id:
			return true
	return false


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		title = tr("TOP_SHOP")
		ClassicSkin.apply_window(_frame, "SHOP_WINDOW_TITLE")
		if not _catalog.is_empty():
			for tab: Button in _tab_row.get_children():
				tab.text = tr("SHOP_" + str(tab.get_meta(&"category")).to_upper())
			_select(_selected)


# --- Building ----------------------------------------------------------------------------------------


func _build() -> void:
	_frame = Panel.new()
	_frame.name = "Frame"
	add_child(_frame)
	ClassicSkin.apply_window(_frame, "SHOP_WINDOW_TITLE")

	_header = Panel.new()
	_header.name = "Header"
	_header.add_theme_stylebox_override(&"panel", ClassicSkin.window(true))
	_frame.add_child(_header)
	_header_picture = TextureRect.new()
	_header_picture.name = "HeaderPicture"
	_header_picture.texture = ClassicSkin.texture("alternativa.tanks.model.shop.ShowWindowHeader_crystalsImageClass")
	_header_picture.stretch_mode = TextureRect.STRETCH_KEEP
	_header_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header.add_child(_header_picture)
	_header_text = Label.new()
	_header_text.name = "HeaderText"
	_header_text.text = "SHOP_HEADER_TEXT"
	_header_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_header_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_header_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# A wrapping label keeps the tall minimum height it got at its first, narrow width: start it at a sane one.
	_header_text.custom_minimum_size = Vector2(300.0, 0.0)
	_header.add_child(_header_text)

	_tab_row = HBoxContainer.new()
	_tab_row.name = "CategoryRow"
	_tab_row.add_theme_constant_override(&"separation", int(TAB_GAP))
	_frame.add_child(_tab_row)

	_list_panel = Panel.new()
	_list_panel.name = "List"
	_list_panel.add_theme_stylebox_override(&"panel", ClassicSkin.inner_window("green"))
	_frame.add_child(_list_panel)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_panel.add_child(_scroll)
	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override(&"separation", SECTION_GAP)
	var margin: MarginContainer = MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override(&"margin_left", int(LIST_CONTENT_LEFT))
	margin.add_theme_constant_override(&"margin_top", 14)
	margin.add_theme_constant_override(&"margin_bottom", 14)
	margin.add_child(_content)
	_scroll.add_child(margin)

	_footer_text = Label.new()
	_footer_text.name = "FooterText"
	_footer_text.text = "SHOP_FOOTER_TEXT"
	_footer_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_footer_text.add_theme_color_override(&"font_color", FOOTER_TEXT_COLOR)
	_footer_text.custom_minimum_size = Vector2(300.0, 0.0)
	_frame.add_child(_footer_text)
	_report_button = Button.new()
	_report_button.name = "ReportButton"
	_report_button.text = "SHOP_REPORT"
	_report_button.focus_mode = Control.FOCUS_NONE
	_report_button.pressed.connect(_on_report_pressed)
	_frame.add_child(_report_button)
	_close_button = Button.new()
	_close_button.name = "CloseButton"
	_close_button.text = "COMMON_CLOSE"
	_close_button.focus_mode = Control.FOCUS_NONE
	_close_button.pressed.connect(_on_close_requested)
	_frame.add_child(_close_button)


## Everything that has a place, put there from the window's size.
func _layout() -> void:
	if _frame == null:
		return
	var body: Vector2 = Vector2(size.x, maxi(size.y - CAPTION_HEIGHT, 0))
	_frame.position = Vector2(0.0, float(CAPTION_HEIGHT))
	_frame.size = body
	_header.position = Vector2(MARGIN, MARGIN)
	_header.size = Vector2(body.x - 2.0 * MARGIN, HEADER_HEIGHT)
	_header_picture.position = HEADER_PICTURE_ORIGIN
	_header_text.position = Vector2(HEADER_TEXT_LEFT, 8.0)
	_header_text.size = Vector2(maxf(_header.size.x - HEADER_TEXT_LEFT - 22.0, 40.0), 0.0)
	_header_text.size = Vector2(_header_text.size.x, HEADER_HEIGHT - 16.0)
	_tab_row.position = Vector2(MARGIN, TAB_TOP)
	_tab_row.size = Vector2(body.x - 2.0 * MARGIN, TAB_SIZE.y)
	_list_panel.position = Vector2(MARGIN, LIST_TOP)
	_list_panel.size = Vector2(body.x - 2.0 * MARGIN, maxf(body.y - LIST_TOP - FOOTER_HEIGHT, 40.0))
	_scroll.position = Vector2(LIST_INSET, LIST_INSET)
	_scroll.size = _list_panel.size - Vector2.ONE * (2.0 * LIST_INSET)
	_footer_text.position = Vector2(20.0, body.y - FOOTER_HEIGHT + 6.0)
	_footer_text.size = Vector2(maxf(body.x - 2.0 * REPORT_SIZE.x - 70.0, 80.0), 0.0)
	_footer_text.size = Vector2(_footer_text.size.x, FOOTER_HEIGHT - 14.0)
	# CLOSE at the far right (the way out the picture's window lacks), Report to its left.
	_close_button.position = Vector2(body.x - REPORT_SIZE.x - 18.0, body.y - FOOTER_HEIGHT + 14.0)
	_close_button.size = REPORT_SIZE
	_report_button.position = Vector2(_close_button.position.x - REPORT_SIZE.x - 10.0, _close_button.position.y)
	_report_button.size = REPORT_SIZE


# --- The list -----------------------------------------------------------------------------------------


func _select(category_id: String) -> void:
	_selected = category_id
	for tab: Button in _tab_row.get_children():
		tab.set_pressed_no_signal(str(tab.get_meta(&"category")) == category_id)
	for child: Node in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	_promo_input = null
	_promo_button = null
	_promo_result = null
	_scroll.scroll_vertical = 0
	if category_id == PROMO_CATEGORY:
		_build_promo_section()
		_show_message("")
		return
	var category_name: String = tr("SHOP_" + category_id.to_upper())
	var description: String = ""
	for row: Dictionary in _catalog.get("categories", []):
		if str(row["id"]) == category_id:
			description = str(row.get("description", ""))
	var in_category: Array[Dictionary] = []
	for offer: Dictionary in _catalog.get("offers", []):
		if str(offer.get("category", "")) == category_id:
			in_category.append(offer)
	# A crystals pack that also gives Premium days is a special offer (the picture's banners); the rest are cards.
	var specials: Array[Dictionary] = []
	var cards: Array[Dictionary] = []
	for offer: Dictionary in in_category:
		if category_id == "crystals" and int(offer.get("premiumDays", 0)) > 0:
			specials.append(offer)
		elif category_id != "battlepass":
			cards.append(offer)
	if category_id == "battlepass":
		for offer: Dictionary in in_category:
			specials.append(offer)
	if not specials.is_empty():
		var title: String = category_name if category_id == "battlepass" else tr("SHOP_SPECIAL_OFFER")
		var text: String = description if category_id == "battlepass" else tr("SHOP_SPECIAL_OFFER_TEXT")
		_add_section(title, text)
		var banners: VBoxContainer = VBoxContainer.new()
		banners.add_theme_constant_override(&"separation", OFFER_GAP)
		for index: int in specials.size():
			var skin: String = "battlepass" if category_id == "battlepass" else BANNER_SKIN_ORDER[index % BANNER_SKIN_ORDER.size()]
			# The Claude bundle (owner request of 2026-10-25) wears the red banner: the original texture nearest its coral.
			if ShopOfferView.is_bundle(specials[index]):
				skin = "red"
			banners.add_child(_offer_view(specials[index], ShopOfferView.Style.BANNER, skin, category_id, 0.0, ""))
		_content.add_child(banners)
	if not cards.is_empty():
		_add_section(category_name, description)
		var grid: GridContainer = GridContainer.new()
		grid.columns = GRID_COLUMNS
		grid.add_theme_constant_override(&"h_separation", 4)
		grid.add_theme_constant_override(&"v_separation", OFFER_GAP)
		for index: int in cards.size():
			var offer: Dictionary = cards[index]
			var tier: float = float(index) / float(cards.size() - 1) if cards.size() > 1 else 0.0
			var skin: String = "green" if int(offer.get("bonusCrystals", 0)) > 0 else "grey"
			var caption: String = "" if category_id == "crystals" else category_name
			grid.add_child(_offer_view(offer, ShopOfferView.Style.CARD, skin, category_id, tier, caption))
		_content.add_child(grid)
	_show_message("")


func _offer_view(offer: Dictionary, style: ShopOfferView.Style, skin: String, category_id: String, tier: float,
		caption: String) -> ShopOfferView:
	var view: ShopOfferView = ShopOfferView.new()
	view.offer = offer
	view.style = style
	view.skin = skin
	view.category = category_id
	view.tier = tier
	view.caption = caption
	view.activated.connect(_on_offer_activated)
	return view


## A section: its title (the big white line of the picture) and the explanation under it.
func _add_section(title_text: String, explanation: String) -> void:
	var box: VBoxContainer = VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 2)
	var heading: Label = Label.new()
	heading.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	heading.text = title_text
	var bold: FontVariation = FontVariation.new()
	bold.base_font = get_theme_default_font()
	bold.variation_embolden = EMBOLDEN
	heading.add_theme_font_override(&"font", bold)
	heading.add_theme_font_size_override(&"font_size", SECTION_TITLE_SIZE)
	heading.add_theme_color_override(&"font_color", Color.WHITE)
	box.add_child(heading)
	var text: Label = Label.new()
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	text.text = explanation
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_theme_color_override(&"font_color", SECTION_TEXT_COLOR)
	box.add_child(text)
	_content.add_child(box)


# --- Promo code ---------------------------------------------------------------------------------------


## The promo code section: its title and explanation, the field with its Activate button, and the line that answers.
func _build_promo_section() -> void:
	_add_section(tr("SHOP_PROMO"), tr("SHOP_PROMO_TEXT"))
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 10)
	_promo_input = LineEdit.new()
	_promo_input.name = "PromoInput"
	_promo_input.placeholder_text = tr("SHOP_PROMO_PLACEHOLDER")
	_promo_input.max_length = PROMO_MAX_LENGTH
	_promo_input.custom_minimum_size = Vector2(PROMO_FIELD_WIDTH, TAB_SIZE.y)
	_promo_input.text_submitted.connect(_on_promo_submitted)
	row.add_child(_promo_input)
	_promo_button = Button.new()
	_promo_button.name = "PromoActivateButton"
	_promo_button.text = tr("SHOP_PROMO_ACTIVATE")
	_promo_button.focus_mode = Control.FOCUS_NONE
	_promo_button.custom_minimum_size = Vector2(REPORT_SIZE.x, TAB_SIZE.y)
	_promo_button.disabled = _promo_busy
	_promo_button.pressed.connect(_on_promo_activate_pressed)
	row.add_child(_promo_button)
	_content.add_child(row)
	_promo_result = Label.new()
	_promo_result.name = "PromoResult"
	_promo_result.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_promo_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_promo_result.visible = false
	_content.add_child(_promo_result)


func _on_promo_submitted(_text: String) -> void:
	_on_promo_activate_pressed()


## Sends the typed code. The answer is applied to the profile and the garage like any garage mutation (the top bar's
## crystals and rank, the container count) and told in the line under the field.
func _on_promo_activate_pressed() -> void:
	if _promo_busy or _promo_input == null:
		return
	var code: String = _promo_input.text.strip_edges()
	if code.is_empty():
		_show_promo_result(tr("SHOP_PROMO_EMPTY"), false)
		return
	_promo_busy = true
	if _promo_button != null:
		_promo_button.disabled = true
	_show_promo_result("", false)
	var result: Dictionary = await NetClient.redeem_promo_code(code)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_promo_busy = false
	if _promo_button != null and is_instance_valid(_promo_button):
		_promo_button.disabled = false
	if not bool(result.get("ok", false)):
		_show_promo_result(_promo_error_text(str(result.get("error_code", ""))), false)
		return
	var data: Dictionary = result["data"]
	AppState.update_profile(data["player"])
	AppState.set_garage(data["garage"])
	if _promo_input != null and is_instance_valid(_promo_input):
		_promo_input.text = ""
	_show_promo_result(promo_reward_text(data["promo"]), true)


## What the code gave, one line each: "Promo code activated!" then the rank, the crystals and the containers it added.
static func promo_reward_text(promo: Dictionary) -> String:
	var lines: PackedStringArray = PackedStringArray([TranslationServer.translate("SHOP_PROMO_ACTIVATED")])
	var rank_id: String = str(promo.get("rankId", ""))
	if bool(promo.get("rankRaised", false)) and not rank_id.is_empty():
		lines.append(TranslationServer.translate("SHOP_PROMO_REWARD_RANK") % TranslationServer.translate("RANK_" + rank_id.to_upper()))
	var crystals: int = int(promo.get("crystals", 0))
	if crystals > 0:
		lines.append(TranslationServer.translate("SHOP_PROMO_REWARD_CRYSTALS") % ShopOfferView.group_digits(crystals))
	var containers: int = int(promo.get("containers", 0))
	if containers > 0:
		lines.append(TranslationServer.translate("SHOP_PROMO_REWARD_CONTAINERS") % ShopOfferView.group_digits(containers))
	# Premium account (owner request of 2026-10-25): `premiumDays`, absent when the code gives none.
	var premium_days: int = int(promo.get("premiumDays", 0))
	if premium_days > 0:
		lines.append(TranslationServer.translate("SHOP_PROMO_REWARD_PREMIUM") % premium_days)
	return "\n".join(lines)


func _promo_error_text(code: String) -> String:
	if code.is_empty() or code == NetClient.ERROR_CODE_NETWORK or code == NetClient.ERROR_CODE_BAD_RESPONSE:
		return tr("ERROR_CONNECTION_LOST")
	var key: String = "ERROR_" + code.to_upper()
	var translated: String = tr(key)
	return translated if translated != key else tr("ERROR_GENERIC")


func _show_promo_result(text: String, ok: bool) -> void:
	if _promo_result == null or not is_instance_valid(_promo_result):
		return
	_promo_result.text = text
	_promo_result.visible = not text.is_empty()
	_promo_result.add_theme_color_override(&"font_color", PROMO_OK_COLOR if ok else PROMO_ERROR_COLOR)


# --- Messages -----------------------------------------------------------------------------------------


## The footer's line: the standing text when [param key] is empty, else the message (in the accent) until the next
## category is chosen. While the catalog loads or is unavailable the list holds that message too.
func _show_message(key: String) -> void:
	_message_key = key
	if _footer_text == null:
		return
	if key.is_empty():
		_footer_text.text = "SHOP_FOOTER_TEXT"
		_footer_text.add_theme_color_override(&"font_color", FOOTER_TEXT_COLOR)
	else:
		_footer_text.text = key
		_footer_text.add_theme_color_override(&"font_color", FOOTER_ALERT_COLOR)


func _on_offer_activated(_offer: Dictionary) -> void:
	_show_message("SHOP_PURCHASES_UNAVAILABLE")


func _on_report_pressed() -> void:
	_show_message("SHOP_REPORT_SENT")


# --- The host window ------------------------------------------------------------------------------------


func _host_viewport() -> Viewport:
	var viewport: Viewport = get_parent().get_viewport() if get_parent() != null else null
	while viewport != null and not viewport.gui_embed_subwindows and viewport.get_parent() != null:
		viewport = viewport.get_parent().get_viewport()
	return viewport


func _host_size() -> Vector2i:
	var host: Viewport = _host_viewport()
	if host == null:
		return DESIGN_SIZE
	if host is Window:
		return (host as Window).size
	return Vector2i(host.get_visible_rect().size)


func _target_size() -> Vector2i:
	var host: Vector2i = _host_size()
	return Vector2i(clampi(host.x - HOST_MARGIN * 2, MIN_SIZE.x, DESIGN_SIZE.x),
		clampi(host.y - HOST_MARGIN * 2, MIN_SIZE.y, DESIGN_SIZE.y))


## The host window changed size while the shop is up: it follows (and stays centred).
func _fit_to_host() -> void:
	if not visible:
		return
	var target: Vector2i = _target_size()
	size = target
	position = (_host_size() - target) / 2
