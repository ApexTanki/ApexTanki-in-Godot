class_name BattleMouseControl
extends Node
## Mouse control in a battle (docs/CONTROLS_SPEC.md §3; the owner's "add mouse control from TankiVerse in
## the settings"): the mouse half of the decompiled original's BattleInputServiceImpl
## (client-to-original alternativa/tanks/services/battleinput/BattleInputServiceImpl.as) — when the mouse
## is captured, what releases it, what brings it back, and what the captured mouse's buttons, movement and
## wheel mean. What they DO to the tank is [PlayerTank]'s (its "Mouse control" section, the original's
## LocalTurretController / FollowCameraController / LocalShaftController listeners).
##
## TankiVerse (client-main) supplies the settings page and its defaults; its battle code is an unfinished
## copy of the original's (the turret at the hull's speed, keys that never release the mouse, both Y
## options ignored), so the battle behaviour here is the original's.
##
## Capture ("mouse lock"). With InputBindings.mouse_control_enabled() on — the shipped default since 0.2.1, the
## owner's decision of 2026-09-26 and the original's own (SettingsService.as:229-232; the dev tools start OFF,
## InputBindings.TOOL_MOUSE_CONTROL) — a left click anywhere on the battle view that the HUD did not take, the
## original's `target == stage`, captures the mouse and fires nothing (onLeftMouseDown, :162-189). The click
## reaches this node through _unhandled_input, so every Control above the battle screen must let it pass:
## main.tscn's Main and ScreenContainer are MOUSE_FILTER_IGNORE for exactly this (0.2.0 left them at STOP, and
## no click ever engaged — the 0.2.1 fix; battle_chat_check phase 5 reproduces it). Flash could only lock the mouse in fullscreen, so the original's click
## first switched to fullscreen; here the mouse is captured in whatever window mode the game runs
## (ASSUMPTION A-FS), and [member _engaged] stands for the original's `isFullScreen`: the player asked for
## mouse control and has not left it with Esc.
##
## What releases it, and what brings it back:
##   * an INPUT LOCK — the battle chat and every dialog over the battle (the Settings / placeholder /
##     leave dialogs, the in-battle garage): the original's CHAT / MODAL_DIALOG locks, which release the
##     mouse and every held action (lock(), :280-303); when the last one clears the mouse is captured
##     again if the player is still engaged (unlock(), :305-332);
##   * the STATISTICS lock — the held Tab scoreboard and the round's results: `lockMouseLocking(BATTLE_STATS)`
##     (StatisticsTable.as:62-80, :104-110), released and recaptured the same way (:334-358);
##   * a keyboard turret key (and, in Shaft's aim, a steer / drive key): `releaseMouse()` (LocalTurretController
##     .as:83-113, LocalShaftController.as:235-240); the player stays engaged, so a dialog closing later
##     recaptures, as the original's still-fullscreen stage did;
##   * Esc while captured: the Flash fullscreen exit, which unlocks and ends the mouse actions (onFullScreen,
##     :248-268) — ends the engagement too. Esc is not taken while the mouse is free, so it keeps closing the
##     chat or a dialog as before (ASSUMPTION: Flash's Esc left fullscreen whatever else it did);
##   * the game losing the OS focus, alt-tab (ASSUMPTION: Flash left fullscreen with the focus; the original's
##     DEACTIVATE only released the held actions, :140-160) — ends the engagement too;
##   * the option switched off, the battle not live (loading, leaving, quitting): `canLockMouse` (:499-502).
##
## While captured the left button is the SHOT action and the right one LOOK_AROUND (:45-46, :162-207); both,
## the movement (:209-228; the first movement after a capture is dropped, `mouseJustLocked`) and the wheel
## (:230-242) are taken in _input(), before the GUI, so a captured click never lands on a HUD control that
## happens to sit under the hidden cursor. With the mouse free the right button has no action (it belonged to the
## smoke grenade, removed on 2026-10-15) and the left one fires through PlayerTank's latch as before.
##
## The state the tools assert is [method is_locked] / [method is_engaged]: the headless display server
## reads Input.mouse_mode back as VISIBLE whatever was set (measured, Godot 4.7.2).

## Flash's MouseEvent.delta of one wheel notch. ASSUMPTION: 3, the Windows default Flash reported (the
## reference's per-notch delta is an OS setting); a high-resolution wheel's fraction of a notch scales it.
const WHEEL_NOTCH_DELTA: float = 3.0
## The actions whose press or release releases the mouse during Shaft's aim, besides the three turret keys:
## LocalShaftController's action map (:65-76) — chassis left / right turn the turret, forward / back the
## elevation.
const SHAFT_AIM_KEYS: Array[StringName] = [
	InputBindings.ACTION_TURRET_LEFT, InputBindings.ACTION_TURRET_RIGHT, InputBindings.ACTION_TURRET_CENTER,
	InputBindings.ACTION_TURN_LEFT, InputBindings.ACTION_TURN_RIGHT,
	InputBindings.ACTION_MOVE_FORWARD, InputBindings.ACTION_MOVE_BACK,
]

var _tank: PlayerTank = null
## Predicates of the battle screen (see [method setup]); an invalid one reads false.
var _input_locked: Callable = Callable()
var _mouse_lock_locked: Callable = Callable()
var _allowed: Callable = Callable()
## `isFullScreen`: the player engaged mouse control with a click and has not left it (Esc, focus loss).
var _engaged: bool = false
## `stage.mouseLock`: the mouse is captured.
var _locked: bool = false
## `mouseJustLocked` (:34, :209-228, :471-476): the movement right after a capture is dropped.
var _just_locked: bool = false
## The two lock predicates as the previous frame saw them: the mouse comes back on a lock's falling EDGE
## only, so a keyboard release inside an unlocked battle stays released.
var _was_input_locked: bool = false
var _was_mouse_lock_locked: bool = false
## LocalShaftController's `initialKeyboardActions` (:106-111, :143-152): the Shaft keys already held when
## its aim started with the mouse captured; each one's next event is ignored instead of releasing the mouse.
var _shaft_initial_keys: Dictionary[StringName, bool] = {}
var _was_chassis_locked: bool = false
## True once this node set Input.mouse_mode, so leaving the battle gives the cursor back exactly once.
var _captured_cursor: bool = false


## [param tank] is the local tank. [param input_locked]: the chat or a dialog holds the battle (the
## original's input locks). [param mouse_lock_locked]: the scoreboard or the results table is up
## (MouseLockLockType.BATTLE_STATS). [param allowed]: the battle is live and may take the mouse at all
## (`isMouseLockAllowed`, the INACTIVE_BATTLE lock). Each is a `func() -> bool`.
func setup(tank: PlayerTank, input_locked: Callable, mouse_lock_locked: Callable, allowed: Callable) -> void:
	_tank = tank
	_input_locked = input_locked
	_mouse_lock_locked = mouse_lock_locked
	_allowed = allowed
	_was_input_locked = _read(_input_locked)
	_was_mouse_lock_locked = _read(_mouse_lock_locked)


## True while the mouse is captured (`stage.mouseLock`).
func is_locked() -> bool:
	return _locked


## True while mouse control is engaged (the original's fullscreen): a released lock comes back by itself.
func is_engaged() -> bool:
	return _engaged


## `canLockMouse` (:499-502): allowed, no statistics lock, and the player's "Mouse controls" on.
func can_lock() -> bool:
	return InputBindings.mouse_control_enabled() and _read(_allowed) and not _read(_mouse_lock_locked)


## True for the click that captures the mouse — a left press on the battle view while the mouse is free,
## the battle unlocked and a capture possible. PlayerTank asks this before it arms its fire latch, so the
## capturing click never fires (onLeftMouseDown, :176-179).
func claims_click(event: InputEventMouseButton) -> bool:
	return event != null and event.pressed and event.button_index == MOUSE_BUTTON_LEFT \
		and not _locked and not _read(_input_locked) and can_lock()


## The lock rules that follow the battle's state rather than an event (lock / unlock / lockMouseLocking /
## unlockMouseLocking, :280-358).
func _process(_delta: float) -> void:
	if _tank == null or not is_instance_valid(_tank):
		return
	var input_locked: bool = _read(_input_locked)
	var stats_locked: bool = _read(_mouse_lock_locked)
	if _locked and (input_locked or not can_lock()):
		_set_locked(false)
		if input_locked:
			# lock() releases every active action, the left button's SHOT with them (:296-300).
			_tank.mouse_shot_held = false
	var lock_cleared: bool = (_was_input_locked and not input_locked) or (_was_mouse_lock_locked and not stats_locked)
	if lock_cleared and _engaged and not _locked and not input_locked and can_lock():
		_set_locked(true)
	_was_input_locked = input_locked
	_was_mouse_lock_locked = stats_locked
	var chassis_locked: bool = _tank.is_chassis_locked()
	if chassis_locked and not _was_chassis_locked:
		_shaft_initial_keys.clear()
		if _locked:
			for action: StringName in SHAFT_AIM_KEYS:
				if InputMap.has_action(action) and Input.is_action_pressed(action):
					_shaft_initial_keys[action] = true
	_was_chassis_locked = chassis_locked


## The captured mouse's buttons, movement and wheel, taken before the GUI; the keys that release it; Esc.
func _input(event: InputEvent) -> void:
	if _tank == null or not is_instance_valid(_tank):
		return
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null:
		_on_mouse_button(button)
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null:
		if not _locked:
			return
		if _just_locked:
			_just_locked = false
		else:
			# screen_relative, not relative: the device's own counts. A captured mouse on Windows is read through raw
			# input, so the pointer speed, "Enhance pointer precision" and the window's stretch are not in them, and
			# the engine's accumulated input only sums a frame's reports into this one event before that frame is
			# processed — nothing between the hand and the tank accelerates (docs/CONTROLS_SPEC.md §3.4).
			_tank.on_mouse_relative(motion.screen_relative)
		get_viewport().set_input_as_handled()
		return
	if _locked and event is InputEventKey and event.is_pressed() and not event.is_echo() \
			and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		# The fullscreen exit (onFullScreen(false), :248-268): both mouse actions end, the mouse is free.
		_engaged = false
		_tank.mouse_shot_held = false
		_set_locked(false)
		get_viewport().set_input_as_handled()
		return
	if event.is_echo() or _read(_input_locked):
		return
	if _releases_mouse(event):
		_tank.exit_mouse_look()
		if _locked:
			_set_locked(false)


func _on_mouse_button(button: InputEventMouseButton) -> void:
	if not button.pressed:
		# onLeftMouseUp / onRightMouseUp end their action whatever the lock (:191-194, :204-207).
		if button.button_index == MOUSE_BUTTON_LEFT:
			_tank.mouse_shot_held = false
		elif button.button_index == MOUSE_BUTTON_RIGHT:
			_tank.set_look_around(false)
	if not _locked:
		return
	if button.pressed:
		match button.button_index:
			MOUSE_BUTTON_LEFT:
				_tank.mouse_shot_held = true
			MOUSE_BUTTON_RIGHT:
				_tank.set_look_around(true)
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				var notch: float = button.factor if button.factor > 0.0 else 1.0
				var delta: int = roundi(WHEEL_NOTCH_DELTA * notch)
				# Flash's delta is positive for a notch rolled away from the player (wheel up).
				_tank.add_camera_wheel(delta if button.button_index == MOUSE_BUTTON_WHEEL_UP else -delta)
	get_viewport().set_input_as_handled()


## A turret key's press or release (LocalTurretController.rotateLeft / rotateRight fire on both, center on
## the press with neither direction held, :83-113); during Shaft's aim also the steer and drive keys
## (LocalShaftController.as:65-76, :235-240), except a key that was already held when the aim began.
func _releases_mouse(event: InputEvent) -> bool:
	# Keys only: InputBindings offers a mouse button to Fire alone (MOUSE_ACTIONS).
	if not event is InputEventKey:
		return false
	var keys: Array[StringName] = [InputBindings.ACTION_TURRET_LEFT, InputBindings.ACTION_TURRET_RIGHT,
		InputBindings.ACTION_TURRET_CENTER]
	if _tank.is_chassis_locked():
		keys = SHAFT_AIM_KEYS
	for action: StringName in keys:
		if not InputMap.has_action(action) or not event.is_action(action):
			continue
		if _tank.is_chassis_locked() and _shaft_initial_keys.has(action):
			var _forgotten: bool = _shaft_initial_keys.erase(action)
			return false
		if action == InputBindings.ACTION_TURRET_CENTER:
			return event.is_pressed() and not Input.is_action_pressed(InputBindings.ACTION_TURRET_LEFT) \
				and not Input.is_action_pressed(InputBindings.ACTION_TURRET_RIGHT)
		return true
	return false


## The engaging click: a left press the GUI did not take, on a live, unlocked battle (:162-189, without the
## fullscreen switch — A-FS).
func _unhandled_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if _tank == null or not is_instance_valid(_tank) or not claims_click(button):
		return
	_engaged = true
	_set_locked(true)
	get_viewport().set_input_as_handled()


## The game losing the OS focus (alt-tab, a click on another program). Only the APPLICATION notification: the main
## window's WM_WINDOW_FOCUS_OUT also arrives whenever one of the battle's own dialogs (an embedded Window) takes the
## focus (measured), and a dialog is an input lock, whose end must bring the mouse back rather than find it disengaged.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_engaged = false
		if _tank != null and is_instance_valid(_tank):
			_tank.mouse_shot_held = false
			_tank.set_look_around(false)
		_set_locked(false)


func _exit_tree() -> void:
	if _captured_cursor:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_captured_cursor = false


## `setMouseLock` (:471-487): capture or free the cursor, arm `mouseJustLocked` on a capture, tell the tank.
## A capture's end also ends the right button's look-around (the locks that end a capture end the mouse
## actions, :264-266, :296-300).
func _set_locked(locked: bool) -> void:
	if locked == _locked:
		return
	_locked = locked
	if locked:
		_just_locked = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if locked else Input.MOUSE_MODE_VISIBLE
	_captured_cursor = locked
	if _tank == null or not is_instance_valid(_tank):
		return
	if not locked:
		_tank.set_look_around(false)
	_tank.on_mouse_lock(locked)


static func _read(predicate: Callable) -> bool:
	return predicate.is_valid() and bool(predicate.call())
