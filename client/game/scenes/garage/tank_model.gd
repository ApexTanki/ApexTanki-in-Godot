class_name TankModel
extends RefCounted
## The player's tank, assembled from the owner's real Tanki Online hull and turret models
## (docs/TANK_MODELS.md). Shared by the garage preview (TankPreview) and the battle (PlayerTank):
## [method build] clears a hull root and a turret root, fills them with the meshes TankParts loads
## for one hull / turret modification, paints them with the equipped colormap and returns the
## measured geometry both cameras and the collision box need.
##
## Frames (TANK_MODELS.md §1 and §3): 1 unit = 1 m, a hull's origin sits on the ground, centred in
## X, facing -Z (this project's forward). The turret root is moved onto the hull's mount marker
## ([constant TURRET_PIVOT_LIFT] above it, as RSC draws it) and carries the turret mesh at its own
## origin, so yawing the turret root turns the turret about the
## same axis the original client used — [b]do not[/b] add the mount offset to the mesh instead, the
## turret would then swing around the hull's centre.
##
## Tracks are not separate objects in the data: they are the face groups of the hull mesh whose
## material is named "tracks", and TankParts hands them over as two extra meshes (left, right) with
## their own scrolling material. Their instances are named [constant TRACK_LEFT_NAME] /
## [constant TRACK_RIGHT_NAME] so the battle can scroll each one on its own with
## [code]set_instance_shader_parameter(&"track_scroll", metres * result.track_uv_per_metre)[/code]
## without duplicating the shared material — PlayerTank drives them from its forward speed and yaw
## rate, using [code]result.track_half_width[/code] as the lever arm, so a tank turning on the spot
## counter-rotates its two tracks. The garage leaves the scroll at 0: the tank is parked.
##
## Nothing here reads a viewport, a scene or AppState, and a missing / unreadable model folder is
## survivable: the roots then stay empty and the returned geometry falls back to hunter M0, so the
## collision box and both cameras keep working instead of collapsing to a point.
##
## SKINS (docs/GARAGE_2017_2019_SPEC.md §4, §4.4 item 5; TASK 5). [method signature], [method prepare] and
## [method build] take the hull's and the turret's skin id ("" = the standard look). A skin changes the look only
## (rule S1, [SKINS-EN]): the tank is DRAWN with the skin's mesh and that mesh's markers — the turret mount, the
## muzzles, the flag mount — as TankiVerse does (TV client-main TankModel.as:1705-1706), while the hull box the
## collision is made from stays the one of the modification the player owns (ASSUMPTION A-SK-3). That matters for the
## skins that switch mesh: `dictator_xt`, `railgun_xt` / `_lc`, `twins_xt`, `smoky_xt`, `firebird_xt` (the m3 mesh on a
## lower modification) and every Tanki X XT skin (`<item>_tx`, a model of its own, markers of its own). A skin whose
## package is not on this machine, or an id the game no longer has, is drawn as the standard part, with one warning.

const DEFAULT_HULL_ID: String = "hunter"
const DEFAULT_TURRET_ID: String = "smoky"
## Modification levels run M0..M4 for every hull and turret (GARAGE_SPEC §1; M4 since the owner's 2026-10-25 progression).
const MAX_MODIFICATION: int = 4
## The highest modification with models and art of its own: M4 draws M3's (owner 2026-10-25), see [method art_level].
const ART_MAX_MODIFICATION: int = 3
## The 7 hulls and 12 turrets of the catalog. "firebird" is the catalog's name for the
## "flamethrower" folder; TankParts owns that mapping, this list only guards unknown ids.
const HULL_IDS: Array[String] = ["wasp", "hornet", "hunter", "viking", "dictator", "titan", "mammoth"]
const TURRET_IDS: Array[String] = ["smoky", "firebird", "twins", "railgun", "isida", "thunder",
	"hammer", "freeze", "ricochet", "shaft", "vulcan", "striker"]

## Node names inside the two roots.
const BODY_NAME: String = "Body"
## The vulcan's spinning barrel, a surface of its own so the weapon can slide its texture (see
## TankParts.Part.barrel_mesh).
const BARREL_NAME: String = "Barrel"
const TRACK_LEFT_NAME: String = "TrackL"
const TRACK_RIGHT_NAME: String = "TrackR"

## #4c7a3c — the colour a paint falls back to when the catalog entry carries no usable colour.
const DEFAULT_PAINT_COLOR: Color = Color(0.298039, 0.478431, 0.235294, 1.0)
## Hunter M0 (TANK_MODELS.md §3) as (width, height, length) and its mount, used when the model
## files are not on this machine: nothing is drawn, but the numbers stay plausible.
const FALLBACK_HULL_SIZE: Vector3 = Vector3(3.3, 1.485, 5.24)
const FALLBACK_HULL_MOUNT: Vector3 = Vector3(0.0, 1.487, 0.33)
## Smoky M0's height, added above the mount by the same fallback.
const FALLBACK_TURRET_HEIGHT: float = 0.904
## RSC draws the turret 1 cm above the hull's mount marker: `Bike.pypof` puts the turret root at
## `(mount.x, mount.y, mount.z + 1)` source units (`AS/obfuscation/jebucahu/Bike.as:150-152`) — the frame the gun is read
## from (`Tank.gytamy`, `Tank.as:510-513`). × 0.01.
const TURRET_PIVOT_LIFT: float = 0.01

## "kind|id|mod" of every part that could not be loaded, so a missing data folder warns once per
## part instead of once per rebuild (the garage rebuilds on every selection change).
static var _missing_parts: Dictionary[String, bool] = {}


# --- Public API -------------------------------------------------------------------------------


## Catalog hull id, or DEFAULT_HULL_ID for an unknown / empty id.
static func resolve_hull_key(hull_id: String) -> String:
	return hull_id if HULL_IDS.has(hull_id) else DEFAULT_HULL_ID


## Catalog turret id, or DEFAULT_TURRET_ID for an unknown / empty id.
static func resolve_turret_key(turret_id: String) -> String:
	return turret_id if TURRET_IDS.has(turret_id) else DEFAULT_TURRET_ID


## Modification level clamped to the M0..M4 the data has (-1 = "not owned" becomes M0).
static func clamp_modification(level: int) -> int:
	return clampi(level, 0, MAX_MODIFICATION)


## A hull's level clamped to 0..30 (hulls have levels since the owner's rebalance of 2026-11-05; -1 = "not owned" becomes 0).
## Its model is the level's band (TankParts.art_modification).
const HULL_MAX_LEVEL: int = 30


static func clamp_hull_level(level: int) -> int:
	return clampi(level, 0, HULL_MAX_LEVEL)


## The modification whose pictures (garage thumbnails, the modification pips) stand for [param level]: M4 has none of its
## own and shows M3's; the numbers stay [param level]'s. TankParts clamps the meshes the same way.
static func art_level(level: int) -> int:
	return clampi(level, 0, ART_MAX_MODIFICATION)


## The picture (m0..m3) of an item of [param category] at [param level], the same as its model (owner rebalance of
## 2026-11-05, TankParts.art_modification): a turret always M3, a hull its level's band (0..9 M0, 10..19 M1, 20..29 M2,
## 30 M3); anything else (a protection module) [method art_level].
static func art_level_of(category: String, level: int) -> int:
	match category.strip_edges().to_lower():
		"hull":
			return TankParts.art_modification(TankParts.Kind.HULL, level)
		"turret":
			return TankParts.art_modification(TankParts.Kind.TURRET, level)
		_:
			return art_level(level)


## paint.color, or DEFAULT_PAINT_COLOR. The real paint is the colormap TankParts resolves from
## the paint id; this colour is what a paint without a colormap file is built from.
static func body_color(paint: Dictionary) -> Color:
	return _parse_color(paint.get("color"), DEFAULT_PAINT_COLOR)


## "hull|mod|turret|mod|paintId|colour" after the fallbacks: two requests with the same signature
## build exactly the same tank, so the caller can skip the rebuild. The parameters are [method build]'s,
## in the same order. A skinned tank signs with "|skin:<hull skin>:<turret skin>" after it; one without skins signs
## as it always did.
static func signature(hull_id: String, turret_id: String, paint: Dictionary,
		hull_modification: int = 0, turret_modification: int = 0, paint_id: String = "",
		hull_skin: String = "", turret_skin: String = "") -> String:
	var result: String = "%s|%d|%s|%d|%s|%s" % [
		resolve_hull_key(hull_id), clamp_hull_level(hull_modification),
		resolve_turret_key(turret_id), clamp_modification(turret_modification),
		paint_id, body_color(paint).to_html(false)]
	if hull_skin.is_empty() and turret_skin.is_empty():
		return result
	return "%s|skin:%s:%s" % [result, hull_skin, turret_skin]


## Starts the off-thread preparation ([method TankParts.prepare_part], [method TankParts.prepare_colormap]) of every
## part and colour map [method build] would read for this look and is not cached yet; true when all of them are cached
## already. The parameters are [method build]'s. Nothing changes for [method build]: it takes what was prepared and waits
## for what is still being prepared (perf pass, research perf.md C1 — the hull, the turret and the colour map of a tank
## are decoded side by side, or ahead of the frame that builds it).
static func prepare(hull_id: String, turret_id: String, paint: Dictionary, hull_modification: int = 0,
		turret_modification: int = 0, paint_id: String = "", hull_skin: String = "", turret_skin: String = "") -> bool:
	var hull_key: String = resolve_hull_key(hull_id)
	var turret_key: String = resolve_turret_key(turret_id)
	var hull_level: int = clamp_hull_level(hull_modification)
	var turret_level: int = clamp_modification(turret_modification)
	# The standard hull is read with a hull skin too: its box is the collision box ([method build], A-SK-3).
	var hull_ready: bool = TankParts.prepare_part(TankParts.Kind.HULL, hull_key, hull_level)
	if TankParts.is_skin_id(hull_skin):
		hull_ready = TankParts.prepare_part(TankParts.Kind.HULL, hull_key, hull_level, hull_skin) and hull_ready
	var turret_ready: bool = TankParts.prepare_part(TankParts.Kind.TURRET, turret_key, turret_level,
		turret_skin if TankParts.is_skin_id(turret_skin) else "")
	# So is the standard turret with a turret skin: its Box helpers are the weapon-hit boxes ([method build], A-SK-3).
	if TankParts.is_skin_id(turret_skin):
		turret_ready = TankParts.prepare_part(TankParts.Kind.TURRET, turret_key, turret_level) and turret_ready
	var colormap_ready: bool = TankParts.prepare_colormap(paint_id, paint)
	return hull_ready and turret_ready and colormap_ready


## Clears both roots and rebuilds the tank. [param hull_id] / [param turret_id] are catalog ids
## (unknown or empty ids fall back to hunter / smoky), the two modification levels are the ones the
## player owns (M0..M3; anything outside is clamped), and [param paint] is the catalog paint object
## {color, accent} of the paint named by [param paint_id] — the id picks the colour map, the object
## is only the fallback colour for a paint that has no map file. [param hull_skin] / [param turret_skin] are the
## mounted skins' ids ("" = the standard look; see "SKINS" in the header).
##
## Returns, all in metres and hull-local:
## [codeblock]
## {
##     "hull_key": String, "turret_key": String,          # after the unknown-id fallback
##     "hull_modification": int, "turret_modification": int,
##     "hull_skin": String, "turret_skin": String,        # the skins DRAWN ("" = the standard part)
##     "size": Vector3,                                   # hull box (x width, y height, z length) of the
##                                                        # owned modification, whatever skin is drawn
##     "width": float, "height": float, "length": float,  # the same numbers, separately
##     "hull_top": float,                                 # where the turret sits = mount.y
##     "mount": Vector3,                                  # the hull's turret mount marker; turret_root is
##                                                        # TURRET_PIVOT_LIFT above it
##     "hull_centre": Vector3,                            # the DRAWN hull's bounds centre (the battle
##                                                        # centres the hull on it, Tank.as:538-545)
##     "bounds": AABB,                                    # whole tank, turret at yaw 0 (framing)
##     "track_uv_per_metre": float,                       # track scroll per metre driven
##     "track_half_width": float,                         # |x| of a track's centre line
##     "turret_hit_boxes": Array[Transform3D],            # the OWNED turret's weapon-hit boxes, turret-local
##     "turret_hit_box_sizes": PackedVector3Array,        # (TankParts.Part.hit_box_*), and their full sizes
##     "built": bool,                                     # false = the model files are missing
## }
## [/codeblock]
static func build(hull_root: Node3D, turret_root: Node3D, hull_id: String, turret_id: String,
		paint: Dictionary, hull_modification: int = 0, turret_modification: int = 0,
		paint_id: String = "", hull_skin: String = "", turret_skin: String = "") -> Dictionary:
	var hull_key: String = resolve_hull_key(hull_id)
	var turret_key: String = resolve_turret_key(turret_id)
	var hull_level: int = clamp_hull_level(hull_modification)
	var turret_level: int = clamp_modification(turret_modification)

	_clear_children(hull_root)
	_clear_children(turret_root)

	var colormap: Texture2D = TankParts.get_colormap(paint_id, paint)
	var hull_part: TankParts.Part = _part(TankParts.Kind.HULL, hull_key, hull_level, hull_skin)
	var turret_part: TankParts.Part = _part(TankParts.Kind.TURRET, turret_key, turret_level, turret_skin)
	var has_hull: bool = _fill_root(hull_root, hull_part, colormap)
	var has_turret: bool = _fill_root(turret_root, turret_part, colormap)

	# Part.bounds is the measured local box of the whole object (a hull's tracks included), so the
	# fallbacks below are only reached when the model files are not on this machine.
	var hull_bounds: AABB = AABB(Vector3(-FALLBACK_HULL_SIZE.x * 0.5, 0.0, -FALLBACK_HULL_SIZE.z * 0.5),
		FALLBACK_HULL_SIZE)
	var mount: Vector3 = FALLBACK_HULL_MOUNT
	if hull_part != null:
		hull_bounds = hull_part.bounds
		mount = hull_part.mount
	# The hull box the collision is made from is the owned modification's, whatever skin is drawn (ASSUMPTION A-SK-3:
	# "the collision box, mass and every number stay those of the owned modification", rule S1) — `dictator_xt` draws the
	# larger m3 mesh on every Dictator. The mount stays the drawn mesh's marker.
	var collision_bounds: AABB = hull_bounds
	if hull_part != null and not hull_part.skin_id.is_empty():
		var owned_hull: TankParts.Part = _part(TankParts.Kind.HULL, hull_key, hull_level)
		if owned_hull != null:
			collision_bounds = owned_hull.bounds
	turret_root.position = mount + Vector3(0.0, TURRET_PIVOT_LIFT, 0.0)
	var turret_bounds: AABB = AABB(Vector3.ZERO, Vector3(0.0, FALLBACK_TURRET_HEIGHT, 0.0))
	if turret_part != null:
		turret_bounds = turret_part.bounds
	# The turret mesh is modelled around its own yaw axis, so its bounds move with the turret root.
	var bounds: AABB = hull_bounds.merge(AABB(turret_bounds.position + turret_root.position, turret_bounds.size))

	# The turret's own markers, handed on so a weapon never has to re-open the part: the `muzzle*`
	# shot origins in %TurretRoot-local metres, sorted by object name (TankParts fills them at
	# :369-380, docs/TANK_MODELS.md §1), and the `fmnt` flag mount beside them. Copied, because
	# TankParts caches its parts and a caller that sorted or cleared this array in place would
	# corrupt every later build of the same turret.
	var muzzles: Array[Vector3] = []
	var flag_mount: Vector3 = Vector3.ZERO
	var laser: Vector3 = Vector3.ZERO
	var has_laser: bool = false
	if turret_part != null:
		muzzles = turret_part.muzzles.duplicate()
		flag_mount = turret_part.flag_mount
		# The Striker's sight beam starts at its `laser` marker (TankParts.Part.laser); no other turret names one.
		laser = turret_part.laser
		has_laser = turret_part.has_laser
	# The weapon-hit boxes are the OWNED modification's, whatever skin is drawn (ASSUMPTION A-SK-3, as the hull box above).
	var hit_part: TankParts.Part = turret_part
	if turret_part != null and not turret_part.skin_id.is_empty():
		hit_part = _part(TankParts.Kind.TURRET, turret_key, turret_level)

	return {
		"hull_key": hull_key,
		"turret_key": turret_key,
		"hull_modification": hull_level,
		"turret_modification": turret_level,
		"hull_skin": hull_part.skin_id if hull_part != null else "",
		"turret_skin": turret_part.skin_id if turret_part != null else "",
		"size": collision_bounds.size,
		"width": collision_bounds.size.x,
		"height": collision_bounds.size.y,
		"length": collision_bounds.size.z,
		"hull_top": mount.y,
		"mount": mount,
		"hull_centre": hull_bounds.get_center(),
		"bounds": bounds,
		"track_uv_per_metre": hull_part.track_uv_per_metre if hull_part != null else 0.0,
		"track_half_width": _track_half_width(hull_part),
		"muzzles": muzzles,
		"flag_mount": flag_mount,
		"laser": laser,
		"has_laser": has_laser,
		"turret_hit_boxes": hit_part.hit_box_transforms.duplicate() if hit_part != null else [],
		"turret_hit_box_sizes": hit_part.hit_box_sizes.duplicate() if hit_part != null else PackedVector3Array(),
		"built": has_hull and has_turret,
	}


## Half the distance between the two tracks' centre lines, metres: the lever arm a yaw rate turns
## into a difference between the two track speeds (PHYSICS_SPEC has no such number — it is measured
## from the meshes, the mean |x| of the two track boxes' centres). 0 when the hull has no tracks.
static func _track_half_width(hull_part: TankParts.Part) -> float:
	if hull_part == null or not hull_part.has_tracks():
		return 0.0
	var total: float = 0.0
	for track_mesh: ArrayMesh in hull_part.track_meshes:
		if track_mesh == null:
			return 0.0
		total += absf(track_mesh.get_aabb().get_center().x)
	return total / float(hull_part.track_meshes.size())


# --- Building ---------------------------------------------------------------------------------


## TankParts.get_part() with one warning per part that cannot be loaded (a missing or moved data
## folder is worth a line in the log, but only the first time). A skin that has no usable package — or an id that is no
## skin id at all — falls back to the standard part, with the same one-time warning
## (docs/GARAGE_2017_2019_SPEC.md §4.4 item 4).
static func _part(kind: TankParts.Kind, item_id: String, modification: int, skin_id: String = "") -> TankParts.Part:
	if not skin_id.is_empty():
		var skin_part: TankParts.Part = TankParts.get_part(kind, item_id, modification, skin_id) \
			if TankParts.is_skin_id(skin_id) else null
		if skin_part != null:
			return skin_part
		var skin_key: String = "%d|%s|%s" % [int(kind), item_id, skin_id]
		if not _missing_parts.has(skin_key):
			_missing_parts[skin_key] = true
			push_warning("TankModel: no skin '%s' for %s (docs/GARAGE_2017_2019_SPEC.md §4.4); the standard look is drawn." % [skin_id, item_id])
	var part: TankParts.Part = TankParts.get_part(kind, item_id, modification)
	if part != null:
		return part
	var key: String = "%d|%s|%d" % [int(kind), item_id, modification]
	if not _missing_parts.has(key):
		_missing_parts[key] = true
		push_warning("TankModel: no model for %s m%d (see docs/TANK_MODELS.md §1); it is not drawn." % [item_id, modification])
	return null


## Adds the part's body and track meshes under [param root]; false when there was nothing to draw
## (no such model on this machine).
static func _fill_root(root: Node3D, part: TankParts.Part, colormap: Texture2D) -> bool:
	if part == null:
		return false
	var body_mesh: Mesh = part.body_mesh
	if body_mesh != null:
		_add_mesh(root, body_mesh, TankParts.make_paint_material(part, colormap), BODY_NAME)
	if part.barrel_mesh != null:
		_add_mesh(root, part.barrel_mesh, TankParts.make_barrel_material(part, colormap), BARREL_NAME)
	var track_material: ShaderMaterial = null
	var index: int = -1
	for track_mesh: ArrayMesh in part.track_meshes:
		index += 1
		if track_mesh == null:
			continue
		if track_material == null:
			track_material = TankParts.make_track_material(part)
		_add_mesh(root, track_mesh, track_material, _track_name(index))
	return root.get_child_count() > 0


## TRACK_LEFT_NAME / TRACK_RIGHT_NAME for the documented [left, right] order, numbered beyond it.
static func _track_name(index: int) -> String:
	match index:
		0:
			return TRACK_LEFT_NAME
		1:
			return TRACK_RIGHT_NAME
		_:
			return "Track%d" % index


static func _add_mesh(parent: Node3D, mesh: Mesh, material: Material, node_name: String) -> void:
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = mesh
	# The meshes and materials are cached and shared by every tank, so the instance may never own
	# them: material_override + set_instance_shader_parameter keep one copy for the whole game.
	instance.material_override = material
	parent.add_child(instance)


static func _clear_children(parent: Node3D) -> void:
	# remove_child() first so the next build never sees the old meshes; queue_free() alone would
	# keep them as children until the end of the frame.
	for child: Node in parent.get_children():
		parent.remove_child(child)
		child.queue_free()


## paint.color / paint.accent as a Color: only a valid HTML colour string is accepted
## ("#7b3fe4", "7b3fe4", "#rgb", with or without alpha); anything else yields [param fallback].
static func _parse_color(value: Variant, fallback: Color) -> Color:
	if value is String:
		var html: String = value
		if Color.html_is_valid(html):
			return Color.html(html)
	return fallback
