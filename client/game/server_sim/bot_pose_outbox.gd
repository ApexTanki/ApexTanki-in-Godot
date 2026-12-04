extends RefCounted
## The newest pose of every bot between two frames to the server. bot_world polls each bot's TankStateSender on every
## physics tick — its contract: "call it on every physics tick, sending or not" — and offers what it commits here; the
## frame flushes one pose per bot, so the server gets the bot's latest state at the player's ~20 Hz whatever tick the
## frame happens to fall on. A snap (a new incarnation's first state) is never lost to a later delta in the same frame:
## the newer pose goes out marked as the snap.

var _pending: Dictionary = {}

func offer(id: String, pose: Dictionary) -> void:
	if pose.is_empty(): return
	var held: Variant = _pending.get(id)
	if held is Dictionary and bool(held.get("snap", false)) and not bool(pose.get("snap", false)):
		pose = pose.duplicate()
		pose["snap"] = true
	_pending[id] = pose

## Hands every held pose to [param emit] as (id, pose), then forgets them.
func flush(emit: Callable) -> void:
	for id: String in _pending: emit.call(id, _pending[id])
	_pending.clear()

func forget(id: String) -> void:
	_pending.erase(id)
