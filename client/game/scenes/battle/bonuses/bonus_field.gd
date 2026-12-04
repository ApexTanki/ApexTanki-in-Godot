class_name BonusField
extends Node3D
## Every drop zone of one OFFLINE battle (docs/DROP_ZONES_SPEC.md §2) — the dev tools' preview. Online the supply crates
## and the gold box are the server's and [ServerBonusField] draws them (docs/SUPPLIES_SPEC.md §4.5, D2; owner request of
## 2026-09-24: TankiVerse parity); this field is not built there. Its zones drop nothing on their own
## ([method drop_all_now] and the gold hook below are how a tool drops, D3).
##
## Built by [BattleScreen] once the map is up. It reads the bonus regions MapLoader put in the
## `tanki_bonus_regions` group, keeps the ones the battle's own mode allows, and gives each of them
## a [BonusDropZone]. From then on it only relays: a zone reports the crate a tank drove into, the
## field plays the original pickup sound where it stood and passes the kind on to the battle screen,
## which is the one place that knows what a supply does.
##
## Why the mode filter matters: the map data marks each region with the modes it belongs to, and
## every map uses that — Arena alone has four regions that exist only in control-point battles. A
## field that ignored it would drop bonuses in places a deathmatch never has them.
##
## [b]Gold zones.[/b] A region that lists the gold kind also gets a gold zone of its own
## ([method BonusDropZone.is_server_driven]): its icon hidden, no timer. On the map XML these are the
## regions that list `gold` (FlashTanki's own type; the old XML's crystal spellings are gone). Nothing in the
## battle drops a gold box on its own any more (owner request of 2026-09-24: TankiVerse parity,
## DECISIONS X1/X2). In an online battle the SERVER drops it and [ServerBonusField] draws it, with gold
## zones of its own (see [method setup]'s `include_gold_zones`); the hook here — [method gold_zones],
## [method show_gold_zone_icon] and [method drop_gold_box] — serves the offline tools
## ([method drop_all_now], tools/bonus_check.gd).

## A tank took a bonus. [param at_position] is where the crate stood, for whatever the screen wants
## to show there.
signal bonus_taken(bonus_type: String, at_position: Vector3)

## `Sound3D.create`'s baseVolume for the pickup sound (`BattlefieldModel.as:474`):
## `Sound3D.create(bonusTakenSound, SoundOptions.nearRadius, SoundOptions.farRadius,
## SoundOptions.farDelimiter, 0.5)` — the DEFAULT curve, [BattleAudio]'s own
## `NEAR_RADIUS_METRES`/`FAR_RADIUS_METRES`/`FAR_DELIMITER`, just quieter than a weapon's baseVolume
## of 1. Two invented numbers, a `volume_db` and a `max_distance` fitted to nothing, sat here before
## this: [method _play_pickup_sound] played a raw [AudioStreamPlayer3D] instead of going through
## [BattleAudio], the way every other sound in the battle does (owner-reported symptom, 2026-09-21:
## "this [camera-pitch] problem is on other objects across the whole map too" — see
## [method _play_pickup_sound]'s doc for the mechanism).
const PICKUP_BASE_VOLUME: float = 0.5
## Zone seeds are derived from this and the zone's index, so a battle with a fixed spawn_seed drops
## its bonuses at the same times on every run (tools/bonus_check.gd relies on it).
const ZONE_SEED_STRIDE: int = 7919

## Two regions that land this close to each other become ONE zone (horizontal metres, with their
## floors within MERGE_HEIGHT of each other).
##
## The map data stacks regions on purpose: they are the alternatives the original server picked
## between, so the same patch of ground carries several. Arena's centre platform alone has four —
## two identical crystal entries, a crystal-or-gold and a health, i.e. three gold regions and a
## health one now that no crystal box exists — and two more of its corners carry two each. Drawn as
## they are, that is four icons z-fighting in one place and four crates landing on each other.
## Folded together it is what the data means: one spot where a bonus appears, of one of the kinds
## listed for it. The distance is the icon's own width, so two zones that stay apart never overlap
## their icons either. Gold zones fold only into gold zones and supply zones only into supply zones:
## the two are separate lists in the reference (MapsLoaderService.java:158-189), and a gold icon the
## server shows must not repaint the supply icon of the same spot.
const MERGE_DISTANCE: float = BonusDropZone.DECAL_SIZE
## …and only when their floors are within this much, so a zone on a roof never swallows the one on
## the ground under it.
const MERGE_HEIGHT: float = 3.0

var _zones: Array[BonusDropZone] = []
## Regions the map named with a kind this build has no art for, counted for one warning.
var _unknown_types: PackedStringArray = PackedStringArray()
## Zones that were folded into an existing one (see MERGE_DISTANCE). zones + this is the number of
## zones the active regions ask for — one per region for its supply kinds and one for its gold —
## which is the invariant tools/bonus_check.gd asserts.
var _merged_regions: int = 0
var _is_running: bool = true


## Builds the field for [param map_root]'s regions. [param mode] is the battle's mode ("DM", "TDM",
## "CTF", "CP"); an empty mode keeps every region, which is what the map preview tools want.
## [param include_gold_zones] false builds the supply zones only: in an online battle the gold box is the server's and
## [ServerBonusField] builds its gold zones itself, straight from the regions the server names (with no mode filter and
## no merging, as the reference walks its gold regions, MapsLoaderService.java:158-188) — docs/DROP_ZONES_SPEC.md
## "Gold box". The offline tools keep the gold zones and the hook below.
## Returns the number of zones built.
func setup(map_root: Node3D, mode: String, rng_seed: int, include_gold_zones: bool = true) -> int:
	for zone: BonusDropZone in _zones:
		if is_instance_valid(zone):
			zone.queue_free()
	_zones.clear()
	_unknown_types = PackedStringArray()
	_merged_regions = 0
	if map_root == null or not is_instance_valid(map_root) or not is_inside_tree():
		return 0
	var wanted_mode: String = mode.strip_edges().to_upper()
	var index: int = 0
	for node: Node in get_tree().get_nodes_in_group(MapLoader.GROUP_BONUS_REGIONS):
		if not (node is Node3D) or not map_root.is_ancestor_of(node):
			continue
		var region: Node3D = node
		if not _mode_allows(region, wanted_mode):
			continue
		_note_unknown_types(region)
		# The supply zone first, then the gold one: the same region can be both (class doc).
		for server_driven: bool in [false, true]:
			if server_driven and not include_gold_zones:
				continue
			var zone: BonusDropZone = BonusDropZone.create(region, rng_seed + index * ZONE_SEED_STRIDE,
				BonusDropZone.KIND_FILTER_GOLD if server_driven else BonusDropZone.KIND_FILTER_SUPPLY)
			if zone == null:
				continue
			index += 1
			# Added first: the zone finds its own floor in _ready(), and where that floor is decides
			# whether it is a place of its own or another entry for one that already exists.
			add_child(zone)
			var existing: BonusDropZone = _zone_sharing_spot(zone)
			if existing != null:
				var _added: int = existing.merge_types(zone.get_types())
				zone.queue_free()
				_merged_regions += 1
				continue
			zone.bonus_taken.connect(_on_zone_bonus_taken)
			_zones.append(zone)
	if not _unknown_types.is_empty():
		push_warning("BonusField: the map names bonus kinds this build has no art for: %s" % ", ".join(_unknown_types))
	_warm_crates()
	return _zones.size()


func get_zones() -> Array[BonusDropZone]:
	return _zones


## Active regions that were folded into a zone that already stood there (see MERGE_DISTANCE).
func get_merged_region_count() -> int:
	return _merged_regions


## A zone whose landing spot [param candidate] shares, or null. A zone with no floor at all is never
## merged into: it has no spot to share.
func _zone_sharing_spot(candidate: BonusDropZone) -> BonusDropZone:
	if not candidate.has_ground():
		return null
	var point: Vector3 = candidate.get_drop_point()
	for zone: BonusDropZone in _zones:
		if not zone.has_ground() or zone.is_server_driven() != candidate.is_server_driven():
			continue
		var other: Vector3 = zone.get_drop_point()
		if absf(other.y - point.y) > MERGE_HEIGHT:
			continue
		if Vector2(other.x - point.x, other.z - point.z).length() <= MERGE_DISTANCE:
			return zone
	return null


## Drops a crate in every zone at once, the gold zones included (dev tools: no zone drops on its own).
func drop_all_now() -> void:
	for zone: BonusDropZone in _zones:
		if is_instance_valid(zone):
			zone.drop_now()


# --- Gold box hook (DECISIONS X2: driven by the server in a later port) ---------------------------


## The gold zones in map order — the order the reference walks its gold regions in when it looks for
## the first free one (`getSpawnPos`, BonusesSpawnService.java:130-154). Empty on a map without one.
func gold_zones() -> Array[BonusDropZone]:
	var golds: Array[BonusDropZone] = []
	for zone: BonusDropZone in _zones:
		if is_instance_valid(zone) and zone.is_server_driven():
			golds.append(zone)
	return golds


## Shows or hides [param zone]'s gold icon: on from the gold box's announcement, off at its pickup
## (see [method BonusDropZone.set_icon_visible]). Ignored for a zone that is not one of this field's
## gold zones.
func show_gold_zone_icon(zone: BonusDropZone, visible_now: bool) -> void:
	if zone == null or not is_instance_valid(zone) or not _zones.has(zone) or not zone.is_server_driven():
		return
	zone.set_icon_visible(visible_now)


## Drops the gold box into [param zone] now, released from [param release_height] (world metres;
## NAN = the region's own centre, see [method BonusDropZone.drop_now]). Returns the box, or null when
## the zone is not a gold zone of this field, has no floor, or already has a box out. It is taken the
## way every crate is ([signal bonus_taken]) and the zone hides its icon when it goes.
func drop_gold_box(zone: BonusDropZone, release_height: float = NAN) -> BonusBox:
	if zone == null or not is_instance_valid(zone) or not _zones.has(zone) or not zone.is_server_driven():
		return null
	if zone.get_bonus() != null:
		return null
	zone.drop_now(release_height)
	return zone.get_bonus()


## Freezes or resumes every zone for loading, teardown, or offline tools.
## Multiplayer dialogs leave the field running so crate motion and lifetimes keep advancing.
func set_running(running: bool) -> void:
	if _is_running == running:
		return
	_is_running = running
	for zone: BonusDropZone in _zones:
		if is_instance_valid(zone):
			zone.set_running(running)


func is_running() -> bool:
	return _is_running


# --- Internals ------------------------------------------------------------------------------------


## A region with no `modes` at all is active in every mode, and so is every region when the caller
## names no mode.
static func _mode_allows(region: Node3D, wanted_mode: String) -> bool:
	if wanted_mode.is_empty():
		return true
	var modes: PackedStringArray = region.get_meta(&"modes", PackedStringArray())
	return modes.is_empty() or modes.has(wanted_mode)


## Loads the crate of every kind this battle's zones can drop, now, while the map is still loading.
## A classic HD crate decodes and compresses a 2048 px texture (about a tenth of a second, see
## [method BonusAssets._get_hd_texture]); left to the first drop, that would be a hitch in the middle
## of the battle the first time each kind appears. [BonusAssets] caches the result, so the crates
## built later get the same mesh.
func _warm_crates() -> void:
	var warmed: Dictionary = {}
	for zone: BonusDropZone in _zones:
		for bonus_type: String in zone.get_types():
			if warmed.has(bonus_type):
				continue
			warmed[bonus_type] = true
			var _mesh: ArrayMesh = BonusAssets.box_mesh(bonus_type)


func _note_unknown_types(region: Node3D) -> void:
	for bonus_type: Variant in region.get_meta(&"types", PackedStringArray()):
		var name_lower: String = String(bonus_type).strip_edges().to_lower()
		if not name_lower.is_empty() and not BonusAssets.has_type(name_lower) and not _unknown_types.has(name_lower):
			_unknown_types.append(name_lower)


## The original's bonus.mp3 at the crate's own place, one shot per pickup, ported through
## [BattleAudio] like every other sound in the battle (`BattlefieldModel.as:474`, quoted above).
##
## [b]It used to be a raw [AudioStreamPlayer3D][/b] instead, with Godot's own `attenuation_model`
## left at its default rather than disabled — which reads distance from whatever Godot's built-in
## audio listener is, and with no [AudioListener3D] in the battle that is the current [Camera3D].
## [BattleAudio]'s own listener bug (`docs/BATTLE_AUDIO_SPEC.md` §1a: the chase camera sits anywhere
## from about 5.6 m to about 32 m behind the tank depending on pitch alone) therefore also reached
## the pickup sound, by a second route that fixing [method BattleAudio._rank] did not touch. Routing
## it through [method BattleAudio.play] fixes it the same way every other sound was fixed, because
## it is now measured from [method PlayerTank.get_audio_listener_position] like everything else, and
## it picks up the shared voice budget (BattleAudio.MAX_SOUNDS_3D, 21 slots) and the default 10 m / 50 m falloff curve for free.
func _play_pickup_sound(at_position: Vector3) -> void:
	var stream: AudioStreamMP3 = BonusAssets.pickup_sound()
	if stream == null:
		return
	BattleAudio.play(self, stream, at_position, PICKUP_BASE_VOLUME)


func _on_zone_bonus_taken(bonus_type: String, at_position: Vector3) -> void:
	_play_pickup_sound(at_position)
	bonus_taken.emit(bonus_type, at_position)
