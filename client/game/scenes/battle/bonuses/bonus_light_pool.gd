class_name BonusLightPool
extends Node3D
## The real half of the bonus crates' glow: a small FIXED POOL of OmniLight3D nodes, made once when the battle starts and
## never made, freed, hidden or re-masked again, that light the crates which matter most — the ones nearest the local tank.
## Every other crate has only its fake glow ([BonusGlowQuad]), which never depends on this. See RenderConstants "THE BONUS
## CRATES' GLOW IS TWO LAYERS" for what the one light per crate did wrong (measured by tools/bonus_light_check.gd and
## tools/bonus_light_gpu_check.gd) and tools/bonus_light_pool_check.gd for what is asserted about this class.
##
## [b]What a slot lights[/b] is the tanks and the crates and nothing else ([constant RenderConstants.BONUS_LIGHT_CULL_MASK]):
## the floor's glow is the crate's own fake patch at every moment, whether or not the crate holds a slot, so a light ramping in
## or out changes nothing on the ground and a crate looks the same on the map either way.
##
## [b]A light is off by its energy, never by its cull mask, its visibility or by being freed.[/b] An idle slot sits at
## energy 0 PARKED far below the map ([constant PARK_POSITION]), where it overlaps no mesh, so it is neither paired with
## one (the Mobile renderer pairs a mesh with 8 omni lights at most) nor looped over by a shader. A slot moves only while
## it is idle, i.e. while its energy is exactly 0: a light is never seen to jump.
##
## [b]Who gets a slot[/b] is decided every [constant ASSIGN_INTERVAL] seconds, not every frame:
##   * the wanted crates are the [code]steady[/code] nearest ones to the focus — the local tank, or the camera when there is
##     no tank to follow — within [constant ASSIGN_RADIUS]; the camera breaks ties ([constant CAMERA_TIE_WEIGHT]). Pool size
##     minus one is the steady count: the last slot is the cross-fade SPARE, always free in the steady state, which is what
##     lets the crate nearest the tank be lit at once when it changes, while the light it displaces fades out;
##   * a crate that holds a slot keeps it unless another beats it by [constant INCUMBENT_MARGIN] metres and it has been
##     out of the wanted set for [constant EVICT_DELAY] seconds (two crates the same distance away never swap slots);
##     only the NEAREST crate of all may take a slot at once, from the worst holder;
##   * a crate whose glow does not reach the floor yet (a crate under its canopy more than its light's range up) holds
##     nothing: its real light would light only air.
##
## [b]Everything is a ramp.[/b] A light's energy slews linearly toward its target, [constant IN_SECONDS] up and
## [constant OUT_SECONDS] down at a rate of [constant RAMP_REFERENCE_ENERGY] per ramp time, capped at
## [constant MAX_STEP_PER_FRAME] a frame, so no light pops whatever the frame rate.
##
## [b]A pickup hands the crate's slot to the fade[/b] ([method hand_to_fade], [BonusLightFade]): the light keeps the energy it
## shows and goes down the original's curve (BonusLightFade.DURATION, CURVE) from there, and the slot is free again when
## it reaches 0 — a new light is never made at the touch, and a crate that had none shows only its fake glow's fade.
## A fading slot is the first one given up when a nearer crate needs one: it then goes down at the ramp rate instead.

enum SlotState {
	## At energy 0, parked.
	FREE,
	## Lighting [member Slot.crate]: moves with it, energy follows its glow.
	ASSIGNED,
	## A taken crate's glow going out on the pickup curve.
	FADING,
	## Going to 0 at the ramp rate, then parked.
	RELEASING,
}

## Seconds between two assignments.
const ASSIGN_INTERVAL: float = 0.15
## A crate farther than this from the focus gets no real light: its fake glow carries it. **assumption**: the battle camera
## stands about 10-15 m behind the tank.
const ASSIGN_RADIUS: float = 30.0
## How much a metre from the camera counts next to a metre from the tank, so that crates the same distance from the tank are
## told apart by the camera and nothing more.
const CAMERA_TIE_WEIGHT: float = 0.01
## Metres by which a crate must beat one that holds a slot, and the seconds a holder that fell out of the wanted set keeps its
## light. **assumption**: two metres is a crate's own width.
const INCUMBENT_MARGIN: float = 2.0
const EVICT_DELAY: float = 0.3
## Seconds a light takes to reach a full glow and to go out (the owner's 0.15-0.25 s and 0.3-0.5 s).
const IN_SECONDS: float = 0.2
const OUT_SECONDS: float = 0.35
## The energy the ramp times are measured over: a crate's glow (BonusAssets: intensity 1 x LIGHT_ENERGY_SCALE 2).
const RAMP_REFERENCE_ENERGY: float = 2.0
## A frame longer than this is treated as this long, and a light never changes by more than MAX_STEP_PER_FRAME in one frame.
const MAX_FRAME_SECONDS: float = 0.05
const MAX_STEP_PER_FRAME: float = 0.25
## Where an idle slot waits: under every map, out of every mesh's reach.
const PARK_POSITION: Vector3 = Vector3(0.0, -10000.0, 0.0)
## A light shows no more than this and counts as off.
const OFF_ENERGY: float = 0.001

## The live pool of this battle, or null (tools that build crates with no battle around them).
static var _current: BonusLightPool = null

## What a slot is; a RefCounted of its own so the arrays below hold typed objects and nothing is allocated per frame.
class Slot extends RefCounted:
	var light: OmniLight3D = null
	var state: int = SlotState.FREE
	var crate: BonusBox = null
	## The energy the light shows now, what it showed at the end of the previous frame, and the frame this slot was last stepped
	## in (a pickup that lands after this frame's step takes that step back, see [method BonusLightPool.hand_to_fade]).
	var energy: float = 0.0
	var previous_energy: float = 0.0
	var stepped_frame: int = -1
	## Seconds the crate has been out of the wanted set.
	var outside_seconds: float = 0.0
	## A fade: the energy it started from, seconds it has run, and whether a nearer crate asked for the slot (then it goes
	## down at the ramp rate, never up).
	var fade_energy: float = 0.0
	var fade_elapsed: float = 0.0
	var preempted: bool = false

var _slots: Array[Slot] = []
var _crates: Array[BonusBox] = []
var _focus: Node3D = null
var _usable: int = 0
var _assign_clock: float = 0.0
## The wanted crates of the last assignment, nearest first, and their scores; fixed length, [member _ranked_count] valid.
var _ranked: Array[BonusBox] = []
var _ranked_scores: PackedFloat32Array = PackedFloat32Array()
var _ranked_count: int = 0


## The pool of the battle that is running, or null.
static func current() -> BonusLightPool:
	return _current if is_instance_valid(_current) else null


## A crate came into the tree (BonusBox does this): it is a candidate for a real light from the next assignment on.
static func register_crate(crate: BonusBox) -> void:
	var pool: BonusLightPool = current()
	if pool != null and not pool._crates.has(crate):
		pool._crates.append(crate)


## A crate is leaving the tree: it is no candidate any more, and a slot that lights it lets go of it.
static func unregister_crate(crate: BonusBox) -> void:
	var pool: BonusLightPool = current()
	if pool == null:
		return
	pool._crates.erase(crate)
	# A slot never keeps a crate that is about to be freed: it goes out at the ramp rate from here (a crate that is TAKEN
	# has been handed to the fade already, BonusBox._finish).
	for slot: Slot in pool._slots:
		if slot.state == SlotState.ASSIGNED and slot.crate == crate:
			pool._release(slot)


## A crate is taken (BonusBox._finish): if it holds a slot that is showing light, the slot starts the fade from that
## energy and returns true; a crate without a visible real light returns false and has only its fake glow to fade. Never
## makes a light.
static func hand_to_fade(crate: BonusBox) -> bool:
	var pool: BonusLightPool = current()
	if pool == null:
		return false
	for slot: Slot in pool._slots:
		if slot.state == SlotState.ASSIGNED and slot.crate == crate:
			if slot.energy <= OFF_ENERGY:
				pool._release(slot)
				return false
			# The touch never raises a light: if this frame's ramp step already ran, it is taken back, so the light shows at
			# most what it showed a frame ago and goes down from there.
			if slot.stepped_frame == Engine.get_process_frames():
				slot.energy = minf(slot.energy, slot.previous_energy)
				slot.light.light_energy = slot.energy
			slot.state = SlotState.FADING
			slot.crate = null
			slot.fade_energy = slot.energy
			slot.fade_elapsed = 0.0
			slot.preempted = false
			return true
	return false


func _enter_tree() -> void:
	_current = self


func _exit_tree() -> void:
	if _current == self:
		_current = null


func _ready() -> void:
	# Written every rendered frame, like the crates: nothing to interpolate.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var count: int = 0
	for pool_size: int in GraphicsSettings.BONUS_LIGHT_POOL_SIZES:
		count = maxi(count, pool_size)
	for index: int in count:
		var slot: Slot = Slot.new()
		var light: OmniLight3D = OmniLight3D.new()
		light.name = "Slot%d" % index
		light.light_energy = 0.0
		light.omni_range = BonusAssets.DEFAULT_LIGHT_RANGE_METERS
		light.shadow_enabled = false
		light.shadow_caster_mask = GraphicsSettings.SHADOW_CASTER_MASK
		# Set once, here, and never touched again (a light is off by its energy). Only the tanks and the crates are paired with
		# a slot: the ground and the props are what the Mobile renderer pays most for (a light is evaluated for every pixel of
		# every mesh it reaches), and the floor already has its glow from the crate's own patch (BonusGlowQuad).
		light.light_cull_mask = GraphicsSettings.BONUS_LIGHT_CULL_MASK
		# The pool's own transform never moves a slot, and a slot is never faded by distance: it is a crate's glow, which
		# is the same near and far (the 2026-10-15 rule of the old crate lights).
		light.top_level = true
		light.distance_fade_enabled = false
		light.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(light)
		light.global_position = PARK_POSITION
		slot.light = light
		_slots.append(slot)
	_ranked.resize(count + 1)
	_ranked_scores.resize(count + 1)
	_refresh_usable()


func _process(delta: float) -> void:
	_assign_clock += delta
	if _assign_clock >= ASSIGN_INTERVAL:
		_assign(_assign_clock)
		_assign_clock = 0.0
	var step_seconds: float = minf(delta, MAX_FRAME_SECONDS)
	for slot: Slot in _slots:
		_step_slot(slot, delta, step_seconds)


# --- Public, for the battle and the tools ---------------------------------------------------------------


## What the pool lights its crates around: the local tank while it stands in the battle, the camera otherwise.
func set_focus(node: Node3D) -> void:
	_focus = node


## Runs one assignment now instead of waiting for the interval (tools; the pool does it by itself).
func assign_now() -> void:
	_assign(maxf(_assign_clock, ASSIGN_INTERVAL))
	_assign_clock = 0.0


func get_slot_count() -> int:
	return _slots.size()


## How many slots the Lighting level lets light anything now (0 at Off).
func get_usable_slots() -> int:
	return _usable


func get_slot_light(index: int) -> OmniLight3D:
	return _slots[index].light


func get_slot_state(index: int) -> int:
	return _slots[index].state


## The crate slot [param index] lights, or null (idle, fading or releasing).
func get_slot_crate(index: int) -> BonusBox:
	var crate: BonusBox = _slots[index].crate
	return crate if is_instance_valid(crate) else null


func get_slot_energy(index: int) -> float:
	return _slots[index].energy


## The slot lighting [param crate], or -1.
func get_slot_of(crate: BonusBox) -> int:
	for index: int in _slots.size():
		if _slots[index].state == SlotState.ASSIGNED and _slots[index].crate == crate:
			return index
	return -1


## How many crates are registered (tools).
func get_crate_count() -> int:
	return _crates.size()


# --- Assignment ------------------------------------------------------------------------------------------


func _refresh_usable() -> void:
	_usable = GraphicsSettings.BONUS_LIGHT_POOL_SIZES[GraphicsSettings.lighting_level()]
	_usable = mini(_usable, _slots.size())


func _assign(elapsed: float) -> void:
	_refresh_usable()
	var focus_at: Vector3 = _focus_position()
	var camera_at: Vector3 = _camera_position()
	# The wanted set: pool size minus the spare, at least one while there is a pool at all.
	var steady: int = 0
	if _usable > 0:
		steady = maxi(_usable - 1, 1)
	_ranked_count = 0
	if steady > 0:
		for crate: BonusBox in _crates:
			if not is_instance_valid(crate) or not crate.is_glow_live():
				continue
			var at: Vector3 = crate.get_glow_position()
			var distance: float = focus_at.distance_to(at)
			if distance > ASSIGN_RADIUS:
				continue
			var score: float = distance + CAMERA_TIE_WEIGHT * camera_at.distance_to(at)
			if get_slot_of(crate) >= 0:
				score -= INCUMBENT_MARGIN
			_rank(crate, score, steady)
	# Holders: one the focus left behind, or a crate that is gone, lets go after its delay (at once when it is gone).
	for slot: Slot in _slots:
		if slot.state != SlotState.ASSIGNED:
			continue
		if not is_instance_valid(slot.crate) or not slot.crate.is_glow_live() or _slots.find(slot) >= _usable:
			_release(slot)
			continue
		if _is_ranked(slot.crate):
			slot.outside_seconds = 0.0
			continue
		slot.outside_seconds += elapsed
		# Given up after the delay even when nobody wants the slot yet, so the spare is free again for the next crate.
		if slot.outside_seconds >= EVICT_DELAY:
			_release(slot)
	# Wanted crates that hold nothing, nearest first: a free slot at once, else make one free.
	for rank: int in _ranked_count:
		var crate: BonusBox = _ranked[rank]
		if get_slot_of(crate) >= 0:
			continue
		var idle: Slot = _free_slot()
		if idle != null:
			_give(idle, crate)
			continue
		var victim: Slot = _victim(rank == 0)
		if victim == null:
			continue
		if victim.state == SlotState.FADING:
			victim.preempted = true
		else:
			_release(victim)
	# The spare is restored at once: when a wanted crate has just taken the last free slot, the holder it displaced goes now
	# (its INCUMBENT_MARGIN already stopped it from being displaced by a crate that is only a little nearer), so the next
	# crate to become the nearest finds a free slot and is lit on the next assignment instead of waiting for a fade-out.
	if _usable >= 2 and _free_slot() == null:
		var displaced: Slot = null
		for slot: Slot in _slots:
			if slot.state == SlotState.ASSIGNED and not _is_ranked(slot.crate):
				if displaced == null or slot.outside_seconds > displaced.outside_seconds:
					displaced = slot
		if displaced != null:
			_release(displaced)


func _rank(crate: BonusBox, score: float, capacity: int) -> void:
	var at: int = _ranked_count
	for index: int in _ranked_count:
		if score < _ranked_scores[index]:
			at = index
			break
	if at >= capacity:
		return
	var last: int = mini(_ranked_count, capacity - 1)
	for index: int in range(last, at, -1):
		_ranked[index] = _ranked[index - 1]
		_ranked_scores[index] = _ranked_scores[index - 1]
	_ranked[at] = crate
	_ranked_scores[at] = score
	_ranked_count = mini(_ranked_count + 1, capacity)


func _is_ranked(crate: BonusBox) -> bool:
	for index: int in _ranked_count:
		if _ranked[index] == crate:
			return true
	return false


## An idle slot the Lighting level allows, or null.
func _free_slot() -> Slot:
	for index: int in mini(_usable, _slots.size()):
		if _slots[index].state == SlotState.FREE:
			return _slots[index]
	return null


## The slot to take from for a wanted crate when none is free: a fading one first (it is on its way out anyway), then the
## holder that has been out of the wanted set the longest — but only for the NEAREST crate of all ([param urgent]); a crate
## further down waits for the delay (holders past it are released by [method _assign] already). Null when none may go.
func _victim(urgent: bool) -> Slot:
	var best: Slot = null
	for slot: Slot in _slots:
		if slot.state == SlotState.FADING and not slot.preempted:
			return slot
	if not urgent:
		return null
	for slot: Slot in _slots:
		if slot.state != SlotState.ASSIGNED or _is_ranked(slot.crate):
			continue
		if best == null or slot.outside_seconds > best.outside_seconds:
			best = slot
	return best


## An idle slot, energy 0, takes [param crate]: it moves to it NOW, while it shows nothing, and the ramp does the rest.
func _give(slot: Slot, crate: BonusBox) -> void:
	slot.state = SlotState.ASSIGNED
	slot.crate = crate
	slot.outside_seconds = 0.0
	slot.light.light_color = crate.get_glow_color()
	slot.light.omni_range = crate.get_glow_range()
	slot.light.global_position = crate.get_glow_position()


func _release(slot: Slot) -> void:
	slot.state = SlotState.RELEASING
	slot.crate = null


func _park(slot: Slot) -> void:
	slot.state = SlotState.FREE
	slot.crate = null
	slot.energy = 0.0
	slot.preempted = false
	slot.light.light_energy = 0.0
	slot.light.global_position = PARK_POSITION


# --- Per frame -------------------------------------------------------------------------------------------


func _step_slot(slot: Slot, delta: float, step_seconds: float) -> void:
	if slot.state == SlotState.FREE:
		return
	slot.previous_energy = slot.energy
	slot.stepped_frame = Engine.get_process_frames()
	match slot.state:
		SlotState.FREE:
			return
		SlotState.ASSIGNED:
			if not is_instance_valid(slot.crate):
				_release(slot)
			else:
				var crate: BonusBox = slot.crate
				slot.light.global_position = crate.get_glow_position()
				var target: float = crate.get_glow_energy()
				slot.energy = _approach(slot.energy, target, step_seconds)
		SlotState.FADING:
			slot.fade_elapsed += delta
			var curve: float = slot.fade_energy * BonusLightFade.curve_value(slot.fade_elapsed)
			if slot.preempted:
				slot.energy = minf(curve, _approach(slot.energy, 0.0, step_seconds))
			else:
				slot.energy = minf(slot.energy, curve)
			if slot.fade_elapsed >= BonusLightFade.DURATION or slot.energy <= OFF_ENERGY:
				_park(slot)
				return
		SlotState.RELEASING:
			slot.energy = _approach(slot.energy, 0.0, step_seconds)
			if slot.energy <= OFF_ENERGY:
				_park(slot)
				return
	slot.light.light_energy = slot.energy


## [param energy] moved toward [param target] by the ramp rate for [param step_seconds], at most MAX_STEP_PER_FRAME.
func _approach(energy: float, target: float, step_seconds: float) -> float:
	var rate: float = RAMP_REFERENCE_ENERGY / (IN_SECONDS if target > energy else OUT_SECONDS)
	return move_toward(energy, target, minf(rate * step_seconds, MAX_STEP_PER_FRAME))


func _focus_position() -> Vector3:
	if _focus != null and is_instance_valid(_focus) and _focus.is_inside_tree() and _focus.is_visible_in_tree():
		return _focus.global_position
	return _camera_position()


func _camera_position() -> Vector3:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	return camera.global_position if camera != null else Vector3.ZERO
