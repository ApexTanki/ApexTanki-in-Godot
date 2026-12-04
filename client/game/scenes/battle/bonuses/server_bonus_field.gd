class_name ServerBonusField
extends Node3D
## The server's gold boxes of one battle, drawn (docs/DROP_ZONES_SPEC.md "Gold box", docs/PROTOCOL.md "Gold box"; owner
## request of 2026-09-24: TankiVerse parity, DECISIONS X2).
##
## Presentation only: the server announces a gold box, drops it 28 s later, and decides who took it
## (Arena.Server GoldBoxService). This node paints the region's gold icon from the announcement
## (`create_graffiti;droppzone_gold`, client-main BattleController.as:826-830), lets the crate fall under its parachute
## from the point the server names (`spawn_bonus`, :572-576), reports a touch by the local tank
## (`attempt_to_take_bonus`, BattlefieldModel.as:486-505), and plays the pickup or the removal the server sends
## (`take_bonus_by` :582-586 → `bonusTaken` :456-480; `remove_bonus` :597-601). It never takes a box on its own, never
## pays anything, and never stops for a dialog: the server's clock does not.
##
## [b]Zones.[/b] Each gold region the server names gets one [BonusDropZone] of its own (gold kind, server-driven), made
## the first time the region is used and kept for the battle — so the icon, the floor probe, the ceiling test and the
## crate are exactly what every other drop zone draws. The region comes from the map's own `Collectibles/Bonus_%03d`
## node of the server's `regionIndex` (MapLoader numbers them in document order, like the server's catalog); when the
## map has no such gold node (a map the client and server disagree on) the zone is built from the box the payload
## carries instead. Unlike [BonusField] there is no merging: the server walks the gold regions that list the battle's mode
## (BonusRegionCatalog.GoldRegions), and the client never needs the filter for them because it only draws the regions the server names.
##
## [b]The siren and the lines[/b] are the notifications' (`battle.notice` gold_soon / gold_dropped / gold_taken,
## BattleNotifications): this node plays no gold sound, so there is never a second siren. It plays the pickup sound at
## the box, which the reference plays for every client (`bonusTakenSound`, BattlefieldModel.as:474).
##
## [b]Supply crates[/b] (docs/SUPPLIES_SPEC.md §4.5; owner request of 2026-09-24: TankiVerse parity, D2 — they were
## client-side before). The server rolls them (every 5 s: 50 %, a kind, 0..3 crates into the first free regions of that
## kind, BonusesSpawnService.java:68-154) and they arrive as ordinary `battle.bonus.*` with the kinds `health`,
## `double_armor`, `double_damage`, `nitro`. With the battle's bonuses on, every map region `Bonus_%03d` that lists a
## supply kind gets its supply zone at [method setup] when its modes include the battle's — no merging, index-aligned with the server's
## catalog (D7), its icon showing from the start and never hidden (`displayAllDroppzones`, :262-342). A crate falls
## under its parachute from the server's point (region centre, 20 m over its top, :436-442), is taken only by the
## server's `battle.bonus.taken` — the pickup sound for everybody, no line (D8) — and its effect reaches the taker as a
## `battle.effect.started {source: "bonus"}` (BattleScreen). A multi-kind region gets one zone per kind (the server's
## per-kind lists), the icon on the first kind's (ASSUMPTION A2).
##
## [b]Containers[/b] (owner request of 2026-10-14, docs/DROP_ZONES_SPEC.md §11) are the GOLD BOX's flow with another box in
## it. When the battle fund triggers a drop the server decides at the announcement, at random, whether it is a gold box or
## a container ([constant KIND_CONTAINER]); `battle.gold.announced` carries the new `kind` field (absent = gold), then 28 s
## later `battle.bonus.spawned` carries it again. So a container is announced, painted on the region's gold zone
## (`<region index>` of [member _zones], icon fading in over 3 s), released from region top + 20 m under its parachute,
## takes the gold zone's icon away at its pickup, expiry or removal, and replays from `battle.bonus.state` — all through the
## gold paths above, with only the box model different. Its take is shown by the pickup animation and `bonus.mp3` for
## everybody and by [signal local_container_taken] for the taker (no crystals travel with it). It is never a supply crate:
## [method _uses_gold_zone] is what keeps it off the supply zones.
##
## [b]Crystal boxes[/b] (owner request of 2026-11-04, the Christmas map: "crystal boxes must fall every 15 seconds in the zones
## outlined in blue … the drop zones must not be visible on the ground … 10 crystals each, not 1000") arrive as ordinary
## `battle.bonus.*` with the kind [constant KIND_CRYSTAL]. The server drops each one at its own random point of a zone and sends
## that point's crate-sized box as the payload's region, so every crystal box gets a zone of its OWN, built from the payload
## ([method _crystal_zone]) and keyed by its bonus id — never the zone of its region index, which holds several boxes at once —
## with no ground icon at all. The zone is freed [constant CRYSTAL_ZONE_FREE_SECONDS] after the box is taken or removed, once its
## pickup or dissolve has played. The taker sees "CRYSTALS +10" through [signal local_crystal_taken]; nobody gets a line.

## The local player took a gold box: the HUD's pickup line shows [param crystals] (the account is credited by the
## server, and the top bar follows its `profile.updated`). Never for a supply crate (D8).
signal local_gold_taken(crystals: int)
## The local player took a container: the HUD's pickup line shows "CONTAINER +1" (the server added one container to
## the garage; no crystals travel with it).
signal local_container_taken()
## The local player took a crystal box (owner request of 2026-11-04): the HUD's pickup line shows [param crystals] (10; the
## account is credited by the server, as for the gold box).
signal local_crystal_taken(crystals: int)

## ASSUMPTION: a refused or unanswered take is asked again after this long while the tank still touches the box — the
## same re-send the CTF flag touch uses (docs/OBJECTIVE_MODES.md §7). The reference asks once and never hears back.
const RETAKE_SECONDS: float = 1.0
## `Sound3D.create(bonusTakenSound, …, 0.5)` (client-main BattlefieldModel.as:474), as [constant BonusField.PICKUP_BASE_VOLUME].
const PICKUP_BASE_VOLUME: float = BonusField.PICKUP_BASE_VOLUME
## Zone seeds, as [constant BonusField.ZONE_SEED_STRIDE]: only the starting spin of a crate reads them.
const ZONE_SEED_STRIDE: int = BonusField.ZONE_SEED_STRIDE

## The wire's gold kind; every other kind is a supply crate, except the container, which shares the gold box's path.
const KIND_GOLD: String = "gold"
## The wire's container kind ([constant BonusAssets.KIND_CONTAINER]): announced, dropped and removed like a gold box.
const KIND_CONTAINER: String = BonusAssets.KIND_CONTAINER
## The wire's crystal kind ([constant BonusAssets.KIND_CRYSTAL]): a zone of its own per box, no icon.
const KIND_CRYSTAL: String = BonusAssets.KIND_CRYSTAL
## How long a crystal box's own zone outlives the box's end: the pickup ([constant BonusPickupEffect.DURATION], 2 s) or the
## dissolve ([constant BonusBox.DISSOLVE_SECONDS], 3 s) plays inside it, so it waits a little longer than either.
const CRYSTAL_ZONE_FREE_SECONDS: float = 5.0

var _map_root: Node3D = null
## region index → its gold [BonusDropZone].
var _zones: Dictionary = {}
## "<region index>|<kind>" → its supply [BonusDropZone] (built at [method setup] for the map's regions, or on first use
## as a stand-in from a payload's box).
var _supply_zones: Dictionary = {}
## bonus id → the crystal box's own [BonusDropZone] (built by [method _crystal_zone], freed after the box ends).
var _crystal_zones: Dictionary = {}
## bonus id → `{ "zone": BonusDropZone, "phase": "pending" | "spawned", "kind": String }`.
var _entries: Dictionary = {}
## Bonus ids this field has seen end (taken or removed): a description that arrives after the end is ignored.
var _gone: Dictionary = {}
## Touched boxes whose take waits for the next pose (the reference's `mandatoryUpdate()` before the take).
var _pending_takes: PackedStringArray = PackedStringArray()
## bonus id → Time.get_ticks_msec() at which its trigger opens again.
var _retake_at: Dictionary = {}
## Sends one `battle.bonus.take` for the bonus id; returns whether it went out ([method setup]).
var _send_take: Callable = Callable()
## Whether the local tank may take a box right now (placed, alive, an active tank).
var _can_take: Callable = Callable()
## Asks the pose stream for a fresh state before the take goes out.
var _request_pose: Callable = Callable()
var _own_player_id: String = ""
var _rng_seed: int = 0
## The battle's `goldDropZones`, its "Goldboxes" On / Off (map settings, owner request of 2026-09-24). Off means no gold
## box at all since the owner request of 2026-09-30, so the server sends such a battle no gold; should one come anyway, its
## region never shows its gold icon — neither at an announcement nor when the crate falls into it. ("Dropzones Off" used to
## keep the box and only hold back the announcement.)
var _gold_drop_zones: bool = true
## The battle's mode (DM, TDM, CTF, CP) or "": a region that lists modes and not this one gets no supply zone, as the server's
## BonusRegionCatalog.SupplyRegions drops nothing into it.
var _battle_mode: String = ""


## Wires the field. [param send_take] (`func(bonus_id: String) -> bool`) sends the request, [param can_take]
## (`func() -> bool`) answers whether the local tank is an active one, [param request_pose] (`func() -> void`) makes the
## pose stream send the tank's state before the take; any of them may be an empty Callable (tools).
## [param bonuses_enabled] (the battle's `bonuses` flag) builds the supply zones and their icons at once; a battle
## without bonuses gets none (the reference's spawner exists only when `!isPaid || inventory`, BattlefieldModel.java:112-115).
## [param gold_drop_zones] (the battle's `goldDropZones`, its "Goldboxes" On / Off) decides whether a gold box's drop zone
## is drawn at all; with Goldboxes Off the server sends no gold, so false only guards against one that arrives anyway.
func setup(map_root: Node3D, own_player_id: String, send_take: Callable = Callable(), can_take: Callable = Callable(),
		request_pose: Callable = Callable(), rng_seed: int = 0, bonuses_enabled: bool = false,
		gold_drop_zones: bool = true, battle_mode: String = "") -> void:
	_map_root = map_root
	_own_player_id = own_player_id
	_send_take = send_take
	_can_take = can_take
	_request_pose = request_pose
	_rng_seed = rng_seed
	_gold_drop_zones = gold_drop_zones
	_battle_mode = battle_mode.strip_edges().to_upper()
	if bonuses_enabled:
		_build_supply_zones()


func _process(_delta: float) -> void:
	if _retake_at.is_empty():
		return
	var now_ms: int = Time.get_ticks_msec()
	for bonus_id: String in _retake_at.keys():
		if now_ms < int(_retake_at[bonus_id]):
			continue
		_retake_at.erase(bonus_id)
		var box: BonusBox = get_box(bonus_id)
		if box != null:
			box.rearm_pickup()


# --- The server's messages ------------------------------------------------------------------------


## "battle.gold.announced": the region's gold icon shows until the box is taken or removed. Nothing falls yet. (With
## Goldboxes off the server sends no gold at all, announcement included; should one arrive anyway, its icon stays hidden.)
## The announcement's `kind` ("gold", or "container" since the owner's request of 2026-10-14; absent = gold) says which box
## will fall; the marking is the same for both.
func apply_announced(payload: Dictionary) -> void:
	var bonus_id: String = str(payload.get("bonusId", ""))
	if bonus_id.is_empty() or _gone.has(bonus_id) or _entries.has(bonus_id):
		return
	var zone: BonusDropZone = _zone_for(payload)
	if zone == null:
		return
	_entries[bonus_id] = {"zone": zone, "phase": "pending", "kind": _kind_of(payload)}
	zone.set_icon_visible(_gold_drop_zones)


## "battle.bonus.spawned": the crate is released at the server's point (20 m over its region's top — the reference's
## `getSpawnPostiton` / `getSpawnPostitonGold`, BonusesSpawnService.java:436-450) and is `ageMs` into its life, always
## under its parachute (D4). A gold box also paints its icon when no announcement was seen (a join after the drop — the
## reference re-sends `create_graffiti` then, :469-485); a supply zone's icon is up already. With Goldboxes off (map
## settings) the server sends no gold box; one that came anyway would fall without its icon.
func apply_spawned(payload: Dictionary) -> void:
	var bonus_id: String = str(payload.get("bonusId", ""))
	if bonus_id.is_empty() or _gone.has(bonus_id):
		return
	var entry: Dictionary = _entries.get(bonus_id, {})
	if str(entry.get("phase", "")) == "spawned":
		return
	var kind: String = _kind_of(payload, str(entry.get("kind", KIND_GOLD)))
	var zone: BonusDropZone = entry.get("zone") if entry.has("zone") else _zone_for(payload)
	if zone == null or not is_instance_valid(zone):
		return
	if zone.get_bonus() != null:
		# One box per region and kind: the server never drops two into one (its region stays in use), so this is a stale
		# box of a round that ended without its removal reaching us.
		zone.clear_bonus()
	zone.set_icon_visible(not _uses_gold_zone(kind) or _gold_drop_zones)
	var position_value: Variant = payload.get("position", Vector3.ZERO)
	var release: Vector3 = position_value if position_value is Vector3 else Vector3.ZERO
	zone.drop_now(release.y, kind)
	var box: BonusBox = zone.get_bonus()
	if box == null:
		push_warning("ServerBonusField: %s %s has no floor to fall on in region %d" % [kind, bonus_id,
			int(payload.get("regionIndex", -1))])
		_entries[bonus_id] = {"zone": zone, "phase": "spawned", "kind": kind}
		return
	box.set_server_driven(bonus_id, float(payload.get("lifetimeMs", 0)) / 1000.0)
	box.fast_forward(float(payload.get("ageMs", 0)) / 1000.0)
	box.touched.connect(_on_box_touched)
	_entries[bonus_id] = {"zone": zone, "phase": "spawned", "kind": kind}


## "battle.bonus.taken": the pickup plays for everybody — the crate rises and fades (BonusPickupEffect), the pickup
## sound at the box (`bonusTaken`, BattlefieldModel.as:456-480) — and a gold icon goes (`remove_graffiti`,
## BonusTakeModel.java:55); a supply zone keeps its icon. Only a gold box of ours shows a line.
func apply_taken(payload: Dictionary) -> void:
	var bonus_id: String = str(payload.get("bonusId", ""))
	var entry: Dictionary = _end(bonus_id)
	var zone: BonusDropZone = entry.get("zone") if entry.has("zone") else null
	if zone != null and is_instance_valid(zone):
		var box: BonusBox = zone.get_bonus()
		if box != null and box.get_server_bonus_id() == bonus_id:
			_play_pickup_sound(box.global_position)
			box.collect()
		zone.set_icon_visible(false)
	var kind: String = _kind_of(payload, str(entry.get("kind", KIND_GOLD)))
	var is_own: bool = str(payload.get("playerId", "")) == _own_player_id and not _own_player_id.is_empty()
	if kind == KIND_GOLD and is_own:
		local_gold_taken.emit(int(payload.get("crystals", 0)))
	elif kind == KIND_CONTAINER and is_own:
		local_container_taken.emit()
	elif kind == KIND_CRYSTAL and is_own:
		local_crystal_taken.emit(int(payload.get("crystals", 0)))
	_release_crystal_zone(bonus_id)


## "battle.bonus.removed": `expired` plays the crate's own dissolve end; `finish` (the round is over) takes it away at
## once. Either way a gold icon goes (a supply zone's stays), and an announced gold that never dropped only loses its
## icon.
func apply_removed(payload: Dictionary) -> void:
	var bonus_id: String = str(payload.get("bonusId", ""))
	var entry: Dictionary = _end(bonus_id)
	var zone: BonusDropZone = entry.get("zone") if entry.has("zone") else null
	if zone == null or not is_instance_valid(zone):
		return
	var box: BonusBox = zone.get_bonus()
	var ours: bool = box != null and box.get_server_bonus_id() == bonus_id
	if ours and str(payload.get("reason", "")) == "expired":
		box.expire_now()
	elif ours:
		zone.clear_bonus()
	zone.set_icon_visible(false)
	_release_crystal_zone(bonus_id)


## "battle.bonus.refused" to our take: the trigger opens again after [constant RETAKE_SECONDS] (a box somebody else
## took goes with its own `battle.bonus.taken`).
func apply_refused(bonus_id: String, _code: String) -> void:
	if not _entries.has(bonus_id):
		return
	_retake_at[bonus_id] = Time.get_ticks_msec() + int(RETAKE_SECONDS * 1000.0)


## Rebuilds everything from AppState's record (AppState.recorded_gold_bonuses: the join snapshot and every message since,
## aged): the announced golds get their icon, the released ones their crate at its age.
func apply_recorded(entries: Array[Dictionary]) -> void:
	for entry: Dictionary in entries:
		if str(entry.get("phase", "")) == "pending":
			apply_announced(entry)
		else:
			apply_spawned(entry)


## Sends the takes queued since the last call — called by the battle screen right after its pose poll, so the server
## has the tank's fresh state before it checks the touch (the reference's `mandatoryUpdate()` then
## `attempt_to_take_bonus`, BattlefieldModel.as:486-505).
func flush_takes() -> void:
	if _pending_takes.is_empty():
		return
	var takes: PackedStringArray = _pending_takes
	_pending_takes = PackedStringArray()
	for bonus_id: String in takes:
		if not _entries.has(bonus_id):
			continue
		if _send_take.is_valid():
			var _sent: Variant = _send_take.call(bonus_id)
		# Unanswered (a lost frame, a finished round) or refused: ask again while still touching it.
		_retake_at[bonus_id] = Time.get_ticks_msec() + int(RETAKE_SECONDS * 1000.0)


## Forgets every box and icon at once (the battle screen is leaving, or a tool resets the field).
func clear() -> void:
	for bonus_id: String in _entries.keys():
		var zone: BonusDropZone = (_entries[bonus_id] as Dictionary).get("zone")
		if zone != null and is_instance_valid(zone):
			zone.clear_bonus()
	_entries.clear()
	for bonus_id: String in _crystal_zones.keys():
		_free_crystal_zone(bonus_id)
	_pending_takes = PackedStringArray()
	_retake_at.clear()


# --- Tools -----------------------------------------------------------------------------------------


## The ids of the gold boxes this field shows (announced or released).
func bonus_ids() -> PackedStringArray:
	return PackedStringArray(_entries.keys())


## The crate of [param bonus_id], or null (announced only, gone, or no floor).
func get_box(bonus_id: String) -> BonusBox:
	var entry: Dictionary = _entries.get(bonus_id, {})
	var zone: BonusDropZone = entry.get("zone") if entry.has("zone") else null
	if zone == null or not is_instance_valid(zone):
		return null
	var box: BonusBox = zone.get_bonus()
	return box if box != null and box.get_server_bonus_id() == bonus_id else null


## The zone of [param bonus_id], or null.
func get_zone(bonus_id: String) -> BonusDropZone:
	var entry: Dictionary = _entries.get(bonus_id, {})
	var zone: BonusDropZone = entry.get("zone") if entry.has("zone") else null
	return zone if zone != null and is_instance_valid(zone) else null


## Every gold zone built so far, by region index (tools/chat_e2e_client.gd, goldbox_check and bonus_check read it).
func get_zones() -> Dictionary:
	return _zones


## Every supply zone, keyed "<region index>|<kind>" (supply_crate_check).
func get_supply_zones() -> Dictionary:
	return _supply_zones


## The supply zone of region [param index] for [param kind], or null.
func get_supply_zone(index: int, kind: String) -> BonusDropZone:
	var zone: Variant = _supply_zones.get(_supply_key(index, kind))
	return zone as BonusDropZone if is_instance_valid(zone) else null


# --- Internals -------------------------------------------------------------------------------------


## The zone of the payload's region and kind: the gold zone of the region, built on first use, for a gold box and for a
## container (the same zone, the same icon); a supply crate's is the supply zone [method setup] built, or a stand-in from
## the payload's box when the map has no such region of that kind.
func _zone_for(payload: Dictionary) -> BonusDropZone:
	var index: int = int(payload.get("regionIndex", -1))
	var kind: String = _kind_of(payload)
	if kind == KIND_CRYSTAL:
		return _crystal_zone(index, payload)
	if not _uses_gold_zone(kind):
		var supply: BonusDropZone = get_supply_zone(index, kind)
		if supply != null:
			return supply
		return _add_supply_zone(index, kind, _payload_region(index, payload, kind), true)
	var existing: BonusDropZone = _zones.get(index)
	if existing != null and is_instance_valid(existing):
		return existing
	var region: Node3D = _map_region(index, KIND_GOLD)
	if region == null:
		region = _payload_region(index, payload, KIND_GOLD)
	var zone: BonusDropZone = BonusDropZone.create(region, _rng_seed + (index + 1) * ZONE_SEED_STRIDE,
		BonusDropZone.KIND_FILTER_GOLD)
	if zone == null:
		push_warning("ServerBonusField: region %d cannot hold a gold box" % index)
		return null
	add_child(zone)
	_zones[index] = zone
	return zone


## One supply zone per map region `Bonus_%03d` and supply kind it lists, for the regions whose modes include the battle's
## (the server's per-kind lists, document order, BonusRegionCatalog.SupplyRegions), each icon up from now on
## (`displayAllDroppzones`, BonusesSpawnService.java:262-342), the first kind's only in a multi-kind region (A2).
func _build_supply_zones() -> void:
	if _map_root == null or not is_instance_valid(_map_root) or not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(MapLoader.GROUP_BONUS_REGIONS):
		if not (node is Node3D) or not _map_root.is_ancestor_of(node):
			continue
		var index: int = _region_index(node.name)
		if index < 0:
			continue
		var modes: PackedStringArray = node.get_meta(&"modes", PackedStringArray())
		if not _battle_mode.is_empty() and not modes.is_empty() and not modes.has(_battle_mode):
			continue
		var first: bool = true
		for value: Variant in node.get_meta(&"types", PackedStringArray()):
			var kind: String = String(value).strip_edges().to_lower()
			if kind == KIND_GOLD or not BonusAssets.has_type(kind) or _supply_zones.has(_supply_key(index, kind)):
				continue
			if _add_supply_zone(index, kind, node as Node3D, first) != null:
				first = false


func _add_supply_zone(index: int, kind: String, region: Node3D, show_icon: bool) -> BonusDropZone:
	var zone: BonusDropZone = BonusDropZone.create(region, _rng_seed + (index + 1) * ZONE_SEED_STRIDE,
		BonusDropZone.KIND_FILTER_SUPPLY, kind, show_icon)
	if zone == null:
		push_warning("ServerBonusField: region %d cannot hold a %s crate" % [index, kind])
		return null
	zone.name = "SupplyZone_%03d_%s" % [maxi(index, 0), kind]
	add_child(zone)
	_supply_zones[_supply_key(index, kind)] = zone
	return zone


## The crystal box's own zone (owner request of 2026-11-04): a stand-in region from the payload's crate-sized box — the server's
## random point — and a zone over it with no ground icon ("the drop zones must not be visible on the ground"), made once per
## bonus id. Null for a payload without a bonus id or a region with no floor this build can drop on.
func _crystal_zone(index: int, payload: Dictionary) -> BonusDropZone:
	var bonus_id: String = str(payload.get("bonusId", ""))
	if bonus_id.is_empty():
		return null
	var existing: Variant = _crystal_zones.get(bonus_id)
	if is_instance_valid(existing):
		return existing as BonusDropZone
	var region: Node3D = _payload_region(index, payload, KIND_CRYSTAL)
	region.name = "CrystalRegion_%s" % bonus_id.validate_node_name()
	var zone: BonusDropZone = BonusDropZone.create(region, _rng_seed + (index + 1) * ZONE_SEED_STRIDE + _crystal_zones.size(),
		BonusDropZone.KIND_FILTER_SUPPLY, KIND_CRYSTAL, false)
	if zone == null:
		region.queue_free()
		push_warning("ServerBonusField: crystal box %s cannot be drawn" % bonus_id)
		return null
	zone.name = "CrystalZone_%s" % bonus_id.validate_node_name()
	zone.set_meta(&"crystal_region", region)
	add_child(zone)
	_crystal_zones[bonus_id] = zone
	return zone


## A crystal box ended (taken or removed): its own zone goes once the pickup or the dissolve has played.
func _release_crystal_zone(bonus_id: String) -> void:
	if not _crystal_zones.has(bonus_id) or not is_inside_tree():
		return
	get_tree().create_timer(CRYSTAL_ZONE_FREE_SECONDS).timeout.connect(_free_crystal_zone.bind(bonus_id))


## Frees the crystal box's own zone and its stand-in region now.
func _free_crystal_zone(bonus_id: String) -> void:
	var zone: Variant = _crystal_zones.get(bonus_id)
	_crystal_zones.erase(bonus_id)
	if not is_instance_valid(zone):
		return
	var region: Variant = (zone as Node).get_meta(&"crystal_region", null)
	if is_instance_valid(region):
		(region as Node).queue_free()
	(zone as Node).queue_free()


## Every crystal box zone alive, by bonus id (tools/crystal_box_check.gd).
func get_crystal_zones() -> Dictionary:
	return _crystal_zones


static func _supply_key(index: int, kind: String) -> String:
	return "%d|%s" % [index, kind]


## The wire `kind` of [param payload], lower-cased: [param fallback] when it has none (a gold announcement of the reference
## carries no `kind` at all, and means gold).
static func _kind_of(payload: Dictionary, fallback: String = KIND_GOLD) -> String:
	var kind: String = str(payload.get("kind", "")).strip_edges().to_lower()
	return fallback if kind.is_empty() else kind


## True for the two kinds that are announced, dropped into a region's gold zone and taken away with its icon: the gold box
## and the container. Every other kind is a supply crate.
static func _uses_gold_zone(kind: String) -> bool:
	return kind == KIND_GOLD or kind == KIND_CONTAINER


## The region number of a MapLoader node name `Bonus_%03d` (document order, the server's `regionIndex`); -1 otherwise.
static func _region_index(node_name: String) -> int:
	if not node_name.begins_with("Bonus_"):
		return -1
	var digits: String = node_name.trim_prefix("Bonus_")
	return digits.to_int() if digits.is_valid_int() else -1


## The map's own region node `Bonus_%03d` of [param index], when it lists [param kind].
func _map_region(index: int, kind: String) -> Node3D:
	if index < 0 or _map_root == null or not is_instance_valid(_map_root) or not is_inside_tree():
		return null
	var wanted: String = "Bonus_%03d" % index
	for node: Node in get_tree().get_nodes_in_group(MapLoader.GROUP_BONUS_REGIONS):
		if node is Node3D and node.name == wanted and _map_root.is_ancestor_of(node):
			var types: PackedStringArray = node.get_meta(&"types", PackedStringArray())
			if types.has(kind):
				return node as Node3D
	return null


## A stand-in region node of [param kind] built from the payload's box (a child of this field, so it goes with it).
func _payload_region(index: int, payload: Dictionary, kind: String) -> Node3D:
	var low_value: Variant = payload.get("regionMin", Vector3.ZERO)
	var high_value: Variant = payload.get("regionMax", Vector3.ZERO)
	var low: Vector3 = low_value if low_value is Vector3 else Vector3.ZERO
	var high: Vector3 = high_value if high_value is Vector3 else Vector3.ZERO
	var region: Node3D = Node3D.new()
	region.name = "ServerRegion_%03d_%s" % [maxi(index, 0), kind]
	region.set_meta(&"types", PackedStringArray([kind]))
	region.set_meta(&"modes", PackedStringArray())
	region.set_meta(&"size", (high - low).abs())
	add_child(region)
	region.global_position = (low + high) * 0.5
	return region


## Ends [param bonus_id] here (taken or removed) and returns what this field knew of it.
func _end(bonus_id: String) -> Dictionary:
	if bonus_id.is_empty():
		return {}
	_gone[bonus_id] = true
	_retake_at.erase(bonus_id)
	var index: int = _pending_takes.find(bonus_id)
	if index >= 0:
		_pending_takes.remove_at(index)
	var entry: Dictionary = _entries.get(bonus_id, {})
	_entries.erase(bonus_id)
	return entry


func _on_box_touched(bonus_id: String) -> void:
	if not _entries.has(bonus_id) or _pending_takes.has(bonus_id):
		return
	if _can_take.is_valid() and not bool(_can_take.call()):
		# Dead or a phantom: the server would refuse it (not_alive). Look again shortly.
		_retake_at[bonus_id] = Time.get_ticks_msec() + int(RETAKE_SECONDS * 1000.0)
		return
	_pending_takes.append(bonus_id)
	if _request_pose.is_valid():
		_request_pose.call()


## `bonus.mp3` at the crate, through [BattleAudio] like every battle sound (see [method BonusField._play_pickup_sound]).
func _play_pickup_sound(at_position: Vector3) -> void:
	var stream: AudioStreamMP3 = BonusAssets.pickup_sound()
	if stream == null:
		return
	BattleAudio.play(self, stream, at_position, PICKUP_BASE_VOLUME)
