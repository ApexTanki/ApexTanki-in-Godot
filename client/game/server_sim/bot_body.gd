extends PlayerTank

var server_aim_yaw: Variant = null
## How fast the server's aim yaw turns (rad/s) and when it was set (ms): between two commands the turret's target moves on
## along it, as a player's mouse keeps turning — at most [constant AIM_LEAD_LIMIT_S] past the command (owner report of
## 2026-10-02: a turret that reached each command's yaw and stopped lagged every moving target).
var server_aim_rate: float = 0.0
var server_aim_at: int = 0
const AIM_LEAD_LIMIT_S: float = .15

## How far the aim yaw has turned since the command, in radians.
func aim_lead() -> float:
	return server_aim_rate * minf(float(Time.get_ticks_msec() - server_aim_at) * .001, AIM_LEAD_LIMIT_S)

func _advance_turret(dt: float, hull_basis: Basis = Basis.IDENTITY) -> void:
	if server_aim_yaw != null and is_alive() and not is_spawn_protected():
		# The same acceleration, speed caps and thermal penalties as a player's mouse aim.
		_rotate_turret_to_local(_hull_local_yaw(float(server_aim_yaw) + aim_lead(), hull_basis), dt)
	else:
		super._advance_turret(dt, hull_basis)

func get_contact_id() -> String:
	return str(get_meta(&"player_id", ""))
