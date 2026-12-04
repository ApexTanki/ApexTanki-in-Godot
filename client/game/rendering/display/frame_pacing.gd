class_name FramePacing
extends RefCounted
## FramePacing — how fast frames are made and how the window shows them: the FPS mode (Engine.max_fps: 60
## frames a second, or the refresh rate of the monitor the window is on), the poll that re-reads that
## refresh rate, the two ceilings an unfocused game runs under, the presentation mode (no VSync, always)
## and the window mode with its full-screen toggle (F11 itself is read by GraphicsSettings._input()) and,
## since 2026-10-13, the size the Resolution row gives a window. All
## of it is process-global, not per-viewport render state.
## It reads the player's choices from the RenderOptions it is given and writes none of them; the one thing it
## tells that model is the size of the screen the window is on (measure_screen_size()), which the Resolution
## row's list and its 3D scale are worked out from.
##
## resolution — native / <W>x<H> (default native; 2026-10-13. A deliberate departure from the original, whose
## window was the browser's: docs/GRAPHICS_SPEC.md §3.13)
##   In a WINDOW the row is the window's size: apply_window_resolution() gives its client area W × H pixels and
##   centres it on the screen it is on; "native" puts back the size and place the window had before the row
##   first moved it, and never touches a window the row did not move.
##   In BORDERLESS and FULL SCREEN the window covers the screen and the row is the size the whole picture is drawn at
##   and then stretched over the screen from, aspect ratio ignored (RenderOptions.stretch_size(), applied by
##   ViewportRules.apply_content_stretch(); owner request of 2026-10-15) — the engine has no display-mode
##   switching, so an exclusive full-screen window always has the monitor's own resolution.
##
## Engine.max_fps and the window's VSync mode have one writer in the shipped game: apply_display(). The
## loading screen's unfocused throttle asks for its lower ceiling through set_background_fps_limit()
## (GraphicsSettings.set_background_fps_limit()) instead of writing Engine.max_fps itself.
##
## fps_mode — Adaptive / Unlocked, a drop-down (default Adaptive; the owner's request of 2026-10-09, in
## place of the FPS slider and its steps)
##   Adaptive  holds the game at ADAPTIVE_FPS, 60 frames a second, on every monitor.
##   Unlocked  holds it at the refresh rate of the monitor the window is on (refresh_fps(): 239.76 Hz is
##             240 frames a second), and never above it: the owner's rule is that there is no unlimited
##             frame rate. A monitor whose refresh rate the driver does not report is taken for a 60 Hz
##             one (UNKNOWN_REFRESH_FPS).
##   The refresh rate is re-read every RenderConstants.REFRESH_POLL_SECONDS, so moving the window to
##   another monitor or changing the display mode moves the Unlocked cap with it.
##
## WHEN THE REFRESH RATE IS READ. GraphicsSettings._ready() takes the first reading
## (measure_refresh_rate()) before its first apply, so the very first frame is already capped; then a
## Timer child of that autoload re-reads it every REFRESH_POLL_SECONDS (start_refresh_poll(); not under
## --headless, which has no screen). When it changes, the cap is re-applied and
## [signal screen_changed] is emitted — the one change no setter makes — which GraphicsSettings
## passes on as its own changed signal, so an open settings screen shows the new rate. The same poll re-reads
## the screen's size and emits the same signal when that moved: the Resolution row lists what the new screen
## holds.

## Emitted by the poll after the refresh rate (the cap is applied again by then) or the size of the screen the
## window is on moved.
signal screen_changed

## The ceiling this script holds while the application has no focus, frames per second
## (set_application_focused()).
const UNFOCUSED_FPS_LIMIT: int = 30
## What the Adaptive FPS mode holds the game at, frames per second.
const ADAPTIVE_FPS: int = 60
## What the Unlocked FPS mode holds the game at on a monitor whose refresh rate is not known (a driver that
## does not report one), frames per second: a 60 Hz panel is assumed, never "no cap".
const UNKNOWN_REFRESH_FPS: int = 60
## The smallest client area a plain window may be dragged to, which the interface is laid out for (the window's min_size,
## set at start-up by scenes/main/main.gd through window_min_size()). A Resolution row below it in either direction
## - 1024 x 768 - lowers the minimum to that row's own size while the row is in force in a window, so the window can
## be exactly the aspect ratio the row names instead of the 1280 x 768 the minimum would make of it.
const MIN_WINDOW_SIZE: Vector2i = Vector2i(1280, 720)
## The frame of a window the OS has not measured yet (just back from full screen): 8 px borders either side, a 31 px
## title bar and an 8 px bottom border - what a Windows 10/11 window carries at 100 % scaling.
const FRAME_FALLBACK: Vector2i = Vector2i(16, 39)

## The option model the FPS mode, a dev tool's cap or uncapped mode, and the window mode are read from.
var _options: RenderOptions = null
## The refresh rate, Hz, of the screen the window is on, as last measured; REFRESH_RATE_UNKNOWN until
## then and under --headless.
var _measured_refresh_rate: float = RenderConstants.REFRESH_RATE_UNKNOWN
## > 0 while a dev tool's simulate_refresh_rate() stands in for the measured refresh rate.
var _simulated_refresh_rate: float = 0.0
## The loading screen's unfocused ceiling, frames per second (set_background_fps_limit()); 0 = none.
var _background_fps_limit: int = 0
## This script's own ceiling while the application has no focus (set_application_focused()), frames per second;
## 0 = none. Kept apart from _background_fps_limit, so a loading screen that leaves while the window is still
## unfocused clears only its own ceiling, and frame_cap() holds the lower of the two.
var _unfocused_fps_limit: int = 0
## The Timer that re-reads the refresh rate every REFRESH_POLL_SECONDS; null under --headless.
var _refresh_timer: Timer = null
## True while a dev tool's simulate_screen_size() stands in for the screen the window is on: the poll leaves the
## model's screen size alone meanwhile.
var _screen_size_simulated: bool = false
## True while the Resolution row holds the window at a size of its own, and the client size and position the
## window had before the row first moved it — what "native" puts back (apply_window_resolution()).
var _window_resized: bool = false
var _native_window_rect: Rect2i = Rect2i()
## True while the Resolution row holds the window's minimum size under MIN_WINDOW_SIZE (apply_window_resolution()).
var _min_size_relaxed: bool = false


func _init(options: RenderOptions) -> void:
	_options = options


# --- The FPS mode and the refresh rate -----------------------------------------------------------


## What Engine.max_fps is held to by the FPS mode right now, frames per second: mode_fps() of the player's
## mode on refresh_rate() — or a dev tool's own cap (RenderOptions.tool_fps_cap()), or 0 (uncapped) while
## a dev tool runs on tool defaults, or a --headless process runs, and has set neither a cap nor a mode.
## The loading screen's unfocused ceiling (set_background_fps_limit()) is deliberately not part of it.
func effective_fps() -> int:
	if _options.fps_uncapped():
		return 0
	if _options.tool_fps_cap() > 0:
		return _options.tool_fps_cap()
	return mode_fps(_options.fps_mode(), refresh_rate())


## The refresh rate, Hz, of the screen the window is on, as last measured (by GraphicsSettings._ready(),
## then every REFRESH_POLL_SECONDS): DisplayServer.screen_get_refresh_rate() of
## DisplayServer.window_get_current_screen(). REFRESH_RATE_UNKNOWN (−1) under --headless or when the
## driver does not report one. While a dev tool simulates a refresh rate, that value instead.
func refresh_rate() -> float:
	if _simulated_refresh_rate > 0.0:
		return _simulated_refresh_rate
	return _measured_refresh_rate


## The last reading itself, whatever a dev tool simulates.
func measured_refresh_rate() -> float:
	return _measured_refresh_rate


## Replaces the last reading until the poll takes the next one. Nothing in the game calls it:
## tools/display_check.gd plants a stale reading (through GraphicsSettings' member of the same name) to
## prove that the poll re-applies the cap.
func set_measured_refresh_rate(hz: float) -> void:
	_measured_refresh_rate = hz


## The frames per second FPS mode [param mode] holds the game at on a monitor refreshing at
## [param refresh_hz]: ADAPTIVE_FPS for RenderOptionText.FPS_MODE_ADAPTIVE (and for anything that is not a
## mode), refresh_fps() for FPS_MODE_UNLOCKED. Never 0: no mode runs uncapped.
static func mode_fps(mode: String, refresh_hz: float) -> int:
	if mode == RenderOptionText.FPS_MODE_UNLOCKED:
		return refresh_fps(refresh_hz)
	return ADAPTIVE_FPS


## The frame rate that matches a monitor refreshing at [param refresh_hz]: the refresh rate to the nearest
## whole frame (239.76 Hz is 240, 59.94 Hz is 60, 144 Hz is 144), or UNKNOWN_REFRESH_FPS when it is not
## known (<= 0: --headless, a driver that does not report one).
static func refresh_fps(refresh_hz: float) -> int:
	if refresh_hz <= 0.0:
		return UNKNOWN_REFRESH_FPS
	return maxi(roundi(refresh_hz), 1)


## A temporary ceiling under the FPS mode's cap, frames per second; 0 clears it. While one is set,
## Engine.max_fps = min(effective_fps(), [param fps]) — just [param fps] while a dev tool runs
## uncapped. Its one user is the loading screen's unfocused throttle (AnimatedBackground.idle_fps): a
## full-screen shader behind a window nobody is looking at. It persists nothing and emits nothing —
## the player's FPS mode has not changed, and effective_fps() does not include it. A negative value
## warns and clears. It is not the only ceiling: clearing it never lifts the one this script holds itself
## while the application is unfocused (_unfocused_fps_limit), so a loading screen freed in an unfocused
## window leaves the game on that one.
func set_background_fps_limit(fps: int) -> void:
	var limit: int = fps
	if limit < 0:
		push_warning("GraphicsSettings: background FPS limit %d is negative; cleared instead." % fps)
		limit = 0
	if limit == _background_fps_limit:
		return
	_background_fps_limit = limit
	apply_display()


## Dev tools only: stands in [param hz] for the measured refresh rate of the window's monitor, so the
## Unlocked mode's cap (effective_fps()) can be checked for any panel on any machine; hz <= 0 goes back to
## the measured rate. Ignored with a warning while changes persist
## (i.e. unless the process runs on tool defaults): the shipped game only ever caps against a refresh
## rate it measured. Applies at once; true when it was taken, and GraphicsSettings then emits its
## changed signal.
func simulate_refresh_rate(hz: float) -> bool:
	if _options.persists_changes():
		push_warning("GraphicsSettings: simulate_refresh_rate(%s) is for dev tools on use_tool_defaults(); ignored." % hz)
		return false
	_simulated_refresh_rate = hz if hz > 0.0 else 0.0
	apply_display()
	return true


## The application lost or regained focus (GraphicsSettings._notification()): an unfocused game is held
## to UNFOCUSED_FPS_LIMIT, whatever the FPS mode says, and gets its own cap back with the focus.
func set_application_focused(focused: bool) -> void:
	_unfocused_fps_limit = 0 if focused else UNFOCUSED_FPS_LIMIT
	apply_display()


## The cap in force: the FPS mode's (effective_fps()), under the loading screen's unfocused ceiling and
## under this script's own while one is set; 0 only while a dev tool or a --headless process runs uncapped.
func frame_cap() -> int:
	var cap: int = effective_fps()
	for limit: int in [_background_fps_limit, _unfocused_fps_limit]:
		if limit > 0:
			cap = limit if cap <= 0 else mini(cap, limit)
	return cap


## The frame-rate cap and the presentation mode. Process-global, so they are applied here once per
## GraphicsSettings.apply_all() — and on their own by the FPS mode's setter, set_background_fps_limit(),
## simulate_refresh_rate(), set_application_focused() and the refresh-rate poll — rather than per viewport.
##
## THE FRAME RATE is the FPS mode's (the owner's request of 2026-10-09): Engine.max_fps = effective_fps()
## — 60, or the refresh rate of the monitor the window is on — or the lower of that and the loading
## screen's unfocused ceiling while set_background_fps_limit() holds one (and this script's own while the
## application is unfocused, set_application_focused()). It is 0 (uncapped) only while a dev tool runs on
## tool defaults or a --headless process has set no cap; the shipped game always has a cap.
##
## PRESENTATION: NO VSYNC AT ALL (the owner's request of 2026-10-09: "delete vsync from the game
## entirely"). The window presents with VSYNC_DISABLED, the engine's immediate mode: a finished frame goes
## to the screen at once, without waiting for the display's refresh. Before this the window presented in
## VSYNC_MAILBOX, which is itself one of the engine's VSync modes (it waits for the refresh and shows the
## newest whole frame); it went with the rest. What that means for the picture, so nobody has to rediscover
## it: Engine.max_fps is timed by the CPU with no tie to the display's refresh, so with nothing
## synchronising the two a frame can be swapped in while the panel is part-way down the screen, and the
## seam between the old frame and the new one shows as a tear line in fast motion. Capping at the refresh
## rate (Unlocked) or at a divisor of it (Adaptive on a 120 or 240 Hz panel) keeps the seam slow-moving
## rather than gone; a variable-refresh display (G-Sync / FreeSync) removes it.
## project.godot creates the window with display/window/vsync/vsync_mode=0 already, so nothing is presented
## in another mode before this runs; the mode is asked for again only when the window reports another one
## (a dev tool that set its own), because every request makes the engine rebuild the window's swapchain.
## A GPU driver profile that forces vertical sync on overrides the request for every graphics API while
## the engine still reports the requested mode; what a window really presents has to be measured
## (tools/vsync_probe.gd), not read back from window_get_vsync_mode().
## Under --headless there is no window (the render tools), so only Engine.max_fps is written — 0 until
## the process sets a cap itself (RenderOptions.load_stored()).
func apply_display() -> void:
	Engine.max_fps = frame_cap()
	if RenderBackend.is_headless():
		return
	if DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)


## Reads the refresh rate of the screen the window is on now into _measured_refresh_rate:
## REFRESH_RATE_UNKNOWN under --headless (no screen) or when the driver reports none (<= 0).
func measure_refresh_rate() -> void:
	if RenderBackend.is_headless():
		_measured_refresh_rate = RenderConstants.REFRESH_RATE_UNKNOWN
		return
	var screen: int = DisplayServer.window_get_current_screen()
	var hz: float = DisplayServer.screen_get_refresh_rate(screen) if screen >= 0 else RenderConstants.REFRESH_RATE_UNKNOWN
	_measured_refresh_rate = hz if hz > 0.0 else RenderConstants.REFRESH_RATE_UNKNOWN


## Starts the poll behind "the game checks the refresh rate systematically": a Timer child of
## [param host] (the GraphicsSettings autoload, whose process mode keeps it polling while the tree is
## paused), every REFRESH_POLL_SECONDS. Nothing is started under --headless, which has no screen.
func start_refresh_poll(host: Node) -> void:
	if RenderBackend.is_headless():
		return
	_refresh_timer = _make_refresh_timer(host)
	_refresh_timer.timeout.connect(_on_refresh_timer_timeout)


## Reads the size, in pixels, of the screen the window is on now and tells the option model
## (RenderOptions.set_screen_size()): Vector2i.ZERO — "not known" — under --headless, which has no screen.
## GraphicsSettings._ready() takes the first reading before it loads the stored options, and the poll re-reads
## it with the refresh rate. Nothing happens while a dev tool simulates a screen.
func measure_screen_size() -> void:
	if _screen_size_simulated:
		return
	var measured: Vector2i = Vector2i.ZERO
	if not RenderBackend.is_headless():
		var screen: int = DisplayServer.window_get_current_screen()
		if screen >= 0:
			measured = DisplayServer.screen_get_size(screen)
	_options.set_screen_size(measured)


## Dev tools only: stands a screen of [param screen_size_px] pixels in for the one the window is on, so the
## Resolution row's list and its 3D scale can be checked for any monitor on any machine — and under --headless,
## which has none; a size with a side under 1 goes back to the measured screen. Ignored with a warning while
## changes persist (i.e. unless the process runs on tool defaults): the shipped game only ever lists what the
## real screen holds. True when it was taken, and GraphicsSettings then applies the root viewport again and
## emits its changed signal. The window itself is not moved.
func simulate_screen_size(screen_size_px: Vector2i) -> bool:
	if _options.persists_changes():
		push_warning("GraphicsSettings: simulate_screen_size(%s) is for dev tools on use_tool_defaults(); ignored." % screen_size_px)
		return false
	_screen_size_simulated = screen_size_px.x > 0 and screen_size_px.y > 0
	if _screen_size_simulated:
		_options.set_screen_size(screen_size_px)
	else:
		measure_screen_size()
	return true


## The poll's Timer, every REFRESH_POLL_SECONDS. It keeps running while the tree is paused
## (tools/ui_shot.gd pauses it) and ignores Engine.time_scale, so neither can stop the reading while a
## monitor changes.
func _make_refresh_timer(host: Node) -> Timer:
	var timer: Timer = Timer.new()
	timer.name = "RefreshRatePoll"
	timer.wait_time = RenderConstants.REFRESH_POLL_SECONDS
	timer.one_shot = false
	timer.ignore_time_scale = true
	timer.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child(timer)
	timer.start()
	return timer


## The poll: re-reads the screen the window is on, that screen's refresh rate and its size (the
## window may have moved to another monitor, or the display mode may have changed). When
## refresh_rate() moved, the cap is re-applied at once; when it or the screen's size moved,
## [signal screen_changed] lets GraphicsSettings apply the root viewport's scale again and tell an open
## settings screen to show the new rate and the new screen's resolutions; otherwise nothing happens.
func _on_refresh_timer_timeout() -> void:
	var before: float = refresh_rate()
	var screen_before: Vector2i = _options.screen_size()
	measure_refresh_rate()
	measure_screen_size()
	var rate_moved: bool = not is_equal_approx(before, refresh_rate())
	if rate_moved:
		apply_display()
	if rate_moved or screen_before != _options.screen_size():
		screen_changed.emit()


# --- The window mode and F11 -----------------------------------------------------------------------


## Puts the window on the stored display mode (RenderOptions.display_mode()): exclusive full screen,
## borderless full screen, or a plain window — and a plain window on the size the Resolution row asks for
## (apply_window_resolution()). Nothing under --headless, which has no window.
## A window already in that mode is left as it is (2026-10-23): Godot's window_set_mode(WINDOWED) shows the window with
## SW_NORMAL, which also activates it, so re-applying the mode a window already has took the keyboard focus from
## whatever program had it - a benchmark started in the background stole it from the owner's browser at every start.
func apply_window_mode() -> void:
	if RenderBackend.is_headless():
		return
	var wanted: int = DisplayServer.WINDOW_MODE_WINDOWED
	match _options.display_mode():
		"fullscreen": wanted = DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
		"borderless": wanted = DisplayServer.WINDOW_MODE_FULLSCREEN
	if DisplayServer.window_get_mode() != wanted:
		DisplayServer.window_set_mode(wanted)
	apply_window_resolution()


## The Resolution row on a plain window (the header's "resolution"): its client area becomes the chosen W × H,
## centred on the work area of the screen it is on; on "native" the window gets back the size and the place it had
## before the row first moved it, and a window the row never moved is left exactly as it is. It runs when the row or
## the display mode is set and at start-up — never on an ordinary apply, so a window the player dragged to another
## size afterwards is not pulled back by an unrelated option.
##
## [b]A window never grows past the work area (owner request of 2026-10-14, "fix F11 not working in full
## resolutions").[/b] A Resolution that is the whole screen made the "windowed" mode a window as big as the screen,
## placed at its corner with its title bar above the top edge and the taskbar over its bottom: indistinguishable
## from borderless full screen, so F11 appeared to do nothing in both directions. The client area is now held to
## what the screen's usable rect leaves once the window's frame is counted (the title bar and borders as the OS
## reports them, [constant FRAME_FALLBACK] until it does), and the window is centred with its frame inside the work
## area: the biggest windowed window there is, and a visibly different one from full screen.
## Nothing while the window is not a plain window — the stored mode is borderless or full screen, where the row
## scales the 3D world instead, or the window itself is in another mode (a dev tool that set one directly): the
## way back to "native" is then taken the next time this runs on a plain window. Nothing under --headless.
func apply_window_resolution() -> void:
	if RenderBackend.is_headless() or _options.display_mode() != RenderOptionText.DISPLAY_MODE_WINDOWED \
			or DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		return
	var wanted: Vector2i = _options.resolution_size()
	if wanted == Vector2i.ZERO:
		if _window_resized:
			_window_resized = false
			_apply_window_min_size()
			DisplayServer.window_set_size(_native_window_rect.size)
			DisplayServer.window_set_position(_native_window_rect.position)
		return
	if not _window_resized:
		_window_resized = true
		_native_window_rect = Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size())
	var screen: int = DisplayServer.window_get_current_screen()
	var usable: Rect2i = DisplayServer.screen_get_usable_rect(screen)
	_apply_window_min_size()
	DisplayServer.window_set_size(wanted)
	var frame: Vector2i = _frame_size()
	var room: Vector2i = usable.size - frame
	if room.x > 0 and room.y > 0 and (wanted.x > room.x or wanted.y > room.y):
		wanted = Vector2i(mini(wanted.x, room.x), mini(wanted.y, room.y))
		DisplayServer.window_set_size(wanted)
	# The window's position is its client area's corner: the frame's own top-left share is added so the whole frame, and
	# not the client area alone, is what is centred on the work area.
	var client_offset: Vector2i = DisplayServer.window_get_position() - DisplayServer.window_get_position_with_decorations()
	if client_offset.x < 0 or client_offset.y < 0:
		client_offset = Vector2i(frame.x / 2, frame.y - frame.x / 2)
	DisplayServer.window_set_position(usable.position + client_offset + (usable.size - (wanted + frame)) / 2)


## The window's minimum client size now: MIN_WINDOW_SIZE, less in whichever direction the Resolution row in force in
## a plain window is smaller (1024 x 768 gives 1024 x 720). scenes/main/main.gd sets it on the window at start-up.
func window_min_size() -> Vector2i:
	var wanted: Vector2i = _options.resolution_size()
	if wanted == Vector2i.ZERO or _options.display_mode() != RenderOptionText.DISPLAY_MODE_WINDOWED:
		return MIN_WINDOW_SIZE
	return Vector2i(mini(MIN_WINDOW_SIZE.x, wanted.x), mini(MIN_WINDOW_SIZE.y, wanted.y))


## Puts the window's minimum size where window_min_size() says, but only while the row has to lower it (or has just
## stopped): a window the row never lowered keeps whatever minimum it has, tool windows' included.
func _apply_window_min_size() -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var wanted: Vector2i = window_min_size()
	var relax: bool = wanted != MIN_WINDOW_SIZE
	if relax or _min_size_relaxed:
		tree.root.min_size = wanted
	_min_size_relaxed = relax


## What the OS adds to the window's client area — title bar and borders — in pixels, from the window itself; on a window
## that reports none yet (it has only just left full screen) [constant FRAME_FALLBACK], the Windows 10/11 frame.
static func _frame_size() -> Vector2i:
	var frame: Vector2i = DisplayServer.window_get_size_with_decorations() - DisplayServer.window_get_size()
	if frame.x <= 0 and frame.y <= 0:
		return FRAME_FALLBACK
	return Vector2i(maxi(frame.x, 0), maxi(frame.y, 0))


## The display mode F11 and the top bar's fullscreen button go to: windowed while the window is full
## screen (borderless or exclusive), borderless otherwise. Read from the window itself, not from the
## stored mode, which a window the OS moved leaves stale (GraphicsSettings.toggle_fullscreen()).
static func fullscreen_toggle_target() -> String:
	var mode: int = DisplayServer.window_get_mode()
	var is_full: bool = mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	return "windowed" if is_full else "borderless"
