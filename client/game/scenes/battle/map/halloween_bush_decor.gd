class_name HalloweenBushDecor
extends RefCounted
## The Halloween decorations of the 3-D bushes (owner request of 2026-10-14: "remove these ghosts and put 2D halloween
## bushes only on legacy bushes mode - I mean new halloween decorations on 3D bushes").
##
## [b]What the map says.[/b] A Halloween map XML places bushes of the
## HALLOWEEN prop library (Halloween -> Bush -> Bush 1 / Bush 2) in place of some of the plain ones and beside some of
## their trees. [VegetationModels] treats that library like the three plain vegetation libraries, so every one of those props
## is a bush with two meshes, exactly like a plain bush: the 3-D model (what everybody sees) and, for the Legacy bushes
## option, the library's own 2-D sprite - [code]bush1.png[/code], the bush with a jack-o'-lantern at its foot and cobwebs
## in its leaves. So the 2-D Halloween bush is shown ONLY in Legacy bushes mode.
##
## [b]What this adds.[/b] The 3-D bush gets its Halloween decoration here: from one to three of the library's own pumpkin
## meshes (Halloween tool -> Pumpkin) at its foot, merged into the bush's modern mesh. Because they are part of the
## modern mesh they come and go with it - the Legacy bushes option swaps the whole mesh, and the legacy sprite brings its
## own pumpkin - and they cost no node of their own: StaticWorld batches the decorated bush as one MultiMesh instance.
##
## [b]Which decoration a bush gets[/b] is a function of its place on the map ([method variant_of]): [constant VARIANTS]
## lists them, the first being a bare bush, so the same map always decorates the same bushes the same way and there is
## nothing to store in the map file. Every distinct (bush model, variant) mesh is built once and cached; a map has at most
## two bush models and, per season, [code]VARIANTS.size() - 1[/code] decorated meshes of each.
##
## [b]Numbers.[/b] The decoration is in the bush's own space, in metres: the bush's origin stands on the ground (the maps
## place a bush 0.7 CENTImetres above its floor, the model's own root dips 0.22 m below it), so a pumpkin's base is at
## [constant GROUND_Y] = 0; a pumpkin is normalised to [constant PUMPKIN_DIAMETER] across before the variant's scale, and it
## stands [code]distance[/code] from the bush's centre - the 3-D bush is about 4.5 m across, so 1.9 - 2.8 m is its rim.
## All of these are ASSUMPTIONS, looked at in a battle frame.

const LIBRARY_KEY: String = "halloween"
const PUMPKIN_GROUP: String = "Halloween tool"
const PUMPKIN_NAME: String = "Pumpkin"
## The texture variant the map's own pumpkin props name (<texture-name>pumpkin</texture-name>).
const PUMPKIN_TEXTURE: String = "pumpkin"
## Where the ground is, in the bush's own space.
const GROUND_Y: float = 0.0
## What a pumpkin of scale 1.0 measures across, metres.
const PUMPKIN_DIAMETER: float = 1.1

## Decorations: each a list of pumpkins [angle in degrees around the bush, distance from its centre in metres, scale, turn
## in degrees]. Index 0 is a bare bush.
const VARIANTS: Array = [
	[],
	[[28.0, 2.1, 1.0, 20.0]],
	[[-35.0, 2.0, 1.0, 70.0], [10.0, 2.6, 0.7, 0.0]],
	[[150.0, 1.9, 1.0, 140.0], [120.0, 2.5, 0.75, 200.0], [175.0, 2.7, 0.6, 30.0]],
	[[75.0, 2.3, 0.9, 300.0], [-20.0, 2.8, 0.65, 100.0]],
	[[200.0, 2.2, 1.0, 250.0]],
]

## "<bush mesh instance id>|<variant>" -> the decorated ArrayMesh (or the bush's own mesh when no pumpkin could be built).
static var _meshes: Dictionary = {}


## Whether a bush of [param library_name] gets a decoration: the Halloween library's.
static func handles(library_name: String) -> bool:
	return library_name.strip_edges().to_lower() == LIBRARY_KEY


## Which of [constant VARIANTS] the bush at [param tanki_position] (the map's own coordinates, centimetres) wears. A pure
## function of the position, rounded to the metre, so the two Halloween variants of one map decorate alike.
static func variant_of(tanki_position: Vector3) -> int:
	var key: int = (int(roundf(tanki_position.x / 100.0)) * 73856093) ^ (int(roundf(tanki_position.y / 100.0)) * 19349663)
	return absi(key) % VARIANTS.size()


## [param bush_mesh] with the decoration of the bush at [param tanki_position]: the same mesh when that bush is a bare one
## or the library has no pumpkin, else a mesh of the bush's surfaces plus one surface of pumpkins.
static func decorate(bush_mesh: Mesh, library: PropLibrary, tanki_position: Vector3, units_to_meters: float,
		flip_winding: bool, report: MapLoadReport) -> Mesh:
	var variant: int = variant_of(tanki_position)
	if variant <= 0 or bush_mesh == null or library == null:
		return bush_mesh
	var key: String = "%d|%d" % [bush_mesh.get_instance_id(), variant]
	if _meshes.has(key):
		return _meshes[key]
	var decorated: Mesh = _build(bush_mesh, library, variant, units_to_meters, flip_winding, report)
	_meshes[key] = decorated
	return decorated


## Drops the decorated meshes (MapLoader.clear_asset_cache()).
static func clear_cache() -> void:
	_meshes.clear()


static func _build(bush_mesh: Mesh, library: PropLibrary, variant: int, units_to_meters: float, flip_winding: bool,
		report: MapLoadReport) -> Mesh:
	var definition: Dictionary = library.find_definition(PUMPKIN_GROUP, PUMPKIN_NAME)
	if definition.is_empty() or int(definition.get("kind", -1)) != PropLibrary.Kind.MESH:
		return bush_mesh
	var pumpkin: Mesh = library.get_prop_mesh(definition, PUMPKIN_TEXTURE, units_to_meters, flip_winding, report)
	if pumpkin == null or pumpkin.get_surface_count() == 0:
		return bush_mesh
	var bounds: AABB = pumpkin.get_aabb()
	var across: float = maxf(bounds.size.x, bounds.size.z)
	if across <= 0.0001:
		return bush_mesh
	var fit: float = PUMPKIN_DIAMETER / across
	var foot: Vector3 = Vector3(bounds.position.x + bounds.size.x * 0.5, bounds.position.y, bounds.position.z + bounds.size.z * 0.5)
	var placements: Array[Transform3D] = []
	for entry: Variant in VARIANTS[variant]:
		var spec: Array = entry
		var angle: float = deg_to_rad(float(spec[0]))
		var distance: float = float(spec[1])
		var scale_factor: float = float(spec[2]) * fit
		var turn: Basis = Basis(Vector3.UP, deg_to_rad(float(spec[3]))) * Basis.from_scale(Vector3(scale_factor, scale_factor, scale_factor))
		var stand: Vector3 = Vector3(cos(angle) * distance, GROUND_Y, sin(angle) * distance)
		placements.append(Transform3D(turn, stand - turn * foot))
	var out: ArrayMesh = ArrayMesh.new()
	# The bush's own surfaces, unchanged.
	for surface_index: int in bush_mesh.get_surface_count():
		var bush_surface: SurfaceTool = SurfaceTool.new()
		bush_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		bush_surface.append_from(bush_mesh, surface_index, Transform3D.IDENTITY)
		bush_surface.set_material(bush_mesh.surface_get_material(surface_index))
		bush_surface.commit(out)
	# Every pumpkin of the variant in one surface per pumpkin surface, so a bush stays one draw per material.
	for surface_index: int in pumpkin.get_surface_count():
		var pumpkin_surface: SurfaceTool = SurfaceTool.new()
		pumpkin_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		for placement: Transform3D in placements:
			pumpkin_surface.append_from(pumpkin, surface_index, placement)
		pumpkin_surface.set_material(pumpkin.surface_get_material(surface_index))
		pumpkin_surface.commit(out)
	out.resource_name = "%s+pumpkins%d" % [bush_mesh.resource_name, variant]
	return out
