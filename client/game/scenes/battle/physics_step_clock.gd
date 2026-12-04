class_name PhysicsStepClock
extends RefCounted
## The clock both ends of the tank pose stream count physics steps with (docs/BATTLE_SPEC.md §4.7): a
## millisecond clock that advances by exactly one physics step per physics tick and follows the wall
## clock without ever running ahead of it. Pure logic — the caller hands it the tick number
## (`Engine.get_physics_frames()`) and the wall clock it read at that tick, so tools/remote_tank_check.gd
## can drive it with a synthetic frame loop.
##
## [b]Why it exists.[/b] Godot runs a rendered frame's physics ticks back to back at the start of the
## frame, so at 30 fps two ticks that are 16.7 ms of simulation apart read the same wall clock. With
## `physics/common/physics_interpolation` on, the engine's jitter fix is off
## (`Engine.physics_jitter_fix` reads 0.0 under this project's settings, measured), so frames of 0 and 2
## ticks are ordinary at any frame rate that is not exactly 60. A pose stamped with the wall clock of its
## tick carries that frame-time noise, and a receiver that interpolates by the stamps draws a steadily
## driving tank speeding up and slowing down — 6.3 to 16.9 m/s for a 10 m/s tank sent from 30 fps
## (measured with the real [TankStateSender] and [TankSnapshotBuffer]). The original never had the
## problem: it stamps every state with its PHYSICS time, `server.moveCommand(getPhysicsTime(), …)`
## (client-to-original TankModel.as:721, :738-739, RotatingTurretModel.as:77, BattleRunner.as:391-394;
## the keepalive tests the same clock, ChassisStateCorrectionTask.as:153-156). This clock is that time
## for this port, on both ends:
##   * [TankStateSender] stamps `sentMs` with it, so two states always sit exactly as far apart as the
##     simulation between them;
##   * [RemoteTank] samples its buffer at it once per physics step, so its steps are evenly spaced even
##     when a frame runs two of them back to back.
##
## [b]How it stays on the wall clock.[/b] `clock = tick × step + bias`, and the bias is the smallest
## `wall − tick × step` read so far. The last tick of a frame's burst reads a wall clock less than a step
## past its own simulated time and every earlier tick of the same burst a whole number of steps more, so
## the smallest reading is the burst-free one, and a clock built on it is never ahead of the wall. The
## bias only moves up when the simulation has really LOST time against the wall — a frame longer than the
## engine's step cap (`Engine.max_physics_steps_per_frame`), a stall, a debugger — which shows as a
## reading more than [member resync_ms] above the bias: the clock then jumps to the wall, and the ticks
## after it settle the minimum again. ASSUMPTION, not in the reference (the original's physics clock is
## its own and never has to meet a wall clock): the minimum rule, and the jump threshold of one step more
## than the longest burst the engine runs, which is the most a burst's first tick can read behind its
## last without anything being wrong.

## One physics step, milliseconds: `1000 / Engine.physics_ticks_per_second` unless a tool says otherwise.
var step_ms: float = 1000.0 / 60.0
## A reading this far above the bias is time the simulation lost, and the clock jumps to the wall.
var resync_ms: float = 150.0
## `wall − tick × step` at the smallest reading so far; NAN before the first tick.
var _bias_ms: float = NAN


## [param ticks_per_second] and [param max_steps_per_frame] default to the engine's own settings (0);
## a tool that drives the clock with a synthetic loop passes the ones it simulates.
func _init(ticks_per_second: int = 0, max_steps_per_frame: int = 0) -> void:
	var rate: int = ticks_per_second if ticks_per_second > 0 else Engine.physics_ticks_per_second
	step_ms = 1000.0 / float(maxi(rate, 1))
	var burst: int = max_steps_per_frame if max_steps_per_frame > 0 else Engine.max_physics_steps_per_frame
	resync_ms = float(maxi(burst, 1) + 1) * step_ms


## The clock at physics tick [param tick], given the wall clock [param wall_ms] read at that tick (the
## same clock on every call — [method Time.get_ticks_msec] or [method Time.get_ticks_usec] / 1000). The
## first call anchors the clock; every call may lower the bias (a new smallest reading) or, past
## [member resync_ms], raise it to the wall. Ticks of one burst that follow a jump lower it again, so the
## last tick of the burst is where the clock settles.
func at_tick(tick: int, wall_ms: float) -> float:
	var reading: float = wall_ms - float(tick) * step_ms
	if is_nan(_bias_ms) or reading < _bias_ms or reading - _bias_ms > resync_ms:
		_bias_ms = reading
	return float(tick) * step_ms + _bias_ms


## True once a tick has anchored the clock.
func is_started() -> bool:
	return not is_nan(_bias_ms)


## Forgets the anchor: the next [method at_tick] starts the clock over from its own wall clock.
func reset() -> void:
	_bias_ms = NAN
