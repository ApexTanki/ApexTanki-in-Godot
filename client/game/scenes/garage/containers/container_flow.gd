class_name ContainerFlow
extends Control
## The garage's container dialog and its server round trips (owner request of 2026-09-24: TankiVerse parity,
## DECISIONS C1-C4, docs/GARAGE_SPEC.md §10). garage.gd adds one instance as its last child and calls
## open_window() for the info panel's "Open" and resume() after every garage load; this node is the second
## garage orchestrator — the only container code that talks to NetClient and AppState — while
## ContainerWindow and ContainerReveal (since 2026-10-06 the RSC client's LootBoxOpenDialog, docs/GARAGE_SPEC.md §10.4) stay presentational.
##
## Reference flow (TankiVerse "gift" path, research note containers §1.4-§1.6): Open in the garage →
## PanelModel.blur() (a full-stage black overlay at alpha 0.5, PanelModel.as:1936-1956) and the GiftView
## centred on the stage (GiftServerModel.as:22-31, :52-56) → Open 1 / 5 / 15 → the server rolls, grants and
## answers → GiftOpenedView over it (the GiftView frame hidden, GiftOpenedView.as:214) → Close shuts both and
## removes the overlay (GiftServerModel.closeWindow, :43-50).
##
## This port's server contract instead of the reference's lobby commands (GARAGE_SPEC.md §10):
## - every Open click is POST /api/garage/containers/open with a request id; the id is kept in
##   AppState.pending_container_open until an answer arrives, so a lost answer (timeout) is resent by the
##   player's NEXT click on the same button with the SAME id and the server replays the stored opening
##   instead of rolling again;
## - the answer's { player, garage } go to AppState before the reveal starts (the rewards are the
##   server's; the reveal only shows them);
## - the reveal is acknowledged (POST .../ack) once the last reward is up. An opening whose reveal was cut
##   short stays unacknowledged on the server until the next garage load, which acknowledges it WITHOUT
##   showing anything (resume()).
## NOTHING IN THIS NODE RUNS WITHOUT A CLICK (owner request of 2026-10-12, "fix sometimes when opening garage
## containers automatically opening"): until then resume() resent an unanswered request — a container opened,
## reveal and all, the moment the garage came up — and replayed every unacknowledged reveal, one after the other,
## on every visit of a player who kept leaving before the end of one.
## While a request is in flight every button is disabled and busy_changed(true) locks the garage
## (DECISIONS: buttons disabled while in flight).
##
## Transitions (owner request of 2026-10-06): the dim and the selection window fade in (the window also scales up, see
## ContainerWindow); a Close button fades the whole dialog out in 0.15 s — is_open() is already false then, so the
## dialog can be opened again at once, which cancels the fade — while close_dialog() (the garage leaving, the tools)
## still hides at once. offline_preview (ui_shot) never animates.

## The garage must lock its own buttons while a request is in flight.
signal busy_changed(is_busy: bool)

const CONTAINER_WINDOW_SIZE: Vector2 = ContainerWindow.WINDOW_SIZE
const FADE_IN_SECONDS: float = 0.15
const FADE_OUT_SECONDS: float = 0.15

## When true (tools/ui_shot.gd) nothing is sent: open_window() and show_opening() only draw.
@export var offline_preview: bool = false

var _container_id: String = ""
var _busy: bool = false
## Request id of the opening the reveal shows ("" = none).
var _revealed_request_id: String = ""
var _is_resuming: bool = false
var _closing: bool = false
var _fade: Tween = null
## Request ids the server confirmed as acknowledged in this garage visit (tools).
var _acknowledged: Array[String] = []

@onready var _dim: ColorRect = %Dim
@onready var _window: ContainerWindow = %SelectionWindow
@onready var _reveal: ContainerReveal = %Reveal


func _ready() -> void:
	visible = false
	_window.open_requested.connect(_on_selection_window_open_requested)
	_window.dismiss_requested.connect(_on_selection_window_dismiss_requested)
	_reveal.sequence_finished.connect(_on_reveal_sequence_finished)
	_reveal.dismiss_requested.connect(_on_reveal_dismiss_requested)
	resized.connect(_on_resized)
	_layout()


## DECISIONS U4-style isolation: nothing under the dialog sees the wheel while it is up.
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		accept_event()


# --- Public API --------------------------------------------------------------------------------

## Opens the selection window for [param container_id] (the info panel's "Open").
func open_window(container_id: String) -> void:
	if _busy or container_id.is_empty():
		return
	_container_id = container_id
	_cancel_fade()
	_window.open(container_id, GarageFormat.container_count(AppState.garage, container_id), not offline_preview)
	_window.set_pending_count(_pending_count_for(container_id))
	_window.visible = true
	_reveal.visible = false
	visible = true
	_layout()
	if not offline_preview and is_inside_tree():
		_fade_dim_in()


## After every garage load: settles what an earlier visit left behind WITHOUT opening or showing anything.
##   * A request whose answer never arrived (AppState.pending_container_open) is forgotten, not resent: a container
##     opens on the player's click and on nothing else. If the server had committed it, it comes back below as an
##     unacknowledged opening; if it never arrived, the container is still held and the player may open it again.
##   * Every opening the server lists as unacknowledged (GET .../pending: a reveal that was cut short, a lost
##     acknowledgement) is acknowledged on the spot, its reveal never played. Its rewards were applied when it was
##     opened (ContainerService.OpenAsync), so nothing is lost and nothing is granted twice.
## Does nothing while the dialog is up or a request is in flight. Not awaited by the garage.
func resume() -> void:
	if offline_preview or _busy or _is_resuming or is_open():
		return
	_is_resuming = true
	AppState.pending_container_open = {}
	var result: Dictionary = await NetClient.fetch_container_openings()
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_is_resuming = false
	# Not readable, or the player is already opening something: the openings are settled on a later load.
	if not bool(result.get("ok", false)) or _busy:
		return
	var data: Dictionary = result["data"]
	for entry: Variant in data.get("openings", []):
		if not (entry is Dictionary):
			continue
		var request_id: String = str((entry as Dictionary).get("requestId", ""))
		# The opening on screen is acknowledged by its own reveal, at its end.
		if request_id.is_empty() or request_id == _revealed_request_id or _acknowledged.has(request_id):
			continue
		await _acknowledge(request_id)
		if not is_instance_valid(self) or not is_inside_tree():
			return


## Shows the reveal of [param opening] (an opening dictionary) without any request — ui_shot and the
## check tool; the flow itself calls it with the server's answer.
func show_opening(opening: Dictionary) -> void:
	var rewards: Variant = opening.get("rewards", [])
	if not (rewards is Array):
		return
	_revealed_request_id = str(opening.get("requestId", ""))
	_cancel_fade()
	_window.visible = false
	_reveal.visible = true
	visible = true
	_layout()
	_reveal.play(rewards)


func is_busy() -> bool:
	return _busy


func is_open() -> bool:
	return visible and not _closing


## True from a Close button until the fade-out has hidden the dialog (tools).
func is_closing() -> bool:
	return _closing


func selection_window() -> ContainerWindow:
	return _window


## Request id of the opening the reveal shows ("" = none) (tools).
func revealed_request_id() -> String:
	return _revealed_request_id


## Request ids acknowledged by the server during this garage visit (tools).
func acknowledged_request_ids() -> Array[String]:
	return _acknowledged


func reveal() -> ContainerReveal:
	return _reveal


## Closes everything: its own Close buttons, and garage._close_dialogs() when the session ends (auth loss). A reveal
## closed here is not acknowledged; the next garage load acknowledges it silently (resume()).
func close_dialog() -> void:
	_cancel_fade()
	_revealed_request_id = ""
	# A reveal closed any other way than its own Close must not run on hidden (nor acknowledge anything).
	_reveal.stop()
	_window.visible = false
	_reveal.visible = false
	visible = false


## What a Close button does: the dialog fades out and hides.
## Nothing under it sees a click meanwhile (this node still takes the mouse), and the garage may open it again at once.
func fade_out_and_close() -> void:
	if _closing or not visible:
		return
	if offline_preview or not is_inside_tree():
		close_dialog()
		return
	_revealed_request_id = ""
	_reveal.stop()
	_closing = true
	_fade = create_tween()
	_fade.tween_property(self, "modulate:a", 0.0, FADE_OUT_SECONDS)
	_fade.tween_callback(close_dialog)


func _cancel_fade() -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_fade = null
	_closing = false
	modulate.a = 1.0
	_dim.modulate.a = 1.0


func _fade_dim_in() -> void:
	_dim.modulate.a = 0.0
	_fade = create_tween()
	_fade.tween_property(_dim, "modulate:a", 1.0, FADE_IN_SECONDS)


# --- Requests ------------------------------------------------------------------------------------

func _send_open(container_id: String, count: int) -> void:
	if _busy or offline_preview or container_id.is_empty() or not ContainerWindow.OPEN_COUNTS.has(count):
		return
	var request_id: String = ""
	var pending: Dictionary = AppState.pending_container_open
	if not pending.is_empty():
		if str(pending.get("containerId", "")) != container_id or int(pending.get("count", 0)) != count:
			# Another opening is still unanswered; its button is the only usable one (ContainerWindow).
			return
		request_id = str(pending.get("requestId", ""))
	if request_id.is_empty():
		request_id = GarageFormat.new_request_id()
		AppState.pending_container_open = {"requestId": request_id, "containerId": container_id, "count": count}
	_set_busy(true)
	var result: Dictionary = await NetClient.garage_open_container(container_id, count, request_id)
	if not is_instance_valid(self) or not is_inside_tree():
		# The garage went away mid-request: the pending id stays and the next garage load resends it.
		return
	_set_busy(false)
	if not bool(result.get("ok", false)):
		await _handle_open_failure(result, container_id)
		if not is_instance_valid(self) or not is_inside_tree():
			return
		return
	AppState.pending_container_open = {}
	var data: Dictionary = result["data"]
	AppState.update_profile(data["player"])
	AppState.set_garage(data["garage"])
	show_opening(data["opening"])


func _handle_open_failure(result: Dictionary, container_id: String) -> void:
	var code: String = str(result.get("error_code", ""))
	if code.is_empty() or code == NetClient.ERROR_CODE_NETWORK or code == NetClient.ERROR_CODE_BAD_RESPONSE:
		# Unknown outcome: keep the request id so the retry (or the next garage load) gets the same answer.
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))
		_refresh_window(container_id)
		return
	AppState.pending_container_open = {}
	EventBus.server_error.emit(code, str(result.get("error_message", "")))
	# The counts on screen were stale (opened elsewhere, a replay of an old id): read the garage again.
	var garage_result: Dictionary = await NetClient.fetch_garage()
	if not is_instance_valid(self) or not is_inside_tree():
		return
	if bool(garage_result.get("ok", false)) and garage_result.get("data") is Dictionary:
		AppState.set_garage(garage_result["data"])
	_refresh_window(container_id)


func _acknowledge(request_id: String) -> void:
	if offline_preview or request_id.is_empty():
		return
	# Fire and forget: a lost acknowledgement only leaves the opening listed as pending until the next garage load
	# acknowledges it again (resume()); it is never shown a second time.
	var result: Dictionary = await NetClient.garage_ack_container_opening(request_id)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	if not bool(result.get("ok", false)):
		push_warning("ContainerFlow: acknowledging opening %s failed (%s); the next garage load tries again." % [request_id, str(result.get("error_code", ""))])
		return
	_acknowledged.append(request_id)


func _refresh_window(container_id: String) -> void:
	if not visible or not _window.visible:
		return
	_window.set_held(GarageFormat.container_count(AppState.garage, container_id))
	_window.set_pending_count(_pending_count_for(container_id))


func _pending_count_for(container_id: String) -> int:
	var pending: Dictionary = AppState.pending_container_open
	if pending.is_empty() or str(pending.get("containerId", "")) != container_id:
		return 0
	return int(pending.get("count", 0))


func _set_busy(value: bool) -> void:
	_busy = value
	_window.set_busy(value)
	busy_changed.emit(value)


## The reference centres both windows on the stage (GiftServerModel.alignWindow, GiftOpenedView.resize),
## rounded to whole pixels here so the bitmaps stay crisp.
func _layout() -> void:
	var origin: Vector2 = ((size - CONTAINER_WINDOW_SIZE) * 0.5).round()
	_window.position = origin
	_reveal.position = origin


# --- Signal handlers -----------------------------------------------------------------------------

func _on_resized() -> void:
	_layout()


func _on_selection_window_open_requested(count: int) -> void:
	await _send_open(_container_id, count)
	if not is_instance_valid(self) or not is_inside_tree():
		return


func _on_selection_window_dismiss_requested() -> void:
	if _busy:
		return
	fade_out_and_close()


func _on_reveal_sequence_finished() -> void:
	var request_id: String = _revealed_request_id
	await _acknowledge(request_id)
	if not is_instance_valid(self) or not is_inside_tree():
		return


func _on_reveal_dismiss_requested() -> void:
	_revealed_request_id = ""
	fade_out_and_close()
