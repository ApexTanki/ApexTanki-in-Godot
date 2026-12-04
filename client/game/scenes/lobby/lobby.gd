extends Control
## Lobby shell (UI_SPEC "Lobby shell").
##
## Composes the top bar and the three lobby columns (chat, battle list, map panel)
## and owns the two shared dialogs. The panels never reference each other; they talk
## through EventBus / AppState / NetClient. This script only:
##   - wires the TopBar button signals to the dialogs and to quit,
##   - closes any open dialog when the session is lost (SceneRouter does the navigation),
##   - shows the INFO_RECONNECTED toast when the realtime connection comes back,
##   - fetches the shared map catalog into AppState when it is still empty,
##   - enters the battle screen when the server confirms a join (EventBus.battle_joined), also
##     when that reply arrived while the GARAGE was open (AppState.pending_battle_entry_id),
##   - releases the map preview textures when it is left for the battle screen.
##
## No persistent code-built strings live here: dialog titles are passed with tr() at the
## moment a dialog is opened and the toast text is consumed immediately, so nothing needs
## refreshing on NOTIFICATION_TRANSLATION_CHANGED.

## Root of top_bar.tscn; typed with its global class so the six signal accesses below are
## checked statically instead of being unsafe property lookups on a plain Control.
@onready var _top_bar: TopBar = %TopBar
@onready var _placeholder_dialog: PlaceholderDialog = %PlaceholderDialog
@onready var _settings_dialog: SettingsDialog = %SettingsDialog

## Set when a DISCONNECTED state is observed while the lobby is open; the next CONNECTED
## is then reported as "connection restored". The initial login connection never toasts.
var _was_disconnected: bool = false
## Prevents a second quit sequence if the button is pressed again before the tree quits.
var _is_quitting: bool = false


func _ready() -> void:
	$Body/MapPanel.visibility_changed.connect(_layout_columns)
	_layout_columns()
	_top_bar.garage_pressed.connect(_on_top_bar_garage_pressed)
	_top_bar.shop_pressed.connect(_on_top_bar_shop_pressed)
	_top_bar.missions_pressed.connect(_on_top_bar_missions_pressed)
	_top_bar.friends_pressed.connect(_on_top_bar_friends_pressed)
	_top_bar.clan_pressed.connect(_on_top_bar_clan_pressed)
	_top_bar.settings_pressed.connect(_on_top_bar_settings_pressed)
	_top_bar.quit_pressed.connect(_on_top_bar_quit_pressed)

	EventBus.auth_state_changed.connect(_on_event_bus_auth_state_changed)
	EventBus.connection_state_changed.connect(_on_event_bus_connection_state_changed)
	EventBus.battle_joined.connect(_on_event_bus_battle_joined)

	# A battle.joined for this player's JOIN click that arrived while another screen (GARAGE) was
	# open: enter the battle now. Deferred so the router is not re-entered from inside add_child.
	if not AppState.pending_battle_entry_id.is_empty() and AppState.current_battle_id == AppState.pending_battle_entry_id:
		_enter_pending_battle.call_deferred()

	# Shared map catalog (BATTLE_SPEC.md §3): public data, fetched once and kept in AppState.
	# On failure nothing happens: panels fall back to battle.mapName without a preview.
	if AppState.map_catalog.is_empty():
		var result: Dictionary = await NetClient.fetch_maps()
		if not is_instance_valid(self) or not is_inside_tree():
			return
		var data: Variant = result.get("data")
		if bool(result.get("ok", false)) and data is Array and AppState.map_catalog.is_empty():
			AppState.set_map_catalog(data as Array)


func _on_top_bar_garage_pressed() -> void:
	SceneRouter.go_to_garage()


func _on_top_bar_shop_pressed() -> void:
	preload("res://scenes/lobby/dialogs/shop_dialog.gd").show_for(self)


func _on_top_bar_missions_pressed() -> void:
	_placeholder_dialog.open(tr("TOP_MISSIONS"))


func _on_top_bar_friends_pressed() -> void:
	_placeholder_dialog.open(tr("TOP_FRIENDS"))


func _on_top_bar_clan_pressed() -> void:
	_placeholder_dialog.open(tr("TOP_CLAN"))


## The settings screen over the lobby, on its own backdrop (SettingsDialog.Backdrop.OWN_BACKGROUND, the scene's
## default): nothing of the lobby shows behind it.
func _on_top_bar_settings_pressed() -> void:
	_settings_dialog.open()


func _on_top_bar_quit_pressed() -> void:
	if _is_quitting:
		return
	_is_quitting = true
	NetClient.disconnect_realtime()
	get_tree().quit()


func _on_event_bus_auth_state_changed(is_authenticated: bool) -> void:
	if is_authenticated:
		return
	# SceneRouter already navigates to the auth screen; just make sure no modal dialog
	# stays visible on top of it while this screen is being freed.
	_close_dialogs()


func _on_event_bus_battle_joined(_battle_id: String, _team: String) -> void:
	# The server confirmed the player's JOIN RED / JOIN BLUE click (AppState already holds the
	# battle id and team): enter the 3D battle screen.
	_close_dialogs()
	SceneRouter.go_to_battle()
	AppState.pending_battle_entry_id = ""


func _enter_pending_battle() -> void:
	if not is_instance_valid(self) or not is_inside_tree():
		return
	if AppState.pending_battle_entry_id.is_empty() or AppState.current_battle_id != AppState.pending_battle_entry_id:
		return
	_close_dialogs()
	SceneRouter.go_to_battle()
	AppState.pending_battle_entry_id = ""


func _exit_tree() -> void:
	# Map previews are lobby-only: release the decoded textures while a battle is running.
	if SceneRouter.current_screen == SceneRouter.Screen.BATTLE:
		MapPreviews.clear_cache()


func _on_event_bus_connection_state_changed(state: int) -> void:
	if state == NetClient.ConnectionState.DISCONNECTED:
		_was_disconnected = true
	elif state == NetClient.ConnectionState.CONNECTED and _was_disconnected:
		_was_disconnected = false
		EventBus.toast_requested.emit(tr("INFO_RECONNECTED"))


func _close_dialogs() -> void:
	if is_instance_valid(_placeholder_dialog) and _placeholder_dialog.visible:
		_placeholder_dialog.hide()
	if is_instance_valid(_settings_dialog) and _settings_dialog.visible:
		_settings_dialog.close()


## THE STAGE IS ALWAYS THREE EQUAL COLUMNS, whatever is open (owner's request of 2026-09-21, matching
## their capture ithow.png: chat | CURRENT BATTLES | nothing but the riveted background).
##
## That is how the original lays it out. Every panel of the lobby is one third of the stage wide
## (`mainBackground.width = minWidth / 3`) and sits at its own third: the chat at x = 0
## (LobbyChat.as:468-482), the battle list at x = width (ViewBattleList.as:551-590), and everything that
## belongs to the third column at x = width * 2 (ViewDM.as:224-235, ViewTDM.as:352-359,
## CreateBattleForm.as:841-845). The third column's panels are added to the stage only on demand:
## BattleSelectModel.showInfo() adds the battle details and showCreateForm() the create form
## (BattleSelectModel.as:722-769), so with neither open that third is bare background. The list never
## grows into it.
##
## Before this rule the list took the last two thirds while nothing was selected and shrank to one third
## the moment a battle was picked, so it jumped. Now the column that is not the map panel is [code]DetailsSpace[/code],
## an empty transparent Control that only holds the third: the create form's Window is placed over it by
## CreateBattleDialog._layout_original(), and the map panel replaces it when a row is selected.
## All four Body children keep stretch ratio 1 (lobby.tscn), so the HBox divides the width into equal parts.
func _layout_columns() -> void:
	$Body/DetailsSpace.visible = not $Body/MapPanel.visible
