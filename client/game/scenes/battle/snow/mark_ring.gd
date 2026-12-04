class_name MarkRing
extends RefCounted
## Which slot of TrackMarks' one MultiMesh the next mark is written into (snow surface design notes
## "Pooling"). A pure allocator: no rendering, no node, so it is checked headless (tools/snow_surface_check.gd).
##
## One global cursor walks the ring and overwrites the OLDEST slot first. On top of it every owner (a tank) has a cap and a
## fixed-size FIFO of the slots it wrote: an owner at its cap reuses its OWN oldest slot, so one tank driving circles cannot
## eat the whole ring. A slot the global cursor takes from another owner leaves that owner's FIFO entry stale; it is told
## apart by a serial number and dropped lazily when it reaches the head, never searched for. Nothing is allocated after an
## owner's first claim, and the ring keeps no reference to a node (owners are plain ints, a tank's instance id).

const NO_OWNER: int = -1

var _global_cap: int
var _tank_cap: int
## The next slot the global cursor takes.
var _cursor: int = 0
## Claims so far; every claim has its own serial, 1 and up (0 is "never written").
var _serial: int = 0
## Per slot: the serial of the claim that last wrote it and the owner of it (NO_OWNER while free).
var _slot_serial: PackedInt64Array = PackedInt64Array()
var _slot_owner: PackedInt64Array = PackedInt64Array()
## Owner -> its State.
var _owners: Dictionary = {}


## One owner's FIFO of its claims (a ring buffer of [member MarkRing._tank_cap] entries) and how many are still its own.
class State:
	extends RefCounted
	var slots: PackedInt32Array = PackedInt32Array()
	var serials: PackedInt64Array = PackedInt64Array()
	var head: int = 0
	var length: int = 0
	## Entries whose slot no other claim has taken since: the owner's live marks.
	var valid: int = 0


func _init(global_cap: int, tank_cap: int) -> void:
	_global_cap = maxi(global_cap, 1)
	_tank_cap = clampi(tank_cap, 1, _global_cap)
	_slot_serial.resize(_global_cap)
	_slot_serial.fill(0)
	_slot_owner.resize(_global_cap)
	_slot_owner.fill(NO_OWNER)


## The slot [param owner]'s next mark goes into: its own oldest slot when it is at its cap, else the ring's next one.
func claim(owner: int) -> int:
	var state: State = _owners.get(owner, null) as State
	if state == null:
		state = State.new()
		state.slots.resize(_tank_cap)
		state.serials.resize(_tank_cap)
		_owners[owner] = state
	var slot: int = -1
	if state.length == _tank_cap:
		# The FIFO is full: its oldest entry goes. Still the owner's own: that slot is reused; stale: the ring's turn.
		var old_slot: int = state.slots[state.head]
		var old_serial: int = state.serials[state.head]
		state.head = (state.head + 1) % _tank_cap
		state.length -= 1
		if _slot_serial[old_slot] == old_serial:
			slot = old_slot
			state.valid -= 1
	if slot < 0:
		slot = _cursor
		_cursor = (_cursor + 1) % _global_cap
		var previous: int = int(_slot_owner[slot])
		if previous != NO_OWNER:
			var loser: State = _owners.get(previous, null) as State
			if loser != null:
				loser.valid -= 1
	_serial += 1
	_slot_serial[slot] = _serial
	_slot_owner[slot] = owner
	var tail: int = (state.head + state.length) % _tank_cap
	state.slots[tail] = slot
	state.serials[tail] = _serial
	state.length += 1
	state.valid += 1
	return slot


## How many marks [param owner] still has on the ring (the ones no other claim has overwritten).
func live_count(owner: int) -> int:
	var state: State = _owners.get(owner, null) as State
	return 0 if state == null else state.valid


## [param owner] is gone (a tank left the battle): its FIFO is freed and its slots are free for the cursor, which takes them
## when it comes round. The marks already written stay on the screen and fade on their own clock.
func release_owner(owner: int) -> void:
	var state: State = _owners.get(owner, null) as State
	if state == null:
		return
	for offset: int in state.length:
		var index: int = (state.head + offset) % _tank_cap
		var slot: int = state.slots[index]
		if _slot_serial[slot] == state.serials[index]:
			_slot_owner[slot] = NO_OWNER
	_owners.erase(owner)


## Whether [param owner] has a FIFO (it has claimed and not been released).
func has_owner(owner: int) -> bool:
	return _owners.has(owner)
