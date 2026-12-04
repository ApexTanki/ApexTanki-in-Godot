class_name BonusDropZone
extends Node3D
## One drop zone: the marked patch of ground under a map's bonus region, and the crates that fall
## into it (docs/DROP_ZONES_SPEC.md §2).
##
## The map data already carries the regions — MapLoader builds a `Collectibles/Bonus_<n>` node per
## entry of the JSON's `bonuses` array, with the kinds, the modes and the region's extents on it
## (docs/MAP_LOADER.md). A region is a **box in the air**, typically 5 m
## across and 15 m up; this node turns it into something the player can see and use:
##
##   * a ray straight down from the region finds the floor under it — the map's own collision, the
##     same bodies the tank drives on;
##   * a [Decal] paints the kind's icon (the `regions/*.png` of the original client) flat on that
##     floor, so it follows a slope and slides over whatever props are there;
##   * a crate dropped into it parachutes down onto the icon.
##
## [b]Nothing drops on a clock of its own[/b] (docs/SUPPLIES_SPEC.md §4.5, D2/D3; owner request of 2026-09-24:
## TankiVerse parity). The reference's server rolls every crate — every 5 s, 50 %, a kind and 0..3 crates into the first
## free regions of that kind (BonusesSpawnService.java:68-154) — so online the SERVER drops them and [ServerBonusField]
## draws them in these zones ([method drop_now] with the server's release height and kind). The offline preview's
## [BonusField] zones drop only when a tool tells them to ([method BonusField.drop_all_now]). The invented intervals,
## first-drop share and kind weights that stood here are gone.
##
## A zone with no floor under it (a region over a hole, or a map with no collision at all) keeps its
## decal hidden and never drops: a crate that fell for ever would be worse than none.
##
## [b]Two kinds of zone[/b] ([method create]'s `kind_filter`). A SUPPLY zone shows its icon for good — the reference's
## `displayAllDroppzones` paints every supply region at spawn and never removes one (BonusesSpawnService.java:262-342) —
## drawn for the region's FIRST supply kind (ASSUMPTION for a region that lists several; the reference stacks one decal
## per kind, and no Garadoki region lists two). A GOLD zone ([method BonusAssets.is_server_driven]) keeps its icon
## HIDDEN until [method set_icon_visible]: the gold box's server announces it, paints the gold icon, and drops it 28 s
## later into the first free gold region (DECISIONS X1/X2, BonusesSpawnService.java:199-217); the icon goes away on the
## pickup (BonusTakeModel.java:55) and after an expiry (the reference leaves it on the ground there, a bug not copied:
## DECISIONS P3). It comes and goes by a [constant GOLD_ZONE_FADE_SECONDS] fade, not in one frame (owner-directed).

## A tank took this zone's bonus. Carried up to [BonusField], which applies it.
signal bonus_taken(bonus_type: String, at_position: Vector3)

## How far down the ray looks for a floor, in metres, measured from the top of the region.
const GROUND_PROBE_DEPTH: float = 400.0
## The map's collision layer (MapLoader.collision_layer, battle.tscn leaves it at 1).
const MAP_COLLISION_LAYER: int = 1
## The floor is looked for at the region's centre first and then, when that misses, on rings inside
## the region's own footprint — these fractions of its half-extents, GROUND_PROBE_SPOKES points each.
##
## This is not defensive padding: a region is a volume five metres across and the map's collision is
## a grid of primitives, so its exact centre can sit on a seam between two of them or over a genuine
## gap. Measured on Arena, two of its nineteen regions do (the corner at Tanki −1000/−1000, which
## carries a gold box and a double damage); every other map's regions hit on the centre ray. The
## crate is then released over the point that DID find a floor, so it still lands inside its own
## region and on the icon.
const GROUND_PROBE_RINGS: Array[float] = [0.4, 0.8]
const GROUND_PROBE_SPOKES: int = 8
## How far up the zone looks for something over the region before it releases a crate, in metres.
##
## This is the original's `BattleBonus.isUnderCeil()`, and it is the ONE thing that decides whether a
## bonus comes down under a canopy or grows straight out of the ground: a region with a roof over it
## has no room for a parachute. The map data's own `parachute` flag plays no part in it — the
## original client never reads one — so this zone does not either.
const CEILING_PROBE_HEIGHT: float = 400.0
## The decal box reaches this far above and below the floor, so it still projects onto a kerb or a
## gentle slope without bleeding onto the wall of a building next to it.
const DECAL_VERTICAL_REACH: float = 1.2
## The icon is drawn this many metres across — **one size for every zone, whatever its region
## measures**. The owner asked for that on 2026-09-18 after seeing two sizes side by side on one
## walkway, and picked the smaller of the two.
##
## It was taken from the region's own footprint before, clamped to 4..7 m, which is what produced
## the two sizes: counted over all 167 map files, 1 674 regions are 5 m across but 1 013 are 10 m,
## 307 are 15 m and a tail runs to 50 m, so every large one came out at the 7 m clamp next to its
## 5 m neighbours. 5 m is both the size the owner circled and the footprint most of the data
## actually has.
const DECAL_SIZE: float = 5.0
## How strongly the icon replaces the ground's own colour (1 = fully).
const DECAL_ALBEDO_MIX: float = 1.0
## The decal fades out this far away, so a map full of zones does not cost a decal draw each at the
## far end of the field. 0 would disable the fade.
const DECAL_FADE_BEGIN: float = 90.0
const DECAL_FADE_LENGTH: float = 30.0
## OWNER-DIRECTED (2026-10-07; the reference shows and removes the gold icon in one frame, `create_graffiti` /
## `remove_graffiti`, BonusesSpawnService.java:231-234, BonusTakeModel.java:55): a gold zone's marking fades in over this
## many seconds at the announcement and out over the same time at the pickup, the expiry or the removal. It is the time a
## full fade takes; a fade that is reversed half way takes the rest of the way back. The box falls 28 s after its
## announcement (server GoldBoxService.AnnounceToDropMs), so the fade-in is long over before it lands. (A player who joins
## in the last 3 s before the drop sees the fade-in start at the join and the box land over a part-faded marking.)
const GOLD_ZONE_FADE_SECONDS: float = 3.0

## [method create]'s two kind filters: the four supply crates, or the gold box.
const KIND_FILTER_SUPPLY: String = "supply"
const KIND_FILTER_GOLD: String = "gold"

## Kinds this zone may drop, in map order; only kinds BonusAssets knows are kept.
var _types: PackedStringArray = PackedStringArray()
## Game modes the region is active in ("" list = every mode).
var _modes: PackedStringArray = PackedStringArray()
## Region centre in world metres — the point a crate is released from.
var _release_point: Vector3 = Vector3.ZERO
## The region's own extents in metres (MapLoader's `size` meta).
var _region_size: Vector3 = Vector3.ZERO

var _ground_height: float = 0.0
## The floor's own normal where the ray hit it. A crate lands flush on a slope and rolls onto it, so
## this is carried down to [BonusBox] with every drop.
var _ground_normal: Vector3 = Vector3.UP
## How many crates this zone has released. It is the original's bonus number, and its only use is the
## ten degrees of starting spin each successive bonus gets (BonusBox.START_ANGLE_STEP).
var _drop_count: int = 0
## Horizontal offset from the region centre at which the floor was found; zero for every region
## whose centre ray hit (see GROUND_PROBE_RINGS). The icon and the crate both move by it.
var _ground_offset: Vector3 = Vector3.ZERO
var _has_ground: bool = false
var _decal: Decal = null
## The crate currently in this zone, or null between drops.
var _bonus: BonusBox = null
## The kind the icon shows and a [method drop_now] without a kind drops: the zone's first kind.
var _next_type: String = ""
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _is_running: bool = true
## True for a gold zone: its icon hidden until [method set_icon_visible] (class doc).
var _is_server_driven: bool = false
## Whether the icon may be shown at all. A supply zone's is set once by [method create] (false only for the extra zones
## of a multi-kind region, [ServerBonusField]); a gold zone's follows [method set_icon_visible].
var _is_icon_wanted: bool = true
## How opaque the marking is now (0 = gone, 1 = full), and what it is fading to. A supply zone's is 1 or 0 at once; a
## gold zone's moves by `delta / GOLD_ZONE_FADE_SECONDS` a frame, in [method advance_fade].
var _icon_alpha: float = 0.0
var _fade_target: float = 0.0


## Builds a zone for one of MapLoader's bonus-region nodes. [param kind_filter] picks which of the
## region's kinds it takes: [constant KIND_FILTER_SUPPLY] the supply crates, [constant KIND_FILTER_GOLD]
## the gold box (the kinds [method BonusAssets.is_server_driven] names). The reference files one region
## under every list its kinds name (REF MapsLoaderService.java:158-189), so a region that lists both gets
## both zones. [param only_kind] narrows a supply zone to that one kind (the server's per-kind lists:
## [ServerBonusField] builds one zone per region and kind), and [param show_icon] false keeps a supply
## zone's icon off (the second kind of a multi-kind region, ASSUMPTION A2; every crystal box's own zone, which draws no icon at
## all). [param only_kind] may also be a wire kind no map names ([constant BonusAssets.KIND_CRYSTAL]). Returns null when the region
## names no such kind this build can draw — the caller reports unknown kinds once for the whole map rather
## than per region.
static func create(region: Node3D, rng_seed: int, kind_filter: String = KIND_FILTER_SUPPLY, only_kind: String = "",
		show_icon: bool = true) -> BonusDropZone:
	var server_driven: bool = kind_filter == KIND_FILTER_GOLD
	var types: PackedStringArray = PackedStringArray()
	for bonus_type: Variant in region.get_meta(&"types", PackedStringArray()):
		var name_lower: String = String(bonus_type).strip_edges().to_lower()
		# A wire kind no map names (the crystal box, owner request of 2026-11-04) is taken only when the caller asks for it by name.
		var wanted_wire_kind: bool = name_lower == only_kind and BonusAssets.has_kind(name_lower)
		if not (BonusAssets.has_type(name_lower) or wanted_wire_kind) or types.has(name_lower):
			continue
		if BonusAssets.is_server_driven(name_lower) != server_driven:
			continue
		if not only_kind.is_empty() and name_lower != only_kind:
			continue
		types.append(name_lower)
	if types.is_empty():
		return null
	var zone: BonusDropZone = BonusDropZone.new()
	var region_number: String = String(region.name).trim_prefix("Bonus_")
	zone.name = ("GoldZone_" if server_driven else "Zone_") + region_number
	zone._types = types
	zone._modes = region.get_meta(&"modes", PackedStringArray())
	zone._release_point = region.global_position
	zone._region_size = region.get_meta(&"size", Vector3.ZERO)
	zone._rng.seed = rng_seed
	zone._next_type = types[0]
	zone._is_server_driven = server_driven
	zone._is_icon_wanted = not server_driven and show_icon
	return zone


func _ready() -> void:
	# Nothing to do per frame until a gold zone's marking is fading ([method _refresh_marking] switches it on).
	set_process(false)
	global_position = _release_point
	_find_ground()
	_build_decal()
	_apply_decal_texture()


func _process(delta: float) -> void:
	advance_fade(delta)


# --- Public API -----------------------------------------------------------------------------------


## The kind the icon on the ground shows, and the one a [method drop_now] without a kind drops.
func get_bonus_type() -> String:
	return _next_type


## Every kind this zone's region lists, filtered to the ones this build can draw.
func get_types() -> PackedStringArray:
	return _types


func get_modes() -> PackedStringArray:
	return _modes


func has_ground() -> bool:
	return _has_ground


## Where a crate is released from — the centre of the map's bonus region, in world metres.
func get_release_point() -> Vector3:
	return _release_point


## How far inside its own region the zone had to look before it found a floor, in metres. Zero for
## every region whose centre ray hit (see GROUND_PROBE_RINGS).
func get_ground_offset() -> Vector3:
	return _ground_offset


## Where the icon is painted and where a crate comes to rest, in world metres.
func get_drop_point() -> Vector3:
	return Vector3(_release_point.x + _ground_offset.x, _ground_height, _release_point.z + _ground_offset.z)


## Folds another region's kinds into this zone — see BonusField.MERGE_DISTANCE (the OFFLINE preview's field only;
## online every region keeps a zone of its own, index-aligned with the server, D7). The icon keeps showing the first
## kind. Returns how many kinds were new.
func merge_types(types: PackedStringArray) -> int:
	var added: int = 0
	for bonus_type: String in types:
		if not _types.has(bonus_type):
			_types.append(bonus_type)
			added += 1
	return added


## Floor height the downward ray found, in metres.
func get_ground_height() -> float:
	return _ground_height


## Where the icon is drawn, in metres — the same height when the zone is wired correctly, which is
## what tools/bonus_check.gd compares.
func get_decal_height() -> float:
	return _decal.global_position.y if _decal != null and is_instance_valid(_decal) else NAN


## How wide the icon is drawn, in metres. One number for every zone (DECAL_SIZE); returned from the
## live node so tools/bonus_check.gd measures what is on screen and not the constant.
func get_decal_span() -> float:
	return _decal.size.x if _decal != null and is_instance_valid(_decal) else NAN


## Which visual layers this zone's icon may be painted on (GraphicsSettings.DROP_ZONE_DECAL_CULL_MASK).
func get_decal_cull_mask() -> int:
	return _decal.cull_mask if _decal != null and is_instance_valid(_decal) else 0


## The crate currently in this zone, or null.
func get_bonus() -> BonusBox:
	return _bonus


## True for a gold zone, whose icon shows only while a gold box is announced or out (see the class doc).
func is_server_driven() -> bool:
	return _is_server_driven


## Always NAN: no zone drops a crate on a clock of its own any more (see the class doc). Kept for the tools that assert
## exactly that (tools/bonus_check.gd).
func get_next_drop_in() -> float:
	return NAN


## Shows or hides the zone's icon. A supply zone always shows its icon and ignores a request to hide
## it; this is a gold zone's switch — on at the gold box's announcement, off at its pickup (REF
## `create_graffiti;droppzone_gold` BonusesSpawnService.java:231-234, `remove_graffiti`
## BonusTakeModel.java:55). A zone with no floor has nothing to show it on. The marking does not switch at once: it fades
## in or out over [constant GOLD_ZONE_FADE_SECONDS], from the opacity it has reached (a reversed fade neither pops nor
## starts again from zero or one). [method is_icon_visible] answers for the switch at once.
func set_icon_visible(visible_now: bool) -> void:
	if not _is_server_driven:
		return
	_is_icon_wanted = visible_now
	_refresh_marking()


## Whether the zone's icon is switched on — the answer the last [method set_icon_visible] gave, at once: true from the
## announcement through the fade-in and the hold, false from the moment the pickup, the expiry or the removal asked for it
## gone, although the marking is still fading out for [constant GOLD_ZONE_FADE_SECONDS]. False for a zone with no floor.
## [method get_icon_alpha] says how much of it is on the ground.
func is_icon_visible() -> bool:
	return _decal != null and is_instance_valid(_decal) and _has_ground and _decal.texture_albedo != null and _is_icon_wanted


## How opaque the marking is now, 0..1: 1 for a supply zone's icon, the fade's progress for a gold zone's.
func get_icon_alpha() -> float:
	return _icon_alpha


## Moves a gold zone's fade on by [param delta] seconds — [method _process] does it every frame while a fade runs; a tool
## may drive it by hand to read the opacity at a known time (switch [method Node.set_process] off first). The step is
## `delta / GOLD_ZONE_FADE_SECONDS` of the full range, so a fade takes the same time at any frame rate.
func advance_fade(delta: float) -> void:
	if _decal == null or not is_instance_valid(_decal):
		return
	_icon_alpha = move_toward(_icon_alpha, _fade_target, maxf(delta, 0.0) / GOLD_ZONE_FADE_SECONDS)
	_apply_alpha()
	if _icon_alpha == _fade_target:
		set_process(false)


## Ends the fade now: the marking is at the opacity it was fading to. For the dev tools that take a picture straight after
## switching an icon on.
func finish_fade() -> void:
	if _decal == null or not is_instance_valid(_decal):
		return
	_icon_alpha = _fade_target
	_apply_alpha()
	set_process(false)


## Drops a crate now. Ignored while one is already out or while the zone has no floor under it.
## [param release_height] is the world height to release from; NAN (the default) is the region's own
## centre (the offline preview). Online the server sends it: 20 m over the TOP of the region, for a
## supply crate and the gold box alike (`getSpawnPostiton` / `getSpawnPostitonGold`,
## BonusesSpawnService.java:436-450). [param kind] is the crate's kind — the server's `kind`; "" drops the
## zone's own first kind. A GOLD zone drops what its announcement was: the gold box or, since the owner's request of
## 2026-10-14, the container ([constant BonusAssets.KIND_CONTAINER], DROP_ZONES_SPEC.md §11), same fall, same icon.
func drop_now(release_height: float = NAN, kind: String = "") -> void:
	if not _has_ground or (_bonus != null and is_instance_valid(_bonus)):
		return
	var crate_kind: String = kind if not kind.is_empty() and BonusAssets.has_kind(kind) else _next_type
	var box: BonusBox = BonusBox.create(crate_kind, _drop_count)
	if box == null:
		# No art for a kind that passed has_type().
		return
	_drop_count += 1
	_bonus = box
	box.taken.connect(_on_bonus_taken)
	box.expired.connect(_on_bonus_expired)
	add_child(box)
	var release: Vector3 = _release_point + _ground_offset
	if not is_nan(release_height):
		release.y = release_height
	box.begin_fall(release, _ground_height, not _is_under_ceiling(), _ground_normal)


## Takes the crate out of this zone at once, with no animation, and hides a gold zone's icon — the server's gold box at
## the round's finish (`battleFinish` destroys every bonus, client-main BattlefieldModel.as:519-540; the gold box port,
## docs/DROP_ZONES_SPEC.md "Gold box").
func clear_bonus() -> void:
	if _bonus != null and is_instance_valid(_bonus):
		_bonus.remove_now()
	_bonus = null
	set_icon_visible(false)


## True when something in the map stands directly over the region, which is what the original tests
## before it hangs a crate under a canopy (`BattleBonus.isUnderCeil`). A crate released inside a
## building or under a bridge grows out of the floor instead.
func _is_under_ceiling() -> bool:
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return false
	var from: Vector3 = _release_point + _ground_offset
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		from, from + Vector3.UP * CEILING_PROBE_HEIGHT, MAP_COLLISION_LAYER)
	query.hit_back_faces = true
	return not space.intersect_ray(query).is_empty()


## Freezes (or resumes) the crate that is out (the offline tools).
func set_running(running: bool) -> void:
	_is_running = running
	if _bonus != null and is_instance_valid(_bonus):
		_bonus.set_running(running)


# --- Building -------------------------------------------------------------------------------------


## Straight down from the top of the region onto the map's collision. The region is already well
## above the floor, so the rays start at its own top edge and look GROUND_PROBE_DEPTH further; the
## centre is tried first and the rings of GROUND_PROBE_RINGS only if it misses.
func _find_ground() -> void:
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return
	var reach: Vector2 = Vector2(_region_size.x, _region_size.z) * 0.5
	if _probe_ground(space, Vector3.ZERO):
		return
	for ring: float in GROUND_PROBE_RINGS:
		for spoke: int in GROUND_PROBE_SPOKES:
			var angle: float = TAU * float(spoke) / float(GROUND_PROBE_SPOKES)
			var offset: Vector3 = Vector3(cos(angle) * reach.x * ring, 0.0, sin(angle) * reach.y * ring)
			if _probe_ground(space, offset):
				return


## One downward ray [param offset] metres from the region's centre. Records the floor and the offset
## it was found at, and returns true, or leaves both alone and returns false.
func _probe_ground(space: PhysicsDirectSpaceState3D, offset: Vector3) -> bool:
	var top: Vector3 = _release_point + offset + Vector3.UP * (_region_size.y * 0.5 + 1.0)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		top, top + Vector3.DOWN * GROUND_PROBE_DEPTH, MAP_COLLISION_LAYER)
	query.hit_back_faces = true
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return false
	_ground_height = Vector3(hit["position"]).y
	var normal: Vector3 = Vector3(hit.get("normal", Vector3.UP))
	_ground_normal = normal.normalized() if normal.length_squared() > 0.0 else Vector3.UP
	_ground_offset = offset
	_has_ground = true
	return true


func _build_decal() -> void:
	_decal = Decal.new()
	_decal.name = "Marker"
	_decal.size = Vector3(DECAL_SIZE, DECAL_VERTICAL_REACH * 2.0, DECAL_SIZE)
	_decal.albedo_mix = DECAL_ALBEDO_MIX
	# The map only: never the tank standing on the zone, never the crate standing in it.
	_decal.cull_mask = GraphicsSettings.DROP_ZONE_DECAL_CULL_MASK
	_decal.distance_fade_enabled = true
	_decal.distance_fade_begin = DECAL_FADE_BEGIN
	_decal.distance_fade_length = DECAL_FADE_LENGTH
	# The decal is a child of a node that sits at the region (in the air), so its own offset is what
	# brings it down onto the floor; global_position is read back by get_decal_height().
	_decal.position = _ground_offset + Vector3(0.0, _ground_height - _release_point.y, 0.0)
	_decal.visible = _has_ground
	add_child(_decal)


func _apply_decal_texture() -> void:
	if _decal == null or not is_instance_valid(_decal):
		return
	_decal.texture_albedo = BonusAssets.region_texture(_next_type)
	_refresh_marking()


## Points the marking at its switch: a gold zone fades to full or to nothing from the opacity it has now, and only runs
## [method _process] while it does; a supply zone's icon and a zone with no floor have nothing to fade and change at once.
func _refresh_marking() -> void:
	if _decal == null or not is_instance_valid(_decal):
		return
	_fade_target = 1.0 if is_icon_visible() else 0.0
	if not _is_server_driven or not _has_ground:
		_icon_alpha = _fade_target
		_apply_alpha()
		set_process(false)
		return
	_apply_alpha()
	set_process(_icon_alpha != _fade_target)


## Writes [member _icon_alpha] onto the decal: the whole marking is this one decal, so its opacity is the marking's.
## Fully faded means hidden (not drawn at all).
func _apply_alpha() -> void:
	_decal.modulate = Color(1.0, 1.0, 1.0, _icon_alpha)
	_decal.visible = _icon_alpha > 0.0


# --- The crate's end ------------------------------------------------------------------------------


func _on_bonus_taken(bonus_type: String) -> void:
	var at_position: Vector3 = _bonus.global_position if _bonus != null and is_instance_valid(_bonus) else global_position
	_bonus = null
	# A gold zone's icon goes with its box (REF BonusTakeModel.java:55 `remove_graffiti`); a supply zone's stays.
	set_icon_visible(false)
	bonus_taken.emit(bonus_type, at_position)


func _on_bonus_expired(_bonus_type: String) -> void:
	_bonus = null
	# The reference leaves an expired gold box's icon on the ground; not copied (DECISIONS P3). A supply zone's stays.
	set_icon_visible(false)
