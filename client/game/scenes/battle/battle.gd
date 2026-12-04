class_name BattleScreen
extends Control
## Battle screen (BATTLE_SPEC §4.2): loads the joined battle's Tanki map with MapLoader, lights it
## with MapEnvironment and drops the player's garage tank on a spawn point of their team.
##
## Flow: AppState.current_battle_id / current_team → AppState.find_battle() → AppState.find_map()
## (fetching the catalog once through NetClient when it is empty) → MapLoader.load_map_async() with
## the [game] maps/* folders → on map_loaded: environment, spawn (§4.4), PlayerTank.setup/spawn_at.
## There is no pause menu (removed on the owner's instruction, 2026-09-23; the original has none):
## the top bar's BATTLES button leaves the battle after the original's "Leave the battle?" YES / NO
## (LeaveBattleDialog) — battle.leave, then the lobby — the way the original's panel enables it in a
## battle (client-main PanelModel.as:807, startBattle; the question :1520-1545). A
## battle_left the player did not request (socket drop, server) toasts BATTLE_LEFT_TOAST and returns
## too. The top bar's SETTINGS opens this screen's own SettingsDialog, so a GRAPHICS option can be
## changed during a battle — the case _on_graphics_settings_changed() exists for.
##
## Once the map is up it also gives it its drop zones (docs/DROP_ZONES_SPEC.md): a [BonusField] over
## the map's own bonus regions, filtered to this battle's mode. The field only reports what a tank
## drove into; what a bonus *does* is decided here, next to what a supply does, because it is the
## same effect — see _apply_bonus().
##
## It is also the HUD's owner (docs/BATTLE_HUD_SPEC.md §2). Everything the HUD draws lives under
## %Hud and is hidden as one whole while the loading overlay or a dialog over the battle is up:
##   * the lobby's own TopBar scene at the top — the same instance, not a copy, so the rank badge,
##     XP bar, counters and buttons stay identical to the lobby and the garage;
##   * the health and reload bars over the tank (%HealthBars);
##   * the five supply slots along the bottom, on the five supply bindings (%SupplyBar);
##   * the held-open scoreboard (%Scoreboard), which exists only here.
## (The gray controls hint line that stood at the bottom left until 0.2.0 was removed on the owner's
## request of 2026-09-26; the overdrive logo's key label still reads the live bindings — _refresh_overdrive_text().)
## Every one of those is an action of InputBindings (docs/CONTROLS_SPEC.md §2), never a key code, so
## the Settings dialog's CONTROLS page can move any of them and this screen follows at once.
## This script is the adapter between those pieces and the rest of the game: it derives the numbers
## (§3 "Health": the equipped hull's armour stat, the equipped turret's reload time), applies what a
## supply does, and sends the use to the server. The HUD scenes themselves know none of that.
##
## It is also the battle's combat adapter (docs/PROTOCOL.md; 00_PORT_SPEC §5.3-§5.5), because it is
## the one node that knows the player, the roster, the equipped turret and the socket at once. It
## sends `battle.shot`, `battle.charge`, `battle.hit`, `battle.shot.stop` and `battle.aim` from the local weapon's own
## signals — never a damage number, which is the server's to roll — and it applies `battle.damaged`,
## `battle.healed` and `battle.killed` to whichever tank they name. Other players are [RemoteTank]s
## under %World, one per roster row, dressed from the loadout the roster publishes for them and driven
## by their owner's `battle.tank.state` stream (docs/BATTLE_SPEC.md §4.7): this screen also SENDS the
## local tank's own state on that stream, from [method _physics_process], and it is the owner of the
## spawn — the first state it sends, right after the tank is placed, is how everybody else learns
## where it stands. Their shots are replayed on those tanks too (`battle.shot.fired`, `.stopped`,
## `battle.aim.changed` and a railgun's `battle.charge.started` → [RemoteTank], docs/WEAPONS_SPEC.md §2.13); critical hits are later work. The supplies are
## the server's (docs/SUPPLIES_SPEC.md; owner request of 2026-09-24: TankiVerse parity): a supply key sends
## `battle.supply.use` and the HUD, the tank and the titles follow `battle.supply.used` / `battle.effect.*`; the mines
## are drawn and triggered by a [MineField], the supply crates by the [ServerBonusField].
## The whole of it sits behind [member offline_preview], like `battle_left`: a preview has no wire.
##
## The screen owns a deep copy of the scene's Environment (MapEnvironment mutates it), so it is also
## the one that hands it to GraphicsSettings: once in _ready(), again inside MapEnvironment.apply()
## with the map's own values under it, and again on every GraphicsSettings.changed — that last one is
## how the GRAPHICS page reaches a running battle without reloading the map.
##
## With [member offline_preview] (tools/battle_check.gd, tools/ui_shot.gd) NetClient is never
## touched and leaving only routes when a screen container is registered.
##
## Mouse control (docs/CONTROLS_SPEC.md §3) is a [BattleMouseControl] child fed three predicates of this
## screen — the chat / dialog / garage input lock, the scoreboard / results statistics lock, and "the battle
## is live" — so the capture follows the original's lock rules without a hook in each of those flows.

const SETTING_TARA_FOLDER: String = "game/maps/tara_folder"
## The spectator mode line sits this far below the top of the HUD (under the top bar).
const SPECTATOR_MODE_LINE_TOP: float = 52.0
## THE ONE FOLDER THE GAME READS MAPS FROM: `server/maps` of this repository, one XML file per map (docs/MAP_LOADER.md
## "The map XML"). It is the only map path this screen hands MapLoader — see _start().
const SETTING_DATA_FOLDER: String = "game/maps/data_folder"
## Empty on purpose: project.godot [game] is the one source of both folders (client/gamedata/tara and server/maps,
## written relative to the project and made absolute by ReleaseBuild.resolve_dev_folders()). The names stay because
## the dev tools hand them to _read_setting().
const DEFAULT_TARA_FOLDER: String = ""
const DEFAULT_DATA_FOLDER: String = ""
const TEAM_RED: String = "red"
const TEAM_BLUE: String = "blue"
const RED_TEAM_COLOR: Color = Color(0.937, 0.267, 0.267, 1.0)
const BLUE_TEAM_COLOR: Color = Color(0.231, 0.51, 0.965, 1.0)
const MODE_DM: String = "DM"
const MODE_CP: String = "CP"
const LABEL_SEPARATOR: String = " · "
const DEFAULT_HULL_ID: String = "hunter"
const DEFAULT_TURRET_ID: String = "smoky"
## No spawn marker at all: the tank starts this high above the map origin.
const FALLBACK_SPAWN_HEIGHT: float = 2.0
## No usable lowerDeathZone: the tank respawns this far below its spawn.
const FALLBACK_KILL_DEPTH: float = 100.0
const MARKER_META_MODE: StringName = &"mode"
const MARKER_META_TEAM: StringName = &"team"

# --- HUD (docs/BATTLE_HUD_SPEC.md §2 and §3) ---------------------------------------------------

## How often the open scoreboard is redrawn on its own clock. `battle.upserted` is the only roster
## event, and the server publishes a roster when it *changes*, not on a timer — while the local
## player's own ping is rewritten silently by every `heartbeat` (3 s, PROTOCOL.md "Ping"). Without
## this tick a player holding Tab in a battle whose roster is stable would stare at the number the
## overlay read when it opened, em dash included when it opened before the first heartbeat landed.
## One second is well under the heartbeat interval and the redraw is a handful of labels.
const SCOREBOARD_REFRESH_SECONDS: float = 1.0
## Runs this screen's `_process` **after** PlayerTank's. Godot walks the tree top down, so the root
## (this node) is processed before the tank that hangs under it — and _update_overhead_bars() would
## then unproject through the camera pose PlayerTank._process is only about to write, i.e. the pose
## of the previous frame. The bars would trail the hull by one frame the whole time the player
## drives. Anything above the tank's default 0 puts this node last.
const PROCESS_PRIORITY_AFTER_TANK: int = 1
# The scoreboard (Tab by default) and the five supply slots (1–5) are actions
# (docs/CONTROLS_SPEC.md §2): InputBindings.ACTION_SCOREBOARD and InputBindings.SUPPLY_ACTIONS. The
# screen never tests a key code, so a player who rebinds any of them in Settings is obeyed with no
# restart.

## Supply ids whose effect this screen applies itself (GARAGE_SPEC §1 "Catalog contents"). The six
## slots themselves come from the catalog (BattleSupplyBar); only what an effect *does* to the local
## tank is keyed to its id here (docs/SUPPLIES_SPEC.md §4.2).
const SUPPLY_REPAIR_KIT: String = "repair_kit"
const SUPPLY_NITRO: String = "nitro"
## What the nitro multiplies the tank's caps by while it runs: +50 % = 1.5 × the hull's own top speed (owner request of
## 2026-11-05; the reference's `speed + speed / 100 × 30` was 1.3, server-main battles/effects/impl/NitroEffect.java:24;
## client-main Tank.as:675), and the turn speed sent back
## unchanged (NitroEffect.java:25-26 → 1.0: a boosted tank is faster, not more agile). The caps JUMP to them — the
## reference's `change_spec_tank {…, immediate: true}` → `setMaxSpeed(…, true)` (Tank.as:839-850; SUPPLIES_SPEC D27) —
## through PlayerTank.apply_speed_boost(…, immediate = true). Tools read these two.
const SUPPLY_SPEED_FACTOR: float = 1.5
const SUPPLY_TURN_FACTOR: float = 1.0
## Our `battle.supply.use` (the reference's `battle;activate_item;<id>;x;y;z`, InventoryItemModel.as:68-84 — without the
## position: the server anchors a mine on the pose it holds, SUPPLIES_SPEC §2.2) and our `battle.mine.touch` (`mine_hit`,
## BattleMinesModel.as:345-348). Both go out right after the pose they are checked against ([method _physics_process]).
const MSG_SUPPLY_USE: String = "battle.supply.use"
const MSG_MINE_TOUCH: String = "battle.mine.touch"
## mine.cfg `minDistanceFromBase 6` (metres): inside it the mine slot is FORCED-locked (BattleMinesModel.as:126, :326-343).
const MINE_MIN_DISTANCE_FROM_BASE: float = 6.0
## An enemy title shows under 70 m and hides at 70.5 m from the camera (`DefaultUserTitlesRender.as:22-23`, 7000 / 7050
## cm): beyond that its line of sight is not ray-tested at all.
const USER_TITLE_RAY_REACH_METRES: float = 70.5
## How long an enemy's line of sight is kept before it is ray-tested again, milliseconds. A title fades in and out
## over far longer than this, and testing every enemy on every rendered frame was up to six rays a tank a frame: a
## frame slower than this still tests every frame.
const USER_TITLE_RAY_INTERVAL_MS: int = 33

# --- Drop zones (docs/DROP_ZONES_SPEC.md) -------------------------------------------------------

## Translation key per bonus kind, for the line that names what was just picked up. Written out
## rather than built from the id so the keys are findable — by a reader, and by the validator's
## static scan of the translation table. Only the gold box has a line: the reference shows nothing
## for a supply crate (its server sends `user_log` for gold only, BonusTakeModel.java:49-58;
## docs/SUPPLIES_SPEC.md D8 — owner request of 2026-09-24: TankiVerse parity).
const BONUS_NAME_KEYS: Dictionary = {
	"gold": "BONUS_GOLD",
	# The container (owner request of 2026-10-14) shows "CONTAINER +1" for our own take, like the gold box's line.
	"container": "BONUS_CONTAINER",
	# The crystal box (owner request of 2026-11-04) shows "CRYSTALS +10" for our own take.
	"crystal": "BONUS_CRYSTAL",
}
## What a gold box is worth — the reference's `GOLD_BONUS_COST` (REF server-main
## battles/bonuses/model/BonusTakeModel.java:25). There is no crystal box any more (owner request of
## 2026-09-24: TankiVerse parity, DECISIONS X1). OFFLINE ONLY: an offline preview's dev tools drop gold boxes
## through BonusField's hook and count them here, for this battle. In an online battle the gold box is the
## server's (DECISIONS X2, [ServerBonusField]): it credits the account itself and the pickup line shows the
## `crystals` of its `battle.bonus.taken` (DROP_ZONES_SPEC "Gold box").
const BONUS_GOLD_REWARD: int = 1000
## Our touch of a server gold box (`battle;attempt_to_take_bonus`, client-main BattlefieldModel.as:497-505).
const MSG_BONUS_TAKE: String = "battle.bonus.take"
## How long the pickup line stays on screen.
const BONUS_NOTICE_SECONDS: float = 2.5
## The last of those seconds is the fade.
const BONUS_NOTICE_FADE_SECONDS: float = 0.8

# --- Combat (docs/PROTOCOL.md; 00_PORT_SPEC §5.3-§5.5) ------------------------------------------

## The combat message types this screen puts on the wire. Spelled as constants because each one is
## written in exactly one place and read in this comment: `battle.shot` on the local weapon's
## [signal Weapon.shot_fired], `battle.charge` on the railgun's [signal Weapon.charge_started] (its press edge,
## the reference's `battle;start_fire`, client-main RailgunModel.as:292-295), `battle.shot.stop` on the release of a held-fire turret (the player's own,
## or the weapon's own gauge letting go — [signal Weapon.released_by_weapon]),
## `battle.hit` once per resolved shot (or per damage tick), `battle.aim` on shaft's zoom edge.
const MSG_SHOT: String = "battle.shot"
const MSG_SHOT_STOP: String = "battle.shot.stop"
const MSG_CHARGE: String = "battle.charge"
const MSG_HIT: String = "battle.hit"
const MSG_AIM: String = "battle.aim"
## The striker's laser took a target or let go of it (docs/STRIKER_SPEC.md section 6): sent on the CHANGE only, from
## [signal StrikerWeapon.lock_changed].
const MSG_LOCK: String = "battle.lock"
## The vulcan's edge into and out of its overheat: the reference's `battle;start_heat_effect` /
## `battle;stop_heat_effect` (MachineGunModel.as:325-355) as one message with a flag.
const MSG_HEAT: String = "battle.heat"
const MSG_SELF_DESTRUCT: String = "battle.selfdestruct"
## --- Respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn"; owner request of 2026-09-24: TankiVerse parity) ---
## Sent once the map is up: the reference's `battle;get_init_data_local_tank` (BattlefieldModel.as:606-609), which
## starts the first spawn on the server.
const MSG_READY: String = "battle.ready"
## `CHANGE_TEAM_ALERT_DELAY` (client-main TankModel.as:128): the team alert's lifetime, seconds.
const TEAM_ALERT_SECONDS: int = 5
## The local tank's pose stream (docs/PROTOCOL.md "battle.tank.state"), sent by [method _poll_tank_state].
const MSG_TANK_STATE: String = "battle.tank.state"
## How many players' streams may wait in [member _pending_states] for a tank that does not exist yet. A
## battle holds at most a few dozen players; the cap only stops a stream about ids that are never going
## to be on the roster from growing the table for as long as the screen lives. ASSUMPTION.
const MAX_PENDING_STATES: int = 64
## The most frames a joiner's tank waits in [member _deferred_builds] for its parts; then it is built, waiting for them as
## before. ASSUMPTION: a perf bound (half a second at 60 FPS), not game content.
const DEFERRED_BUILD_MAX_FRAMES: int = 30
## How long the self-destruct countdown runs — `TankModel.SUICIDE_DELAY = 3000` ms
## (TankModel.as:134). `GARAGE_SUICIDE_DELAY` is the same 3000 (`:135`).
const SELF_DESTRUCT_DELAY_MS: int = 3000

## When the running countdown expires, on Time.get_ticks_msec()`s clock; −1 when none is running.
## The original parks the same state in `suicideTime` at `int.MAX_VALUE` (TankModel.as:1381).
var _self_destruct_end_ms: int = -1
## `TankModel.awaitingKillCommand` (`:1383`): a suicide has been sent and the server has not yet
## answered with the kill. It is what stops a second send, and the reason there is no cooldown
## anywhere — the state machine is the cooldown.
var _awaiting_self_destruct: bool = false
## `tickPeriod` in milliseconds for the families that have one — 500 ms for firebird, freeze and
## isida, 250 ms for vulcan (00_PORT_SPEC §5.6 "The tick clock"). The weapon knows its own period,
## but does not publish it, and the weapons are finished and not ours to change; these are the
## configured values the contract itself names, and the server tests a `battle.hit` against exactly
## them. Every other family sends `tickPeriod: null`.
const TICK_PERIOD_STREAM_MS: int = 500
const TICK_PERIOD_SPINUP_MS: int = 250
## Objectives port (docs/PROTOCOL.md): the local hull touched a flag's box (`battle;attempt_to_take_flag`), and the F key
## (`battle;flag_drop` / `battle;suicide_flag`, as `{ overGround }`).
const MSG_FLAG_TOUCH: String = "battle.flag.touch"
const MSG_FLAG_DROP: String = "battle.flag.drop"
# --- Garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24:
# TankiVerse parity, DECISIONS G1-G5) ---------------------------------------------------------------------------------
## The in-battle garage was closed: the reference's `battle;request_suicide` (client-main PanelModel.as:382-386).
const MSG_GARAGE_CLOSE: String = "battle.garage.close"
## The garage countdown ran out (or the tank was not controllable): `battle;before_garage_change` + `battle;suicide1`
## (TankModel.as:1408-1416, :1620-1628), one message.
const MSG_EQUIPMENT_APPLY: String = "battle.equipment.apply"
## The garage scene, loaded the first time the garage is opened in a battle (a battle never needs it otherwise).
const GARAGE_SCENE_PATH: String = "res://scenes/garage/garage.tscn"
## How long the teardown polls a garage-scene load that is still in progress before leaving it to the loader (_exit_tree).
const GARAGE_TEARDOWN_POLL_MS: int = 3000
## `Main.blur()`: a stage-sized black bitmap at alpha 0.5 laid over the battle (client-main alternativa/init/Main.as:317-318).
const GARAGE_DIM_COLOR: Color = Color(0.0, 0.0, 0.0, 0.5)
## The in-battle garage's canvas layer: over the battle, its HUD and any panel added to it at run time, under
## main.tscn's ToastLayer (100) so a refusal toast still shows over it. ASSUMPTION (the reference's own order: the dim in
## Main.contentLayer over the battle, the garage window above it).
const GARAGE_OVERLAY_LAYER: int = 50
## The 500 ms between `battle;before_garage_change` and `battle;suicide1` (`setTimeout(..., 500)`, TankModel.as:1411-1414,
## :1623-1626): every client removes the exploded tank and re-creates it with the new equipment this long after the
## change (`res_user` / `res1_user`, BattleController.as:1101-1106).
const EQUIPMENT_REBUILD_DELAY_MS: int = 500
## `GARAGE_SUICIDE_DELAY = 3000` (client-main TankModel.as:135): the garage countdown, on the self-destruct panel.
const GARAGE_SUICIDE_DELAY_MS: int = 3000

## Set by dev tools before the screen enters the tree: no NetClient calls at all.
@export var offline_preview: bool = false

## Seed for the spawn choice; −1 = randomize. Tools set it before the screen enters the tree.
var spawn_seed: int = -1
## True once the map is up and the loading overlay is gone — the screen is live. Offline the tank stands on its spawn
## by then; online it is still off the field until the server's first `battle.respawned` (docs/BATTLE_LIFECYCLE.md
## "Respawn"), which [method PlayerTank.is_off_field] tells.
var is_spawned: bool = false
## "" while fine; otherwise the error key, plus ": <first loader error>" for a failed map load.
var load_error: String = ""

## Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): an admin who came in with `battle.spectate` watches this battle from no
## seat (AppState.spectating, read once when the screen is built). Such a screen runs a joiner's whole loading path and never
## gets its tank spawned - the player tank stays off the field and out of sight, the [SpectatorCamera] takes the tank
## camera's place, and nothing a player's screen sends goes out (`battle.ready`, a pose, an activity ping, a supply, a garage
## change): the server answers every one of them from a spectator with `not_in_battle`.
var _spectator: bool = false
var _spectator_camera: SpectatorCamera = null
## The spectator's Backslash toggle for the name plates (SpectatorCamera.titles_toggle_requested).
var _spectator_titles_shown: bool = true
## The camera mode line under the top bar (owner request of 2026-10-06): the mode, the player watched and the keys; part of the HUD, so H hides it.
var _spectator_mode_box: VBoxContainer = null
var _spectator_mode_label: Label = null

@onready var _world: Node3D = %World
@onready var _environment: WorldEnvironment = %Environment
@onready var _sun: DirectionalLight3D = %Sun
@onready var _loader: MapLoader = %MapLoader
@onready var _player_tank: PlayerTank = %PlayerTank
@onready var _storm_weather: StormWeather = %StormWeather
@onready var _winter_blizzard: WinterBlizzard = %WinterBlizzard
## WINTER NIGHT's tank-only light, built by _apply_winter_blizzard() the first time a map is applied.
var _tank_night_fill: TankNightFill = null
@onready var _autumn_leaves: AutumnLeaves = %AutumnLeaves
## The Halloween 2016 atmosphere (scenes/battle/atmosphere, docs/HALLOWEEN_ATMOSPHERE.md): built only for a map whose map.xml
## carries an <atmosphere> block, whatever the battle's theme.
@onready var _halloween_atmosphere: HalloweenAtmosphere = %HalloweenAtmosphere
@onready var _map_ambience: MapAmbience = %MapAmbience
@onready var _map_label: Label = %MapLabel
@onready var _mode_team_label: Label = %ModeTeamLabel
@onready var _loading_overlay: PanelContainer = %LoadingOverlay
@onready var _loading_label: Label = %LoadingLabel
@onready var _loading_bar: ProgressBar = %LoadingBar
@onready var _loading_error: Label = %LoadingError
## The original game's loading window (tip pictures and the green bar) over the whole screen while the map loads; the
## LoadingOverlay above stays the "still loading" state and the error message, and draws nothing while this is up.
@onready var _tips_loader: LoaderWindow = %TipsLoader
@onready var _back_button: Button = %BackButton
@onready var _settings_dialog: SettingsDialog = %SettingsDialog
@onready var _placeholder_dialog: PlaceholderDialog = %PlaceholderDialog
@onready var _leave_dialog: LeaveBattleDialog = %LeaveBattleDialog
@onready var _hud: Control = %Hud
@onready var _top_bar: TopBar = %TopBar
@onready var _health_bars: BattleHealthBars = %HealthBars
@onready var _supply_bar: BattleSupplyBar = %SupplyBar
@onready var _scoreboard: BattleScoreboard = %Scoreboard
@onready var _suicide_indicator: BattleSuicideIndicator = %SuicideIndicator
@onready var _bonus_label: Label = %BonusLabel
# --- Notifications (docs/BATTLE_HUD_SPEC.md §2 "Battle messages"; owner request of 2026-09-24: TankiVerse parity) ----
## The reference's centre lines (BattlefieldMessages) and top-right battle log (gui/statistics/messages), and what feeds
## them from the synchronized events (BattleNotifications, built in _ready()).
@onready var _battle_messages: BattleMessages = %BattleMessages
@onready var _action_feed: BattleActionFeed = %ActionFeed
var _notifications: BattleNotifications = null
# --- Battle chat (docs/CHAT_COMMANDS_SPEC.md §6; owner request of 2026-09-24: the decompiled original's battle chat) ---
## Built under %Hud in _ready(); while it is open the tank neither drives nor fires and the supply slots are locked (the
## original's CHAT input lock, client-to-original BattleChat.as:152, :221).
var _battle_chat: BattleChat = null
var _chat_open: bool = false
# --- Mouse control (docs/CONTROLS_SPEC.md §3; owner request: mouse control from TankiVerse in the settings) ----------
## The capture and its lock rules (the original's BattleInputServiceImpl mouse half), built in _ready() and fed this
## screen's lock predicates: the chat and every dialog release the mouse, the scoreboard and the results table too.
var _mouse_control: BattleMouseControl = null

## Battle Dictionary (PROTOCOL.md) this screen was opened for; {} when unknown.
var _battle: Dictionary = {}
## MapInfo Dictionary (BATTLE_SPEC §1.1); {} when unknown.
var _map: Dictionary = {}
## "red" | "blue" | "".
var _team: String = ""
## "DM" | "TDM" | "CTF" | "CP" | "".
var _mode: String = ""
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _is_leaving: bool = false
## The shared asset caches were released for this screen (see [method _release_asset_caches]).
var _asset_caches_released: bool = false
## A top-bar dialog (Settings, a placeholder or the leave confirmation) is open over the battle: the
## tank does not drive and the HUD is hidden; world and network updates continue.
## Closing the dialog ends it.
var _dialog_open: bool = false
# --- Objectives + round end (docs/OBJECTIVE_MODES.md; owner request of 2026-09-24: TankiVerse parity, DECISIONS O1-O8) --
## The CTF flags / CP points in the world (built for those modes once the map is up).
var _objective_field: ObjectiveField
var _objectives: Dictionary = {}
var _last_objective_event: int = -1
## Notifications: the first objective snapshot has been taken as history (see _on_objectives_updated).
var _objective_events_primed: bool = false
## The round's finish window (`battle.round.state` phase "finished", every mode): controls, supplies, self-destruct,
## the F key and Tab are locked, as the reference's battleFinish disables the user's controls (BattlefieldModel.as:519-549).
var _round_intermission: bool = false
## The bottom-right fields frame (fund, limit, time), the CP key-point panel, the CP screen markers and the results table,
## all under %Hud and built in _ready() (objectives port; the old top panel ObjectiveHud is gone, decision O1).
var _field_limits: BattleFieldLimits = null
## The FPS / Ping frame left of the fields frame (owner request of 2026-09-26; BATTLE_HUD_SPEC §2 "Bottom right").
var _field_net_stats: BattleFieldNetStats = null
var _key_points_panel: BattleKeyPointsPanel = null
var _key_point_markers: BattleKeyPointMarkers = null
var _battle_results: BattleResults = null
## The round number of the last `battle.round.state` (0 = none yet): a higher one while running is a restart.
var _round_number: int = 0
## Translation key of the current error ("" = none) and the untranslated loader detail.
var _error_key: String = ""
var _error_detail: String = ""
## MapEnvironment.skybox_revolution_speed() of the loaded map: 0 for all but the three space maps
## that turn their star field, which is the only part of _process() it decides.
var _skybox_revolution_speed: float = 0.0
## Guards the quit sequence of the top bar's QUIT against a second click.
var _is_quitting: bool = false
## tools/ui_shot.gd: the scoreboard is held open without a key (see pin_scoreboard()).
var _scoreboard_pinned: bool = false
## Seconds until the open scoreboard is redrawn again (SCOREBOARD_REFRESH_SECONDS).
var _scoreboard_refresh_left: float = 0.0
## The space maps' aurora canvas background (SpaceSky), or null for a non-space map. Owned here so it
## is freed with the map; freeing it restores the Environment's cube-face sky.
var _space_sky: SpaceSky = null
## The day / night maps' dynamic sky (DynamicSky: clock, sun and moon, the map's moving lights), or null
## on a space map and on WINTER NIGHT's panorama. Owned here so it is freed with the map, which is what
## gives %Sun its sky_mode and its authored levels back.
var _dynamic_sky: DynamicSky = null
## This battle's drop zones (DROP_ZONES_SPEC §2), or null before the map is up / on a map with no
## bonus region the mode allows. Owned here so it is freed with the map.
var _bonus_field: BonusField = null
## The server's gold boxes (docs/DROP_ZONES_SPEC.md "Gold box"; DECISIONS X2), or null offline / before the map is up.
## Under %World, so it is freed with the map.
var _server_bonus_field: ServerBonusField = null
## The fixed pool of real lights the bonus crates share (BonusLightPool), made once when the map is up, before any crate, and
## never changed afterwards; under %World, so it is freed with the map.
var _bonus_light_pool: BonusLightPool = null
## Crystals collected from gold boxes in this battle. Battle-local and OFFLINE only: see BONUS_GOLD_REWARD.
var _bonus_crystals: int = 0
# --- Supplies + effects + mines (docs/SUPPLIES_SPEC.md §4; owner request of 2026-09-24: TankiVerse parity) ------------
## The other tanks' user titles (UI's BattleUserTitles, `%UserTitles` under %Hud), or null in a scene without it.
@onready var _user_titles: BattleUserTitles = get_node_or_null("%UserTitles") as BattleUserTitles
## The floating damage numbers (docs/BATTLE_HUD_SPEC.md §7), built under %Hud right behind the user titles in _ready().
var _damage_indicators: BattleDamageIndicators = null
## The mines of this battle (online only), under %World so they are freed with the map; null before the map is up.
var _mine_field: MineField = null
## Our `battle.supply.use` requests waiting for the pose they are checked against: `{ itemId, seq }`, sent right after
## the next pose poll ([method _flush_supply_uses]); and the last seq given out (echoed by `used` / `refused`).
var _pending_supply_uses: Array[Dictionary] = []
var _supply_seq: int = 0
## The FORCED and GUI lock bits last written to the bar, so each is written only on a change (§4.2 "Locks").
var _forced_mine_lock: bool = false
var _gui_lock: bool = false
## The offline preview's own effect clocks (no server to end them): effect id → Time.get_ticks_msec() it ends at; and
## the repair kit's heal ticks — 200 HP every 100 ms, at most 20 (HealthEffect.java:24-46).
var _offline_effects: Dictionary = {}
var _offline_repair_ticks_left: int = 0
var _offline_repair_next_ms: int = 0
## The other tanks' title rows handed to BattleUserTitles every frame (reused), and each player's `{ name, rank, team }`
## off the roster (rebuilt on every roster change).
var _title_rows: Array[Dictionary] = []
## Scratch rows and ray query belong to this battle, avoiding per-tank/per-ray allocations each frame.
var _title_row_pool: Array[Dictionary] = []
var _title_ray_query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
var _roster_titles: Dictionary = {}
## Each enemy's last line-of-sight answer and when it was taken (USER_TITLE_RAY_INTERVAL_MS): player id -> bool,
## player id -> ticks, milliseconds. Forgotten with the roster.
var _title_los: Dictionary = {}
var _title_los_ms: Dictionary = {}
## Seconds the pickup line still has on screen; 0 when there is none.
var _bonus_notice_left: float = 0.0

# --- Combat (docs/PROTOCOL.md; 00_PORT_SPEC §5.3-§5.5) ------------------------------------------

## The other players' tanks, keyed by player id — one [RemoteTank] per roster row that is not ours,
## built and freed by [method _sync_remote_tanks]. Empty in an offline preview, which has no wire and
## therefore no other players (the same gate `battle_left` is behind).
var _remote_tanks: Dictionary = {}
## `TankModel.signature()` of the look each remote tank was built from, keyed by player id: a roster
## row whose loadout now signs differently rebuilds that tank (see [method _sync_remote_tanks]).
var _remote_signatures: Dictionary = {}
## [method _look_signature] of the look the LOCAL tank was last built from (the map load, an equipment change, a spawn
## that carried other skins — [method _adopt_spawn_loadout]).
var _local_signature: String = ""
## The loadout each tank took at its last spawn (`battle.respawned.loadout`), keyed by player id. The server reads the
## skins at every spawn, and a skin mounted during the battle is not an equipment change
## (docs/GARAGE_2017_2019_SPEC.md §6.7.4), so a roster row that still lists the join-time skins must not
## dress the tank back: see [method _roster_look].
var _spawn_loadouts: Dictionary = {}
## Remote tanks that left the roster while dying ([method _is_dying]), oldest first: out of [member _remote_tanks] and
## renamed, so no message and no returning player id reaches them, each plays its explosion and wreck out under
## %World and is freed once off the field ([method _advance_dying_tanks]); leaving the battle frees them with the screen.
## Owner report of 2026-10-03 (a bot whose seat the server freed right after its death showed no explosion): a deviation
## from the reference, whose hull leaves the scene at once and whose death effect is then killed before its explosion
## (RSC `Nyf.kill` / `play`, AS/obfuscation/fafiqu/Nyf.as:39-42, :52-55). Untyped: an entry is read as a
## Variant and checked before it is cast (see [method _remote_tank]).
var _leaving_tanks: Array = []
## Player ids whose new look waits for their tank's death to be over: a dying tank is never replaced by a rebuilt one,
## which would cut its explosion and wreck; the roster is synced again once it is off the field.
var _looks_after_death: Dictionary = {}
## AppState.garage_catalog by item id — the first entry of each id, which is what the scan it replaces returned — and
## the catalog array (and its size) the index was built from; rebuilt when AppState replaces the catalog (perf pass,
## research perf.md C10: every roster row of every battle.upserted scanned the whole catalog five times).
static var _catalog_index: Dictionary = {}
static var _catalog_indexed: Array = []
static var _catalog_indexed_size: int = -1
## The `battle.tank.state` stream of every player whose tank does not exist yet, keyed by player id, as a
## [TankSnapshotBuffer] of its own — a peer's states arrive while the map is still loading and before the
## roster row that builds its tank. The buffer applies the same ordering and snap rules a tank's own does
## (a late-join copy older than a live state refused, a restarted sender taken), and the tank that is
## finally built takes the whole of it over ([method RemoteTank.adopt_pose_stream]), so it starts where
## its owner is by now and not at a packet seconds old. Dropped for a player who is not on the roster.
var _pending_states: Dictionary = {}
## The tank of a player who joined during play, waiting for its parts: player id -> { team, look, signature, frames }
## (Phase 2 stage 2B). The roster sync starts decoding them on worker threads (TankModel.prepare, _prepare_look); building
## the tank in that same frame waited for the workers and made every mesh and texture there. [method _advance_deferred_builds]
## builds it in the first frame that finds every part ready (one tank a frame), or after [constant DEFERRED_BUILD_MAX_FRAMES]
## frames. Nobody sees the wait: a joiner's tank is not on the field before its owner spawns, its pose stream waits in
## [member _pending_states] and its combat state in AppState as for any tank built after its first message, and a respawn or
## an activation for it builds it at once ([method _build_deferred]). Tanks already built are never deferred.
var _deferred_builds: Dictionary = {}
## True from the moment the map is up and [method _sync_remote_tanks] has run once: from then on every
## roster change builds and frees tanks. Before it, a roster change only drops the waiting streams of
## players who are gone.
var _remote_tanks_live: bool = false
## The held-fire turrets' `battle.shot.stop` is owed: a press went out (`battle.shot`) and no release has
## followed it yet. The release is sent once — on the key's release edge or on the weapon letting go by
## itself, whichever comes first — and not again for the same press.
var _held_fire_stop_owed: bool = false
## The local tank's pose stream: the send policy, and the reusable [TankSnapshot] the tank is read
## into every physics tick.
var _tank_state_sender: TankStateSender = TankStateSender.new()
var _local_state: TankSnapshot = TankSnapshot.new()
## Reports the server judges against the tank's pose, held for the next physics tick and sent right after the pose
## poll with a mandatory pose ahead of them — RSC's `Vegepos.figahe` → `TankModel.lysi(true)`, an immediate fullMove
## (`AS/obfuscation/cawutare/Tane.as:63-67`), before a flag take or drop (`AS/obfuscation/mujusaqim/Linizujim.as:474-478,
## 618-628`) and every hit report (`AS/alternativa/tanks/models/weapon/smoky/Riqicuso.as:176`). Each entry {type,
## payload} ([method _send_after_pose], [method _flush_pose_outbox]).
var _pose_outbox: Array[Dictionary] = []
## The local tank's weapon, kept so its three signals are connected exactly once and so the aim poll
## does not walk the tree every frame. Null until the tank is built, and on a machine whose catalog
## has no row for the equipped turret.
var _local_weapon: Weapon = null
## The same weapon as a [ShaftWeapon], or null for the other ten turrets — shaft is the only one with
## a zoom mode and therefore the only one that sends `battle.aim`.
var _shaft_weapon: ShaftWeapon = null
## The same weapon as a [StrikerWeapon], or null for the other eleven turrets: the striker alone puts a rocket id (and, in a
## salvo, a target and an index) on its shots, sends `battle.lock` and reports each explosion as its own `battle.hit`.
var _striker_weapon: StrikerWeapon = null
## The player id of the current salvo's target, kept from the first rocket: a target that leaves the battle mid-salvo is a
## freed node by the time the later rockets go out, and their `targetId` must still name it.
var _striker_salvo_target_id: String = ""
## Whether the shaft was aiming on the previous frame, so `battle.aim` is sent on the EDGE and not
## once per frame (the message means "entered / left zoom mode").
var _shaft_aiming: bool = false
## The equipped turret as the wire names it: every combat message carries the pair, and the server
## checks it against the loadout it has on record.
var _local_turret_id: String = ""
var _local_turret_modification: int = 0

## One `battle.hit` under construction. The contract puts every victim of one shot in a single
## message — a railgun's whole pierce line in order, thunder's main target plus its splash — so the
## reports a weapon emits inside one tick are collected here and sent once, at the end of the frame.
## Entries are `{ "playerId", "point", "distance" }`; `pierceIndex` is written at flush, because it
## is the position in the finished list and not a property of the report.
var _hit_targets: Array[Dictionary] = []
## The shot's terminal point on the map (`staticPoint`), and whether there is one. A miss carries it
## and no targets; a pierce line that ends in a wall carries both.
var _hit_static_point: Vector3 = Vector3.ZERO
var _hit_has_static: bool = false
## True once a report in this batch came from [signal Weapon.damage_dealt] — i.e. the batch is a real
## damage tick and not just an aiming update. It is what stops a spun-up vulcan sending a message
## every 50 ms: its fan publishes [signal Weapon.target_hit] five times per damage tick
## (spinup_weapon.gd:476 against :517), and only the tick is a hit.
var _hit_has_damage: bool = false
## The victim [signal Weapon.target_hit] named for this batch: the shot's OWN target, as opposed to
## the ones a splash caught. "" when the shot landed on the map. See [method _flush_hit_batch] for
## the one family whose order this fixes.
var _hit_main_player_id: String = ""
## Whether a flush is already queued for the end of this frame.
var _hit_flush_queued: bool = false
## Where the shot that opened the current batch was traced from, so a report that carries no distance
## of its own still gets a true one.
var _shot_origin: Vector3 = Vector3.ZERO

# --- Respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn") ------------------------------------------------------

## `battle.ready` has gone out for this stay (it is sent once).
var _ready_sent: bool = false
## The marker picked for the local spawn when the server sent no point (a map its catalog lacks): chosen at the
## prepare so the fly camera and the spawn agree. Null when none is pending.
var _fallback_spawn: Variant = null
## How long the loading overlay waits, once the map is up and `battle.ready` is out, for the server's
## `battle.spawn.prepare` of the first spawn (it comes one 50 ms server tick plus the round trip after the ready), so the
## camera's first view is the spawn the server picked. A server that does not answer in time lets the overlay go and the
## prepare flies the camera as it always did.
const FIRST_SPAWN_VIEW_WAIT_MS: int = 2000
## True while the overlay waits for that prepare ([method _take_first_spawn_view]); the prepare is kept in
## [member _first_spawn_prepare] instead of being applied, because the screen is not live yet.
var _awaiting_first_spawn_view: bool = false
var _first_spawn_prepare: Variant = null
## Our own `battle.respawned` if it arrived inside that wait (a server that does not keep RSC's 4 s between the two):
## replayed the moment the screen is live, so the spawn is never lost.
var _first_spawn_respawned: Variant = null
## The team the team alert was last shown for ("" = never): `ChangeTeamAlert` shows on the first spawn of a team
## battle and on a spawn whose team differs (client-main TankModel.as:754-760).
var _team_alert_team: String = ""
## The port of `forms/ChangeTeamAlert.as`, added under %Hud in _ready().
var _team_alert: BattleTeamAlert = null

# --- Garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle"; DECISIONS G1-G5) ---------------

## The open in-battle garage: its canvas layer, the 50 % dim over the battle and the garage scene in its in-battle mode.
## All null while it is closed; one at most (_open_garage_overlay).
var _garage_layer: CanvasLayer = null
var _garage_dim: ColorRect = null
var _garage_overlay: GarageScreen = null
## garage.tscn, kept by this screen once it is loaded (perf pass): nothing else holds it during a battle, so every open
## loaded the scene again — 41 ms of the opening frame (scratchpad pcb_probe exists). It is requested on a loader
## thread as the battle loads (_start) and taken, or loaded, by the first open (_garage_scene_for_overlay).
var _garage_scene: PackedScene = null
## True while that threaded request is out and not yet taken (ResourceLoader.load_threaded_get owes it a call).
var _garage_scene_requested: bool = false
## Our last `battle.garage.close`: its number (echoed by the answer, so an older answer is recognised) and whether its
## answer is still due.
var _garage_close_seq: int = 0
var _garage_close_pending: bool = false
## A close (arrow, Esc, the dim) pressed while a garage request was in flight: it happens once that request is answered
## (_advance_queued_garage_close).
var _garage_close_queued: bool = false
## The running self-destruct countdown is the GARAGE one (`suicideToGarage`, TankModel.as:151): at zero it sends
## `battle.equipment.apply`, not `battle.selfdestruct`. Cleared by every end of the countdown, a death included — the
## reference's flag survives the death and turns the next Delete into a garage change (TankModel.as:803-832), a bug not
## copied (DECISIONS G4).
var _self_destruct_is_garage: bool = false
## A `battle.equipment.apply` is out and neither the change nor a "changed: false" has come back yet (tools).
var _awaiting_equipment_apply: bool = false
## Tanks to re-create with their new equipment, keyed by player id: `{ "due_ms": int, "look": Dictionary }`
## (see [constant EQUIPMENT_REBUILD_DELAY_MS]). While a player is here _sync_remote_tanks() leaves their tank alone, so the
## roster that follows the change cannot rebuild it a second time or before its explosion.
var _equipment_rebuilds: Dictionary = {}


## The overdrive's logo, bottom-left of the HUD (BattleOverdriveLogo, RSC's UltimateIndicator); null for a spectator.
var _overdrive_button: BattleOverdriveLogo
## The last `battle.overdrive.charge` (0..1), kept so the logo's key label can be redrawn when its key is rebound.
var _overdrive_charge: float = 0.0
var _shop_dialog: Window

func _ready() -> void:
	_spectator = AppState.spectating
	_install_overdrive_hud()
	# Multiplayer is continuous: dialogs lock controls, never the simulation.
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = PROCESS_PRIORITY_AFTER_TANK
	# A Control defaults to PHYSICS_INTERPOLATION_MODE_OFF and this screen's root is a Control, so
	# without this the 3D world under it would inherit OFF and be drawn only on the 60 Hz physics
	# ticks while PlayerTank re-aims the camera on every rendered frame. Only the 3D subtree opts
	# back in to the project's physics interpolation (project.godot [physics]); the HUD under %Hud
	# stays a Control tree and stays uninterpolated.
	_world.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
	_world.reset_physics_interpolation()
	if spawn_seed >= 0:
		_rng.seed = spawn_seed
	else:
		_rng.randomize()
	# MapEnvironment mutates the Environment / sky material: never touch the scene's shared copy.
	# The copy never passes SceneTree.node_added, so the player's GRAPHICS choices are put on it
	# here; MapEnvironment.apply() repeats it once the map's own values are in.
	if _environment.environment != null:
		_environment.environment = _environment.environment.duplicate(true) as Environment
		GraphicsSettings.apply_to_environment(_environment.environment, _sun)

	_loading_overlay.visible = true
	_loading_overlay.self_modulate = Color(1.0, 1.0, 1.0, 0.0)
	_loading_label.visible = false
	_loading_bar.visible = false
	_loading_error.visible = false
	_back_button.visible = false
	_loading_bar.value = 0.0
	_tips_loader.show_loader()
	_bonus_label.visible = false
	_player_tank.visible = false
	# The HUD only appears with the tank (BATTLE_HUD_SPEC §2): nothing of it is drawn over the
	# loading overlay, the error state or a dialog.
	_update_hud_visibility()

	# The top bar is the lobby's own scene. Its buttons must not hold keyboard focus in a battle:
	# a focused Button answers the Space that fires, so pressing fire would press "Shop" instead.
	for node: Node in _top_bar.find_children("*", "Button", true, false):
		(node as Button).focus_mode = Control.FOCUS_NONE
	# BATTLES is live in a battle, as the original's panel enables it on startBattle (client-main
	# PanelModel.as:807); it is the battle's way back to the lobby, after the "Leave the battle?"
	# confirmation (_on_top_bar_lobby_pressed, LeaveBattleDialog).
	_top_bar.set_battle_mode(true)
	_top_bar.set_garage_locked(_spectator)
	_top_bar.lobby_pressed.connect(_on_top_bar_lobby_pressed)
	_top_bar.garage_pressed.connect(_on_top_bar_garage_pressed)
	_top_bar.shop_pressed.connect(_on_top_bar_shop_pressed)
	_top_bar.missions_pressed.connect(_on_top_bar_missions_pressed)
	_top_bar.friends_pressed.connect(_on_top_bar_friends_pressed)
	_top_bar.clan_pressed.connect(_on_top_bar_clan_pressed)
	_top_bar.settings_pressed.connect(_on_top_bar_settings_pressed)
	_top_bar.quit_pressed.connect(_on_top_bar_quit_pressed)
	_supply_bar.supply_use_requested.connect(_on_supply_bar_supply_use_requested)
	_supply_bar.supply_became_ready.connect(_on_supply_bar_supply_became_ready)
	_supply_bar.supply_not_ready.connect(_on_supply_bar_supply_not_ready)
	# The tank owns health and the reload cycle (PlayerTank, BATTLE_HUD_SPEC §2/§3) and the fire key
	# with them, so this screen never starts a reload itself — it only draws. Health arrives as a
	# signal; the reload progress is continuous and is read per frame in _process().
	_player_tank.health_changed.connect(_on_player_tank_health_changed)
	_player_tank.authoritative_respawn = not offline_preview
	_player_tank.kill_height_reached.connect(_on_player_tank_kill_height_reached)
	_player_tank.respawned.connect(_end_self_destruct)
	_player_tank.died.connect(_on_player_tank_died)
	_player_tank.activated.connect(_on_player_tank_activated)
	# ChangeTeamAlert (client-main forms/ChangeTeamAlert.as), centred on the screen, hidden with the rest of the HUD.
	_team_alert = BattleTeamAlert.new()
	_team_alert.name = "TeamAlert"
	_hud.add_child(_team_alert)
	# Damage numbers (docs/BATTLE_HUD_SPEC.md §7): over the 3-D scene and under the HUD panels — the node goes right behind the
	# user titles (the reference puts the sprite in the scene's front container). The server's hits and heals reach it
	# through _on_event_bus_weapon_damaged / _on_event_bus_weapon_healed, so an offline preview draws none of its own.
	_damage_indicators = BattleDamageIndicators.new()
	_damage_indicators.name = "DamageIndicators"
	_hud.add_child(_damage_indicators)
	_hud.move_child(_damage_indicators, (_user_titles.get_index() + 1) if _user_titles != null else 0)
	_damage_indicators.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Notifications: the centre lines and the battle log are fed from the synchronized events this screen already
	# receives (roster, kills, objectives) and from battle.notice (docs/BATTLE_HUD_SPEC.md §2 "Battle messages").
	_notifications = BattleNotifications.new()
	_notifications.name = "Notifications"
	add_child(_notifications)
	_notifications.setup(_battle_messages, _action_feed, AppState.own_player_id())
	# Battle chat (docs/CHAT_COMMANDS_SPEC.md §6.1): right above the battle log, so the scoreboard, the results and the
	# suicide indicator draw over it.
	_battle_chat = BattleChat.new()
	_battle_chat.name = "BattleChat"
	_hud.add_child(_battle_chat)
	_hud.move_child(_battle_chat, _action_feed.get_index() + 1)
	_battle_chat.setup(not offline_preview)
	_battle_chat.opened.connect(_on_battle_chat_opened)
	_battle_chat.closed.connect(_on_battle_chat_closed)
	# Mouse control (docs/CONTROLS_SPEC.md §3): on unless the player unticked "Mouse controls" (the shipped default is
	# ON since 0.2.1, the owner's decision of 2026-09-26; the tools run on InputBindings.use_tool_defaults(), where it
	# is off), and a keyboard player's battle is exactly what it was until they click the view.
	_mouse_control = BattleMouseControl.new()
	_mouse_control.name = "MouseControl"
	add_child(_mouse_control)
	_mouse_control.setup(_player_tank, _mouse_input_locked, _mouse_lock_locked, _mouse_allowed)
	_player_tank.mouse_click_claim = _mouse_control.claims_click
	_install_round_hud()
	# The scoreboard is redrawn while it is held open, so a ping or a score that changes meanwhile is
	# visible without releasing Tab. A roster change is one of the two triggers; the other is the
	# overlay's own tick in _process() (SCOREBOARD_REFRESH_SECONDS), which is what carries the local
	# player's heartbeat ping — nothing publishes a roster for that.
	EventBus.battle_upserted.connect(_on_event_bus_battle_upserted)
	EventBus.objectives_updated.connect(_on_objectives_updated)
	# A rebind (this screen's own Settings dialog, the lobby's, a tool) rewrites the hint line and the
	# supply slots' key labels, so the HUD never advertises a key the player no longer has.
	InputBindings.changed.connect(_on_input_bindings_changed)

	# The HUD polls the tank and watches the held Tab every frame, so _process() always runs; the
	# skybox revolution inside it is the part that stays conditional.
	set_process(true)

	_back_button.pressed.connect(_on_back_button_pressed)
	# The top bar's dialogs hold local input; closing one restores it.
	_settings_dialog.visibility_changed.connect(_on_dialog_visibility_changed)
	_placeholder_dialog.visibility_changed.connect(_on_dialog_visibility_changed)
	_leave_dialog.visibility_changed.connect(_on_dialog_visibility_changed)
	_leave_dialog.leave_confirmed.connect(_leave_battle)
	_loader.load_progress.connect(_on_map_loader_load_progress)
	_loader.map_loaded.connect(_on_map_loader_map_loaded)
	_loader.map_load_failed.connect(_on_map_loader_map_load_failed)
	# A GRAPHICS switch flipped while this battle runs: re-apply to this screen's own Environment
	# and sun. Nothing is reloaded — the skybox, the fog values and the map stay exactly as they are.
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)
	if not offline_preview:
		EventBus.battle_left.connect(_on_event_bus_battle_left)
		# The asset caches go before the next screen is built, not after it (research perf.md C7).
		SceneRouter.screen_leaving.connect(_on_scene_router_screen_leaving)
		# Combat is wire traffic and nothing else, so the whole of it sits behind the same gate
		# `battle_left` is behind. An offline preview (tools/battle_check.gd, tools/ui_shot.gd,
		# tools/gfx_bench.gd) has no server to tell it who was hit, no other players to build tanks
		# for, and nothing it may send — so it builds none of this and the screen it renders is the
		# screen it rendered before combat existed.
		#
		# The three server→client arms this screen applies to a tank's HEALTH (00_PORT_SPEC §5.5).
		EventBus.weapon_damaged.connect(_on_event_bus_weapon_damaged)
		EventBus.weapon_critical.connect(_on_event_bus_weapon_critical)
		EventBus.weapon_healed.connect(_on_event_bus_weapon_healed)
		EventBus.weapon_killed.connect(_on_event_bus_weapon_killed)
		EventBus.combat_state_updated.connect(_on_event_bus_combat_state_updated)
		# The server-owned respawn (docs/BATTLE_LIFECYCLE.md "Respawn"): our next spawn point, every tank's spawn and
		# every phantom's activation.
		EventBus.spawn_prepared.connect(_on_event_bus_spawn_prepared)
		EventBus.tank_respawned.connect(_on_event_bus_tank_respawned)
		EventBus.tank_activated.connect(_on_event_bus_tank_activated)
		# And the three that replay another player's shot on that player's [RemoteTank]: the muzzle
		# flash, the report, the shell or the stream, the crater — and, for shaft, the zoom loop. The
		# server sends `battle.shot.fired` to EVERY member of the battle including the shooter, so the
		# handlers skip our own id (the local weapon already played that shot). What the replay may and
		# may not do to a body is [member Weapon.is_local]'s business, not these handlers'.
		EventBus.weapon_shot_fired.connect(_on_event_bus_weapon_shot_fired)
		EventBus.weapon_rocket_fired.connect(_on_event_bus_weapon_shot_fired)  # a striker's rocket: the same handler, with extras
		EventBus.weapon_lock_changed.connect(_on_event_bus_weapon_lock_changed)
		EventBus.weapon_shot_stopped.connect(_on_event_bus_weapon_shot_stopped)
		EventBus.weapon_aim_changed.connect(_on_event_bus_weapon_aim_changed)
		EventBus.temperature_changed.connect(_on_temperature_changed)
		EventBus.overdrive_activated.connect(_on_overdrive_activated)
		EventBus.overdrive_charge.connect(_on_overdrive_charge)
		# A railgun's charge, the press before its shot: the glow, its light and the sample on that tank.
		EventBus.weapon_charge_started.connect(_on_event_bus_weapon_charge_started)
		# The fourth, and not part of the combat protocol at all: another player's pose. It is what
		# moves a remote tank, and it may arrive before that tank exists, so the handler keeps the
		# stream of every such player (_pending_states) until the roster builds one.
		EventBus.tank_state_received.connect(_on_event_bus_tank_state_received)
		# The server's hint that our tank and another have stayed embedded (tank-versus-tank contact, docs/PROTOCOL.md
		# "battle.tank.separate"): to the local tank, which decides whether its own contact pass already has it.
		EventBus.tank_separation_requested.connect(_on_event_bus_tank_separation_requested)
		# The vulcan's burn, drawn on whichever tank the server says is on fire (the local one included:
		# the original waits for the server's `change_temperature_tank` too, TankModel.as:631-640).
		EventBus.weapon_heat_changed.connect(_on_event_bus_weapon_heat_changed)
		# The release edge of the fire action. It is the tank's signal and not the weapon's because
		# [method Weapon.deactivate] is a call: only PlayerTank sees the player let go.
		_player_tank.fire_trigger_changed.connect(_on_player_tank_fire_trigger_changed)
		# Notifications: the server's battle-wide notice lines (gold box, equipment change; docs/PROTOCOL.md).
		EventBus.battle_notice.connect(_on_event_bus_battle_notice)
		# The server's gold boxes (docs/DROP_ZONES_SPEC.md "Gold box"). Each may arrive before the map is up; NetClient
		# has recorded it in AppState, and _install_server_bonus_field() replays what is recorded there.
		EventBus.gold_announced.connect(_on_event_bus_gold_announced)
		EventBus.bonus_spawned.connect(_on_event_bus_bonus_spawned)
		EventBus.bonus_taken.connect(_on_event_bus_bonus_taken)
		EventBus.bonus_removed.connect(_on_event_bus_bonus_removed)
		EventBus.bonus_state.connect(_on_event_bus_bonus_state)
		EventBus.bonus_refused.connect(_on_event_bus_bonus_refused)
		# Supplies, effects and mines (docs/SUPPLIES_SPEC.md §4.2): the answer to our use, every tank's effects, and the
		# mines. Each may arrive before the map is up; NetClient has recorded the effects and mines in AppState, and
		# _install_mine_field() / _replay_recorded_effects() replay them.
		EventBus.supply_used.connect(_on_event_bus_supply_used)
		EventBus.supply_refused.connect(_on_event_bus_supply_refused)
		EventBus.effect_started.connect(_on_event_bus_effect_started)
		EventBus.effect_ended.connect(_on_event_bus_effect_ended)
		EventBus.effect_expired.connect(_on_event_bus_effect_expired)
		EventBus.effect_state.connect(_on_event_bus_effect_state)
		EventBus.mine_placed.connect(_on_event_bus_mine_placed)
		EventBus.mine_armed.connect(_on_event_bus_mine_armed)
		EventBus.mine_exploded.connect(_on_event_bus_mine_exploded)
		EventBus.mines_removed.connect(_on_event_bus_mines_removed)
		EventBus.mine_state.connect(_on_event_bus_mine_state)
		EventBus.mine_refused.connect(_on_event_bus_mine_refused)
		# Objectives + round end (docs/OBJECTIVE_MODES.md "Rounds"): the round clock / fund / scores of every mode, and the
		# results table. Both may arrive before the map is up; AppState keeps them and _install_objectives() replays them.
		EventBus.round_state_updated.connect(_on_event_bus_round_state_updated)
		EventBus.battle_finished.connect(_on_event_bus_battle_finished)
		# Garage in battle (docs/BATTLE_LIFECYCLE.md "Garage in battle"): the answer to our close, and anybody's change.
		EventBus.garage_close_answered.connect(_on_event_bus_garage_close_answered)
		EventBus.equipment_changed.connect(_on_event_bus_equipment_changed)

	_refresh_texts()
	_start()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_texts()
	# A held Tab whose release this window will never see (alt-tab, a click outside, the OS taking
	# focus) must not leave the scoreboard standing. _process() re-checks the key as well, so the
	# overlay closes even on a platform that sends neither notification.
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if is_node_ready() and not _scoreboard_pinned:
			_set_scoreboard_visible(false)
	# The window's close is a quit like the top bar's QUIT: main.gd quits on it, so from here on this screen is quitting
	# too. main.gd sits above this screen and is notified first: its disconnect_realtime() has already fired battle_left
	# by now (see _on_event_bus_battle_left), so this covers what the rest of the frame does, not that signal.
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		_is_quitting = true


func _process(delta: float) -> void:
	if not offline_preview and not _spectator and Input.is_action_pressed(InputBindings.ACTION_FIRE):
		var now: int = Time.get_ticks_msec()
		if now - _last_activity_sent_ms >= 1000:
			_last_activity_sent_ms = now
			NetClient.send_message("battle.activity", {})
	# Only the three space maps of MAP_LOADER §1 ask for a revolving skybox; every other map leaves
	# the speed at 0 and this line does nothing.
	if not is_zero_approx(_skybox_revolution_speed):
		MapEnvironment.advance_skybox_revolution(_environment.environment, _skybox_revolution_speed, delta)
	if _bonus_notice_left > 0.0:
		_advance_bonus_notice(delta)
	# Tank parts a worker has finished decoding get their meshes and textures here, in the first frame after, so the
	# build that needs them finds them cached (perf pass, research perf.md C1; _prepare_look).
	if TankParts.has_pending_preparation():
		TankParts.collect_prepared()
	if WeaponAssets.has_pending_prefetch():
		WeaponAssets.collect_prefetched()
	# A joiner's tank, once those parts are in (_deferred_builds).
	if not _deferred_builds.is_empty():
		_advance_deferred_builds()
	_update_supply_lock()
	# The corpses of players who left mid-death, and the looks that wait for a death to end.
	if not _leaving_tanks.is_empty() or not _looks_after_death.is_empty():
		_advance_dying_tanks()
	if not is_spawned:
		return
	# Supplies port: the offline preview's own effect clocks (online the server's `battle.effect.ended` ends them), and
	# the other tanks' user titles (docs/SUPPLIES_SPEC.md §4.2, §5.3).
	if not _offline_effects.is_empty():
		_advance_offline_effects()
	_update_user_titles()
	_advance_self_destruct()
	# Garage in battle: the tanks of an equipment change are re-created 500 ms after it (whatever the HUD shows).
	if not _equipment_rebuilds.is_empty():
		_advance_equipment_rebuilds()
	# Garage in battle: a close pressed while a garage request was in flight.
	if _garage_close_queued:
		_advance_queued_garage_close()
	if _scoreboard.visible and not _scoreboard_pinned and not InputBindings.is_action_held(InputBindings.ACTION_SCOREBOARD):
		# The belt-and-braces of "hold Tab": whatever swallowed the key-up, the overlay follows the
		# scoreboard binding's own device state and can never stay open.
		_set_scoreboard_visible(false)
	if _scoreboard.visible:
		# The overlay's own clock, because the only roster event (battle.upserted) fires when the
		# roster changes, not while it is being watched: see SCOREBOARD_REFRESH_SECONDS.
		_scoreboard_refresh_left -= delta
		if _scoreboard_refresh_left <= 0.0:
			_scoreboard_refresh_left = SCOREBOARD_REFRESH_SECONDS
			_refresh_scoreboard()
	# Shaft's zoom edge, on the frame clock because the weapon publishes the mode as a state. Outside
	# the `_hud.visible` branch below: the message is wire traffic, and a player who opened a dialog
	# with the scope up still left it (BATTLE_HUD_SPEC §2 hides the HUD for that).
	_poll_shaft_aim()
	if _hud.visible:
		_health_bars.set_reload(_player_tank.get_reload_progress())
		_update_overhead_bars()


func _update_overhead_bars() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null or not _player_tank.is_alive():
		_health_bars.hide()
		return
	# Not through Shaft's sniper camera (owner report of 2026-10-15: "in the scope there is a black texture - the
	# player's reload / hp bar"): the bars are 2-D controls projected from the title anchor through whatever camera is
	# current, and the scope camera sits in the barrel, so they land inside the ring as a black rectangle - 81 of 225
	# frames of the picture in tools/scope_bars_check. The reference draws no title of its own from the scope.
	# The tank's own weapon, not [member _shaft_weapon]: that one is only wired online ([method _connect_local_weapon]).
	var scope_camera: Camera3D = null
	var shaft: ShaftWeapon = _player_tank.get_weapon() as ShaftWeapon
	if shaft != null and is_instance_valid(shaft):
		scope_camera = shaft.aim_camera()
	if scope_camera != null and is_instance_valid(scope_camera) and scope_camera == camera:
		_health_bars.hide()
		return
	# The bars hang over the WEAPON's centre, the turret mount - not over the hull's middle (owner request of 2026-10-15;
	# docs/BATTLE_HUD_SPEC.md §6.2 "Anchor"): the reference's local UserTitle hangs from the turret mesh origin
	# (Tank.as:74, :1091-1096). Their height is the 0.5 m over the hull top they have always had. The anchor is the
	# INTERPOLATED pose, not global_position: this runs on rendered frames, and the 60 Hz physics position would make the
	# bars judder against a tank the renderer is interpolating.
	var title_position: Vector3 = _player_tank.get_title_anchor()
	_health_bars.visible = not camera.is_position_behind(title_position)
	if _health_bars.visible:
		# Whole pixels: the bars are the original's pixel bitmaps drawn at integer rects
		# (health_bars.gd), so their origin is kept on the pixel grid as well.
		_health_bars.position = (camera.unproject_position(title_position) - Vector2(52, 15)).round()


# The respawn countdown and "Spawn protection" line that stood here (LifeStatusLabel) are gone: the reference shows
# neither (decision R4; docs/BATTLE_LIFECYCLE.md "Respawn"). Being dead is the explosion and the fly camera; being a
# phantom is the half-transparent tank.


func _exit_tree() -> void:
	# A map left while it is still being built (detached, dropped coroutine) is freed by
	# MapLoader itself on NOTIFICATION_PREDELETE. The prop libraries of this battle's map are
	# not needed in the lobby: release them — here only when no screen change did it first
	# (_on_scene_router_screen_leaving), i.e. for a battle screen freed without the router.
	if not offline_preview:
		_release_asset_caches()
		# The battle's weapon effects — craters, shells, lights and voices — end with it (perf pass, research perf.md
		# C2): their WeaponField hangs under the scene root and would carry them into the lobby and the next battle.
		WeaponField.clear_for_node(self)
		# The snow battles' track marks hang under the scene root as well: they end with the battle, not in the next screen.
		TrackMarks.clear_for_node(self)
		# Weapon art prefetched for this battle's tanks and never asked for (C1): the caches themselves outlive battles.
		WeaponAssets.drop_prefetched()
	# The garage scene's threaded request is claimed even when no garage was opened, so the loader lets it go. What kept
	# it from finishing is fixed where it is requested (_compile_scene_scripts); the claim still waits
	# GARAGE_TEARDOWN_POLL_MS at most and otherwise leaves a load in progress to the loader, so a teardown can never block
	# for good on another thread (fix of 2026-10-17, OPTIMIZATION_RESULTS.md §2.5: a bare load_threaded_get() here froze
	# headless end-to-end clients).
	if _garage_scene_requested:
		_garage_scene_requested = false
		if _garage_load_settled(GARAGE_TEARDOWN_POLL_MS):
			var _claimed: Resource = ResourceLoader.load_threaded_get(GARAGE_SCENE_PATH)
	_garage_scene = null


## True once the in-battle garage scene's threaded request is no longer in progress, polling its status for at most
## [param budget_ms] (the loader may need these main-thread polls to finish); false when it is still loading after that.
func _garage_load_settled(budget_ms: int) -> bool:
	var started: int = Time.get_ticks_msec()
	while ResourceLoader.load_threaded_get_status(GARAGE_SCENE_PATH) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		if Time.get_ticks_msec() - started >= budget_ms:
			return false
		OS.delay_msec(5)
	return true


## SceneRouter is about to build the next screen (perf pass, research perf.md C7): the asset caches are released now,
## before that screen's _ready, and not in _exit_tree, which runs at the end of the frame, after it — so whatever the next
## screen fills stays filled.
func _on_scene_router_screen_leaving(_screen: int) -> void:
	_release_asset_caches()


## The prop libraries, skies, tank parts, bonus art and hangar (MapLoader.clear_asset_cache), once per battle screen.
func _release_asset_caches() -> void:
	if _asset_caches_released:
		return
	_asset_caches_released = true
	MapLoader.clear_asset_cache()


## The scoreboard binding is taken in _input(), before the GUI gets it: its default is Tab, and
## Godot's own ui_focus_next is bound to Tab too, so it would move the keyboard focus around the top
## bar instead of opening the scoreboard. Both edges are taken, so the key-up that closes the overlay
## is never lost either. Driving is untouched: PlayerTank reads its own actions (BATTLE_SPEC §4.3).
##
## The binding is claimed **only in the states where the overlay answers it**. Over the loading or
## error overlay, behind a top-bar dialog and while the scoreboard is pinned for a render, the lines
## below already know nothing will happen — and eating the key there would leave those controls with
## no keyboard navigation at all: the Settings dialog's controls could only be cycled with the arrow
## keys (`ui_up` / `ui_down` are separate actions), and the error state's single BACK button not at
## all.
var _last_activity_sent_ms: int = -1000

func _input(event: InputEvent) -> void:
	if event.is_action_pressed(InputBindings.ACTION_OVERDRIVE) and not event.is_echo() and not _dialog_open and not _chat_open:
		_activate_overdrive()
	if not offline_preview and not AppState.spectating and (event is InputEventKey or event is InputEventMouseButton or event is InputEventMouseMotion):
		var now: int = Time.get_ticks_msec()
		if now - _last_activity_sent_ms >= 1000 and not event.is_echo():
			_last_activity_sent_ms = now
			NetClient.send_message("battle.activity", {})
	if not (event is InputEventKey or event is InputEventMouseButton):
		return
	if not InputMap.event_is_action(event, InputBindings.ACTION_SCOREBOARD):
		return
	# Objectives port: the results table owns the screen in the finish window — Tab does nothing then
	# (StatisticsModel.onKeyDown / onKeyUp check battleFinished, :540-553).
	# An open battle chat takes Tab as its TEAM / ALL toggle (docs/CHAT_COMMANDS_SPEC.md §6.5), so it goes to the GUI.
	if not (is_spawned and not _dialog_open and _hud.visible and not _scoreboard_pinned and not _round_intermission
			and not _chat_open):
		return
	get_viewport().set_input_as_handled()
	if event.is_echo():
		return
	_set_scoreboard_visible(event.is_pressed())


func _unhandled_input(event: InputEvent) -> void:
	if not is_spawned:
		# The error state's BACK answers the UI cancel key (Esc) as well as its own click. In a
		# running battle Esc does nothing — the OWNER'S DECISION of 2026-09-23, not a port: the
		# original has no pause menu, but its Esc opens the same "Leave the battle?" YES / NO as
		# BATTLES (PanelModel.as:420-422 → showQuitDialog → showBattleSelect, :1653, :1527).
		# The one exception is a captured mouse (docs/CONTROLS_SPEC.md §3): BattleMouseControl takes that Esc
		# before it gets here and frees the mouse, the original's fullscreen exit.
		if _back_button.visible and event.is_action_pressed(&"ui_cancel"):
			get_viewport().set_input_as_handled()
			_leave_battle()
		return
	if _dialog_open:
		return
	# Battle chat (docs/CHAT_COMMANDS_SPEC.md §6.5-§6.6): while it is open nothing below acts, not even for a focused but
	# not editing input whose keys would fall through to the supply slots. Enter opens it (the original's KEY_UP of
	# Enter on the stage, BattleChatModel.as:104-114; here the press, A21) on the own team's channel colours in a team
	# battle, and before the finish-window return: it opens while dead and in that window, as the original's CHAT lock
	# is only the MODAL_DIALOG bit (BattleInputServiceImpl.as:365-368, A29).
	if _chat_open:
		return
	if event.is_action_pressed(InputBindings.ACTION_BATTLE_CHAT):
		get_viewport().set_input_as_handled()
		_battle_chat.open_chat(_team if _mode != MODE_DM and _team in [TEAM_RED, TEAM_BLUE] else "none")
		return
	# A spectator has no garage, no flag, no self-destruct and no supplies (its 0-9 are the camera's bookmarks): the chat above
	# is the one thing of this list it shares with a player.
	if _spectator:
		return
	# Garage in battle: the rebindable "Open garage" action (no default key, DECISIONS G2) — the reference's G,
	# `keyCode == 71 && !isGarageSelect && isInBattle` (client-main PanelModel.as:424-429). A running round end does
	# not stop it: the server takes a change made then off the field for the restart.
	if event.is_action_pressed(InputBindings.ACTION_OPEN_GARAGE):
		get_viewport().set_input_as_handled()
		_open_garage_overlay()
		return
	# The five supply slots, in slot order: one action per slot, so a player who moved "supply 3"
	# onto another key still uses the third slot with it.
	if event.is_action_pressed(InputBindings.ACTION_DROP_FLAG):
		get_viewport().set_input_as_handled()
		_drop_flag()
		return
	if _round_intermission:
		return
	if event.is_action_pressed(InputBindings.ACTION_SELF_DESTRUCT):
		get_viewport().set_input_as_handled()
		_start_self_destruct()
		return
	for slot: int in range(InputBindings.SUPPLY_ACTIONS.size()):
		if event.is_action_pressed(InputBindings.SUPPLY_ACTIONS[slot]):
			get_viewport().set_input_as_handled()
			_supply_bar.use_slot(slot)
			return


# --- Public API (tools) ---------------------------------------------------------------------------


func get_player_tank() -> PlayerTank:
	return _player_tank


## True for an admin's spectator screen (see [member _spectator]); a player's is false.
func is_spectator() -> bool:
	return _spectator


## The spectator's camera, once the map is up; null on a player's screen.
func get_spectator_camera() -> SpectatorCamera:
	return _spectator_camera


func get_map_loader() -> MapLoader:
	return _loader


## Notifications (docs/BATTLE_HUD_SPEC.md §2 "Battle messages"): the centre lines, the battle log and their feeder.
func get_battle_messages() -> BattleMessages:
	return _battle_messages


func get_action_feed() -> BattleActionFeed:
	return _action_feed


func get_notifications() -> BattleNotifications:
	return _notifications


## The battle's mouse control (docs/CONTROLS_SPEC.md §3), for the tools.
func get_mouse_control() -> BattleMouseControl:
	return _mouse_control


## The battle chat (docs/CHAT_COMMANDS_SPEC.md §6).
func get_battle_chat() -> BattleChat:
	return _battle_chat


## Objectives port (docs/OBJECTIVE_MODES.md): the world's flags / points (null outside CTF / CP until the map is up), the
## bottom-right cluster, the CP screen markers and the results table.
func get_objective_field() -> ObjectiveField:
	return _objective_field


func get_field_score() -> BattleFieldScore:
	return %FieldScore


func get_field_limits() -> BattleFieldLimits:
	return _field_limits


## The FPS / Ping frame (BATTLE_HUD_SPEC §2 "Bottom right"), for the tools.
func get_field_net_stats() -> BattleFieldNetStats:
	return _field_net_stats


func get_key_points_panel() -> BattleKeyPointsPanel:
	return _key_points_panel


func get_key_point_markers() -> BattleKeyPointMarkers:
	return _key_point_markers


func get_battle_results() -> BattleResults:
	return _battle_results


func is_round_finished() -> bool:
	return _round_intermission


func get_health_bars() -> BattleHealthBars:
	return _health_bars


func get_supply_bar() -> BattleSupplyBar:
	return _supply_bar


## This battle's drop zones (DROP_ZONES_SPEC §2), or null before the map is up.
func get_bonus_field() -> BonusField:
	return _bonus_field


## The server's gold boxes of this battle (docs/DROP_ZONES_SPEC.md "Gold box"), or null offline / before the map is up.
func get_server_bonus_field() -> ServerBonusField:
	return _server_bonus_field


## The pool of real lights the bonus crates of this battle share, or null before the map is up.
func get_bonus_light_pool() -> BonusLightPool:
	return _bonus_light_pool


## Supplies port (docs/SUPPLIES_SPEC.md §6.4): the mines of this battle (null offline / before the map is up) and the
## other tanks' user titles (null in a scene without `%UserTitles`).
func get_mine_field() -> MineField:
	return _mine_field


func get_user_titles() -> BattleUserTitles:
	return _user_titles


## The floating damage numbers (docs/BATTLE_HUD_SPEC.md §7); tools read and drive them.
func get_damage_indicators() -> BattleDamageIndicators:
	return _damage_indicators


## The last `battle.supply.use` seq given out, and the uses still waiting for their pose (tools).
func get_supply_seq() -> int:
	return _supply_seq


func pending_supply_uses() -> Array[Dictionary]:
	return _pending_supply_uses


## Crystals this battle's gold boxes have paid out so far. Battle-local (see BONUS_GOLD_REWARD):
## nothing of it reaches the account.
func get_bonus_crystals() -> int:
	return _bonus_crystals


## Holds the scoreboard open (or closes it) without a Tab key, for tools/ui_shot.gd: a render has no
## keyboard, and the held-key watchdog in _process() would close the overlay again on the next frame.
## A pinned overlay ignores Tab and the focus-loss notification until it is unpinned.
func pin_scoreboard(pinned: bool) -> void:
	_scoreboard_pinned = pinned
	_set_scoreboard_visible(pinned)


## BATTLE_SPEC §4.4: DM → markers with mode DM; CP → mode CP of the player's team; TDM / CTF (and
## anything else) → team markers without a mode. Fallbacks: any marker of the player's team, any
## marker, the map origin raised FALLBACK_SPAWN_HEIGHT. Random pick with the screen's seeded RNG.
func choose_spawn_transform() -> Transform3D:
	var candidates: Array[Node3D] = _spawn_candidates(_team)
	if candidates.is_empty():
		return Transform3D(Basis.IDENTITY, Vector3.UP * FALLBACK_SPAWN_HEIGHT)
	return candidates[_rng.randi_range(0, candidates.size() - 1)].global_transform


## The markers [param team] may spawn on, in the order the map published them — the rule of
## [method choose_spawn_transform] with the team as a parameter. Only the local spawn uses it now: a
## remote tank is no longer placed on a marker of its own side (its owner announces where it spawned,
## docs/BATTLE_SPEC.md §4.7). It draws nothing from [member _rng]: a battle with other players in it
## must put the local tank on exactly the marker a battle without them would, which is what keeps
## tools/battle_check.gd's `--spawn-seed` run reproducible.
func _spawn_candidates(team: String) -> Array[Node3D]:
	var team_upper: String = team.to_upper()
	var markers: Array[Node3D] = _spawn_markers()
	var candidates: Array[Node3D] = []
	for marker: Node3D in markers:
		var marker_mode: String = str(marker.get_meta(MARKER_META_MODE, ""))
		var marker_team: String = str(marker.get_meta(MARKER_META_TEAM, ""))
		var matches: bool = false
		match _mode:
			MODE_DM:
				matches = marker_mode == MODE_DM
			MODE_CP:
				matches = marker_mode == MODE_CP and marker_team == team_upper
			_:
				matches = marker_mode.is_empty() and marker_team == team_upper
		if matches:
			candidates.append(marker)
	if candidates.is_empty() and not team_upper.is_empty():
		for marker: Node3D in markers:
			if str(marker.get_meta(MARKER_META_TEAM, "")) == team_upper:
				candidates.append(marker)
	if candidates.is_empty():
		candidates = markers
	return candidates


# --- Loading ----------------------------------------------------------------------------------


func _start() -> void:
	_team = AppState.current_team.strip_edges().to_lower()
	_battle = AppState.find_battle(AppState.current_battle_id)
	if _battle.is_empty():
		_show_error("BATTLE_NOT_FOUND", "")
		return
	_apply_battle_supply_rule()
	# The create form's Overdrive (Features group, owner request of 2026-10-10): off, the battle has no overdrive logo.
	if _overdrive_button != null:
		_overdrive_button.visible = _battle_allows_overdrive()
	_mode = _read_string(_battle, "mode").strip_edges().to_upper()
	# Notifications: the roster this screen opens with is the join/leave baseline and says nothing — the reference
	# initialises the tanks already in the battle before the joiner's own (BattlefieldModel.java:453 sendAllTanks), while
	# localTankInited is still false, so none of them is announced (BattleController.as:1855-1861, TankModel.as:557-560).
	_notifications.sync_roster(_battle)
	_refresh_roster_titles()
	var map_id: String = _read_string(_battle, "mapId")
	_map = AppState.find_map(map_id)
	if _map.is_empty() and not offline_preview:
		var result: Dictionary = await NetClient.fetch_maps()
		if not is_instance_valid(self) or not is_inside_tree():
			return
		var data: Variant = result.get("data")
		if bool(result.get("ok", false)) and data is Array:
			AppState.set_map_catalog(data as Array)
		_map = AppState.find_map(map_id)
	if not offline_preview and AppState.garage_catalog.is_empty():
		# The catalog is what every tank on the map is dressed from — the paint colours and the hull and
		# turret stats of the OTHER players' loadouts come out of it, not just this player's own — so it
		# is fetched whether or not this player's garage is cached. It is public data, and a player who
		# never opened the garage has neither.
		await _fetch_garage_catalog()
		if not is_instance_valid(self) or not is_inside_tree():
			return
	if not offline_preview and AppState.garage.is_empty():
		# The loadout comes from the garage; a player who never opened it has no state cached yet.
		await _fetch_garage_state()
		if not is_instance_valid(self) or not is_inside_tree():
			return
	_refresh_texts()
	var map_file: String = _read_string(_map, "mapFile")
	if _map.is_empty() or map_file.is_empty():
		_show_error("BATTLE_MAP_NOT_FOUND", "")
		return

	# THE GAME READS MAPS FROM ONE FOLDER AND NOWHERE ELSE: the data_folder below, `server/maps` of this repository, a map
	# being one XML file. A catalog entry whose mapFile is not in it fails the load with BATTLE_MAP_NOT_FOUND. tara_folder
	# holds the prop libraries, which an XML names by library.
	_loader.load_on_ready = false
	_loader.create_debug_markers = false
	_loader.data_folder = _read_setting(SETTING_DATA_FOLDER, DEFAULT_DATA_FOLDER)
	_loader.map_file = map_file
	_loader.tara_library_folder = _read_setting(SETTING_TARA_FOLDER, DEFAULT_TARA_FOLDER)
	# Before the load, not after: VegetationModels picks the tree's season from it as each prop is
	# built, and a theme set later would reach none of them.
	_loader.battle_theme = battle_theme()
	# perf pass (research perf.md C1): the tank parts of every loadout on the roster, ours included, are decoded on
	# worker threads while the map loads, so the tank builds after the load find them ready (TankModel.prepare).
	if not offline_preview:
		_prepare_roster_looks()
		# The same for the weapon effects (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3 "Warm-up"): isida's pack loads on the
		# resource loader's thread meanwhile, and the warm-up itself is drawn behind the overlay once the map is up.
		WeaponWarmup.prepare(_warm_turret_ids())
		# The same for the death effect's images, taken behind the overlay once the map is up (research perf.md C5).
		PlayerTank.DeathEffect.prefetch()
		# And the in-battle garage's scene, on a loader thread (see _garage_scene), once its scripts are compiled here.
		var _compiled: int = _compile_scene_scripts(GARAGE_SCENE_PATH)
		_garage_scene_requested = ResourceLoader.load_threaded_request(GARAGE_SCENE_PATH) == OK
	# The weapons' field is made now, a whole map load before the warm-up needs it: WeaponField.for_node() puts a field it makes
	# into the tree deferred, and WeaponWarmup.warm() does nothing for one that is not in the tree yet — which is every first
	# battle of a session, because the first Weapon would otherwise make it in the very call chain that warms.
	var _weapon_field: WeaponField = WeaponField.for_node(self)
	_loader.load_map_async()


## Fills AppState.garage_catalog through NetClient (the same call garage.gd makes). A failure is
## ignored: every look then falls back to the default tank and default stats.
func _fetch_garage_catalog() -> void:
	var catalog_result: Dictionary = await NetClient.fetch_garage_catalog()
	if not is_instance_valid(self) or not is_inside_tree():
		return
	var catalog_value: Variant = catalog_result.get("data")
	if bool(catalog_result.get("ok", false)) and catalog_value is Dictionary:
		var catalog: Dictionary = catalog_value
		var items_value: Variant = catalog.get("items")
		if items_value is Array:
			AppState.set_garage_catalog(items_value as Array, _read_string(catalog, "serverTimeUtc"))
		# The in-battle garage lists the product kits too (docs/KITS_SPEC.md).
		var kits_value: Variant = catalog.get("kits")
		if kits_value is Array:
			AppState.set_garage_kits(kits_value as Array)


## Fills AppState.garage through NetClient (the same call garage.gd makes). Failures are ignored:
## _equipped_loadout() then falls back to the default tank.
func _fetch_garage_state() -> void:
	var garage_result: Dictionary = await NetClient.fetch_garage()
	if not is_instance_valid(self) or not is_inside_tree():
		return
	var garage_value: Variant = garage_result.get("data")
	if bool(garage_result.get("ok", false)) and garage_value is Dictionary:
		AppState.set_garage(garage_value as Dictionary)


func _on_map_loader_load_progress(ratio: float, _stage: String) -> void:
	_loading_bar.value = clampf(ratio * 100.0, 0.0, 100.0)


func _on_map_loader_map_loaded(_map_root: Node3D) -> void:
	var map_data: MapData = _loader.map_data
	if map_data != null:
		MapEnvironment.apply(_environment.environment, _sun, map_data.visual, map_data.map_theme,
			battle_theme(), battle_night())
		# Whether the map is snow (winter, or <map-settings surface="snow">) and its day / night look: set BEFORE the dust
		# below, which reads it for its snow look (SnowSurface, snow surface design notes).
		SnowSurface.configure_for(self, map_data, battle_night())
		# The map's track dust (RSC BattleController.as:1999 → Dust.init: dustAlpha, dustDensity, the distances, dustSize).
		TankDust.configure_for(self, map_data.visual)
		# The map's sky. WINTER NIGHT gets its panorama picture and EVERY OTHER MAP, a space map too, the legacy cube
		# skybox its theme names (MapThemeDefaults.SKYBOXES).
		MapEnvironment.apply_skybox(_environment.environment, map_data.skybox,
			_loader.data_folder, map_data.map_theme, battle_theme(), battle_night())
		# Space maps drop the cube-face background for the owner's aurora canvas (SpaceSky); the cube
		# sky apply_skybox() just built stays on the Environment as the ambient / reflection source.
		_install_space_sky(map_data.map_theme)
		# …and a map with the dynamic sky gets its clock and lights, which move the sun and the moon
		# across it and the map's own sun, ambient and fog with them.
		_install_dynamic_sky(map_data.map_theme)
		# Last, because StormWeather captures the sun and environment levels everything above has
		# just settled on, and every lightning flash is applied on top of those and restored to them.
		_apply_storm_weather()
		# Same reasoning, for the same reason: WinterBlizzard captures the fog THEME_TABLE + the
		# night preset just settled on, and its whiteout is applied on top of and restored to that.
		_apply_winter_blizzard(map_data)
		# The third weather system, and the only one that touches neither the sun nor the fog: it
		# just puts leaves in the air, so its order among these does not matter. It is the one that
		# needs the map itself, because its fall is sized to the map's own bounds.
		_apply_autumn_leaves(map_data)
		# The map's own atmosphere, last of the weather: it joins the snow WinterBlizzard has just been set up with to
		# the shared wind and, for a map that asks for snow, switches it on whatever the battle's theme is.
		_apply_halloween_atmosphere(map_data)
		# What the map SOUNDS like, under the same two inputs the look was built from (plus the map itself: a Halloween
		# map plays the Halloween bed whatever its theme).
		_apply_map_ambience(map_data)
		# The bonuses' seasonal skin, before any crate is built or warmed (the Halloween maps drop a pumpkin).
		_apply_bonus_skin(map_data)
		# madness, madness_old and silence_moon turn their star field; every other map asks for 0,
		# and _process() then skips that one line. _process() itself stays on for every map: the HUD
		# polls the reload bar and the held Tab on it.
		_skybox_revolution_speed = MapEnvironment.skybox_revolution_speed(map_data.visual)

	var spawn: Transform3D = choose_spawn_transform()
	# Garage in battle: our roster row's loadout first — what the server fights us with (_local_loadout).
	var loadout: Dictionary = _local_loadout()
	# Kept for the wire: every combat message names the turret and its modification, and the server
	# checks the pair against the loadout it has on record (00_PORT_SPEC §5.3).
	_local_turret_id = String(loadout["turret_id"])
	_local_turret_modification = int(loadout["turret_modification"])
	_player_tank.set_meta(&"shot_effect_id", loadout.get("shot_effect", ""))
	_player_tank.setup(String(loadout["hull_id"]), String(loadout["turret_id"]), loadout["paint"],
		loadout["hull_stats"], loadout["turret_stats"],
		int(loadout["hull_modification"]), int(loadout["turret_modification"]), String(loadout["paint_id"]),
		String(loadout["hull_skin"]), String(loadout["turret_skin"]))
	_local_signature = _look_signature(loadout)
	# visual.gravity is a Tanki acceleration in the same centimetre units, so the map's 1000 becomes
	# 10 m/s² and madness_old's 200 becomes 2 (PHYSICS_SPEC §1). Set before spawn_at(), because the
	# tank starts integrating with it on the first step after the spawn.
	var map_gravity: float = PlayerTank.DEFAULT_GRAVITY
	if map_data != null and is_finite(map_data.gravity):
		map_gravity = map_data.gravity * _loader.units_to_meters
	_player_tank.set_gravity_strength(map_gravity)
	# The ground's drive: snow handling on a snow map, `{}` (RSC's plain drive) everywhere else. This client is the only
	# place the player's own tank is simulated, so it is the only place that needs it (RemoteTank replays the stream).
	_player_tank.set_surface_profile(SnowSurface.physics_profile_for(map_data))
	_player_tank.set_map_kill_zones(map_data.kill_boxes if map_data != null else [], _loader.units_to_meters)
	var kill_height: float = spawn.origin.y - FALLBACK_KILL_DEPTH
	if map_data != null and is_finite(map_data.lower_death_zone):
		# lowerDeathZone is a Tanki height (Z, centimetres) = Godot Y; never above the spawn itself.
		kill_height = minf(map_data.lower_death_zone * _loader.units_to_meters, spawn.origin.y)
	if _spectator:
		# A spectator's tank is never spawned: it stays off the field and out of sight for the whole stay, and an off-field tank
		# is exactly what keeps this screen from publishing a pose, drawing bars, taking crates or touching mines for it.
		_player_tank.set_kill_height(kill_height)
		_player_tank.remove_from_field()
	elif offline_preview:
		_player_tank.spawn_at(spawn, kill_height)
	else:
		# Respawn port (docs/BATTLE_LIFECYCLE.md "Respawn"): online the tank is off the field until the server's first
		# `battle.respawned` — the reference creates it invisible and places it on its first `spawn`
		# (TankModel.setSpawningState :1440-1451, spawn :731-801). The camera holds a view until `battle.spawn.prepare`
		# flies it. ASSUMPTION: that view is the follow view of a tank at the world origin — the reference flies from
		# wherever its engine camera is at battle start (FlyCameraController.init reads camera.position, :33), which is
		# its initial transform at the origin. It is only the view of the frames until the first prepare: the loading
		# overlay below waits for that prepare and puts the camera on the server's spawn before the player sees anything
		# (_take_first_spawn_view, owner request of 2026-10-15).
		_player_tank.set_kill_height(kill_height)
		_player_tank.remove_from_field()
		_player_tank.hold_camera_at(_player_tank.follow_view_for(Transform3D.IDENTITY))
	_player_tank.controls_enabled = _controls_allowed() and not _spectator
	# The weapon exists only after setup() built it, so this is the first moment its three signals
	# can be connected. A no-op in an offline preview. A spectator never fires.
	if not _spectator:
		_connect_local_weapon()
	# The other players. After the local tank, because their gravity is copied from it; before the
	# overlay drops, so every tank whose state has already arrived is standing where its owner put it
	# on the first frame the player sees, rather than appearing a moment later. A tank nobody has
	# heard from yet is not drawn at all: it has no place until its first state says where it is.
	# From here on every roster change builds and frees tanks — including one that arrives during the
	# frame awaited below, before is_spawned is set.
	_remote_tanks_live = true
	_sync_remote_tanks()
	# The spectator's camera, once the tanks it can follow exist: the viewport's current camera from here on.
	if _spectator:
		_install_spectator_camera(map_data)
	# The death effect's art into the caches while the overlay is still up, so the first kill of the session does not
	# decode it (perf pass, research perf.md C5; prefetched as the load started).
	if not offline_preview:
		PlayerTank.DeathEffect.warm()
	# After the tank, because a zone's ground ray and the tank's own spawn both read the map's
	# collision — and because a zone that dropped a crate before the player existed would have it
	# half-way down by the time the loading overlay disappears.
	_install_bonus_light_pool()
	_install_bonus_field()
	_install_server_bonus_field()
	_install_objectives()
	# Supplies port (docs/SUPPLIES_SPEC.md §4.2): the mines and every effect recorded while the map loaded, after the
	# server's crates (the join order, §2.5) and the objectives (the mine slot's base lock reads the flag bases).
	_install_mine_field()
	_replay_recorded_effects()

	# One drawn frame with the map's own sky assigned, the camera live and the loading overlay still
	# up. A sky shader is not compiled by the driver until the Sky is first rendered, and the
	# atmosphere program (GRAPHICS_SPEC §1) is the heaviest thing this project draws — 24 view
	# samples, each running 8 sun samples, and a second loop of the same shape for the ground branch —
	# so on a cold shader cache (a fresh install, a driver update, an export that ships none) that
	# compile lands on the first frame after the overlay disappears, which is the first frame the
	# player is supposed to be driving on. Here it lands behind the overlay instead, which is what the
	# overlay is for.
	# Nothing before this line is visible yet, so a caller that gives up during the wait loses nothing.
	# process_frame and not RenderingServer.frame_post_draw: the wait is between two idle frames, so a
	# frame has been drawn by the time it returns, and it also returns under --headless, where nothing
	# is drawn and frame_post_draw never fires at all. A loading overlay that never goes away is a far
	# worse failure than a sky shader compiled one frame late.
	if _spectator_camera != null:
		_spectator_camera.make_current()
	else:
		_player_tank.make_camera_current()
	# One tiny instance of every weapon effect of every turret (_warm_turret_ids()), drawn on that same hidden frame, so the
	# first shot of each effect family is not the frame that compiles its pipelines (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3
	# "Warm-up").
	# A no-op under --headless and with the project setting game/weapons/warmup off.
	WeaponWarmup.warm(WeaponField.for_node(self), get_viewport().get_camera_3d(), _warm_turret_ids())
	# The HUD and our own tank on that frame too: both are first shown when the loading window goes, so with a cold cache
	# their programs compiled on the first frames of play (3 canvas programs and a 3D one under OpenGL, 6 canvas and 4
	# surface pipelines on Vulkan; Phase 2 stage 2B). The loading window (LoaderWindow, a full-screen opaque picture drawn
	# above both) hides them while they draw, and they are hidden again right after.
	_hud.visible = true
	_player_tank.visible = not _spectator
	await get_tree().process_frame
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_player_tank.visible = false
	_update_hud_visibility()
	# OpenGL 3.3 only: every material of the world drawn once more behind the overlay, so the first look around the map
	# compiles nothing (GlWarmup, CLIENT_OPTIMIZATION_REPORT.md). Returns at once on Vulkan and under --headless.
	await GlWarmup.run(self, WeaponField.for_node(self), get_viewport().get_camera_3d())
	if not is_instance_valid(self) or not is_inside_tree():
		return

	# Online, a player's first view is the spawn the server picked (owner request of 2026-10-15: "when entering the
	# map the camera should be where the server picks the player's spawn place"): `battle.ready` goes out while the
	# overlay is still up and the overlay goes once the point is known.
	if not offline_preview and not _spectator:
		await _take_first_spawn_view()
		if not is_instance_valid(self) or not is_inside_tree():
			return

	_loading_overlay.visible = false
	# The loading window runs its bar to the end and then goes by itself (LoaderWindow.hide_loader).
	_tips_loader.hide_loader()
	_player_tank.visible = not _spectator
	is_spawned = true
	if not offline_preview and not _spectator:
		_on_event_bus_combat_state_updated(AppState.combat_state(AppState.own_player_id()))
	_update_hud_visibility()
	_update_bars()
	if _first_spawn_respawned is Dictionary:
		var early_respawn: Dictionary = _first_spawn_respawned
		_first_spawn_respawned = null
		_on_event_bus_tank_respawned(early_respawn)
		# A `battle.activated` that came while that respawn waited found no phantom to activate, and nothing asks for it
		# again: only the server activates (`K/commands/handlers/BattleHandler.kt:170-171`). AppState's record, which
		# NetClient writes whatever this screen does, holds its last word.
		_on_event_bus_combat_state_updated(AppState.combat_state(AppState.own_player_id()))
	if _spectator:
		# Nothing to ask for: a spectator is never spawned, so there is no `battle.ready` (the server would answer
		# `not_in_battle`) and no own join to announce. Its late-join snapshot was sent with `battle.joined`.
		pass
	elif offline_preview:
		# The first state of the pose stream (a no-op offline, kept for symmetry with the online spawn).
		_poll_tank_state(true)
	else:
		# The map is up: ask for the first spawn. The server picks the point (SpawnManager.getSpawnState,
		# server-main/.../SpawnManager.java:13-25) and answers with battle.spawn.prepare 1 ms later and
		# battle.respawned 4 000 ms after that (RSC's timeline, owner decision r11: the fly camera's 3 000 ms,
		# BattlefieldModel.as:171, and `delay(1000)`, K/commands/handlers/BattleHandler.kt:167); the pose stream starts
		# with the tank on the field.
		_send_ready()
		# Notifications: the reference announces the local player's own tank in its own battle log when that tank is
		# initialised, right after this request (BattlefieldModel.java:454-458 sends init_tank to everybody, the joiner
		# included; BattleController.as:1855-1861 marks it localTankInited, so TankModel.as:559 logs "joined").
		_notifications.announce_own_join()


## The admin spectator's camera (docs/CONTROLS_SPEC.md §5): a node of this screen that carries its own Camera3D, flies on the
## held `spectator_*` keys while [method _controls_allowed] says the screen is free, follows a remote tank on F / R / B and
## starts above the map's ground bounds looking at their centre. H hides the HUD (the camera hides [member _hud] itself;
## [method _update_hud_visibility] keeps that flag), Backslash the name plates, F8 the fog.
func _install_spectator_camera(map_data: MapData) -> void:
	_spectator_camera = SpectatorCamera.new()
	add_child(_spectator_camera)
	var bounds: AABB = map_data.ground_bounds(_loader.units_to_meters) if map_data != null else AABB()
	_spectator_camera.setup(_controls_allowed, _remote_tank, _spectator_roster, bounds, _hud, _environment.environment)
	_spectator_camera.titles_toggle_requested.connect(_on_spectator_titles_toggled)
	_spectator_camera.hud_toggle_requested.connect(_on_spectator_hud_toggled)
	_spectator_camera.camera_mode_changed.connect(_on_spectator_mode_changed)
	_spectator_camera.follow_changed.connect(_on_spectator_follow_changed)
	if _user_titles != null:
		# A spectator watches the whole map: plates at any distance, and a click on one is the camera's (Focus on that player).
		_user_titles.set_spectator_mode(true)
		_spectator_camera.set_plate_hit_test(Callable(_user_titles, "player_at"))
	_build_spectator_mode_line()
	_spectator_camera.activate_at_start()


## The remote tanks built now, in roster order, for the camera's follow cycle (SpectatorCamera's `roster_lookup`).
func _spectator_roster() -> Array:
	var tanks: Array = []
	for key: Variant in _remote_tanks:
		var tank: RemoteTank = _remote_tank(str(key))
		if tank != null:
			tanks.append(tank)
	return tanks


## The mode line: "Free camera", "Focus - Ann" or "Cinematic - Ann", and the keys under it.
func _build_spectator_mode_line() -> void:
	_spectator_mode_box = VBoxContainer.new()
	_spectator_mode_box.name = "SpectatorMode"
	_spectator_mode_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spectator_mode_box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_spectator_mode_box.offset_top = SPECTATOR_MODE_LINE_TOP
	_spectator_mode_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_spectator_mode_label = Label.new()
	_spectator_mode_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spectator_mode_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_spectator_mode_label.add_theme_font_size_override("font_size", 18)
	_spectator_mode_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	_spectator_mode_label.add_theme_constant_override("outline_size", 4)
	_spectator_mode_box.add_child(_spectator_mode_label)
	var hint: Label = Label.new()
	hint.name = "Hint"
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.text = "SPECTATOR_MODE_HINT"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.7))
	hint.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	hint.add_theme_constant_override("outline_size", 3)
	_spectator_mode_box.add_child(hint)
	_hud.add_child(_spectator_mode_box)
	_refresh_spectator_mode_line()


func _refresh_spectator_mode_line() -> void:
	if _spectator_mode_label == null or _spectator_camera == null:
		return
	var mode: int = _spectator_camera.get_camera_mode()
	var key: String = "SPECTATOR_MODE_FREE"
	if mode == SpectatorCamera.CameraMode.FOCUS:
		key = "SPECTATOR_MODE_FOCUS"
	elif mode == SpectatorCamera.CameraMode.CINEMATIC:
		key = "SPECTATOR_MODE_CINEMATIC"
	var text: String = tr(key)
	var watched: String = _spectator_camera.get_followed_id()
	if mode != SpectatorCamera.CameraMode.FREE and not watched.is_empty():
		text += " - " + str(_roster_titles.get(watched, {}).get("name", watched))
	_spectator_mode_label.text = text


func _on_spectator_mode_changed(_mode: int) -> void:
	_refresh_spectator_mode_line()


func _on_spectator_follow_changed(_player_id: String) -> void:
	_refresh_spectator_mode_line()


func _on_spectator_titles_toggled(shown: bool) -> void:
	_spectator_titles_shown = shown


## The camera hid or showed [member _hud] itself on H; a dialog opening and closing must not undo that, so
## [method _update_hud_visibility] reads the camera's flag from now on. Nothing to do here but keep the scoreboard in step.
func _on_spectator_hud_toggled(hidden: bool) -> void:
	if hidden:
		_set_scoreboard_visible(false)


## `battle.ready`, once per stay (docs/BATTLE_LIFECYCLE.md "Respawn"). Not sent while leaving; a send the socket
## refused is retried by the next call (the reconnect path drops the battle anyway, net_client.gd).
func _send_ready() -> void:
	if _ready_sent or _is_leaving:
		return
	_ready_sent = _send_combat(MSG_READY, {})


## The first spawn's view, taken while the loading overlay is still up (owner request of 2026-10-15). The map is built, so
## `battle.ready` goes out now instead of after the overlay; the server answers with `battle.spawn.prepare` (the point it
## picked, one 50 ms tick and a round trip later), and the camera is put straight on the follow view of the tank standing
## there ([method PlayerTank.show_first_spawn_view]) — no flight from the world origin, which the player used to watch for
## three seconds. The tank itself stays off the field until `battle.respawned`, as before. Returns at once when the ready
## could not be sent (no socket), and after [constant FIRST_SPAWN_VIEW_WAIT_MS] when the server does not answer, or the
## stay is being left; the prepare then takes its ordinary course.
func _take_first_spawn_view() -> void:
	_awaiting_first_spawn_view = true
	_first_spawn_prepare = null
	_send_ready()
	var deadline: int = Time.get_ticks_msec() + FIRST_SPAWN_VIEW_WAIT_MS
	while _ready_sent and _first_spawn_prepare == null and _first_spawn_respawned == null and not _is_leaving \
			and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if not is_instance_valid(self) or not is_inside_tree():
			return
	_awaiting_first_spawn_view = false
	var taken: Variant = _first_spawn_prepare
	_first_spawn_prepare = null
	if _is_leaving or not (taken is Dictionary):
		return
	var payload: Dictionary = taken
	var spawn: Transform3D = _spawn_from(payload)
	if not bool(payload.get("hasPosition", false)):
		_fallback_spawn = spawn
	_player_tank.show_first_spawn_view(spawn)


func _on_map_loader_map_load_failed(errors: PackedStringArray) -> void:
	_show_error("BATTLE_LOAD_FAILED", errors[0] if not errors.is_empty() else "")


func _show_error(key: String, detail: String) -> void:
	# Garage in battle: an error state never leaves the garage standing over it.
	_free_garage_overlay()
	if _dialog_open:
		_set_dialog_open(false)
	_error_key = key
	_error_detail = detail
	load_error = key if detail.is_empty() else key + ": " + detail
	_tips_loader.cancel()
	_loading_overlay.visible = true
	_loading_overlay.self_modulate = Color.WHITE
	_loading_label.visible = false
	_loading_bar.visible = false
	_loading_error.visible = true
	_back_button.visible = true
	_update_hud_visibility()
	_refresh_texts()
	_back_button.grab_focus()


# --- Texts ------------------------------------------------------------------------------------


func _refresh_texts() -> void:
	if not _map.is_empty():
		_map_label.text = MapPreviews.full_label(_map, battle_theme())
	else:
		_map_label.text = _read_string(_battle, "mapName")

	var parts: PackedStringArray = PackedStringArray()
	if not _mode.is_empty():
		parts.append(tr("MODE_" + _mode))
	# DM uses the wire roster buckets for storage only; they are never teams in the HUD.
	match "" if _mode == MODE_DM else _team:
		TEAM_RED:
			parts.append(tr("MAP_TEAM_RED"))
			_mode_team_label.add_theme_color_override("font_color", RED_TEAM_COLOR)
		TEAM_BLUE:
			parts.append(tr("MAP_TEAM_BLUE"))
			_mode_team_label.add_theme_color_override("font_color", BLUE_TEAM_COLOR)
		_:
			_mode_team_label.add_theme_color_override("font_color", BattleScoreboardTable.NEUTRAL_COLOR)
	if _spectator:
		parts.append(tr("MAP_SPECTATE"))
	_mode_team_label.text = LABEL_SEPARATOR.join(parts)

	if not _error_key.is_empty():
		var message: String = tr(_error_key)
		if not _error_detail.is_empty():
			message += "\n" + _error_detail
		_loading_error.text = message

	if _scoreboard.visible:
		_refresh_scoreboard()


# --- Dialogs / leave --------------------------------------------------------------------------


## Whether the player may drive and fire: no top-bar dialog, no round finish window and no open battle chat (the
## original's CHAT input lock, BattleChat.as:152 and :221 → BattleInputServiceImpl.lock / unlock, :280-331).
func _controls_allowed() -> bool:
	return not _dialog_open and not _round_intermission and not _chat_open


## Mouse control's input lock (BattleMouseControl): the original's CHAT and MODAL_DIALOG locks — the battle chat, a
## top-bar dialog, the leave confirmation, the in-battle garage (BattleInputServiceImpl.lock, :280-303).
func _mouse_input_locked() -> bool:
	return _dialog_open or _chat_open or is_garage_open()


## Mouse control's statistics lock: the scoreboard (held Tab) and the round's results table, which the original's
## StatisticsTable holds with `lockMouseLocking(BATTLE_STATS)` while it is shown (StatisticsTable.as:62-80, :104-110).
func _mouse_lock_locked() -> bool:
	return _scoreboard.visible or _round_intermission


## Whether the battle may take the mouse at all: it is live — loaded, not leaving, not quitting (the original's
## INACTIVE_BATTLE lock, and `isMouseLockAllowed`).
func _mouse_allowed() -> bool:
	# A spectator's left-button drag is the camera's look (SpectatorCamera), never a captured aiming mouse.
	return is_spawned and not _spectator and not _is_leaving and not _is_quitting and not _loading_overlay.visible


## The battle chat opened (docs/CHAT_COMMANDS_SPEC.md §6.6): the CHAT lock releases every active game action
## (client-to-original BattleInputServiceImpl.as:290-301), the held scoreboard key included, and the table hides on that
## release (StatisticsTeamModel.hideScores, :208-236).
func _on_battle_chat_opened() -> void:
	_chat_open = true
	_player_tank.controls_enabled = _controls_allowed()
	_set_scoreboard_visible(false)


## The battle chat closed: keys still held resume by themselves, as PlayerTank polls them (the original's unlock
## re-activates every pressed key's action, BattleInputServiceImpl.as:316-324).
func _on_battle_chat_closed() -> void:
	_chat_open = false
	_player_tank.controls_enabled = _controls_allowed()


## A top-bar dialog opened (open = true) or the last one closed. The tank must not keep driving
## behind a modal the player is reading, and the HUD is hidden, so nothing of it is left live under
## the dialog. There is no pause menu behind it any more: closing the dialog is the way back.
func _set_dialog_open(open: bool) -> void:
	_dialog_open = open
	_player_tank.controls_enabled = _controls_allowed()
	# Remote tanks, physics, timers, bonuses and networking keep running behind menus.
	_update_hud_visibility()
	if not open and _back_button.visible:
		_back_button.grab_focus()


## visibility_changed of the settings screen, the placeholder and the leave dialog: when none is up
## any more, the battle is handed back — unless the leave dialog's YES is already taking the player
## out, in which case the tank stays held on the way out.
func _on_dialog_visibility_changed() -> void:
	if not _dialog_open or _is_leaving:
		return
	if _settings_dialog.visible or _placeholder_dialog.visible or _leave_dialog.visible:
		return
	if is_instance_valid(_shop_dialog) and _shop_dialog.is_inside_tree() and _shop_dialog.visible:
		return
	# Garage in battle: the open garage holds the battle as a dialog does; only its own close hands the battle back.
	if is_garage_open():
		return
	_set_dialog_open(false)


func _on_back_button_pressed() -> void:
	_leave_battle()


## Request an acknowledged server exit to the lobby.
func _leave_battle() -> void:
	_request_battle_exit()


## A screen change is committed only after battle.left confirms server cleanup. It always goes to the lobby: the GARAGE
## button no longer leaves the battle (owner request of 2026-09-24: TankiVerse parity, DECISIONS G5 — it opens the
## in-battle garage, _open_garage_overlay()). A garage countdown still running is dropped with the rest of the
## self-destruct state: nothing may follow `battle.leave` on the wire.
func _request_battle_exit() -> void:
	if _is_leaving:
		return
	_free_garage_overlay()
	_is_leaving = true
	if offline_preview or AppState.current_battle_id.is_empty():
		_complete_battle_exit()
		return
	if not NetClient.send_message("battle.leave", {}):
		_is_leaving = false
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))
		_set_dialog_open(false)
		return
	_end_self_destruct()
	_set_dialog_open(true)
	get_tree().create_timer(8.0).timeout.connect(_on_battle_exit_timeout)


func _on_battle_exit_timeout() -> void:
	if not _is_leaving or not is_inside_tree():
		return
	# Keep the battle usable if an open socket never acknowledged the request.
	_is_leaving = false
	_set_dialog_open(false)
	_resume_life_after_failed_exit()
	EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))


## The leave was never acknowledged and the player stays (see [method _on_battle_exit_timeout]). What the respawn
## lifecycle said about OUR tank while this screen was leaving was dropped (the other tanks' was applied as it came),
## so the local tank is brought back in line with the
## server's last word — AppState's record, which NetClient writes even while this screen ignores the signal (a
## `battle.activated` meanwhile; docs/BATTLE_LIFECYCLE.md "Respawn").
func _resume_life_after_failed_exit() -> void:
	if offline_preview or not is_spawned:
		return
	_on_event_bus_combat_state_updated(AppState.combat_state(AppState.own_player_id()))


func _complete_battle_exit() -> void:
	_map_ambience.stop()
	# The gold sirens end with the battle, whatever becomes of the screen: the reference's stopAllSounds when the battle
	# unloads (client-main BattlefieldModel.as:707, client-to-original BattleRunner.as:285-288).
	if _notifications != null:
		_notifications.stop_sounds()
	_end_self_destruct()
	_free_garage_overlay()
	_equipment_rebuilds.clear()
	if not SceneRouter.has_container():
		return
	SceneRouter.go_to_lobby()


## GraphicsSettings.changed: a GRAPHICS option was switched while this screen is up. The map keeps
## running; only the Environment's background / fog / ambient / effects and the sun's visibility and
## shadow are re-applied. A space map's and a day map's built sky stays assigned, so switching Skybox
## back on is instant (DynamicSky re-writes its own quality level on the same signal).
func _on_graphics_settings_changed() -> void:
	GraphicsSettings.apply_to_environment(_environment.environment, _sun)
	# The Fog option also takes the haze off a cube skybox's picture, and puts it back (a no-op for the
	# dynamic sky and the panorama, which are not cube skyboxes).
	MapEnvironment.sync_sky_fog(_environment.environment)


# --- Battle look: theme and night mode ----------------------------------------------------------------


## The theme this battle was created with, one of MapEnvironment.THEMES. It is a property of the
## BATTLE, published by the server on the battle record, so every player in the same battle sees the
## same theme and the battle list can print it next to the map's name.
##
## AppState.battle_theme is the fallback, for the dev tools (tools/ui_shot.gd --theme,
## tools/gfx_bench.gd) that build this screen without ever going through the lobby. An unknown or
## missing value normalises to SUMMER, which is the identity look, so a battle from before this field
## existed renders exactly as the map itself was calibrated.
##
## SUMMER and AUTUMN are LIGHT, FOG AND COLOUR ONLY — MapEnvironment.apply() is the whole of them.
## STORM spawns the rain, the lightning and the storm's sound, which StormWeather owns and
## _apply_storm_weather() switches on (owner's instruction, 2026-09-20, reversing the earlier "no
## weather systems" one). WINTER spawns something too, but only paired with night: the cinematic
## blizzard WinterBlizzard owns, switched on by _apply_winter_blizzard() (owner's instruction,
## the same day, after night itself came back — see CreateBattleDialog's "Winter Night" entry).
func battle_theme() -> String:
	var value: String = _read_string(_battle, "theme")
	if value.strip_edges().is_empty():
		value = AppState.battle_theme
	return MapEnvironment.normalize_theme(value)


## Whether this battle is in night mode. Same source and same fallback as battle_theme(), and gated on
## MapEnvironment.theme_allows_night() so a record that somehow carries "storm at night" still renders
## as a plain storm — the rule lives in one place and this reads it rather than repeating it.
func battle_night() -> bool:
	var value: Variant = _battle.get("night")
	var night: bool = bool(value) if value is bool else AppState.battle_night
	return night and MapEnvironment.theme_allows_night(battle_theme())


## Rain, lightning and the storm's sound, for the STORM theme and for no other. StormWeather is handed
## the very Environment and sun the theme has just been applied to, because a lightning flash is a
## multiplier on top of whatever the map and the theme settled on rather than an absolute — the same
## rule MapEnvironment itself follows, and what keeps a strike from flattening a map's calibration.
func _apply_storm_weather() -> void:
	_storm_weather.setup(_environment.environment, _sun, [_player_tank.get_rid()])
	_storm_weather.set_storm_active(battle_theme() == MapEnvironment.THEME_STORM)


## The cinematic blizzard, for WINTER NIGHT and for no other look — not plain WINTER, whose own
## geometry and colour grade already read as winter without a storm on top of it. Owner request,
## 2026-09-20 (docs/BATTLE_WEATHER_SPEC.md §2): WinterBlizzard is handed the same Environment the
## theme has just settled the fog on, for the same reason StormWeather is handed the sun — its
## whiteout is a multiplier on top of the map's own fog, not an absolute.
func _apply_winter_blizzard(map_data: MapData) -> void:
	_winter_blizzard.setup(_environment.environment, _sun,
		map_data.ground_bounds(_loader.units_to_meters) if map_data != null else AABB())
	_winter_blizzard.set_blizzard_active(battle_theme() == MapEnvironment.THEME_WINTER and battle_night())
	# The same night takes the tanks' own light (TankNightFill: the fitted night leaves a paint black on the snow).
	if _tank_night_fill == null:
		_tank_night_fill = TankNightFill.new()
		_sun.add_sibling(_tank_night_fill)
	_tank_night_fill.set_active(battle_theme() == MapEnvironment.THEME_WINTER and battle_night())


## The leaf fall and the wind of an AUTUMN battle, and for no other theme. Unlike the two weather
## systems above it, [AutumnLeaves] captures nothing from the environment — it takes neither the sun
## nor the fog — but it does need the MAP: the fall covers the whole of it rather than following the
## player (owner's instruction, 2026-09-20), so it is sized once from the map's own collision bounds
## and never moves again. Night is not consulted — leaves fall at night too, and the theme's own
## night preset is what darkens them.
func _apply_autumn_leaves(map_data: MapData) -> void:
	_autumn_leaves.setup(map_data.ground_bounds(_loader.units_to_meters) if map_data != null else AABB())
	_autumn_leaves.set_autumn_active(battle_theme() == MapEnvironment.THEME_AUTUMN)


## The atmosphere a map.xml carries in its <atmosphere> block (MapData.atmosphere): wind, fire, smoke, ash, sky, snow and
## sound, built once per map load and freed with it. A map without the block gets nothing and is exactly what it was —
## except the ordinary Halloween map (HalloweenAtmosphere.is_plain_halloween), which gets its ash by night.
## Its sky and moon replace the theme's (the map file decides its own look); the light colours and fog were already
## merged into the map's visual block by MapData.apply_xml(), so MapEnvironment.apply() lit the map from them.
func _apply_halloween_atmosphere(map_data: MapData) -> void:
	if map_data == null:
		_halloween_atmosphere.teardown()
		return
	# The ordinary Halloween map (no block): the fall of ash, on the night only.
	if map_data.atmosphere.is_empty():
		if HalloweenAtmosphere.is_plain_halloween(_read_string(_battle, "mapId"), _loader.map_file, map_data.atmosphere):
			_halloween_atmosphere.setup_plain({
				"units_to_meters": _loader.units_to_meters,
				"map_root": _loader.map_root,
				"bounds": map_data.ground_bounds(_loader.units_to_meters),
			}, battle_night())
		else:
			_halloween_atmosphere.teardown()
		return
	var exclude: Array[RID] = [_player_tank.get_rid()]
	_halloween_atmosphere.setup({
		"environment": _environment.environment,
		"sun": _sun,
		"map_data": map_data,
		"units_to_meters": _loader.units_to_meters,
		"map_root": _loader.map_root,
		"bounds": map_data.ground_bounds(_loader.units_to_meters),
		"blizzard": _winter_blizzard,
		"exclude": exclude,
	})


## What the map sounds like: the bed this theme asks for (`fon.mp3` for every theme except WINTER,
## which gets its own — [method MapAmbience.bed_path]) plus, on AUTUMN only, a quiet wind layer.
## [MapAmbience] owns both and the rule for which plays; this hands it the same theme the whole look
## above was built from, so a battle never looks like one season and sounds like another, and whether the
## map is a Halloween one ([method MapAmbience.is_halloween_map]), which plays the original's Halloween bed
## whatever its theme (the Halloween night map stands under WINTER). `night` is
## passed through unused — the original's ambient does not change with the time of day, and neither
## does this. STORM gets the bed and nothing else: its rain and thunder are its ambience, and
## [StormWeather] already owns them.
func _apply_map_ambience(map_data: MapData) -> void:
	var ambience: String = String(map_data.xml_settings.get("ambience", "")) if map_data != null else ""
	_map_ambience.apply(battle_theme(), battle_night(), _is_halloween_map(map_data), ambience)


## Whether this battle is on a Halloween map (MapAmbience.is_halloween_map): the Halloween bed, and the Halloween skin
## of the bonuses, follow the map itself and not its theme - the Halloween night map stands under WINTER.
func _is_halloween_map(map_data: MapData) -> bool:
	var atmosphere: Dictionary = map_data.atmosphere if map_data != null else {}
	return MapAmbience.is_halloween_map(_read_string(_battle, "mapId"), atmosphere)


## Dresses this battle's bonuses for the map (owner request of 2026-10-14): a Halloween map drops the pumpkin gold box
## under a Halloween canopy and cobweb cords (BonusAssets.SKIN_HALLOWEEN); every other map the plain art. Set on every
## battle, because the static caches outlive a battle and the next one may be on another map.
func _apply_bonus_skin(map_data: MapData) -> void:
	BonusAssets.set_skin(BonusAssets.SKIN_HALLOWEEN if _is_halloween_map(map_data) else BonusAssets.SKIN_NONE)
	# The Christmas map (map-settings ambience "christmas") has its own gold siren (owner request of 2026-11-06).
	var ambience: String = String(map_data.xml_settings.get("ambience", "")) if map_data != null else ""
	BattleNotifications.set_christmas_map(ambience.strip_edges().to_lower() == "christmas")


## Puts the space maps' aurora canvas background (SpaceSky) behind [param theme]'s map, or nothing for
## a non-space map. The cube skybox apply_skybox() built stays assigned as the ambient source — only
## what is drawn behind the world changes. A background from a previous map is freed first (a battle
## screen loads one map, so this is defensive), which restores the cube-face sky on its Environment.
func _install_space_sky(theme: String) -> void:
	if _space_sky != null and is_instance_valid(_space_sky):
		_space_sky.queue_free()
		_space_sky = null
	if not MapEnvironment.is_space_theme(theme):
		return
	_space_sky = SpaceSky.create(_environment.environment)
	_world.add_child(_space_sky)


## Gives a map whose sky is the dynamic one its clock and lights — see DynamicSky, which decides from the
## theme and the night flag whether the clock runs and whether the map's lights follow it. Nothing for a
## map whose sky is something else (`MapEnvironment.sky_source()`): a space map has its own sky and
## background, and a `PanoramaSkyMaterial` (WINTER NIGHT) reads no scene light at all, so a sun rig built
## for it would light nothing and see nothing. The node takes %Sun out of the sky while it lives and
## gives it back when it is freed, so the previous map's node is freed first (a battle screen loads one
## map, so this is defensive).
func _install_dynamic_sky(theme: String) -> void:
	if _dynamic_sky != null and is_instance_valid(_dynamic_sky):
		_dynamic_sky.queue_free()
		_dynamic_sky = null
	if MapEnvironment.sky_source(_environment.environment) != MapEnvironment.SKY_SOURCE_DYNAMIC:
		return
	_dynamic_sky = DynamicSky.create_for_battle(_environment.environment, _sun, theme, battle_theme(),
		battle_night())
	_world.add_child(_dynamic_sky)


# --- Drop zones (docs/DROP_ZONES_SPEC.md) -------------------------------------------------------


## Makes the bonus crates' light pool: a few OmniLight3D nodes that exist from here to the end of the battle and are only ever
## moved (while dark) and dimmed (BonusLightPool; RenderConstants "THE BONUS CRATES' GLOW IS TWO LAYERS"). Before both bonus
## fields, so every crate they ever drop finds it; the local tank is what it lights the crates around (the camera when the
## tank is out of the battle — dead, a spectator).
func _install_bonus_light_pool() -> void:
	if _bonus_light_pool != null and is_instance_valid(_bonus_light_pool):
		_bonus_light_pool.queue_free()
	var pool: BonusLightPool = BonusLightPool.new()
	pool.name = "BonusLightPool"
	_world.add_child(pool)
	pool.set_focus(_player_tank)
	_bonus_light_pool = pool


## Gives the loaded map its drop zones: one per bonus region of the JSON that this battle's mode
## allows (BonusField does the filtering). A map with no region, or none for this mode, simply gets
## no field and the battle runs exactly as it did before. The field hangs under %World, so it is
## freed with the map and its crates are interpolated like everything else in that subtree.
func _install_bonus_field() -> void:
	if _bonus_field != null and is_instance_valid(_bonus_field):
		_bonus_field.queue_free()
		_bonus_field = null
	# Supplies port (docs/SUPPLIES_SPEC.md §4.2, D2; owner request of 2026-09-24: TankiVerse parity): online every crate is
	# the server's and ServerBonusField draws it; this client-side field is the offline preview's alone (its crates drop
	# only when a tool tells them to, D3).
	if not offline_preview:
		return
	# battle_create (docs/BATTLE_SPEC.md §8.5): a battle whose Bonus boxes are Off drops no bonus at all — the reference
	# creates its bonus spawner only when `!isPaid || inventory` (server-main/.../battles/BattlefieldModel.java:112-115).
	# The server publishes the flag as `bonuses` (since the map settings of 2026-09-24 the create form's own "Bonus boxes",
	# independent of PRO); a record without it (an offline preview, an older server) keeps its bonuses.
	if not bool(_battle.get("bonuses", true)):
		return
	var map_root: Node3D = _loader.map_root
	if map_root == null or not is_instance_valid(map_root):
		return
	var field: BonusField = BonusField.new()
	field.name = "BonusField"
	field.bonus_taken.connect(_on_bonus_field_bonus_taken)
	_world.add_child(field)
	# The same seed the spawn choice uses, so a battle_check run with --spawn-seed drops its bonuses
	# at the same times every run.
	# Online the gold box is the server's and ServerBonusField builds its gold zones; the offline tools keep BonusField's
	# own gold zones and their hook (docs/DROP_ZONES_SPEC.md "Gold box").
	var zones: int = field.setup(map_root, _mode, _rng.seed, offline_preview)
	if zones == 0:
		field.queue_free()
		return
	_bonus_field = field
	_bonus_field.set_running(true)


## A tank drove into a crate of the OFFLINE preview's field (online the server applies a crate, and its
## `battle.effect.started {source: "bonus"}` reaches [method _on_event_bus_effect_started]). The four supply kinds start
## the effect a supply of that kind starts, with the crate's duration and the reference's replace rule — nothing is
## deducted and no cooldown starts (BonusTakeModel.java:78-86: a drop effect sets no lock) — and show no line (the
## reference has none, SUPPLIES_SPEC D8); a gold box pays into this battle's own counter.
func _apply_bonus(bonus_type: String) -> void:
	var effect: String = SupplyRules.crate_effect(bonus_type)
	if not effect.is_empty():
		if offline_preview:
			_offline_start_effect(effect, SupplyRules.effect_duration_ms(effect))
		return
	if bonus_type != "gold":
		push_warning("BattleScreen: bonus '%s' grants nothing" % bonus_type)
		return
	# Online a gold box is the server's alone (ServerBonusField; the server credits the account): nothing is counted here.
	if not offline_preview:
		return
	_bonus_crystals += BONUS_GOLD_REWARD
	_show_bonus_notice(bonus_type, BONUS_GOLD_REWARD)


## The line over the supply bar: the kind's name, plus "+N" for the gold box, which pays out.
func _show_bonus_notice(bonus_type: String, amount: int) -> void:
	var key: String = str(BONUS_NAME_KEYS.get(bonus_type, ""))
	var text: String = tr(key) if not key.is_empty() else bonus_type
	if amount > 0:
		text = tr("BONUS_PICKUP_AMOUNT").format({"bonus": text, "amount": amount})
	_bonus_label.text = text
	_bonus_label.modulate = Color.WHITE
	_bonus_label.visible = _hud.visible
	_bonus_notice_left = BONUS_NOTICE_SECONDS


func _advance_bonus_notice(delta: float) -> void:
	_bonus_notice_left = maxf(_bonus_notice_left - delta, 0.0)
	if _bonus_notice_left <= 0.0:
		_bonus_label.visible = false
		return
	_bonus_label.modulate.a = clampf(_bonus_notice_left / BONUS_NOTICE_FADE_SECONDS, 0.0, 1.0)


func _on_bonus_field_bonus_taken(bonus_type: String, _at_position: Vector3) -> void:
	_apply_bonus(bonus_type)


# --- Gold box (docs/DROP_ZONES_SPEC.md "Gold box", docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse parity,
# DECISIONS X2) --------------------------------------------------------------------------------------------------------


## Online only: the field that draws the server's gold boxes and supply crates, under %World (freed with the map).
## Supplies port (docs/SUPPLIES_SPEC.md §4.5): with the battle's `bonuses` flag it also paints every supply region's
## icon from the start (the reference's `displayAllDroppzones`, BonusesSpawnService.java:262-342) — a battle without
## bonuses gets no supply icon, and never a crate or a gold box from its server. Replays what AppState recorded while
## the map loaded (a gold announced, a crate or a gold box dropped before this moment, or the join snapshot), aged.
## Map settings: the battle's `goldDropZones` is its "Goldboxes" On / Off. Off means no gold box at all — the server
## announces and drops none (since the owner request of 2026-09-30; "Dropzones Off" used to keep the crate and only hide
## its icon) — so the field draws no gold drop-zone icon for such a battle either, even for a gold it were still fed.
func _install_server_bonus_field() -> void:
	if offline_preview:
		return
	_warm_bonus_assets()
	if _server_bonus_field != null and is_instance_valid(_server_bonus_field):
		_server_bonus_field.queue_free()
	var map_root: Node3D = _loader.map_root
	var field: ServerBonusField = ServerBonusField.new()
	field.name = "ServerBonusField"
	_world.add_child(field)
	field.setup(map_root if map_root != null and is_instance_valid(map_root) else null, AppState.own_player_id(),
		_send_bonus_take, _can_take_bonus, _tank_state_sender.request_mandatory, _rng.seed, bool(_battle.get("bonuses", true)),
		_battle_shows_gold_drop_zones(), _mode)
	field.local_gold_taken.connect(_on_server_bonus_field_local_gold_taken)
	field.local_container_taken.connect(_on_server_bonus_field_local_container_taken)
	field.local_crystal_taken.connect(_on_server_bonus_field_local_crystal_taken)
	_server_bonus_field = field
	field.apply_recorded(AppState.recorded_gold_bonuses())


## Reads into BonusAssets' caches, behind the loading overlay, what a crate needs on the frame it appears: the mesh and
## texture of each kind this battle can drop (the four supplies with its Bonus boxes On, the gold box with its Goldboxes
## setting On), the parachute's two meshes, the cord material and the pickup sound. The caches fill lazily otherwise, so the
## first crate of each kind reads its glTF and its 2048 px textures on the main thread in the middle of the battle, and
## BonusAssets.clear_cache() at the battle's end makes every battle start cold again.
func _warm_bonus_assets() -> void:
	var supplies: bool = bool(_battle.get("bonuses", true))
	var gold: bool = _battle_shows_gold_drop_zones()
	if not supplies and not gold:
		return
	for bonus_type: String in BonusAssets.known_types():
		var drops: bool = gold if BonusAssets.is_server_driven(bonus_type) else supplies
		if drops:
			var _mesh: ArrayMesh = BonusAssets.box_mesh(bonus_type)
	var _container: ArrayMesh = BonusAssets.box_mesh(BonusAssets.KIND_CONTAINER)
	# The crystal box (owner request of 2026-11-04) drops with the battle's Bonus boxes, like the crates.
	if supplies:
		var _crystal: ArrayMesh = BonusAssets.box_mesh(BonusAssets.KIND_CRYSTAL)
	var _canopy: Array[ArrayMesh] = BonusAssets.parachute_meshes()
	var _cords: StandardMaterial3D = BonusAssets.cords_material()
	var _pickup: AudioStreamMP3 = BonusAssets.pickup_sound()


## ServerBonusField asks whether the local tank may take a box: placed, not leaving, alive and an active tank (a phantom
## has no bonus collision in the reference, TankModel.as:1453-1490; decision R6).
func _can_take_bonus() -> bool:
	return is_spawned and not _is_leaving and _player_tank.is_alive() and not _player_tank.is_spawn_protected() \
		and not _round_intermission


func _send_bonus_take(bonus_id: String) -> bool:
	return _send_combat(MSG_BONUS_TAKE, {"bonusId": bonus_id})


## Our own gold box: the pickup line over the supply bar with the server's amount (the account is credited by the
## server; the top bar follows its `profile.updated`).
func _on_server_bonus_field_local_gold_taken(crystals: int) -> void:
	_show_bonus_notice("gold", crystals)


## Our own container (owner request of 2026-10-14): the same pickup line, "CONTAINER +1" - the server added one container
## to the garage (the garage list follows from its own messages), and no crystals travel with it.
func _on_server_bonus_field_local_container_taken() -> void:
	_show_bonus_notice(BonusAssets.KIND_CONTAINER, 1)


## Our own crystal box (owner request of 2026-11-04): "CRYSTALS +10", the server's amount (the account is credited by the server,
## and the top bar follows its `profile.updated`).
func _on_server_bonus_field_local_crystal_taken(crystals: int) -> void:
	_show_bonus_notice(BonusAssets.KIND_CRYSTAL, crystals)


func _on_event_bus_gold_announced(payload: Dictionary) -> void:
	if _server_bonus_field != null:
		_server_bonus_field.apply_announced(payload)


func _on_event_bus_bonus_spawned(payload: Dictionary) -> void:
	if _server_bonus_field != null:
		_server_bonus_field.apply_spawned(payload)


func _on_event_bus_bonus_taken(payload: Dictionary) -> void:
	if _server_bonus_field != null:
		_server_bonus_field.apply_taken(payload)


func _on_event_bus_bonus_removed(payload: Dictionary) -> void:
	if _server_bonus_field != null:
		_server_bonus_field.apply_removed(payload)


## The join snapshot while the field already stands (a team switch inside the battle): redraw from AppState's record.
func _on_event_bus_bonus_state(_payload: Dictionary) -> void:
	if _server_bonus_field != null:
		_server_bonus_field.clear()
		_server_bonus_field.apply_recorded(AppState.recorded_gold_bonuses())


func _on_event_bus_bonus_refused(bonus_id: String, code: String) -> void:
	if _server_bonus_field != null:
		_server_bonus_field.apply_refused(bonus_id, code)


# --- Supplies + effects (docs/SUPPLIES_SPEC.md §4.2; owner request of 2026-09-24: TankiVerse parity) ------------------
#
# The server decides everything: a key press sends `battle.supply.use`, and only `battle.supply.used` (counts,
# cooldowns, the slot's effect time) and `battle.effect.*` (every tank's effects) change anything on screen — the
# reference's `activate_item` / `enable_effect` / `disnable_effect` (InventoryItemModel.as:45-57: no local prediction).
# The one local guess is the bar's per-slot in-flight guard (BattleSupplyBar). A refusal is silent.


## Key 1..6 (or its numpad twin) on a slot the bar let through — unlocked, holding a unit, no effect or cooldown running,
## not in flight. Online the use waits for the next pose poll ([method _flush_supply_uses]) with a mandatory pose
## requested, so the server anchors a mine on where the tank is now; offline the preview answers it itself.
func _on_supply_bar_supply_use_requested(supply_id: String) -> void:
	if supply_id.is_empty():
		return
	if offline_preview:
		_offline_supply_use(supply_id)
		return
	# A press that cannot be sent releases the bar's in-flight guard at once instead of after its timeout.
	if _is_leaving or not is_spawned or not NetClient.is_realtime_connected():
		_supply_bar.apply_refused(supply_id)
		return
	_supply_seq += 1
	_pending_supply_uses.append({"itemId": supply_id, "seq": _supply_seq})
	_tank_state_sender.request_mandatory()


## Sends the uses queued since the last physics tick — right after the pose poll, so the server holds the tank's fresh
## pose when it checks a mine placement (SUPPLIES_SPEC §2.2, D20). A use the socket refused is released on the bar.
func _flush_supply_uses() -> void:
	var uses: Array[Dictionary] = _pending_supply_uses
	_pending_supply_uses = []
	for use: Dictionary in uses:
		if not _send_combat(MSG_SUPPLY_USE, use):
			_supply_bar.apply_refused(str(use.get("itemId", "")))


## `battle.supply.used` (ours; AppState already holds the new count): the slot's own cooldown, the dependents and the
## slot's effect time — the reference's `activate_item` then `ServerInventoryModel.activateItem` (:78-120).
func _on_event_bus_supply_used(payload: Dictionary) -> void:
	# The tank shows a repair kit, double armour, double damage and nitro from their `battle.effect.started`; the mine and the gold
	# box call show nothing on the tank, only their slot flashes (owner's recording of 2026-11-05).
	_supply_bar.apply_used(payload)


## `battle.supply.refused` (ours): only the slot's in-flight guard is released — no toast, no sound (the reference says
## nothing, SUPPLIES_SPEC D22).
func _on_event_bus_supply_refused(item_id: String, _seq: int, _code: String) -> void:
	_supply_bar.apply_refused(item_id)


## `battle.effect.started` (every tank's; AppState already holds it): ours runs on the slot, the local effect row and — for
## the nitro — the tank; anybody else's shows on that tank's user title (`enable_effect` → `effectActivated` →
## `title.showIndicator`, ServerInventoryModel.as:128-148, UserTitle.as:212-251).
func _on_event_bus_effect_started(payload: Dictionary) -> void:
	var player_id: String = str(payload.get("playerId", ""))
	var effect: String = str(payload.get("effect", ""))
	var duration_ms: int = int(payload.get("durationMs", 0))
	# Whoever it is, a crate they drove into or a supply they used: their tank glows in the supply's colour.
	_play_supply_highlight(player_id, effect)
	if player_id == AppState.own_player_id():
		_begin_own_effect(effect, duration_ms)
	elif _user_titles != null:
		_user_titles.show_effect(player_id, effect, duration_ms)


## The supply bar's slot is ready again / its key was pressed too early: the two slot sounds, on our own tank.
func _on_supply_bar_supply_became_ready(_supply_id: String) -> void:
	if is_spawned and _player_tank.is_alive():
		SupplySounds.play_ready(_player_tank)


func _on_supply_bar_supply_not_ready(_supply_id: String) -> void:
	if is_spawned and _player_tank.is_alive():
		SupplySounds.play_not_ready(_player_tank)


## An effect ran out (not cleared by a death or a restart): double armour, double damage and nitro play their deactivation
## sound on that tank, anybody's.
func _on_event_bus_effect_expired(player_id: String, effect: String) -> void:
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank != null and is_instance_valid(tank) and tank.is_alive():
		SupplySounds.play_deactivation(tank, effect)


## `battle.effect.ended`: our effect row loses the icon and a nitro ends at once (the slot keeps its own clock — the
## reference's `disnableEffect` touches only the title, ServerInventoryModel.as:151-154); anybody else's title loses it.
func _on_event_bus_effect_ended(player_id: String, effect: String) -> void:
	if player_id == AppState.own_player_id():
		_end_own_effect(effect)
	elif _user_titles != null:
		_user_titles.hide_effect(player_id, effect)


## `battle.effect.state` while the screen already stands (a team switch inside the battle): redrawn from AppState.
func _on_event_bus_effect_state(_payload: Dictionary) -> void:
	if not is_spawned:
		return
	if _user_titles != null:
		_user_titles.hide_all_effects()
	_replay_recorded_effects()


## Every effect AppState recorded (the join snapshot and every message since, aged): ours on the slot / row / tank,
## anybody else's on the titles; and our own running locks, if the snapshot carried any (normally none, §2.3).
##
## In the finish window (a join then, or the screen built again then) the finish has already hidden every indicator
## (BattlefieldModel.as:526-531, SUPPLIES_SPEC D23) and locked the slots, whose PLAYER_INACTIVE destroyed their effects
## and cooldowns (InventoryPanelSlot.as:119-129). The effects themselves run on (A7), so only our nitro goes back onto
## the tank; no indicator, slot disc or lock is drawn again until the restart's `battle.effect.ended {cleared}`.
func _replay_recorded_effects() -> void:
	var own_id: String = AppState.own_player_id()
	var finished: bool = _round_intermission
	for entry: Dictionary in AppState.recorded_effects():
		var player_id: String = str(entry.get("playerId", ""))
		var effect: String = str(entry.get("effect", ""))
		var remaining_ms: int = int(entry.get("remainingMs", 0))
		if player_id == own_id:
			if not finished:
				_begin_own_effect(effect, remaining_ms)
			elif effect == SUPPLY_NITRO and remaining_ms > 0 and _player_tank.is_alive():
				_player_tank.apply_speed_boost(SUPPLY_SPEED_FACTOR, SUPPLY_TURN_FACTOR, float(remaining_ms) / 1000.0, true)
		elif _user_titles != null and not finished:
			_user_titles.show_effect(player_id, effect, remaining_ms)
	if finished:
		return
	for lock: Dictionary in AppState.own_supply_cooldowns():
		var item_id: String = str(lock.get("itemId", ""))
		_supply_bar.apply_used({"itemId": item_id, "seq": -1, "count": _supply_bar.count_of(item_id), "effectMs": 0,
			"cooldowns": [{"itemId": item_id, "durationMs": int(lock.get("remainingMs", 0)), "depended": false}]})


## How long after a player's overdrive their supply highlights are held back, milliseconds: the overdrive's own sparkle sphere is
## the show, and the four effects it grants arrive in the same moment.
const OVERDRIVE_QUIET_MS: int = 750
## Player id -> Time.get_ticks_msec() until which their supply highlight is held back ([constant OVERDRIVE_QUIET_MS]).
var _highlight_quiet_until_ms: Dictionary = {}


## The supply's activation on a tank (owner request of 2026-11-05, read frame by frame from his recording of the original):
## a column of coloured light over the tank of [param player_id] and the supply's sound ([SupplyColumn]). It replaces the
## whole-tank tint of 2026-10-14. It plays on a crate's pickup and on a use from the supply bar alike, because both arrive as
## the same `battle.effect.started`; the mine and the gold call show nothing on the tank.
func _play_supply_highlight(player_id: String, supply_id: String) -> void:
	if supply_id.is_empty() or not SupplyColumn.COLORS.has(supply_id):
		return
	if Time.get_ticks_msec() < int(_highlight_quiet_until_ms.get(player_id, 0)):
		return
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank == null or not is_instance_valid(tank) or not tank.is_alive():
		return
	var _column: SupplyColumn = SupplyColumn.play(tank, supply_id)


## One of OUR effects runs for [param duration_ms] from now: the slot's effect disc (a crate's too, even on an empty
## slot — `changeEffectTime` works on any slot, ServerInventoryModel.as:143-146), the local title's icon, and for the
## nitro the tank's caps, which jump (SUPPLIES_SPEC D27). A running effect of the same id restarts its clock.
func _begin_own_effect(effect: String, duration_ms: int) -> void:
	if effect.is_empty() or duration_ms <= 0:
		return
	_supply_bar.begin_effect(effect, duration_ms)
	_health_bars.show_effect(effect, duration_ms)
	if effect == SUPPLY_NITRO and _player_tank.is_alive():
		_player_tank.apply_speed_boost(SUPPLY_SPEED_FACTOR, SUPPLY_TURN_FACTOR, float(duration_ms) / 1000.0, true)


## One of OUR effects is over (the server's end, or the offline clock's).
func _end_own_effect(effect: String) -> void:
	_health_bars.hide_effect(effect)
	if effect == SUPPLY_NITRO:
		_player_tank.clear_speed_boost(true)


## Every effect indicator off (the round's finish — BattlefieldModel.as:526-531 hides every tank's; a restart): the
## local row and every title. Our nitro is left to the server's `ended` (effects run through the finish window, A7).
func _hide_all_effect_indicators() -> void:
	_health_bars.hide_all_effects()
	if _user_titles != null:
		_user_titles.hide_all_effects()


# --- Offline preview supplies (tools only; docs/SUPPLIES_SPEC.md §4.6) ------------------------------------------------


## The offline preview's stand-in for the server: the unit is spent from AppState's garage, the bar gets the
## `battle.supply.used` the server would have sent (SupplyRules, the same table), and the effect starts on the same local
## path an online `battle.effect.started` takes. Mines and the gold box have no offline effect.
func _offline_supply_use(supply_id: String) -> void:
	var count: int = _supply_bar.count_of(supply_id)
	if count <= 0 or (not SupplyRules.effect_of(supply_id).is_empty() and _offline_effects.has(supply_id)):
		_supply_bar.apply_refused(supply_id)
		return
	AppState.set_supply_count(supply_id, count - 1)
	var counts: Dictionary = {}
	var supplies_value: Variant = AppState.garage.get("supplies", {})
	if supplies_value is Dictionary:
		counts = supplies_value
	_supply_seq += 1
	_supply_bar.apply_used(SupplyRules.used_payload(supply_id, _supply_seq, count - 1, counts))
	var effect: String = SupplyRules.effect_of(supply_id)
	if not effect.is_empty():
		_offline_start_effect(effect, SupplyRules.effect_duration_ms(effect))
	# The mine and the gold call show nothing on the tank (owner's recording of 2026-11-05).


## Starts (or, for a running one, restarts the clock of) our effect [param effect] on the offline clock — the reference
## replace: the action is not run again (Effect.java:19-42), so a running heal keeps its remaining ticks.
func _offline_start_effect(effect: String, duration_ms: int) -> void:
	_play_supply_highlight(AppState.own_player_id(), effect)
	var running: bool = _offline_effects.has(effect)
	_offline_effects[effect] = Time.get_ticks_msec() + duration_ms
	if effect == SUPPLY_REPAIR_KIT and not running:
		_offline_repair_ticks_left = SupplyRules.REPAIR_MAX_TICKS
		_offline_repair_next_ms = Time.get_ticks_msec()
	_begin_own_effect(effect, duration_ms)


## The offline effect clocks, once per frame: the repair kit's heal — 20 HP now and every 100 ms, ending at the 25th
## tick or at a tick that finds the tank full (HealthEffect.java:24-46) — and every effect's end.
func _advance_offline_effects() -> void:
	var now_ms: int = Time.get_ticks_msec()
	if _offline_effects.has(SUPPLY_REPAIR_KIT):
		while _offline_repair_ticks_left > 0 and now_ms >= _offline_repair_next_ms:
			if not _player_tank.is_alive() or _player_tank.get_health() >= _player_tank.get_max_health():
				_offline_repair_ticks_left = 0
				break
			_player_tank.set_health(minf(_player_tank.get_health() + SupplyRules.REPAIR_HP_PER_TICK,
				_player_tank.get_max_health()))
			_offline_repair_ticks_left -= 1
			_offline_repair_next_ms += SupplyRules.REPAIR_TICK_MS
		if _offline_repair_ticks_left <= 0:
			_offline_effects[SUPPLY_REPAIR_KIT] = mini(int(_offline_effects[SUPPLY_REPAIR_KIT]), now_ms)
	for effect: String in _offline_effects.keys():
		if now_ms >= int(_offline_effects[effect]):
			_offline_effects.erase(effect)
			_end_own_effect(effect)


# --- Mines (docs/MINES_SPEC.md; owner request of 2026-09-24: TankiVerse parity) ---------------------------------------


## Online only: the mines of this battle, under %World (freed with the map). Replays what AppState recorded while the map
## loaded (mines placed before this moment, or the join snapshot), aged.
func _install_mine_field() -> void:
	if offline_preview:
		return
	if _mine_field != null and is_instance_valid(_mine_field):
		_mine_field.queue_free()
	var field: MineField = MineField.new()
	field.name = "MineField"
	_world.add_child(field)
	field.setup(AppState.own_player_id(), _player_tank, _team_of_player, _mode != MODE_DM, _send_mine_touch,
		_can_take_bonus, _tank_state_sender.request_mandatory)
	_mine_field = field
	field.apply_recorded(AppState.recorded_mines())


func _send_mine_touch(mine_id: String) -> bool:
	return _send_combat(MSG_MINE_TOUCH, {"mineId": mine_id})


func _on_event_bus_mine_placed(payload: Dictionary) -> void:
	if _mine_field != null:
		var _mine: ProximityMine = _mine_field.apply_placed(payload)


func _on_event_bus_mine_armed(mine_id: String) -> void:
	if _mine_field != null:
		_mine_field.apply_armed(mine_id)


func _on_event_bus_mine_exploded(payload: Dictionary) -> void:
	if _mine_field != null:
		_mine_field.apply_exploded(payload)


func _on_event_bus_mines_removed(payload: Dictionary) -> void:
	if _mine_field != null:
		_mine_field.apply_removed(payload)


## The join snapshot while the field already stands (a team switch inside the battle): redraw from AppState's record.
func _on_event_bus_mine_state(_payload: Dictionary) -> void:
	if _mine_field != null:
		_mine_field.clear()
		_mine_field.apply_recorded(AppState.recorded_mines())


func _on_event_bus_mine_refused(mine_id: String, code: String) -> void:
	if _mine_field != null:
		_mine_field.apply_refused(mine_id, code)


# --- User titles (docs/SUPPLIES_SPEC.md §4.2, §5.3; owner request of 2026-09-24: TankiVerse parity) --------------------


## The roster's `{ name, rank, team }` per player, for the titles: rebuilt on every roster change.
func _refresh_roster_titles() -> void:
	_roster_titles.clear()
	_title_los.clear()
	_title_los_ms.clear()
	for team: String in [TEAM_RED, TEAM_BLUE]:
		var members: Variant = _battle.get(team, [])
		if not (members is Array):
			continue
		for value: Variant in members as Array:
			if not (value is Dictionary):
				continue
			var member: Dictionary = value
			var player_id: String = _read_string(member, "id")
			if player_id.is_empty():
				continue
			var rank_value: Variant = member.get("rank", 0)
			_roster_titles[player_id] = {"name": _read_string(member, "username"),
				"rank": int(rank_value) if (rank_value is int or rank_value is float) else 0,
				"team": "" if _mode == MODE_DM else team,
				# Premium account (owner request of 2026-10-25): the title's premium rank icon.
				"premium": ClassicSkin.is_premium(member),
				# Protection modules (owner request of 2026-10-25): an enemy title's resistance icons, from the loadout's
				# `resistances` ("module_fox:2,…"; left out when the battle's Protection is off).
				"resistances": _loadout_resistances(member.get("loadout"))}


## The module ids of a roster loadout's `resistances` text (TankLoadoutDto, ResistanceModules.parse_loadout); [] for a
## loadout without one.
static func _loadout_resistances(loadout: Variant) -> PackedStringArray:
	if not (loadout is Dictionary):
		return PackedStringArray()
	return ResistanceModules.parse_loadout((loadout as Dictionary).get("resistances"))


## Every frame (online and offline): the other tanks' title rows for BattleUserTitles — `{ id, name, rank, team, anchor,
## position, health, max_health, alive, los }`. `anchor` is the title's point 2 m over the turret mount (Tank.as:1091-1096,
## RemoteTank.get_title_anchor), `position` the body centre the distance rule measures, `los` whether any of the tank's
## six visibility points (Tank.as:1368-1373, RemoteTank.get_visibility_points) is seen from the camera past the map
## (`DefaultUserTitlesRender.as:31-101`). An enemy past the far rule is not ray-tested: it is hidden whatever its line.
func _update_user_titles() -> void:
	if _user_titles == null:
		return
	var camera: Camera3D = get_viewport().get_camera_3d()
	var local_team: String = "" if _mode == MODE_DM else _team
	_title_rows.clear()
	# A spectator's Backslash hides every plate (SpectatorCamera.ACTION_TOGGLE_TITLES).
	if camera != null and (not _spectator or _spectator_titles_shown):
		var space: PhysicsDirectSpaceState3D = _world.get_world_3d().direct_space_state
		var eye: Vector3 = camera.global_position
		var now_ms: int = Time.get_ticks_msec()
		for key: Variant in _remote_tanks:
			var player_id: String = str(key)
			var tank: RemoteTank = _remote_tank(player_id)
			if tank == null or not tank.has_pose() or tank.is_off_field():
				continue
			var info: Dictionary = _roster_titles.get(player_id, {})
			var team: String = str(info.get("team", ""))
			var centre: Vector3 = tank.get_global_transform_interpolated() * Vector3(0.0, tank.get_hull_size().y * 0.5, 0.0)
			var ally: bool = not local_team.is_empty() and team == local_team
			# A spectator sees every plate, through walls too (the reference's SpectatorUserTitlesRender).
			var los: bool = ally or _spectator
			if not los and eye.distance_squared_to(centre) < USER_TITLE_RAY_REACH_METRES * USER_TITLE_RAY_REACH_METRES:
				if now_ms - int(_title_los_ms.get(player_id, -USER_TITLE_RAY_INTERVAL_MS)) >= USER_TITLE_RAY_INTERVAL_MS:
					_title_los[player_id] = _title_line_of_sight(space, eye, tank)
					_title_los_ms[player_id] = now_ms
				los = bool(_title_los[player_id])
			var row_index: int = _title_rows.size()
			if row_index == _title_row_pool.size():
				_title_row_pool.append({})
			var row: Dictionary = _title_row_pool[row_index]
			row["id"] = player_id
			row["name"] = str(info.get("name", ""))
			row["rank"] = int(info.get("rank", 0))
			row["premium"] = bool(info.get("premium", false))
			row["resistances"] = info.get("resistances", PackedStringArray())
			row["team"] = team
			row["anchor"] = tank.get_title_anchor()
			row["position"] = centre
			row["health"] = tank.get_health()
			row["max_health"] = tank.get_max_health()
			row["alive"] = tank.is_alive()
			row["los"] = los
			_title_rows.append(row)
	_user_titles.update_titles(camera, local_team, _title_rows)


## Whether any visibility point of [param tank] is seen from [param eye] past the map's static collision (mask 1).
func _title_line_of_sight(space: PhysicsDirectSpaceState3D, eye: Vector3, tank: RemoteTank) -> bool:
	if space == null:
		return true
	_title_ray_query.from = eye
	_title_ray_query.collision_mask = ObjectiveField.MAP_COLLISION_MASK
	for point: Vector3 in tank.get_visibility_points():
		_title_ray_query.to = point
		if space.intersect_ray(_title_ray_query).is_empty():
			return true
	return false


## A battle_left the player did not ask for (socket drop, server): toast and back to the lobby.
## Not while the player is closing the game: QUIT (and the window's close) call NetClient.disconnect_realtime(), which
## forgets the battle membership and fires this signal itself — no removal to announce, no lobby to build before quit().
func _on_event_bus_battle_left(_battle_id: String) -> void:
	if _is_quitting:
		return
	if _is_leaving:
		_complete_battle_exit()
		return
	_is_leaving = true
	EventBus.toast_requested.emit(tr("BATTLE_LEFT_TOAST"))
	_complete_battle_exit()


# --- Combat (docs/PROTOCOL.md; 00_PORT_SPEC §5.3-§5.5) ------------------------------------------
#
# This screen is the adapter between the weapons, the tanks and the socket, the same job it already
# does for the HUD and the supplies. It knows four things nothing else does: who the local player is,
# who the other players are, which turret is equipped, and how to reach the wire.
#
# Sending (§5.3), all six of them fire-and-forget — `NetClient.send_message()` answers false while
# the socket is not open and the return is ignored, the rule battle.leave already follows. The nine RSC turrets' shot,
# charge, hit, release and aim go through the pose-anchored outbox ([method _send_weapon_report] →
# [method _send_after_pose]): held for the next physics tick and sent right behind a fresh pose, one FIFO, as RSC forces
# an immediate fullMove ahead of every hit report (N-07; `Vegepos.figahe`, `AS/obfuscation/cawutare/Tane.as:63-67`).
# Hammer, vulcan and the striker send straight to the socket, as before (decision 1). A direct hit of an RSC impact
# turret carries the point in the victim's own frame (`localPoint`, WC-1); a teammate and a standing wreck are reported
# like any tank (WC-3, WC-12), and a hit that lands after the local tank's death still goes out — with no pose ahead once
# the dead tank streams none (owner decision r10, WC-10):
#   * `battle.shot`      — the local weapon's own shot_fired. The four held-fire turrets emit it once
#                          per press, so their stream is one shot message and one stop message.
#   * `battle.charge`    — the railgun's press edge (charge_started), one charge before its `battle.shot` (RSC `chargingTimeMsec` 1160 … 1060 ms, `SD:371,417,284,310`).
#   * `battle.hit`       — one message per resolved shot (or per damage tick), see the batch below.
#   * `battle.shot.stop` — the player's release, or the weapon's own (an overheat, an empty pool),
#                          held-fire turrets only, once per press.
#   * `battle.aim`       — shaft's zoom edge.
#   * `battle.heat`      — the vulcan's overheat edge (its pool ran dry with the trigger held / the trigger came up).
# Nothing here sends a damage NUMBER. The client reports who it hit, where and how far; the server
# rolls the damage from its own catalog and tells everybody the result (§5.6). The rolls the weapons
# make locally drive the offline path and the dev checks, and stop at this boundary.
#
# Receiving (§5.5): `weapon_damaged`, `weapon_healed` and `weapon_killed` are applied to whichever
# tank they name — the local one or a [RemoteTank] — through PlayerTank's own health API.
#
# Replaying another player's shot (`battle.shot.fired`, `.stopped`, `battle.aim.changed`, `battle.charge.started`)
# is "Remote tanks" below: those four handlers only route, the tank and its weapon do the showing.
#
# Not in this phase, and not invented here: the tank explosion VFX, mines, critical hits and any SFX
# bus work. A remote tank's position is not part of the combat protocol: it is the pose stream,
# "Remote tanks" below.


## Connects the local weapon's three reports. Called right after [method PlayerTank.setup] built it,
## which is the first moment there is one. It compares against the weapon it last saw rather than
## assuming there is only ever one: a turret swap builds a new [Weapon] node, and the old one's
## connections go with the node PlayerTank frees, so only the new one has to be wired.
func _connect_local_weapon() -> void:
	if offline_preview:
		return
	var weapon: Weapon = _player_tank.get_weapon()
	if weapon == _local_weapon:
		return
	_local_weapon = weapon
	_shaft_weapon = weapon as ShaftWeapon
	_shaft_aiming = false
	_striker_weapon = weapon as StrikerWeapon
	_striker_salvo_target_id = ""
	if weapon == null:
		# No catalog row for this turret: the tank drives and the HUD draws, and this screen simply
		# has nothing to put on the wire. Said out loud, because a battle with a silent gun is
		# otherwise indistinguishable from a broken socket.
		push_warning("BattleScreen: no weapon for turret '%s'; no combat traffic will be sent." % _local_turret_id)
		return
	weapon.shot_fired.connect(_on_weapon_shot_fired)
	weapon.target_hit.connect(_on_weapon_target_hit)
	weapon.damage_dealt.connect(_on_weapon_damage_dealt)
	weapon.released_by_weapon.connect(_on_weapon_released_by_weapon)
	weapon.charge_started.connect(_on_weapon_charge_started)
	if _striker_weapon != null:
		_striker_weapon.lock_changed.connect(_on_striker_lock_changed)
		_striker_weapon.rocket_exploded.connect(_on_striker_rocket_exploded)
	_held_fire_stop_owed = false
	var spinup: SpinupWeapon = weapon as SpinupWeapon
	if spinup != null:
		spinup.overheat_changed.connect(_on_weapon_overheat_changed)


## `battle.shot` (§5.3). The origin is the barrel origin the weapon traced from and the direction its
## gun axis — for a shell (twins, hammer, ricochet) the muzzle and the auto-aimed launch direction, which
## the receivers launch their copy along ([signal Weapon.shot_fired]) — both already in world metres, so
## a receiver can play the flash and launch a shell from them without knowing anything about our turret's pose.
func _on_weapon_shot_fired(origin: Vector3, direction: Vector3, muzzle_index: int) -> void:
	# Kept for the reports that follow: [signal Weapon.damage_dealt] carries no distance, and the
	# barrel origin is what the contract measures one from.
	_shot_origin = origin
	# A held-fire turret emits this once per press: from here on its release is owed to the wire.
	if _is_held_fire_weapon():
		_held_fire_stop_owed = true
	var payload: Dictionary = {
		"turretId": _local_turret_id,
		"modification": _local_turret_modification,
		"muzzle": muzzle_index,
		"origin": _vector_payload(origin),
		"direction": _vector_payload(direction),
		"clientTimeMs": Time.get_ticks_msec(),
	}
	# Shaft says which of its two shots this is (docs/RSC_PORT_SPEC.md §4.9): the server's aim clock runs from the moment
	# the scope opens, so a quick shot released during the 500 ms activation would otherwise be scored as an aimed one.
	if _shaft_weapon != null and is_instance_valid(_shaft_weapon):
		payload["aimed"] = _shaft_weapon.last_shot_aimed()
	# RSC's `fire_dummy` (twins, ricochet, railgun with the hull-centre → barrel-origin segment in the map:
	# `O/samona/Qozyrolej.as:81-87`, `O/kewic/Palina.as:82-87`, `O/zoniseg/Nel.as:276-279`): the server spends the reload
	# and queues no shot, and relays the flag so the copies launch nothing (WC-11). Absent on every other shot.
	if _local_weapon != null and is_instance_valid(_local_weapon) and _local_weapon.last_shot_dummy():
		payload["dummy"] = true
	# The striker's rocket: its own id, and for a salvo's rockets the tank it homes on and its place in the salvo.
	if _striker_weapon != null and is_instance_valid(_striker_weapon):
		var extras: Dictionary = _striker_weapon.rocket_extras()
		if int(extras.get("rocket_id", 0)) > 0:
			payload["rocketId"] = int(extras["rocket_id"])
			var salvo_index: int = int(extras.get("salvo_index", -1))
			if salvo_index >= 0:
				payload["salvoIndex"] = salvo_index
				var target: Node3D = extras.get("target") as Node3D
				var target_id: String = _striker_salvo_target_id
				if target != null and is_instance_valid(target):
					target_id = _victim_player_id(target)
				if salvo_index == 0:
					_striker_salvo_target_id = target_id
				if not target_id.is_empty():
					payload["targetId"] = target_id
	_send_weapon_report(MSG_SHOT, payload)


## Routes one combat report of the local weapon: the nine RSC turrets' through the pose-anchored outbox, right behind a
## fresh pose ([method _send_after_pose]; N-07: RSC dispatches `Vegepos.figahe` → `TankModel.lysi(true)`, an immediate
## fullMove, before its reports, `AS/obfuscation/cawutare/Tane.as:63-67`), one FIFO so a hit never overtakes its shot nor
## an aim edge the aimed shot; hammer, vulcan and the striker straight to the socket, as before (decision 1). The outbox
## flushes after the local tank's death too — with no pose ahead once the dead tank streams none — so the late hit of a
## shot fired alive still goes out (owner decision r10, WC-10).
func _send_weapon_report(message_type: String, payload: Dictionary) -> void:
	if _local_weapon != null and is_instance_valid(_local_weapon) and Weapon.casts_on_weapon_group(_local_weapon.stats):
		_send_after_pose(message_type, payload)
		return
	var _sent: bool = _send_combat(message_type, payload)


## `battle.charge`: the railgun's charge has just started — the reference's `startFireCommand` →
## `battle;start_fire` at the press (client-main RailgunModel.as:288, :292-295). No origin and no direction: every
## other client draws the charge from its own copy of our turret. The shot follows one charge later as `battle.shot`:
## RSC `chargingTimeMsec` 1160 / 1127 / 1093 / 1060 ms (`SD:371,417,284,310`).
func _on_weapon_charge_started(_muzzle_index: int) -> void:
	_send_weapon_report(MSG_CHARGE, {
		"turretId": _local_turret_id,
		"modification": _local_turret_modification,
	})


## `battle.lock` (docs/STRIKER_SPEC.md section 6): the laser took [param target] or let go of it (null). Sent on the
## change only — the weapon debounces a flickering sight — and validated by the server against the poses it holds.
func _on_striker_lock_changed(target: PlayerTank) -> void:
	var target_id: String = ""
	if target != null and is_instance_valid(target):
		target_id = _victim_player_id(target)
		if target_id.is_empty():
			return  # a tank with no roster row is no target the wire can name
	var payload: Dictionary = {"turretId": _local_turret_id, "modification": _local_turret_modification}
	payload["targetId"] = target_id if not target_id.is_empty() else null
	var _sent: bool = _send_combat(MSG_LOCK, payload)


## A striker rocket exploded: its OWN `battle.hit` — never the shared batch below, which merges everything one frame
## reports into one message — carrying the rocket's id, so the server spends exactly that rocket (CombatStriker.cs). The list is
## thunder's: the tank the rocket struck first (nothing when it met the map, then `staticPoint` is the burst), then the splash
## victims with their centre-to-burst distances.
func _on_striker_rocket_exploded(rocket_id: int, hits: Array, ended_on_map: bool, point: Vector3) -> void:
	var targets: Array[Dictionary] = []
	for entry: Variant in hits:
		if not (entry is Dictionary):
			continue
		var report: Dictionary = entry
		var victim: Node3D = report.get("victim") as Node3D
		if victim == null or not is_instance_valid(victim):
			continue
		var player_id: String = _victim_player_id(victim)
		if player_id.is_empty():
			continue
		targets.append({
			"playerId": player_id,
			"point": _vector_payload(report.get("point", point) as Vector3),
			"distance": float(report.get("distance", 0.0)),
			"pierceIndex": 0,
		})
	var payload: Dictionary = {
		"turretId": _local_turret_id,
		"modification": _local_turret_modification,
		"targets": targets,
		"staticPoint": _vector_payload(point) if ended_on_map else null,
		"tickPeriod": null,
		"rocketId": rocket_id,
	}
	var _sent: bool = _send_combat(MSG_HIT, payload)


## One resolved contact of the shot. A contact with no victim is the shot's terminal point on the
## map — `staticPoint`, which is what a receiver drops a crater or a scorch mark at. A contact with
## one is the shot's OWN target: for a hitscan the single victim, for a pierce line the tank the beam
## entered, for thunder the tank the fan chose before the sphere was swept.
func _on_weapon_target_hit(world_point: Vector3, _surface_normal: Vector3, victim: Node3D, distance: float) -> void:
	_open_hit_batch()
	var player_id: String = _victim_player_id(victim)
	if player_id.is_empty():
		# Either the map, or a tank this client has no roster row for — the contract has one slot for
		# "where the shot stopped" and this is it either way.
		_hit_static_point = world_point
		_hit_has_static = true
		return
	if _hit_main_player_id.is_empty():
		_hit_main_player_id = player_id
	var entry: Dictionary = _hit_entry(player_id)
	entry["point"] = _vector_payload(world_point)
	entry["distance"] = _hit_distance(victim, world_point, distance)
	# WC-1: the point in the victim's own frame as this client draws it (RSC `BattleUtils.globalToLocal`), on a direct hit
	# of an RSC impact turret — the victim's client pushes at `T * localPoint` (WC-2).
	var struck: PlayerTank = victim as PlayerTank
	if struck != null and _local_weapon != null and is_instance_valid(_local_weapon) \
			and Weapon.reports_local_point(_local_weapon.stats):
		entry["localPoint"] = _vector_payload(Weapon.local_point_of(struck, world_point))
	# A twins or ricochet shell's own heading at the hit (docs/RSC_PORT_SPEC.md §4.1.4): the knockback follows it, and
	# with several shells in flight the server cannot tell from the hit which shot's direction it was. Hammer's wire is
	# as it was (D3).
	var shells: ProjectileWeapon = _local_weapon as ProjectileWeapon
	if shells != null and shells.stats != null and shells.stats.is_rsc():
		var heading: Vector3 = shells.last_hit_heading()
		if heading.is_finite() and heading.length_squared() > 0.0:
			entry["direction"] = _vector_payload(heading.normalized())
	# A hammer volley is twenty pellets: how many of them this victim took, so the server gives it that share of the row's
	# damage and impulse (docs/PROTOCOL.md `battle.hit` `targets[].pellets`).
	var volley: HammerWeapon = _local_weapon as HammerWeapon
	if volley != null:
		entry["pellets"] = volley.last_hit_pellets()
		var pellet_heading: Vector3 = volley.last_hit_heading()
		if pellet_heading.is_finite() and pellet_heading.length_squared() > 0.0:
			entry["direction"] = _vector_payload(pellet_heading.normalized())


## One victim the shot would take health off. This is what fills `targets[]`: the weapon emits it
## once per victim, in the order the contract wants them — a pierce line front to back, a stream's
## whole cone, one tank for a plain gun. The AMOUNT is not forwarded: the server rolls the damage.
func _on_weapon_damage_dealt(victim: Node3D, _amount: float, world_point: Vector3) -> void:
	_open_hit_batch()
	var player_id: String = _victim_player_id(victim)
	if player_id.is_empty():
		return
	_hit_has_damage = true
	var entry: Dictionary = _hit_entry(player_id)
	if not entry.has("point"):
		# No [signal Weapon.target_hit] for this victim (thunder's splash, a stream's far
		# cone) — the report's own point is the contact, and the distance is measured from the barrel origin the
		# way the auto-aim measures its own (a splash victim's: see [method _hit_distance]).
		entry["point"] = _vector_payload(world_point)
		entry["distance"] = _hit_distance(victim, world_point, _shot_origin.distance_to(world_point))


## The release edge of the fire action: `battle.shot.stop` (§5.3), and only for the four turrets that
## have a release at all (firebird, freeze, isida, vulcan). The press edge sends nothing — the shot
## message went out with [signal Weapon.shot_fired], which those four emit once per activation.
func _on_player_tank_fire_trigger_changed(pressed: bool) -> void:
	if pressed or not _is_held_fire_weapon():
		return
	_send_held_fire_stop()


## The weapon let go by itself — firebird's overheat, freeze's empty pool, isida's spent charge — with
## the key possibly still down: the original sends the server the same release for it as for the key
## (`deactivateWeapon(time, true)` → `stopFireCommand`, client-main FlamethrowerModel.as:152-156,
## :240-250), and without it every other client would go on showing the stream until its own copy's
## gauge, or the player's eventual key-up, ended it.
func _on_weapon_released_by_weapon() -> void:
	if not _is_held_fire_weapon():
		return
	_send_held_fire_stop()


## `battle.shot.stop`, once per press ([member _held_fire_stop_owed]): a weapon that let go by itself and
## the key's later release are one release, and the second of them sends nothing.
func _send_held_fire_stop() -> void:
	if not _held_fire_stop_owed:
		return
	_held_fire_stop_owed = false
	_send_weapon_report(MSG_SHOT_STOP, {"turretId": _local_turret_id})


## `battle.heat`: the vulcan's pool ran dry with the trigger still held (`overheated` true) or the
## trigger came up (false) — the two edges MachineGunModel sends as `start_heat_effect` and
## `stop_heat_effect` (:325-355). The server takes health off for as long as it is on.
func _on_weapon_overheat_changed(overheated: bool) -> void:
	var _sent: bool = _send_combat(MSG_HEAT, {
		"turretId": _local_turret_id,
		"burning": overheated,
	})


## `battle.heat.changed`: paints the named tank red or puts it out. The damage is not this handler's:
## every tick is an ordinary `battle.damaged`, which [method _on_event_bus_weapon_damaged] applies.
func _on_event_bus_weapon_heat_changed(player_id: String, burning: bool) -> void:
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank != null:
		tank.set_burning(burning)


## `battle.aim` (§5.3), polled on the frame clock beside the reload bar because the weapon publishes
## the mode as a state and not as a signal. Sent on the EDGE only: the message means "entered or left
## zoom mode", and `energy` is the same 0..1 scope charge the HUD bar draws
## ([method Weapon.get_indicator], which for shaft is `energy / max_energy`). No aim direction and no refresh while the
## scope is up: RSC draws no laser pointer and relays none (owner decision r8, O-R8).
func _poll_shaft_aim() -> void:
	if _shaft_weapon == null or not is_instance_valid(_shaft_weapon):
		return
	var aiming: bool = _shaft_weapon.scope_active()
	if aiming == _shaft_aiming:
		return
	_shaft_aiming = aiming
	_send_weapon_report(MSG_AIM, {
		"turretId": _local_turret_id,
		"aiming": aiming,
		# Clamped here as well as on the server: §5.3 makes a negative value `invalid_payload`, and a
		# gauge read on the frame a mode changes can sit a hair outside 0..1 (shaft_weapon.gd).
		"energy": clampf(_shaft_weapon.get_indicator(Time.get_ticks_msec()), 0.0, 1.0),
	})


# --- The `battle.hit` batch ---------------------------------------------------------------------


## Starts collecting a shot's reports, if one is not already being collected. The flush is deferred
## to the end of the frame, which is what turns a pierce line's four reports — or thunder's sphere
## plus its main target — into the ONE message the contract defines. Every weapon emits all of one
## tick's reports inside a single `tick()` call, so a frame boundary never splits a shot.
func _open_hit_batch() -> void:
	if _hit_flush_queued:
		return
	_hit_flush_queued = true
	_hit_targets.clear()
	_hit_has_static = false
	_hit_has_damage = false
	_hit_main_player_id = ""
	_flush_hit_batch.call_deferred()


## The entry for [param player_id] in the batch, created on first mention so a victim named by both
## [signal Weapon.target_hit] and [signal Weapon.damage_dealt] appears once.
func _hit_entry(player_id: String) -> Dictionary:
	for entry: Dictionary in _hit_targets:
		if String(entry["playerId"]) == player_id:
			return entry
	var created: Dictionary = {"playerId": player_id}
	_hit_targets.append(created)
	return created


## The `distance` of [param victim]'s entry: [param shot_distance], what the weapon measured, for every family but
## thunder. Its splash victims are held to the sphere itself — the server drops one whose distance from the explosion is
## over the row's `splashDamageRadius` (12 m) and scales the rest by the RSC falloff S(d) (docs/RSC_PORT_SPEC.md §4.5) — so a
## thunder entry carries the victim's centre to [param explosion_point], the measure the weapon's own sphere test used
## ([method SplashWeapon.centre_of]) and not the length of the shot. The main entry's distance is ignored: the server measures
## the shot's own weakening distance itself, from the shot's origin to the explosion.
func _hit_distance(victim: Node3D, explosion_point: Vector3, shot_distance: float) -> float:
	var tank: PlayerTank = victim as PlayerTank
	if tank == null or not _is_splash_weapon():
		return shot_distance
	return SplashWeapon.centre_of(tank).distance_to(explosion_point)


## Sends the batch as one `battle.hit` and empties it.
##
## `pierceIndex` is the position in the finished list, which is what the contract says it carries:
## railgun's and shaft's ordering, front to back, and the position the server applies its per-pierce
## falloff from. For those two (the BEAM family) and no other: nothing else pierces, and a thunder splash
## victim or a stream's second target would be halved for a body the shot never went through, so every
## other family sends 0. One family needs its list reordered first — thunder reports its splash victims
## before its main target (splash_weapon.gd step 4 before step 5, which is the source's own order),
## while the contract says "the main target first then the splash victims". The main target is the
## one [signal Weapon.target_hit] named, so it is moved to the front. For every other family that
## move is a no-op: the entry the fan named is already first.
##
## A tick-period family sends nothing unless a damage report landed in the batch — see
## [member _hit_has_damage]. Every other family sends whatever it has, including a batch that is only
## a `staticPoint`, because a clean miss still tells the server (and through it the other clients)
## where the shot ended.
##
## Called at the end of the frame ([method _open_hit_batch]).
func _flush_hit_batch() -> void:
	_hit_flush_queued = false
	var tick_period: Variant = _tick_period_ms()
	if tick_period != null and not _hit_has_damage:
		return
	if _hit_targets.is_empty() and not _hit_has_static:
		return
	if not _hit_main_player_id.is_empty() and _hit_targets.size() > 1 and _is_splash_weapon():
		for index: int in range(_hit_targets.size()):
			if String(_hit_targets[index]["playerId"]) != _hit_main_player_id:
				continue
			var main: Dictionary = _hit_targets[index]
			_hit_targets.remove_at(index)
			_hit_targets.insert(0, main)
			break
	var pierces: bool = _is_beam_weapon()
	var targets: Array[Dictionary] = []
	for index: int in range(_hit_targets.size()):
		var entry: Dictionary = _hit_targets[index]
		entry["pierceIndex"] = index if pierces else 0
		targets.append(entry)
	var payload: Dictionary = {
		"turretId": _local_turret_id,
		"modification": _local_turret_modification,
		"targets": targets,
		"staticPoint": _vector_payload(_hit_static_point) if _hit_has_static else null,
		"tickPeriod": tick_period,
	}
	# Shaft's word for the shot this hit belongs to (see [method _on_weapon_shot_fired]): the batch is flushed at the end
	# of the frame the shot went off in, so the weapon's last shot is still that one.
	if _shaft_weapon != null and is_instance_valid(_shaft_weapon):
		payload["aimed"] = _shaft_weapon.last_shot_aimed()
	_send_weapon_report(MSG_HIT, payload)
	_hit_targets = []
	_hit_has_static = false
	_hit_has_damage = false
	_hit_main_player_id = ""


## `tickPeriod` for the equipped turret, or null for the families that do not have one
## ([constant TICK_PERIOD_STREAM_MS], [constant TICK_PERIOD_SPINUP_MS]).
func _tick_period_ms() -> Variant:
	if _local_weapon == null or _local_weapon.stats == null:
		return null
	match _local_weapon.stats.family:
		WeaponStats.Family.STREAM, WeaponStats.Family.HEAL:
			return TICK_PERIOD_STREAM_MS
		WeaponStats.Family.SPINUP:
			return TICK_PERIOD_SPINUP_MS
	return null


## The four turrets with a release edge: firebird and freeze (STREAM), isida (HEAL), vulcan (SPINUP)
## — the same four the contract names for `battle.shot.stop`, read off the family so a turret added
## to one of those families is covered without a list to forget.
func _is_held_fire_weapon() -> bool:
	return _tick_period_ms() != null


## Thunder, the one family whose report order [method _flush_hit_batch] fixes.
func _is_splash_weapon() -> bool:
	return _local_weapon != null and _local_weapon.stats != null \
		and _local_weapon.stats.family == WeaponStats.Family.SPLASH


## Railgun and shaft, the one family whose shot goes through bodies and so the one whose entries carry a pierce index.
func _is_beam_weapon() -> bool:
	return _local_weapon != null and _local_weapon.stats != null \
		and _local_weapon.stats.family == WeaponStats.Family.BEAM


# --- Remote tanks (00_PORT_SPEC §5.4; gap G-11; docs/BATTLE_SPEC.md §4.7) -----------------------


## One [RemoteTank] per roster row that is not ours: built when a player appears, freed when they
## leave, re-teamed when the roster moves them, rebuilt when the roster publishes a different look for
## them. Called when the map is up and again on every `battle.upserted` for this battle, which is the
## only event a join or a leave arrives on. A tank that is dying ([method _is_dying]) plays its death out
## first: one that leaves is let go of by [method _let_go_of_remote_tank], one with a new look is rebuilt
## once its death is over.
##
## A tank is NOT placed here. Where it stands comes from its owner's `battle.tank.state` stream
## ([method _on_event_bus_tank_state_received]); until the first state arrives the tank is hidden. The
## roster-order slot on a spawn marker that used to stand in for it is gone, because it put every
## other player on a marker that was not theirs.
func _sync_remote_tanks() -> void:
	if offline_preview or not is_instance_valid(_world):
		return
	_apply_local_team()
	var own_id: String = AppState.own_player_id()
	var rows: Array[Dictionary] = AppState.battle_roster(AppState.current_battle_id)
	var wanted: Dictionary = {}
	# Two passes (perf pass, research perf.md C1): the first reads every row and starts decoding, on worker threads,
	# the parts of each tank this sync will build (TankModel.prepare), so a join's hull, turret and colour map — and
	# several joins' — decode side by side instead of one after the other in this frame; the second pass is the sync
	# itself, unchanged, and each build takes (or waits for) what was prepared.
	var plans: Array[Dictionary] = []
	for row: Dictionary in rows:
		var row_id: String = _read_string(row, "id")
		if row_id.is_empty() or row_id == own_id:
			continue
		var row_look: Dictionary = _roster_look(row_id, row)
		var row_signature: String = _look_signature(row_look)
		var built: RemoteTank = _remote_tank(row_id)
		var parts_ready: bool = true
		if built == null or (not _equipment_rebuilds.has(row_id)
				and String(_remote_signatures.get(row_id, "")) != row_signature):
			parts_ready = _prepare_look(row_look)
		plans.append({"row": row, "look": row_look, "signature": row_signature, "ready": parts_ready})
	for plan: Dictionary in plans:
		var row: Dictionary = plan["row"]
		var player_id: String = _read_string(row, "id")
		# The roster bucket is where the server keeps a player; it is a TEAM only outside deathmatch
		# (the same rule _refresh_texts() applies to our own). In DM every tank is everybody's enemy,
		# which is exactly what an empty team means to the auto-aim (WeaponTargetSystem).
		var team: String = "" if _mode == MODE_DM else _read_string(row, "team")
		wanted[player_id] = true
		var look: Dictionary = plan["look"]
		var signature: String = plan["signature"]
		var existing: RemoteTank = _remote_tank(player_id)
		if existing != null:
			existing.set_team(team)
			# Garage in battle: a tank waiting for its re-creation after an equipment change is rebuilt ONCE, by
			# _run_equipment_rebuild(), after its explosion — never here by the roster that follows the change.
			if _equipment_rebuilds.has(player_id):
				continue
			if String(_remote_signatures.get(player_id, "")) == signature:
				continue
			if _is_dying(existing):
				_looks_after_death[player_id] = true
				continue
			# The roster now publishes a look this tank was not built from — the catalog arrived after
			# the tank did, or the player was re-published with another loadout. A model cannot be
			# edited in place, so the tank is replaced — and its whole pose stream and step clock go
			# with it, so the successor carries on from the pose the old one was DRAWN at. Handing over
			# only the newest state would put it a render delay and the path's latency ahead of that
			# (about a metre at 10 m/s) and make it stand still until the render clock caught up.
			var carried: TankSnapshotBuffer = existing.get_pose_buffer()
			var carried_clock: PhysicsStepClock = existing.get_step_clock()
			# Out of the tree at once and freed later, so the successor takes over the node name.
			if existing.get_parent() != null:
				existing.get_parent().remove_child(existing)
			existing.queue_free()
			_remote_tanks.erase(player_id)
			_remote_signatures.erase(player_id)
			_add_remote_tank(player_id, team, look, signature, carried, carried_clock)
			continue
		# A player who joined during play: built once its parts are ready (_deferred_builds), not on this frame.
		if is_spawned and not bool(plan["ready"]):
			var waiting: Dictionary = _deferred_builds.get(player_id, {})
			_deferred_builds[player_id] = {"team": team, "look": look, "signature": signature,
				"frames": int(waiting.get("frames", 0))}
			continue
		_deferred_builds.erase(player_id)
		_add_remote_tank(player_id, team, look, signature)
	# keys() is a copy, so erasing inside the loop is safe.
	for player_id: String in _deferred_builds.keys():
		if not wanted.has(player_id):
			_deferred_builds.erase(player_id)
	for player_id: String in _remote_tanks.keys():
		if wanted.has(player_id):
			continue
		var leaving: RemoteTank = _remote_tank(player_id)
		if leaving != null:
			_let_go_of_remote_tank(leaving)
		_remote_tanks.erase(player_id)
		_remote_signatures.erase(player_id)
		_looks_after_death.erase(player_id)
		_spawn_loadouts.erase(player_id)
	_forget_pending_off_roster(wanted)
	_refresh_contact_tanks()


## True while [param tank] is dying on this screen: killed after it was drawn, its explosion or its corpse (RSC's
## [constant PlayerTank.CORPSE_SECONDS] 3 s, fading over its last 0.5 s) still to come ([method PlayerTank.is_off_field]
## is the end of it).
static func _is_dying(tank: RemoteTank) -> bool:
	return tank.has_pose() and tank.is_dead() and not tank.is_off_field()


## The tank of a player who left the roster: freed — unless it is dying, when it only leaves the bookkeeping (the caller
## erases it) and joins [member _leaving_tanks] to play its death out. Renamed first, so the player's id, should it come
## back, builds its own `RemoteTank_<id>` beside the corpse.
func _let_go_of_remote_tank(tank: RemoteTank) -> void:
	if not _is_dying(tank):
		tank.queue_free()
		return
	tank.name = "LeavingTank_%d" % tank.get_instance_id()
	_leaving_tanks.append(tank)


## Every frame while there is one: frees each leaving tank whose death is over (or that is somehow alive again), and syncs
## the roster again once a tank whose new look waited ([member _looks_after_death]) is no longer dying.
func _advance_dying_tanks() -> void:
	for index: int in range(_leaving_tanks.size() - 1, -1, -1):
		var value: Variant = _leaving_tanks[index]
		if is_instance_valid(value) and _is_dying(value as RemoteTank):
			continue
		_leaving_tanks.remove_at(index)
		if is_instance_valid(value):
			(value as RemoteTank).queue_free()
	var resync: bool = false
	for player_id: String in _looks_after_death.keys():
		var tank: RemoteTank = _remote_tank(player_id)
		if tank == null or not _is_dying(tank):
			_looks_after_death.erase(player_id)
			resync = true
	if resync:
		_sync_remote_tanks()


## The ids of every other player on this battle's roster, as a set.
func _roster_others() -> Dictionary:
	var own_id: String = AppState.own_player_id()
	var others: Dictionary = {}
	for row: Dictionary in AppState.battle_roster(AppState.current_battle_id):
		var player_id: String = _read_string(row, "id")
		if not player_id.is_empty() and player_id != own_id:
			others[player_id] = true
	return others


## A player who is not on the roster [param wanted] has no tank to hand a waiting stream to, now or
## later: a player who left while this client was still loading must not come back as a tank standing
## where they used to be the moment the map is up.
func _forget_pending_off_roster(wanted: Dictionary) -> void:
	# keys() is a copy, so erasing inside the loop is safe.
	for player_id: String in _pending_states.keys():
		if not wanted.has(player_id):
			_pending_states.erase(player_id)
	for player_id: String in AppState.combat_states.keys():
		if player_id != AppState.own_player_id() and not wanted.has(player_id):
			AppState.combat_states.erase(player_id)
	# Supplies UI fix pass (supplies_review_ui finding 1): a leaver's effects and title go with it, as the reference's
	# UserTitle goes with its Tank (Tank.as `_title`). The server's Forget sends no `battle.effect.ended`
	# (SUPPLIES_SPEC §3.8), so nothing else clears them, and a rejoin would show the old indicators, blinking. This runs
	# while loading too, so a snapshot effect of a player who left meanwhile is never replayed onto a title.
	for player_id: String in AppState.battle_effects.keys():
		if player_id != AppState.own_player_id() and not wanted.has(player_id):
			AppState.clear_effects(player_id)
	if _user_titles != null:
		_user_titles.forget_absent(wanted)


## Starts decoding, on worker threads, whatever part of [param look] (see [method _tank_look]) is not cached yet
## (TankModel.prepare; perf pass, research perf.md C1); true when all of it is. Online only: an offline screen (the
## tools) builds exactly as before, and only the online exit (_exit_tree → MapLoader.clear_asset_cache) collects
## what a preparation left.
func _prepare_look(look: Dictionary) -> bool:
	if offline_preview:
		return false
	# The weapon's art too, during play: a turret this session has not built yet decodes its sprite sheets in the build
	# otherwise (WeaponAssets.prefetch_turret, from the stats PlayerTank._build_weapon builds from). Not behind the
	# loading overlay, where a build costs no visible frame and the folder-wide prefetch would only hold images the
	# weapons do not ask for (26 MB of them for a TDM of 8, scratchpad pcb_probe prefetch_left).
	var turret_id: String = String(look["turret_id"])
	if is_spawned and WeaponCatalog.has_weapon(turret_id):
		var stats: WeaponStats = WeaponCatalog.stats_for(turret_id, int(look["turret_modification"]))
		WeaponAssets.prefetch_turret(stats.asset_id, stats.art_modification)
		# And its shot effect's sheets (ShotEffects, res://assets/shot_effects_2019/), which the weapon reads as it fires
		# or hits: one this session has not drawn yet decoded in that frame otherwise (the striker's 2048 x 1024 explosion,
		# 31 ms in a physics step, Phase 2 stage 2B).
		WeaponAssets.prefetch_files(ShotEffects.asset_paths(turret_id, str(look.get("shot_effect", ""))))
	return _look_parts_ready(look)


## TankModel.prepare() for [param look]: starts whatever part is neither built nor being built; true when every part is
## built and collected (a build then waits for nothing).
static func _look_parts_ready(look: Dictionary) -> bool:
	return TankModel.prepare(String(look["hull_id"]), String(look["turret_id"]), look["paint"],
		int(look["hull_modification"]), int(look["turret_modification"]), String(look["paint_id"]),
		String(look["hull_skin"]), String(look["turret_skin"]))


## One tank of [member _deferred_builds] a frame: the first whose parts are all ready, or that has waited
## [constant DEFERRED_BUILD_MAX_FRAMES] frames.
func _advance_deferred_builds() -> void:
	var due: String = ""
	for key: Variant in _deferred_builds:
		var entry: Dictionary = _deferred_builds[key]
		entry["frames"] = int(entry["frames"]) + 1
		if due.is_empty() and (int(entry["frames"]) >= DEFERRED_BUILD_MAX_FRAMES or _look_parts_ready(entry["look"])):
			due = String(key)
	if not due.is_empty():
		_build_deferred(due)


## Builds the tank [member _deferred_builds] holds for [param player_id] now; nothing when none waits.
func _build_deferred(player_id: String) -> void:
	var entry: Dictionary = _deferred_builds.get(player_id, {})
	if entry.is_empty():
		return
	_deferred_builds.erase(player_id)
	if _remote_tank(player_id) == null:
		_add_remote_tank(player_id, String(entry["team"]), entry["look"], String(entry["signature"]))


## Every loadout on the roster, ours included, through [method _prepare_look]: called as the map load starts, so the
## tanks built after it find their parts decoded.
func _prepare_roster_looks() -> void:
	var own_id: String = AppState.own_player_id()
	_prepare_look(_local_loadout())
	for row: Dictionary in AppState.battle_roster(AppState.current_battle_id):
		var player_id: String = _read_string(row, "id")
		if not player_id.is_empty() and player_id != own_id:
			_prepare_look(_remote_look(row))


## The turret ids [method WeaponWarmup.prepare] and [method WeaponWarmup.warm] take: ours first, the roster's, then every
## other turret this build has (WeaponCatalog.turret_ids()), each once (docs/WEAPONS_SPEC.md §4.3 "Warm-up"). The others
## because a player who joins mid-battle may bring a turret nobody had at the load, and its first shot was then the frame
## that built and compiled its effects' materials (the striker's: 44-46 ms on Vulkan, 27-28 ms on OpenGL on the RTX 3070
## test PC; Phase 2 stage 2B). The warm-up draws them on blank textures; isida's beam alone has art of its own, its pack.
func _warm_turret_ids() -> PackedStringArray:
	var own_id: String = AppState.own_player_id()
	var turret_ids: PackedStringArray = PackedStringArray([String(_local_loadout()["turret_id"])])
	for row: Dictionary in AppState.battle_roster(AppState.current_battle_id):
		var player_id: String = _read_string(row, "id")
		if player_id.is_empty() or player_id == own_id:
			continue
		var turret_id: String = String(_remote_look(row)["turret_id"])
		if not turret_ids.has(turret_id):
			turret_ids.append(turret_id)
	for turret_id: String in WeaponCatalog.turret_ids():
		if not turret_ids.has(turret_id):
			turret_ids.append(turret_id)
	return turret_ids


## Builds one remote tank dressed from [param look] (see [method _tank_look]) and gives it the pose
## stream it continues: [param stream] and [param clock] — a replaced tank's, when the tank is rebuilt —
## or else the stream that arrived for its player before it existed, if any.
##
## The look is the loadout the server published on the roster row (docs/PROTOCOL.md
## "PlayerRef.loadout"); [constant RemoteTank.DEFAULT_HULL_ID] / [constant RemoteTank.DEFAULT_TURRET_ID]
## stand in only for a row that carries none. The stats come out of the same catalog the local tank's
## do, so the hull box a weapon hits is that player's real hull and not a guess.
func _add_remote_tank(player_id: String, team: String, look: Dictionary, signature: String,
		stream: TankSnapshotBuffer = null, clock: PhysicsStepClock = null) -> void:
	var tank: RemoteTank = RemoteTank.create(player_id, team)
	if tank == null:
		return
	# Who a carrier is on this screen (docs/RSC_PORT_SPEC.md §6.2 R6): a tank that rides another is drawn on that tank —
	# the local one when the carrier is this player, the remote copy of anybody else. Before the stream is adopted
	# below, so a tank that appears riding is put down on its carrier at once.
	tank.carrier_lookup = _tank_for_player
	_world.add_child(tank)
	tank.set_meta(&"shot_effect_id", look.get("shot_effect", ""))
	tank.setup_remote(String(look["hull_id"]), String(look["turret_id"]), look["paint"],
		look["hull_stats"], look["turret_stats"],
		int(look["hull_modification"]), int(look["turret_modification"]), String(look["paint_id"]),
		String(look["hull_skin"]), String(look["turret_skin"]))
	tank.set_gravity_strength(_player_tank.get_gravity_strength())
	_remote_tanks[player_id] = tank
	tank.authoritative_respawn = true
	_remote_signatures[player_id] = signature
	var carried: TankSnapshotBuffer = stream
	if carried == null:
		carried = _pending_states.get(player_id) as TankSnapshotBuffer
	_pending_states.erase(player_id)
	if carried != null:
		tank.adopt_pose_stream(carried, clock)
	_on_event_bus_combat_state_updated(AppState.combat_state(player_id))
	_refresh_contact_tanks()
	# A tank built (or rebuilt) for the carrier of our flag is the auto-aim's carrier from its first frame.
	_apply_flag_carriers()


## Hands the local tank every remote tank of the battle as the tanks its contact pass resolves against
## ([method PlayerTank.set_contact_tanks]; docs/PHYSICS_SPEC.md "Tank-versus-tank contact"). Called whenever the roster
## builds or frees a remote tank; a tank freed meanwhile is skipped by the pass itself.
func _refresh_contact_tanks() -> void:
	if _player_tank == null or not is_instance_valid(_player_tank):
		return
	var tanks: Array[PlayerTank] = []
	for key: Variant in _remote_tanks:
		var tank: RemoteTank = _remote_tank(String(key))
		if tank != null and not tank.is_queued_for_deletion():
			tanks.append(tank)
	_player_tank.set_contact_tanks(tanks)


## Puts the LOCAL tank on its team the way [method RemoteTank.set_team] puts every other tank on
## theirs: the same `team` meta, which is the whole of the client's team model (00_PORT_SPEC G-11) and
## what [HealWeapon.team_of] and the pierce fan read. Until now only the other tanks had it, so a
## REPLAYED isida on a remote healer — which asks "is this victim on my team?" of the local tank too —
## saw a team-mate as an enemy and drew its damage beam at him. The same meta also makes the local
## railgun and shaft score a team-mate 0 and the local isida heal one (the rules the weapons were
## written to), which they could not before. In deathmatch there are no teams: the meta is removed,
## not set to "" ([method RemoteTank.set_team] explains why). Whose flag counts for the auto-aim's carrier
## follows the team, so the carrier marks are taken again ([method _apply_flag_carriers]).
func _apply_local_team() -> void:
	if _player_tank == null or not is_instance_valid(_player_tank):
		return
	var team: String = "" if _mode == MODE_DM else _team
	if team.is_empty():
		if _player_tank.has_meta(RemoteTank.TEAM_META):
			_player_tank.remove_meta(RemoteTank.TEAM_META)
	else:
		_player_tank.set_meta(RemoteTank.TEAM_META, team)
	_apply_flag_carriers()


## RSC's CTF evaluators' carrier: when a flag of the LOCAL tank's team gets a carrier, `nir` hands that carrier's body to
## every CTF target evaluator (`O/mujusaqim/Linizujim.as:757-765` → `naca`, `:784-791` → `siga`), and `naca(null)` clears
## it when that flag is dropped or returned (`:387`, `:548`). Here: the tank carrying the local team's flag, as the
## objectives snapshot names it ([method ObjectiveField.get_flag]), gets [constant WeaponTargetSystem.FLAG_CARRIER_META]
## true and every other tank — ours included — false; outside CTF nobody is a carrier. The evaluators that read it:
## the common +5 (`O/mujusaqim/Lib.as:13,34-44`), railgun's 10 (`O/mujusaqim/Nodof.as:21-37`), ricochet's +3
## (`O/fatik/Kadiwitu.as:12,33-46`). Called on every snapshot, for every tank built, and when our team is set.
func _apply_flag_carriers() -> void:
	var carrier_id: String = ""
	if _mode == "CTF" and not _team.is_empty() and _objective_field != null:
		var own: Dictionary = _objective_field.get_flag(_team)
		if String(own.get("state", "")) == "carried":
			carrier_id = String(own.get("carrier", ""))
	if _player_tank != null and is_instance_valid(_player_tank):
		_player_tank.set_meta(WeaponTargetSystem.FLAG_CARRIER_META,
			not carrier_id.is_empty() and carrier_id == AppState.own_player_id())
	for key: Variant in _remote_tanks:
		var tank: RemoteTank = _remote_tank(String(key))
		if tank != null:
			tank.set_meta(WeaponTargetSystem.FLAG_CARRIER_META, not carrier_id.is_empty() and String(key) == carrier_id)


## `battle.shot.fired` (docs/PROTOCOL.md): a tank fired. To that player's [RemoteTank], where it is
## queued for the pose stream's render delay and then replayed by the tank's weapon
## ([method RemoteTank.schedule_replay_shot]). Nothing for our own id — the server echoes the shot to
## its sender and the local weapon has already played it, so a replay would fire it twice — and nothing
## for a player with no tank yet, a turret or modification that is not the one that tank was built
## with, a tank that is dead or not yet placed (all decided by the tank).
##
## A striker's rocket arrives on [signal EventBus.weapon_rocket_fired] with [param extras] (`rocket_id`, `target_id`,
## `salvo_index`); every other turret's shot on [signal EventBus.weapon_shot_fired], whose extras carry only RSC's
## `dummy` (WC-11).
func _on_event_bus_weapon_shot_fired(player_id: String, turret_id: String, modification: int,
		muzzle: int, origin: Vector3, direction: Vector3, extras: Dictionary = {}) -> void:
	var tank: RemoteTank = _replay_target(player_id)
	if tank == null:
		return
	# A striker's rocket: the tank its `targetId` names, resolved here (the copy has no roster) — the local tank included,
	# which is a target like any other.
	var replay_extras: Dictionary = {}
	if extras.has("rocket_id"):
		replay_extras = {
			"rocket_id": int(extras.get("rocket_id", 0)),
			"salvo_index": int(extras.get("salvo_index", -1)),
			"target": _tank_for_player(String(extras.get("target_id", ""))),
		}
	# RSC's `fire_dummy`: the copy shows the shot and launches nothing (`AS/BattleController.as:1709-1731`).
	if bool(extras.get("dummy", false)):
		replay_extras["dummy"] = true
	var _accepted: bool = tank.schedule_replay_shot(turret_id, modification, muzzle, origin, direction,
		TankSnapshotBuffer.RENDER_DELAY_MS, replay_extras)


## `battle.lock.changed`: a striker's owner took a target in its laser or let go of it (docs/STRIKER_SPEC.md section 6):
## the beam from that tank's `laser` marker to the target, behind the same render delay as the shots.
func _on_event_bus_weapon_lock_changed(player_id: String, turret_id: String, target_id: String) -> void:
	var tank: RemoteTank = _replay_target(player_id)
	if tank == null:
		return
	var target: PlayerTank = _tank_for_player(target_id) if not target_id.is_empty() else null
	var _accepted: bool = tank.schedule_replay_lock(turret_id, target)


## `battle.shot.stopped`: the owner released a held weapon. Same routing and same render delay as the
## press it ends, so the two keep their order.
func _on_event_bus_weapon_shot_stopped(player_id: String, turret_id: String) -> void:
	var tank: RemoteTank = _replay_target(player_id)
	if tank == null:
		return
	var _accepted: bool = tank.schedule_replay_stop(turret_id)


## `battle.aim.changed`: a shaft's owner entered or left the zoom mode — the zoom loop on that tank's
## turret (`RemoteShaftWeapon.startManualTargeting`), nothing on our own camera or reticle (the local
## shaft's mode is its own weapon's, and our own id is skipped).
func _on_event_bus_weapon_aim_changed(player_id: String, aiming: bool) -> void:
	var tank: RemoteTank = _replay_target(player_id)
	if tank == null:
		return
	var _accepted: bool = tank.schedule_replay_aim(aiming)


## `battle.charge.started`: a railgun's owner pressed and its charge began — the charge glow, its light and the
## charge-and-bang sample on that player's [RemoteTank] (the reference's remote `startFire`, client-main
## RailgunModel.as:97-137), queued behind the same render delay as the shot that follows it
## ([method RemoteTank.schedule_replay_charge]). Our own echo is skipped — the local weapon already shows it.
func _on_event_bus_weapon_charge_started(player_id: String, turret_id: String, modification: int) -> void:
	var tank: RemoteTank = _replay_target(player_id)
	if tank == null:
		return
	var _accepted: bool = tank.schedule_replay_charge(turret_id, modification)


## The tank a replayed combat message is about: the [RemoteTank] of [param player_id], or null for our
## own id (skipped even if a tank were somehow registered under it), for an empty id, and for a player
## this client has built no tank for.
func _replay_target(player_id: String) -> RemoteTank:
	if player_id.is_empty() or player_id == AppState.own_player_id():
		return null
	return _remote_tank(player_id)


## `battle.tank.state` about somebody else (docs/PROTOCOL.md): to that player's [RemoteTank], or, while
## there is none yet, into that player's waiting stream in [member _pending_states] — a
## [TankSnapshotBuffer] like the tank's own, so a late-join copy a relay delivered after a newer live
## state is refused by the same rule, and a sender that restarted is taken by the same rule. The table is
## capped at [constant MAX_PENDING_STATES] players.
func _on_event_bus_tank_state_received(player_id: String, snapshot: TankSnapshot) -> void:
	if player_id.is_empty() or snapshot == null or player_id == AppState.own_player_id():
		return
	var tank: RemoteTank = _remote_tank(player_id)
	if tank != null:
		tank.push_snapshot(snapshot)
		return
	var waiting: TankSnapshotBuffer = _pending_states.get(player_id) as TankSnapshotBuffer
	if waiting == null:
		if _pending_states.size() >= MAX_PENDING_STATES:
			return
		waiting = TankSnapshotBuffer.new()
		_pending_states[player_id] = waiting
	var _kept: bool = waiting.push(snapshot, float(snapshot.arrival_ms))


## The local tank's pose stream, once per physics tick (docs/PROTOCOL.md "battle.tank.state"): reads the
## tank into [member _local_state] and lets [member _tank_state_sender] decide whether it goes out.
##
## In the physics callback and not on a Timer, because a Timer fires on idle frames — which are not
## aligned to a physics state and can send the same one twice or skip one — and because the tank's
## transform and velocities read here are the ones its own `_integrate_forces` just produced. The
## respawn is not a signal this waits for: the sender compares the incarnation
## ([method PlayerTank.get_respawn_count]) on every tick, which also catches the kill-height respawn
## that emits no `respawned`.
func _physics_process(_delta: float) -> void:
	_poll_tank_state()
	# The reports judged against the pose go out right behind it (N-07; [method _send_after_pose]).
	if not _pose_outbox.is_empty():
		_flush_pose_outbox()
	# Gold box takes go out after the pose they are checked against (the reference's mandatoryUpdate() then
	# attempt_to_take_bonus, BattlefieldModel.as:486-505).
	if _server_bonus_field != null:
		_server_bonus_field.flush_takes()
	# Supplies port (docs/SUPPLIES_SPEC.md §4.2, §4.4): the supply uses and the mine touches, likewise after the pose.
	if not _pending_supply_uses.is_empty():
		_flush_supply_uses()
	if _mine_field != null:
		_mine_field.flush_touches()


## One tick of the pose stream: nothing while the gates are shut (offline preview, not placed yet,
## being left, no battle, no socket — [method TankStateSender.gates_open]), otherwise the sender's
## verdict on the local tank's state. Also called once by hand right after the tank is placed
## ([param from_idle] true), so the first state (`snap = true`) leaves before the first tick does.
##
## The tick a state belongs to is `Engine.get_physics_frames()`, which the engine has already advanced
## when a tick's `_physics_process` runs (measured, Godot 4.7.2). On an idle frame the same count names
## the tick that has just been simulated, and the state read there is the one the NEXT tick's
## `_physics_process` would read — so the idle call is stamped as that next tick, one step on.
func _poll_tank_state(from_idle: bool = false) -> void:
	var tick: int = Engine.get_physics_frames() + (1 if from_idle else 0)
	# A tank that is off the field — before its first spawn, after a round restart, and once its corpse has faded out —
	# has no pose to publish (the reference stops its corrections at prepare_to_spawn, TankModel.as:727); the first
	# state after the next battle.respawned carries the new incarnation and is a snap.
	var off_field: bool = _player_tank != null and is_instance_valid(_player_tank) and _player_tank.is_off_field()
	if off_field or not TankStateSender.gates_open(offline_preview, is_spawned, _is_leaving,
			AppState.current_battle_id, NetClient.is_realtime_connected()):
		# Nothing to send, but the physics clock `sentMs` counts is fed on every tick all the same, so it
		# has settled by the time the first state is stamped (TankStateSender.observe_tick).
		if not offline_preview and not from_idle:
			_tank_state_sender.observe_tick(tick, Time.get_ticks_msec())
		return
	if _player_tank == null or not is_instance_valid(_player_tank):
		return
	_read_local_state()
	var payload: Dictionary = _tank_state_sender.poll(tick, Time.get_ticks_msec(), _local_state)
	if payload.is_empty():
		return
	if not NetClient.send_message(MSG_TANK_STATE, payload):
		# The state did not go out, so the receivers' picture is older than the sender thinks:
		# the next one is a full teleport rather than a delta from something nobody received.
		_tank_state_sender.request_snap()


## Queues [param message_type] / [param payload] for the next physics tick, right after the pose poll, with a mandatory
## pose ahead of it (RSC `Vegepos.figahe` → an immediate fullMove before the report; [member _pose_outbox]).
## A tank with no pose to stream (dead, off the field) sends the report alone, as RSC has no pose rule for a dead shooter.
func _send_after_pose(message_type: String, payload: Dictionary) -> void:
	if offline_preview:
		return
	_pose_outbox.append({"type": message_type, "payload": payload})
	_tank_state_sender.request_mandatory()


## Sends what [method _send_after_pose] queued, in order, right after this tick's pose poll; nothing once the screen is
## being left (a message after `battle.leave` would draw an `error` envelope).
func _flush_pose_outbox() -> void:
	var queued: Array[Dictionary] = _pose_outbox
	_pose_outbox = []
	if _is_leaving:
		return
	for entry: Dictionary in queued:
		_send_combat(String(entry["type"]), entry["payload"])


## The local tank as the wire describes it. The orientation is the hull's global basis, which the
## suspension keeps orthonormal; `orthonormalized()` is only the belt to that brace, because a
## quaternion built from a skewed basis is not a rotation and the server rejects a length outside
## [0.5, 2.0].
func _read_local_state() -> void:
	var control: Vector2i = _player_tank.get_control_state()
	_local_state.incarnation = _player_tank.get_respawn_count()
	_local_state.origin = _player_tank.global_position
	_local_state.orientation = _player_tank.global_basis.orthonormalized().get_rotation_quaternion()
	_local_state.linear_velocity = _player_tank.linear_velocity
	_local_state.angular_velocity = _player_tank.angular_velocity
	_local_state.turret_yaw = _player_tank.get_turret_yaw()
	_local_state.turret_rate = _player_tank.get_turret_yaw_rate()
	_local_state.throttle = control.x
	_local_state.steer = control.y
	# The tank it rides, and its pose on it (docs/RSC_PORT_SPEC.md §6.2 R6); none on the map.
	_player_tank.write_carrier_state(_local_state)


# --- Objectives + round end (docs/OBJECTIVE_MODES.md; owner request of 2026-09-24: TankiVerse parity, DECISIONS O1-O8) --
#
# The reference's HUD for every mode is the bottom-right cluster — the score field, the fields frame (fund, limit, time),
# and in CP the key-point panel — plus the centre lines, the battle log and, when a round ends, the results table
# (client-main StatisticsModel.as, FieldStatistics.as, TableStatistics.as). There is no panel at the top: the invented
# ObjectiveHud (title bar, point bars, drop button, "contested" label) is gone (decision O1). The F key still drops the flag.


## The round HUD pieces, under %Hud so they hide with it: the CP screen markers just under the score field, the fields frame
## and the key-point panel just over it, and the results table on top of everything. Built once, for every mode; the
## mode-specific ones stay empty outside CP.
func _install_round_hud() -> void:
	var score_index: int = %FieldScore.get_index()
	_key_point_markers = BattleKeyPointMarkers.new()
	_key_point_markers.name = "KeyPointMarkers"
	_hud.add_child(_key_point_markers)
	_hud.move_child(_key_point_markers, score_index)
	_field_limits = BattleFieldLimits.new()
	_field_limits.name = "FieldLimits"
	_hud.add_child(_field_limits)
	_hud.move_child(_field_limits, %FieldScore.get_index() + 1)
	_field_limits.bind_score_field(%FieldScore)
	# The FPS / Ping frame left of the fields frame (or of the score field when the battle has no limits), always shown
	# (owner request of 2026-09-26), raised above the frame where it would crowd the supply bar; the CP key-point panel
	# lines up with it.
	_field_net_stats = BattleFieldNetStats.new()
	_field_net_stats.name = "FieldNetStats"
	_hud.add_child(_field_net_stats)
	_hud.move_child(_field_net_stats, _field_limits.get_index() + 1)
	_field_net_stats.bind(_field_limits, %FieldScore, _supply_bar)
	_key_points_panel = BattleKeyPointsPanel.new()
	_key_points_panel.name = "KeyPointsPanel"
	_hud.add_child(_key_points_panel)
	_hud.move_child(_key_points_panel, _field_net_stats.get_index() + 1)
	_key_points_panel.bind(_field_limits, %FieldScore, _supply_bar, _field_net_stats)
	_battle_results = BattleResults.new()
	_battle_results.name = "BattleResults"
	_hud.add_child(_battle_results)
	_battle_results.exit_requested.connect(_on_battle_results_exit_requested)


## Build the presentation layer for server-owned objectives once the battle map is ready, and replay what arrived while it
## loaded: the round (every mode), the CTF / CP snapshot, and the results table of a round that is over.
func _install_objectives() -> void:
	var round_limit: int = int(_battle.get("scoreLimit", 0))
	var round_time: int = int(_battle.get("timeLimitSeconds", 0))
	if not AppState.round_state.is_empty():
		round_limit = int(AppState.round_state.get("scoreLimit", round_limit))
		round_time = int(AppState.round_state.get("timeLimitSec", round_time))
	_field_limits.configure(_mode, round_limit, round_time)
	if _mode in ["CTF", "CP"]:
		_objective_field = ObjectiveField.new()
		_objective_field.name = "ObjectiveField"
		%World.add_child(_objective_field)
		_objective_field.setup(_tank_for_player, _team_of_player, AppState.own_player_id(), _team, _player_tank, _mode)
		_objective_field.flag_touched.connect(_on_objective_field_flag_touched)
		if _mode == MODE_CP:
			# The panel and the markers draw the sprite's own per-frame fill (KeyPointHUDIndicator / KeyPointMarker read
			# the point's clientProgress; CP visuals, owner request of 2026-09-24).
			_key_points_panel.set_progress_source(_objective_field.display_progress)
			_key_point_markers.set_progress_source(_objective_field.display_progress)
		if not AppState.objective_state.is_empty():
			_on_objectives_updated(AppState.objective_state)
	if not AppState.round_state.is_empty():
		_on_event_bus_round_state_updated(AppState.round_state)
	if not AppState.battle_results.is_empty():
		_on_event_bus_battle_finished(AppState.battle_results)


## The battle with the round's own team scores (`battle.round.state`: TDM kills, CTF captures, CP points) for the score
## field; without a round state yet, the objectives snapshot's (CTF / CP) or nothing (TDM falls back to the kills).
func _battle_with_scores(battle: Dictionary = {}) -> Dictionary:
	var result: Dictionary = (_battle if battle.is_empty() else battle).duplicate()
	if _mode != MODE_DM and not AppState.round_state.is_empty():
		result["redScore"] = AppState.round_state.get("redScore", 0)
		result["blueScore"] = AppState.round_state.get("blueScore", 0)
	elif not _objectives.is_empty():
		result["redScore"] = _objectives.get("redScore", 0)
		result["blueScore"] = _objectives.get("blueScore", 0)
	return result


## "red" | "blue" of a roster player ("" when unknown), for the capture beams' colours.
func _team_of_player(player_id: String) -> String:
	for team: String in [TEAM_RED, TEAM_BLUE]:
		for member: Variant in _battle.get(team, []):
			if member is Dictionary and str((member as Dictionary).get("id", "")) == player_id:
				return team
	return ""


## `battle.round.state` (every mode): the fields frame, the score field, the finish window, and a new round.
func _on_event_bus_round_state_updated(state: Dictionary) -> void:
	if str(state.get("battleId", "")) != AppState.current_battle_id or _field_limits == null:
		return
	var round_number: int = int(state.get("round", 0))
	var finished: bool = str(state.get("phase", "running")) == "finished"
	if _round_number > 0 and round_number > _round_number and not finished:
		_on_round_restarted()
	_round_number = maxi(_round_number, round_number)
	_field_limits.configure(_mode, int(state.get("scoreLimit", 0)), int(state.get("timeLimitSec", 0)))
	_field_limits.apply_round(state, AppState.round_remaining_ms())
	_set_round_finished(finished)
	%FieldScore.render_battle(_battle_with_scores(), _mode, AppState.own_player_id())


## `battle_finish` (StatisticsModel.finish :285-297, BattlefieldModel.battleFinish :519-549): the results table opens, the
## fields stop, the controls lock.
func _on_event_bus_battle_finished(results: Dictionary) -> void:
	if str(results.get("battleId", "")) != AppState.current_battle_id or _battle_results == null:
		return
	_battle_results.show_results(results, AppState.own_player_id(), _mode, _battle_display_name())
	_field_limits.finish()
	if _objective_field != null:
		_objective_field.reset_round()
	# Supplies port (docs/SUPPLIES_SPEC.md §4.8): every effect indicator hides (BattlefieldModel.as:526-531) — the effects
	# themselves run on until they expire (A7) — and every mine goes, silently (`finishBattle` → `removeAllMines`,
	# BattleMinesModel.as:298-301). The supply slots lock through PLAYER_INACTIVE (_update_supply_lock).
	_hide_all_effect_indicators()
	if _mine_field != null:
		_mine_field.clear()
	_set_round_finished(true)


## `battle_restart` (StatisticsModel.restart :298-315, CTFModel.restartBattle): the table closes and the fields reset — the
## fund to 0, the limit and the full time back, both flags at base. The tanks come back by the server's respawn sequence.
func _on_round_restarted() -> void:
	_battle_results.hide_results()
	_field_limits.reset_fields()
	%FieldScore.reset_flags()
	if _objective_field != null:
		_objective_field.reset_round()
	# Supplies port (§4.8): as a death for our tank — every indicator off, no nitro, no mine (the server cleared the
	# effects and its `battle.effect.ended {cleared}` follows; the mines went at the finish already).
	_hide_all_effect_indicators()
	_player_tank.clear_speed_boost(true)
	_offline_effects.clear()
	if _mine_field != null:
		_mine_field.clear()


## The finish window's locks: no driving, no Tab board, no countdown on screen — `battleFinish` hides `suicideIndicator`
## whatever it counts (client-main BattlefieldModel.as:532) and clears every tank's `enabled` (:530), and
## `updateLocalTank` polls `suicideTime` only while `enabled` (TankModel.as:1299-1307), so a countdown sends nothing
## until the finish is over. A self-destruct countdown ends here. A GARAGE countdown only loses its panel and is held
## ([method _advance_self_destruct]): the server times the change itself and still applies it in the finish window
## (ASSUMPTION, CombatEquipment.cs; docs/BATTLE_LIFECYCLE.md "During a finished round"), and the restart's "dead" state
## applies one still held ([method _apply_pending_garage_change]).
func _set_round_finished(finished: bool) -> void:
	if finished == _round_intermission:
		return
	_round_intermission = finished
	_player_tank.controls_enabled = _controls_allowed()
	if finished:
		_set_scoreboard_visible(false)
		if _self_destruct_is_garage:
			_suicide_indicator.hide_countdown()
		else:
			_end_self_destruct()


## The results plate's name: the battle's own name, else the map caption.
func _battle_display_name() -> String:
	var battle_name: String = str(_battle.get("name", ""))
	return battle_name if not battle_name.is_empty() else _map_label.text


## The results table's Exit: straight to the battle list, no confirmation (StatisticsModel.onExit :530-536).
func _on_battle_results_exit_requested() -> void:
	_leave_battle()


## ObjectiveField: our hull touched a flag's trigger box → `battle.flag.touch` (client-main CTFModel.attemptToTakeFlagCommand),
## right behind a fresh pose, as RSC's take sends its fullMove first (`AS/obfuscation/mujusaqim/Linizujim.as:474-478`).
func _on_objective_field_flag_touched(team: String) -> void:
	if _dialog_open or _round_intermission or _is_leaving:
		return
	_send_after_pose(MSG_FLAG_TOUCH, {"team": team})


func _on_objectives_updated(state: Dictionary) -> void:
	if str(state.get("battleId", "")) != AppState.current_battle_id or _objective_field == null:
		return
	_objectives = state
	# A new round moves no tank from here any more: the server takes every tank off the field (battle.combat.states
	# "dead", no explosion) and respawns it through the ordinary 3 000 + 4 000 ms sequence (decision R2, RSC's timeline r11;
	# docs/BATTLE_LIFECYCLE.md "Respawn"). The finish window is the round state's (_on_event_bus_round_state_updated).
	_objective_field.apply_snapshot(state)
	_apply_flag_carriers()
	for flag: Variant in state.get("flags", []):
		if flag is Dictionary:
			%FieldScore.show_flag(str((flag as Dictionary).get("team", "")), str((flag as Dictionary).get("state", "base")))
	var points: Array = state.get("points", []) if state.get("points") is Array else []
	if _mode == MODE_CP:
		_key_points_panel.apply_points(points)
		_key_point_markers.apply_points(points)
	%FieldScore.render_battle(_battle_with_scores(), _mode, AppState.own_player_id())
	var events: Array = state.get("events", [])
	# The first snapshot this screen applies (the join snapshot, or the one cached while the map loaded) is history:
	# its events are recorded as seen and shown nowhere — the reference replays nothing to a late joiner (initFlag,
	# CTFModel.as:515-566; decision N5). Primed once, so a first snapshot with no events cannot swallow the next ones.
	if not _objective_events_primed:
		_objective_events_primed = true
		for event: Dictionary in events:
			_last_objective_event = maxi(_last_objective_event, int(event.get("id", 0)))
	for event: Dictionary in events:
		var id: int = int(event.get("id", 0))
		if id <= _last_objective_event:
			continue
		_last_objective_event = id
		# Notifications: the reference's centre line and battle-log line for the event (BattleNotifications).
		_notifications.on_objective_event(event, _team)
		_objective_field.play_event(event)


## The F key (client-main CTFModel.doDropFlag :683-706): only while we carry the enemy flag and no drop is pending. A 200 m
## ray down from the tank decides between `flag_drop` (ground below; the echo then locks us out of that flag for 5 s) and
## `suicide_flag` (no ground: the server drops and returns it at once) — `battle.flag.drop { overGround }`, right behind a
## fresh pose: the server drops the flag at the pose it holds for the tank (`ObjectiveService` `battle.flag.drop`), and
## RSC's drop sends its fullMove first (`AS/obfuscation/mujusaqim/Linizujim.as:618-628`). The drop is pending from the
## press, as RSC sets `tyc` before it sends (`:626-628`): a second F inside the same outbox window queues nothing — over
## ground the field holds it pending until the echo, and a drop with no ground under the tank (never marked: the server
## returns that flag at once) blocks a press while it is still queued.
func _drop_flag() -> void:
	if _dialog_open or _round_intermission or not is_spawned or not _player_tank.is_alive() or _objective_field == null:
		return
	if not _objective_field.local_carries_flag() or _objective_field.is_drop_pending() or _flag_drop_queued():
		return
	var centre: Vector3 = _player_tank.global_position + Vector3.UP * (_player_tank.get_hull_size().y * 0.5)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(centre,
		centre + Vector3.DOWN * ObjectiveField.GROUND_RAY_LENGTH, ObjectiveField.MAP_COLLISION_MASK)
	var over_ground: bool = not _player_tank.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
	if over_ground:
		_objective_field.mark_drop_sent()
	_send_after_pose(MSG_FLAG_DROP, {"overGround": over_ground})


## A `battle.flag.drop` waits in [member _pose_outbox] for the next pose.
func _flag_drop_queued() -> bool:
	for entry: Dictionary in _pose_outbox:
		if String(entry["type"]) == MSG_FLAG_DROP:
			return true
	return false


## The local or remote tank for a combat or objective message, if that tank has been built.
func _tank_for_player(player_id: String) -> PlayerTank:
	if player_id.is_empty():
		return null
	if player_id == AppState.own_player_id():
		return _player_tank
	return _remote_tank(player_id)


## The remote tank for [param player_id], or null when there is none. The validity test comes before
## the cast and not after it: a freed Object left in a Dictionary is not something to cast, and while
## [method _sync_remote_tanks] erases every tank it frees, a lookup that crashes on the one case it
## was written to defend against would be worse than no defence.
func _remote_tank(player_id: String) -> RemoteTank:
	if not _remote_tanks.has(player_id):
		return null
	var value: Variant = _remote_tanks[player_id]
	if not is_instance_valid(value):
		return null
	return value as RemoteTank


## The player id of a weapon's victim, or "" when the shot landed on the map or on a body that is not
## a tank this client can name. The local tank answers "" too: a weapon never reports its own owner
## (the shooter's body is excluded by RID), and a shot that somehow named us is not something to put
## on the wire.
static func _remote_player_id(victim: Node3D) -> String:
	var remote: RemoteTank = victim as RemoteTank
	return remote.get_player_id() if remote != null else ""


## The player a hit report names for [param victim]: a [RemoteTank]'s player, or — an RSC turret's own tank — this
## player. RSC damages the shooter with its own thunder splash and its own ricochet rebound unless the battle turns
## self-damage off (`SelfDamageEnabled`, on by default: `K/battles/BattleProperty.kt:11`, `K/battles/DamageProcessor.kt:74`;
## docs/RSC_PORT_SPEC.md §4.1.3, owner decision O-G6), and both weapons report the shooter as a victim like any tank
## (`O/buzoduhe/Lyfiqok.as:62-86`, which excludes only the directly hit body; `O/fatik/Pizafi.as:282-285`). The server
## decides (`CombatHitRequest.SelfDamage`). Vulcan reports as it did (D3): never its own tank. Hammer does since its
## pellets ricochet (`ShotgunShotEffect.as:644-689` casts the mirrored ray with no exclusion, and damages whom it strikes:
## the shooter too). "" for the map and for a tank with no roster row.
func _victim_player_id(victim: Node3D) -> String:
	if victim != null and victim == _player_tank and _local_weapon != null and _local_weapon.stats != null \
			and (_local_weapon.stats.is_rsc() or _local_weapon is HammerWeapon):
		return AppState.own_player_id()
	return _remote_player_id(victim)


# --- Combat signal handlers (00_PORT_SPEC §5.5) -------------------------------------------------


func _on_event_bus_combat_state_updated(state: Dictionary) -> void:
	if state.is_empty():
		return
	var player_id: String = str(state.get("playerId", ""))
	# A leave that waits for its answer freezes only OUR life (_resume_life_after_failed_exit re-applies it if the leave
	# times out); everybody else's keeps following the server, so a tank that died and came back meanwhile is not left a
	# wreck on this client (final review of 2026-09-24).
	if player_id == AppState.own_player_id() and (_is_leaving or not is_spawned):
		return
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank == null:
		return
	# The server's life state (docs/BATTLE_LIFECYCLE.md "Respawn"): the late-join equivalent of the reference's
	# `init_tank.state`, and — broadcast — a round restart. It never places a tank (no point in it): a spawn is
	# battle.respawned.
	match str(state.get("state", "")):
		"joining", "dead":
			# Not on the field. A tank this client saw die (battle.killed) keeps its explosion and wreck; one it did not
			# see die — a late join, a round restart (BattlefieldModel.battleRestart, client-main BattlefieldModel.as:
			# 550-567) — is taken off the field with no explosion. The reference's late joiner sees a standing wreck
			# until the spawn (putTankIntoBattle, TankModel.as:1112-1116), a quirk not ported (ASSUMPTION).
			if not tank.is_dead():
				tank.remove_from_field()
				if tank == _player_tank:
					# Garage in battle (DECISIONS G4): a garage countdown this cuts short is applied now, not lost.
					_apply_pending_garage_change()
					_end_self_destruct()
		"newcome":
			# A phantom this client has not placed itself (a late join, a battle.respawned that came while the map was
			# loading, a rebuilt tank): shown half-transparent at its owner's pose, on the server's incarnation so that
			# the life's battle.activated is recognised (_on_event_bus_tank_activated).
			if not tank.is_dead():
				tank.adopt_incarnation(int(state.get("incarnation", 0)))
				if not tank.is_spawn_protected():
					tank.enter_phantom(float(state.get("activationInMs", 0)) * 0.001)
		"active":
			if not tank.is_dead():
				tank.adopt_incarnation(int(state.get("incarnation", 0)))
			if tank.is_spawn_protected():
				tank.activate()
	_apply_server_health(tank, state)
	tank.set_burning(bool(state.get("burning", false)))
	tank.apply_temperature(float(state.get("temperature", 0.0)))
	tank.apply_freeze_slow(float(state.get("slowFactor", 1.0)))


func _on_player_tank_kill_height_reached() -> void:
	if offline_preview or _is_leaving:
		return
	_self_destruct_end_ms = -1
	_awaiting_self_destruct = _send_combat(MSG_SELF_DESTRUCT, {})
	if not _awaiting_self_destruct:
		_self_destruct_end_ms = Time.get_ticks_msec() + 250


func _on_player_tank_died(_killer_id: String, _respawn_seconds: float) -> void:
	# Garage in battle (DECISIONS G4): a death during the garage countdown applies the change at once.
	_apply_pending_garage_change()
	_end_self_destruct()
	# Offline the tank respawns on a marker this screen picks; online the server picks it (battle.spawn.prepare).
	if offline_preview and is_spawned and is_instance_valid(_loader):
		_player_tank.set_respawn_transform(choose_spawn_transform())


# --- Respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn"; owner decision r11 of 2026-10-18: RSC's timeline) -------


## `battle.spawn.prepare` (ours only, 4 000 ms before the spawn — `prepare_to_spawn`, `K/battles/BattlePlayer.kt:443-446`
## → `BattleTank.prepareToSpawn`, `K/battles/BattleTank.kt:272-277`): the fly camera leaves for the point the server
## picked. A server with no point for this map sends none; a marker of the map is picked here instead and kept for the
## spawn (ASSUMPTION, see [member _fallback_spawn]).
func _on_event_bus_spawn_prepared(payload: Dictionary) -> void:
	if _awaiting_first_spawn_view:
		# The overlay is waiting for exactly this (_take_first_spawn_view); the screen is not live yet.
		_first_spawn_prepare = payload
		return
	if _is_leaving or not is_spawned:
		return
	var spawn: Transform3D = _spawn_from(payload)
	if not bool(payload.get("hasPosition", false)):
		_fallback_spawn = spawn
	_player_tank.prepare_spawn(spawn)


## `battle.respawned` (`spawn`, `newTank.spawn()`, `K/commands/handlers/BattleHandler.kt:167-168` → `TankModel.spawn`,
## TankModel.as:1016-1065): a tank is back on the field as a phantom. Ours is placed and followed by the camera again, and shows the team alert on its first
## spawn of a team battle; anybody else's is placed where the server says.
func _on_event_bus_tank_respawned(payload: Dictionary) -> void:
	var player_id: String = str(payload.get("playerId", ""))
	# A joiner whose tank still waits for its parts is built now, so the spawn is not lost (_deferred_builds).
	_build_deferred(player_id)
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank == null:
		return
	if tank == _player_tank and _awaiting_first_spawn_view:
		# Inside the first-spawn wait (_take_first_spawn_view): the screen is not live yet; replayed once it is.
		_first_spawn_respawned = payload
		return
	# While a leave waits for its answer only ours is held (see _on_event_bus_combat_state_updated).
	if tank == _player_tank and (_is_leaving or not is_spawned):
		return
	# Garage in battle: a tank whose re-creation after an equipment change is still pending gets its new look before it
	# is placed — the spawn carries that loadout too (battle.respawned.loadout).
	if _equipment_rebuilds.has(player_id):
		_run_equipment_rebuild(player_id)
	_adopt_spawn_loadout(player_id, tank, payload.get("loadout"))
	var has_position: bool = bool(payload.get("hasPosition", false))
	var spawn: Transform3D = _spawn_from(payload)
	var activation: float = float(payload.get("activationDelayMs", 0)) * 0.001
	var incarnation: int = int(payload.get("incarnation", 0))
	if tank == _player_tank:
		if not has_position and _fallback_spawn is Transform3D:
			spawn = _fallback_spawn
		_fallback_spawn = null
		_player_tank.apply_server_respawn(spawn, incarnation, activation)
		_player_tank.controls_enabled = _controls_allowed()
		_tank_state_sender.request_snap()
		_show_team_alert_if_due()
		_update_bars()
	else:
		tank.apply_server_respawn(spawn, incarnation, activation, has_position)
	_apply_server_health(tank, payload)


## `battle.activated` (`activate_tank`, which RSC's server sends on its own clock 3 000 ms after the spawn —
## `K/commands/handlers/BattleHandler.kt:170-171` → `BattleTank.activate`, `K/battles/BattleTank.kt:63-76`): the phantom
## becomes a normal tank, whatever it overlaps; this client never asks for it. Only a message about an OLDER life than the one this client has for the tank is ignored; a
## later one is taken and its incarnation adopted — the reference's activateTank checks nothing, and a phantom this
## client never saw placed (it only learnt the life from `battle.combat.states`) must not stay one until it dies.
func _on_event_bus_tank_activated(player_id: String, incarnation: int) -> void:
	_build_deferred(player_id)
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank == null or incarnation < tank.get_respawn_count():
		return
	# While a leave waits for its answer only ours is held (see _on_event_bus_combat_state_updated).
	if tank == _player_tank and _is_leaving:
		return
	tank.adopt_incarnation(incarnation)
	tank.activate()


## `battle.tank.separate` (docs/PROTOCOL.md): the server's hint that our tank's stored pose has stayed inside
## [param other_id]'s. Only for the life it is about — a hint for an earlier incarnation describes a tank that has since
## respawned elsewhere — and never while leaving; [method PlayerTank.apply_separation_hint] decides the rest.
func _on_event_bus_tank_separation_requested(other_id: String, normal: Vector3, depth: float, incarnation: int) -> void:
	if _is_leaving or _player_tank == null or not is_instance_valid(_player_tank):
		return
	if incarnation != _player_tank.get_respawn_count():
		return
	_player_tank.apply_separation_hint(other_id, normal, depth)


## The local tank is a normal tank again: the supplies unlock — PLAYER_INACTIVE off, with the slots' splash
## (InventoryModel.handleTankEvent on TankEvent.ACTIVATED, client-main InventoryModel.as:274-293; the cooldowns were
## destroyed with the death, `killCurrentUser` :64-73) — and the mines forget what this tank touched in its last life.
func _on_player_tank_activated() -> void:
	_update_supply_lock()
	if _mine_field != null:
		_mine_field.reset_touches()


## The supply slots' PLAYER_INACTIVE lock (BattleSupplyBar.set_player_inactive): on from the start — a slot is created
## locked (client-main InventoryPanelSlot.as:105) — while the local tank is not on the field alive and active (dead,
## off the field, a phantom: InventoryModel.killCurrentUser :64-73, the NEWCOME row of the phase table) and once the
## round is over (battleFinish :75-84); off at the activation, with the slots' splash (handleTankEvent :274-293).
##
## Supplies port (docs/SUPPLIES_SPEC.md §4.2 "Locks"), each bit written only when it changes:
## - FORCED on the mine slot while the living local tank's body centre is within 6 m of a CTF flag base or a CP point
##   (BattleMinesModel.tick :326-343, ObjectiveField.is_near_base), held unchanged while the tank is dead or off the
##   field (the reference's `enabled`-only tick); the repair kit's FORCED bit follows the health
##   ([method _on_player_tank_health_changed]);
## - GUI while a top-bar dialog, the in-battle garage or the battle chat is open (InventoryModel.as:229-316; the original
##   client's chat lock, client-to-original InventoryModel.as:410-418).
func _update_supply_lock() -> void:
	if _supply_bar == null or not is_instance_valid(_supply_bar):
		return
	var inactive: bool = not is_spawned or not _player_tank.is_alive() or _player_tank.is_spawn_protected() \
		or _round_intermission
	_supply_bar.set_player_inactive(inactive)
	# The overdrive's logo locks and unlocks with the supplies (RSC: UltimateModel.onLocalTankKilled / onTankSpawn).
	if _overdrive_button != null and is_instance_valid(_overdrive_button):
		_overdrive_button.set_inactive(inactive)
	# The mine's FORCED bit is recomputed only while the local tank is on the field alive (a phantom included): the
	# reference ticks it only while `localTankData.enabled` (BattleMinesModel.as:332-343), which `kill` clears
	# (TankModel.as:812) and `spawn` sets again (:762). A dead tank keeps the bit it had, so a death on a flag base or a
	# CP point leaves the slot FORCED as well as PLAYER_INACTIVE, as the reference's lock bits are.
	if is_spawned and _player_tank.is_alive():
		var near_base: bool = false
		if _objective_field != null:
			var centre: Vector3 = _player_tank.global_transform * Vector3(0.0, _player_tank.get_hull_size().y * 0.5, 0.0)
			near_base = _objective_field.is_near_base(centre, MINE_MIN_DISTANCE_FROM_BASE)
		if near_base != _forced_mine_lock:
			_forced_mine_lock = near_base
			_supply_bar.set_forced_lock("mine", near_base)
	var gui: bool = _dialog_open or _chat_open or is_garage_open()
	if gui != _gui_lock:
		_gui_lock = gui
		_supply_bar.set_gui_lock(gui)


## The spawn transform a respawn message names: the point on the ground facing its yaw (a Tanki Z rotation is a
## rotation about Godot +Y by the same angle, tanki_space.gd:31-35), or — when the server sent none — a marker of
## this map ([method choose_spawn_transform]).
func _spawn_from(payload: Dictionary) -> Transform3D:
	if bool(payload.get("hasPosition", false)):
		var point: Variant = payload.get("position", Vector3.ZERO)
		var origin: Vector3 = point if point is Vector3 else Vector3.ZERO
		return Transform3D(Basis(Vector3.UP, float(payload.get("yaw", 0.0))), origin)
	return choose_spawn_transform()


## `ChangeTeamAlert` (client-main forms/ChangeTeamAlert.as), shown by `TankModel.spawn` (:754-760) on the local tank's
## first spawn of a team battle and on any spawn whose team differs from the last one.
func _show_team_alert_if_due() -> void:
	if _mode == MODE_DM or _team.is_empty() or _team_alert == null:
		return
	if _team == _team_alert_team:
		return
	_team_alert_team = _team
	_team_alert.show_alert(_team, TEAM_ALERT_SECONDS)


## `battle.damaged`: the server's new health for somebody, plus the knockback that came with the hit.
## Health lands in [method PlayerTank.set_health] — the client never subtracts anything itself — and
## the impulse in [method PlayerTank.apply_server_knockback] ([method _apply_damaged_knockback]).
func _on_event_bus_weapon_damaged(payload: Dictionary) -> void:
	var tank: PlayerTank = _tank_for_player(_read_string(payload, "playerId"))
	if tank == null:
		return
	# Whether the victim was on its feet BEFORE the hit: the hit that kills it is shown (red), a hit on a corpse is not.
	var was_alive: bool = tank.is_alive()
	# The push first, while this client still has the tank alive: RSC pushes at contact while health > 0
	# (`Tank.as:421-429`) and the kill comes after; the health below may be the 0 of the killing hit (WC-4, TR-28).
	_apply_damaged_knockback(tank, payload)
	_apply_server_health(tank, payload)
	_show_damage_number(payload, tank, was_alive, false)
	if was_alive and bool(payload.get("critical", false)) and _read_string(payload, "sourcePlayerId") == AppState.own_player_id():
		_play_critical_impact(tank)


## The knockback half of `battle.damaged` (S contract WC-2…WC-4; [method PlayerTank.apply_server_knockback]): at the
## victim's own frame's `localPoint`, at its centre for `atCentre`, else at the world `point`; a teammate's `damage: 0`
## push too (WC-3). The impulse, the direction and the points are the shooter's word, relayed by the server after a finite
## check: one that is not a number never reaches the body, and a huge one is clamped by [method PlayerTank.apply_weapon_hit]
## (audit finding C3). Our own shot on our own tank (thunder's splash, a ricochet rebound: [method _victim_player_id]) was
## pushed by the local weapon when it resolved ([method Weapon.apply_impulse_coeff]): its echo carries the health alone.
## A remote tank sums the push like any tank and drops it on its next physics step ([method RemoteTank._integrate_forces]):
## the victim's own client simulates the real shove, and its states carry the result to everybody.
func _apply_damaged_knockback(tank: PlayerTank, payload: Dictionary) -> void:
	var own_id: String = AppState.own_player_id()
	if tank == _player_tank and not own_id.is_empty() and _read_string(payload, "sourcePlayerId") == own_id:
		return
	var at_centre: Variant = payload.get("atCentre")
	tank.apply_server_knockback(_read_float(payload, "impulse"), _read_vector(payload, "direction"),
		_read_vector(payload, "point"), _read_vector(payload, "localPoint"), payload.get("localPoint") is Dictionary,
		at_centre is bool and at_centre)


## `battle.healed`: isida's work. Health only — a heal never plays a hit reaction and never knocks a
## hull, which is the whole reason it is a message of its own (§5.4).
func _on_event_bus_weapon_healed(payload: Dictionary) -> void:
	var tank: PlayerTank = _tank_for_player(_read_string(payload, "playerId"))
	if tank == null:
		return
	var was_alive: bool = tank.is_alive()
	_apply_server_health(tank, payload)
	_show_damage_number(payload, tank, was_alive, true)


## The damage number of one `battle.damaged` / `battle.healed` (docs/BATTLE_HUD_SPEC.md §7): the original's
## `DamageIndicatorModel.showDamageForShooter`, which needs a target tank that exists (`target != null`) — [param tank] — and
## shows the number to the shooter only, which [BattleDamageIndicators] decides from the payload's `sourcePlayerId`. A victim
## that was already dead on this client ([param was_alive] false) gets none; the server never hits a dead or phantom tank.
## [param healed] is the `battle.healed` flavour (green, over the healed tank's turret mount), which RSC also shows the
## local tank another player healed ([method BattleDamageIndicators.on_healed]; ISIDA-25).
func _show_damage_number(payload: Dictionary, tank: PlayerTank, was_alive: bool, healed: bool) -> void:
	if _damage_indicators == null or tank == null or not was_alive:
		return
	var own_id: String = AppState.own_player_id()
	if own_id.is_empty() or (_read_string(payload, "sourcePlayerId") != own_id
			and not (healed and _read_string(payload, "playerId") == own_id)):
		return
	# The turret mount (`getTurret3D()` x, y, z), where a number goes when the hit named no point.
	var turret_origin: Vector3 = tank.get_turret_transform_interpolated().origin
	if healed:
		_damage_indicators.on_healed(payload, own_id, turret_origin)
	else:
		_damage_indicators.on_damaged(payload, own_id, turret_origin)


## `battle.killed` starts the visible death countdown. Online tanks wait for a server
## respawn announcement before becoming alive again; roster counters arrive separately.
func _on_event_bus_weapon_killed(victim_id: String, killer_id: String, turret_id: String,
		respawn_in_ms: int) -> void:
	# Notifications: the kill line with the killer's weapon icon, or "<name> self-destructed" (TankModel.as:1058-1080).
	_notifications.on_killed(victim_id, killer_id, turret_id)
	if victim_id == AppState.own_player_id():
		# `TankModel.kill` hides the indicator and clears both flags for the local tank (`:820-826`).
		# It happens on the KILL, not on the send: the panel keeps counting past zero until the
		# server's answer arrives, which is the original's own behaviour and the only honest thing to
		# show while the message is still in flight.
		# Garage in battle (DECISIONS G4): killed during the garage countdown, the change is applied at once (the
		# reference's "not controllable" branch, TankModel.as:1620-1628) instead of being lost with a stale flag.
		_apply_pending_garage_change()
		_end_self_destruct()
	# Supplies port (docs/SUPPLIES_SPEC.md §2.4 rule 4): a kill hides that tank's effect indicators at once
	# (TankModel.as:816, :848) — its `battle.effect.ended {cleared}` that follows is then a no-op; our own nitro ends with
	# the death (PlayerTank.apply_death).
	if victim_id == AppState.own_player_id():
		_health_bars.hide_all_effects()
		_offline_effects.clear()
	elif _user_titles != null:
		_user_titles.hide_effects(victim_id)
	# CP: the victim's capture beam goes with the kill (`tank_leave_capturing_point` in the same server step,
	# TankKillModel.java:361-372), not with the next snapshot (final review fix of 2026-09-24).
	if _objective_field != null:
		_objective_field.drop_beams_of(victim_id)
	var tank: PlayerTank = _tank_for_player(victim_id)
	if tank != null:
		# The server owns the respawn clock; a message that carried none falls back to the tank's own
		# constant, which is the same 3 s + 4 s number (RSC's timeline, owner decision r11).
		if respawn_in_ms > 0:
			tank.apply_death(killer_id, float(respawn_in_ms) / 1000.0)
		else:
			tank.apply_death(killer_id)
	if _scoreboard.visible:
		_refresh_scoreboard()


## Notifications: `battle.notice` — a battle-wide line from the server (gold box, equipment change; docs/PROTOCOL.md).
## NetClient already dropped one for another battle; BattleNotifications shows each id once.
func _on_event_bus_battle_notice(payload: Dictionary) -> void:
	_notifications.on_notice(payload)


## The health half of `battle.damaged` / `battle.healed`. The maximum is written first, because
## [method PlayerTank.set_health] clamps to it — a hull change (an equipment change) that raised somebody's
## maximum would otherwise cut the very value that reports it.
func _apply_server_health(tank: PlayerTank, payload: Dictionary) -> void:
	var max_health: float = _read_float(payload, "maxHealth")
	if max_health > 0.0 and not is_equal_approx(max_health, tank.get_max_health()):
		tank.set_max_health(max_health)
	tank.set_health(_read_float(payload, "health"))


# --- Self-destruction (docs/BATTLE_SPEC.md §4.8) ------------------------------------------------


## `TankModel.startSuicideCountdown` (`TankModel.as:1604-1611`), guards and all:
##
##     if (_userControlsEnabled && !awaitingKillCommand && suicideTime == int.MAX_VALUE) {
##         suicideTime = getTimer() + SUICIDE_DELAY;
##         battlefield.showSuicideIndicator(SUICIDE_DELAY);
##     }
##
## [b]It is a tap, not a hold, and there is no cancel.[/b] The original dispatches the action on both
## the press and the release edge and ignores which it was (`:1569-1571`); the release is a harmless
## no-op only because of the third guard. Nothing anywhere clears `suicideTime` on a key release, so
## once it is running the only things that stop it are the death itself and a respawn.
##
## The tank stays fully drivable and can still fire for the whole three seconds — nothing is disabled
## while the countdown runs.
func _start_self_destruct() -> void:
	if _player_tank == null or not is_instance_valid(_player_tank):
		return
	# `_userControlsEnabled`: alive, in a battle, not behind a dialog.
	if not _player_tank.is_alive() or not _player_tank.controls_enabled:
		return
	if _awaiting_self_destruct or _self_destruct_end_ms >= 0:
		return
	_self_destruct_end_ms = Time.get_ticks_msec() + SELF_DESTRUCT_DELAY_MS
	_suicide_indicator.show_countdown(float(SELF_DESTRUCT_DELAY_MS) * 0.001)


## The poll `TankModel.updateLocalTank` runs every tick (`:1303-1313`) — `if (time >= suicideTime)
## sendSuicideCommand(pos, false)`. `sendSuicideCommand` (`:1378-1386`) parks the clock and raises
## `awaitingKillCommand` so a second send cannot happen while the first is unanswered.
func _advance_self_destruct() -> void:
	if _self_destruct_end_ms < 0:
		return
	# The finish window holds a garage countdown (`enabled` is false, TankModel.as:1299-1307; _set_round_finished).
	if _round_intermission:
		return
	if Time.get_ticks_msec() < _self_destruct_end_ms:
		return
	_self_destruct_end_ms = -1
	# Garage in battle: the garage countdown ends in the change, not in a suicide — `suicideCommand` with
	# `suicideToGarage` sends `before_garage_change` + `suicide1` (TankModel.as:1408-1416). The same 250 ms retry.
	if _self_destruct_is_garage:
		_awaiting_self_destruct = true
		if not _send_equipment_apply():
			_awaiting_self_destruct = false
			_self_destruct_end_ms = Time.get_ticks_msec() + 250
		return
	if offline_preview:
		_player_tank.apply_death()
		_end_self_destruct()
		return
	_awaiting_self_destruct = true
	# No payload: the original's wire command is the bare string `battle;suicide`
	# (BattlefieldPlayerController.java:111-114) and the server needs nothing but who sent it.
	if not _send_combat(MSG_SELF_DESTRUCT, {}):
		_awaiting_self_destruct = false
		_self_destruct_end_ms = Time.get_ticks_msec() + 250


## Clears the countdown and hides the panel. `TankModel.kill` does it on the death (`:820-826`) and
## `TankModel.spawn` does it again on the respawn (`:781-782`), which is what lets a player
## self-destruct again the moment they are back.
func _end_self_destruct() -> void:
	_self_destruct_end_ms = -1
	_awaiting_self_destruct = false
	# Garage in battle (DECISIONS G4): every end of the countdown ends its garage meaning too.
	_self_destruct_is_garage = false
	if _suicide_indicator != null and is_instance_valid(_suicide_indicator):
		_suicide_indicator.hide_countdown()


# --- Garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24:
# TankiVerse parity, DECISIONS G1-G5) --------------------------------------------------------------------------------
#
# The reference's in-battle garage (client-main PanelModel.showGarage :431-457, GarageWindow.as:83-92,
# GarageModel.alignWindow :930-944; server-main BattlefieldPlayerController.java:123-171, BattlefieldModel.java:283-346):
#   open   — the top bar's GARAGE or the rebindable "Open garage" action: the battle keeps running under a 50 % black
#            dim, battle input is locked (the tank held and the HUD hidden, as for every top-bar dialog), and the garage
#            scene opens full width under its own top bar in its in-battle mode, with no tank preview.
#   close  — the return arrow, Esc (the garage's own) or a click on the dim: the garage goes at once and
#            `battle.garage.close` asks the server whether the garage now differs from the tank. BATTLES closes it
#            WITHOUT asking and asks "Leave the battle?" instead.
#   change — "changed": the 3 000 ms garage countdown on the self-destruct panel, then `battle.equipment.apply`; a tank
#            that is not controllable (dead, held, already counting down) applies at once. The server takes it off the
#            field with no death, and every client gets `battle.equipment.changed`: the explosion, the tank re-created
#            with its new equipment 500 ms later, still off the field, and the ordinary respawn.


## True while the in-battle garage is open.
func is_garage_open() -> bool:
	return _garage_overlay != null and is_instance_valid(_garage_overlay)


## The open in-battle garage, or null (tools).
func get_garage_overlay() -> GarageScreen:
	return _garage_overlay if is_garage_open() else null


## The dim under the open in-battle garage, or null (tools).
func get_garage_dim() -> ColorRect:
	return _garage_dim if _garage_dim != null and is_instance_valid(_garage_dim) else null


## True while the self-destruct panel counts down a GARAGE change (tools).
func is_garage_countdown_running() -> bool:
	return _self_destruct_is_garage and _self_destruct_end_ms >= 0


## The player ids whose tank still waits for its re-creation after an equipment change (tools).
func pending_equipment_rebuilds() -> Array:
	return _equipment_rebuilds.keys()


## Loads, on this (the main) thread, every script [param scene_path] reaches through its scenes and resources — their
## preloads and class references compile with them — skipping whatever is cached, and returns how many it loaded, so the
## threaded request that follows (_start) only reads scenes and art. Fix of 2026-10-17 (OPTIMIZATION_RESULTS.md §2.5): a
## loader thread that compiles GDScript holds the engine's script-cache lock through the scripts' preloads (chat_panel.gd's
## chat_message.tscn) while other loads come and go, and in a session that reaches a battle before the garage's scripts
## were ever compiled (tools, the end-to-end harness) the garage load then either never finished — the teardown's claim
## froze the client — or failed on chat_message.tscn. A session that came through the loading screen has them compiled
## and only reads scene headers.
static func _compile_scene_scripts(scene_path: String) -> int:
	var compiled: int = 0
	var pending: PackedStringArray = PackedStringArray([scene_path])
	var seen: Dictionary = {}
	while not pending.is_empty():
		var path: String = pending[pending.size() - 1]
		pending.remove_at(pending.size() - 1)
		if seen.has(path) or ResourceLoader.has_cached(path):
			continue
		seen[path] = true
		var extension: String = path.get_extension()
		if extension == "gd":
			var _script: Resource = load(path)
			compiled += 1
		elif extension in ["tscn", "scn", "tres", "res"]:
			# "res://…", or "uid://…::::res://…" for a dependency with a uid: the path is the last slice either way.
			for dependency: String in ResourceLoader.get_dependencies(path):
				pending.append(dependency.get_slice("::", dependency.get_slice_count("::") - 1))
	return compiled


## garage.tscn for the overlay: the one this screen keeps, else the threaded request's result (waiting for it if it is
## still loading), else a plain load — kept from then on ([member _garage_scene]).
func _garage_scene_for_overlay() -> PackedScene:
	if _garage_scene == null and _garage_scene_requested:
		_garage_scene_requested = false
		_garage_scene = ResourceLoader.load_threaded_get(GARAGE_SCENE_PATH) as PackedScene
	if _garage_scene == null:
		_garage_scene = load(GARAGE_SCENE_PATH) as PackedScene
	return _garage_scene


## Opens the in-battle garage — `PanelModel.showGarage()` in a battle (PanelModel.as:431-457): `Main.blur()` with a click
## listener on the dim, and the battle input locked (`lock(MODAL_DIALOG)`, :424-428). Refused before the map is up,
## while leaving or quitting, behind another dialog and when it is open already (the reference's `!isGarageSelect`). A
## dead tank or a phantom may open it too: the reference asks nothing of the tank. Offline (tools) the garage renders from
## AppState and sends nothing, like its offline_preview.
func _open_garage_overlay() -> void:
	# A spectator has no equipment to change: the server would answer every garage message with `not_in_battle`.
	if _spectator or not is_spawned or _is_leaving or _is_quitting or _dialog_open or is_garage_open():
		return
	if not ResourceLoader.exists(GARAGE_SCENE_PATH):
		push_error("BattleScreen: %s is missing; the garage cannot open in the battle." % GARAGE_SCENE_PATH)
		return
	var packed: PackedScene = _garage_scene_for_overlay()
	var garage: GarageScreen = packed.instantiate() as GarageScreen if packed != null else null
	if garage == null:
		push_error("BattleScreen: %s did not instantiate as a GarageScreen." % GARAGE_SCENE_PATH)
		return
	_set_dialog_open(true)
	_garage_layer = CanvasLayer.new()
	_garage_layer.name = "GarageLayer"
	_garage_layer.layer = GARAGE_OVERLAY_LAYER
	add_child(_garage_layer)
	# Under the garage: the dim that covers the running battle and closes the garage on a click (`eTG`, :459-463). It also
	# takes every mouse event the garage's panels do not (its empty area passes them through), so no click or wheel
	# notch ever reaches the battle behind it (DECISIONS U4).
	_garage_dim = ColorRect.new()
	_garage_dim.name = "GarageDim"
	_garage_dim.color = GARAGE_DIM_COLOR
	_garage_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_garage_layer.add_child(_garage_dim)
	_garage_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_garage_dim.gui_input.connect(_on_garage_dim_gui_input)
	garage.name = "InBattleGarage"
	garage.in_battle = true
	garage.offline_preview = offline_preview
	garage.return_to_battle_requested.connect(_on_garage_return_to_battle_requested)
	garage.leave_battle_requested.connect(_on_garage_leave_battle_requested)
	_garage_layer.add_child(garage)
	_garage_overlay = garage
	# The battle's `equipmentChange` locks Equip, as the reference's `lockMountButton()` does (GarageModel.as:404-419).
	garage.set_equip_locked(not _battle_allows_equipment_change())


## `equipmentChange` of this battle (docs/BATTLE_SPEC.md §8; the reference's `BattleOptions.equipmentChange`,
## JSONUtils.java:708). True for a record that predates the field.
func _battle_allows_equipment_change() -> bool:
	var value: Variant = _battle.get("equipmentChange", true)
	return value if value is bool else true


## `overdrive` of this battle (the create form's Features group, owner request of 2026-10-10): whether the overdrive charges and
## may be activated — off, there is no button and the key does nothing (the server sends no charge and refuses the message).
## True for a record that predates the field (an offline preview, an older server).
func _battle_allows_overdrive() -> bool:
	var value: Variant = _battle.get("overdrive", true)
	return value if value is bool else true


## `goldDropZones` of this battle (map settings): its "Goldboxes" On / Off — whether it has gold boxes at all, so whether
## a gold box's drop zone is ever drawn before it falls (the field's `gold_drop_zones`) and the gold crate's assets are
## warmed up. True for a record that predates the field.
func _battle_shows_gold_drop_zones() -> bool:
	var value: Variant = _battle.get("goldDropZones", true)
	return value if value is bool else true


## The return arrow, Esc and a click on the dim — `closeGarageInBattle()` (PanelModel.as:382-386): the garage goes at once
## and the server is asked (`battle;request_suicide`); its answer decides the countdown
## (_on_event_bus_garage_close_answered). ASSUMPTION: the reference unblurs at once but keeps its garage window until the
## server's `close_garage`; here the window goes at once too, so a hung socket never leaves it standing. While a garage
## request is in flight (GarageScreen.is_busy) the close waits for its answer, so the answer is not lost and the close asks
## the server about the garage that answer left (ASSUMPTION: the reference's garage requests are fire-and-forget on the
## same socket as `request_suicide`, so its order needs no wait; here they go over REST).
func _request_close_garage_overlay() -> void:
	if not is_garage_open():
		return
	if _garage_overlay.is_busy():
		_garage_close_queued = true
		return
	_free_garage_overlay()
	_hand_back_after_garage()
	if _is_leaving:
		return
	_garage_close_seq += 1
	_garage_close_pending = _send_combat(MSG_GARAGE_CLOSE, {"seq": _garage_close_seq})
	if not _garage_close_pending and not offline_preview:
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))


## Frees the in-battle garage, its dim and their layer at once, with no request (the leave paths, BATTLES, an error).
## Hidden first, so nothing of it takes another event in the frame before it is gone.
func _free_garage_overlay() -> void:
	if _garage_layer != null and is_instance_valid(_garage_layer):
		_garage_layer.visible = false
		_garage_layer.queue_free()
	_garage_layer = null
	_garage_dim = null
	_garage_overlay = null
	_garage_close_queued = false


## The close that waited for a garage request (_request_close_garage_overlay), once that request is answered. If the answer
## put up one of the garage's own dialogs (an error, the container reward), the player is looking at it: the garage stays
## and the waiting close is dropped, as Esc is left to those dialogs (GarageScreen._unhandled_input).
func _advance_queued_garage_close() -> void:
	if not is_garage_open():
		_garage_close_queued = false
		return
	if _garage_overlay.is_busy():
		return
	_garage_close_queued = false
	if _garage_overlay.has_open_dialog():
		return
	_request_close_garage_overlay()


## The battle input the garage held goes back — unless one of the battle's own dialogs holds it meanwhile.
func _hand_back_after_garage() -> void:
	if _settings_dialog.visible or _placeholder_dialog.visible or _leave_dialog.visible:
		return
	_set_dialog_open(false)


func _on_garage_return_to_battle_requested() -> void:
	_request_close_garage_overlay()


## BATTLES in the in-battle garage: `showBattleSelect` drops the garage with `closeGarage()` — no request, so an equip
## made there is not applied — and asks "Leave the battle?" (PanelModel.as:1504-1510, :1520-1545). The battle stays held
## by the question; NO hands it back (_on_dialog_visibility_changed).
func _on_garage_leave_battle_requested() -> void:
	if not is_garage_open() or _garage_overlay.is_busy():
		return
	_free_garage_overlay()
	_on_top_bar_lobby_pressed()


## A click on the dim closes the garage (`blurBmpContainer1` CLICK → `eTG` → `showQuitDialog()`, PanelModel.as:439-440,
## :459-463). A Flash CLICK is the release over the dim; every mouse event here is taken so none reaches the battle.
func _on_garage_dim_gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button == null or _garage_dim == null:
		return
	_garage_dim.accept_event()
	if button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
		_request_close_garage_overlay()


## `battle.garage.closed` — `close_garage`, and `init_suicide_garage` when [param changed] (BattleController.as:1112-1121 →
## PanelModel.garageSelf :388-392): "changed" starts the garage countdown. An answer to an older close, or one that
## arrives while leaving or while the garage is open again (its next close asks again), changes nothing — the server's own
## countdown still applies a change it announced (WebSocketHub.PublishEquipmentTicksAsync). "Unchanged" — also the answer
## to an apply that changed nothing, or to a countdown whose change the garage no longer holds — ends the wait for our
## apply AND the garage countdown itself, running or already sent: there is nothing left to change, and a countdown left
## standing would keep its panel up and block Delete until the next death.
func _on_event_bus_garage_close_answered(_battle_id: String, seq: int, changed: bool) -> void:
	if seq != _garage_close_seq:
		return
	_garage_close_pending = false
	if not changed:
		_awaiting_equipment_apply = false
		if _self_destruct_is_garage:
			_end_self_destruct()
		return
	if _is_leaving or is_garage_open() or not is_spawned:
		return
	_start_equipment_countdown()


## `startGarageSuicide()` (TankModel.as:1613-1630): a controllable tank with no suicide under way counts down
## [constant GARAGE_SUICIDE_DELAY_MS] on the self-destruct panel (`showSuicideIndicator`, the same panel and text as the
## self-destruct, SuicideIndicator.as:49); any other tank — dead, held, or already counting down — applies at once. The
## tank stays drivable and can fire through the countdown, as for the self-destruct; Delete does nothing meanwhile.
func _start_equipment_countdown() -> void:
	if _player_tank.is_alive() and _player_tank.controls_enabled and not _awaiting_self_destruct \
			and _self_destruct_end_ms < 0:
		_self_destruct_end_ms = Time.get_ticks_msec() + GARAGE_SUICIDE_DELAY_MS
		_self_destruct_is_garage = true
		_suicide_indicator.show_countdown(float(GARAGE_SUICIDE_DELAY_MS) * 0.001)
		return
	var _sent: bool = _send_equipment_apply()


## `battle.equipment.apply` for our last close. False when the socket refused it.
func _send_equipment_apply() -> bool:
	_awaiting_equipment_apply = _send_combat(MSG_EQUIPMENT_APPLY, {"seq": _garage_close_seq})
	return _awaiting_equipment_apply


## A garage countdown still running when the local tank leaves the field another way (killed, a round restart) is applied
## now — the reference's "not controllable" branch (TankModel.as:1620-1628) — instead of being lost with a flag that
## survives the death, the reference bug (TankModel.as:803-832; DECISIONS G4). A countdown that has already sent its
## apply sends nothing more. The caller then ends the countdown (_end_self_destruct).
func _apply_pending_garage_change() -> void:
	if not _self_destruct_is_garage or _self_destruct_end_ms < 0 or _is_leaving:
		return
	_self_destruct_end_ms = -1
	var _sent: bool = _send_equipment_apply()


## `battle.equipment.changed` — `kill_tank1` + `res_user` + `res1_user` (BattleController.as:1101-1121, :1157-1213;
## TankModel.kill1 :834-860): a tank that was on the field explodes — with no death line and no kill line, `kill1` posts
## none; the "has changed equipment" line is the battle.notice that follows — and [constant EQUIPMENT_REBUILD_DELAY_MS]
## later it is re-created with the new equipment, still off the field (_run_equipment_rebuild). Ours also ends its
## countdown (`kill1` hides the panel, :849-857). A tank this client has not built yet is built later from the roster,
## which carries the new loadout, in the life state AppState now holds.
func _on_event_bus_equipment_changed(payload: Dictionary) -> void:
	var player_id: String = str(payload.get("playerId", ""))
	var own: bool = player_id == AppState.own_player_id()
	# While a leave waits for its answer only ours is held; another tank's change still takes it off the field here, as
	# the server did (see _on_event_bus_combat_state_updated).
	if own and _is_leaving:
		return
	if own:
		_awaiting_equipment_apply = false
		_end_self_destruct()
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank == null or (own and not is_spawned):
		return
	if bool(payload.get("destroyed", false)) and not tank.is_dead():
		# The change left a point too (the hub's DropKilledObjectives): its capture beam goes now, like a kill's.
		if _objective_field != null:
			_objective_field.drop_beams_of(player_id)
		var remote: RemoteTank = tank as RemoteTank
		if remote != null and not remote.has_pose():
			# Never drawn on this client: nothing to blow up where nobody has seen it.
			remote.remove_from_field()
		else:
			tank.apply_death("", maxf(float(payload.get("respawnInMs", 0)), 0.0) * 0.001)
	var new_look: Dictionary = _remote_look({"loadout": payload.get("loadout")})
	# The new loadout's protection modules reach the title at once (the roster that follows rebuilds them anyway).
	if _roster_titles.has(player_id) and payload.get("loadout") is Dictionary:
		(_roster_titles[player_id] as Dictionary)["resistances"] = _loadout_resistances(payload.get("loadout"))
	_equipment_rebuilds[player_id] = {
		"due_ms": Time.get_ticks_msec() + EQUIPMENT_REBUILD_DELAY_MS,
		"look": new_look,
	}
	# The new equipment's parts decode on worker threads during the 500 ms, so the re-creation finds them ready
	# (perf pass, research perf.md C1). So does isida's pack, when the new turret is isida (WeaponWarmup.prepare: a threaded
	# load request and nothing drawn — the warm-up itself needs the loading overlay and has none here).
	_prepare_look(new_look)
	WeaponWarmup.prepare(PackedStringArray([String(new_look["turret_id"])]))


## Re-creates every tank whose [constant EQUIPMENT_REBUILD_DELAY_MS] has run out.
func _advance_equipment_rebuilds() -> void:
	var now: int = Time.get_ticks_msec()
	for player_id: String in _equipment_rebuilds.keys():
		var entry: Dictionary = _equipment_rebuilds.get(player_id, {})
		if now >= int(entry.get("due_ms", 0)):
			_run_equipment_rebuild(player_id)


## `res_user` + `res1_user` for one tank: the same node re-dressed in its new equipment and kept off the field
## (PlayerTank.rebuild_off_field), exactly once — the roster that published the new loadout meanwhile left it alone
## (_sync_remote_tanks), and its signature is recorded so no later roster rebuilds it again. Ours takes the new turret
## onto the wire and its weapon's signals. Also run early when the tank's spawn arrives first
## (_on_event_bus_tank_respawned).
func _run_equipment_rebuild(player_id: String) -> void:
	var entry: Dictionary = _equipment_rebuilds.get(player_id, {})
	_equipment_rebuilds.erase(player_id)
	var tank: PlayerTank = _tank_for_player(player_id)
	if entry.is_empty() or tank == null:
		return
	var look: Dictionary = entry["look"]
	tank.set_meta(&"shot_effect_id", look.get("shot_effect", ""))
	tank.rebuild_off_field(String(look["hull_id"]), String(look["turret_id"]), look["paint"],
		look["hull_stats"], look["turret_stats"],
		int(look["hull_modification"]), int(look["turret_modification"]), String(look["paint_id"]),
		String(look["hull_skin"]), String(look["turret_skin"]))
	if tank == _player_tank:
		_local_turret_id = String(look["turret_id"])
		_local_turret_modification = int(look["turret_modification"])
		_local_signature = _look_signature(look)
		_connect_local_weapon()
		_update_bars()
	else:
		_remote_signatures[player_id] = _look_signature(look)
	# The server's word on the life (the combat-state record) over whatever the rebuild reset: its health and maximum.
	var state: Dictionary = AppState.combat_state(player_id)
	if not state.is_empty():
		_apply_server_health(tank, state)


## `battle.respawned.loadout`: what the server built this life from. The skins are read by the server at every spawn, so
## a skin mounted during the battle applies from the next respawn without counting as an equipment change — no
## self-destruct, no `battle.equipment.changed` (docs/GARAGE_2017_2019_SPEC.md §6.7.4). A spawn whose loadout signs differently from what the tank was built from re-dresses the
## tank here, off the field, right before it is placed — the same re-creation an equipment change runs
## ([method _run_equipment_rebuild]). A spawn without a loadout, or with the built one, changes nothing.
func _adopt_spawn_loadout(player_id: String, tank: PlayerTank, loadout_value: Variant) -> void:
	if not (loadout_value is Dictionary):
		return
	_spawn_loadouts[player_id] = loadout_value
	var look: Dictionary = _remote_look({"loadout": loadout_value})
	var built: String = _local_signature if tank == _player_tank else String(_remote_signatures.get(player_id, ""))
	if built.is_empty() or built == _look_signature(look):
		return
	_equipment_rebuilds[player_id] = {"due_ms": 0, "look": look}
	_run_equipment_rebuild(player_id)


## The look of a roster row for the sync: the roster decides the EQUIPMENT (hull, turret, their modifications, paint),
## while the skins of a tank that has spawned are the ones its last spawn carried
## ([member _spawn_loadouts]) for as long as the equipment is the same — a roster that still lists older skins then
## signs like the tank that is on the field and rebuilds nothing.
func _roster_look(player_id: String, row: Dictionary) -> Dictionary:
	var look: Dictionary = _remote_look(row)
	var spawned: Variant = _spawn_loadouts.get(player_id)
	if spawned is Dictionary:
		var spawn_look: Dictionary = _remote_look({"loadout": spawned})
		if _equipment_signature(spawn_look) == _equipment_signature(look):
			return spawn_look
	return look


## The local tank's look at map load: the loadout the server published on our own roster row — the one its
## `wrong_turret` check holds us to — and only without one (offline, a garage the server could not read) the garage's
## equipped set (_equipped_loadout). The two differ after an in-battle equip that was never applied (a garage closed
## through BATTLES, a battle without equipment change) and a later team switch reloads this screen: the roster is what the
## server fights with.
func _local_loadout() -> Dictionary:
	if not offline_preview:
		var own_id: String = AppState.own_player_id()
		for row: Dictionary in AppState.battle_roster(AppState.current_battle_id):
			if _read_string(row, "id") == own_id and row.get("loadout") is Dictionary:
				return _remote_look(row)
	return _equipped_loadout()


# --- Combat helpers -----------------------------------------------------------------------------


## One combat message. Fire-and-forget: `send_message()` answers false while the socket is not open
## and nothing here retries or reports it, exactly as `battle.leave` does — a refused shot is the
## server's business to log, not the HUD's to flash (§5.3).
func _send_combat(message_type: String, payload: Dictionary) -> bool:
	if offline_preview:
		return false
	return NetClient.send_message(message_type, payload)


## A vector as the wire carries one: three named doubles, camelCase, no converter — the shape §5.4
## fixes because nothing on this protocol carried a vector before it.
static func _vector_payload(value: Vector3) -> Dictionary:
	return {"x": value.x, "y": value.y, "z": value.z}


## The reverse: a `{ x, y, z }` object from a payload, ZERO when the key is missing or is not one.
static func _read_vector(source: Dictionary, key: String) -> Vector3:
	var value: Variant = source.get(key)
	if not (value is Dictionary):
		return Vector3.ZERO
	var fields: Dictionary = value
	return Vector3(_read_float(fields, "x"), _read_float(fields, "y"), _read_float(fields, "z"))


## A number from a payload; 0 when the key is missing or is not one. JSON numbers arrive as floats
## (docs/CONVENTIONS.md rule 6), but an integer-valued one may arrive as an int.
static func _read_float(source: Dictionary, key: String) -> float:
	var value: Variant = source.get(key)
	if value is float or value is int:
		return float(value)
	return 0.0


# --- HUD (docs/BATTLE_HUD_SPEC.md §2) ----------------------------------------------------------


## The HUD is one whole: it appears with the tank and is gone behind the loading overlay, the error
## state and a top-bar dialog. Hiding it also drops the scoreboard, so a dialog opened while Tab is
## held cannot leave the overlay standing behind it.
func _update_hud_visibility() -> void:
	var show_hud: bool = is_spawned and not _dialog_open and not _loading_overlay.visible
	# The spectator's H key hid the HUD (SpectatorCamera.set_hud_hidden): a dialog closing must not bring it back.
	if _spectator_camera != null and _spectator_camera.is_hud_hidden():
		show_hud = false
	_hud.visible = show_hud
	if _spectator:
		# The player's own pieces under the shared HUD: a spectator has no supplies and no reload.
		_supply_bar.visible = false
	if not show_hud:
		_set_scoreboard_visible(false)
		_bonus_label.visible = false
	elif _bonus_notice_left > 0.0:
		_bonus_label.visible = true


## Both bars from the tank's own numbers. Called once the tank is set up and spawned; after that
## health arrives through health_changed and the reload progress is polled in _process().
func _update_bars() -> void:
	_health_bars.set_health(_player_tank.get_health(), _player_tank.get_max_health())
	_health_bars.set_reload(_player_tank.get_reload_progress())
	_health_bars.set_team("" if _mode == MODE_DM else _team)
	%FieldScore.render_battle(_battle_with_scores(), _mode, AppState.own_player_id())


func _set_scoreboard_visible(show_board: bool) -> void:
	var wanted: bool = show_board and is_spawned and _hud.visible
	if wanted == _scoreboard.visible:
		return
	_scoreboard.visible = wanted
	if wanted:
		_refresh_scoreboard()
		_scoreboard_refresh_left = SCOREBOARD_REFRESH_SECONDS


## Redraws the scoreboard from the battle roster AppState caches for this battle (PROTOCOL.md
## "Battle": the red / blue arrays of PlayerRefs, each carrying the ping the server measured).
func _refresh_scoreboard() -> void:
	var battle: Dictionary = AppState.find_battle(AppState.current_battle_id)
	if battle.is_empty():
		battle = _battle
	# objectives fix pass: the round's own team scores (TDM kills, CTF captures, CP points — `battle.round.state`) ride
	# along, so the tables' team score is the one the bottom-right score field shows (research objectives.md §3.3 C10).
	var board: Dictionary = _with_pings(_battle_with_scores(battle))
	_scoreboard.render_battle(board, _mode, AppState.own_player_id(), _scoreboard_title())
	%FieldScore.render_battle(_battle_with_scores(battle), _mode, AppState.own_player_id())


## The battle with every roster row's `pingMs` taken from AppState, which is the one place the
## client keeps a ping: for the other players that is the value harvested from this very roster, and
## for the local player the number their own `heartbeat` carries every three seconds — which is the
## fresher of the two, and is why our own row has a ping in a battle of one and keeps moving between
## roster changes (PROTOCOL.md "Ping"). A player the server published no measurement for keeps no
## key at all, which is what makes the row draw an em dash instead of a frozen number.
static func _with_pings(battle: Dictionary) -> Dictionary:
	if battle.is_empty():
		return battle
	# Copied only as deep as the pings are written — the battle, the two team arrays and their rows — and not into the
	# rows' loadouts, which nothing here writes (perf pass, research perf.md C9: a deep copy of the whole roster at
	# every 1 Hz refresh). AppState's own battle is never touched either way.
	var copy: Dictionary = battle.duplicate()
	for team: String in [TEAM_RED, TEAM_BLUE]:
		var members: Variant = copy.get(team)
		if not (members is Array):
			continue
		var rows: Array = (members as Array).duplicate()
		copy[team] = rows
		for index: int in rows.size():
			if not (rows[index] is Dictionary):
				continue
			var member: Dictionary = (rows[index] as Dictionary).duplicate()
			rows[index] = member
			var ping: int = AppState.ping_ms(_read_string(member, "id"))
			if ping < 0:
				member.erase("pingMs")
			else:
				member["pingMs"] = ping
	return copy


## "Arena · Summer · Team Deathmatch (TDM)" — the HUD's own map label plus the mode.
func _scoreboard_title() -> String:
	var parts: PackedStringArray = PackedStringArray()
	if not _map_label.text.is_empty():
		parts.append(_map_label.text)
	if not _mode.is_empty():
		parts.append(tr("MODE_" + _mode))
	return LABEL_SEPARATOR.join(parts)


# --- HUD signal handlers -----------------------------------------------------------------------


## battle_create (docs/BATTLE_SPEC.md §8.5): a "No-supplies" (PRO) battle — `proBattle` on the Battle record — shows
## every supply slot empty and sends no use request, as the reference hands such a battle an empty inventory
## (InventoryController.java:48-59 → JSONUtils.parseDisabledInventory :127-132). Called wherever _battle is (re)read.
func _apply_battle_supply_rule() -> void:
	_supply_bar.set_supplies_disabled(bool(_battle.get("proBattle", false)))


## PlayerTank.health_changed: a new hull, a respawn, a repair kit or a server-sent health value. Supplies port: the
## repair kit's slot is FORCED-locked while the health is full, re-tested on every local health change — the reference's
## `setTankHealth` (client-main TankModel.as:1650-1659).
func _on_player_tank_health_changed(current_health: float, max_health: float) -> void:
	_health_bars.set_health(current_health, max_health)
	_health_bars.set_team("" if _mode == MODE_DM else _team)
	_supply_bar.set_forced_lock(SUPPLY_REPAIR_KIT, current_health >= max_health)


## A binding changed while the battle is on screen — the top bar's Settings dialog is the usual
## way. Only the overdrive logo's key label is the screen's own; the supply slots redraw
## their key labels from the same signal (BattleSupplyBar), and everything else here reads its action live.
func _on_input_bindings_changed() -> void:
	if is_node_ready():
		_refresh_overdrive_text()


## A roster change (a player joined, left, scored, or a new ping was measured) while the scoreboard
## is held open.
func _on_event_bus_battle_upserted(battle: Dictionary) -> void:
	if _read_string(battle, "id") != AppState.current_battle_id:
		return
	_battle = battle
	_apply_battle_supply_rule()
	_refresh_roster_titles()
	%FieldScore.render_battle(_battle_with_scores(), _mode, AppState.own_player_id())
	# Objectives port: a player's kills near the limit start the limit's wink outside CTF (FieldStatistics.updateUserKills).
	if _field_limits != null:
		_field_limits.apply_roster(battle)
	# Notifications: "<name> joined" / "<name> left" from the roster difference (BattleNotifications.sync_roster).
	_notifications.sync_roster(battle)
	# A join or a leave arrives on no other event, so this is where the other players' tanks appear
	# and disappear. It runs whether or not the scoreboard is open — a tank is not a HUD element — and
	# from the moment the map is up (_remote_tanks_live, set just before the first sync, a frame before
	# is_spawned), because a tank needs the world it is built into. Before that the only thing to do is
	# to forget the waiting stream of a player who has left, so that a player who left and came back
	# while this client was loading is not built at the pose they left from.
	if _remote_tanks_live:
		_sync_remote_tanks()
	elif not offline_preview:
		_forget_pending_off_roster(_roster_others())
	if not _scoreboard.visible:
		return
	_refresh_scoreboard()


## BATTLES on the battle's top bar. The original's panel enables it once a battle starts
## (client-main PanelModel.as:807) and a click in a battle asks first: "Leave the battle? Your score
## and fund will be lost." with YES / NO, the battle input locked meanwhile (PanelModel.as:1520-1545).
## YES is LeaveBattleDialog.leave_confirmed → _leave_battle(); NO hands the battle back.
func _on_top_bar_lobby_pressed() -> void:
	if _is_leaving:
		return
	_hold_for_dialog()
	_leave_dialog.open()


## GARAGE opens the garage OVER the running battle — `PanelModel.onButtonBarButtonClick` case GARAGE: `showGarage();
## isGarageSelect = true; lock()` (client-main PanelModel.as:1094-1098). It no longer leaves the battle (owner request of
## 2026-09-24: TankiVerse parity, DECISIONS G1/G5; docs/BATTLE_LIFECYCLE.md "Garage in battle").
func _on_top_bar_garage_pressed() -> void:
	_open_garage_overlay()


func _on_top_bar_shop_pressed() -> void:
	_hold_for_dialog()
	_shop_dialog = preload("res://scenes/lobby/dialogs/shop_dialog.gd").show_for(self)
	_shop_dialog.tree_exited.connect(_on_dialog_visibility_changed)


func _on_top_bar_missions_pressed() -> void:
	_hold_for_dialog()
	_placeholder_dialog.open(tr("TOP_MISSIONS"))


func _on_top_bar_friends_pressed() -> void:
	_hold_for_dialog()
	_placeholder_dialog.open(tr("TOP_FRIENDS"))


func _on_top_bar_clan_pressed() -> void:
	_hold_for_dialog()
	_placeholder_dialog.open(tr("TOP_CLAN"))


## This screen's own SettingsDialog, exactly as the lobby has one, so a GRAPHICS switch can be
## flipped without leaving the battle — the one situation _on_graphics_settings_changed() was written
## for (docs/ARCHITECTURE.md, docs/UI_SPEC.md). Nothing is reloaded behind it, and the battle stays in view:
## this instance's backdrop is the running game, blurred (battle.tscn sets SettingsDialog.Backdrop.BLURRED_GAME).
func _on_top_bar_settings_pressed() -> void:
	_hold_for_dialog()
	_settings_dialog.open()


## A top-bar button that opens a dialog over the battle holds the battle first (_set_dialog_open);
## _on_dialog_visibility_changed() hands it back when the dialog closes.
func _hold_for_dialog() -> void:
	if not is_spawned or _dialog_open:
		return
	_set_dialog_open(true)


## QUIT on the battle's top bar: leave the battle properly first (battle.leave, as BATTLES does), then
## close the socket and the game the way the lobby's own QUIT does.
func _on_top_bar_quit_pressed() -> void:
	if _is_quitting:
		return
	_is_quitting = true
	if not offline_preview and not AppState.current_battle_id.is_empty():
		var _sent: bool = NetClient.send_message("battle.leave", {})
	NetClient.disconnect_realtime()
	get_tree().quit()


# --- Helpers ----------------------------------------------------------------------------------


## Spawn markers of the loaded map (group MapLoader.GROUP_SPAWN_POINTS below this loader's map).
func _spawn_markers() -> Array[Node3D]:
	var markers: Array[Node3D] = []
	var map_root: Node3D = _loader.map_root
	if map_root == null or not is_instance_valid(map_root):
		return markers
	for node: Node in get_tree().get_nodes_in_group(MapLoader.GROUP_SPAWN_POINTS):
		if node is Node3D and map_root.is_ancestor_of(node):
			markers.append(node as Node3D)
	return markers


## { hull_id, turret_id, paint, paint_id, hull_stats, turret_stats, hull_modification,
## turret_modification, hull_skin, turret_skin } from
## AppState.garage (`equipped`, `skins` — docs/GARAGE_2017_2019_SPEC.md §6.2) +
## AppState.garage_catalog. The stats dictionaries are the owned modification's **whole** `stats` object
## — the physics needs every key the catalog publishes (PHYSICS_SPEC §3), so nothing is filtered here and
## PlayerTank fills in what is missing. Unknown pieces fall back to hunter / smoky / {} / "" and modification 0.
func _equipped_loadout() -> Dictionary:
	var garage: Dictionary = AppState.garage
	var equipped: Dictionary = {}
	var equipped_value: Variant = garage.get("equipped")
	if equipped_value is Dictionary:
		equipped = equipped_value
	var hull_id: String = _read_string(equipped, "hullId")
	if hull_id.is_empty():
		hull_id = DEFAULT_HULL_ID
	var turret_id: String = _read_string(equipped, "turretId")
	if turret_id.is_empty():
		turret_id = DEFAULT_TURRET_ID

	return _tank_look(hull_id, turret_id, _read_string(equipped, "paintId"),
		GarageFormat.owned_level(garage, hull_id), GarageFormat.owned_level(garage, turret_id),
		GarageFormat.mounted_id(garage, "skins", hull_id), GarageFormat.mounted_id(garage, "skins", turret_id),
		GarageFormat.mounted_id(garage, "shotEffects", turret_id))


## What a tank is built from, for ANY tank: { hull_id, turret_id, paint, paint_id, hull_stats,
## turret_stats, hull_modification, turret_modification } — the shape [method PlayerTank.setup]
## takes — plus the two values of docs/GARAGE_2017_2019_SPEC.md §6.2 the loadout carries since the Loadout screen
## was removed: `hull_skin` / `turret_skin` ("" = the standard look). Both are carried and signed
## ([method _look_signature]) and APPLIED: the tank is drawn with the skin's mesh
## and textures ([method PlayerTank.setup], TankModel.build; §4.4, §4.5) — local, remote and bot tanks alike, since all
## of them come through here. A skin is cosmetic (rule S1): it is not in `hull_stats` / `turret_stats`.
## Shared by the local tank ([method _equipped_loadout], from the garage) and every remote one
## ([method _remote_look], from the roster's published loadout), so the two can never dress a tank
## differently from the same four ids.
##
## [param paint] is the catalog paint's `{color, accent}` — the flat colours only `purple` and `nordic`
## are built from, the other paints being colormap files — and {} when the catalog has no such paint
## (which is the state before it has loaded). The stats are the modification's whole `stats` object,
## unfiltered, and {} while the catalog is missing.
##
## The levels are clamped, not just floored: TankModel.build() clamps the level to M0..M3 while
## GarageFormat.modification_stats() matches it exactly, so an out-of-range level would build the mesh of one
## modification and hand PlayerTank {} — which silently substitutes the hunter-M0 defaults for every
## physics key. One clamp keeps the mesh level and the stats level the same number.
static func _tank_look(hull_id: String, turret_id: String, paint_id: String, hull_level: int,
		turret_level: int, hull_skin: String = "", turret_skin: String = "", shot_effect: String = "") -> Dictionary:
	var paint: Dictionary = {}
	var paint_value: Variant = _find_catalog_item(paint_id).get("paint")
	if paint_value is Dictionary:
		paint = paint_value
	# A hull has levels 0..30 since 2026-11-05 (one model for all of them, TankParts.art_modification): clamp to the levels
	# the catalog entry has, so the stats are the level's own.
	var hull_modification: int = clampi(hull_level, 0, GarageFormat.max_modification(_find_catalog_item(hull_id), TankModel.MAX_MODIFICATION))
	var turret_modification: int = clampi(turret_level, 0, TankModel.MAX_MODIFICATION)
	return {
		"hull_id": hull_id,
		"turret_id": turret_id,
		"paint": paint,
		"paint_id": paint_id,
		"hull_stats": GarageFormat.modification_stats(_find_catalog_item(hull_id), hull_modification),
		"turret_stats": GarageFormat.modification_stats(_find_catalog_item(turret_id), turret_modification),
		"hull_modification": hull_modification,
		"turret_modification": turret_modification,
		"hull_skin": hull_skin,
		"turret_skin": turret_skin,
		"shot_effect": shot_effect,
	}


## The look of the tank a roster row describes: its `loadout` (`{ hullId, hullModification, turretId,
## turretModification, paintId }` and, each omitted when null, `turretSkinId`, `hullSkinId` —
## docs/PROTOCOL.md "PlayerRef.loadout") through [method _tank_look],
## or the screen's default hunter / smoky M0 with no paint when the row has none — a server that
## predates the field, or a garage it could not read (a null loadout is legal on the wire).
static func _remote_look(row: Dictionary) -> Dictionary:
	var loadout_value: Variant = row.get("loadout")
	if not (loadout_value is Dictionary):
		return _tank_look(DEFAULT_HULL_ID, DEFAULT_TURRET_ID, "", 0, 0)
	var loadout: Dictionary = loadout_value
	var hull_id: String = _read_string(loadout, "hullId")
	if hull_id.is_empty():
		hull_id = DEFAULT_HULL_ID
	var turret_id: String = _read_string(loadout, "turretId")
	if turret_id.is_empty():
		turret_id = DEFAULT_TURRET_ID
	return _tank_look(hull_id, turret_id, _read_string(loadout, "paintId"),
		int(_read_float(loadout, "hullModification")), int(_read_float(loadout, "turretModification")),
		_read_string(loadout, "hullSkinId"), _read_string(loadout, "turretSkinId"), _read_string(loadout, "shotEffectId"))


## [method TankModel.signature] of a look, followed by the two skin ids
## (docs/GARAGE_2017_2019_SPEC.md §7) — equal signatures build the same tank, so an unchanged one is never rebuilt.
static func _look_signature(look: Dictionary) -> String:
	return TankModel.signature(String(look["hull_id"]), String(look["turret_id"]), look["paint"],
		int(look["hull_modification"]), int(look["turret_modification"]), String(look["paint_id"])) \
		+ "|skin:%s:%s|shot:%s" % [String(look["hull_skin"]), String(look["turret_skin"]), str(look.get("shot_effect", ""))]


## The part of a look the ROSTER decides ([method _roster_look]): [method TankModel.signature] alone,
## without the skins a tank takes at its spawn.
static func _equipment_signature(look: Dictionary) -> String:
	return TankModel.signature(String(look["hull_id"]), String(look["turret_id"]), look["paint"],
		int(look["hull_modification"]), int(look["turret_modification"]), String(look["paint_id"]))


static func _find_catalog_item(item_id: String) -> Dictionary:
	if item_id.is_empty():
		return {}
	var catalog: Array = AppState.garage_catalog
	if not is_same(catalog, _catalog_indexed) or catalog.size() != _catalog_indexed_size:
		_catalog_index.clear()
		for entry: Variant in catalog:
			if entry is Dictionary:
				var entry_id: String = _read_string(entry as Dictionary, "id")
				if not _catalog_index.has(entry_id):
					_catalog_index[entry_id] = entry
		_catalog_indexed = catalog
		_catalog_indexed_size = catalog.size()
	return _catalog_index.get(item_id, {})


static func _read_setting(setting: String, default_value: String) -> String:
	var value: Variant = ProjectSettings.get_setting(setting, default_value)
	if value is String and not (value as String).is_empty():
		return value as String
	return default_value


static func _read_string(source: Dictionary, key: String) -> String:
	var value: Variant = source.get(key)
	if value is String:
		return value as String
	return ""


func _on_temperature_changed(player_id: String, temperature: float) -> void:
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank != null:
		tank.apply_temperature(temperature)
		# The freeze slow rides the same event (docs/RSC_PORT_SPEC.md §4.7 `slowFactor`, 1.0 when absent); NetClient has
		# merged the payload into the combat state just before emitting it.
		tank.apply_freeze_slow(float(AppState.combat_state(player_id).get("slowFactor", 1.0)))


func _install_overdrive_hud() -> void:
	# A spectator has no overdrive to charge.
	if _spectator:
		return
	# Owner request of 2026-11-05: the overdrive is RSC's logo in the bottom-left corner of the HUD, used with Shift (the
	# supply-bar slot with a star on it, of 2026-10-14, is gone). The logo is a picture: the key alone uses it.
	_overdrive_button = BattleOverdriveLogo.new()
	_overdrive_button.name = "OverdriveLogo"
	_overdrive_button.set_key_text(InputBindings.get_binding_text(InputBindings.ACTION_OVERDRIVE))
	_hud.add_child(_overdrive_button)

func _activate_overdrive() -> void:
	if offline_preview or _is_leaving or not is_spawned or not _player_tank.is_alive(): return
	# The logo is ready only at a full charge (_on_overdrive_charge). A press the server has no charge for is answered
	# `too_soon`, which the toast reads as "Your weapon is still reloading".
	if _overdrive_button == null or not _overdrive_button.can_use() or not _battle_allows_overdrive(): return
	NetClient.send_message("battle.overdrive", {})

func _on_overdrive_charge(charge: float) -> void:
	if _overdrive_button == null: return
	_overdrive_charge = clampf(charge, 0.0, 1.0)
	_overdrive_button.set_charge(_overdrive_charge)

## The logo's key: the one bound to the action now (Shift unless the player moved it). Redrawn on a rebind too
## ([method _on_input_bindings_changed]), so it never names a key the player no longer has; the charge it shows is the
## last one the server published.
func _refresh_overdrive_text() -> void:
	if _overdrive_button == null: return
	_overdrive_button.set_key_text(InputBindings.get_binding_text(InputBindings.ACTION_OVERDRIVE))
	_overdrive_button.set_charge(_overdrive_charge)

func _on_overdrive_activated(player_id: String) -> void:
	var tank: PlayerTank = _tank_for_player(player_id)
	if tank == null: return
	# The opening is RSC's (owner request of 2026-11-05): the sphere of sparkles and the original's sound, see
	# OverdriveSparkles.
	var _sparkles: OverdriveSparkles = OverdriveSparkles.play(tank)
	# The overdrive grants the four effects at once, each a `battle.effect.started` that would light the tank in a supply's
	# colour on top of the sparkles: they are held back for [constant OVERDRIVE_QUIET_MS], and one that came first is cut.
	_highlight_quiet_until_ms[player_id] = Time.get_ticks_msec() + OVERDRIVE_QUIET_MS
	tank.stop_supply_highlight()
	SupplyColumn.cut(tank)
	if player_id == AppState.own_player_id(): _on_overdrive_charge(0.0)


## The larger original Smoky critical flash follows the server roll, so spectators see the same result.
func _on_event_bus_weapon_critical(payload: Dictionary) -> void:
	var tank: PlayerTank = _tank_for_player(_read_string(payload, "playerId"))
	if tank != null:
		_play_critical_impact(tank)


func _play_critical_impact(tank: PlayerTank) -> void:
	var field: WeaponField = WeaponField.for_node(tank)
	if field == null:
		return
	var path: String = str(ShotEffects.data().get("critical", ""))
	var sheet: WeaponAssets.Sheet = WeaponAssets.sheet(path, 1, 1, 30.0)
	BillboardSheet.play(field, sheet, tank.global_position + Vector3.UP * 1.5, 3.75, 0.0, true)
