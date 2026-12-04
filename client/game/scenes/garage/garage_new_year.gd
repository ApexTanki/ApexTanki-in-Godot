class_name GarageNewYear
extends RefCounted
## The original hangar on New Year's night (owner request of 2026-11-03): night outside the door and the windows, with
## snow falling and lying out there, and the hangar dressed for the holiday — strings of lights under the roof and along
## the galleries, baubles hanging from them, and two finely built firs with lights, tinsel, baubles, a star and gifts.
##
## The hangar's own pictures carry a baked noon (GarageHangar draws them unshaded). [method decorate] swaps each
## room material for a LIT night one over the same texture: the baked sunlight is pressed down, the frosted windows of
## the walls turn to night glass, the yard and the town outside the door go dark and take snow on what faces up — and the
## room is then lit for real, by a dim cold ambient, the moon through the windows and the warm lights of the decoration.
## The floor is one mesh, and the Mobile renderer gives one mesh at most eight omni lights: the LightRig's two lamps,
## two at the firs, three under the roof and one at the door make eight.
##
## Geometry (a survey of 2026-11-03): the floor at y = -1.1, galleries at y = 3 along both long walls (|x| > 13.5,
## z -9.5 .. 22) and across the back (z 17.5 .. 19), the door in the -z wall at z = -24.9 with the yard and the town
## beyond it, the roof girders at about 9.3 m. The tank stands on its platform at the origin.
##
## Everything goes under one node beside the hangar ([constant NODE_NAME]), so the hangar's own objects stay as
## GarageHangar built them; [method restore] takes the night back off the LightRig and the Environment.

const NODE_NAME: String = "NewYear"
const SKYBOX: String = "newyear"
const FLOOR_Y: float = -1.1
const SEED: int = 31122026

const OUTSIDE_OBJECTS: PackedStringArray = ["bg", "bg2", "Tower"]
const NEEDLES: Color = Color(0.025, 0.10, 0.06)
const NEEDLES_LIGHT: Color = Color(0.05, 0.16, 0.09)
const NEEDLES_DEEP: Color = Color(0.02, 0.06, 0.035)
const FROST: Color = Color(0.70, 0.78, 0.80)
const BARK: Color = Color(0.22, 0.14, 0.08)
const BULB_COLOURS: Array[Color] = [Color(1.0, 0.66, 0.26), Color(1.0, 0.88, 0.66), Color(1.0, 0.22, 0.16),
	Color(0.28, 1.0, 0.42), Color(0.34, 0.54, 1.0)]
const BULB_WEIGHTS: Array[float] = [0.5, 0.2, 0.12, 0.09, 0.09]
const BAUBLE_COLOURS: Array[Color] = [Color(0.60, 0.04, 0.05), Color(0.82, 0.60, 0.16), Color(0.78, 0.80, 0.84),
	Color(0.08, 0.20, 0.55)]
const GIFT_COLOURS: Array[Color] = [Color(0.55, 0.05, 0.06), Color(0.06, 0.32, 0.15), Color(0.85, 0.82, 0.74),
	Color(0.10, 0.18, 0.48), Color(0.60, 0.42, 0.10)]
const RIBBON_COLOURS: Array[Color] = [Color(0.88, 0.70, 0.24), Color(0.85, 0.85, 0.85), Color(0.72, 0.08, 0.10)]
const TINSEL: Color = Color(0.95, 0.75, 0.30)
const WARM: Color = Color(1.0, 0.70, 0.40)

const MOON_COLOUR: Color = Color(0.55, 0.65, 1.0)
const MOON_ENERGY: float = 0.35
const FILL_COLOUR: Color = Color(1.0, 0.88, 0.76)
const FILL_ENERGY: float = 2.0
const AMBIENT: Color = Color(0.30, 0.34, 0.50)
const AMBIENT_ENERGY: float = 0.55

## The room at night, lit: the baked sunlight pressed down (the brighter a texel, the more), the walls' frosted windows
## turned to dark night glass, and — for the yard and the town outside — darkness and snow on everything facing up.
const ROOM_NIGHT_SHADER: String = """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
#include "res://rendering/world_texture_sampling.gdshaderinc"
#include "res://rendering/gl/gl_encoding.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float outside = 0.0;
uniform float alpha_cutoff = -1.0;
const vec3 GLASS = vec3(0.035, 0.05, 0.11);
const vec3 SNOW = vec3(0.62, 0.68, 0.82);

void fragment() {
	vec4 texel = sample_world_texture(albedo_texture, UV);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	texel.rgb = gl_exact_decode(texel.rgb);
#endif
	vec3 colour = texel.rgb;
	float light = dot(colour, vec3(0.299, 0.587, 0.114));
	float spread = max(max(colour.r, colour.g), colour.b) - min(min(colour.r, colour.g), colour.b);
	vec3 up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	// the noon baked into the picture: the brightest texels were the sun's, so they lose the most
	colour *= mix(1.0, 0.55, smoothstep(0.55, 0.98, light));
	// keep the picture's own colour: the night light alone would wash it to grey
	colour = max(mix(vec3(dot(colour, vec3(0.299, 0.587, 0.114))), colour, 1.18), vec3(0.0));
	// a frosted window (bright, colourless, on a wall) is night glass now
	float window = smoothstep(0.72, 0.9, light) * (1.0 - smoothstep(0.08, 0.16, spread)) * (1.0 - smoothstep(0.3, 0.6, abs(up.y)));
	colour = mix(colour, GLASS, window * (1.0 - outside));
	// outside: the night, with snow lying on whatever faces the sky
	vec3 dark = colour * vec3(0.22, 0.26, 0.42);
	vec3 yard = mix(dark, SNOW * (0.8 + 0.2 * light), smoothstep(0.55, 0.8, up.y));
	colour = mix(colour, yard, outside);
	ALBEDO = colour;
	EMISSION = GLASS * window * 0.6 * (1.0 - outside);
	if (alpha_cutoff >= 0.0) {
		ALPHA = texel.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
	}
}
"""

const BULB_SHADER: String = """
shader_type spatial;
render_mode unshaded;
uniform float energy = 3.0;
uniform float twinkle = 0.35;
varying float shine;
float hash(float n) { return fract(sin(n * 12.9898) * 43758.5453); }
void vertex() {
	float id = float(INSTANCE_ID);
	shine = 1.0 - twinkle + twinkle * (0.5 + 0.5 * sin(TIME * (0.7 + hash(id + 1.7) * 2.2) + hash(id) * 6.2831));
}
void fragment() {
	ALBEDO = COLOR.rgb * energy * shine;
}
"""

## A snowflake: a soft round billboard, never drawn inside the hall (|x| < 18.3, z -25 .. 24.6, under the roof) — the
## boxes it falls from already keep clear of the walls, and this is the guarantee for a flake the sway carries too far.
const FLAKE_SHADER: String = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;
uniform sampler2D dot : source_color, filter_linear;
varying vec3 world;
void vertex() {
	float size = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * size, INV_VIEW_MATRIX[1] * size, INV_VIEW_MATRIX[2] * size,
		MODEL_MATRIX[3]);
	world = MODEL_MATRIX[3].xyz;
}
void fragment() {
	if (abs(world.x) < 18.3 && world.z > -25.0 && world.z < 24.6 && world.y < 12.0) {
		discard;
	}
	ALBEDO = vec3(0.92, 0.95, 1.0);
	ALPHA = texture(dot, UV).a * 0.9;
}
"""

const RIG_META: StringName = &"garage_new_year_rig"


## Dresses the hangar GarageHangar has just built under [param hangar] for New Year's night, lights it through
## [param light_rig] and puts the night sky, the haze and the glow on [param environment]. Returns a report.
static func decorate(hangar: Node3D, environment: Environment, light_rig: Node3D) -> Dictionary:
	var parent: Node = hangar.get_parent()
	var old: Node = parent.get_node_or_null(NODE_NAME)
	if old != null:
		parent.remove_child(old)
		old.queue_free()
	var swapped: int = _night_materials(hangar)
	# the night darkens 8-bit pictures into the band where their steps show; the debanding dither hides them
	var viewport: Viewport = hangar.get_viewport()
	if viewport != null:
		viewport.use_debanding = true
	var root: Node3D = Node3D.new()
	root.name = NODE_NAME
	parent.add_child(root)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = SEED
	var bulbs: Array[Vector3] = []
	var bulb_colours: Array[Color] = []
	var baubles: Array[Vector3] = []
	var bauble_colours: Array[Color] = []
	var bauble_sizes: Array[float] = []

	# the two firs: the big one before the back gallery, a smaller one by the door
	var firs: Array = [[Vector3(8.5, FLOOR_Y, 12.5), 6.6, 0.4], [Vector3(-10.0, FLOOR_Y, -16.0), 5.0, 2.1]]
	for index: int in firs.size():
		var spot: Vector3 = firs[index][0]
		var height: float = firs[index][1]
		var fir: Dictionary = _fir(rng, height)
		var frame: Transform3D = Transform3D(Basis(Vector3.UP, float(firs[index][2])), spot)
		var tree: MeshInstance3D = MeshInstance3D.new()
		tree.name = "Fir%d" % index
		tree.mesh = fir["mesh"]
		tree.transform = frame
		root.add_child(tree)
		_dress_fir(rng, fir["tiers"], frame, bulbs, bulb_colours, baubles, bauble_colours, bauble_sizes)
		root.add_child(_tinsel(fir["tiers"], frame, index))
		root.add_child(_star(frame * Vector3(0.0, height + 0.25, 0.0)))
		root.add_child(_skirt_and_gifts(rng, spot, float(fir["tiers"][0]["radius"]), index))
		root.add_child(_light("FirLight%d" % index, frame * Vector3(0.0, height * 0.45, 0.0) + (Vector3.ZERO - spot).normalized() * 1.6,
			WARM, 2.2, 9.0))

	# strings of lights across the hall under the roof, sagging, with baubles hanging off them
	for z: float in [-20.0, -14.0, -8.0, -2.0, 4.0, 10.0, 16.0]:
		_catenary(Vector3(-13.2, 8.6, z), Vector3(13.2, 8.6, z), 1.6, 0.34, rng, bulbs, bulb_colours)
		for x: float in [-9.0, -3.0, 3.0, 9.0]:
			var sag_y: float = 8.6 - 1.6 * (1.0 - pow(x / 13.2, 2.0))
			var drop: float = rng.randf_range(0.6, 1.5)
			root.add_child(_cord(Vector3(x, sag_y, z), drop))
			baubles.append(Vector3(x, sag_y - drop - 0.25, z))
			bauble_colours.append(BAUBLE_COLOURS[rng.randi() % BAUBLE_COLOURS.size()])
			bauble_sizes.append(0.25)
	# and along the galleries' railings, in scallops
	for side: float in [-13.4, 13.4]:
		var z: float = -9.0
		while z < 16.5:
			_catenary(Vector3(side, 4.0, z), Vector3(side, 4.0, z + 2.5), 0.45, 0.3, rng, bulbs, bulb_colours)
			z += 2.5
	var x: float = -12.5
	while x < 12.5:
		_catenary(Vector3(x, 4.0, 17.4), Vector3(x + 2.5, 4.0, 17.4), 0.45, 0.3, rng, bulbs, bulb_colours)
		x += 2.5

	root.add_child(_spheres("Bulbs", bulbs, bulb_colours, [], 0.07, 6, _bulb_material()))
	root.add_child(_spheres("Baubles", baubles, bauble_colours, bauble_sizes, 1.0, 12, _bauble_material()))
	for index: int in 3:
		root.add_child(_light("RoofGlow%d" % index, Vector3(0.0, 7.2, -14.0 + index * 14.0), WARM, 1.6, 16.0))
	root.add_child(_light("DoorNight", Vector3(0.0, 3.0, -23.0), MOON_COLOUR, 0.8, 10.0))
	root.add_child(_snowfall())
	_night_lights(light_rig)
	_night_environment(environment)
	return {"materials": swapped, "bulbs": bulbs.size(), "baubles": baubles.size(), "firs": firs.size()}


## Takes the night back off the LightRig and the Environment (a hangar that could not be built).
static func restore(light_rig: Node3D, environment: Environment) -> void:
	if light_rig != null and light_rig.has_meta(RIG_META):
		var saved: Dictionary = light_rig.get_meta(RIG_META)
		for child: Node in light_rig.get_children():
			if child is Light3D and saved.has(child.name):
				(child as Light3D).light_color = saved[child.name][0]
				(child as Light3D).light_energy = saved[child.name][1]
		light_rig.remove_meta(RIG_META)
	if environment != null:
		environment.fog_enabled = false
		environment.glow_enabled = false
		environment.adjustment_enabled = false


# --- the room at night ------------------------------------------------------------------------

static func _night_materials(hangar: Node3D) -> int:
	var shader: Shader = Shader.new()
	shader.code = ROOM_NIGHT_SHADER
	var cache: Dictionary = {}
	var swapped: int = 0
	for child: Node in hangar.get_children():
		var instance: MeshInstance3D = child as MeshInstance3D
		if instance == null or not (instance.material_override is ShaderMaterial):
			continue
		var day: ShaderMaterial = instance.material_override
		var texture: Texture2D = day.get_shader_parameter("albedo_texture")
		var outside: bool = OUTSIDE_OBJECTS.has(String(instance.name)) or String(instance.name).begins_with("tree")
		var cutoff: Variant = day.get_shader_parameter("alpha_cutoff")
		var cut: float = float(cutoff) if cutoff != null else -1.0
		var key: String = "%s|%s|%s" % [texture.get_instance_id() if texture != null else 0, outside, cut]
		var night: ShaderMaterial = cache.get(key, null)
		if night == null:
			night = ShaderMaterial.new()
			night.shader = shader
			night.set_shader_parameter("albedo_texture", texture)
			night.set_shader_parameter("outside", 1.0 if outside else 0.0)
			night.set_shader_parameter("alpha_cutoff", cut)
			cache[key] = night
		instance.material_override = night
		swapped += 1
	return swapped


# --- firs -------------------------------------------------------------------------------------

## A fine fir of [param height] metres: a trunk and ten drooping, jagged tiers, each doubled by an inner skirt, needles in
## two greens with a light frost on the tips. Returns {"mesh", "tiers": [{base, top, radius}]}.
static func _fir(rng: RandomNumberGenerator, height: float) -> Dictionary:
	var tool: SurfaceTool = SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_trunk(tool, height * 0.035, height * 0.18)
	var tiers: Array[Dictionary] = []
	var count: int = 10
	for index: int in count:
		var t: float = float(index) / count
		var base: float = height * 0.1 + (height * 0.86) * t
		var top: float = height if index == count - 1 else base + height * 0.24 * (1.0 - 0.35 * t)
		var radius: float = height * 0.33 * (1.0 - t * 0.85) + 0.12
		_tier(tool, rng, base, top, radius)
		_tier(tool, rng, base + (top - base) * 0.3, top, radius * 0.7)
		tiers.append({"base": base, "top": top, "radius": radius})
	var mesh: ArrayMesh = tool.commit()
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.9
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, material)
	return {"mesh": mesh, "tiers": tiers}


static func _trunk(tool: SurfaceTool, radius: float, length: float) -> void:
	for k: int in 8:
		var p0: Vector3 = Vector3(cos(TAU * k / 8.0), 0.0, sin(TAU * k / 8.0))
		var p1: Vector3 = Vector3(cos(TAU * (k + 1) / 8.0), 0.0, sin(TAU * (k + 1) / 8.0))
		for v: Vector3 in [p0 * radius, p1 * radius, p1 * radius * 0.7 + Vector3.UP * length,
				p0 * radius, p1 * radius * 0.7 + Vector3.UP * length, p0 * radius * 0.7 + Vector3.UP * length]:
			tool.set_color(BARK)
			tool.set_normal(Vector3(v.x, 0.0, v.z).normalized())
			tool.add_vertex(v)


static func _tier(tool: SurfaceTool, rng: RandomNumberGenerator, base: float, top: float, radius: float) -> void:
	var sides: int = 30
	var rings: int = 4
	var spin: float = rng.randf() * TAU
	var grid: Array[PackedVector3Array] = []
	var tone: Array[PackedFloat32Array] = []
	for ring: int in rings + 1:
		var f: float = float(ring) / rings
		var row: PackedVector3Array = PackedVector3Array()
		var tone_row: PackedFloat32Array = PackedFloat32Array()
		for k: int in sides:
			var angle: float = spin + TAU * k / sides
			var tip: bool = k % 2 == 0
			var reach: float = radius * (1.12 if tip else 0.84) * (0.94 + 0.1 * sin(angle * 3.0 + spin))
			var droop: float = radius * (0.18 if tip else 0.06)
			var sag: float = 0.1 * radius * sin(PI * f)
			row.append(Vector3(cos(angle) * reach * f, lerpf(top, base - droop, f) - sag, sin(angle) * reach * f))
			tone_row.append(rng.randf())
		grid.append(row)
		tone.append(tone_row)
	var slope: float = atan2(radius, top - base)
	for k: int in sides:
		var next: int = (k + 1) % sides
		for ring: int in rings:
			for at: Vector2i in [Vector2i(ring, k), Vector2i(ring, next), Vector2i(ring + 1, next),
					Vector2i(ring, k), Vector2i(ring + 1, next), Vector2i(ring + 1, k)]:
				var corner: Vector3 = grid[at.x][at.y]
				var out: Vector3 = Vector3(corner.x, 0.0, corner.z).normalized()
				var needles: Color = NEEDLES.lerp(NEEDLES_LIGHT, tone[at.x][at.y])
				# a breath of frost on the outermost needles only
				var frost: float = 0.25 * float(at.x == rings) * float(at.y % 2 == 0) * tone[at.x][at.y]
				tool.set_color(needles.lerp(FROST, frost))
				tool.set_normal((out * cos(slope) + Vector3.UP * sin(slope)).normalized())
				tool.add_vertex(corner)
	var inner: Vector3 = Vector3(0.0, base + (top - base) * 0.3, 0.0)
	for k: int in sides:
		for corner: Vector3 in [inner, grid[rings][(k + 1) % sides], grid[rings][k]]:
			tool.set_color(NEEDLES_DEEP)
			tool.set_normal(Vector3.DOWN)
			tool.add_vertex(corner)


static func _envelope(tiers: Array, y: float) -> float:
	var widest: float = 0.0
	for tier: Variant in tiers:
		var base: float = float(tier["base"])
		var top: float = float(tier["top"])
		if y >= base and y <= top:
			widest = maxf(widest, float(tier["radius"]) * (top - y) / (top - base))
	return widest


static func _dress_fir(rng: RandomNumberGenerator, tiers: Array, frame: Transform3D, bulbs: Array[Vector3],
		bulb_colours: Array[Color], baubles: Array[Vector3], bauble_colours: Array[Color], sizes: Array[float]) -> void:
	var low: float = float(tiers[0]["base"])
	var high: float = float(tiers[tiers.size() - 1]["top"]) - 0.3
	var count: int = 260
	for index: int in count:
		var s: float = (index + rng.randf() * 0.4) / count
		var y: float = lerpf(low, high, s)
		var r: float = _envelope(tiers, y) * 0.98
		if r > 0.05:
			var angle: float = s * 11.0 * TAU
			bulbs.append(frame * Vector3(cos(angle) * r, y, sin(angle) * r))
			bulb_colours.append(_pick(rng))
	for index: int in 34:
		var y: float = lerpf(low + 0.2, high - 0.4, rng.randf())
		var r: float = _envelope(tiers, y) * 0.93
		var angle: float = rng.randf() * TAU
		baubles.append(frame * Vector3(cos(angle) * r, y - 0.12, sin(angle) * r))
		bauble_colours.append(BAUBLE_COLOURS[index % BAUBLE_COLOURS.size()])
		sizes.append(rng.randf_range(0.11, 0.17))


## A gold tinsel garland: a twisted ribbon wound round the fir the other way from the lights.
static func _tinsel(tiers: Array, frame: Transform3D, index: int) -> MeshInstance3D:
	var low: float = float(tiers[0]["base"]) + 0.2
	var high: float = float(tiers[tiers.size() - 1]["top"]) - 0.6
	var tool: SurfaceTool = SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var steps: int = 700
	for step: int in steps + 1:
		var s: float = float(step) / steps
		var y: float = lerpf(low, high, s)
		var r: float = _envelope(tiers, y) * 1.0 + 0.03
		var angle: float = -s * 5.0 * TAU
		var centre: Vector3 = Vector3(cos(angle) * r, y - 0.18 * absf(sin(s * 5.0 * TAU * 2.0)), sin(angle) * r)
		var twist: float = s * 160.0
		var width: Vector3 = Vector3(0.0, 0.06 * cos(twist), 0.0) + Vector3(cos(angle), 0.0, sin(angle)) * 0.06 * sin(twist)
		for edge: Vector3 in [centre - width, centre + width]:
			tool.set_color(TINSEL)
			tool.set_normal(Vector3(cos(angle), 0.4, sin(angle)).normalized())
			tool.add_vertex(edge)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.metallic = 0.9
	material.roughness = 0.25
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.emission_enabled = true
	material.emission = TINSEL
	material.emission_energy_multiplier = 0.05
	var mesh: ArrayMesh = tool.commit()
	mesh.surface_set_material(0, material)
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = "Tinsel%d" % index
	instance.mesh = mesh
	instance.transform = frame
	return instance


## A five-pointed star, thick and glowing gold, facing the hall.
static func _star(centre: Vector3) -> MeshInstance3D:
	var tool: SurfaceTool = SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var points: Array[Vector3] = []
	for k: int in 10:
		var angle: float = PI * 0.5 + TAU * k / 10.0
		var r: float = 0.45 if k % 2 == 0 else 0.19
		points.append(Vector3(cos(angle) * r, sin(angle) * r, 0.0))
	for face: float in [0.09, -0.09]:
		var hub: Vector3 = Vector3(0.0, 0.0, face)
		for k: int in 10:
			for v: Vector3 in [hub, points[k], points[(k + 1) % 10]]:
				tool.set_normal(Vector3(0.0, 0.0, signf(face)))
				tool.add_vertex(v)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 0.78, 0.30)
	material.metallic = 0.8
	material.roughness = 0.3
	material.emission_enabled = true
	material.emission = Color(1.0, 0.75, 0.30)
	material.emission_energy_multiplier = 2.4
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mesh: ArrayMesh = tool.commit()
	mesh.surface_set_material(0, material)
	var star: MeshInstance3D = MeshInstance3D.new()
	star.name = "Star"
	star.mesh = mesh
	# turned towards the middle of the hall, where the camera circles
	star.transform = Transform3D(Basis.looking_at(Vector3(0.0, centre.y, 0.0) - centre), centre)
	return star


## A red felt skirt round the trunk and a pile of wrapped boxes with ribbons and bows.
static func _skirt_and_gifts(rng: RandomNumberGenerator, spot: Vector3, radius: float, index: int) -> Node3D:
	var holder: Node3D = Node3D.new()
	holder.name = "Gifts%d" % index
	var skirt: CylinderMesh = CylinderMesh.new()
	skirt.top_radius = radius * 0.55
	skirt.bottom_radius = radius * 0.75
	skirt.height = 0.06
	skirt.radial_segments = 24
	var felt: StandardMaterial3D = StandardMaterial3D.new()
	felt.albedo_color = Color(0.45, 0.04, 0.05)
	felt.roughness = 1.0
	skirt.material = felt
	var skirt_node: MeshInstance3D = MeshInstance3D.new()
	skirt_node.mesh = skirt
	skirt_node.position = spot + Vector3(0.0, 0.03, 0.0)
	holder.add_child(skirt_node)
	var toward: Vector3 = (Vector3(0.0, spot.y, 0.0) - spot).normalized()
	for n: int in 7:
		var size: Vector3 = Vector3(rng.randf_range(0.35, 0.7), rng.randf_range(0.28, 0.6), rng.randf_range(0.35, 0.7))
		var angle: float = (n - 3) * 0.42 + rng.randf_range(-0.1, 0.1)
		var offset: Vector3 = toward.rotated(Vector3.UP, angle) * radius * rng.randf_range(0.55, 0.85)
		var place: Transform3D = Transform3D(Basis(Vector3.UP, rng.randf() * TAU), spot + offset + Vector3(0.0, size.y * 0.5 + 0.06, 0.0))
		var colour: Color = GIFT_COLOURS[(n + index) % GIFT_COLOURS.size()]
		var ribbon: Color = RIBBON_COLOURS[(n * 2 + index) % RIBBON_COLOURS.size()]
		holder.add_child(_box(size, place, colour, 0.55, 0.0))
		holder.add_child(_box(Vector3(size.x + 0.015, size.y + 0.015, 0.06), place, ribbon, 0.3, 0.5))
		holder.add_child(_box(Vector3(0.06, size.y + 0.015, size.z + 0.015), place, ribbon, 0.3, 0.5))
		for turn: float in [PI / 4.0, -PI / 4.0]:  # the bow: two loops crossed on the lid
			holder.add_child(_box(Vector3(0.22, 0.07, 0.05), place * Transform3D(Basis(Vector3.UP, turn),
				Vector3(0.0, size.y * 0.5 + 0.04, 0.0)), ribbon, 0.3, 0.5))
	return holder


static func _box(size: Vector3, place: Transform3D, colour: Color, roughness: float, metallic: float) -> MeshInstance3D:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = colour
	material.roughness = roughness
	material.metallic = metallic
	mesh.material = material
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = mesh
	instance.transform = place
	return instance


# --- strings of lights ------------------------------------------------------------------------

## Bulbs along a string hung from [param from] to [param to], sagging [param sag] in the middle, every [param pitch] m.
static func _catenary(from: Vector3, to: Vector3, sag: float, pitch: float, rng: RandomNumberGenerator,
		bulbs: Array[Vector3], colours: Array[Color]) -> void:
	var count: int = maxi(2, int(from.distance_to(to) / pitch))
	for index: int in count + 1:
		var t: float = float(index) / count
		bulbs.append(from.lerp(to, t) - Vector3(0.0, sag * 4.0 * t * (1.0 - t), 0.0))
		colours.append(_pick(rng))


## A thin cord a bauble hangs on.
static func _cord(top: Vector3, length: float) -> MeshInstance3D:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = 0.008
	mesh.bottom_radius = 0.008
	mesh.height = length
	mesh.radial_segments = 4
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(0.8, 0.7, 0.4)
	mesh.material = material
	var cord: MeshInstance3D = MeshInstance3D.new()
	cord.mesh = mesh
	cord.position = top - Vector3(0.0, length * 0.5, 0.0)
	return cord


static func _pick(rng: RandomNumberGenerator) -> Color:
	var roll: float = rng.randf()
	for index: int in BULB_WEIGHTS.size():
		roll -= BULB_WEIGHTS[index]
		if roll <= 0.0:
			return BULB_COLOURS[index]
	return BULB_COLOURS[0]


static func _spheres(label: String, points: Array[Vector3], colours: Array[Color], sizes: Array[float], radius: float,
		segments: int, material: Material) -> MultiMeshInstance3D:
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = segments
	sphere.rings = maxi(segments / 2, 3)
	sphere.material = material
	var multimesh: MultiMesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = sphere
	multimesh.instance_count = points.size()
	for index: int in points.size():
		var scale: float = sizes[index] if index < sizes.size() else 1.0
		multimesh.set_instance_transform(index, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * scale), points[index]))
		multimesh.set_instance_color(index, colours[index])
	var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
	instance.name = label
	instance.multimesh = multimesh
	return instance


static func _bulb_material() -> ShaderMaterial:
	var shader: Shader = Shader.new()
	shader.code = BULB_SHADER
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("energy", 3.2)
	return material


static func _bauble_material() -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.metallic = 0.65
	material.roughness = 0.22
	return material


static func _light(label: String, where: Vector3, colour: Color, energy: float, reach: float) -> OmniLight3D:
	var light: OmniLight3D = OmniLight3D.new()
	light.name = label
	light.position = where
	light.light_color = colour
	light.light_energy = energy
	light.omni_range = reach
	return light


# --- outside ----------------------------------------------------------------------------------

## Snow falling outside: over the yard beyond the door, and along the outside of both long walls, where the windows are.
static func _snowfall() -> Node3D:
	var holder: Node3D = Node3D.new()
	holder.name = "Snowfall"
	# [centre, half extents, amount, drift]. Every box stays well clear of the walls (|x| 18, z -24.9 .. 24.4) and its
	# drift points away from the hall, so no flake can wander in through the door or a window in its 14 s fall.
	var boxes: Array = [[Vector3(5.0, 14.0, -50.0), Vector3(28.0, 0.5, 15.0), 4500, Vector3(0.0, -1.0, -0.06)],
		[Vector3(-28.5, 14.0, 0.0), Vector3(4.0, 0.5, 26.0), 1400, Vector3(-0.06, -1.0, 0.0)],
		[Vector3(28.5, 14.0, 0.0), Vector3(4.0, 0.5, 26.0), 1400, Vector3(0.06, -1.0, 0.0)]]
	var soft: Gradient = Gradient.new()
	soft.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	soft.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	var dot: GradientTexture2D = GradientTexture2D.new()
	dot.gradient = soft
	dot.fill = GradientTexture2D.FILL_RADIAL
	dot.fill_from = Vector2(0.5, 0.5)
	dot.fill_to = Vector2(0.5, 0.0)
	var flake_shader: Shader = Shader.new()
	flake_shader.code = FLAKE_SHADER
	var flake_material: ShaderMaterial = ShaderMaterial.new()
	flake_material.shader = flake_shader
	flake_material.set_shader_parameter("dot", dot)
	for entry: Array in boxes:
		var process: ParticleProcessMaterial = ParticleProcessMaterial.new()
		process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		process.emission_box_extents = entry[1]
		process.direction = entry[3]
		process.spread = 4.0
		process.initial_velocity_min = 0.7
		process.initial_velocity_max = 1.1
		process.gravity = Vector3(0.0, -0.2, 0.0)
		# a slow, small sway instead of a drift: flakes rock as they fall but stay over their own ground
		process.turbulence_enabled = true
		process.turbulence_noise_strength = 0.15
		process.turbulence_noise_scale = 9.0
		process.turbulence_noise_speed_random = 0.3
		process.scale_min = 0.6
		process.scale_max = 1.5
		var flake: QuadMesh = QuadMesh.new()
		flake.size = Vector2(0.08, 0.08)
		flake.material = flake_material
		var particles: GPUParticles3D = GPUParticles3D.new()
		particles.amount = entry[2]
		particles.lifetime = 12.0  # long enough to fall the 14 m to the ground at about 1 m/s
		particles.preprocess = 12.0
		particles.position = entry[0]
		particles.process_material = process
		particles.draw_pass_1 = flake
		var extent: Vector3 = entry[1]
		particles.visibility_aabb = AABB(Vector3(-extent.x - 4.0, -22.0, -extent.z - 4.0),
			Vector3(extent.x * 2.0 + 8.0, 26.0, extent.z * 2.0 + 8.0))
		holder.add_child(particles)
	return holder


static func _night_lights(light_rig: Node3D) -> void:
	if light_rig == null:
		return
	var saved: Dictionary = {}
	for child: Node in light_rig.get_children():
		if child is Light3D:
			var light: Light3D = child
			saved[light.name] = [light.light_color, light.light_energy]
			light.light_color = MOON_COLOUR if light is DirectionalLight3D else FILL_COLOUR
			light.light_energy = MOON_ENERGY if light is DirectionalLight3D else FILL_ENERGY
	if not light_rig.has_meta(RIG_META):
		light_rig.set_meta(RIG_META, saved)


static func _night_environment(environment: Environment) -> void:
	if environment == null:
		return
	MapEnvironment.apply_skybox(environment, SKYBOX, "", MapEnvironment.THEME_WINTER, MapEnvironment.THEME_WINTER, true)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = AMBIENT
	environment.ambient_light_energy = AMBIENT_ENERGY
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_light_color = Color(0.05, 0.07, 0.15)
	environment.fog_density = 0.7
	environment.fog_depth_begin = 30.0
	environment.fog_depth_end = 140.0
	environment.fog_sky_affect = 0.0
	environment.glow_enabled = true
	environment.glow_intensity = 0.95
	environment.glow_strength = 1.0
	environment.glow_bloom = 0.04
	environment.glow_hdr_threshold = 1.0
	environment.adjustment_enabled = true
	environment.adjustment_contrast = 1.06
	environment.adjustment_saturation = 1.1
