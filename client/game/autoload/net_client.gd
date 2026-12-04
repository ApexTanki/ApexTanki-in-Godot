extends Node
## NetClient — the only network code in the client.
## REST: one HTTPRequest child per call, freed afterwards.
## Realtime: a single WebSocketPeer polled in _process, dispatching PROTOCOL.md
## envelopes to EventBus signals and AppState side effects.

enum ConnectionState { DISCONNECTED, CONNECTING, CONNECTED }

const DEFAULT_HTTP_BASE_URL: String = "http://127.0.0.1:5000"
const DEFAULT_WS_URL: String = "ws://127.0.0.1:5000/ws"
const SETTING_HTTP_BASE_URL: String = "game/server/http_base_url"
const SETTING_WS_URL: String = "game/server/ws_url"

const REQUEST_TIMEOUT_SECONDS: float = 10.0
const PING_INTERVAL_SECONDS: float = 20.0
## How long a closed-by-us socket keeps being polled so its close frame is flushed.
const DRAIN_TIMEOUT_SECONDS: float = 3.0
const RECONNECT_BACKOFF_SECONDS: Array[float] = [1.0, 2.0, 4.0, 8.0, 15.0]

## The socket's receive ring (perf pass, research perf.md C8). ASSUMPTION: 1 MiB. The engine default (65 535 bytes, read
## from WebSocketPeer.new() on 4.7.2) is also the largest message the client can take at all: a frame of 64 KiB closes
## the connection (measured with a local peer: 63 KiB arrives, 64 KiB leaves the client STATE_CLOSED). The server's own
## limits allow bigger ones: chat.history is up to 100 messages of up to 300 characters (server appsettings.json
## "Chat"), and ArenaJson writes every non-ASCII character as a 6-byte \uXXXX escape, so a Georgian or Russian history
## reaches about 190 KB. 1 MiB is about five times that. A backlog larger than the ring is not dropped either way: the
## engine leaves it in the TCP stream until the ring has room (measured: 600 × 1 KB, 6 000 × 100 B and 12 000 × 40 B
## bursts sent to a client that was not polling all arrived, with the default ring and with this one).
const INBOUND_BUFFER_BYTES: int = 1024 * 1024
## Messages the receive ring holds (the engine default, kept explicit beside the ring it limits: 1 MiB of 256-byte
## messages). A fuller queue is back-pressure like a full ring, not a drop (measured with 256 and 4 096).
const MAX_QUEUED_PACKETS: int = 4096
## The main thread's share of a frame for received messages (perf pass, research perf.md C8). ASSUMPTION: after the
## first [constant MIN_PACKETS_PER_FRAME] of a frame, the rest wait in the receive ring for the next frame once this
## many microseconds are spent, so the backlog of a main-thread stall is spread over a few frames instead of one long
## catch-up frame (baseline: 12.9 ms after a 1.5 s stall, perf_battle --stall-ms=1500). Order is kept; nothing is
## dropped. A normal frame reads a few messages (16 players send about 240 a second: 4 a frame at 60 FPS), far below it.
## One edge: messages still queued when a later poll() takes the server's close frame can no longer be read (the peer
## reports none once closed, measured on 4.7.2) — as already happens today to messages that arrive in the close's own
## poll. A close ends everything they could have changed: [method _on_socket_closed] forgets the battle and the list, and
## the reconnect's snapshots rebuild them.
const PACKET_BUDGET_USEC: int = 4000
## Messages handled every frame whatever they cost, so the client always keeps up with the stream: 64 a frame is 1 280 a
## second even at 20 FPS, twice the ~650 a second a full 32-player battle sends (31 poses at 20 Hz plus the 10 Hz
## objectives). ASSUMPTION, like the budget above.
const MIN_PACKETS_PER_FRAME: int = 64
## The pose stream (docs/PROTOCOL.md "battle.tank.state", 20 Hz per remote tank) is most of the traffic, so
## [method _dispatch] tests it before the match walks its ~35 other arms.
const MSG_TANK_STATE: String = "battle.tank.state"
## The deepest overlap a `battle.tank.separate` may name, metres: two tanks cannot overlap by more than the widest
## hull's diagonal. ASSUMPTION (a sanity bound on a server number, like TankStateService's own).
const MAX_SEPARATE_DEPTH_M: float = 20.0

const CLOSE_CODE_NORMAL: int = 1000
const CLOSE_CODE_SESSION_EXPIRED: int = 4401
const CLOSE_CODE_SESSION_REPLACED: int = 4409
## This client is older than the server's Client:MinimumVersion (docs/PROTOCOL.md "Client version").
const CLOSE_CODE_CLIENT_OUTDATED: int = 4426
## What Godot reports for a socket that closed without a close frame - among others, a
## handshake the server refused with HTTP 401 before the upgrade.
const CLOSE_CODE_NOT_CLEAN: int = -1
## The handshake carries the version so the server can refuse an outdated client with 4426.
const HEADER_CLIENT_VERSION: String = "X-Arena-Client-Version"
const SETTING_CLIENT_VERSION: String = "application/config/version"
## After this many handshakes in a row that never opened, GET /api/players/me tells a lost
## session (401: back to the launcher) from a server that is down (keep retrying).
## ASSUMPTION: 3 - the probe comes about 3 s in (backoff 1 + 2 s); a server that is merely
## restarting answers the probe with a network error, and the retries simply go on.
const REFUSED_HANDSHAKES_BEFORE_PROBE: int = 3

const ERROR_CODE_NETWORK: String = "network"
const ERROR_CODE_BAD_RESPONSE: String = "bad_response"

const PATH_REGISTER: String = "/api/auth/register"
const PATH_LOGIN: String = "/api/auth/login"
const PATH_PROFILE: String = "/api/players/me"
const PATH_MAPS: String = "/api/maps"
const PATH_GARAGE_CATALOG: String = "/api/garage/catalog"
const PATH_GARAGE_ME: String = "/api/garage/me"
const PATH_GARAGE_BUY: String = "/api/garage/buy"
const PATH_GARAGE_UPGRADE: String = "/api/garage/upgrade"
const PATH_GARAGE_EQUIP: String = "/api/garage/equip"
## Protection modules (owner request of 2026-10-25, the 2018 garage): put a module in one of the three slots, empty a slot.
const PATH_GARAGE_RESISTANCES_EQUIP: String = "/api/garage/resistances/equip"
const PATH_GARAGE_RESISTANCES_UNEQUIP: String = "/api/garage/resistances/unequip"
## Skins (docs/GARAGE_2017_2019_SPEC.md §6.3; TASK 5): buy for crystals (ASSUMPTION A-SK-1, owner decision OD-9) and
## mount / unmount.
const PATH_GARAGE_SKINS_BUY: String = "/api/garage/skins/buy"
const PATH_GARAGE_SKINS_MOUNT: String = "/api/garage/skins/mount"
const PATH_GARAGE_SUPPLIES_BUY: String = "/api/garage/supplies/buy"
## Product kits (docs/KITS_SPEC.md §5): buy one for its price of the moment.
const PATH_GARAGE_KITS_BUY: String = "/api/garage/kits/buy"
# containers (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10)
const PATH_GARAGE_CONTAINERS_OPEN: String = "/api/garage/containers/open"
const PATH_GARAGE_CONTAINERS_PENDING: String = "/api/garage/containers/pending"
const PATH_GARAGE_CONTAINERS_ACK: String = "/api/garage/containers/ack"
const PATH_SHOP_PROMO: String = "/api/shop/promo"
## Premium account (owner request of 2026-10-25): the welcome alert was shown.
const PATH_PREMIUM_WELCOME_SEEN: String = "/api/premium/welcome-seen"

## Current realtime state (ConnectionState value). Read-only for other modules.
var connection_state: int = ConnectionState.DISCONNECTED

var _http_base_url: String = DEFAULT_HTTP_BASE_URL
var _ws_url: String = DEFAULT_WS_URL

var _ws: WebSocketPeer = null
## Sockets we closed ourselves; each entry is {"peer": WebSocketPeer, "remaining": float}.
var _draining_peers: Array[Dictionary] = []
## True between connect_realtime() and disconnect_realtime(); gates auto-reconnect.
var _reconnect_enabled: bool = false
var _reconnect_attempt: int = 0
## Seconds left until the next reconnect attempt; < 0 means no attempt scheduled.
var _reconnect_wait_seconds: float = -1.0
## True once the current socket reached STATE_OPEN.
var _socket_opened: bool = false
## Consecutive sockets that closed (-1) without ever opening: see REFUSED_HANDSHAKES_BEFORE_PROBE.
var _refused_handshakes: int = 0
## True while the /api/players/me probe of a refused handshake is in flight.
var _probing_session: bool = false
var _ping_accumulator: float = 0.0
var _warned_unknown_types: Dictionary = {}
## Envelope types whose malformed payload has already been reported (see [method _warn_malformed_once]).
var _warned_malformed_types: Dictionary = {}
## Message types whose last send the socket refused, reported once (see [method send_message]).
var _send_failed_types: Dictionary = {}


func _ready() -> void:
	# Socket polling and heartbeat replies must continue while a menu is open.
	process_mode = Node.PROCESS_MODE_ALWAYS
	var http_setting: String = str(ProjectSettings.get_setting(SETTING_HTTP_BASE_URL, DEFAULT_HTTP_BASE_URL)).strip_edges()
	if http_setting.is_empty():
		http_setting = DEFAULT_HTTP_BASE_URL
	_http_base_url = http_setting.trim_suffix("/")
	var ws_setting: String = str(ProjectSettings.get_setting(SETTING_WS_URL, DEFAULT_WS_URL)).strip_edges()
	if ws_setting.is_empty():
		ws_setting = DEFAULT_WS_URL
	_ws_url = ws_setting


func _exit_tree() -> void:
	_reconnect_enabled = false
	if _ws != null:
		_ws.close(CLOSE_CODE_NORMAL, "client_exit")
		_ws = null
	_draining_peers.clear()


func _process(delta: float) -> void:
	_poll_draining_peers(delta)
	_advance_reconnect_timer(delta)
	if _ws == null:
		return
	_ws.poll()
	var ready_state: WebSocketPeer.State = _ws.get_ready_state()
	match ready_state:
		WebSocketPeer.STATE_CONNECTING:
			pass
		WebSocketPeer.STATE_OPEN:
			_socket_opened = true
			if connection_state != ConnectionState.CONNECTED:
				_reconnect_attempt = 0
				_refused_handshakes = 0
				_ping_accumulator = 0.0
				_set_connection_state(ConnectionState.CONNECTED)
			# In arrival order, within this frame's budget; what is left stays queued in the socket for the next frame.
			var budget_start_usec: int = Time.get_ticks_usec()
			var handled: int = 0
			while _ws != null and _ws.get_available_packet_count() > 0:
				if handled >= MIN_PACKETS_PER_FRAME and Time.get_ticks_usec() - budget_start_usec >= PACKET_BUDGET_USEC:
					break
				var packet: PackedByteArray = _ws.get_packet()
				_handle_packet(packet)
				handled += 1
			if _ws == null:
				return
			_ping_accumulator += delta
			if _ping_accumulator >= PING_INTERVAL_SECONDS:
				_ping_accumulator = 0.0
				send_message("ping")
		WebSocketPeer.STATE_CLOSING:
			pass
		WebSocketPeer.STATE_CLOSED:
			var close_code: int = _ws.get_close_code()
			var close_reason: String = _ws.get_close_reason()
			_ws = null
			_on_socket_closed(close_code, close_reason)
		_:
			pass


# ---------------------------------------------------------------------------
# REST
# ---------------------------------------------------------------------------

## POST /api/auth/register → data = { accessToken, expiresAtUtc, player }.
func register(username: String, password: String) -> Dictionary:
	var body: Dictionary = { "username": username, "password": password }
	return await _request_json(HTTPClient.METHOD_POST, PATH_REGISTER, body, false)


## POST /api/auth/login → data = { accessToken, expiresAtUtc, player }.
func login(username: String, password: String) -> Dictionary:
	var body: Dictionary = { "username": username, "password": password }
	return await _request_json(HTTPClient.METHOD_POST, PATH_LOGIN, body, false)


## GET /api/players/me (Bearer) → data = PlayerProfile.
func fetch_profile() -> Dictionary:
	var result: Dictionary = await _request_json(HTTPClient.METHOD_GET, PATH_PROFILE, null, true)
	if result["ok"] and typeof(result["data"]) != TYPE_DICTIONARY:
		result["ok"] = false
		result["error_code"] = ERROR_CODE_BAD_RESPONSE
		result["error_message"] = "Profile response is not an object."
	return result


## GET /api/maps → data = Array of MapInfo.
func fetch_maps() -> Dictionary:
	var result: Dictionary = await _request_json(HTTPClient.METHOD_GET, PATH_MAPS, null, false)
	if result["ok"] and typeof(result["data"]) != TYPE_ARRAY:
		result["ok"] = false
		result["error_code"] = ERROR_CODE_BAD_RESPONSE
		result["error_message"] = "Maps response is not an array."
	return result


# --- Garage (docs/GARAGE_SPEC.md §2) ---------------------------------------------------------

## GET /api/garage/catalog (no auth) → data = { items: Array of GarageItem, serverTimeUtc }.
func fetch_garage_catalog() -> Dictionary:
	var result: Dictionary = await _request_json(HTTPClient.METHOD_GET, PATH_GARAGE_CATALOG, null, false)
	if not _require_object(result, "Garage catalog response"):
		return result
	var data: Dictionary = result["data"]
	if typeof(data.get("items", null)) != TYPE_ARRAY:
		_fail_bad_response(result, "Garage catalog response has no 'items' array.")
	return result


## GET /api/garage/me (Bearer) → data = GarageState.
func fetch_garage() -> Dictionary:
	var result: Dictionary = await _request_json(HTTPClient.METHOD_GET, PATH_GARAGE_ME, null, true)
	_require_object(result, "Garage state response")
	return result


## POST /api/garage/buy (Bearer) { itemId } → data = { player: PlayerProfile, garage: GarageState }.
## Like garage_buy_supply, a success is applied to AppState HERE (see [method _apply_garage_mutation]), so an answer that arrives
## after the garage screen was freed still lands; the screen only leaves its busy state and reports a failure.
func garage_buy(item_id: String) -> Dictionary:
	var body: Dictionary = { "itemId": item_id }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_BUY, body, true)
	_require_mutation_shape(result, "Garage buy response")
	_apply_garage_mutation(result)
	return result


## POST /api/garage/upgrade (Bearer) { itemId, expectedModification? } → data = { player, garage }. A success is applied
## to AppState here, as garage_buy does. [param expected_modification] is the owned modification the panel shows
## (docs/GARAGE_2017_2019_SPEC.md §6.3): the server buys the next one only from that one and answers 409
## `upgrade_state_changed` otherwise, so a request that arrives twice — a retry, a second device — cannot buy M{n+1} and
## then M{n+2}, the second at full price where the first was the free one of §2.4. Negative leaves the key out.
func garage_upgrade(item_id: String, expected_modification: int = -1) -> Dictionary:
	var body: Dictionary = { "itemId": item_id }
	if expected_modification >= 0:
		body["expectedModification"] = expected_modification
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_UPGRADE, body, true)
	_require_mutation_shape(result, "Garage upgrade response")
	_apply_garage_mutation(result)
	return result


## POST /api/garage/equip → data = { player, garage }. A success is applied to AppState here, as garage_buy does.
func garage_equip(item_id: String) -> Dictionary:
	var body: Dictionary = { "itemId": item_id }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_EQUIP, body, true)
	_require_mutation_shape(result, "Garage equip response")
	_apply_garage_mutation(result)
	return result


## POST /api/garage/resistances/equip (Bearer) { itemId, slot? } → data = { player, garage }: puts an owned protection module
## into slot [param slot] (0..2), or with a negative slot — the key left out — into the leftmost free one. The server
## answers 409 `resistance_slots_full`, `resistance_already_equipped`, `not_owned` or `equipment_change_disabled`. A
## success is applied to AppState here, as garage_buy does.
func garage_equip_resistance(item_id: String, slot: int = -1) -> Dictionary:
	var body: Dictionary = { "itemId": item_id }
	if slot >= 0:
		body["slot"] = slot
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_RESISTANCES_EQUIP, body, true)
	_require_mutation_shape(result, "Garage protection equip response")
	_apply_garage_mutation(result)
	return result


## POST /api/garage/resistances/unequip (Bearer) { slot } → data = { player, garage }: empties protection slot [param slot]
## (0..2). A success is applied to AppState here.
func garage_unequip_resistance(slot: int) -> Dictionary:
	var body: Dictionary = { "slot": slot }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_RESISTANCES_UNEQUIP, body, true)
	_require_mutation_shape(result, "Garage protection unequip response")
	_apply_garage_mutation(result)
	return result


## POST /api/garage/skins/buy (Bearer) { skinId } → data = { player, garage }: buys a skin for crystals at the catalog's
## price (docs/GARAGE_2017_2019_SPEC.md §4.3, §6.3) — TankiVerse's `garage;buy_skin` (TV server-main
## LobbyManager.java:386-388), not Tanki Online's rule, which had no crystal price (ASSUMPTION A-SK-1). No rank is asked
## (rule S2). A skin the player has answers 409 `skin_owned`. A success is applied to AppState here, as garage_buy does.
func garage_buy_skin(skin_id: String) -> Dictionary:
	var body: Dictionary = { "skinId": skin_id }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_SKINS_BUY, body, true)
	_require_mutation_shape(result, "Garage skin purchase response")
	_apply_garage_mutation(result)
	return result


## POST /api/garage/kits/buy (Bearer) { kitId, expectedPrice } → data = { player, garage } (docs/KITS_SPEC.md §5): the kit
## for its price of the moment. [param expected_price] is the price the player was shown: a different price on the server
## answers 409 `kit_price_changed` and charges nothing. A kit that is not on offer (out of the rotation, or the player
## has enough of it that the rest is cheaper) answers 409 `kit_unavailable`, a rank below the kit's 409 `rank_too_low`.
## A success is applied to AppState here, as garage_buy does.
func garage_buy_kit(kit_id: String, expected_price: int) -> Dictionary:
	var body: Dictionary = { "kitId": kit_id, "expectedPrice": expected_price }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_KITS_BUY, body, true)
	_require_mutation_shape(result, "Garage kit purchase response")
	_apply_garage_mutation(result)
	return result


## POST /api/garage/skins/mount (Bearer) { itemId, skinId | null } → data = { player, garage }: mounts an owned skin of
## the item, or with [param skin_id] "" — sent as null — goes back to the standard look (§6.3) — the original's
## `MountSkinItemModel.mountSkin` (ORIG projects/tanks/client/garage/skins/MountSkinItemModelServer.as; the "Standard
## settings" row mounts the item itself, ORIG alternativa/tanks/gui/skins/SkinDescription.as:118-122). A skin that is not
## owned or belongs to another item answers 409 `skin_not_owned`. Never refused in a battle (§4.5, rule S7). A success is
## applied to AppState here.
func garage_mount_skin(item_id: String, skin_id: String) -> Dictionary:
	var body: Dictionary = { "itemId": item_id, "skinId": skin_id if not skin_id.is_empty() else null }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_SKINS_MOUNT, body, true)
	_require_mutation_shape(result, "Garage skin mount response")
	_apply_garage_mutation(result)
	return result


func garage_mount_shot_effect(item_id: String, effect_id: String) -> Dictionary:
	var body: Dictionary = {"itemId": item_id, "effectId": effect_id if not effect_id.is_empty() else null}
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, "/api/garage/shot-effects/mount", body, true)
	_require_mutation_shape(result, "Garage shot effect mount response")
	_apply_garage_mutation(result)
	return result


## A successful { player, garage } answer of garage_buy / garage_upgrade / garage_equip / garage_buy_skin /
## garage_mount_skin
## goes into AppState exactly as
## garage_buy_supply puts its own: the profile (crystals) first, then the GarageState, whose garage_updated re-renders the
## screens and re-counts the battle HUD. An empty object is left out, as there.
func _apply_garage_mutation(result: Dictionary) -> void:
	if not bool(result.get("ok", false)) or not (result.get("data") is Dictionary):
		return
	var data: Dictionary = result["data"]
	if data.get("player") is Dictionary and not (data["player"] as Dictionary).is_empty():
		AppState.update_profile(data["player"] as Dictionary)
	if data.get("garage") is Dictionary and not (data["garage"] as Dictionary).is_empty():
		AppState.set_garage(data["garage"] as Dictionary)


## POST /api/garage/supplies/buy (Bearer) { itemId, quantity } → data = { player, garage }.
## The server validates quantity (1..9999, ItemInfoPanel.as:154-155 / LobbyManager.java:1146) and the rank; it is sent
## as-is so its error codes stay authoritative.
## Supplies rebuild (docs/GARAGE_SPEC.md §11, design C11; owner request of 2026-09-24: TankiVerse parity): a successful
## answer is applied to AppState HERE — the profile (crystals) and the GarageState, whose garage_updated re-counts the
## battle HUD at once — so a purchase answered after the in-battle garage was closed or freed still lands. The caller
## (GarageScreen) only leaves its busy state and reports a failure.
func garage_buy_supply(item_id: String, quantity: int) -> Dictionary:
	var body: Dictionary = { "itemId": item_id, "quantity": quantity }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_SUPPLIES_BUY, body, true)
	_require_mutation_shape(result, "Garage supply purchase response")
	if bool(result.get("ok", false)) and result.get("data") is Dictionary:
		var data: Dictionary = result["data"]
		if data.get("player") is Dictionary and not (data["player"] as Dictionary).is_empty():
			AppState.update_profile(data["player"] as Dictionary)
		if data.get("garage") is Dictionary and not (data["garage"] as Dictionary).is_empty():
			AppState.set_garage(data["garage"] as Dictionary)
	return result


# supplies port (docs/SUPPLIES_SPEC.md §2.7; owner request of 2026-09-24: TankiVerse parity): the battle activates a
# supply over the socket (`battle.supply.use`, BattleScreen), never over REST, so `garage_use_supply` / `use_supply` are
# gone. `POST /api/garage/supplies/use` stays on the server as a legacy wrapper of the same service.


# --- Garage containers (docs/GARAGE_SPEC.md §10, PROTOCOL.md "Garage containers") -------------

## POST /api/garage/containers/open (Bearer) { containerId, count, requestId } →
## data = { player, garage, opening: { requestId, containerId, count, createdAtUtc, rewards[] }, replayed }.
## Raw call like the other garage_* methods: the caller (scenes/garage/containers/container_flow.gd)
## applies the answer. A repeated request id is answered with the stored opening (replayed = true).
func garage_open_container(container_id: String, count: int, request_id: String) -> Dictionary:
	var body: Dictionary = { "containerId": container_id, "count": count, "requestId": request_id }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_CONTAINERS_OPEN, body, true)
	_require_mutation_shape(result, "Container opening response")
	if result["ok"]:
		var data: Dictionary = result["data"]
		var opening: Variant = data.get("opening", null)
		if typeof(opening) != TYPE_DICTIONARY or typeof((opening as Dictionary).get("rewards", null)) != TYPE_ARRAY:
			_fail_bad_response(result, "Container opening response has no 'opening.rewards' array.")
	return result


## GET /api/garage/containers/pending (Bearer) → data = { openings: [ opening, … ] } (oldest first):
## the openings whose reveal was never acknowledged.
func fetch_container_openings() -> Dictionary:
	var result: Dictionary = await _request_json(HTTPClient.METHOD_GET, PATH_GARAGE_CONTAINERS_PENDING, null, true)
	if not _require_object(result, "Pending container openings response"):
		return result
	var data: Dictionary = result["data"]
	if typeof(data.get("openings", null)) != TYPE_ARRAY:
		_fail_bad_response(result, "Pending container openings response has no 'openings' array.")
	return result


## POST /api/garage/containers/ack (Bearer) { requestId } → data = { ok: true }. Idempotent.
func garage_ack_container_opening(request_id: String) -> Dictionary:
	var body: Dictionary = { "requestId": request_id }
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_GARAGE_CONTAINERS_ACK, body, true)
	_require_object(result, "Container acknowledgement response")
	return result



## Round-trip time in milliseconds the server measured for this connection, -1 while it has none
## (PROTOCOL.md → heartbeat). It is the server's own number, the same one the battle roster
## publishes to the other players, not a second measurement taken here.
func local_ping_ms() -> int:
	return AppState.local_ping_ms


## Downgrades an ok result to bad_response unless data is a Dictionary. Returns the final ok flag.
func _require_object(result: Dictionary, what: String) -> bool:
	if not result["ok"]:
		return false
	if typeof(result["data"]) != TYPE_DICTIONARY:
		_fail_bad_response(result, what + " is not an object.")
		return false
	return true


## Mutations answer { player, garage }; both must be objects because the caller feeds them
## straight into AppState.update_profile() / AppState.set_garage().
func _require_mutation_shape(result: Dictionary, what: String) -> void:
	if not _require_object(result, what):
		return
	var data: Dictionary = result["data"]
	if typeof(data.get("player", null)) != TYPE_DICTIONARY:
		_fail_bad_response(result, what + " has no 'player' object.")
		return
	if typeof(data.get("garage", null)) != TYPE_DICTIONARY:
		_fail_bad_response(result, what + " has no 'garage' object.")


func _fail_bad_response(result: Dictionary, message: String) -> void:
	result["ok"] = false
	result["error_code"] = ERROR_CODE_BAD_RESPONSE
	result["error_message"] = message


func _make_result() -> Dictionary:
	return { "ok": false, "status": 0, "data": null, "error_code": "", "error_message": "" }


## Performs one JSON REST call. Always resolves to the result Dictionary shape
## from ARCHITECTURE.md; never throws, never leaves an HTTPRequest node behind.
func _request_json(method: HTTPClient.Method, path: String, body: Variant = null, authed: bool = false) -> Dictionary:
	var result: Dictionary = _make_result()

	var headers: PackedStringArray = PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
	])
	if authed:
		if AppState.access_token.is_empty():
			push_warning("NetClient: authed request to %s without a token." % path)
		else:
			headers.append("Authorization: Bearer " + AppState.access_token)

	var body_text: String = ""
	if body != null:
		body_text = JSON.stringify(body)

	var request: HTTPRequest = HTTPRequest.new()
	request.timeout = REQUEST_TIMEOUT_SECONDS
	request.use_threads = false
	add_child(request)

	var url: String = _http_base_url + path
	var start_error: Error = request.request(url, headers, method, body_text)
	if start_error != OK:
		request.queue_free()
		result["error_code"] = ERROR_CODE_NETWORK
		result["error_message"] = "Could not start HTTP request (error %d)." % start_error
		return result

	var response: Array = await request.request_completed
	request.queue_free()
	if not is_instance_valid(self):
		return result

	if response.size() < 4:
		result["error_code"] = ERROR_CODE_NETWORK
		result["error_message"] = "Malformed HTTPRequest completion."
		return result

	var transport_result: int = int(response[0])
	var status: int = int(response[1])
	var response_body: PackedByteArray = response[3]
	result["status"] = status

	if transport_result != HTTPRequest.RESULT_SUCCESS:
		result["error_code"] = ERROR_CODE_NETWORK
		result["error_message"] = "HTTP transport error %d." % transport_result
		return result

	var is_success_status: bool = status >= 200 and status < 300
	var body_string: String = response_body.get_string_from_utf8()
	var parsed: Variant = null
	if not body_string.strip_edges().is_empty():
		parsed = JSON.parse_string(body_string)
		if parsed == null:
			result["error_code"] = ERROR_CODE_BAD_RESPONSE
			result["error_message"] = "Response body is not valid JSON (HTTP %d)." % status
			return result

	if is_success_status:
		result["ok"] = true
		result["data"] = parsed
		return result

	result["data"] = parsed
	result["error_code"] = "http_%d" % status
	result["error_message"] = ""
	if typeof(parsed) == TYPE_DICTIONARY:
		var parsed_dict: Dictionary = parsed
		var error_value: Variant = parsed_dict.get("error", null)
		if typeof(error_value) == TYPE_DICTIONARY:
			var error_dict: Dictionary = error_value
			var code_value: Variant = error_dict.get("code", "")
			if typeof(code_value) == TYPE_STRING and not str(code_value).is_empty():
				result["error_code"] = code_value
			var message_value: Variant = error_dict.get("message", "")
			if typeof(message_value) == TYPE_STRING:
				result["error_message"] = message_value
	return result


# ---------------------------------------------------------------------------
# Realtime — public API
# ---------------------------------------------------------------------------

## Opens the WebSocket using AppState.access_token. Idempotent while a socket
## is connecting or open. Enables auto-reconnect until disconnect_realtime().
func connect_realtime() -> void:
	if AppState.access_token.is_empty():
		push_warning("NetClient: connect_realtime() called without an access token.")
		return
	_reconnect_enabled = true
	_reconnect_wait_seconds = -1.0
	_reconnect_attempt = 0
	_refused_handshakes = 0
	if _ws != null:
		var ready_state: WebSocketPeer.State = _ws.get_ready_state()
		if ready_state == WebSocketPeer.STATE_CONNECTING or ready_state == WebSocketPeer.STATE_OPEN:
			return
		_retire_socket(_ws)
		_ws = null
	_open_socket()


## Stops auto-reconnect and closes the socket. Safe to call at any time.
func disconnect_realtime() -> void:
	_reconnect_enabled = false
	_reconnect_wait_seconds = -1.0
	_reconnect_attempt = 0
	if _ws != null:
		var peer: WebSocketPeer = _ws
		_ws = null
		_retire_socket(peer)
	_forget_battle_membership()
	AppState.clear_battles()
	_set_connection_state(ConnectionState.DISCONNECTED)


## NEVER rename to is_connected (shadows Object.is_connected).
func is_realtime_connected() -> bool:
	return connection_state == ConnectionState.CONNECTED


## Sends { "type": type, "payload": payload }. Returns false when the socket is not open, or when the
## socket refused the frame (its outbound buffer is full while it stays open).
##
## A refusal is reported ONCE per message type until a send of that type goes through again: a stalled
## uplink refuses the pose stream's every attempt, and a warning with a backtrace per attempt costs
## frames exactly when the client is already struggling.
func send_message(type: String, payload: Dictionary = {}) -> bool:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	var envelope: Dictionary = { "type": type, "payload": payload }
	var send_error: Error = _ws.send_text(JSON.stringify(envelope))
	if send_error != OK:
		if not _send_failed_types.has(type):
			_send_failed_types[type] = true
			push_warning("NetClient: send_text failed for '%s' (error %d); further failures of this type are silent until one goes through." % [type, send_error])
		return false
	if not _send_failed_types.is_empty():
		_send_failed_types.erase(type)
	return true


# ---------------------------------------------------------------------------
# Realtime — socket lifecycle
# ---------------------------------------------------------------------------

func _open_socket() -> void:
	var peer: WebSocketPeer = WebSocketPeer.new()
	peer.inbound_buffer_size = INBOUND_BUFFER_BYTES
	peer.max_queued_packets = MAX_QUEUED_PACKETS
	peer.handshake_headers = PackedStringArray([
		"Authorization: Bearer " + AppState.access_token,
		HEADER_CLIENT_VERSION + ": " + str(ProjectSettings.get_setting(SETTING_CLIENT_VERSION, "")),
	])
	var connect_error: Error = peer.connect_to_url(_ws_url)
	if connect_error != OK:
		push_warning("NetClient: connect_to_url(%s) failed (error %d)." % [_ws_url, connect_error])
		_set_connection_state(ConnectionState.DISCONNECTED)
		_schedule_reconnect()
		return
	_ws = peer
	_socket_opened = false
	_ping_accumulator = 0.0
	_set_connection_state(ConnectionState.CONNECTING)


## Moves a socket we no longer use into the drain list so its close frame is flushed.
func _retire_socket(peer: WebSocketPeer) -> void:
	if peer == null:
		return
	var ready_state: WebSocketPeer.State = peer.get_ready_state()
	if ready_state == WebSocketPeer.STATE_CLOSED:
		return
	if ready_state == WebSocketPeer.STATE_OPEN or ready_state == WebSocketPeer.STATE_CONNECTING:
		peer.close(CLOSE_CODE_NORMAL, "client_disconnect")
	_draining_peers.append({ "peer": peer, "remaining": DRAIN_TIMEOUT_SECONDS })


func _poll_draining_peers(delta: float) -> void:
	if _draining_peers.is_empty():
		return
	var index: int = _draining_peers.size() - 1
	while index >= 0:
		var entry: Dictionary = _draining_peers[index]
		var peer: WebSocketPeer = entry.get("peer", null) as WebSocketPeer
		var remaining: float = float(entry.get("remaining", 0.0)) - delta
		var finished: bool = peer == null
		if not finished:
			peer.poll()
			finished = peer.get_ready_state() == WebSocketPeer.STATE_CLOSED or remaining <= 0.0
		if finished:
			_draining_peers.remove_at(index)
		else:
			entry["remaining"] = remaining
		index -= 1


func _on_socket_closed(close_code: int, close_reason: String) -> void:
	_forget_battle_membership()
	# The cached list is stale once the socket is gone; the reconnect snapshot rebuilds it.
	AppState.clear_battles()
	_set_connection_state(ConnectionState.DISCONNECTED)
	var opened: bool = _socket_opened
	_socket_opened = false
	match close_code:
		CLOSE_CODE_SESSION_EXPIRED:
			_handle_session_lost("ERROR_SESSION_EXPIRED")
		CLOSE_CODE_SESSION_REPLACED:
			_handle_session_lost("ERROR_SESSION_REPLACED")
		CLOSE_CODE_CLIENT_OUTDATED:
			_handle_session_lost("ERROR_CLIENT_OUTDATED", SceneRouter.LEAVE_UPDATE)
		_:
			if close_code != CLOSE_CODE_NORMAL:
				push_warning("NetClient: socket closed (code %d, reason '%s')." % [close_code, close_reason])
			if close_code == CLOSE_CODE_NOT_CLEAN and not opened:
				_refused_handshakes += 1
				if _refused_handshakes >= REFUSED_HANDSHAKES_BEFORE_PROBE:
					_probe_refused_session()
					return
			_schedule_reconnect()


## The server drops this player from any team the moment the socket closes (ARCHITECTURE.md
## "On disconnect the player is removed from any team"). Mirror that locally so MapPanel never
## keeps offering MAP_LEAVE for a battle the player is no longer in; the post-reconnect
## battles.snapshot then shows the real rosters.
func _forget_battle_membership() -> void:
	var battle_id: String = AppState.current_battle_id
	if battle_id.is_empty() and AppState.current_team.is_empty():
		return
	AppState.current_battle_id = ""
	AppState.current_team = ""
	AppState.spectating = false # spectator mode: the server forgets a spectator on disconnect as it forgets a seat
	AppState.pending_battle_entry_id = ""
	AppState.clear_round_state() # objectives port: the objectives, the round and its results
	AppState.clear_gold_bonuses() # goldbox port
	AppState.clear_effects() # supplies port
	AppState.clear_mines() # supplies port
	AppState.clear_combat_state()
	EventBus.battle_left.emit(battle_id)


## 4401 / 4409 / 4426: the session is gone (or this client may not play). Clear it, tell the
## player, hand back to the launcher, no reconnect. The client cannot re-authenticate by
## itself - the only login form in the product is the launcher's - so leave_to_launcher() is
## where this ends; the launcher renews a remembered session without the password, and for
## 4426 ([param launcher_reason] LEAVE_UPDATE) comes up showing UPDATE.
func _handle_session_lost(toast_key: String, launcher_reason: String = "") -> void:
	_reconnect_enabled = false
	_reconnect_wait_seconds = -1.0
	_reconnect_attempt = 0
	_refused_handshakes = 0
	AppState.clear_session()
	EventBus.toast_requested.emit(tr(toast_key))
	SceneRouter.leave_to_launcher(launcher_reason)


## Handshakes keep being refused before the upgrade (Godot sees close -1, the same as a
## server that is down). Ask the REST API once: 401 means this token will never be accepted
## again (the session was logged out, or the account is gone), so hand back to the launcher
## instead of retrying forever; anything else is an outage, and the retries go on.
func _probe_refused_session() -> void:
	if _probing_session:
		return
	_probing_session = true
	var result: Dictionary = await fetch_profile()
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_probing_session = false
	_refused_handshakes = 0
	if not _reconnect_enabled or not AppState.is_authenticated():
		return
	if int(result.get("status", 0)) == 401:
		_handle_session_lost("ERROR_SESSION_EXPIRED")
		return
	_schedule_reconnect()


func _schedule_reconnect() -> void:
	if not _reconnect_enabled:
		return
	if not AppState.is_authenticated():
		return
	if _reconnect_wait_seconds >= 0.0:
		return
	var backoff_index: int = mini(_reconnect_attempt, RECONNECT_BACKOFF_SECONDS.size() - 1)
	_reconnect_wait_seconds = RECONNECT_BACKOFF_SECONDS[backoff_index]
	_reconnect_attempt += 1


func _advance_reconnect_timer(delta: float) -> void:
	if _reconnect_wait_seconds < 0.0:
		return
	_reconnect_wait_seconds -= delta
	if _reconnect_wait_seconds > 0.0:
		return
	_reconnect_wait_seconds = -1.0
	if not _reconnect_enabled or not AppState.is_authenticated():
		return
	if _ws != null:
		return
	_open_socket()


func _set_connection_state(new_state: int) -> void:
	if connection_state == new_state:
		return
	connection_state = new_state
	EventBus.connection_state_changed.emit(connection_state)


# ---------------------------------------------------------------------------
# Realtime — incoming envelopes (PROTOCOL.md → "Client dispatch table")
# ---------------------------------------------------------------------------

func _handle_packet(packet: PackedByteArray) -> void:
	var text_value: String = packet.get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text_value)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("NetClient: ignoring non-object WebSocket frame.")
		return
	var envelope: Dictionary = parsed
	var type_value: Variant = envelope.get("type", "")
	if typeof(type_value) != TYPE_STRING:
		push_warning("NetClient: ignoring envelope without a string 'type'.")
		return
	var message_type: String = type_value
	var payload: Dictionary = {}
	var payload_value: Variant = envelope.get("payload", {})
	if typeof(payload_value) == TYPE_DICTIONARY:
		payload = payload_value
	_dispatch(message_type, payload)


func _dispatch(message_type: String, payload: Dictionary) -> void:
	# One other player's pose, relayed by the server without the sender (docs/PROTOCOL.md
	# "battle.tank.state"). At about 20 messages a second per player, so a malformed one is
	# reported ONCE per envelope type, the way an unknown type is, and not per packet. Tested before
	# the match: it is most of the traffic, and the match would compare it with ~35 arms first.
	if message_type == MSG_TANK_STATE:
		_handle_tank_state(payload, MSG_TANK_STATE)
		return
	match message_type:
		"welcome":
			# Premium account (owner request of 2026-10-25): the server's clock first, so the profile's premiumUntilUtc
			# is judged on it the moment the profile lands.
			var server_time_value: Variant = payload.get("serverTimeUtc", null)
			if server_time_value is String:
				AppState.set_server_time(server_time_value)
			var player_value: Variant = payload.get("player", null)
			if typeof(player_value) == TYPE_DICTIONARY:
				# AppState.update_profile emits EventBus.profile_updated itself.
				AppState.update_profile(player_value)
		"pong":
			pass
		# The server probes every session's round trip (docs/BATTLE_HUD_SPEC.md §3): answer at once
		# with the same id, and keep the value it measured — that is the number the other players
		# see for us in the battle roster, so the scoreboard never shows two different pings.
		"heartbeat":
			var beat_id: Variant = payload.get("id", 0)
			if beat_id is float or beat_id is int:
				var beat: int = int(beat_id)
				if beat > 0:
					send_message("heartbeat.ack", { "id": beat })
			var ping_value: Variant = payload.get("pingMs", null)
			if ping_value is float or ping_value is int:
				AppState.set_local_ping_ms(int(ping_value))
			else:
				AppState.set_local_ping_ms(-1)
		# Chat and battle envelopes are mirrored into AppState *before* the signal fires so
		# panels created later (LOBBY↔GARAGE re-instantiates them) can seed from the cache.
		"chat.history":
			var messages: Array = []
			var messages_value: Variant = payload.get("messages", [])
			if typeof(messages_value) == TYPE_ARRAY:
				messages = messages_value
			AppState.replace_chat_messages(messages)
			EventBus.chat_history_received.emit(messages)
		"chat.message":
			var message_value: Variant = payload.get("message", null)
			if typeof(message_value) == TYPE_DICTIONARY:
				AppState.append_chat_message(message_value)
				EventBus.chat_message_received.emit(message_value)
		"battles.snapshot":
			var battles: Array = []
			var battles_value: Variant = payload.get("battles", [])
			if typeof(battles_value) == TYPE_ARRAY:
				battles = battles_value
			AppState.replace_battles(battles)
			EventBus.battles_snapshot_received.emit(battles)
		# This envelope is also how kills / deaths / score reach the client: PlayerRef carries all
		# three now (PROTOCOL.md "Battle"). They need no arm of their own: upsert_battle() deep-copies
		# the whole record so the keys ride along, and AppState.battle_roster() is where the
		# scoreboard picks them up.
		"battle.upserted":
			var battle_value: Variant = payload.get("battle", null)
			if typeof(battle_value) == TYPE_DICTIONARY:
				AppState.upsert_battle(battle_value)
				EventBus.battle_upserted.emit(battle_value)
		"battle.removed":
			var removed_id: Variant = payload.get("battleId", "")
			if typeof(removed_id) == TYPE_STRING and not str(removed_id).is_empty():
				AppState.remove_battle(removed_id)
				EventBus.battle_removed.emit(removed_id)
		"battle.created":
			var created_value: Variant = payload.get("battle", null)
			if typeof(created_value) == TYPE_DICTIONARY:
				AppState.upsert_battle(created_value)
				EventBus.battle_upserted.emit(created_value)
				# battle_create (docs/BATTLE_SPEC.md §8.8): "battle.created" goes to the creator alone, and the
				# reference selects the creator's new battle and opens its details (BattleSelectModel.as:367-371,
				# :826 `battleToSelect`) — owner request of 2026-09-24: TankiVerse parity; until then creating never
				# selected. The battle list does the selecting.
				EventBus.battle_created.emit(created_value)
		# --- Objectives + round end (docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse parity) ----------------
		# AppState checks the battle id, mirrors the payload and emits the EventBus signal itself.
		"battle.objectives":
			AppState.accept_objectives(payload)
		"battle.round.state":
			AppState.accept_round_state(payload)
		"battle.finished":
			AppState.accept_battle_results(payload)
		"battle.joined":
			var joined_id: Variant = payload.get("battleId", "")
			# Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): the answer to our `battle.spectate` carries `spectator: true`
			# and NO `team` key (PROTOCOL.md "battle.joined"; the reference's `init_battle_model` with `"spectator": true`,
			# server-main JSONUtils.java:699-707), so `team` is optional exactly then and reads as "" — a player's frame
			# still needs its String team. Any other type of `spectator` (a server that never sends it) reads false.
			var spectator_value: Variant = payload.get("spectator", false)
			var is_spectator: bool = spectator_value is bool and spectator_value
			var team_value: Variant = payload.get("team", "")
			if is_spectator and typeof(team_value) != TYPE_STRING:
				team_value = ""
			if typeof(joined_id) == TYPE_STRING and typeof(team_value) == TYPE_STRING:
				AppState.clear_combat_state()
				AppState.clear_round_state()
				AppState.clear_gold_bonuses() # goldbox port: the join snapshot follows
				AppState.current_battle_id = joined_id
				AppState.clear_effects() # supplies port: the join snapshots follow
				AppState.clear_mines() # supplies port
				AppState.current_team = team_value
				AppState.spectating = is_spectator
				EventBus.battle_joined.emit(joined_id, team_value)
		"battle.left":
			var left_id: Variant = payload.get("battleId", "")
			if typeof(left_id) != TYPE_STRING:
				left_id = ""
			AppState.clear_round_state()
			AppState.clear_gold_bonuses() # goldbox port
			AppState.current_battle_id = ""
			AppState.clear_effects() # supplies port
			AppState.clear_mines() # supplies port
			AppState.current_team = ""
			AppState.spectating = false # spectator mode: `battle.leave` ends the watching too (BATTLE_SPEC.md §8.9)
			AppState.pending_battle_entry_id = ""
			AppState.clear_combat_state()
			EventBus.battle_left.emit(left_id)
			if str(payload.get("reason", "")) == "afk":
				EventBus.toast_queued.emit(tr("BATTLE_AFK_KICKED"))
		"battle.combat.states":
			var combat_entries: Variant = payload.get("states", [])
			if combat_entries is Array:
				for entry: Variant in combat_entries:
					if entry is Dictionary:
						AppState.record_combat_state(entry)
						EventBus.combat_state_updated.emit(AppState.combat_state(str(entry.get("playerId", ""))))
		# --- Respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn"; owner request of 2026-09-24) -------------
		# Same rule: the combat-state record first, then the signal. The spawn point is decoded here into a
		# Vector3 + yaw with a `hasPosition` flag, because the server omits both for a map its catalog lacks.
		"battle.respawned":
			var respawned_id: String = _read_id(payload, "playerId")
			if respawned_id.is_empty():
				push_warning("NetClient: battle.respawned without a playerId ignored.")
			else:
				var respawned: Dictionary = _decode_spawn(payload)
				respawned["playerId"] = respawned_id
				respawned["health"] = _read_float(payload, "health")
				respawned["maxHealth"] = _read_float(payload, "maxHealth")
				respawned["activationDelayMs"] = _read_int(payload, "activationDelayMs")
				# What this life is built from (docs/PROTOCOL.md `battle.respawned.loadout`): the server reads the skins
				# at every spawn (docs/GARAGE_2017_2019_SPEC.md §6.7.4). Absent on an older server.
				var respawn_loadout: Variant = payload.get("loadout")
				if respawn_loadout is Dictionary:
					respawned["loadout"] = (respawn_loadout as Dictionary).duplicate(true)
				AppState.record_combat_state({"playerId": respawned_id, "health": respawned["health"],
					"maxHealth": respawned["maxHealth"], "alive": true, "state": "newcome",
					"incarnation": respawned["incarnation"], "respawnInMs": 0,
					"activationInMs": respawned["activationDelayMs"]})
				EventBus.tank_respawned.emit(respawned)
		"battle.spawn.prepare":
			EventBus.spawn_prepared.emit(_decode_spawn(payload))
		# --- Notifications (docs/PROTOCOL.md "battle.notice"; owner request of 2026-09-24) ----------------------------
		# Nothing to mirror: a notice is a line on screen, never state, and a late joiner must not see an old one.
		"battle.notice":
			var notice_battle: String = _read_id(payload, "battleId")
			var notice_kind: String = _read_id(payload, "kind")
			if notice_kind.is_empty() or notice_battle.is_empty():
				push_warning("NetClient: battle.notice without a battleId or kind ignored.")
			elif notice_battle == AppState.current_battle_id:
				EventBus.battle_notice.emit(payload)
		# --- Chat commands + battle chat (docs/CHAT_COMMANDS_SPEC.md §4, §6.7; owner request of 2026-09-24) -------------
		# The battle chat is live only, like a notice: no AppState mirror, no replay on a late join (the reference keeps no
		# battle chat history). BattleChat sends "battle.chat.send" itself through send_message(); its refusals come back
		# as ordinary "error" envelopes (requestType "battle.chat.send") and are toasted like the lobby's.
		"battle.chat.message":
			var chat_battle: String = _read_id(payload, "battleId")
			if chat_battle.is_empty():
				push_warning("NetClient: battle.chat.message without a battleId ignored.")
			elif chat_battle == AppState.current_battle_id:
				EventBus.battle_chat_message.emit(payload)
		"battle.chat.system":
			var chat_system_battle: String = _read_id(payload, "battleId")
			if chat_system_battle.is_empty():
				push_warning("NetClient: battle.chat.system without a battleId ignored.")
			elif chat_system_battle == AppState.current_battle_id:
				EventBus.battle_chat_system.emit(payload)
		# Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): a spectator's chat line, to every player and spectator of the
		# battle (PROTOCOL.md "battle.spectator.message"; the reference's `spectator_message`, SpectatorChatModel.java:172).
		# The battle chat's rule: live only, filtered on the battle, no mirror.
		"battle.spectator.message":
			var spectator_battle: String = _read_id(payload, "battleId")
			if spectator_battle.is_empty():
				push_warning("NetClient: battle.spectator.message without a battleId ignored.")
			elif spectator_battle == AppState.current_battle_id:
				EventBus.battle_spectator_message.emit(payload)
		# The reply to our own lobby chat command, shown as a system row of the lobby chat (ChatMessageRow renders a
		# `system` dict through ChatSystemText). Mirrored like "chat.message", so the row survives a LOBBY<->GARAGE
		# re-creation of the panel.
		"chat.system":
			var system_code: String = _read_id(payload, "code")
			if system_code.is_empty():
				push_warning("NetClient: chat.system without a code; shown with its text.")
			var system_line: Dictionary = {"id": 0, "playerId": "", "username": "", "text": _read_id(payload, "text"),
				"code": system_code, "system": true, "sentAtUtc": ""}
			AppState.append_chat_message(system_line)
			EventBus.chat_message_received.emit(system_line)
		# --- Gold box (docs/PROTOCOL.md "Gold box"; owner request of 2026-09-24: TankiVerse parity, DECISIONS X2) -------
		# Only for the battle this client is in; recorded in AppState first (a box that arrives while the map loads is
		# replayed from there), then emitted. The refusal is ours alone and never a toast.
		"battle.gold.announced", "battle.bonus.spawned":
			var gold: Dictionary = _decode_gold(payload)
			if gold.is_empty():
				push_warning("NetClient: %s without a battleId or bonusId ignored." % message_type)
			elif str(gold["battleId"]) == AppState.current_battle_id:
				if message_type == "battle.gold.announced":
					AppState.record_gold_announced(gold)
					EventBus.gold_announced.emit(gold)
				else:
					AppState.record_bonus_spawned(gold)
					EventBus.bonus_spawned.emit(gold)
		"battle.bonus.taken", "battle.bonus.removed":
			var gone_battle: String = _read_id(payload, "battleId")
			var gone_id: String = _read_id(payload, "bonusId")
			if gone_battle.is_empty() or gone_id.is_empty():
				push_warning("NetClient: %s without a battleId or bonusId ignored." % message_type)
			elif gone_battle == AppState.current_battle_id:
				AppState.record_bonus_gone(gone_id)
				var gone: Dictionary = payload.duplicate()
				if message_type == "battle.bonus.taken":
					gone["crystals"] = _read_int(payload, "crystals")
					EventBus.bonus_taken.emit(gone)
				else:
					EventBus.bonus_removed.emit(gone)
		"battle.bonus.state":
			var state_battle: String = _read_id(payload, "battleId")
			if not state_battle.is_empty() and state_battle == AppState.current_battle_id:
				var pending_golds: Array = []
				var spawned_golds: Array = []
				for key: String in ["pending", "bonuses"]:
					var list_value: Variant = payload.get(key, [])
					if not (list_value is Array):
						continue
					for entry_value: Variant in list_value as Array:
						if entry_value is Dictionary:
							var decoded: Dictionary = _decode_gold(entry_value as Dictionary)
							if not decoded.is_empty():
								(pending_golds if key == "pending" else spawned_golds).append(decoded)
				AppState.record_bonus_state(pending_golds, spawned_golds)
				EventBus.bonus_state.emit(payload)
		"battle.bonus.refused":
			var refused_battle: String = _read_id(payload, "battleId")
			if refused_battle.is_empty() or refused_battle == AppState.current_battle_id:
				EventBus.bonus_refused.emit(_read_id(payload, "bonusId"), _read_id(payload, "code"))
		# --- Supplies + effects (docs/SUPPLIES_SPEC.md §2; owner request of 2026-09-24: TankiVerse parity) --------------
		# Only for the battle this client is in; AppState first (the count, the effect table), then the signal. A refusal
		# is ours alone and never a toast (the reference answers a refused `activate_item` with nothing at all).
		"battle.supply.used":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var used: Dictionary = _decode_supply_used(payload)
				if str(used["itemId"]).is_empty():
					push_warning("NetClient: battle.supply.used without an itemId ignored.")
				else:
					AppState.set_supply_count(str(used["itemId"]), int(used["count"]))
					EventBus.supply_used.emit(used)
		"battle.supply.refused":
			var supply_refused_battle: String = _read_id(payload, "battleId")
			if supply_refused_battle.is_empty() or supply_refused_battle == AppState.current_battle_id:
				EventBus.supply_refused.emit(_read_id(payload, "itemId"), _read_int(payload, "seq"), _read_id(payload, "code"))
		"battle.effect.started":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var started: Dictionary = _decode_effect(payload)
				if str(started["playerId"]).is_empty() or str(started["effect"]).is_empty():
					push_warning("NetClient: battle.effect.started without a playerId or effect ignored.")
				else:
					AppState.record_effect_started(started)
					EventBus.effect_started.emit(started)
		"battle.effect.ended":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var ended_player: String = _read_id(payload, "playerId")
				var ended_effect: String = _read_id(payload, "effect")
				if ended_player.is_empty() or ended_effect.is_empty():
					push_warning("NetClient: battle.effect.ended without a playerId or effect ignored.")
				else:
					AppState.record_effect_ended(ended_player, ended_effect)
					EventBus.effect_ended.emit(ended_player, ended_effect)
					if _read_id(payload, "reason") == "expired":
						EventBus.effect_expired.emit(ended_player, ended_effect)
		"battle.effect.state":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var effect_entries: Array = []
				var effects_value: Variant = payload.get("effects", [])
				if effects_value is Array:
					for effect_entry: Variant in effects_value as Array:
						if effect_entry is Dictionary:
							var decoded_effect: Dictionary = _decode_effect(effect_entry as Dictionary)
							if not str(decoded_effect["playerId"]).is_empty() and not str(decoded_effect["effect"]).is_empty():
								effect_entries.append(decoded_effect)
				var cooldown_entries: Array = []
				var cooldowns_value: Variant = payload.get("cooldowns", [])
				if cooldowns_value is Array:
					for cooldown_entry: Variant in cooldowns_value as Array:
						if cooldown_entry is Dictionary:
							cooldown_entries.append({"itemId": _read_id(cooldown_entry as Dictionary, "itemId"),
								"remainingMs": _read_int(cooldown_entry as Dictionary, "remainingMs")})
				var effect_state: Dictionary = {"effects": effect_entries, "cooldowns": cooldown_entries}
				AppState.record_effect_state(effect_state)
				EventBus.effect_state.emit(effect_state)
		# --- Mines (docs/MINES_SPEC.md, docs/PROTOCOL.md "Mines"; owner request of 2026-09-24: TankiVerse parity) ---------
		# Same rule: only for the battle this client is in, recorded in AppState first (a mine placed while the map loads is
		# replayed from there), then emitted. The refusal of our touch is ours alone and never a toast.
		"battle.mine.placed":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var placed: Dictionary = _decode_mine(payload)
				if str(placed["mineId"]).is_empty():
					push_warning("NetClient: battle.mine.placed without a mineId ignored.")
				else:
					AppState.record_mine_placed(placed)
					EventBus.mine_placed.emit(placed)
		"battle.mine.armed":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var armed_id: String = _read_id(payload, "mineId")
				if armed_id.is_empty():
					push_warning("NetClient: battle.mine.armed without a mineId ignored.")
				else:
					AppState.record_mine_armed(armed_id)
					EventBus.mine_armed.emit(armed_id)
		"battle.mine.exploded":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var exploded_id: String = _read_id(payload, "mineId")
				if exploded_id.is_empty():
					push_warning("NetClient: battle.mine.exploded without a mineId ignored.")
				else:
					var exploded: Dictionary = {"mineId": exploded_id, "ownerId": _read_id(payload, "ownerId"),
						"playerId": _read_id(payload, "playerId"), "position": _read_vector3(payload, "position"),
						"impulse": _read_float(payload, "impulse")}
					AppState.record_mines_gone(PackedStringArray([exploded_id]))
					EventBus.mine_exploded.emit(exploded)
		"battle.mine.removed":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var removed_ids: PackedStringArray = PackedStringArray()
				var ids_value: Variant = payload.get("mineIds", [])
				if ids_value is Array:
					for id_value: Variant in ids_value as Array:
						if id_value is String and not (id_value as String).is_empty():
							removed_ids.append(id_value as String)
				if not removed_ids.is_empty():
					AppState.record_mines_gone(removed_ids)
					EventBus.mines_removed.emit({"ownerId": _read_id(payload, "ownerId"), "mineIds": removed_ids,
						"reason": _read_id(payload, "reason")})
		"battle.mine.state":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				var mine_entries: Array = []
				var mines_value: Variant = payload.get("mines", [])
				if mines_value is Array:
					for mine_entry: Variant in mines_value as Array:
						if mine_entry is Dictionary:
							var decoded_mine: Dictionary = _decode_mine(mine_entry as Dictionary)
							if not str(decoded_mine["mineId"]).is_empty():
								mine_entries.append(decoded_mine)
				AppState.record_mine_state(mine_entries)
				EventBus.mine_state.emit({"mines": mine_entries})
		"battle.mine.refused":
			var mine_refused_battle: String = _read_id(payload, "battleId")
			if mine_refused_battle.is_empty() or mine_refused_battle == AppState.current_battle_id:
				EventBus.mine_refused.emit(_read_id(payload, "mineId"), _read_id(payload, "code"))
		"battle.activated":
			var activated_id: String = _read_id(payload, "playerId")
			if activated_id.is_empty():
				push_warning("NetClient: battle.activated without a playerId ignored.")
			else:
				var activated_incarnation: int = _read_int(payload, "incarnation")
				AppState.record_combat_state({"playerId": activated_id, "alive": true, "state": "active",
					"incarnation": activated_incarnation, "activationInMs": 0})
				EventBus.tank_activated.emit(activated_id, activated_incarnation)
		# --- Garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24:
		# TankiVerse parity). The answer to our close is ours alone and is dropped for any other battle; a change is
		# recorded in the combat-state cache first (the tank is off the field until its respawn), then emitted.
		"battle.garage.closed":
			var closed_battle: String = _read_id(payload, "battleId")
			if not closed_battle.is_empty() and closed_battle == AppState.current_battle_id:
				EventBus.garage_close_answered.emit(closed_battle, _read_int(payload, "seq"), _read_bool(payload, "changed"))
		"battle.equipment.changed":
			var changed_id: String = _read_id(payload, "playerId")
			var loadout_value: Variant = payload.get("loadout")
			if changed_id.is_empty() or not (loadout_value is Dictionary):
				push_warning("NetClient: battle.equipment.changed without a playerId or loadout ignored.")
			else:
				var change: Dictionary = {"playerId": changed_id, "loadout": (loadout_value as Dictionary).duplicate(true),
					"destroyed": _read_bool(payload, "destroyed"), "health": _read_float(payload, "health"),
					"maxHealth": _read_float(payload, "maxHealth"), "alive": _read_bool(payload, "alive"),
					"state": _read_id(payload, "state"), "incarnation": _read_int(payload, "incarnation"),
					"respawnInMs": _read_int(payload, "respawnInMs")}
				AppState.record_combat_state({"playerId": changed_id, "health": change["health"],
					"maxHealth": change["maxHealth"], "alive": change["alive"], "state": change["state"],
					"incarnation": change["incarnation"], "respawnInMs": change["respawnInMs"], "activationInMs": 0})
				EventBus.equipment_changed.emit(change)
		# --- In-battle combat -----------------------------------------------------------------
		# Same rule as the chat and battle arms above: AppState is written first, then the signal
		# goes out, so a handler that re-reads AppState sees the new value and never the old one.
		# Vectors arrive as three named doubles ({ "x", "y", "z" }) and are decoded here into
		# Vector3, so no consumer downstream ever unpacks a Dictionary of coordinates.
		#
		# An arm drops an envelope whose subject id is empty rather than emitting with "": a signal
		# about nobody has no consumer that could do the right thing with it, and the push_warning
		# says which envelope was malformed.
		#
		# A remote tank's position is on the wire as `battle.tank.state` / `battle.tank.states`, the
		# two arms at the end of this block; it goes to EventBus.tank_state_received and from there to
		# the RemoteTank, with nothing mirrored into AppState (a pose is 20 messages a second per
		# player and nobody looks one up later). Another player's SHOT is replayed on that tank by
		# BattleScreen (docs/WEAPONS_SPEC.md §2.13); critical hits, the explosion VFX and the SFX bus are
		# not done yet (mines have their own arms above).
		"battle.shot.fired":
			var shot_player: String = _read_id(payload, "playerId")
			var shot_turret: String = _read_id(payload, "turretId")
			if shot_player.is_empty() or shot_turret.is_empty():
				push_warning("NetClient: battle.shot.fired without a playerId/turretId ignored.")
			else:
				# Nothing to mirror: a shot is presentation only until its hits come back as
				# battle.damaged, which is the envelope that carries health.
				# A striker's rocket carries `rocketId` (and `targetId`, `salvoIndex`): it gets its own signal, so
				# `weapon_shot_fired` — every other turret's shot, and every other consumer — never carries a rocket. Its
				# `extras` say only whether the shot is RSC's `fire_dummy` (`dummy`, WC-11).
				if payload.get("rocketId") is float or payload.get("rocketId") is int:
					var rocket_extras: Dictionary = {
						"rocket_id": _read_int(payload, "rocketId"),
						"target_id": _read_id(payload, "targetId"),
						"salvo_index": _read_int(payload, "salvoIndex") \
							if payload.get("salvoIndex") is float or payload.get("salvoIndex") is int else -1,
					}
					EventBus.weapon_rocket_fired.emit(
						shot_player,
						shot_turret,
						_read_int(payload, "modification"),
						_read_int(payload, "muzzle"),
						_read_vector3(payload, "origin"),
						_read_vector3(payload, "direction"),
						rocket_extras)
				else:
					EventBus.weapon_shot_fired.emit(
						shot_player,
						shot_turret,
						_read_int(payload, "modification"),
						_read_int(payload, "muzzle"),
						_read_vector3(payload, "origin"),
						_read_vector3(payload, "direction"),
						{"dummy": true} if _read_bool(payload, "dummy") else {})
		"battle.lock.changed":
			var lock_player: String = _read_id(payload, "playerId")
			var lock_turret: String = _read_id(payload, "turretId")
			if lock_player.is_empty() or lock_turret.is_empty():
				push_warning("NetClient: battle.lock.changed without a playerId/turretId ignored.")
			else:
				# Presentation only, like a shot: the laser's beam on that player's copy. The target is "" when the key
				# is absent or null (the laser let go).
				EventBus.weapon_lock_changed.emit(lock_player, lock_turret, _read_id(payload, "targetId"))
		"battle.shot.stopped":
			var stop_player: String = _read_id(payload, "playerId")
			var stop_turret: String = _read_id(payload, "turretId")
			if stop_player.is_empty() or stop_turret.is_empty():
				push_warning("NetClient: battle.shot.stopped without a playerId/turretId ignored.")
			else:
				EventBus.weapon_shot_stopped.emit(stop_player, stop_turret)
		"battle.charge.started":
			var charge_player: String = _read_id(payload, "playerId")
			var charge_turret: String = _read_id(payload, "turretId")
			if charge_player.is_empty() or charge_turret.is_empty():
				push_warning("NetClient: battle.charge.started without a playerId/turretId ignored.")
			else:
				# Nothing to mirror, like a shot: the charge is presentation only.
				EventBus.weapon_charge_started.emit(charge_player, charge_turret, _read_int(payload, "modification"))
		"battle.damaged":
			AppState.record_combat_state(payload)
			var damaged_player: String = _read_id(payload, "playerId")
			if damaged_player.is_empty():
				push_warning("NetClient: battle.damaged without a playerId ignored.")
			else:
				if damaged_player == AppState.own_player_id():
					AppState.set_player_health(
						_read_float(payload, "health"),
						_read_float(payload, "maxHealth"))
				EventBus.weapon_damaged.emit(payload)
		"battle.critical":
			EventBus.weapon_critical.emit(payload)
		"battle.healed":
			AppState.record_combat_state(payload)
			var healed_player: String = _read_id(payload, "playerId")
			if healed_player.is_empty():
				push_warning("NetClient: battle.healed without a playerId ignored.")
			else:
				# Same mirror as battle.damaged: isida's heal arrives as an absolute health, so
				# both envelopes write the same field and only the presentation differs.
				if healed_player == AppState.own_player_id():
					AppState.set_player_health(
						_read_float(payload, "health"),
						_read_float(payload, "maxHealth"))
				EventBus.weapon_healed.emit(payload)
		"battle.killed":
			var victim_id: String = _read_id(payload, "victimId")
			# null on the wire for a suicide or a fall, which _read_id turns into "".
			var killer_id: String = _read_id(payload, "killerId")
			if victim_id.is_empty():
				push_warning("NetClient: battle.killed without a victimId ignored.")
			else:
				AppState.record_kill(victim_id, killer_id)
				# supplies port: a kill clears that tank's effects — the reference hides its indicators on the kill alone
				# (TankModel.as:816), and the server's `battle.effect.ended {cleared}` that follows is then a no-op.
				AppState.clear_effects(victim_id)
				AppState.record_combat_state({"playerId": victim_id, "health": 0.0, "alive": false,
					"state": "dead", "respawnInMs": _read_int(payload, "respawnInMs"), "activationInMs": 0})
				EventBus.weapon_killed.emit(victim_id, killer_id, _read_id(payload, "turretId"),
					_read_int(payload, "respawnInMs"))
		"battle.overdrive.charge":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				EventBus.overdrive_charge.emit(float(payload.get("charge", 0.0)))
		"battle.overdrive.activated":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				EventBus.overdrive_activated.emit(_read_id(payload, "playerId"))
		"battle.temperature":
			if _read_id(payload, "battleId") == AppState.current_battle_id:
				AppState.record_combat_state(payload)
				EventBus.weapon_heat_changed.emit(_read_id(payload, "playerId"), _read_bool(payload, "burning"))
				EventBus.temperature_changed.emit(_read_id(payload, "playerId"), float(payload.get("temperature", 0.0)))
		"battle.aim.changed":
			var aim_player: String = _read_id(payload, "playerId")
			if aim_player.is_empty():
				push_warning("NetClient: battle.aim.changed without a playerId ignored.")
			else:
				EventBus.weapon_aim_changed.emit(aim_player, _read_bool(payload, "aiming"))
		"battle.heat.changed":
			var heat_player: String = _read_id(payload, "playerId")
			if heat_player.is_empty():
				push_warning("NetClient: battle.heat.changed without a playerId ignored.")
			else:
				EventBus.weapon_heat_changed.emit(heat_player, _read_bool(payload, "burning"))
		# `battle.tank.state` is handled before this match (see the top of the function).
		# The late-join snapshot: the latest stored state of every other member, sent to the joiner
		# only and only when there is at least one.
		"battle.tank.states":
			var states_value: Variant = payload.get("states", [])
			if states_value is Array:
				for state_entry: Variant in states_value as Array:
					if state_entry is Dictionary:
						_handle_tank_state(state_entry as Dictionary, "battle.tank.states")
					else:
						_warn_malformed_once("battle.tank.states", "an entry that is not an object")
			else:
				_warn_malformed_once("battle.tank.states", "no 'states' array")
		# Tank-versus-tank contact (docs/PROTOCOL.md "battle.tank.separate"): the server's hint that our stored pose and
		# another tank's have overlapped for a while. Repeats while the overlap lasts, so a malformed one is reported once.
		"battle.tank.separate":
			var other_id: String = _read_id(payload, "otherPlayerId")
			var separate_normal: Vector3 = _wire_vector3(payload.get("normal"))
			var separate_depth: float = _read_float(payload, "depth", NAN)
			if other_id.is_empty() or not separate_normal.is_finite() or not is_finite(separate_depth) \
					or separate_depth < 0.0 or separate_depth > MAX_SEPARATE_DEPTH_M:
				_warn_malformed_once("battle.tank.separate", "no otherPlayerId, or a normal or depth that is not a number in range")
			else:
				EventBus.tank_separation_requested.emit(other_id, separate_normal, separate_depth,
					_read_int(payload, "incarnation"))
		"profile.updated":
			var updated_player: Variant = payload.get("player", null)
			if typeof(updated_player) == TYPE_DICTIONARY:
				AppState.update_profile(updated_player)
		# Premium account (owner request of 2026-10-25; docs/PROTOCOL.md "garage.updated"): the server's own garage push
		# — `{ garage: GarageState }`, the GET /api/garage/me shape — after a premium grant (the premium_account paint
		# owned) or its expiry (the paint gone, the default paint re-mounted). Applied as the garage REST replies are.
		"garage.updated":
			var updated_garage: Variant = payload.get("garage", null)
			if typeof(updated_garage) == TYPE_DICTIONARY and not (updated_garage as Dictionary).is_empty():
				AppState.set_garage(updated_garage as Dictionary)
		# A rank-up (docs/PROTOCOL.md "profile.rank.up"), sent to the player alone right after the matching
		# profile.updated. Its `player` is that same snapshot: applied again here (idempotent), so the top bar is on the
		# new rank before the popup (RankUpPopup, main.tscn) says so even if the profile.updated was missed.
		"profile.rank.up":
			var ranked_player: Variant = payload.get("player", null)
			if typeof(ranked_player) == TYPE_DICTIONARY:
				AppState.update_profile(ranked_player)
			EventBus.rank_up_received.emit(payload)
		"error":
			var code_value: Variant = payload.get("code", "")
			var error_message_value: Variant = payload.get("message", "")
			var code: String = code_value if typeof(code_value) == TYPE_STRING else ""
			var error_message: String = error_message_value if typeof(error_message_value) == TYPE_STRING else ""
			EventBus.server_error.emit(code, error_message)
		_:
			if not _warned_unknown_types.has(message_type):
				_warned_unknown_types[message_type] = true
				push_warning("NetClient: unknown message type '%s' ignored." % message_type)


## One relayed tank state, from either `battle.tank.state` or an entry of `battle.tank.states`: our
## own is skipped without a word (the server does not echo it, and one that somehow came back would
## fight the local tank), a malformed one is dropped and reported once, everything else goes out as
## [signal EventBus.tank_state_received]. The arrival time is stamped here, at the moment the packet
## was read, because that is the only moment it is true.
func _handle_tank_state(payload: Dictionary, message_type: String) -> void:
	var player_id: String = _read_id(payload, "playerId")
	if player_id.is_empty():
		_warn_malformed_once(message_type, "no playerId")
		return
	if player_id == AppState.own_player_id():
		return
	var snapshot: TankSnapshot = decode_tank_snapshot(payload)
	if snapshot == null:
		_warn_malformed_once(message_type, "a state that is missing a member or is not finite")
		return
	EventBus.tank_state_received.emit(player_id, snapshot)


## One gold box description — a "battle.gold.announced" / "battle.bonus.spawned" payload or an entry of
## "battle.bonus.state" (docs/PROTOCOL.md "Gold box") — with its vectors decoded to Vector3 and its times to int; {}
## when it names no battle or no bonus.
static func _decode_gold(payload: Dictionary) -> Dictionary:
	var battle_id: String = _read_id(payload, "battleId")
	var bonus_id: String = _read_id(payload, "bonusId")
	if battle_id.is_empty() or bonus_id.is_empty():
		return {}
	return {
		"battleId": battle_id,
		"bonusId": bonus_id,
		"kind": _read_id(payload, "kind") if payload.has("kind") else "gold",
		"regionIndex": _read_int(payload, "regionIndex"),
		"position": _read_vector3(payload, "position"),
		"regionMin": _read_vector3(payload, "regionMin"),
		"regionMax": _read_vector3(payload, "regionMax"),
		"dropInMs": _read_int(payload, "dropInMs"),
		"lifetimeMs": _read_int(payload, "lifetimeMs"),
		"ageMs": _read_int(payload, "ageMs"),
		"source": _read_id(payload, "source"),
		"playerId": _read_id(payload, "playerId"),
		"playerName": _read_id(payload, "playerName"),
	}


## "battle.supply.used" (docs/SUPPLIES_SPEC.md §2.3) decoded: `{ itemId, seq, count, effectMs, cooldowns: [{ itemId,
## durationMs, depended }] }` with every number an int and the cooldowns in the server's order (own first).
static func _decode_supply_used(payload: Dictionary) -> Dictionary:
	var cooldowns: Array[Dictionary] = []
	var cooldowns_value: Variant = payload.get("cooldowns", [])
	if cooldowns_value is Array:
		for entry: Variant in cooldowns_value as Array:
			if not (entry is Dictionary):
				continue
			var cooldown_item: String = _read_id(entry as Dictionary, "itemId")
			if cooldown_item.is_empty():
				continue
			cooldowns.append({"itemId": cooldown_item, "durationMs": _read_int(entry as Dictionary, "durationMs"),
				"depended": _read_bool(entry as Dictionary, "depended")})
	return {
		"itemId": _read_id(payload, "itemId"),
		"seq": _read_int(payload, "seq"),
		"count": _read_int(payload, "count"),
		"effectMs": _read_int(payload, "effectMs"),
		"cooldowns": cooldowns,
	}


## One effect description — a "battle.effect.started" payload or an entry of "battle.effect.state" (SUPPLIES_SPEC §2.3):
## `{ playerId, effect, durationMs, source }` plus `remainingMs` when the entry carries one (the snapshot).
static func _decode_effect(payload: Dictionary) -> Dictionary:
	var decoded: Dictionary = {
		"playerId": _read_id(payload, "playerId"),
		"effect": _read_id(payload, "effect"),
		"durationMs": _read_int(payload, "durationMs"),
		"source": _read_id(payload, "source"),
	}
	if payload.has("remainingMs"):
		decoded["remainingMs"] = _read_int(payload, "remainingMs")
	return decoded


## One mine description — a "battle.mine.placed" payload or an entry of "battle.mine.state" (docs/MINES_SPEC.md):
## `{ mineId, ownerId, position: Vector3, armed: bool, armInMs: int }` (a placed mine is never armed).
static func _decode_mine(payload: Dictionary) -> Dictionary:
	return {
		"mineId": _read_id(payload, "mineId"),
		"ownerId": _read_id(payload, "ownerId"),
		"position": _read_vector3(payload, "position"),
		"armed": _read_bool(payload, "armed"),
		"armInMs": _read_int(payload, "armInMs"),
	}


## push_warning() for a malformed envelope, but only the first time for each [param message_type] in
## this run: a broken sender would otherwise write a warning per packet, 20 a second.
func _warn_malformed_once(message_type: String, what: String) -> void:
	if _warned_malformed_types.has(message_type):
		return
	_warned_malformed_types[message_type] = true
	push_warning("NetClient: %s with %s ignored (further ones are dropped silently)." % [message_type, what])


## A `battle.tank.state` payload (docs/PROTOCOL.md "Server → client payload") as a [TankSnapshot], or
## null when it is malformed: a member missing or of the wrong type, a number that is not finite, a
## control that is not −1/0/1, or an orientation whose squared length is outside [0.5, 2.0] — the
## server's own bounds for the same message. The orientation is normalised on the way in, because the
## wire carries it rounded to 1e-4 and the slerp that plays it back wants a unit quaternion. The optional
## `carrier` — a tank riding another (spec §6.2 R6) — is read by [method _decode_carrier] and never fails
## the state: without a usable one the snapshot simply has no carrier.
##
## Public and static so tools/remote_tank_check.gd can prove that whatever [TankStateSender] builds
## decodes to the state it was built from.
##
## Every member is read once and type-tested inline (a JSON number is a float, or an int when the
## parser kept it whole). A vector or quaternion member that is missing, not an object or holds a
## non-number comes back as NaN, which the length test and [method TankSnapshot.is_finite_state]
## refuse: the same states are refused as when each member was pre-checked on its own. Perf pass:
## this runs for every relayed pose (20 Hz per remote tank); the pre-check-then-read form cost 33 µs
## a state, most of a pose's client cost (scratchpad perf_client_net/pcn_probe.gd, 16 players).
static func decode_tank_snapshot(payload: Dictionary) -> TankSnapshot:
	var seq: Variant = payload.get("seq")
	var incarnation: Variant = payload.get("incarnation")
	var sent_ms: Variant = payload.get("sentMs")
	var turret_yaw: Variant = payload.get("turretYaw")
	var turret_rate: Variant = payload.get("turretRate")
	var throttle: Variant = payload.get("throttle")
	var steer: Variant = payload.get("steer")
	var snap: Variant = payload.get("snap")
	if not ((seq is float or seq is int) and (incarnation is float or incarnation is int)
			and (sent_ms is float or sent_ms is int) and (turret_yaw is float or turret_yaw is int)
			and (turret_rate is float or turret_rate is int) and (throttle is float or throttle is int)
			and (steer is float or steer is int) and snap is bool):
		return null
	var snapshot: TankSnapshot = TankSnapshot.new()
	snapshot.seq = int(seq)
	snapshot.incarnation = int(incarnation)
	snapshot.snap = snap
	snapshot.sent_ms = int(sent_ms)
	snapshot.arrival_ms = Time.get_ticks_msec()
	snapshot.origin = _wire_vector3(payload.get("position"))
	snapshot.linear_velocity = _wire_vector3(payload.get("linearVelocity"))
	snapshot.angular_velocity = _wire_vector3(payload.get("angularVelocity"))
	snapshot.turret_yaw = float(turret_yaw)
	snapshot.turret_rate = float(turret_rate)
	snapshot.throttle = int(throttle)
	snapshot.steer = int(steer)
	if absi(snapshot.throttle) > 1 or absi(snapshot.steer) > 1:
		return null
	var rotation_raw: Quaternion = _wire_quaternion(payload.get("rotation"))
	var length_squared: float = rotation_raw.length_squared()
	if not is_finite(length_squared) or length_squared < 0.5 or length_squared > 2.0:
		return null
	snapshot.orientation = rotation_raw.normalized()
	if not snapshot.is_finite_state():
		return null
	_decode_carrier(payload.get("carrier"), snapshot)
	return snapshot


## The optional `carrier` of a tank state (docs/PROTOCOL.md "carrier"; docs/RSC_PORT_SPEC.md §6.2 R6) into
## [param snapshot]: the player id of the tank the sender rides and the sender's pose and velocities in that
## tank's frame. Absent — every state of a tank that rides nothing, and every state of an earlier client —
## leaves the snapshot without one, and so does a carrier that is malformed (not an object, a blank or
## non-string id, a member missing, a number that is not finite, a quaternion whose squared length is outside
## [0.5, 2.0]): the absolute pose beside it is still good, and a receiver without a carrier draws exactly that.
## The server refuses a malformed one before it relays it, so this is the belt to that brace.
static func _decode_carrier(value: Variant, snapshot: TankSnapshot) -> void:
	if not (value is Dictionary):
		return
	var fields: Dictionary = value
	var carrier_id: Variant = fields.get("playerId")
	if not (carrier_id is String) or (carrier_id as String).strip_edges().is_empty():
		return
	var place: Vector3 = _wire_vector3(fields.get("position"))
	var turn: Quaternion = _wire_quaternion(fields.get("rotation"))
	var linear: Vector3 = _wire_vector3(fields.get("linearVelocity"))
	var angular: Vector3 = _wire_vector3(fields.get("angularVelocity"))
	var length_squared: float = turn.length_squared()
	if not is_finite(length_squared) or length_squared < 0.5 or length_squared > 2.0:
		return
	if not (place.is_finite() and linear.is_finite() and angular.is_finite()):
		return
	snapshot.carrier_id = carrier_id
	snapshot.carrier_origin = place
	snapshot.carrier_orientation = turn.normalized()
	snapshot.carrier_linear_velocity = linear
	snapshot.carrier_angular_velocity = angular


## `{ "x", "y", "z" }` of [method decode_tank_snapshot] as a Vector3; all NaN when [param value] is not
## an object of three numbers, so the snapshot's finiteness test refuses it.
static func _wire_vector3(value: Variant) -> Vector3:
	if value is Dictionary:
		var fields: Dictionary = value
		var x: Variant = fields.get("x")
		var y: Variant = fields.get("y")
		var z: Variant = fields.get("z")
		if (x is float or x is int) and (y is float or y is int) and (z is float or z is int):
			return Vector3(float(x), float(y), float(z))
	return Vector3(NAN, NAN, NAN)


## `{ "x", "y", "z", "w" }` of [method decode_tank_snapshot] as sent (not normalised); all NaN when
## [param value] is not an object of four numbers, so the length test refuses it.
static func _wire_quaternion(value: Variant) -> Quaternion:
	if value is Dictionary:
		var fields: Dictionary = value
		var x: Variant = fields.get("x")
		var y: Variant = fields.get("y")
		var z: Variant = fields.get("z")
		var w: Variant = fields.get("w")
		if (x is float or x is int) and (y is float or y is int) and (z is float or z is int) and (w is float or w is int):
			return Quaternion(float(x), float(y), float(z), float(w))
	return Quaternion(NAN, NAN, NAN, NAN)


# ---------------------------------------------------------------------------
# Realtime — payload readers
# ---------------------------------------------------------------------------
#
# The combat envelopes are the first ones with numeric and vector fields, and every one of them is
# optional from this side: unknown fields are ignored and a missing field must not take the client
# down. These five turn a Variant into a typed value with a documented default, so an arm above
# reads as the dispatch table does. JSON numbers always arrive as float, so an int field is cast.

## String field [param key] of [param payload]; "" for a missing key, a JSON null or a non-string.
## That "" is also the contract's own value for "nobody": `battle.killed.killerId` is null for a
## suicide or a fall.
static func _read_id(payload: Dictionary, key: String) -> String:
	var value: Variant = payload.get(key, "")
	if value is String:
		return value
	return ""


## Integer field [param key]; 0 for a missing key, a JSON null or a non-number. 0 is the neutral
## value for both fields that use it — modification 0 is the stock turret and muzzle 0 the first
## barrel, which every turret has.
static func _read_int(payload: Dictionary, key: String) -> int:
	var value: Variant = payload.get(key, 0)
	if value is float or value is int:
		return int(value)
	return 0


## Floating-point field [param key]; [param fallback] for a missing key, a JSON null or a
## non-number. The health arms rely on the 0.0 default for `maxHealth`: AppState.set_player_health()
## reads a non-positive maximum as "the payload carried none" and keeps the one it already had.
static func _read_float(payload: Dictionary, key: String, fallback: float = 0.0) -> float:
	var value: Variant = payload.get(key, fallback)
	if value is float or value is int:
		return float(value)
	return fallback


## Boolean field [param key]; false for a missing key, a JSON null or a non-bool. false is the
## resting state of the only flag on the wire (`battle.aim.changed.aiming`), so a malformed
## envelope leaves a tank un-zoomed rather than stuck in the scope.
static func _read_bool(payload: Dictionary, key: String) -> bool:
	var value: Variant = payload.get(key, false)
	if value is bool:
		return value
	return false


## Vector field [param key] in world metres. The wire carries a vector as an object of three named
## doubles — { "x", "y", "z" }, camelCase like everything else — because nothing on the protocol
## carried a vector before and three plain fields need no JSON converter on the server side.
## Decoding it here is what keeps the x/y/z Dictionary out of every consumer.
## Vector3.ZERO for a missing key, a null, a non-object or a component that is not a number; a
## zero direction is the one value no shot can have, so a consumer can tell it apart from a real one.
static func _read_vector3(payload: Dictionary, key: String) -> Vector3:
	var value: Variant = payload.get(key, null)
	if not (value is Dictionary):
		return Vector3.ZERO
	var fields: Dictionary = value
	return Vector3(_read_float(fields, "x"), _read_float(fields, "y"), _read_float(fields, "z"))


## The spawn point of `battle.spawn.prepare` / `battle.respawned` (docs/BATTLE_LIFECYCLE.md "Respawn"):
## `{ incarnation, hasPosition, position, yaw }`. `hasPosition` is false when the server sent no point (a map its
## spawn catalog does not cover) or a non-finite one; position and yaw are then ZERO / 0.
static func _decode_spawn(payload: Dictionary) -> Dictionary:
	var position_value: Variant = payload.get("position", null)
	var point: Vector3 = _read_vector3(payload, "position")
	var yaw: float = _read_float(payload, "yaw")
	var has_position: bool = position_value is Dictionary and point.is_finite() and is_finite(yaw)
	return {
		"incarnation": _read_int(payload, "incarnation"),
		"hasPosition": has_position,
		"position": point if has_position else Vector3.ZERO,
		"yaw": yaw if has_position else 0.0,
	}

func fetch_shop_catalog() -> Dictionary:
	return await _request_json(HTTPClient.METHOD_GET, "/api/shop/catalog")


## POST /api/shop/promo (Bearer) { code } → data = { player, garage, promo: { code, crystals, containers, containerId,
## rankId, rankRaised } } (the garage mutation shape plus what the code gave). Raw call like the garage_* methods: the
## caller (the shop's promo code section) applies player and garage. 400 promo_invalid (a code the server does not
## know), 409 promo_already_used (one use per account).
func redeem_promo_code(code: String) -> Dictionary:
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_SHOP_PROMO, { "code": code }, true)
	_require_mutation_shape(result, "Promo code response")
	if result["ok"] and typeof((result["data"] as Dictionary).get("promo", null)) != TYPE_DICTIONARY:
		_fail_bad_response(result, "Promo code response has no 'promo' object.")
	return result


## POST /api/premium/welcome-seen (Bearer) → data = { player } (premium account, owner request of 2026-10-25): the
## welcome alert was shown, the server clears `premiumWelcome`. The returned profile is applied HERE (like the garage
## mutations), so the alert is not raised again by it.
func premium_welcome_seen() -> Dictionary:
	var result: Dictionary = await _request_json(HTTPClient.METHOD_POST, PATH_PREMIUM_WELCOME_SEEN, {}, true)
	if not _require_object(result, "Premium welcome-seen response"):
		return result
	var data: Dictionary = result["data"]
	if typeof(data.get("player", null)) != TYPE_DICTIONARY:
		_fail_bad_response(result, "Premium welcome-seen response has no 'player' object.")
		return result
	if not (data["player"] as Dictionary).is_empty():
		AppState.update_profile(data["player"] as Dictionary)
	return result
