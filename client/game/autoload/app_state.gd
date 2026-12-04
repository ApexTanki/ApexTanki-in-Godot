extends Node
## AppState — session data only. No networking, no UI.
## NetClient writes here (login result, realtime events); UI reads and listens on EventBus.

## JWT access token; empty when not authenticated.
var access_token: String = ""
## PlayerProfile (PROTOCOL.md); {} when unknown.
var player: Dictionary = {}
## Battle this player is in, "" if none.
var current_battle_id: String = ""
## "red" | "blue" | "".
var current_team: String = ""
## True while this player watches [member current_battle_id] as a SPECTATOR (spectator mode, 0.2.1, admin only;
## docs/BATTLE_SPEC.md §8.9): the server answered our `battle.spectate` with `battle.joined { spectator: true }` and no
## `team` — the reference's `init_battle_model` with `"spectator": true` (server-main JSONUtils.java:699-707). Then
## [member current_team] is "" and the battle screen builds no local tank (its spectator branch). NetClient writes it
## with `battle.joined` and clears it wherever it clears [member current_team] (`battle.left`, a lost socket, a new or a
## cleared session).
var spectating: bool = false
## The newest `battle.objectives` of the current battle ({} = none; objectives port, docs/OBJECTIVE_MODES.md).
var objective_state: Dictionary = {}
## The newest `battle.round.state` of the current battle plus `receivedMs` ({} = none): the round clock, limits, fund and
## team scores of every mode (objectives port, owner request of 2026-09-24: TankiVerse parity).
var round_state: Dictionary = {}
## The `battle.finished` of the current battle's finished round plus `receivedMs`; {} outside the finish window.
var battle_results: Dictionary = {}
## Battle id of a battle.join sent from the lobby whose battle.joined has not yet taken the player
## into the battle screen ("" = none). Lets a lobby re-created after a GARAGE visit enter the battle
## when the reply arrived while it was away.
var pending_battle_entry_id: String = ""
## FALLBACK theme and night flag for the battle screen, used only when the battle record carries none.
##
## The real ones travel with the battle: `battle.create` sends `theme` and `night`, the server keeps
## them on the battle and publishes them on every Battle DTO (PROTOCOL.md), so both players in a
## battle see the same look and the battle list can print the theme and the night badge next to the
## map's name. BattleScreen.battle_theme() / .battle_night() read the record first and only then
## these two.
##
## They exist for the dev tools (tools/ui_shot.gd --theme / --night, tools/gfx_bench.gd), which build
## a battle screen directly and never go through the create dialog or the server. "" means "not set":
## the theme then normalises to SUMMER, the identity look.
var battle_theme: String = ""
var battle_night: bool = false
## Garage catalog: Array of GarageItem Dictionaries (GARAGE_SPEC.md §1); [] until fetched.
var garage_catalog: Array = []
## Server unix time minus local unix time, measured when the catalog arrived. Add it to
## Time.get_unix_time_from_system() to evaluate sale deadlines on the server's clock.
var garage_server_time_offset: float = 0.0
## This player's GarageState (GARAGE_SPEC.md §1); {} until fetched.
var garage: Dictionary = {}
## Map catalog: Array of MapInfo Dictionaries (BATTLE_SPEC.md §1.1), server order; [] until
## fetched. Public data, so clear_session() keeps it.
var map_catalog: Array = []

## Round-trip time in milliseconds the server measured for this client's own session
## (PROTOCOL.md → heartbeat.pingMs); -1 while it has no measurement. It is the same number the
## other players see for us in the battle roster, and it dies with the socket. NetClient writes it.
var local_ping_ms: int = -1
## playerId -> ping in milliseconds, harvested from every battle roster the server sends
## (PROTOCOL.md → PlayerRef.pingMs). A roster row without pingMs erases its entry, so the
## scoreboard shows "no measurement" for a silent player instead of a frozen number.
var player_pings: Dictionary = {}

## This player's tank health in HP, as the server last published it for us in "battle.damaged" or
## "battle.healed" (PROTOCOL.md). -1.0 means "no server value this session": the tank is then on
## the health its hull's `armor` stat gave it and PlayerTank remains the only source.
##
## HP, not a percentage: the protocol sends real numbers beside the hull's own `maxHealth`, so
## nothing here has to un-normalise a bar. NetClient writes this before it emits
## EventBus.weapon_damaged / weapon_healed, so a handler that re-reads AppState sees the new value.
var player_health: float = -1.0
## Ceiling for [member player_health] in HP — the `maxHealth` of the same two payloads; -1.0 until
## one arrives. The dispatch table names only `player_health`, but `maxHealth` travels beside
## `health` in both payloads and a current value alone cannot be drawn as a bar, so it is mirrored
## the same way — the nearest existing convention being [member local_ping_ms] just above, which is
## likewise a raw server number kept here for whoever draws it.
var player_max_health: float = -1.0
## Low-frequency combat state, retained while a battle's map is loading.
var combat_states: Dictionary = {}

## Realtime caches. The server sends chat.history and battles.snapshot exactly once per
## socket, but the Lobby and Garage screens are re-instantiated on every LOBBY↔GARAGE
## switch (SceneRouter frees the previous screen). NetClient keeps these mirrors in sync
## from the WebSocket envelopes so a freshly created ChatPanel / BattleListPanel can seed
## itself in _ready() instead of staying blank until the next live event.

## Newest MAX_CHAT_MESSAGES ChatMessage Dictionaries (PROTOCOL.md), oldest first.
var chat_messages: Array = []
## Battle Dictionaries (PROTOCOL.md) currently listed by the server, snapshot order
## with later upserts appended; [] when no socket has delivered a snapshot yet.
var battles: Array = []

## Matches ChatPanel.MAX_ROWS so the seed never exceeds what the panel would keep.
const MAX_CHAT_MESSAGES: int = 200

## The two roster arrays of a Battle (PROTOCOL.md), in scoreboard order.
const TEAM_KEYS: Array[String] = ["red", "blue"]


func _ready() -> void:
	# Premium account (owner request of 2026-10-25): the clock that flips premium off at its expiry moment, on the
	# server's time, without waiting for the server's own profile.updated. Always processing: a paused tree (a dialog
	# over the battle) must not hold an expired premium on screen.
	_premium_clock = Timer.new()
	_premium_clock.name = "PremiumClock"
	_premium_clock.wait_time = PREMIUM_CLOCK_SECONDS
	_premium_clock.process_mode = Node.PROCESS_MODE_ALWAYS
	_premium_clock.timeout.connect(refresh_premium)
	add_child(_premium_clock)
	_premium_clock.start()


func is_authenticated() -> bool:
	return not access_token.is_empty()


func set_session(token: String, profile: Dictionary) -> void:
	objective_state = {}
	access_token = token
	player = profile.duplicate(true)
	current_battle_id = ""
	current_team = ""
	spectating = false
	pending_battle_entry_id = ""
	EventBus.auth_state_changed.emit(true)
	EventBus.profile_updated.emit(player)
	refresh_premium()


func update_profile(profile: Dictionary) -> void:
	player = profile.duplicate(true)
	EventBus.profile_updated.emit(player)
	refresh_premium()


# --- Premium account (owner request of 2026-10-25; docs/UI_SPEC.md "Premium account") --------------------------------
#
# The profile carries `premiumUntilUtc` (UTC ISO-8601) only while premium is active and `premiumWelcome` ("welcome" |
# "return") while a welcome alert is pending (docs/PROTOCOL.md "PlayerProfile"). The expiry is absolute, so it is judged
# on the server's clock (`welcome.serverTimeUtc`): a wrong local clock neither ends premium early nor keeps it on.

## Seconds between two looks at the expiry (the flip lands at most this late).
const PREMIUM_CLOCK_SECONDS: float = 1.0
## Server unix time minus local unix time, from the newest `welcome.serverTimeUtc` (0 until one arrived: the local
## clock). [method server_now_unix] adds it.
var server_time_offset: float = 0.0
## The premium state last announced through EventBus.premium_changed.
var _premium_active: bool = false
var _premium_clock: Timer = null


## Measures [member server_time_offset] from [param server_time_utc] (ISO-8601); an unparsable value keeps the old one.
func set_server_time(server_time_utc: String) -> void:
	var server_unix: float = GarageFormat.parse_utc_precise(server_time_utc)
	if server_unix > 0.0:
		server_time_offset = server_unix - Time.get_unix_time_from_system()


## The server's unix time now.
func server_now_unix() -> float:
	return Time.get_unix_time_from_system() + server_time_offset


## The profile's `premiumUntilUtc`, "" when it has none (not premium).
func premium_until_utc() -> String:
	var value: Variant = player.get("premiumUntilUtc", "")
	return str(value).strip_edges() if value is String else ""


## [method premium_until_utc] as unix seconds; 0 when there is none or it does not parse.
func premium_until_unix() -> float:
	var until_text: String = premium_until_utc()
	return GarageFormat.parse_utc_precise(until_text) if not until_text.is_empty() else 0.0


## Whole seconds of premium left on the server's clock (rounded up, so the last second still counts); 0 = no premium.
func premium_seconds_left() -> int:
	var until: float = premium_until_unix()
	if until <= 0.0:
		return 0
	return maxi(0, ceili(until - server_now_unix()))


## Whether this player has premium right now.
func has_premium() -> bool:
	return premium_seconds_left() > 0


## The pending welcome alert: "welcome" (first premium ever), "return" (after a lapse) or "" (none).
func premium_welcome() -> String:
	var value: Variant = player.get("premiumWelcome", "")
	var kind: String = str(value).strip_edges().to_lower() if value is String else ""
	return kind if kind in ["welcome", "return"] else ""


## Emits EventBus.premium_changed when [method has_premium] differs from the state last announced: a profile that
## brings or drops `premiumUntilUtc`, and the expiry moment itself (the 1 s clock calls this).
func refresh_premium() -> void:
	var active: bool = has_premium() and is_authenticated()
	if active == _premium_active:
		return
	_premium_active = active
	EventBus.premium_changed.emit(active)


## The state last announced (tools).
func is_premium_announced() -> bool:
	return _premium_active


## Stores the catalog and derives the server clock offset from [param server_time_utc]
## (ISO-8601; an unparsable value leaves the offset at 0). Emits EventBus.garage_catalog_updated.
## The time is read with its fraction of a second: a clock read to the whole second ran up to a second further behind the
## server's than the answer's own delay.
func set_garage_catalog(items: Array, server_time_utc: String) -> void:
	garage_catalog = items.duplicate(true)
	var server_unix: float = GarageFormat.parse_utc_precise(server_time_utc)
	if server_unix > 0.0:
		garage_server_time_offset = server_unix - Time.get_unix_time_from_system()
	else:
		garage_server_time_offset = 0.0
	EventBus.garage_catalog_updated.emit(garage_catalog)


## Stores a deep copy of every Dictionary entry of [param maps] (GET /api/maps data) and emits
## EventBus.map_catalog_updated.
func set_map_catalog(maps: Array) -> void:
	map_catalog = []
	for entry: Variant in maps:
		if entry is Dictionary:
			map_catalog.append((entry as Dictionary).duplicate(true))
	EventBus.map_catalog_updated.emit(map_catalog)


## Returns the first catalog entry with [param map_id], or {} when it is unknown.
## A linear scan (~160 entries) keeps it correct even if map_catalog is assigned directly.
func find_map(map_id: String) -> Dictionary:
	if map_id.is_empty():
		return {}
	for entry: Variant in map_catalog:
		if entry is Dictionary:
			var candidate: Dictionary = entry
			var id_value: Variant = candidate.get("id", "")
			if id_value is String and (id_value as String) == map_id:
				return candidate
	return {}


## Replaces the GarageState and emits EventBus.garage_updated.
func set_garage(state: Dictionary) -> void:
	garage = state.duplicate(true)
	EventBus.garage_updated.emit(garage)


## The protection modules in the three slots of the GarageState (`resistances`, owner request of 2026-10-25): exactly
## three ids, "" for an empty slot (ResistanceModules.slots).
func resistance_slots() -> PackedStringArray:
	return ResistanceModules.slots(garage)


# --- Containers (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10) --------

## Container kinds from GET /api/garage/catalog → `containers` ({id, category "special", name,
## description}); [] until the garage screen has fetched a catalog that carries them.
var garage_containers: Array = []
## The one container opening whose answer never arrived ({requestId, containerId, count}), {} when
## none. It outlives the garage screen, so the next garage load resends it with the SAME request id and
## the server answers the stored opening instead of rolling again (GARAGE_SPEC.md §10 "Idempotency").
var pending_container_open: Dictionary = {}


## Stores the catalog's container kinds (deep copy of every Dictionary entry). No signal: the garage
## screen renders after its load finishes.
func set_garage_containers(definitions: Array) -> void:
	garage_containers = []
	for entry: Variant in definitions:
		if entry is Dictionary:
			garage_containers.append((entry as Dictionary).duplicate(true))


# --- Product kits (docs/KITS_SPEC.md) -------------------------------------------------------------

## The product kits of GET /api/garage/catalog → `kits` ({id, kind, name, description, discountPercent, minRankId, items});
## [] until the garage screen has fetched a catalog that carries them. Which of them are on offer to the player, and at what
## price, is `garage.kits` (the state), read together with these by GarageFormat.kit_views().
var garage_kits: Array = []


## Stores the catalog's kit definitions (deep copy of every Dictionary entry). No signal, like the container kinds.
func set_garage_kits(definitions: Array) -> void:
	garage_kits = []
	for entry: Variant in definitions:
		if entry is Dictionary:
			garage_kits.append((entry as Dictionary).duplicate(true))


# --- Ping (docs/BATTLE_HUD_SPEC.md §3) ------------------------------------------------------

## Stores the round-trip time the server reported for this client; any negative value means
## "unknown" and is normalised to -1.
func set_local_ping_ms(value: int) -> void:
	local_ping_ms = maxi(-1, value)


## Ping of [param player_id] in milliseconds, -1 when the server published none for them.
##
## For the **local player** this is always [member local_ping_ms], the value their own `heartbeat`
## carries: the server sends one every `Realtime:HeartbeatSeconds` (3 s), while another player's
## number only arrives with a roster, and the server publishes a roster when it *changes* (join,
## leave, create — PROTOCOL.md "Ping"). Reading the harvested roster entry for ourselves would
## therefore show a value that is older than the one we already hold, and would keep showing it
## after the measurement went stale, which is exactly what the freshness rule forbids.
func ping_ms(player_id: String) -> int:
	if player_id.is_empty():
		return -1
	if player_id == own_player_id():
		return local_ping_ms
	if player_pings.has(player_id):
		return int(player_pings[player_id])
	return -1


## This player's id from the cached profile; "" when not authenticated yet.
func own_player_id() -> String:
	var value: Variant = player.get("id", "")
	if value is String:
		return value
	return ""


# --- battle_create: battle settings (docs/BATTLE_SPEC.md §8) -------------------------------------------------------

## This player's rank index, 1 (Recruit) .. 31 (Legend), from the cached profile's `level` (PROTOCOL.md → PlayerProfile:
## the level IS the rank index). 1 while no profile is known. The create form lists and locks maps by it, the battle list
## colours battles by it and the details panel gates its Play buttons by it — the reference caps the rank at 31 for the
## same comparisons (BattleSelectModel.as:360-362).
func own_rank() -> int:
	var value: Variant = player.get("level", 1)
	if value is int or value is float:
		return clampi(int(value), 1, 31)
	return 1


## Whether this player's rank lies inside [param battle]'s rank range (`minRank <= rank <= maxRank`,
## BattleSelectModel.as:360-362). A record without a range (a server that predates the field) is open to everyone.
func battle_allows_own_rank(battle: Dictionary) -> bool:
	var rank: int = own_rank()
	var min_value: Variant = battle.get("minRank", 1)
	var max_value: Variant = battle.get("maxRank", 31)
	var min_rank: int = int(min_value) if (min_value is int or min_value is float) else 1
	var max_rank: int = int(max_value) if (max_value is int or max_value is float) else 31
	return rank >= min_rank and rank <= max_rank


## Scoreboard rows for [param battle_id]:
## [{ "id", "username", "team", "pingMs", "kills", "deaths" }] and "score" on top of that whenever
## the server sent one, red first then blue in server order. [] when that battle is not cached.
##
## pingMs is an int, -1 for "no measurement". kills and deaths are ints defaulting to 0 — the two
## keys scoreboard_table.gd sorts on and scoreboard_row.gd prints, now that PlayerRef carries them
## (PROTOCOL.md "Battle"). "score" is copied only when the PlayerRef really has it, because
## scoreboard_row.gd prints an em dash for the absent key and a fabricated 0 would read on screen
## as a real score of zero. A server that predates the combat protocol sends none of the three:
## kills and deaths then read 0, which is true of a battle with no combat in it.
##
## "loadout" is copied under the same rule as "score": only when the PlayerRef carries one
## (`{ hullId, hullModification, turretId, turretModification, paintId }`, the server's read of that
## player's garage at join time — docs/PROTOCOL.md "PlayerRef.loadout"). A row without the key means
## "the server published no look for this player", which the battle screen answers with its own
## default tank, so nothing here may invent a loadout. The Dictionary is a deep copy: a caller that
## edits its row cannot reach back into the cached battle.
func battle_roster(battle_id: String) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var battle: Dictionary = find_battle(battle_id)
	if battle.is_empty():
		return rows
	for team: String in TEAM_KEYS:
		var members: Array = _team_members(battle, team)
		for entry: Variant in members:
			if not (entry is Dictionary):
				continue
			var member: Dictionary = entry
			var id: String = _member_id(member)
			if id.is_empty():
				continue
			var username: String = ""
			var username_value: Variant = member.get("username", "")
			if username_value is String:
				username = username_value
			var row: Dictionary = {
				"id": id,
				"username": username,
				"team": team,
				"pingMs": ping_ms(id),
				"kills": _member_int(member, "kills"),
				"deaths": _member_int(member, "deaths"),
			}
			if member.has("score"):
				row["score"] = _member_int(member, "score")
			# Premium account (owner request of 2026-10-25): `premium: true` only for a premium player, as on the wire.
			if ClassicSkin.is_premium(member):
				row["premium"] = true
			var loadout_value: Variant = member.get("loadout", null)
			if loadout_value is Dictionary:
				row["loadout"] = (loadout_value as Dictionary).duplicate(true)
			rows.append(row)
	return rows


## Refreshes player_pings from one Battle Dictionary: a roster row with a numeric pingMs updates
## its entry, a row without one erases it (the server has no fresh measurement for that player).
func _harvest_pings(battle: Dictionary) -> void:
	for team: String in TEAM_KEYS:
		var members: Array = _team_members(battle, team)
		for entry: Variant in members:
			if not (entry is Dictionary):
				continue
			var member: Dictionary = entry
			var id: String = _member_id(member)
			if id.is_empty():
				continue
			var ping_value: Variant = member.get("pingMs", null)
			if ping_value is float or ping_value is int:
				player_pings[id] = int(ping_value)
			else:
				player_pings.erase(id)


## One team's roster array of a Battle Dictionary; [] when the key is missing or not an Array.
static func _team_members(battle: Dictionary, team: String) -> Array:
	var value: Variant = battle.get(team, [])
	if value is Array:
		return value
	return []


## PlayerRef id as a String; "" for a missing key, a JSON null or a non-string.
static func _member_id(member: Dictionary) -> String:
	var value: Variant = member.get("id", "")
	if value is String:
		return value
	return ""


## A PlayerRef counter (kills / deaths / score) as an int. JSON numbers arrive as float, and a
## missing key, a null or text reads as 0 — the same rule scoreboard_row.gd applies to the same
## three keys, so the roster and the row can never disagree about what "no value" means.
static func _member_int(member: Dictionary, key: String) -> int:
	var value: Variant = member.get(key, 0)
	if value is float or value is int:
		return int(value)
	return 0


# --- In-battle combat (PROTOCOL.md "Client dispatch table") ------------------------------------
#
# Only what the battle screen reads: the local tank's health and the roster counters. Tank
# positions are NOT here on purpose: a pose is 20 messages a second per player and nobody needs to
# look one up later, so `battle.tank.state` goes straight from NetClient through
# EventBus.tank_state_received to the RemoteTank it belongs to. Neither are critical hits or the
# explosion VFX (mines and effects have their own blocks below).

## Mirrors the health the server published for **this** player in "battle.damaged" / "battle.healed"
## into [member player_health] and [member player_max_health], both in HP.
##
## [param max_health] of 0 or less means the payload carried none: the ceiling already known is
## kept rather than erased, because a bar drawn against a zero maximum is worse than a slightly old
## one. [param health] is floored at 0 for the same reason — a destroyed tank is 0 HP on screen,
## never a negative bar — but is otherwise stored exactly as sent, since the server is the authority
## on it and silently clamping to our own ceiling would hide a disagreement instead of showing it.
##
## No signal: NetClient emits EventBus.weapon_damaged / weapon_healed immediately afterwards with
## the full payload, and a second notification for the same event would only invite double-handling.
func set_player_health(health: float, max_health: float) -> void:
	if max_health > 0.0:
		player_max_health = max_health
	player_health = maxf(0.0, health)


func clear_combat_state() -> void:
	combat_states.clear()
	player_health = -1.0
	player_max_health = -1.0


## Merge health-only updates without losing a death or spawn deadline.
func record_combat_state(state: Dictionary) -> void:
	var player_id: String = str(state.get("playerId", ""))
	if player_id.is_empty() or current_battle_id.is_empty():
		return
	var cached: Dictionary = combat_state(player_id)
	cached.merge(state, true)
	cached["receivedMs"] = Time.get_ticks_msec()
	combat_states[player_id] = cached
	if player_id == own_player_id() and cached.has("health"):
		set_player_health(float(cached["health"]), float(cached.get("maxHealth", 0.0)))


func combat_state(player_id: String) -> Dictionary:
	var cached: Dictionary = combat_states.get(player_id, {})
	if cached.is_empty():
		return {}
	var state: Dictionary = cached.duplicate(true)
	var age_ms: int = maxi(0, Time.get_ticks_msec() - int(state.get("receivedMs", Time.get_ticks_msec())))
	# The two life clocks of docs/BATTLE_LIFECYCLE.md "Respawn": a dead tank's time to its spawn and a phantom's time
	# to its activation, both aged by how long the record has waited (a join snapshot cached while the map loads).
	for key: String in ["respawnInMs", "activationInMs"]:
		if state.has(key):
			state[key] = maxi(0, int(state[key]) - age_ms)
	return state


## Applies "battle.killed" to the cached roster: one death for [param victim_id], one kill for
## [param killer_id]. NetClient calls it before emitting EventBus.weapon_killed, so a scoreboard
## opened from that handler is already right.
##
## [param killer_id] is "" for a suicide or a fall (the wire sends null) and nobody is credited;
## the id-equality guard repeats that for a server that instead names the victim as their own
## killer, since a self-kill has never scored in this game.
##
## The authoritative counters arrive with the next "battle.upserted" — PlayerRef carries kills,
## deaths and score — and overwrite these. This only closes the gap until then, which matters
## because the server publishes a roster when it *changes*, not on a timer (PROTOCOL.md "Ping"), so
## the kill feed would otherwise be ahead of the scoreboard. `score` is deliberately not touched:
## only the server knows what a kill is worth.
##
## Only the battle this player is in is searched. "battle.killed" reaches that battle's members
## alone, so a kill can never belong to another cached row, and a stray id is a no-op.
func record_kill(victim_id: String, killer_id: String) -> void:
	var battle: Dictionary = find_battle(current_battle_id)
	if battle.is_empty():
		return
	_bump_member_counter(battle, victim_id, "deaths")
	if not killer_id.is_empty() and killer_id != victim_id:
		_bump_member_counter(battle, killer_id, "kills")


## Adds 1 to [param key] on the PlayerRef with [param player_id] inside [param battle], which is a
## cached record, so the write lands in [member battles] and the next battle_roster() reads it back.
## A row without the key starts from 0 — that is what a server which has not sent the extended
## PlayerRef yet gives us. No-op when the id is on neither team.
static func _bump_member_counter(battle: Dictionary, player_id: String, key: String) -> void:
	for team: String in TEAM_KEYS:
		var members: Array = _team_members(battle, team)
		for entry: Variant in members:
			if not (entry is Dictionary):
				continue
			var member: Dictionary = entry
			if _member_id(member) != player_id:
				continue
			member[key] = _member_int(member, key) + 1
			return


# --- Gold box (docs/DROP_ZONES_SPEC.md "Gold box"; owner request of 2026-09-24: TankiVerse parity, DECISIONS X2) -----
#
# Every gold box of the battle this player is in, as the server last described it, with the tick each description
# arrived at — a gold announced or dropped while the battle screen is still loading its map (or
# while there is no screen at all) is replayed from here, aged by the time it waited, once the screen's
# ServerBonusField is installed (BattleScreen._install_server_bonus_field). Everything below belongs to one battle.

## bonus id → the decoded "battle.gold.announced" (`phase` "pending") or "battle.bonus.spawned" (`phase` "spawned")
## payload, plus `arrivedMs`. A spawned entry replaces its pending one; a taken or removed one is dropped.
var gold_bonuses: Dictionary = {}
## Bonus ids already taken or removed in this battle, so a description that arrives after the end (a reordered frame)
## is not drawn again.
var gold_bonuses_gone: Dictionary = {}
## The battle the two members above belong to.
var _gold_battle_id: String = ""


## "battle.gold.announced" (decoded by NetClient): the gold box is on its way.
func record_gold_announced(payload: Dictionary) -> void:
	_record_gold(payload, "pending")


## "battle.bonus.spawned" (decoded): the box is released.
func record_bonus_spawned(payload: Dictionary) -> void:
	_record_gold(payload, "spawned")


## "battle.bonus.taken" / "battle.bonus.removed": the box is gone.
func record_bonus_gone(bonus_id: String) -> void:
	_sync_gold_battle()
	gold_bonuses.erase(bonus_id)
	gold_bonuses_gone[bonus_id] = true


## "battle.bonus.state" (decoded): the join snapshot replaces whatever was recorded.
func record_bonus_state(pending: Array, spawned: Array) -> void:
	_sync_gold_battle()
	gold_bonuses = {}
	for entry: Variant in pending:
		if entry is Dictionary:
			_record_gold(entry as Dictionary, "pending")
	for entry: Variant in spawned:
		if entry is Dictionary:
			_record_gold(entry as Dictionary, "spawned")


## The recorded gold boxes of this battle as they stand now, in bonus-number order: copies whose `dropInMs` (pending)
## or `ageMs` (spawned) have been aged by the time since they arrived.
func recorded_gold_bonuses() -> Array[Dictionary]:
	_sync_gold_battle()
	var now_ms: int = Time.get_ticks_msec()
	var result: Array[Dictionary] = []
	for key: Variant in gold_bonuses:
		var entry: Dictionary = (gold_bonuses[key] as Dictionary).duplicate()
		var waited: int = maxi(now_ms - int(entry.get("arrivedMs", now_ms)), 0)
		if str(entry.get("phase", "")) == "pending":
			entry["dropInMs"] = maxi(int(entry.get("dropInMs", 0)) - waited, 0)
		else:
			entry["ageMs"] = int(entry.get("ageMs", 0)) + waited
		result.append(entry)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _gold_number(str(a.get("bonusId", ""))) < _gold_number(str(b.get("bonusId", ""))))
	return result


## Forgets every recorded gold box: a join, a leave, a lost socket, a cleared session.
func clear_gold_bonuses() -> void:
	gold_bonuses = {}
	gold_bonuses_gone = {}
	_gold_battle_id = current_battle_id


func _record_gold(payload: Dictionary, phase: String) -> void:
	_sync_gold_battle()
	var bonus_id: String = str(payload.get("bonusId", ""))
	if bonus_id.is_empty() or gold_bonuses_gone.has(bonus_id):
		return
	var entry: Dictionary = payload.duplicate()
	entry["phase"] = phase
	entry["arrivedMs"] = Time.get_ticks_msec()
	gold_bonuses[bonus_id] = entry


func _sync_gold_battle() -> void:
	if _gold_battle_id == current_battle_id:
		return
	clear_gold_bonuses()


## The number of a server bonus id ("gold_7" → 7), for a stable order; -1 when it has none.
static func _gold_number(bonus_id: String) -> int:
	var tail: String = bonus_id.get_slice("_", bonus_id.get_slice_count("_") - 1)
	return tail.to_int() if tail.is_valid_int() else -1


# --- Supplies + effects (docs/SUPPLIES_SPEC.md; owner request of 2026-09-24: TankiVerse parity) ----------------------
#
# The effects every tank of the battle this player is in is running, as the server last described them, with the tick
# each description arrived at — the gold box's pattern: the join snapshot `battle.effect.state` lands seconds before the
# battle screen has its world (or while the garage is open), so the screen replays it from here once it is installed,
# each clock aged by the time it waited. Supply COUNTS are not here: they live in [member garage] (`supplies`), patched
# by `battle.supply.used.count` through [method set_supply_count] and by every garage REST answer, so an in-battle
# purchase reaches the HUD at once (SUPPLIES_SPEC §2.7; the reference's `update_inventory` came only on garage close).

## player id → { effect id → { ends_at_msec: int, duration_ms: int, source: String } }. `ends_at_msec` is on the
## Time.get_ticks_msec() clock. Read it through [method effects_of] / [method recorded_effects].
var battle_effects: Dictionary = {}
## The joiner's own running supply locks from `battle.effect.state.cooldowns`: item id → ends_at_msec (normally empty,
## SUPPLIES_SPEC §2.3). Read it through [method own_supply_cooldowns].
var _own_supply_locks: Dictionary = {}
## The battle the two members above belong to.
var _effects_battle_id: String = ""


## Writes [param count] as the number of [param item_id] units this player holds, then emits EventBus.garage_updated
## with the whole GarageState (the supply bar and the garage re-read their counts from it). `battle.supply.used` carries
## the count left after the spend (SUPPLIES_SPEC §2.3); the reference drops the slot count on `activate_item`
## (InventoryItemModel.as:45-57).
func set_supply_count(item_id: String, count: int) -> void:
	if item_id.is_empty():
		return
	var supplies: Dictionary = {}
	var supplies_value: Variant = garage.get("supplies", {})
	if supplies_value is Dictionary:
		supplies = supplies_value
	supplies[item_id] = maxi(count, 0)
	garage["supplies"] = supplies
	EventBus.garage_updated.emit(garage)


## `battle.effect.started` (decoded): the effect starts, or a running one of the same id restarts its clock (the
## reference replace, Effect.java:19-42).
func record_effect_started(payload: Dictionary) -> void:
	_sync_effects_battle()
	var player_id: String = str(payload.get("playerId", ""))
	var effect: String = str(payload.get("effect", ""))
	if player_id.is_empty() or effect.is_empty():
		return
	var duration_ms: int = maxi(int(payload.get("durationMs", 0)), 0)
	var remaining_ms: int = maxi(int(payload.get("remainingMs", duration_ms)), 0)
	var table: Dictionary = battle_effects.get(player_id, {})
	table[effect] = {
		"ends_at_msec": Time.get_ticks_msec() + remaining_ms,
		"duration_ms": duration_ms,
		"source": str(payload.get("source", "supply")),
	}
	battle_effects[player_id] = table


## `battle.effect.ended` (decoded). An end for an effect not held is a no-op (SUPPLIES_SPEC §2.4 rule 8).
func record_effect_ended(player_id: String, effect: String) -> void:
	_sync_effects_battle()
	var table: Dictionary = battle_effects.get(player_id, {})
	if not table.erase(effect):
		return
	if table.is_empty():
		battle_effects.erase(player_id)


## `battle.effect.state` (decoded): the join snapshot replaces every recorded effect and the own locks.
func record_effect_state(payload: Dictionary) -> void:
	_sync_effects_battle()
	battle_effects = {}
	_own_supply_locks = {}
	var now_ms: int = Time.get_ticks_msec()
	var effects_value: Variant = payload.get("effects", [])
	if effects_value is Array:
		for entry: Variant in effects_value:
			if entry is Dictionary:
				record_effect_started(entry as Dictionary)
	var cooldowns_value: Variant = payload.get("cooldowns", [])
	if cooldowns_value is Array:
		for entry: Variant in cooldowns_value:
			if not (entry is Dictionary):
				continue
			var item_id: String = str((entry as Dictionary).get("itemId", ""))
			var remaining_ms: int = int((entry as Dictionary).get("remainingMs", 0))
			if not item_id.is_empty() and remaining_ms > 0:
				_own_supply_locks[item_id] = now_ms + remaining_ms


## The effects [param player_id] is running now: effect id → remaining milliseconds (> 0). Expired entries are left out
## (the server's `ended` removes them; this only hides one that is late).
func effects_of(player_id: String) -> Dictionary:
	_sync_effects_battle()
	var result: Dictionary = {}
	var table: Dictionary = battle_effects.get(player_id, {})
	var now_ms: int = Time.get_ticks_msec()
	for effect: Variant in table:
		var remaining: int = int((table[effect] as Dictionary).get("ends_at_msec", now_ms)) - now_ms
		if remaining > 0:
			result[effect] = remaining
	return result


## Every recorded effect of this battle as it stands now, for a replay: `{ playerId, effect, remainingMs, durationMs,
## source }` (the `battle.effect.state` entry shape), aged by the time since each arrived, expired ones left out.
func recorded_effects() -> Array[Dictionary]:
	_sync_effects_battle()
	var result: Array[Dictionary] = []
	var now_ms: int = Time.get_ticks_msec()
	for player_id: Variant in battle_effects:
		var table: Dictionary = battle_effects[player_id]
		for effect: Variant in table:
			var record: Dictionary = table[effect]
			var remaining: int = int(record.get("ends_at_msec", now_ms)) - now_ms
			if remaining <= 0:
				continue
			result.append({
				"playerId": str(player_id),
				"effect": str(effect),
				"remainingMs": remaining,
				"durationMs": int(record.get("duration_ms", remaining)),
				"source": str(record.get("source", "supply")),
			})
	return result


## The joiner's own supply locks from the join snapshot, aged: `[{ itemId, remainingMs }]` with remainingMs > 0.
func own_supply_cooldowns() -> Array[Dictionary]:
	_sync_effects_battle()
	var result: Array[Dictionary] = []
	var now_ms: int = Time.get_ticks_msec()
	for item_id: Variant in _own_supply_locks:
		var remaining: int = int(_own_supply_locks[item_id]) - now_ms
		if remaining > 0:
			result.append({"itemId": str(item_id), "remainingMs": remaining})
	return result


## Forgets the effects of [param player_id] (a kill: the reference hides that tank's indicators, TankModel.as:816), or
## every effect and the own locks when it is "" (a join, a leave, a lost socket, a cleared session).
func clear_effects(player_id: String = "") -> void:
	if player_id.is_empty():
		battle_effects = {}
		_own_supply_locks = {}
		_effects_battle_id = current_battle_id
		return
	battle_effects.erase(player_id)
	if player_id == own_player_id():
		_own_supply_locks = {}


func _sync_effects_battle() -> void:
	if _effects_battle_id == current_battle_id:
		return
	clear_effects()


# --- Mines (docs/MINES_SPEC.md; owner request of 2026-09-24: TankiVerse parity) -------------------------------------
#
# Every mine of the battle this player is in, as the server last described it, with the tick each description arrived
# at (the gold box's pattern): a mine placed while the battle screen is loading, or while the garage is open, is replayed
# from here once the screen's MineField is installed, its arming clock aged by the time it waited.

## mine id → `{ mineId, ownerId, position: Vector3, armed: bool, armInMs: int, arrivedMs: int }`.
var mines: Dictionary = {}
## The battle [member mines] belongs to.
var _mines_battle_id: String = ""


## "battle.mine.placed" (decoded): a new, unarmed mine.
func record_mine_placed(payload: Dictionary) -> void:
	_sync_mines_battle()
	var mine_id: String = str(payload.get("mineId", ""))
	if mine_id.is_empty():
		return
	var arm_in_ms: int = maxi(int(payload.get("armInMs", 0)), 0)
	mines[mine_id] = {
		"mineId": mine_id,
		"ownerId": str(payload.get("ownerId", "")),
		"position": payload.get("position", Vector3.ZERO),
		"armed": bool(payload.get("armed", false)),
		"armInMs": arm_in_ms,
		"arrivedMs": Time.get_ticks_msec(),
	}


## "battle.mine.armed".
func record_mine_armed(mine_id: String) -> void:
	_sync_mines_battle()
	if mines.has(mine_id):
		var entry: Dictionary = mines[mine_id]
		entry["armed"] = true
		entry["armInMs"] = 0


## "battle.mine.exploded" / "battle.mine.removed": the mine(s) are gone.
func record_mines_gone(mine_ids: PackedStringArray) -> void:
	_sync_mines_battle()
	for mine_id: String in mine_ids:
		mines.erase(mine_id)


## "battle.mine.state" (decoded): the join snapshot replaces every recorded mine.
func record_mine_state(entries: Array) -> void:
	_sync_mines_battle()
	mines = {}
	for entry: Variant in entries:
		if entry is Dictionary:
			record_mine_placed(entry as Dictionary)


## The recorded mines of this battle as they stand now, in id order: copies whose `armInMs` has been aged by the time
## since they arrived (an unarmed mine whose clock ran out stays unarmed until the server's `armed`).
func recorded_mines() -> Array[Dictionary]:
	_sync_mines_battle()
	var now_ms: int = Time.get_ticks_msec()
	var result: Array[Dictionary] = []
	for key: Variant in mines:
		var entry: Dictionary = (mines[key] as Dictionary).duplicate()
		var waited: int = maxi(now_ms - int(entry.get("arrivedMs", now_ms)), 0)
		entry["armInMs"] = maxi(int(entry.get("armInMs", 0)) - waited, 0)
		result.append(entry)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _gold_number(str(a.get("mineId", ""))) < _gold_number(str(b.get("mineId", ""))))
	return result


## Forgets every recorded mine: a join, a leave, a lost socket, a cleared session.
func clear_mines() -> void:
	mines = {}
	_mines_battle_id = current_battle_id


func _sync_mines_battle() -> void:
	if _mines_battle_id == current_battle_id:
		return
	clear_mines()


# --- Realtime caches (written by NetClient before it emits the matching EventBus signal) ---

## chat.history: replaces the cache, keeping only the newest MAX_CHAT_MESSAGES entries.
func replace_chat_messages(messages: Array) -> void:
	chat_messages = []
	var first_index: int = maxi(0, messages.size() - MAX_CHAT_MESSAGES)
	for i: int in range(first_index, messages.size()):
		var entry: Variant = messages[i]
		if entry is Dictionary:
			chat_messages.append((entry as Dictionary).duplicate(true))


## chat.message: appends and trims the oldest entries beyond MAX_CHAT_MESSAGES.
func append_chat_message(message: Dictionary) -> void:
	chat_messages.append(message.duplicate(true))
	var overflow: int = chat_messages.size() - MAX_CHAT_MESSAGES
	if overflow > 0:
		chat_messages = chat_messages.slice(overflow)


## battles.snapshot: replaces the cache with every entry that carries a non-empty id.
func replace_battles(new_battles: Array) -> void:
	battles = []
	player_pings = {}
	for entry: Variant in new_battles:
		if entry is Dictionary and not _battle_id(entry).is_empty():
			var copy: Dictionary = (entry as Dictionary).duplicate(true)
			battles.append(copy)
			_harvest_pings(copy)


## battle.upserted / battle.created: replaces the entry with the same id or appends it.
func upsert_battle(battle: Dictionary) -> void:
	var id: String = _battle_id(battle)
	if id.is_empty():
		return
	var copy: Dictionary = battle.duplicate(true)
	_harvest_pings(copy)
	for i: int in range(battles.size()):
		if _battle_id(battles[i]) == id:
			battles[i] = copy
			return
	battles.append(copy)


## battle.removed: erases the entry with that id (no-op when unknown).
func remove_battle(battle_id: String) -> void:
	for i: int in range(battles.size()):
		if _battle_id(battles[i]) == battle_id:
			battles.remove_at(i)
			return


## `battle.objectives` of the current battle, newer than the one kept: kept, then EventBus.objectives_updated.
##
## [param state] is kept as it is, not copied: NetClient hands over the payload it has just parsed and keeps no reference
## to it (perf pass, research perf.md C3: the deep copy was 10–14 µs of every 10 Hz snapshot, pcn_probe CP8 / CTF16).
func accept_objectives(state: Dictionary) -> void:
	if str(state.get("battleId", "")) != current_battle_id or current_battle_id.is_empty():
		return
	if int(state.get("revision", -1)) <= int(objective_state.get("revision", -1)):
		return
	if not state.get("flags", null) is Array or not state.get("points", null) is Array:
		return
	objective_state = state
	EventBus.objectives_updated.emit(objective_state)


# --- Objectives + round end (docs/OBJECTIVE_MODES.md "Rounds"; owner request of 2026-09-24: TankiVerse parity) -------


## `battle.round.state` of the current battle: kept with its arrival tick, then EventBus.round_state_updated. A new round
## (a higher `round`, running) forgets the previous round's results. [param state] is kept and stamped as it is, not
## copied, for the reason [method accept_objectives] gives.
func accept_round_state(state: Dictionary) -> void:
	if current_battle_id.is_empty() or str(state.get("battleId", "")) != current_battle_id:
		return
	var incoming: Dictionary = state
	incoming["receivedMs"] = Time.get_ticks_msec()
	if str(incoming.get("phase", "running")) == "running" \
			and int(incoming.get("round", 0)) > int(battle_results.get("round", 0)):
		battle_results = {}
	round_state = incoming
	EventBus.round_state_updated.emit(round_state)


## `battle.finished` of the current battle: kept with its arrival tick (the restart countdown ages from it), then
## EventBus.battle_finished.
func accept_battle_results(results: Dictionary) -> void:
	if current_battle_id.is_empty() or str(results.get("battleId", "")) != current_battle_id:
		return
	if not results.get("players", null) is Array:
		return
	battle_results = results.duplicate(true)
	battle_results["receivedMs"] = Time.get_ticks_msec()
	# Supplies port (docs/MINES_SPEC.md): the finish takes every mine off the field, on the server silently (P3 D7) and
	# on the client (`finishBattle` → `removeAllMines`, BattleMinesModel.as:298-301), so none is kept for a replay.
	clear_mines()
	EventBus.battle_finished.emit(battle_results)


## The round's time left right now, in ms: `remainingMs` aged by the time since it arrived; 0 with no limit or while finished.
func round_remaining_ms() -> int:
	if round_state.is_empty() or str(round_state.get("phase", "running")) != "running":
		return 0
	var elapsed: int = Time.get_ticks_msec() - int(round_state.get("receivedMs", Time.get_ticks_msec()))
	return maxi(0, int(round_state.get("remainingMs", 0)) - elapsed)


## The finish window's restart countdown right now, in ms (0 outside it).
func results_restart_in_ms() -> int:
	if battle_results.is_empty():
		return 0
	var elapsed: int = Time.get_ticks_msec() - int(battle_results.get("receivedMs", Time.get_ticks_msec()))
	return maxi(0, int(battle_results.get("restartInMs", 0)) - elapsed)


## Forgets the round, its results and the objectives: a join, a leave, a lost socket, a cleared session.
func clear_round_state() -> void:
	objective_state = {}
	round_state = {}
	battle_results = {}


## Returns the cached battle with [param battle_id], or {} when it is not listed.
func find_battle(battle_id: String) -> Dictionary:
	if battle_id.is_empty():
		return {}
	for entry: Variant in battles:
		if _battle_id(entry) == battle_id:
			return entry as Dictionary
	return {}


## Drops the battle list; NetClient calls this when the socket closes because the server
## forgets this player's team on disconnect and the next connect delivers a fresh snapshot.
## The pings go with it: they are measured per session, so every one of them is stale now.
## The mirrored health goes with them for the same reason — it is the health of a tank in a battle
## this player is no longer in, and showing it after a reconnect would be a number from a past life.
## Chat history is kept: it stays meaningful offline and is replaced on reconnect anyway.
func clear_battles() -> void:
	clear_combat_state()
	clear_round_state() # objectives port: no round, results or objectives outlive the battle list
	clear_gold_bonuses() # goldbox port
	clear_effects() # supplies port
	clear_mines() # supplies port
	battles = []
	player_pings = {}
	local_ping_ms = -1
	player_health = -1.0
	player_max_health = -1.0


func clear_session() -> void:
	clear_combat_state()
	clear_round_state() # objectives port
	clear_gold_bonuses() # goldbox port
	clear_effects() # supplies port
	clear_mines() # supplies port
	access_token = ""
	player = {}
	# Premium account: a logout is not an expiry, so no premium_changed(false) (no "has expired" notification).
	_premium_active = false
	current_battle_id = ""
	current_team = ""
	spectating = false
	pending_battle_entry_id = ""
	garage_catalog = []
	garage_server_time_offset = 0.0
	garage = {}
	# containers (GARAGE_SPEC.md §10): a lost pending request is recovered from GET .../pending after the next login.
	garage_containers = []
	garage_kits = []
	pending_container_open = {}
	chat_messages = []
	battles = []
	player_pings = {}
	local_ping_ms = -1
	player_health = -1.0
	player_max_health = -1.0
	# map_catalog is public data (GET /api/maps needs no auth): kept across sessions.
	EventBus.auth_state_changed.emit(false)


## Battle id as a String; "" for a non-Dictionary entry, a missing key or a JSON null.
static func _battle_id(entry: Variant) -> String:
	if not (entry is Dictionary):
		return ""
	var value: Variant = (entry as Dictionary).get("id", "")
	if value is String:
		return value
	return ""
