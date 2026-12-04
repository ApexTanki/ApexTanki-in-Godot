extends PanelContainer
## Selection-only battle details: preview, counters, rosters and join/leave actions.
## DM uses one green roster; team modes use the red and blue rosters.
## Talks to the rest of the client only through EventBus, AppState and NetClient.
##
## BATTLE SETTINGS (owner request of 2026-09-24: TankiVerse parity, docs/BATTLE_SPEC.md §8.8), from the reference's
## details panel `BattleInfo.setUp` (client-main/src/forms/battlelist/BattleInfo.as:136-289) and its Play buttons
## (ViewTDM.as:273-274, ViewDM.as:105):
##   - the rank bar shows the BATTLE's range, maxRank down to minRank right to left, 15 px apart and 16 to a row
##     (:143-160); it used to show the map's;
##   - an icon bar (`iconBar`, glowing, :160-289): the time limit "m:ss" (a countdown when the record carries the
##     round's `timeLeftMs`, refreshed every 500 ms like the reference's timer, :290-334; the configured limit when it
##     does not), the score limit with the kill / flag / points icon, then Friendly fire, Autobalance, CTF / DOM, PRO
##     ("No-supplies") and — for a PRO battle that keeps its bonus boxes — the parachute (ASSUMPTION: the reference
##     passes `!withoutBonuses` there but its server always sends `withoutBonuses:true`, so it never shows; since the
##     map settings of 2026-09-24 `bonuses` is the create form's own "Bonus boxes", independent of PRO, and the rule is
##     unchanged);
##   - the map name bar's tooltip lists the battle's settings as the create form showed them
##     (BattleSettingsTable.summary, map settings of 2026-09-24);
##   - a Play button is disabled when the player's rank is outside the battle's range (`_available`), when the team is
##     full, and — autobalance on — when that team already has more players than the other (`countRed <= countBlue`);
##     a Deathmatch has ONE capacity shared by the two protocol buckets and may be odd.

const PREVIEW_RATIO: float = 1.777778
const TEAM_RED: String = "red"
const TEAM_BLUE: String = "blue"
const EMPTY_VALUE: String = "—"
const NAME_MODE_SEPARATOR: String = " · "
## `BattleInfoIcons` frames (TankiVerse-main/client-main/lib/TankGUI4.swc, assets.icons.BattleInfoIcons, read with FFDec).
const ICON_TIME_LIMIT: int = 1
const ICON_KILL_LIMIT: int = 2
const ICON_FRIENDLY_FIRE: int = 3
const ICON_AUTO_BALANCE: int = 4
const ICON_CTF: int = 7
const ICON_PAYD: int = 8
const ICON_INVENTORY: int = 9
## The reference's countdown timer ticks every 500 ms (`new Timer(500)`, BattleInfo.as:292).
const COUNTDOWN_INTERVAL: float = 0.5
## BattleInfo.setUp lays `new SmallRankIcon(i)` bitmaps (12-16 px, BattleInfo.as:143-160). The RangIcon_pN art the bar used before
## is 13x13 for ranks 1-30 only: rank 31 (Legend) resolves to a 64x60 image that overlaps its neighbours in the 15x14 grid.
const SMALL_RANK_ICON_SYMBOL: String = "forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d"
## The rank bar's origin is 23 px in from the preview's lower right corner (map_panel.tscn), its icons run 16 to a row, 14 px
## per row upwards (_update_rank_bar). SPECTATE (admin only, spectator mode) sits in the same corner, right-aligned with the
## map name's 9 px inset, one gap above the topmost row of rank icons so it never covers them.
const RANK_BAR_INSET: float = 23.0
const RANK_ROW_STEP: float = 14.0
const RANK_ICONS_PER_ROW: int = 16
const SPECTATE_INSET: float = 9.0
const SPECTATE_RANK_GAP: float = 6.0

@onready var _box: Control = $Box
@onready var _preview_frame: PanelContainer = %PreviewFrame
@onready var _preview: TextureRect = %Preview
@onready var _map_name_bar: Control = %MapNameBar
@onready var _map_name_label: Label = %MapNameLabel
@onready var _playing_label: Label = %PlayingLabel
@onready var _free_label: Label = %FreeLabel
@onready var _red_team: TeamList = %RedTeam
@onready var _blue_team: TeamList = %BlueTeam
@onready var _dm_players: TeamList = %DmPlayers
@onready var _join_red_button: Button = %JoinRedButton
@onready var _join_blue_button: Button = %JoinBlueButton
@onready var _join_dm_button: Button = %JoinDmButton
@onready var _spectate_button: Button = %SpectateButton
@onready var _battle_identifier: LineEdit = %BattleIdentifier
@onready var _copy_identifier_button: Button = %CopyIdentifierButton
@onready var _rank_bar: Control = %RankBar
@onready var _icon_bar: HBoxContainer = %IconBar

## Battle currently shown ({} = no selection). Same shape as PROTOCOL.md "Battle".
var _battle: Dictionary = {}
## The time label of the icon bar while a countdown runs, and when its `timeLeftMs` was read (Time.get_ticks_msec).
var _time_label: Label = null
var _time_left_ms: int = -1
var _time_left_read_at_ms: int = 0
var _countdown: Timer = null
## How many rows of rank icons the rank bar holds now (0 = none), which sets how high SPECTATE sits.
var _rank_rows: int = 0


func _ready() -> void:
	ClassicSkin.apply_window(self, "MAP_PANEL_HEADER")
	var preview_border: ClassicStyleBox = ClassicSkin.window(true)
	preview_border.center_texture = null
	preview_border.set_content_margin_all(1)
	_preview_frame.add_theme_stylebox_override("panel", preview_border)
	_configure_play_button(_join_red_button, "RED")
	_configure_play_button(_join_blue_button, "BLUE")
	_configure_play_button(_join_dm_button, "ALL")
	%PlayersIcon.texture = load("res://assets/legacy/sprites/assets.icons.BattleInfoIcons.6.png") as Texture2D
	EventBus.battle_selected.connect(_on_event_bus_battle_selected)
	EventBus.battle_upserted.connect(_on_event_bus_battle_upserted)
	EventBus.battle_removed.connect(_on_event_bus_battle_removed)
	EventBus.battles_snapshot_received.connect(_on_event_bus_battles_snapshot_received)
	EventBus.battle_joined.connect(_on_event_bus_battle_joined)
	EventBus.battle_left.connect(_on_event_bus_battle_left)
	EventBus.profile_updated.connect(_on_event_bus_profile_updated)
	EventBus.locale_changed.connect(_on_event_bus_locale_changed)
	EventBus.map_catalog_updated.connect(_on_event_bus_map_catalog_updated)
	_join_red_button.pressed.connect(_on_join_red_button_pressed)
	_join_blue_button.pressed.connect(_on_join_blue_button_pressed)
	_join_dm_button.pressed.connect(_on_join_dm_button_pressed)
	_spectate_button.pressed.connect(_on_spectate_button_pressed)
	_copy_identifier_button.pressed.connect(_copy_identifier)
	_countdown = Timer.new()
	_countdown.name = "Countdown"
	_countdown.wait_time = COUNTDOWN_INTERVAL
	add_child(_countdown)
	_countdown.timeout.connect(_on_countdown_timeout)
	_box.resized.connect(_layout_original_panel)
	_layout_original_panel.call_deferred()
	# Membership is independent from selection. Reopening the lobby starts with the
	# full battle browser; the details appear only after an explicit selection.
	_battle = {}
	_render()


func _notification(what: int) -> void:
	# TRANSLATION_CHANGED is also delivered on ENTER_TREE, before @onready vars exist.
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_texts()


# --- EventBus -------------------------------------------------------------------------------


func _on_event_bus_battle_selected(battle: Dictionary) -> void:
	# {} or a battle without an id both mean "no selection".
	if _as_string(battle.get("id", "")).is_empty():
		_battle = {}
	else:
		_battle = battle
	_render()


func _on_event_bus_battle_upserted(battle: Dictionary) -> void:
	if _battle.is_empty():
		return
	if _as_string(battle.get("id", "")) != _selected_id():
		return
	_battle = battle
	_render()


func _on_event_bus_battle_removed(battle_id: String) -> void:
	if _battle.is_empty() or battle_id != _selected_id():
		return
	_battle = {}
	_render()


func _on_event_bus_battles_snapshot_received(battles: Array) -> void:
	# The server replaces the whole list (e.g. after a reconnect): refresh the selected battle
	# from the snapshot, or clear the panel if it no longer exists.
	if _battle.is_empty():
		return
	var selected_id: String = _selected_id()
	# Match the list's last-entry-wins behavior if a malformed snapshot repeats an id.
	for index: int in range(battles.size() - 1, -1, -1):
		var entry: Variant = battles[index]
		if entry is Dictionary:
			var candidate: Dictionary = entry
			if _as_string(candidate.get("id", "")) == selected_id:
				_battle = candidate
				_render()
				return
	_battle = {}
	_render()


func _on_event_bus_battle_joined(_battle_id: String, _team: String) -> void:
	# AppState.current_battle_id / current_team are already updated by NetClient.
	_refresh_texts()


func _on_event_bus_battle_left(_battle_id: String) -> void:
	_refresh_texts()


func _on_event_bus_profile_updated(_profile: Dictionary) -> void:
	# Own player id may have just become known (welcome): star marker + button state.
	_refresh_texts()


func _on_event_bus_locale_changed(_locale: String) -> void:
	ClassicSkin.apply_window(self, "MAP_PANEL_HEADER")
	_render()


func _on_event_bus_map_catalog_updated(_maps: Array) -> void:
	# Preview and localized name come from the catalog; it may arrive after the selection.
	_render()


# --- Buttons --------------------------------------------------------------------------------


func _on_join_red_button_pressed() -> void:
	_request_team_action(TEAM_RED)


func _on_join_blue_button_pressed() -> void:
	_request_team_action(TEAM_BLUE)


func _on_join_dm_button_pressed() -> void:
	if not _is_deathmatch():
		return
	# The protocol stores players in red/blue buckets even for free-for-all.
	# Preserve that wire format without exposing artificial teams to the player.
	var team: String = _own_team_in(_selected_id())
	if team.is_empty():
		team = _dm_join_team()
	if not team.is_empty():
		_request_team_action(team)


## Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9, admin only): watch the selected battle without a seat. The reply is
## `battle.joined { spectator: true }`, which NetClient stores and the lobby turns into the battle screen - the same road a
## Play press takes, so the battle is remembered as the pending entry too. The server re-checks the role on every request;
## `canSpectate` only decides whether this client offers the button.
func _on_spectate_button_pressed() -> void:
	var battle_id: String = _selected_id()
	if battle_id.is_empty() or not _can_spectate():
		return
	if NetClient.send_message("battle.spectate", {"battleId": battle_id}):
		AppState.pending_battle_entry_id = battle_id
	else:
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))


func _request_team_action(team: String) -> void:
	if _battle.is_empty():
		return
	var battle_id: String = _selected_id()
	if battle_id.is_empty():
		return
	var sent: bool = false
	if _own_team_in(battle_id) == team:
		sent = NetClient.send_message("battle.leave", {})
	else:
		sent = NetClient.send_message("battle.join", {"battleId": battle_id, "team": team})
		if sent:
			AppState.pending_battle_entry_id = battle_id
	if not sent:
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))


# --- Layout ---------------------------------------------------------------------------------


## ViewTDM/ViewDM use 11px window insets, 3px between preview/link/rosters,
## 50px native BigButton art and an 11px bottom inset.
func _layout_original_panel() -> void:
	if not is_node_ready():
		return
	var width: float = maxf(_box.size.x, 0.0)
	var height: float = maxf(_box.size.y, 0.0)
	var preview_height: float = floorf(minf(width / PREVIEW_RATIO, maxf(60.0, height - 160.0)))
	_preview_frame.position = Vector2.ZERO
	_preview_frame.size = Vector2(width, preview_height)
	var copy_width: float = maxf(64.0, _copy_identifier_button.get_minimum_size().x)
	_battle_identifier.position = Vector2(0, preview_height + 3)
	_battle_identifier.size = Vector2(maxf(0, width - copy_width - 3), 30)
	_copy_identifier_button.position = Vector2(width - copy_width, preview_height + 3)
	_copy_identifier_button.size = Vector2(copy_width, 30)
	var roster_y: float = preview_height + 36
	var footer_y: float = maxf(roster_y + 20, height - 50)
	var roster_height: float = maxf(20, footer_y - roster_y - 6)
	var left_width: float = floorf((width - 3) * 0.5)
	_red_team.position = Vector2(0, roster_y)
	_red_team.size = Vector2(left_width, roster_height)
	_blue_team.position = Vector2(left_width + 3, roster_y)
	_blue_team.size = Vector2(maxf(0, width - left_width - 3), roster_height)
	_dm_players.position = Vector2(0, roster_y)
	_dm_players.size = Vector2(width, roster_height)
	var button_width: float = minf(130.0, maxf(60.0, (width - 88.0) * 0.5))
	_join_red_button.position = Vector2(0, footer_y)
	_join_red_button.size = Vector2(button_width, 50)
	_join_blue_button.position = Vector2(width - button_width, footer_y)
	_join_blue_button.size = Vector2(button_width, 50)
	_join_dm_button.position = Vector2(floorf((width - 130) * 0.5), footer_y)
	_join_dm_button.size = Vector2(130, 50)
	_place_spectate_button()


## SPECTATE keeps its own text-sized box in the preview's lower right corner (anchored there in map_panel.tscn): this only
## sets the offsets, right-aligned and above the rank icons' topmost row.
func _place_spectate_button() -> void:
	var button_size: Vector2 = _spectate_button.get_combined_minimum_size()
	var bottom: float = RANK_BAR_INSET + float(maxi(_rank_rows - 1, 0)) * RANK_ROW_STEP + SPECTATE_RANK_GAP
	_spectate_button.offset_right = -SPECTATE_INSET
	_spectate_button.offset_left = -SPECTATE_INSET - button_size.x
	_spectate_button.offset_bottom = -bottom
	_spectate_button.offset_top = -bottom - button_size.y


func _configure_play_button(button: Button, icon_color: String) -> void:
	var play_texture: Texture2D = ClassicSkin.texture("assets.icons.play_icons_" + icon_color)
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var source_state: String = {"normal": "UP", "hover": "OVER", "pressed": "DOWN", "disabled": "OFF"}[state]
		var style: ClassicStyleBox = ClassicSkin.strip("assets.button.bigbutton_", source_state, 7)
		# BattleBigButton overrides BigButton: icon x=6, label x=icon.width+4,
		# label width=button.width-icon.width-8. Keep those independent anchors.
		style.content_margin_left = play_texture.get_width() + 4
		style.content_margin_right = 4
		style.content_margin_top = 2 if state == "pressed" else 0
		button.add_theme_stylebox_override(state, style)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_font_size_override("font_size", 14)
	button.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	button.add_theme_constant_override("outline_size", 1)
	button.add_theme_constant_override("h_separation", 4)
	button.icon = null
	button.clip_text = true
	var play_icon: TextureRect = TextureRect.new()
	play_icon.name = "PlayIcon"
	play_icon.texture = play_texture
	play_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var resting_position: Vector2 = Vector2(6, floorf(25 - play_texture.get_height() * 0.5))
	play_icon.position = resting_position
	button.add_child(play_icon)
	button.button_down.connect(func() -> void: play_icon.position = resting_position + Vector2.DOWN)
	button.button_up.connect(func() -> void: play_icon.position = resting_position)
	button.mouse_exited.connect(func() -> void: play_icon.position = resting_position)


func _copy_identifier() -> void:
	if not _battle.is_empty():
		DisplayServer.clipboard_set(_selected_id())


# --- Rendering ------------------------------------------------------------------------------


func _render() -> void:
	visible = not _battle.is_empty()
	_apply_preview()
	_refresh_texts()
	_layout_original_panel()


func _refresh_texts() -> void:
	if _battle.is_empty():
		_apply_empty_texts()
	else:
		_apply_battle_texts()
	_update_spectate_button()


## An admin's SPECTATE: offered only with the profile's `canSpectate: true` (docs/PROTOCOL.md) and a selected battle, and
## disabled while the admin sits in a battle - the server answers `already_in_battle` (docs/BATTLE_SPEC.md §8.9, S2).
func _update_spectate_button() -> void:
	_spectate_button.visible = not _battle.is_empty() and _can_spectate()
	_spectate_button.text = tr("MAP_SPECTATE")
	_spectate_button.disabled = not AppState.current_battle_id.is_empty()
	_place_spectate_button()


func _apply_preview() -> void:
	var texture: Texture2D = null
	if not _battle.is_empty():
		# The battle's own catalog entry in the battle's own look (theme + night); the store's picture of the entry
		# when that look has none.
		texture = MapPreviews.get_look_texture(_selected_map(), str(_battle.get("theme", "")), bool(_battle.get("night", false)))
	_preview.texture = texture
	_preview.visible = texture != null
	_update_rank_bar()


func _apply_empty_texts() -> void:
	_battle_identifier.text = ""
	_map_name_label.text = EMPTY_VALUE
	_map_name_bar.tooltip_text = ""
	_playing_label.text = _counter_text("MAP_PLAYERS_PLAYING", EMPTY_VALUE)
	_free_label.text = _counter_text("MAP_SLOTS_FREE", EMPTY_VALUE)
	var own_id: String = _own_player_id()
	_red_team.set_players([], 0, own_id)
	_blue_team.set_players([], 0, own_id)
	_dm_players.set_players([], 0, own_id)
	_set_button(_join_red_button, "MAP_JOIN_RED", true)
	_set_button(_join_blue_button, "MAP_JOIN_BLUE", true)
	_set_button(_join_dm_button, "MAP_JOIN", true)
	_update_icon_bar()


func _apply_battle_texts() -> void:
	var battle_id: String = _selected_id()
	_battle_identifier.text = battle_id
	_battle_identifier.tooltip_text = battle_id

	# The season is the battle's, not the catalog entry's: "Sandbox Autumn", as the battle list prints it.
	var map_name: String = MapPreviews.battle_map_caption(_battle, _selected_map())
	if map_name.is_empty():
		map_name = EMPTY_VALUE
	var battle_mode: String = _as_string(_battle.get("mode", ""))
	var title: String = map_name if battle_mode.is_empty() else map_name + NAME_MODE_SEPARATOR + battle_mode
	# The bar carries the battle's NAME, as the original's info panel does (BattleInfo.as:182 sets `nameTF` from
	# the `gameName` BattleSelectModel.as:453 / :483 passes in, which is battle.name); the map and the mode move
	# to the tooltip. A record with no name keeps the "map · mode" title it always had.
	var battle_name: String = MapPreviews.battle_name(_battle)
	if battle_name.is_empty():
		_map_name_label.text = title
		_map_name_bar.tooltip_text = title
	else:
		_map_name_label.text = battle_name
		_map_name_bar.tooltip_text = battle_name + "\n" + title
	# Map settings (owner request of 2026-09-24): the battle's settings in the create form's own words, one line each for
	# the rows its mode offers (BattleSettingsTable.summary) — ASSUMPTION: the reference shows only the icon bar.
	var settings_text: String = BattleSettingsTable.summary(_battle, _format_text())
	if not settings_text.is_empty():
		_map_name_bar.tooltip_text += "\n" + settings_text

	var red_players: Array = _as_array(_battle.get("red", []))
	var blue_players: Array = _as_array(_battle.get("blue", []))
	var max_players: int = maxi(_as_int(_battle.get("maxPlayers", 0)), 0)
	@warning_ignore("integer_division")
	var capacity: int = max_players / 2
	var playing: int = red_players.size() + blue_players.size()
	var free_slots: int = maxi(max_players - playing, 0)

	_playing_label.text = _counter_text("MAP_PLAYERS_PLAYING", str(playing))
	_free_label.text = _counter_text("MAP_SLOTS_FREE", str(free_slots))

	var own_id: String = _own_player_id()
	var deathmatch: bool = _is_deathmatch()
	_red_team.visible = not deathmatch
	_blue_team.visible = not deathmatch
	_join_red_button.visible = not deathmatch
	_join_blue_button.visible = not deathmatch
	_dm_players.visible = deathmatch
	_join_dm_button.visible = deathmatch
	_update_icon_bar()
	# The reference's `_available`: the player's rank must lie inside the battle's range (BattleSelectModel.as:405-408).
	var accessible: bool = AppState.battle_allows_own_rank(_battle)
	if deathmatch:
		var players: Array = red_players.duplicate()
		players.append_array(blue_players)
		_dm_players.set_players(players, max_players, own_id)
		var already_joined: bool = not _own_team_in(battle_id).is_empty()
		_set_button(_join_dm_button, "MAP_LEAVE" if already_joined else "MAP_JOIN",
				not already_joined and (not accessible or _dm_join_team().is_empty()))
		return

	_red_team.set_players(red_players, capacity, own_id)
	_blue_team.set_players(blue_players, capacity, own_id)

	# Button matrix (UI_SPEC "MapPanel" behaviour): a team's Play needs the rank, a free seat and — autobalance on — a
	# team no larger than the other (`countRed <= countBlue || !autoBalance`, ViewTDM.as:273-274).
	var own_team: String = _own_team_in(battle_id)
	var auto_balance: bool = bool(_battle.get("autoBalance", false))
	var red_closed: bool = not accessible or red_players.size() >= capacity \
			or (auto_balance and red_players.size() > blue_players.size())
	var blue_closed: bool = not accessible or blue_players.size() >= capacity \
			or (auto_balance and blue_players.size() > red_players.size())
	match own_team:
		TEAM_RED:
			_set_button(_join_red_button, "MAP_LEAVE", false)
			_set_button(_join_blue_button, "MAP_JOIN_BLUE", blue_closed)
		TEAM_BLUE:
			_set_button(_join_red_button, "MAP_JOIN_RED", red_closed)
			_set_button(_join_blue_button, "MAP_LEAVE", false)
		_:
			_set_button(_join_red_button, "MAP_JOIN_RED", red_closed)
			_set_button(_join_blue_button, "MAP_JOIN_BLUE", blue_closed)


## BattleInfo.setUp lays the BATTLE's allowed ranks right-to-left, 16 per row (BattleInfo.as:143-160). A record that
## predates the battle's own range (no minRank / maxRank) shows the map's range as before.
func _update_rank_bar() -> void:
	for child: Node in _rank_bar.get_children():
		_rank_bar.remove_child(child)
		child.queue_free()
	_rank_rows = 0
	var range_source: Dictionary = _battle if _battle.has("minRank") and _battle.has("maxRank") else _selected_map()
	var first_rank: int = _as_int(range_source.get("minRank", 0))
	var last_rank: int = mini(_as_int(range_source.get("maxRank", 0)), 31)
	if first_rank < 1 or last_rank < first_rank:
		return
	_rank_rows = ceili(float(last_rank - first_rank + 1) / float(RANK_ICONS_PER_ROW))
	for rank_number: int in range(last_rank, first_rank - 1, -1):
		var rank_icon: TextureRect = TextureRect.new()
		rank_icon.texture = ClassicSkin.texture(SMALL_RANK_ICON_SYMBOL % rank_number)
		rank_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var index: int = last_rank - rank_number
		rank_icon.position = Vector2(-(index % RANK_ICONS_PER_ROW) * 15, -floori(float(index) / float(RANK_ICONS_PER_ROW)) * RANK_ROW_STEP)
		_rank_bar.add_child(rank_icon)


## The reference's `iconBar` (BattleInfo.as:196-289): time limit, score limit, then the option icons, 12 px apart.
## Rebuilt from the battle record on every render; empty with no selection.
func _update_icon_bar() -> void:
	for child: Node in _icon_bar.get_children():
		_icon_bar.remove_child(child)
		child.queue_free()
	_time_label = null
	_time_left_ms = -1
	_countdown.stop()
	if _battle.is_empty():
		return
	var mode: String = _as_string(_battle.get("mode", "")).to_upper()
	var time_limit: int = _as_int(_battle.get("timeLimitSeconds", 0))
	if time_limit > 0:
		_add_icon(ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % ICON_TIME_LIMIT))
		_time_label = _add_icon_label(_format_countdown(time_limit))
		# A running round's clock, when the server publishes one (the battle record's `timeLeftMs`); otherwise the
		# configured limit stands still, as the reference's does for a battle whose clock has not started
		# (`dontStartCountDown = currentTime == 0`, BattleInfo.as:209-210).
		var time_left: Variant = _battle.get("timeLeftMs")
		if time_left is int or time_left is float:
			_time_left_ms = maxi(int(time_left), 0)
			_time_left_read_at_ms = Time.get_ticks_msec()
			_time_label.text = _format_countdown(ceili(float(_time_left_ms) / 1000.0))
			_countdown.start()
	var score_limit: int = _as_int(_battle.get("scoreLimit", 0))
	if score_limit > 0:
		var limit_icon: Texture2D
		if mode == "CP":
			limit_icon = ClassicSkin.texture("alternativa.tanks.models.battlefield.gui.statistics.field.IconField_dom")
		else:
			limit_icon = ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % (ICON_CTF if mode == "CTF" else ICON_KILL_LIMIT))
		_add_icon(limit_icon)
		_add_icon_label(str(score_limit))
	if bool(_battle.get("friendlyFire", false)):
		_add_icon(ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % ICON_FRIENDLY_FIRE))
	if bool(_battle.get("autoBalance", false)) and mode != "DM":
		_add_icon(ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % ICON_AUTO_BALANCE))
	if mode == "CTF":
		_add_icon(ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % ICON_CTF))
	elif mode == "CP":
		_add_icon(ClassicSkin.texture("alternativa.tanks.models.battlefield.gui.statistics.field.IconField_dom"))
	var pro: bool = bool(_battle.get("proBattle", false))
	if pro:
		_add_icon(ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % ICON_PAYD))
	if pro and bool(_battle.get("bonuses", false)):
		_add_icon(ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % ICON_INVENTORY))


## The battle's format as the create form's Format drop-down names it ("Without Format", "XP/BP" …), "" for a record
## without one.
func _format_text() -> String:
	var code: String = _as_string(_battle.get("format", "")).to_upper()
	for item: Dictionary in CreateBattleDialog.FORMAT_ITEMS:
		if str(item["code"]) == code:
			return tr(str(item["label"]))
	return ""


func _add_icon(texture: Texture2D) -> void:
	if texture == null:
		return
	var icon: TextureRect = TextureRect.new()
	icon.texture = texture
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_icon_bar.add_child(icon)


## A 14 px label with the reference's black glow (`GlowFilter(0, 1, 6, 6)`, BattleInfo.as:72), approximated by the
## same shadow the panel's other captions use.
func _add_icon_label(value: String) -> Label:
	var label: Label = Label.new()
	label.text = value
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	label.add_theme_constant_override("shadow_outline_size", 2)
	_icon_bar.add_child(label)
	return label


## "m:ss", the reference's own format (`min + ":" + (sec > 9 ? sec : "0" + sec)`, BattleInfo.as:321-324).
static func _format_countdown(seconds: int) -> String:
	var total: int = maxi(seconds, 0)
	@warning_ignore("integer_division")
	var minutes: int = total / 60
	return "%d:%02d" % [minutes, total % 60]


func _on_countdown_timeout() -> void:
	if _time_label == null or not is_instance_valid(_time_label) or _time_left_ms < 0:
		_countdown.stop()
		return
	var left_ms: int = maxi(_time_left_ms - (Time.get_ticks_msec() - _time_left_read_at_ms), 0)
	_time_label.text = _format_countdown(ceili(float(left_ms) / 1000.0))
	if left_ms <= 0:
		_countdown.stop()


func _set_button(button: Button, key: String, is_disabled: bool) -> void:
	button.text = tr(key)
	button.disabled = is_disabled


func _counter_text(key: String, value: String) -> String:
	return "%s: %s" % [tr(key), value]


# --- Helpers --------------------------------------------------------------------------------


func _selected_id() -> String:
	return _as_string(_battle.get("id", ""))


func _is_deathmatch() -> bool:
	return _as_string(_battle.get("mode", "")).to_upper() == "DM"


## Chooses a protocol bucket for a Deathmatch join. A DM has ONE capacity, `maxPlayers`, shared by both buckets and
## possibly odd (the server's rule since 2026-09-24, docs/BATTLE_SPEC.md §8.3; the reference's DM join checks
## `players.size() >= maxPeople`, LobbyManager.java:970): any bucket while the battle has a free seat — the smaller
## one, to keep them even — and "" when it is full.
func _dm_join_team() -> String:
	var capacity: int = maxi(_as_int(_battle.get("maxPlayers", 0)), 0)
	var red_count: int = _as_array(_battle.get("red", [])).size()
	var blue_count: int = _as_array(_battle.get("blue", [])).size()
	if red_count + blue_count >= capacity:
		return ""
	return TEAM_RED if red_count <= blue_count else TEAM_BLUE


## MapInfo of the selected battle from the AppState catalog; {} when unknown / not fetched.
func _selected_map() -> Dictionary:
	return AppState.find_map(_as_string(_battle.get("mapId", "")))


func _own_player_id() -> String:
	return _as_string(AppState.player.get("id", ""))


## The profile's capability flag for an admin (spectator mode): absent for everyone else, anything but `true` reads false.
func _can_spectate() -> bool:
	var flag: Variant = AppState.player.get("canSpectate", false)
	return flag is bool and flag


## "red" / "blue" if this player is in the given battle according to AppState, else "".
func _own_team_in(battle_id: String) -> String:
	if battle_id.is_empty() or AppState.current_battle_id != battle_id:
		return ""
	return AppState.current_team


static func _as_string(value: Variant) -> String:
	if value is String:
		var text_value: String = value
		return text_value
	return ""


static func _as_int(value: Variant) -> int:
	# JSON numbers arrive as float; tolerate numeric strings; anything else is 0.
	match typeof(value):
		TYPE_INT, TYPE_FLOAT:
			return int(value)
		TYPE_STRING:
			var text_value: String = value
			return int(text_value) if text_value.is_valid_int() else 0
		_:
			return 0


static func _as_array(value: Variant) -> Array:
	if value is Array:
		var list: Array = value
		return list
	return []
