class_name CpProgressPredictor
extends RefCounted
## A CP point's fill as it is drawn between `battle.objectives` snapshots (CP visuals, owner request of 2026-09-24: the fill
## moves every rendered frame at a steady speed whatever the frame rate, an update never makes it jump, and the server's
## score stays the truth). The port of the original client's KeyPoint (client-to-original
## alternativa/tanks/models/domination/hud/KeyPoint.as): the server's score is carried on at the server's own speed
## between updates (`serverProgress += progressSpeed × dt / 1000`, updateServerProgress :140-151), the drawn value eases
## toward it (`dom_smoothing_factor`, udpateClientProgress :153-175), never across 0 (:164-169), and a capture jumps to the
## captured end (setCaptureState :54-83). Unlike the reference it reaches ±100 only once the server's score has
## ([constant CAPTURE_MARGIN]).
##
## Closed-form in time: [method value_at] depends only on the samples pushed and on the time it is asked about, never on how
## often it is asked, so the fill is the same curve at 30, 60 or 240 frames per second. Times are milliseconds on the
## receiver's own clock (the TankSnapshotBuffer convention). Nothing here is ever sent: the pedestal, the sounds and every
## rule stay with the server's owner, score and events.
##
## A sample is the point's `progress` (−100..100, blue positive), `progressRate` (score per second the next 100 ms step will
## move it; 0 when absent — an older server — so the fill then only eases toward each sample), `progressAgeMs` (how long
## before the snapshot that step was due, so snapshots that carried 0 or 2 steps still land on one straight line) and its
## owner.

## ControlPointSprite.BALANCE_ABS / KeyPoint.MAX_PROGRESS.
const MAX_PROGRESS: float = 100.0
## ObjectiveService.PointStepMs: a sample's age is never more than one step.
const MAX_SAMPLE_AGE_MS: float = 100.0
## ASSUMPTION: the time constant of the easing that absorbs a sample's disagreement with what is drawn. The reference's
## 0.95 per 33 ms logic step (dom_smoothing_factor; BattleRunner PHYSICS_STEP_IN_MS 33) is τ ≈ 11 ms, next to a jump; one
## server step (100 ms) hides network jitter (±25 ms is ±0.25 of a 10-per-second line) with no visible lag.
const CORRECTION_TAU_MS: float = 100.0
## ASSUMPTION: how far past its sample the line is carried on: two and a half steps, room for a sample up to one step old
## plus jitter. A stalled stream then holds the fill instead of carrying it on; the reference carries on without a bound
## and asks the server for an update at ±100 (forceUpdatePoint).
const MAX_EXTRAPOLATION_MS: float = 250.0
## ASSUMPTION: a sample this far from what is drawn (a late join, a stall, a reset) is jumped to, not eased.
const SNAP_DIVERGENCE: float = 25.0
## ASSUMPTION: while the speed stays the same the line is already known, and a sample only nudges its timing by this
## share of the disagreement — the network's jitter (±25 ms) and the frame a sample waits for would otherwise wobble the
## fill's speed by up to a third. A new speed, or a timing more than one step off, takes the sample's own timing whole.
const TIMING_BLEND: float = 0.2
## ASSUMPTION: an eased remainder smaller than this — 0.036° of the sector's turn, under a pixel — is dropped, so the fill
## settles exactly on the server's line.
const SETTLE_EPSILON: float = 0.01
## ASSUMPTION: how far short of ±100 the fill stays until a sample's own score is ±100. The captured look is drawn from the
## value at ±100 — the team image alone (ControlPointSprite.redraw :142-155; ProgressPlane.update :163) and the panel's
## team-coloured letter (KeyPointHUDIndicator.getColor) — so a line carried on past a capture that stopped a step short
## would otherwise draw a capture the server never made. The step that makes ±100 is the server's capture (StepPoint
## names the owner on the next one). 0.01 is 0.036° of the sector's turn, under a pixel. The reference has no such
## bound: KeyPoint clamps its extrapolated clientProgress at ±100 before the server answers (:140-155).
const CAPTURE_MARGIN: float = 0.01

var _has: bool = false
var _progress: float = 0.0
var _rate: float = 0.0
var _sample_ms: float = 0.0
var _owner: String = ""
var _offset: float = 0.0
var _offset_ms: float = 0.0
## What was drawn before the first sample handled at [member _offset_ms], and whether one of those samples asked for a
## jump: samples handled at one time (a frame's worth after a hitch or a stall) count as their last one.
var _shown_before: float = 0.0
var _snap_pending: bool = false


## One snapshot's sample for this point, handled at [param arrival_ms]. The first sample, a capture (the owner becomes red
## or blue, setCaptureState; or the score reaches ±100, the step before the server names the owner), [param force_snap]
## (a round that ends or starts) and a sample more than [constant SNAP_DIVERGENCE] away are jumped to; anything else is
## eased into over [constant CORRECTION_TAU_MS].
## Several samples handled at the same time are compared, together, with what was drawn before the first of them.
func push(progress: float, rate: float, point_owner: String, arrival_ms: float, age_ms: float = 0.0,
		force_snap: bool = false) -> void:
	var at: float = maxf(arrival_ms, _offset_ms) if _has else arrival_ms
	if not _has or at > _offset_ms:
		_shown_before = value_at(at)
		_snap_pending = not _has
	var score: float = clampf(progress, -MAX_PROGRESS, MAX_PROGRESS)
	var captured: bool = _has and ((point_owner != _owner and not point_owner.is_empty())
		or (absf(score) >= MAX_PROGRESS and score != _progress))
	_snap_pending = _snap_pending or force_snap or captured
	var sample_ms: float = at - clampf(age_ms, 0.0, MAX_SAMPLE_AGE_MS)
	if _has and not _snap_pending and rate != 0.0 and rate == _rate:
		# When the line so far reaches this score (0, 1 or 2 steps on): keep to it, nudged toward the sample's timing.
		var on_line_ms: float = _sample_ms + (score - _progress) / rate * 1000.0
		if absf(sample_ms - on_line_ms) <= MAX_SAMPLE_AGE_MS:
			sample_ms = on_line_ms + (sample_ms - on_line_ms) * TIMING_BLEND
	_progress = score
	_rate = rate
	_sample_ms = sample_ms
	_owner = point_owner
	_has = true
	var offset: float = _shown_before - _target(at)
	if _snap_pending or absf(offset) > SNAP_DIVERGENCE:
		offset = 0.0
	_offset = offset
	_offset_ms = at


## The fill to draw at [param now_ms], −100..100 (blue positive); 0 before the first sample.
func value_at(now_ms: float) -> float:
	if not _has:
		return 0.0
	var remainder: float = _offset * exp(-maxf(now_ms - _offset_ms, 0.0) / CORRECTION_TAU_MS)
	if absf(remainder) < SETTLE_EPSILON:
		remainder = 0.0
	return _on_side(_target(now_ms) + remainder)


## The server's line at [param now_ms]: the last sample carried on at its rate for at most
## [constant MAX_EXTRAPOLATION_MS].
func _target(now_ms: float) -> float:
	var elapsed_ms: float = clampf(now_ms - _sample_ms, 0.0, MAX_EXTRAPOLATION_MS)
	return _on_side(_progress + _rate * elapsed_ms * 0.001)


## [param value] within −100..100 and on the last sample's side of 0: the reference zeroes a value that would cross it
## (KeyPoint.as:164-169). A sample AT 0 may go either way — the step that neutralises moves on in the same step. Short of
## ±100 by [constant CAPTURE_MARGIN] unless the last sample is there.
func _on_side(value: float) -> float:
	var limit: float = MAX_PROGRESS if absf(_progress) >= MAX_PROGRESS else MAX_PROGRESS - CAPTURE_MARGIN
	return clampf(value, 0.0 if _progress > 0.0 else -limit, 0.0 if _progress < 0.0 else limit)
