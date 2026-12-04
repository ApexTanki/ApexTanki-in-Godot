class_name BillboardPoster
extends RefCounted
## What the maps' billboards show (owner request of 2026-09-26, with the picture attached): "put this billboard into
## every map as the inner texture, with new preview photos" — the owner's banner, and since 2026-10-15 (request: "change
## billboard picture", blrd.jpg attached) assets/billboards/billboard_lvt.jpg (the LVT winged logo over a grey screenshot of
## the game, 805 x 500, the owner's bytes unchanged; until then billboard_banner.jpg, the project's hexagon "A" mark with a
## green tank on a blue / violet grunge ground, 1570 x 887), is the whole picture on the advert plane of every `Promotion` / `PromotionWinter` billboard of every
## map, in the battle and in the map previews. It replaced the empty rusty plate with the embossed Arena mark in its
## middle (requests of 2026-09-25: assets/billboards/billboard_plate[_winter].png + billboard_arena_logo.png), which,
## like the owner's first poster of 2026-09-18 (billboard_tanki.jpg), stays in the folder but is no longer drawn.
##
## WHAT A BILLBOARD IS, measured out of the model the game builds, not guessed. The game's `Promotion` and
## `PromotionWinter` libraries (the project's own copies, `[game] maps/tara_folder`; the store's versions have no `display` plane) hold one prop each —
## `Billboard`, bilboard.3ds, the same 5729-byte file in both — built from three objects and three 3DS materials
## (measured 2026-09-25 with tools/map_check.gd --billboard and a per-triangle UV probe):
##
##     material     faces  texture it asks for   what it is                       size
##     Standard_2      54  SHIT_0.JPG            the frame, the post, the strips  8.0 x 9.0 m
##     display          4  PLANE_B.JPG           THE ADVERT PLANE, front + back   7.60 x 3.64 m
##     Default         24  (none)                two boxes: the post and the      1.0 x 5.0 m,
##                                               panel's backing                  8.0 x 4.0 m
##
## `Standard_2` samples only border strips of the atlas, so no face of the frame ever shows the picture inside it
## (the game's atlas prints "TANKI ONLINE" there, which is why that picture is never seen). `display` is a full-bleed
## plane with clean 0..1 UVs whose texture (PLANE_B.JPG) is not in the archive, so PropLibrary leaves it untextured
## and this class paints it. Both of its sides read UPRIGHT AND UNMIRRORED from their own front (dP/du runs to the
## viewer's right, dP/dv downwards, on the front and on the back face alike), so one material serves both sides.
##
## WHAT IS PAINTED ON IT: the banner as the surface's albedo and nothing else, so inside the 3D frame there is only
## the owner's picture (owner, 2026-09-25: "inside the billboard there must be only the picture I gave"). It is NEVER
## STRETCHED: banner_uv_rect() centre-crops it ("cover") to the plane's own aspect, measured from the surface
## (plane_size()), and the material samples that window through uv1_scale / uv1_offset — the GPU reads the owner's
## pixels directly, there is no resampled copy. On the game's plane, measured 7.596 x 3.640 m (aspect 2.087), against
## the picture's 805 : 500 (1.610) that is the picture's full width and the middle 77.2 % of its height: 57.1 px off
## the top and off the bottom, all of it grey background. The logo (BANNER_CONTENT_PX) stays whole,
## which tools/map_check.gd --billboard asserts for every billboard model, as it asserts the window's aspect is the
## plane's. The texture is sampled clamped, so its filtering at the plane's edge never pulls in the opposite edge.
## Summer and winter show the same banner; the frame keeps its own library's atlas (snow on the winter one).
## The material is an ordinary lit surface, like every other prop: a painted hoarding in the scene's light.
##
## HOW IT IS APPLIED. [MapLoader] asks this class after it has built the prop's MeshInstance3D, and the answer is a
## per-surface override material on the `display` surface alone — found by the name PropLibrary gives each surface
## (the 3DS material it came from), not by index. The mesh, its UVs, its collision and every other surface are
## untouched. A model with no `display` surface (the 2017 client's own one-material billboard) is left exactly as
## its library built it.

## The libraries whose props are billboards, lower-cased, and the prop inside them.
const LIBRARY_KEYS: PackedStringArray = ["promotion", "promotionwinter"]
const PROP_KEY: String = "billboard"

## The owner's picture (2026-10-15, blrd.jpg), byte for byte as supplied (sha256 3452d11a...f868). The earlier banner,
## billboard_banner.jpg (2026-09-26, sha256 b7f4130c...9771), stays in the folder, no longer drawn.
const BANNER_PATH: String = "res://assets/billboards/billboard_lvt.jpg"
## Where the picture's artwork lies, in its own pixels (805 x 500, measured 2026-10-15 on the supplied file): the logo's
## saturated blue spans x 250..553, y 114..390; with its dark and white outline the wing tips reach about y 105 and the
## V's point y 405, the L's edge x 240 and the T's x 565. Everything outside it is the grey background, which is what a
## crop may take.
const BANNER_CONTENT_PX: Rect2 = Rect2(240.0, 105.0, 325.0, 300.0)

## The 3DS material — and therefore the surface name PropLibrary commits — of the advert plane.
const DISPLAY_MATERIAL: String = "display"
## The advert plane's size as measured on the game's bilboard.3ds (see the table above). Only the fallback for a
## surface that cannot be measured.
const DISPLAY_SIZE_M: Vector2 = Vector2(7.60, 3.64)

## Plane size -> the built material; one per model, shared by every billboard of every map. Released by clear_cache().
static var _materials: Dictionary = {}
## Textures by path, null when missing (looked up once per process, so a missing file warns once).
static var _textures: Dictionary = {}
## True while a threaded request for the banner ([method prefetch]) is out and not yet taken.
static var _prefetched: bool = false


## Whether [param prop_name] of [param library_name] is one of the maps' billboards. Cheap enough to
## ask for every prop of every map, which is what MapLoader does.
static func handles(library_name: String, prop_name: String) -> bool:
	if not LIBRARY_KEYS.has(_library_key(library_name)):
		return false
	return prop_name.strip_edges().to_lower() == PROP_KEY


## Puts the owner's banner on [param instance]'s advert plane. Does nothing at all when the banner cannot be read or
## the mesh has no `display` surface, so the billboard keeps whatever the library gave it and the map still loads
## exactly as it did.
static func apply(instance: MeshInstance3D) -> void:
	if instance == null or instance.mesh == null:
		return
	for surface: int in range(instance.mesh.get_surface_count()):
		if instance.mesh.surface_get_name(surface).strip_edges().to_lower() != DISPLAY_MATERIAL:
			continue
		var material: StandardMaterial3D = _banner_material(plane_size(instance.mesh, surface))
		if material != null:
			instance.set_surface_override_material(surface, material)


## The part of the banner a plane of [param plane_size_m] (width, height in metres) shows, in the banner's UVs (0..1,
## v downwards) for a banner of [param banner_size_px]: the largest window of the plane's own aspect, centred — the
## full width and a middle band of the height when the plane is wider than the banner, the full height and a middle
## band of the width when it is narrower. Width : height of the window in pixels is the plane's, so nothing is
## stretched.
static func banner_uv_rect(plane_size_m: Vector2, banner_size_px: Vector2) -> Rect2:
	var plane_aspect: float = plane_size_m.x / maxf(plane_size_m.y, 0.001)
	var banner_aspect: float = banner_size_px.x / maxf(banner_size_px.y, 1.0)
	var window: Vector2 = Vector2(1.0, banner_aspect / plane_aspect) if plane_aspect >= banner_aspect \
		else Vector2(plane_aspect / banner_aspect, 1.0)
	return Rect2((Vector2.ONE - window) * 0.5, window)


## The width and height in metres that UV 0..1 spans on [param surface] of [param mesh] — |dP/du| and |dP/dv| of its
## first non-degenerate triangle — or DISPLAY_SIZE_M when there is none.
static func plane_size(mesh: Mesh, surface: int) -> Vector2:
	var arrays: Array = mesh.surface_get_arrays(surface)
	if arrays.size() <= Mesh.ARRAY_INDEX or not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array) \
			or not (arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array):
		return DISPLAY_SIZE_M
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
	var corner_count: int = indices.size() if not indices.is_empty() else vertices.size()
	for first: int in range(0, corner_count - 2, 3):
		var i0: int = indices[first] if not indices.is_empty() else first
		var i1: int = indices[first + 1] if not indices.is_empty() else first + 1
		var i2: int = indices[first + 2] if not indices.is_empty() else first + 2
		var d1: Vector2 = uvs[i1] - uvs[i0]
		var d2: Vector2 = uvs[i2] - uvs[i0]
		var det: float = d1.x * d2.y - d2.x * d1.y
		if absf(det) < 0.000001:
			continue
		var e1: Vector3 = vertices[i1] - vertices[i0]
		var e2: Vector3 = vertices[i2] - vertices[i0]
		return Vector2(((e1 * d2.y - e2 * d1.y) / det).length(), ((e2 * d1.x - e1 * d2.x) / det).length())
	return DISPLAY_SIZE_M


## Drops the shared materials and textures. MapLoader.clear_asset_cache() calls it, next to PropLibrary's own caches.
## A banner requested by [method prefetch] and never taken is claimed here, so the loader lets it go.
static func clear_cache() -> void:
	_materials.clear()
	_textures.clear()
	if _prefetched:
		_prefetched = false
		# Polled first and never waited for on this teardown path (fix of 2026-10-17, as BattleScreen._exit_tree).
		if ResourceLoader.load_threaded_get_status(BANNER_PATH) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			var _claimed: Resource = ResourceLoader.load_threaded_get(BANNER_PATH)


## Starts reading the banner on a loader thread (docs/CONVENTIONS.md §12), so the first billboard of a
## map does not pay the 1570 × 887 texture's load on the main thread (measured 34 ms on Garadoki's
## first hoarding, WP-D step 2). MapLoader calls it after its libraries stage when the map places a
## billboard; [method _texture] takes the result. Idempotent; a no-op once the banner is cached.
static func prefetch() -> void:
	if _prefetched or _textures.has(BANNER_PATH) or not ResourceLoader.exists(BANNER_PATH):
		return
	_prefetched = ResourceLoader.load_threaded_request(BANNER_PATH, "", true) == OK


## The banner as a material, cropped to [param plane_size_m], built once per plane size. Null — with one warning —
## when the banner is not there.
static func _banner_material(plane_size_m: Vector2) -> StandardMaterial3D:
	var key: String = "%.3f|%.3f" % [plane_size_m.x, plane_size_m.y]
	if _materials.has(key):
		return _materials[key] as StandardMaterial3D
	var banner: Texture2D = _texture(BANNER_PATH)
	var material: StandardMaterial3D = null
	if banner != null:
		var rect: Rect2 = banner_uv_rect(plane_size_m, Vector2(banner.get_size()))
		material = StandardMaterial3D.new()
		material.resource_name = "billboard_lvt"
		material.albedo_texture = banner
		# The map's props are lit by the scene like everything else; nothing about a painted hoarding is emissive or
		# transparent, so this is a plain opaque surface with the prop pipeline's own filter — clamped, see above.
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		material.texture_repeat = false
		# UV1 = plane UV * scale + offset: the plane's 0..1 lands exactly on the window.
		material.uv1_scale = Vector3(rect.size.x, rect.size.y, 1.0)
		material.uv1_offset = Vector3(rect.position.x, rect.position.y, 0.0)
	_materials[key] = material
	return material


static func _texture(path: String) -> Texture2D:
	if _textures.has(path):
		return _textures[path] as Texture2D
	var texture: Texture2D = null
	if path == BANNER_PATH and _prefetched:
		# The threaded request of prefetch(): taken when it is done; a request still in flight is
		# waited for (load_threaded_get blocks until then — the documented fallback, which in
		# practice never triggers because the texture is ready long before the geometry stage).
		_prefetched = false
		var progress: Array = []
		var status: ResourceLoader.ThreadLoadStatus = ResourceLoader.load_threaded_get_status(path, progress)
		if status == ResourceLoader.THREAD_LOAD_LOADED or status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			texture = ResourceLoader.load_threaded_get(path) as Texture2D
	elif ResourceLoader.exists(path):
		texture = load(path) as Texture2D
	if texture == null:
		push_warning("BillboardPoster: cannot read %s; the billboards keep the library's own art" % path)
	_textures[path] = texture
	return texture


static func _library_key(library_name: String) -> String:
	return library_name.strip_edges().replace(" ", "").to_lower()
