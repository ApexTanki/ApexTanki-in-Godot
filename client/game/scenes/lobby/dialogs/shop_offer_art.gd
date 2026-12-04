class_name ShopOfferArt
extends RefCounted
## The pictures of a shop offer (shop_offer_view.gd): the original client's own textures, the ones
## the owner keeps in the Desktop "images" folder, copied to assets/legacy under their original names.
##
##   crystals    the crystal package icon (the original shop has this one picture for every crystal pack)
##   stars       the five star package icons: the larger the pack, the more stars
##   containers  the gift view's containers: one, five or fifteen, by how many the offer holds
##   battlepass  the star, the plus and the crown of the original Battle Pass banner
##   premium     the crown of that same banner (the folder has no other Premium picture)
##
## The Battle Pass and Premium pictures are cut out of the 844 x 142 banner and drawn with their left and right
## edges faded out, so the dark red of the cut meets the row's own strip without a seam.

const PATH_FORMAT: String = "res://assets/legacy/%s.png"
const CRYSTALS: String = "alternativa.tanks.model.shop.items.crystallitem.CrystalPackageItemIcons_crystalsPackage1Class"
const STARS_FORMAT: String = "alternativa.tanks.model.shop.items.starsitem.CrystalPackageItemIcons_crystalsPackage%dClass"
const CONTAINERS_FORMAT: String = "alternativa.tanks.model.gift.GiftView_cont%dnot"
const BATTLE_PASS: String = "alternativa.tanks.model.shop.items.base.BattlePass"
## The Premium crown with its ribbon, cut out of the Battle Pass banner (tools/shop_art_compose.gd).
const PREMIUM_CROWN: String = "alternativa.tanks.model.shop.items.base.PremiumCrown"

const STAR_PACKAGES: int = 5
## The container pictures there are, and from how many containers an offer takes the next one.
const CONTAINER_PICTURES: Array[int] = [1, 5, 15]
## Where each icon's visible part is (alpha above 0.35), in the icon's own pixels, measured once: the originals
## carry wide transparent margins and a soft glow, so a picture is drawn from this box, fitted to the height it is
## given, and every icon fills its place alike. Stars are packages 1 to 5, containers follow CONTAINER_PICTURES.
const CRYSTALS_CONTENT: Rect2 = Rect2(31.0, 43.0, 56.0, 36.0)
const STARS_CONTENT: Array[Rect2] = [Rect2(37.0, 11.0, 53.0, 64.0), Rect2(10.0, 5.0, 101.0, 71.0),
	Rect2(9.0, 7.0, 101.0, 69.0), Rect2(25.0, 3.0, 67.0, 79.0), Rect2(10.0, 7.0, 101.0, 74.0)]
const CONTAINERS_CONTENT: Array[Rect2] = [Rect2(46.0, 148.0, 351.0, 222.0), Rect2(42.0, 169.0, 363.0, 163.0),
	Rect2(42.0, 169.0, 358.0, 135.0)]
## The banner's star + plus + crown and its crown alone, in the banner's pixels (inside its grey frame).
const BANNER_ICONS: Rect2 = Rect2(408.0, 10.0, 396.0, 122.0)
const BANNER_CROWN: Rect2 = Rect2(640.0, 10.0, 164.0, 122.0)
## How much of a cut-out's width, at each end, fades out; and how tall it is drawn against its area (the row clips
## what spills).
const FEATHER: float = 0.28
const CUT_OUT_SCALE: float = 1.12

static var _cache: Dictionary[String, Texture2D] = {}
static var _warned: Dictionary[String, bool] = {}


## The picture of [param category] in [param area]. [param tier] is 0 for the smallest offer of its category and 1
## for the largest; [param quantity] is what the offer holds.
static func draw(canvas: CanvasItem, category: String, area: Rect2, tier: float, quantity: int) -> void:
	match category:
		"stars":
			var package: int = roundi(clampf(tier, 0.0, 1.0) * float(STAR_PACKAGES - 1))
			_icon(canvas, _texture(STARS_FORMAT % (package + 1)), STARS_CONTENT[package], area)
		"containers":
			var picture: int = 0
			for index: int in CONTAINER_PICTURES.size():
				if quantity >= CONTAINER_PICTURES[index]:
					picture = index
			_icon(canvas, _texture(CONTAINERS_FORMAT % CONTAINER_PICTURES[picture]), CONTAINERS_CONTENT[picture], area)
		"battlepass":
			_cut_out(canvas, _texture(BATTLE_PASS), BANNER_ICONS, area)
		"premium":
			var crown: Texture2D = _texture(PREMIUM_CROWN)
			if crown != null:
				_icon(canvas, crown, Rect2(Vector2.ZERO, Vector2(crown.get_size())), area)
		_:
			_icon(canvas, _texture(CRYSTALS), CRYSTALS_CONTENT, area)


## The part [param content] of [param texture], as tall as [param area] (and no wider than it), centred in it.
static func _icon(canvas: CanvasItem, texture: Texture2D, content: Rect2, area: Rect2) -> void:
	if texture == null:
		return
	var height: float = area.size.y
	var width: float = height * content.size.x / content.size.y
	if width > area.size.x:
		height *= area.size.x / width
		width = area.size.x
	var target: Rect2 = Rect2(area.get_center() - Vector2(width, height) * 0.5, Vector2(width, height))
	canvas.draw_texture_rect_region(texture, target, content)


## The part [param region] of [param texture], as tall as [param area] and as wide as its proportions say, with
## its right end on the area's, its left and right edges faded out.
static func _cut_out(canvas: CanvasItem, texture: Texture2D, region: Rect2, area: Rect2) -> void:
	if texture == null:
		return
	var height: float = area.size.y * CUT_OUT_SCALE
	var width: float = height * region.size.x / region.size.y
	var target: Rect2 = Rect2(area.end.x - width, area.get_center().y - height * 0.5, width, height)
	var texture_size: Vector2 = Vector2(texture.get_size())
	var u_left: float = region.position.x / texture_size.x
	var u_right: float = region.end.x / texture_size.x
	var v_top: float = region.position.y / texture_size.y
	var v_bottom: float = region.end.y / texture_size.y
	# Three bands: fading in, solid, fading out. [from share, to share, alpha at its left, alpha at its right].
	var bands: Array[Array] = [[0.0, FEATHER, 0.0, 1.0], [FEATHER, 1.0 - FEATHER, 1.0, 1.0], [1.0 - FEATHER, 1.0, 1.0, 0.0]]
	for band: Array in bands:
		var x_from: float = target.position.x + target.size.x * float(band[0])
		var x_to: float = target.position.x + target.size.x * float(band[1])
		var u_from: float = lerpf(u_left, u_right, float(band[0]))
		var u_to: float = lerpf(u_left, u_right, float(band[1]))
		var alpha_from: float = float(band[2])
		var alpha_to: float = float(band[3])
		canvas.draw_polygon(
			PackedVector2Array([Vector2(x_from, target.position.y), Vector2(x_to, target.position.y),
				Vector2(x_to, target.end.y), Vector2(x_from, target.end.y)]),
			PackedColorArray([Color(1.0, 1.0, 1.0, alpha_from), Color(1.0, 1.0, 1.0, alpha_to),
				Color(1.0, 1.0, 1.0, alpha_to), Color(1.0, 1.0, 1.0, alpha_from)]),
			PackedVector2Array([Vector2(u_from, v_top), Vector2(u_to, v_top), Vector2(u_to, v_bottom), Vector2(u_from, v_bottom)]),
			texture)


## The texture called [param name] under assets/legacy, loaded once; null (and one warning) when it is not there.
static func _texture(name: String) -> Texture2D:
	if _cache.has(name):
		return _cache[name]
	var path: String = PATH_FORMAT % name
	var texture: Texture2D = load(path) as Texture2D if ResourceLoader.exists(path) else null
	if texture == null and not _warned.has(name):
		_warned[name] = true
		push_warning("ShopOfferArt: %s is missing." % path)
	if texture != null:
		_cache[name] = texture
	return texture
