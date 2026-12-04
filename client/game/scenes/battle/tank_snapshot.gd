class_name TankSnapshot
extends RefCounted
## One tank's pose as it travels on the wire — the typed form of `battle.tank.state`
## (docs/PROTOCOL.md; the payload is decoded once, in [method NetClient.decode_tank_snapshot], so no
## consumer ever unpacks a Dictionary of coordinates) and the value [TankSnapshotBuffer] interpolates
## between. It is also what [TankStateSender] reads the LOCAL tank into, so the sending side and the
## receiving side share one definition of "a tank's state".
##
## The member set is `MoveCommand`'s (client-to-original `TankModel.as:709-722`: position, orientation,
## linear velocity, angular velocity, control) plus the turret, which the original sends as a separate
## `TurretStateCommand` (client-to-original `RotatingTurretModel.as:72-80`) and this protocol carries in
## the same message. The original quantises to 17-bit centimetres and 13-bit angles
## (client-to-original `MoveCommandCodec.as:19-26`); this protocol sends JSON numbers rounded by
## [TankStateSender] instead.
##
## Godot metres and Godot axes (+Y up) throughout: the wire never swaps axes for this message.

## Sender's counter, strictly increasing within a battle; a [member snap] state may restart it.
var seq: int = 0
## [method PlayerTank.get_respawn_count] of the sender — the original's `Tank.incarnation`
## (client-to-original `RotatingTurretModel.as:78`). A change of it is a respawn.
var incarnation: int = 0
## True = teleport: the first state after joining or spawning, and the first after every respawn.
## A receiver does not interpolate into it.
var snap: bool = false
## The sender's physics clock ([PhysicsStepClock], milliseconds, masked to 31 bits) at the tick this
## state belongs to — the original's `getPhysicsTime()` stamp (client-to-original TankModel.as:721).
## Receivers use it for clock alignment and for ordering only; it is never trusted beyond "is an
## integer".
var sent_ms: int = 0
## The receiver's `Time.get_ticks_msec()` when the packet was read. Not on the wire: NetClient stamps it
## as it decodes, so it is the true arrival time even for a snapshot that then waits in
## BattleScreen's pending table for its tank to be built.
var arrival_ms: int = 0
## The body's origin in world metres. (Not `position`: that name is an engine member, which
## tools/validate_client.ps1 rule F refuses for a variable.)
var origin: Vector3 = Vector3.ZERO
## The orientation of the hull's global basis.
var orientation: Quaternion = Quaternion.IDENTITY
## m/s and rad/s, world axes.
var linear_velocity: Vector3 = Vector3.ZERO
var angular_velocity: Vector3 = Vector3.ZERO
## Turret yaw relative to the hull, radians, wrapped to −π..π, and its rate (sign = direction). The
## rate drives the turret-motor sound: the original plays it for exactly as long as the turret
## turns (client-main `DefaultTurretController.as:117`).
var turret_yaw: float = 0.0
var turret_rate: float = 0.0
## The drive and turn control after every lock, each −1, 0 or +1 (`TankModel.setControlState`,
## client-main `TankModel.as:1781-1782`: `moveDir = FORWARD − BACK`, `turnDir = LEFT − RIGHT`). They are
## what the engine sound is driven from.
var throttle: int = 0
var steer: int = 0
## The carrier-relative pose (docs/RSC_PORT_SPEC.md §6.2 R6, owner decision O-C4; the wire's optional `carrier`): the
## player id of the tank this one is RIDING — at least half of its grounded wheels stand on it — or "" when it rides
## none, and this tank's body origin, orientation and their rates in that tank's frame, as the sender's client sees that
## tank (metres, m/s, rad/s; the carrier's axes). A receiver draws the rider at the carrier's drawn pose × this pose
## ([method RemoteTank._ride_step]), so it looks attached however far the two streams' delays differ. NOT in RSC, which
## simulates remote tanks and needs no such frame (`AS/alternativa/tanks/models/tank/TankModel.as:393-416,872-892`). The
## four values mean nothing while [member carrier_id] is empty.
var carrier_id: String = ""
var carrier_origin: Vector3 = Vector3.ZERO
var carrier_orientation: Quaternion = Quaternion.IDENTITY
var carrier_linear_velocity: Vector3 = Vector3.ZERO
var carrier_angular_velocity: Vector3 = Vector3.ZERO


## A copy with every member, including [member arrival_ms].
func duplicate_snapshot() -> TankSnapshot:
	var copy: TankSnapshot = TankSnapshot.new()
	copy.copy_from(self)
	return copy


## Overwrites every member of this snapshot with [param other]'s.
func copy_from(other: TankSnapshot) -> void:
	seq = other.seq
	incarnation = other.incarnation
	snap = other.snap
	sent_ms = other.sent_ms
	arrival_ms = other.arrival_ms
	copy_pose_from(other)


## Overwrites the parts that describe the tank's motion — pose, velocities, turret, control, the
## incarnation the pose belongs to and the carrier-relative pose — and nothing that identifies the packet
## (`seq`, `snap`, the two clocks). What [method TankSnapshotBuffer.sample] fills an output with.
func copy_pose_from(other: TankSnapshot) -> void:
	origin = other.origin
	orientation = other.orientation
	linear_velocity = other.linear_velocity
	angular_velocity = other.angular_velocity
	turret_yaw = other.turret_yaw
	turret_rate = other.turret_rate
	throttle = other.throttle
	steer = other.steer
	incarnation = other.incarnation
	carrier_id = other.carrier_id
	carrier_origin = other.carrier_origin
	carrier_orientation = other.carrier_orientation
	carrier_linear_velocity = other.carrier_linear_velocity
	carrier_angular_velocity = other.carrier_angular_velocity


## True while this state names a carrier ([member carrier_id]).
func has_carrier() -> bool:
	return not carrier_id.is_empty()


## This state rides no tank: the carrier-relative pose is cleared.
func clear_carrier() -> void:
	carrier_id = ""
	carrier_origin = Vector3.ZERO
	carrier_orientation = Quaternion.IDENTITY
	carrier_linear_velocity = Vector3.ZERO
	carrier_angular_velocity = Vector3.ZERO


## True when every number in the snapshot is finite and the orientation is a usable rotation. A JSON
## parser can hand back inf for `1e999`, and one inf in a Hermite spline turns a tank into NaN for the
## rest of the battle, so NetClient drops a packet that fails this instead of buffering it. The
## carrier-relative pose counts only while there is a carrier.
func is_finite_state() -> bool:
	if not (is_finite(origin.x) and is_finite(origin.y) and is_finite(origin.z)):
		return false
	if not (is_finite(linear_velocity.x) and is_finite(linear_velocity.y) and is_finite(linear_velocity.z)):
		return false
	if not (is_finite(angular_velocity.x) and is_finite(angular_velocity.y) and is_finite(angular_velocity.z)):
		return false
	if not (is_finite(orientation.x) and is_finite(orientation.y) and is_finite(orientation.z) and is_finite(orientation.w)):
		return false
	if not carrier_id.is_empty() and not (carrier_origin.is_finite() and carrier_orientation.is_finite()
			and carrier_linear_velocity.is_finite() and carrier_angular_velocity.is_finite()):
		return false
	return is_finite(turret_yaw) and is_finite(turret_rate)
