class_name ShopOfferView
extends Control
## One offer of the classic shop (shop_dialog.gd), drawn the way the original client draws it (Shop-1.webp, the picture the
## owner sent on 2026-10-15): a BANNER (the 844 x 142 "long" skins of the original shop - Blue, Yellow, Green, Red, Battle
## Pass) or a CARD (the 279 x 143 Grey / Green / Red item skins), the original textures with the offer's numbers drawn over
## them: the amount in a big blue bold figure on the white-grey panel, its price under it, and on the coloured strip what the
## offer adds - the crown and "+N days", "+bonus" with the crystals picture. The texture changes to its hover version under
## the pointer; a click sends [signal activated] (purchases are not wired, the shop answers with its message line).
##
## Everything here is drawn in _draw(): the figures use the shop's own typeface (MyriadPro, the theme's default font)
## emboldened, and the picture-in-picture pieces (the crown, the crystals, the stars, the containers) are ShopOfferArt's.

signal activated(offer: Dictionary)

enum Style { BANNER, CARD }

## The textures by skin, as ClassicSkin symbols: [normal, hover].
const BANNER_SKINS: Dictionary[String, PackedStringArray] = {
	"blue": ["alternativa.tanks.model.shop.items.base.AzureNormal", "alternativa.tanks.model.shop.items.base.AzureHover"],
	"yellow": ["alternativa.tanks.model.shop.items.base.YellowNormal", "alternativa.tanks.model.shop.items.base.YellowHover"],
	"green": ["alternativa.tanks.model.shop.items.base.GreenNormal", "alternativa.tanks.model.shop.items.base.GreenHover"],
	"red": ["alternativa.tanks.model.shop.items.base.LongRedNormal", "alternativa.tanks.model.shop.items.base.LongRedHover"],
	"battlepass": ["alternativa.tanks.model.shop.items.base.BattlePass", "alternativa.tanks.model.shop.items.base.BattlePass_hover"],
}
const CARD_SKINS: Dictionary[String, PackedStringArray] = {
	"grey": ["alternativa.tanks.model.shop.items.base.GreyShopItemSkin_normalStateClass",
		"alternativa.tanks.model.shop.items.base.GreyShopItemSkin_overStateClass"],
	"green": ["alternativa.tanks.model.shop.items.base.GreenShopItemSkin_normalStateClass",
		"alternativa.tanks.model.shop.items.base.GreenShopItemSkin_overStateClass"],
	"red": ["alternativa.tanks.model.shop.items.base.RedShopItemSkin_normalStateClass",
		"alternativa.tanks.model.shop.items.base.RedShopItemSkin_overStateClass"],
}
const BANNER_SIZE: Vector2 = Vector2(844.0, 142.0)
const CARD_SIZE: Vector2 = Vector2(279.0, 143.0)

## The figures' colours: the blue of the amounts (Shop-1.webp), the grey of the price, white on the strips with a dark
## outline so they read on every skin.
const AMOUNT_COLOR: Color = Color(0.098, 0.404, 0.667, 1.0)
const PRICE_COLOR: Color = Color(0.27, 0.27, 0.27, 1.0)
const CAPTION_COLOR: Color = Color(0.42, 0.42, 0.42, 1.0)
const STRIP_TEXT_COLOR: Color = Color(1.0, 1.0, 1.0, 1.0)
const STRIP_OUTLINE_COLOR: Color = Color(0.0, 0.0, 0.0, 0.55)
const STRIP_OUTLINE_SIZE: int = 3
const EMBOLDEN: float = 0.55

## Banner places, in the texture's pixels (measured on Shop-1.webp, whose banner box starts 29 px in and 218 px down).
const BANNER_AMOUNT_ORIGIN: Vector2 = Vector2(33.0, 80.0)
const BANNER_AMOUNT_SIZE: int = 72
const BANNER_PRICE_ORIGIN: Vector2 = Vector2(33.0, 126.0)
const BANNER_PRICE_SIZE: int = 34
const BANNER_GEM_ORIGIN: Vector2 = Vector2(252.0, 30.0)
const BANNER_GEM_SIZE: Vector2 = Vector2(54.0, 58.0)
const BANNER_CROWN_AREA: Rect2 = Rect2(418.0, 20.0, 120.0, 82.0)
const BANNER_DAYS_SIZE: int = 30
const BANNER_BONUS_ORIGIN: Vector2 = Vector2(548.0, 88.0)
const BANNER_BONUS_SIZE: int = 54
const BANNER_BONUS_ART_AREA: Rect2 = Rect2(742.0, 24.0, 90.0, 92.0)
## A bundle banner (is_bundle): the name where the picture has PayPal, then on the strip after the crown "+N" over the containers,
## the paint's picture and the shot effect's logo.
const BUNDLE_NAME_ORIGIN: Vector2 = Vector2(236.0, 126.0)
const BUNDLE_NAME_SIZE: int = 26
const BUNDLE_CONTAINERS_AREA: Rect2 = Rect2(560.0, 30.0, 120.0, 86.0)
const BUNDLE_CONTAINERS_ORIGIN: Vector2 = Vector2(566.0, 88.0)
const BUNDLE_PAINT_AREA: Rect2 = Rect2(690.0, 12.0, 142.0, 62.0)
const BUNDLE_EFFECT_AREA: Rect2 = Rect2(732.0, 78.0, 58.0, 58.0)
## The Battle Pass banner: its caption and its price on the white panel (its art is the texture's own).
const PASS_CAPTION_ORIGIN: Vector2 = Vector2(33.0, 54.0)
const PASS_CAPTION_SIZE: int = 26
const PASS_PRICE_ORIGIN: Vector2 = Vector2(33.0, 116.0)
const PASS_PRICE_SIZE: int = 54
## Card places: the amount, its caption and the price on the white panel, the icon / bonus on the right.
const CARD_AMOUNT_ORIGIN: Vector2 = Vector2(22.0, 66.0)
const CARD_AMOUNT_SIZE: int = 46
const CARD_AMOUNT_MAX_WIDTH: float = 138.0
const CARD_CAPTION_ORIGIN: Vector2 = Vector2(24.0, 88.0)
const CARD_CAPTION_SIZE: int = 13
const CARD_PRICE_ORIGIN: Vector2 = Vector2(24.0, 116.0)
const CARD_PRICE_SIZE: int = 24
const CARD_ICON_AREA: Rect2 = Rect2(168.0, 22.0, 94.0, 92.0)
const CARD_STRIP_X: float = 178.0
const CARD_BONUS_BASELINE: float = 52.0
const CARD_BONUS_SIZE: int = 26

var offer: Dictionary = {}
var style: Style = Style.CARD
## "blue" ... for a banner, "grey" / "green" / "red" for a card.
var skin: String = "grey"
## The offer's category id and where it stands among its category's offers, 0 (smallest) .. 1 (largest).
var category: String = "crystals"
var tier: float = 0.0
## The category's name, drawn small under a card's amount ("Stars", "Containers").
var caption: String = ""

var _hovered: bool = false
var _bold: FontVariation = null
## The bundle's pictures by path (_picture).
static var _pictures: Dictionary[String, Texture2D] = {}


func _ready() -> void:
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = BANNER_SIZE if style == Style.BANNER else CARD_SIZE
	mouse_entered.connect(_on_hover_changed.bind(true))
	mouse_exited.connect(_on_hover_changed.bind(false))


func _gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null and button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
		activated.emit(offer)
		accept_event()


func is_hovered() -> bool:
	return _hovered


func _on_hover_changed(hovered: bool) -> void:
	_hovered = hovered
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		queue_redraw()


## The figure font: the theme's own typeface, emboldened (the original's numbers are the bold weight).
func _bold_font() -> Font:
	if _bold == null:
		_bold = FontVariation.new()
		_bold.base_font = get_theme_default_font()
		_bold.variation_embolden = EMBOLDEN
	return _bold


func _skin_texture() -> Texture2D:
	var skins: Dictionary[String, PackedStringArray] = BANNER_SKINS if style == Style.BANNER else CARD_SKINS
	var pair: PackedStringArray = skins.get(skin, skins[skins.keys()[0]])
	return ClassicSkin.texture(pair[1 if _hovered else 0])


func _draw() -> void:
	var texture: Texture2D = _skin_texture()
	if texture != null:
		draw_texture(texture, Vector2.ZERO)
	if style == Style.BANNER:
		_draw_banner()
	else:
		_draw_card()


## "30 000": the figure with a space between the thousands, as the original shop writes it.
static func group_digits(value: int) -> String:
	var text: String = str(absi(value))
	var grouped: String = ""
	for index: int in text.length():
		if index > 0 and (text.length() - index) % 3 == 0:
			grouped += " "
		grouped += text[index]
	return ("-" if value < 0 else "") + grouped


## "3.99 USD": the offer's price and currency.
static func price_text(source: Dictionary) -> String:
	return "%.2f %s" % [float(source.get("price", 0.0)), str(source.get("currency", "USD"))]


func _draw_banner() -> void:
	var font: Font = _bold_font()
	if skin == "battlepass":
		draw_string(font, PASS_CAPTION_ORIGIN, tr("SHOP_BATTLEPASS"), HORIZONTAL_ALIGNMENT_LEFT, -1.0, PASS_CAPTION_SIZE,
			PRICE_COLOR)
		draw_string(font, PASS_PRICE_ORIGIN, price_text(offer), HORIZONTAL_ALIGNMENT_LEFT, -1.0, PASS_PRICE_SIZE, AMOUNT_COLOR)
		return
	var amount: String = group_digits(int(offer.get("amount", 0)))
	draw_string(font, BANNER_AMOUNT_ORIGIN, amount, HORIZONTAL_ALIGNMENT_LEFT, -1.0, BANNER_AMOUNT_SIZE, AMOUNT_COLOR)
	var amount_width: float = font.get_string_size(amount, HORIZONTAL_ALIGNMENT_LEFT, -1.0, BANNER_AMOUNT_SIZE).x
	var gem: Texture2D = ClassicSkin.texture("alternativa.tanks.gui.icons.CrystalIcon_bitmapCrystal")
	if gem != null:
		var gem_x: float = maxf(BANNER_AMOUNT_ORIGIN.x + amount_width + 14.0, BANNER_GEM_ORIGIN.x)
		draw_texture_rect(gem, Rect2(Vector2(gem_x, BANNER_GEM_ORIGIN.y), BANNER_GEM_SIZE), false)
	draw_string(font, BANNER_PRICE_ORIGIN, price_text(offer), HORIZONTAL_ALIGNMENT_LEFT, -1.0, BANNER_PRICE_SIZE, PRICE_COLOR)

	var days: int = int(offer.get("premiumDays", 0))
	if days > 0:
		ShopOfferArt.draw(self, "premium", BANNER_CROWN_AREA, 0.0, days)
		var days_text: String = tr("SHOP_BONUS_DAY" if days == 1 else "SHOP_BONUS_DAYS") % days
		var days_width: float = font.get_string_size(days_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, BANNER_DAYS_SIZE).x
		var days_x: float = BANNER_CROWN_AREA.get_center().x - days_width * 0.5
		_draw_strip_text(font, Vector2(days_x, BANNER_PRICE_ORIGIN.y - 4.0), days_text, BANNER_DAYS_SIZE)
	if is_bundle(offer):
		_draw_bundle(font)
		return
	var bonus: int = int(offer.get("bonusCrystals", 0))
	if bonus > 0:
		# The figure takes the room between the crown and the crystals picture: it shrinks to fit when it is long.
		var bonus_text: String = "+" + group_digits(bonus)
		var bonus_size: int = BANNER_BONUS_SIZE
		var bonus_room: float = BANNER_BONUS_ART_AREA.position.x - BANNER_BONUS_ORIGIN.x - 8.0
		var bonus_width: float = font.get_string_size(bonus_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, bonus_size).x
		if bonus_width > bonus_room:
			bonus_size = maxi(int(floorf(float(bonus_size) * bonus_room / bonus_width)), 16)
		_draw_strip_text(font, BANNER_BONUS_ORIGIN + Vector2(0.0, float(BANNER_BONUS_SIZE - bonus_size) * -0.35),
			bonus_text, bonus_size)
		ShopOfferArt.draw(self, "crystals", BANNER_BONUS_ART_AREA, 1.0, 1)


## True for a bundle offer (the "Claude" special offer of 2026-10-25): one that also gives containers, a paint or a shot effect.
static func is_bundle(source: Dictionary) -> bool:
	return int(source.get("containers", 0)) > 0 or not str(source.get("paintId", "")).is_empty() \
		or not str(source.get("shotEffectId", "")).is_empty()


## A bundle's banner, laid out like the original special offers (Shop-1.webp): the name on the white panel where the picture
## has its PayPal mark, and on the strip after the crown "+N" containers with the containers picture, the paint's garage
## picture and the shot effect's logo — the game's own art, nothing drawn for it.
func _draw_bundle(font: Font) -> void:
	var title: String = str(offer.get("name", ""))
	if not title.is_empty():
		draw_string(font, BUNDLE_NAME_ORIGIN, title, HORIZONTAL_ALIGNMENT_LEFT, -1.0, BUNDLE_NAME_SIZE, AMOUNT_COLOR)
	var containers: int = int(offer.get("containers", 0))
	if containers > 0:
		ShopOfferArt.draw(self, "containers", BUNDLE_CONTAINERS_AREA, 1.0, containers)
		_draw_strip_text(font, BUNDLE_CONTAINERS_ORIGIN, "+" + group_digits(containers), BANNER_BONUS_SIZE)
	var paint_path: String = GarageFormat.paint_preview_path(str(offer.get("paintId", "")))
	if not paint_path.is_empty():
		_draw_fitted(_picture(paint_path), BUNDLE_PAINT_AREA)
	var effect_id: String = str(offer.get("shotEffectId", ""))
	if not effect_id.is_empty():
		# "shot_<turret>_<colour>": the turret names the profile the logo is under. The logos are read from their files
		# (WeaponAssets, as the garage's shot effect row does).
		var parts: PackedStringArray = effect_id.split("_")
		var icon_path: String = str(ShotEffects.profile(parts[1] if parts.size() > 2 else "", effect_id).get("icon", ""))
		if not icon_path.is_empty():
			_draw_fitted(WeaponAssets.texture(icon_path), BUNDLE_EFFECT_AREA)


## The picture at [param path] as an ImageTexture, made once: drawn straight from its imported CompressedTexture2D the banner
## showed a white box in its place, while the ImageTexture logos beside it drew fine.
static func _picture(path: String) -> Texture2D:
	if _pictures.has(path):
		return _pictures[path]
	var source: Texture2D = load(path) as Texture2D
	var image: Image = source.get_image() if source != null else null
	var texture: Texture2D = ImageTexture.create_from_image(image) if image != null else null
	_pictures[path] = texture
	return texture


## [param texture] as large as fits in [param area], centred, its proportions kept.
func _draw_fitted(texture: Texture2D, area: Rect2) -> void:
	if texture == null:
		return
	var fit: float = minf(area.size.x / float(texture.get_width()), area.size.y / float(texture.get_height()))
	var drawn: Vector2 = Vector2(texture.get_size()) * fit
	draw_texture_rect(texture, Rect2(area.get_center() - drawn * 0.5, drawn), false)


func _draw_card() -> void:
	var font: Font = _bold_font()
	var amount: String = group_digits(int(offer.get("amount", 0)))
	if category == "premium":
		amount = str(int(offer.get("amount", 0)))
	var size_px: int = CARD_AMOUNT_SIZE
	var width: float = font.get_string_size(amount, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x
	if width > CARD_AMOUNT_MAX_WIDTH:
		size_px = maxi(int(floorf(float(size_px) * CARD_AMOUNT_MAX_WIDTH / width)), 20)
	draw_string(font, CARD_AMOUNT_ORIGIN, amount, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px, AMOUNT_COLOR)
	if not caption.is_empty():
		draw_string(get_theme_default_font(), CARD_CAPTION_ORIGIN, caption, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			CARD_CAPTION_SIZE, CAPTION_COLOR)
	draw_string(font, CARD_PRICE_ORIGIN, price_text(offer), HORIZONTAL_ALIGNMENT_LEFT, -1.0, CARD_PRICE_SIZE, PRICE_COLOR)
	var bonus: int = int(offer.get("bonusCrystals", 0))
	if skin != "grey" and bonus > 0:
		# The coloured strip carries what the offer adds: the bonus above, the crystals under it.
		var text: String = "+" + group_digits(bonus)
		var bonus_size: int = CARD_BONUS_SIZE
		var bonus_width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, bonus_size).x
		var room: float = CARD_SIZE.x - CARD_STRIP_X - 12.0
		if bonus_width > room:
			bonus_size = maxi(int(floorf(float(bonus_size) * room / bonus_width)), 12)
			bonus_width = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, bonus_size).x
		var text_x: float = CARD_STRIP_X + (room - bonus_width) * 0.5 + 6.0
		_draw_strip_text(font, Vector2(text_x, CARD_BONUS_BASELINE), text, bonus_size)
		ShopOfferArt.draw(self, "crystals", Rect2(CARD_STRIP_X, 60.0, room, 56.0), 1.0, 1)
	else:
		ShopOfferArt.draw(self, category, CARD_ICON_AREA, tier, int(offer.get("amount", 1)))


## White text with a dark outline: readable on every strip colour.
func _draw_strip_text(font: Font, origin: Vector2, text: String, font_size: int) -> void:
	draw_string_outline(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, STRIP_OUTLINE_SIZE, STRIP_OUTLINE_COLOR)
	draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, STRIP_TEXT_COLOR)
