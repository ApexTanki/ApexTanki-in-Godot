class_name TankContact
extends RefCounted
## Tank-versus-tank contact (docs/PHYSICS_SPEC.md "Tank-versus-tank contact"; docs/RSC_PORT_SPEC.md §6): the geometry and
## the solver numbers of the reference's separate tank box, as pure maths — no node, no physics space — so [PlayerTank]
## can resolve its own contacts and cast its wheels at other tanks every step, and tools/tank_contact_check.gd and the
## server's mirror (server/src/Arena.Server/Battles/TankOverlap.cs) can be checked against the same fixtures.
##
## Citations: `AS/` is the decompiled RSC client (docs/RSC_PORT_SPEC.md §0.1, `rsc_decompiled2\full_as\scripts\`).
##
## [b]The box.[/b] RSC gives every tank ONE box for tank-versus-tank contacts and for other tanks' suspension rays,
## separate from the four boxes it collides with the map: `Cuqubyci.byhory` (`AS/alternativa/tanks/battle/objects/tank/
## Cuqubyci.as:90-98`) builds `CollisionBox(W/2, L/2, h/2)` — the hull mesh's full width and length — raised by
## `m23 = h/2 − halfZ`, so it stands on the tank-box bottom and is `h` tall, `h = meshHeight − (25 − 10)` cm
## (`Tank.as:502-507`; spec §5.2 "Inertia / centre of mass"). In this port's axes (PHYSICS_SPEC §3: the body origin is
## the hull's bottom as the physics sees it) that is a box of the hull width × [method box_height] × the hull length
## standing on the body origin — the same height the port's map shapes use (PlayerTank._apply_hull_geometry).
##
## [b]The test[/b] is RSC's full 3D one (spec §6.1 item 6, R4): `BoxBoxCollider.haveCollision` (`AS/alternativa/physics/
## collision/colliders/BoxBoxCollider.as:59-148`) — separating axes over box A's three axes, box B's three and the nine
## edge cross products (an edge pair with `|a×b|² < 1e-10` skipped, `:165`), an axis registered only when it overlaps by
## at least the collider's ε 1e-6 (`:177-191`; `new BoxBoxCollider(0.000001)`, `AS/obfuscation/kyre/TanksCollisionDetector.as:53-54`),
## the least overlap the normal — and `findContacts` (`:241-262`): the normal turned to point from B toward A, the
## contact basis of `ColliderUtils.buildContactBasis` (`ColliderUtils.as:21-50`), A's face that looks most against the
## normal and B's face that looks most along it in CCW order (`:65-180`), and `PolygonsIntersectionUtils.findContacts`
## (`PolygonsIntersectionUtils.as:33-69`): B's face clipped by A's, one contact per corner of the result where B's face
## lies above A's, each with its OWN depth, at mid-depth, along the 3D normal. A tank lying on another gets a vertical
## normal, a tank hitting another's side a horizontal one: tanks stack, as in RSC (the "tanks never stack" deviation of
## the earlier ground-plane test is gone). One departure, the stack gate ([method _separating_axes], ASSUMPTION A-23): a
## near-vertical axis is the normal only while the boxes are stacked along it, so two tanks at the same level that a
## latency has put deep inside each other are still parted sideways.
##
## [b]The rays[/b] are RSC's analytic box ray (spec §6.2 R1): [method raycast_box] ports `CollisionBox.raycast`
## (`AS/alternativa/physics/collision/primitives/CollisionBox.as:70-219`) as `TanksCollisionDetector.qeriwi` calls it
## (`TanksCollisionDetector.as:438-526`): only a hit with `0 ≤ t ≤ max length` counts, so a ray whose origin is inside the
## box does not see it.
##
## [b]The numbers[/b], each RSC's own:
##   * [constant ALLOWED_PENETRATION] 5 cm — `allowedPenetration = 5` (`AS/obfuscation/kyre/Ziki.as:36`);
##   * [constant PENETRATION_ERROR_CORRECTION] 0.7 and [constant MAX_CORRECTABLE_PENETRATION] 10 cm —
##     `AS/alternativa/physics/PhysicsScene.as:19-21`;
##   * [constant ITERATIONS] 4 — `collisionIterations = 4` and `contactIterations = 4` (`Ziki.as:34-35`);
##   * [constant FRICTION] 0.2 and [constant RESTITUTION] 0 — the tank box's material `lodytyw = PhysicsMaterial(0, 0.2)`
##     (`Cuqubyci.as:16`, used at `:93`), and a contact takes the smaller of its two shapes' values
##     (`AS/alternativa/physics/ShapeContact.as:95-106`), so two tank boxes meet at exactly these;
##   * [constant SHADOW_BLEND] 0.5 — the blend every packet applies to a remote tank's local body
##     (`AS/alternativa/tanks/models/tank/TankModel.as:872-892`).
## The separation speed is `ShapeContact.calcualteDynamicFrameData`'s `0.7 · min(penetration − 5 cm, 10 cm) / dt`
## (`ShapeContact.as:218-230`) with RSC's own `dt` ([constant REFERENCE_STEP]), so it tops out at
## [constant MAX_SEPARATION_SPEED] = 2.12 m/s whatever this port's step is — the same conversion PlayerTank applies to the
## source's other per-tick quantities.

## `allowedPenetration = 5` source units (`AS/obfuscation/kyre/Ziki.as:36`), metres: overlap below this is left alone.
const ALLOWED_PENETRATION: float = 0.05
## `penetrationErrorCorrection = 0.7` (`AS/alternativa/physics/PhysicsScene.as:19-21`): the share of the excess overlap
## removed per reference step.
const PENETRATION_ERROR_CORRECTION: float = 0.7
## `maxCorrectablePenetration = 10` source units (`PhysicsScene.as:19-21`), metres: the most one reference step corrects.
const MAX_CORRECTABLE_PENETRATION: float = 0.10
## `contactIterations = 4` (`AS/obfuscation/kyre/Ziki.as:34-35`; `collisionIterations` is 4 too).
const ITERATIONS: int = 4
## RSC's two velocity phases (`AS/alternativa/physics/PhysicsScene.as:76-92`): the collision phase before the velocities
## are integrated, `collisionIterations = 4` (`AS/obfuscation/kyre/Ziki.as:34`; `ContactIsland.resolveCollisions`,
## `AS/alternativa/physics/contactislands/ContactIsland.as:104-120`), and the contact phase after it,
## `processContacts(contactIterations)` (`:128`, `:168-184`) and the level pass `resolveContactsForLevel(contactIterations)`
## (`:134`/`:155`, `:225-242`) over the same contacts, 4 + 4 (`Ziki.as:35`; `ContactIsland.as:122-166`). Then
## `calculatePseudoVelocities(contactIterations)` (`:135`/`:156`, `:244-261`) for the position, 4 rounds. Every round
## first shuffles the contacts (`shuffleContacts`, `:209-223`).
const COLLISION_ROUNDS: int = ITERATIONS
const CONTACT_ROUNDS: int = 2 * ITERATIONS
const PSEUDO_ROUNDS: int = ITERATIONS
## The seed of the shuffle's generator, one per tank ([method PlayerTank._shuffle_contact_points]). RSC shuffles with
## `Math.random()`; ASSUMPTION: a fixed seed, so a run of this port can be repeated.
const SHUFFLE_SEED: int = 0x5EED
## The tank box's material, `lodytyw = PhysicsMaterial(0, 0.2)` (`AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:16`):
## friction 0.2, restitution 0.
const FRICTION: float = 0.2
const RESTITUTION: float = 0.0
## The 0.5 of `TankModel.as:872-892`: how far each packet pulls a remote tank's local body back toward what its owner said.
const SHADOW_BLEND: float = 0.5
## `lup = 0.033` (`AS/alternativa/tanks/battle/BattleRunner.as:28,30`): the `dt` of `ShapeContact.as:218-230` — the same
## step as [constant PlayerTank.REFERENCE_STEP].
const REFERENCE_STEP: float = 0.033
## The fastest the separation of `ShapeContact.as:218-230` ever moves two tanks apart: 0.7 × 10 cm / 33 ms = 2.12 m/s.
const MAX_SEPARATION_SPEED: float = PENETRATION_ERROR_CORRECTION * MAX_CORRECTABLE_PENETRATION / REFERENCE_STEP
## The box never gets flatter than this (the same floor PlayerTank._apply_hull_geometry puts under its map shapes).
const MIN_BOX_HEIGHT: float = 0.2
## `threshold = 0.0001` (`AS/obfuscation/kyre/TanksCollisionDetector.as:44`), the `_arg_3` of `CollisionBox.raycast`
## (`CollisionBox.as:86,128,170`): a ray whose direction has less than this along a box axis is parallel to that slab.
## A component of a unit vector, so it is unit-free.
const RAY_PARALLEL_THRESHOLD: float = 0.0001
## `_local_8 = -1` (`CollisionBox.as:75`): the entry parameter a box ray starts from, −1 source unit = −0.01 m. Only
## `t ≥ 0` is a hit (`TanksCollisionDetector.as:501`), so a ray that starts inside the box is a miss whatever this is.
const RAY_ENTRY_START: float = -0.01
## `new BoxBoxCollider(0.000001)` (`TanksCollisionDetector.as:53-54`): an axis overlapping by less than this separates the
## boxes, and a later axis replaces the least one only when it is smaller by more than this (`BoxBoxCollider.as:177-191`).
const SAT_EPSILON: float = 0.000001
## `BoxBoxCollider.as:165`: an edge cross product shorter than this (squared) belongs to two parallel edges and is skipped.
const EDGE_AXIS_MIN_LENGTH_SQUARED: float = 1e-10
## `this.minOverlap = 10000000000` (`BoxBoxCollider.as:64`), source units: the least overlap before any axis is tested.
const SAT_START_OVERLAP: float = 1e8
## The stack gate ([method _axis_admitted], ASSUMPTION A-23): an axis with at least this much of world up in it is
## "vertical" — cos 60°, the same threshold as a wheel's ground gate (`AS/obfuscation/zuhelo/Tezy.as:78-81`), the map
## probe of a contact ([method PlayerTank._sideways]) and the server's hint (TankOverlapMonitor.HintMaxNormalUp).
const STACK_AXIS_MIN_UP: float = 0.5
## The most corners `PolygonsIntersectionUtils.findContacts` can return: two quadrilaterals clipped (its scratch arrays
## hold eight, `PolygonsIntersectionUtils.as:12-20`).
const MAX_MANIFOLD_POINTS: int = 8

## The scratch result of [method overlap_depth], made once (the physics callbacks run on the main thread).
static var _overlap_scratch: Hit = null


## One tank as the contact test and the support rays see it: its box as an oriented box (centre, axes, half extents), the
## same box laid flat as a rectangle in the ground plane (X, Z) with the height band it occupies (the tools' metrics and
## the server mirror's footprint), and — for the solver — its velocities, mass and inertia in world terms. Filled by
## [method fill]; reused step after step, so a contact pass allocates nothing for a body.
class Body extends RefCounted:
	## The pose the box was built from (tools, and the map probe of [method PlayerTank._contact_backed]).
	var placement: Transform3D = Transform3D.IDENTITY
	var hull_size: Vector3 = Vector3.ONE
	## The oriented box, in RSC's axis order (`CollisionBox.hs` x, y, z = right, forward, up; `Cuqubyci.as:92`): the
	## world centre, the three unit axes — right ([member axis_0]), forward ([member axis_1], Godot −Z) and up
	## ([member axis_2]); a right-handed triple, as RSC's — and the half extents along them.
	var box_centre: Vector3 = Vector3.ZERO
	var axis_0: Vector3 = Vector3.RIGHT
	var axis_1: Vector3 = Vector3.FORWARD
	var axis_2: Vector3 = Vector3.UP
	var half_0: float = 0.5
	var half_1: float = 0.5
	var half_2: float = 0.5
	## The box's bounding sphere radius, `|(half_0, half_1, half_2)|`: the broad phase of [method TankContact.penetration].
	var sphere_radius: float = 0.0
	## Centre of the footprint rectangle on the ground plane, (x, z).
	var centre: Vector2 = Vector2.ZERO
	## The footprint's two axes, unit length and perpendicular: the hull's forward and right axes laid flat.
	var axis_f: Vector2 = Vector2(0.0, 1.0)
	var axis_r: Vector2 = Vector2(1.0, 0.0)
	## Half extents along [member axis_f] and [member axis_r], from the eight corners of the (possibly tilted) box.
	var half_f: float = 0.0
	var half_r: float = 0.0
	## The world height band the box occupies.
	var min_y: float = 0.0
	var max_y: float = 0.0
	## The footprint's half diagonal.
	var radius: float = 0.0
	var velocity: Vector3 = Vector3.ZERO
	var angular_velocity: Vector3 = Vector3.ZERO
	## World centre of mass.
	var com: Vector3 = Vector3.ZERO
	var inverse_mass: float = 0.0
	## World inverse inertia tensor (`invInertiaWorld` of `ShapeContact.as:136-150`).
	var inverse_inertia: Basis = Basis()

	## Builds the box of a tank of [param dimensions] (width, mesh height, length — [method PlayerTank.get_hull_size]) standing
	## at [param pose], moving at [param linear] / [param angular], of [param body_mass] kg with the principal
	## inertia [param inertia_local] about [param com_local] (the body's own `inertia` and `center_of_mass`).
	func fill(pose: Transform3D, dimensions: Vector3, linear: Vector3, angular: Vector3, body_mass: float,
			inertia_local: Vector3, com_local: Vector3) -> void:
		placement = pose
		hull_size = dimensions
		var frame: Basis = pose.basis
		var height: float = TankContact.box_height(dimensions)
		var turn: Basis = frame.orthonormalized()
		axis_0 = turn.x
		axis_1 = -turn.z
		axis_2 = turn.y
		half_0 = dimensions.x * 0.5
		half_1 = dimensions.z * 0.5
		half_2 = height * 0.5
		box_centre = pose.origin + turn.y * half_2
		sphere_radius = Vector3(half_0, half_1, half_2).length()
		var forward: Vector2 = Vector2(frame.z.x, frame.z.z)
		if forward.length_squared() < 0.000001:
			# A hull standing on its nose: its right axis still lies in the ground plane.
			forward = Vector2(-frame.x.z, frame.x.x)
		axis_f = forward.normalized()
		axis_r = Vector2(axis_f.y, -axis_f.x)
		var half_x: Vector3 = frame.x * (dimensions.x * 0.5)
		var rise: Vector3 = frame.y * height
		var half_z: Vector3 = frame.z * (dimensions.z * 0.5)
		var min_f: float = INF
		var max_f: float = -INF
		var min_r: float = INF
		var max_r: float = -INF
		min_y = INF
		max_y = -INF
		for corner: int in 8:
			var point: Vector3 = pose.origin
			point += half_x if (corner & 1) != 0 else -half_x
			point += half_z if (corner & 2) != 0 else -half_z
			if (corner & 4) != 0:
				point += rise
			var flat: Vector2 = Vector2(point.x, point.z)
			var along_f: float = flat.dot(axis_f)
			var along_r: float = flat.dot(axis_r)
			min_f = minf(min_f, along_f)
			max_f = maxf(max_f, along_f)
			min_r = minf(min_r, along_r)
			max_r = maxf(max_r, along_r)
			min_y = minf(min_y, point.y)
			max_y = maxf(max_y, point.y)
		half_f = (max_f - min_f) * 0.5
		half_r = (max_r - min_r) * 0.5
		centre = axis_f * ((max_f + min_f) * 0.5) + axis_r * ((max_r + min_r) * 0.5)
		radius = sqrt(half_f * half_f + half_r * half_r)
		velocity = linear
		angular_velocity = angular
		com = pose * com_local
		inverse_mass = 1.0 / body_mass if body_mass > 0.0 else 0.0
		var inverse_local: Vector3 = Vector3(
			1.0 / inertia_local.x if inertia_local.x > 0.0 else 0.0,
			1.0 / inertia_local.y if inertia_local.y > 0.0 else 0.0,
			1.0 / inertia_local.z if inertia_local.z > 0.0 else 0.0)
		inverse_inertia = turn * Basis.from_scale(inverse_local) * turn.transposed()

	## Half extent of this footprint along the unit ground-plane [param axis].
	func extent_along(axis: Vector2) -> float:
		return absf(axis_f.dot(axis)) * half_f + absf(axis_r.dot(axis)) * half_r

	## The box's axis [param index] in RSC order (0 right, 1 forward, 2 up).
	func axis(index: int) -> Vector3:
		match index:
			0:
				return axis_0
			1:
				return axis_1
		return axis_2

	## The box's half extent along [method axis] [param index].
	func half(index: int) -> float:
		match index:
			0:
				return half_0
			1:
				return half_1
		return half_2

	## Half the box's projection on the unit [param direction] (the first half of `BoxBoxCollider.getOverlapOnAxis`,
	## `BoxBoxCollider.as:193-213`).
	func projected_half(direction: Vector3) -> float:
		return absf(axis_0.dot(direction)) * half_0 + absf(axis_1.dot(direction)) * half_1 \
			+ absf(axis_2.dot(direction)) * half_2


## What [method penetration] found: the least overlap of the separating-axis test and its normal (a unit vector from the
## OTHER box toward this one, fully 3D), and the contact manifold — up to [constant MAX_MANIFOLD_POINTS] world points,
## each with its own depth (`ShapeContact.penetration`). [member point] is the manifold's mean (the tools' contact point).
class Hit extends RefCounted:
	var depth: float = 0.0
	var normal: Vector3 = Vector3.ZERO
	var point: Vector3 = Vector3.ZERO
	var count: int = 0
	var points: PackedVector3Array = PackedVector3Array()
	var depths: PackedFloat64Array = PackedFloat64Array()

	func _init() -> void:
		points.resize(TankContact.MAX_MANIFOLD_POINTS)
		depths.resize(TankContact.MAX_MANIFOLD_POINTS)

	func copy_from(other: Hit) -> void:
		depth = other.depth
		normal = other.normal
		point = other.point
		count = other.count
		for index: int in count:
			points[index] = other.points[index]
			depths[index] = other.depths[index]


## What [method raycast_box] found: the ray parameter (metres along the unit direction), the world normal of the face the
## ray entered and the world hit point.
class RayHit extends RefCounted:
	var t: float = 0.0
	var normal: Vector3 = Vector3.UP
	var point: Vector3 = Vector3.ZERO


## The state of the OTHER tank of one tank-versus-tank contact during one step's solve, shared by every manifold point of
## that contact (RSC solves every `ShapeContact` of a pair against the same two bodies, `AS/alternativa/physics/
## contactislands/ContactIsland.as:276-347`): a scratch copy of that body's velocities the iterations update, so every
## round sees what the rounds before it did, its mass terms (zero for a body the contact may not move) and the pseudo
## velocity of the position correction (`ContactIsland.as:372-387`).
class Partner extends RefCounted:
	var body: Body = null
	## The separating-axis test's own depth and normal (from the other tank toward this one) for the whole pair.
	var depth: float = 0.0
	var normal: Vector3 = Vector3.ZERO
	var inverse_mass: float = 0.0
	var inverse_inertia: Basis = Basis()
	var velocity: Vector3 = Vector3.ZERO
	var angular_velocity: Vector3 = Vector3.ZERO
	var initial_velocity: Vector3 = Vector3.ZERO
	## The other tank's own drive this step, added to its velocity at its integration (between the two phases).
	var drive: Vector3 = Vector3.ZERO
	var pseudo_velocity: Vector3 = Vector3.ZERO


## One contact point of one step as [method PlayerTank._tank_collision_phase] and [method PlayerTank._tank_contact_phase]
## solve it — one RSC `ShapeContact` (`AS/alternativa/physics/ShapeContact.as:91-161`): its depth and point, the 3D
## normal, the two friction tangents (`:119-127`), this body's mass terms (zero when the contact may not move it), the
## effective masses of `calculatePersistentFrameData` (`:134-151`), the target speed (`:152-160`), the impulses
## accumulated over the iterations (`normalImpulse`, `tangentImpulse1`, `tangentImpulse2`) and `satisfied`.
class Pair extends RefCounted:
	var partner: Partner = null
	var depth: float = 0.0
	## From the other tank toward this one (unit, 3D).
	var normal: Vector3 = Vector3.ZERO
	## `tangent1` and `tangent2` (`ShapeContact.as:119-127`).
	var tangent: Vector3 = Vector3.ZERO
	var tangent_2: Vector3 = Vector3.ZERO
	var point: Vector3 = Vector3.ZERO
	## `r1` / `r2` of `ShapeContact.as:111-118`: the point from each body's centre of mass.
	var arm_a: Vector3 = Vector3.ZERO
	var arm_b: Vector3 = Vector3.ZERO
	var inverse_mass_a: float = 0.0
	var inverse_inertia_a: Basis = Basis()
	## 1 / `normalSpeedDelta`, 1 / `tangentSpeedDelta1`, 1 / `tangentSpeedDelta2` (0 when neither body can move).
	var normal_mass: float = 0.0
	var tangent_mass: float = 0.0
	var tangent_mass_2: float = 0.0
	## `collisionSpeed` (`ShapeContact.as:152-160`): −restitution × the approach speed; 0 with a restitution of 0.
	var target_speed: float = 0.0
	var normal_impulse: float = 0.0
	var tangent_impulse: float = 0.0
	var tangent_impulse_2: float = 0.0
	## `ShapeContact.satisfied`, set by the collision phase, cleared when the contact approaches (`ContactIsland.as:286-302`).
	var satisfied: bool = false
	## `contactSeparationSpeed` (`ShapeContact.as:218-230`).
	var separation_speed: float = 0.0


## `calculateAngularInertiaTerm` (`ShapeContact.as:163-175`): `((I⁻¹ (r × n)) × r) · n`.
static func angular_term(direction: Vector3, arm: Vector3, inverse_inertia: Basis) -> float:
	return (inverse_inertia * arm.cross(direction)).cross(arm).dot(direction)


## The friction directions of a contact of [param normal] (`ShapeContact.as:119-127`): `tangent1 = n × X` when
## `|n.x| < |n.y|`, else `n × Y`, normalised; `tangent2 = n × tangent1` — in RSC's Z-up axes. With Godot's
## (x, y, z) = RSC (x, z, −y) the test is `|n.x| < |n.z|` and RSC's X and Y axes are Godot's +X and −Z (a proper
## rotation, so the cross products carry over). Written into [param pair].
static func friction_tangents(normal: Vector3, pair: Pair) -> void:
	var first: Vector3 = normal.cross(Vector3.RIGHT) if absf(normal.x) < absf(normal.z) else normal.cross(Vector3.FORWARD)
	pair.tangent = first.normalized()
	pair.tangent_2 = normal.cross(pair.tangent)


## The height of the tank box of a hull of [param hull_size] (width, mesh height, length): the mesh height less
## [constant PlayerTank.TRACK_CLEARANCE] — `Tank.as:502-507`'s `meshZ − (25 − 10)` source units — floored at
## [constant MIN_BOX_HEIGHT], exactly the height PlayerTank._apply_hull_geometry gives its map shapes.
static func box_height(hull_size: Vector3) -> float:
	return maxf(hull_size.y - PlayerTank.TRACK_CLEARANCE, MIN_BOX_HEIGHT)


## `CollisionBox.raycast` (`AS/alternativa/physics/collision/primitives/CollisionBox.as:70-219`) on [param body]'s box, as
## `TanksCollisionDetector.qeriwi` takes it (`AS/obfuscation/kyre/TanksCollisionDetector.as:500-524`): the ray from
## [param origin] along the unit [param direction] is moved into the box's frame, each slab is entered in RSC's axis
## order (right, forward, up) — parallel within [constant RAY_PARALLEL_THRESHOLD] and outside the slab is a miss — and the
## entry parameter, starting from [constant RAY_ENTRY_START], is the latest entry; the normal is the entered face's,
## back in world axes (`:212-217`). A hit only when `0 ≤ t ≤ max_length` (`TanksCollisionDetector.as:501,517`): a ray
## whose origin is inside the box does not see it (spec §6.1 item 1). Writes [param out] and returns true on a hit.
static func raycast_box(body: Body, origin: Vector3, direction: Vector3, max_length: float, out: RayHit) -> bool:
	var relative: Vector3 = origin - body.box_centre
	var entry: float = RAY_ENTRY_START
	var leave: float = INF
	var entered: int = -1
	var entered_sign: float = 0.0
	for index: int in 3:
		var axis: Vector3 = body.axis(index)
		var extent: float = body.half(index)
		var at: float = axis.dot(relative)
		var along: float = axis.dot(direction)
		if along < RAY_PARALLEL_THRESHOLD and along > -RAY_PARALLEL_THRESHOLD:
			if at < -extent or at > extent:
				return false
			continue
		var near: float = (-extent - at) / along
		var far: float = (extent - at) / along
		if near < far:
			if near > entry:
				entry = near
				entered = index
				entered_sign = -1.0
			if far < leave:
				leave = far
		else:
			if far > entry:
				entry = far
				entered = index
				entered_sign = 1.0
			if near < leave:
				leave = near
		if leave < entry:
			return false
	if entered < 0 or entry < 0.0 or entry > max_length:
		return false
	out.t = entry
	out.normal = body.axis(entered) * entered_sign
	out.point = origin + direction * entry
	return true


## The overlap of [param a] and [param b] along their least-overlapping axis of the 3D separating-axis test (0.0 when they
## do not touch) — the test without the manifold: the tools' true overlap (tank_contact_check). No game rule asks it:
## RSC's server activates a phantom on its own clock whatever it overlaps (`K/commands/handlers/BattleHandler.kt:170-171`).
static func overlap_depth(a: Body, b: Body) -> float:
	if _overlap_scratch == null:
		_overlap_scratch = Hit.new()
	if not _separating_axes(a, b, _overlap_scratch):
		return 0.0
	return _overlap_scratch.depth


## Tests [param a] against [param b] (`BoxBoxCollider.getContacts`, `BoxBoxCollider.as:47-57`) and, when they overlap,
## writes into [param out] the least overlap, its 3D normal from [param b] toward [param a] and the contact manifold, and
## returns true.
##
## ASSUMPTION (spec §6.2 R4's fallback): when the boxes overlap but the face clipping leaves no point where B's face lies
## above A's — an edge-on-edge touch, which RSC answers with no contact at all that step — one point is used: midway
## between the two boxes' supporting corners along the normal, at the least overlap's depth.
static func penetration(a: Body, b: Body, out: Hit) -> bool:
	var reach: float = a.sphere_radius + b.sphere_radius
	if a.box_centre.distance_squared_to(b.box_centre) >= reach * reach:
		return false
	if not _separating_axes(a, b, out):
		return false
	# `findContacts` (`BoxBoxCollider.as:249-254`): the normal from B toward A.
	if out.normal.dot(a.box_centre - b.box_centre) < 0.0:
		out.normal = -out.normal
	_find_contacts(a, b, out)
	if out.count == 0:
		out.count = 1
		out.depths[0] = out.depth
		out.points[0] = (_support_corner(a, -out.normal) + _support_corner(b, out.normal)) * 0.5
	var sum: Vector3 = Vector3.ZERO
	for index: int in out.count:
		sum += out.points[index]
	out.point = sum / float(out.count)
	return true


## `BoxBoxCollider.haveCollision` (`BoxBoxCollider.as:59-148`): A's three axes, B's three, then the nine cross products
## `a_i × b_j` in that order, each tested by `getOverlapOnAxis` (`:193-239`, the two boxes' projected halves less the
## distance of their centres) and registered by `registerOverlap` (`:177-191`). False as soon as one axis separates;
## otherwise [param out] gets the least overlap and its axis (not yet turned toward A).
##
## [b]One departure: the stack gate[/b] (ASSUMPTION A-23; [method _axis_admitted]). An axis closer to vertical than to
## horizontal becomes the normal only while the two boxes are STACKED along it; a pair standing at the same level takes
## the least of its other axes however deep it is. RSC needs no such rule: both tanks are bodies of one simulation, a
## collision is answered within a step, and two boxes never get to overlap sideways by more than they are tall. Here a
## remote tank is a pose stream a latency old, and the two real tanks of a head-on are 1.2-1.7 m inside each other for
## a moment (docs/PHYSICS_SPEC.md "Measured"); with the plain minimum that is deeper than a hornet's or a viking's box
## is tall, the normal turned vertical, nothing held the two apart sideways any more and they drove through each other
## while being lifted (measured, tools/tank_contact_check.gd, hornets head-on at 150 ms + jitter each way: coming apart
## at 18.9 m/s, 4.9 m/s of vertical speed, 30° of lean; with the gate 0.20 m/s, 0.47 m/s and 3.8°, and the pair settles
## 0.057 m deep, as it did before the 3D test).
static func _separating_axes(a: Body, b: Body, out: Hit) -> bool:
	var offset: Vector3 = a.box_centre - b.box_centre
	var least: float = SAT_START_OVERLAP
	var least_axis: Vector3 = Vector3.UP
	# RSC's own minimum over every axis: the answer when the gate leaves no axis at all (two hulls on their sides).
	var plain: float = SAT_START_OVERLAP
	var plain_axis: Vector3 = Vector3.UP
	for side: int in 2:
		var owner_body: Body = a if side == 0 else b
		for index: int in 3:
			var axis: Vector3 = owner_body.axis(index)
			var overlap: float = a.projected_half(axis) + b.projected_half(axis) - absf(offset.dot(axis))
			if overlap < SAT_EPSILON:
				return false
			if overlap + SAT_EPSILON < plain:
				plain = overlap
				plain_axis = axis
			if overlap + SAT_EPSILON < least and _axis_admitted(a, b, axis, overlap):
				least = overlap
				least_axis = axis
	for i: int in 3:
		for j: int in 3:
			var axis: Vector3 = a.axis(i).cross(b.axis(j))
			var length_squared: float = axis.length_squared()
			if length_squared < EDGE_AXIS_MIN_LENGTH_SQUARED:
				continue
			axis /= sqrt(length_squared)
			var overlap: float = a.projected_half(axis) + b.projected_half(axis) - absf(offset.dot(axis))
			if overlap < SAT_EPSILON:
				return false
			if overlap + SAT_EPSILON < plain:
				plain = overlap
				plain_axis = axis
			if overlap + SAT_EPSILON < least and _axis_admitted(a, b, axis, overlap):
				least = overlap
				least_axis = axis
	if least >= SAT_START_OVERLAP:
		least = plain
		least_axis = plain_axis
	out.depth = least
	out.normal = least_axis
	out.count = 0
	return true


## The stack gate of [method _separating_axes] (ASSUMPTION A-23): [param axis] may be the contact normal when it is
## closer to horizontal than to vertical (`|axis.y|` under [constant STACK_AXIS_MIN_UP], the wheels' own cos 60°), or
## when the boxes are stacked along it — their [param overlap] on it less than half of the smaller box's extent on it,
## i.e. the upper box's underside is above the lower box's middle: a tank landing on, lying on or riding another.
static func _axis_admitted(a: Body, b: Body, axis: Vector3, overlap: float) -> bool:
	if absf(axis.y) < STACK_AXIS_MIN_UP:
		return true
	return overlap < minf(a.projected_half(axis), b.projected_half(axis))


## `BoxBoxCollider.findContacts` (`BoxBoxCollider.as:241-262`) for the normal already in [param out] (from B toward A):
## the contact basis of `ColliderUtils.buildContactBasis` (`ColliderUtils.as:21-50`; RSC's `|n.x| < |n.y|` is Godot's
## `|n.x| < |n.z|`, and RSC's `(0, n.z, −n.y)` / `(−n.z, 0, n.x)` are Godot's `(0, n.z, −n.y)` / `(−n.y, n.x, 0)`), A's BACK
## face and B's FRONT face in CCW order (`getBoxFaceVerticesInCCWOrder`, `:65-180`), both moved into the basis
## (`transformFaceToReferenceSpace`, `:52-63`; the basis has no translation), and `PolygonsIntersectionUtils.findContacts`
## (`PolygonsIntersectionUtils.as:33-69`). Writes the manifold into [param out].
static func _find_contacts(a: Body, b: Body, out: Hit) -> void:
	var normal: Vector3 = out.normal
	var basis_x: Vector3 = Vector3(0.0, normal.z, -normal.y) if absf(normal.x) < absf(normal.z) else Vector3(-normal.y, normal.x, 0.0)
	basis_x = basis_x.normalized()
	var basis_y: Vector3 = normal.cross(basis_x)
	var reference: Basis = Basis(basis_x, basis_y, normal)
	var face_a: PackedVector3Array = _face_in_basis(a, normal, true, reference)
	var face_b: PackedVector3Array = _face_in_basis(b, normal, false, reference)
	var normal_a: Vector3 = (face_a[1] - face_a[0]).cross(face_a[2] - face_a[0]).normalized()
	var normal_b: Vector3 = (face_b[1] - face_b[0]).cross(face_b[2] - face_b[0]).normalized()
	out.count = 0
	if absf(normal_a.z) < 0.000001 or absf(normal_b.z) < 0.000001:
		return
	var polygon: PackedVector2Array = _clip_polygons(face_a, face_b)
	var plane_a: float = face_a[0].dot(normal_a)
	var plane_b: float = face_b[0].dot(normal_b)
	for corner: Vector2 in polygon:
		if out.count >= MAX_MANIFOLD_POINTS:
			break
		# `getFaceZ` (`PolygonsIntersectionUtils.as:213-217`): the face planes' heights over the corner.
		var height_a: float = (plane_a - corner.x * normal_a.x - corner.y * normal_a.y) / normal_a.z
		var height_b: float = (plane_b - corner.x * normal_b.x - corner.y * normal_b.y) / normal_b.z
		if height_b > height_a:
			out.points[out.count] = reference * Vector3(corner.x, corner.y, 0.5 * (height_a + height_b))
			out.depths[out.count] = height_b - height_a
			out.count += 1


## `ColliderUtils.getBoxFaceVerticesInCCWOrder` (`ColliderUtils.as:65-180`) for [param body] and the basis-z
## [param normal]: the axis most along the normal (a later axis only when strictly more so), its face toward the normal
## (FRONT) or away from it ([param back]), the four corners in RSC's order for that axis, reversed when the axis looks
## against the normal — which leaves them counter-clockwise seen from the normal's tip — and each moved into the
## contact [param reference] basis (`transformVectorInverse`, `AS/alternativa/math/Matrix4.as:201-209`).
static func _face_in_basis(body: Body, normal: Vector3, back: bool, reference: Basis) -> PackedVector3Array:
	var chosen: int = 0
	var projection: float = body.axis_0.dot(normal)
	var best: float = absf(projection)
	for index: int in [1, 2]:
		var along: float = body.axis(index).dot(normal)
		if absf(along) > best:
			best = absf(along)
			projection = along
			chosen = index
	var side: float = 1.0 if projection > 0.0 else -1.0
	if back:
		side = -side
	var hx: float = body.half_0
	var hy: float = body.half_1
	var hz: float = body.half_2
	var local: Array[Vector3] = []
	match chosen:
		0:
			local = [Vector3(side * hx, hy, hz), Vector3(side * hx, -hy, hz), Vector3(side * hx, -hy, -hz), Vector3(side * hx, hy, -hz)]
		1:
			local = [Vector3(hx, side * hy, hz), Vector3(hx, side * hy, -hz), Vector3(-hx, side * hy, -hz), Vector3(-hx, side * hy, hz)]
		_:
			local = [Vector3(hx, hy, side * hz), Vector3(-hx, hy, side * hz), Vector3(-hx, -hy, side * hz), Vector3(hx, -hy, side * hz)]
	if projection < 0.0:
		local = [local[3], local[2], local[1], local[0]]
	var face: PackedVector3Array = PackedVector3Array()
	face.resize(4)
	var to_basis: Basis = reference.transposed()
	for index: int in 4:
		var corner: Vector3 = local[index]
		var world: Vector3 = body.box_centre + body.axis_0 * corner.x + body.axis_1 * corner.y + body.axis_2 * corner.z
		face[index] = to_basis * world
	return face


## `PolygonsIntersectionUtils.findPolygonsIntersection` (`PolygonsIntersectionUtils.as:110-134`) with `clip` (`:151-182`),
## `arePointsCCW` (`:191-198`) and `calculateIntersection` (`:200-211`): B's face, projected on the basis plane, clipped by
## every edge of A's face in turn (Sutherland–Hodgman, a corner kept on the counter-clockwise side of the edge).
static func _clip_polygons(face_a: PackedVector3Array, face_b: PackedVector3Array) -> PackedVector2Array:
	var polygon: PackedVector2Array = PackedVector2Array()
	for corner: Vector3 in face_b:
		polygon.append(Vector2(corner.x, corner.y))
	var edge_from: Vector2 = Vector2(face_a[3].x, face_a[3].y)
	for index: int in 4:
		var edge_to: Vector2 = Vector2(face_a[index].x, face_a[index].y)
		var clipped: PackedVector2Array = PackedVector2Array()
		var count: int = polygon.size()
		if count == 0:
			break
		var previous: Vector2 = polygon[count - 1]
		var previous_inside: bool = _counter_clockwise(edge_from, edge_to, previous)
		for corner: Vector2 in polygon:
			var inside: bool = _counter_clockwise(edge_from, edge_to, corner)
			if inside:
				if not previous_inside:
					clipped.append(_edge_crossing(edge_from, edge_to, previous, corner))
				clipped.append(corner)
			elif previous_inside:
				clipped.append(_edge_crossing(edge_from, edge_to, previous, corner))
			previous_inside = inside
			previous = corner
		polygon = clipped
		edge_from = edge_to
	return polygon


static func _counter_clockwise(from: Vector2, to: Vector2, corner: Vector2) -> bool:
	return (to.x - from.x) * (corner.y - from.y) - (to.y - from.y) * (corner.x - from.x) > 0.0


static func _edge_crossing(from: Vector2, to: Vector2, start: Vector2, end: Vector2) -> Vector2:
	var edge: Vector2 = to - from
	var segment: Vector2 = end - start
	var denominator: float = edge.y * segment.x - edge.x * segment.y
	if absf(denominator) < 1e-12:
		return end
	var along: float = (edge.x * (start.y - from.y) - edge.y * (start.x - from.x)) / denominator
	return start + segment * along


## The corner of [param body]'s box furthest along [param direction] (the fallback point of [method penetration]).
static func _support_corner(body: Body, direction: Vector3) -> Vector3:
	var corner: Vector3 = body.box_centre
	for index: int in 3:
		var axis: Vector3 = body.axis(index)
		corner += axis * (body.half(index) * (1.0 if axis.dot(direction) >= 0.0 else -1.0))
	return corner
