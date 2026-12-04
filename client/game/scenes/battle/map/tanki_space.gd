class_name TankiSpace
extends RefCounted
## Conversion from Tanki Online (Alternativa3D) map space to Godot space.
##
## Tanki: right-handed, Z up, distances in centimetres (a 1x1 land tile is 500 units wide).
## Godot: right-handed, Y up, metres.
## A Tanki vector (x, y, z) becomes Godot (x, z, -y). That mapping is a proper rotation (-90° about
## X), so rotation angles, handedness and triangle winding all survive unchanged, and a tank that
## faces Tanki +Y ends up facing Godot's forward axis (-Z).

## 1 Tanki unit = 1 cm.
const DEFAULT_UNITS_TO_METERS: float = 0.01


## Direction or offset, without scaling.
static func to_godot_vector(value: Vector3) -> Vector3:
	return Vector3(value.x, value.z, -value.y)


## Positive extents (box sizes), without scaling.
static func to_godot_size(value: Vector3) -> Vector3:
	return Vector3(absf(value.x), absf(value.z), absf(value.y))


static func to_godot_position(value: Vector3, units_to_meters: float) -> Vector3:
	return to_godot_vector(value) * units_to_meters


## Alternativa3D composes Euler angles as Rz · Ry · Rx (X is applied first). The rotation is built in
## Tanki axes and then re-expressed in Godot axes: C · R · Cᵀ, where C maps Tanki axes to Godot axes.
static func to_godot_basis(euler: Vector3) -> Basis:
	if euler.x == 0.0 and euler.y == 0.0:
		# Props only ever rotate about Tanki Z; that is a rotation about Godot Y by the same angle.
		return Basis(Vector3.UP, euler.z)
	var rotation_x: Basis = Basis(Vector3(1.0, 0.0, 0.0), euler.x)
	var rotation_y: Basis = Basis(Vector3(0.0, 1.0, 0.0), euler.y)
	var rotation_z: Basis = Basis(Vector3(0.0, 0.0, 1.0), euler.z)
	var axes: Basis = _tanki_axes_in_godot()
	return axes * (rotation_z * rotation_y * rotation_x) * axes.transposed()


static func to_godot_transform(position_value: Vector3, euler: Vector3, units_to_meters: float) -> Transform3D:
	return Transform3D(to_godot_basis(euler), to_godot_position(position_value, units_to_meters))


## A transform expressed in Tanki space (basis and origin) re-expressed in Godot space.
static func transform_to_godot(tanki_transform: Transform3D, units_to_meters: float) -> Transform3D:
	var axes: Basis = _tanki_axes_in_godot()
	return Transform3D(axes * tanki_transform.basis * axes.transposed(), to_godot_position(tanki_transform.origin, units_to_meters))


## Columns are where Tanki's X, Y and Z axes point in Godot.
static func _tanki_axes_in_godot() -> Basis:
	return Basis(Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, 1.0, 0.0))
