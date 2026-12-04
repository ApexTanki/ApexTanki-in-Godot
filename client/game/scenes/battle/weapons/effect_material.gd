class_name EffectMaterial
extends RefCounted
## The one way a weapon effect's shader reaches the screen as the reference drew it (docs/WEAPONS_SPEC.md §4.3):
## every effect shader starts with [constant SHADER_HEADER] — unshaded, both faces, no depth write, the depth test ON
## (A-13), premultiplied output, Godot's fog off — includes `res://rendering/effect_colour.gdshaderinc`, and ends its
## fragment with `fx_composite(...)`; this class compiles those shaders, fills the include's uniforms and keeps the
## map's fog in the two global uniforms the include reads.
##
## Why the blend is a bool: the reference's transparent pass knows two blends only — (sourceAlpha,
## oneMinusSourceAlpha) for blendMode "normal" and (sourceAlpha, one) for ANY other mode (Camera3D.as:790-796 of
## client-main/lib/Alternativa3D711.swc, decompiled). `additive` true is that second one: vulcan's fire planes and
## tracer (MachineGunShotEffect.as:227, :230; Tracer.as:35), hammer's shot planes (SnowmanShotEffect.as:385, :394) and
## thunder's burst (`BlendMode.SCREEN`, ThunderShotEffect.as:152, :216). Every other effect is "normal".

## The render modes and the include every effect shader starts with.
const SHADER_HEADER: String = "shader_type spatial;\n" \
	+ "render_mode unshaded, cull_disabled, depth_draw_never, blend_premul_alpha, fog_disabled;\n" \
	+ "#include \"res://rendering/effect_colour.gdshaderinc\"\n"

## The include's two global uniforms (effect_colour.gdshaderinc). Registered at run time by [method ensure_globals]
## rather than in project.godot's [shader_globals], so this system needs no project-file entry.
const GLOBAL_FOG: StringName = &"effect_fog"
const GLOBAL_FOG_COLOUR: StringName = &"effect_fog_colour"

## The last fog written, so [method sync_fog] only touches the RenderingServer when something changed.
static var _fog: Vector4 = Vector4(0.0, 1.0, 0.0, 0.0)
static var _fog_colour: Vector4 = Vector4.ZERO
## Set once the two globals are registered. They live in the RenderingServer for the whole process, as this static
## does, so one registration per process is exactly right — and the server cannot be asked instead:
## `global_shader_parameter_get_list()` is editor-only and logs an error in a game.
static var _globals_ready: bool = false


## Registers the include's global uniforms once. A shader that names a global the RenderingServer does not know
## fails to compile, so [method make_shader] calls this before it sets any code.
static func ensure_globals() -> void:
	if _globals_ready:
		return
	RenderingServer.global_shader_parameter_add(GLOBAL_FOG, RenderingServer.GLOBAL_VAR_TYPE_VEC4, _fog)
	RenderingServer.global_shader_parameter_add(GLOBAL_FOG_COLOUR, RenderingServer.GLOBAL_VAR_TYPE_VEC4, _fog_colour)
	_globals_ready = true


## A [Shader] from [param body] under [constant SHADER_HEADER], the globals registered first.
static func make_shader(body: String) -> Shader:
	ensure_globals()
	var shader: Shader = Shader.new()
	shader.code = SHADER_HEADER + body
	return shader


## Fills the include's uniforms on [param material]: the blend ([param additive] — see the class comment), the
## exact composite, and the frame's tone mapper from its one owner, [GraphicsSettings] (graphics_settings.gd, "Tone
## mapping": anything that undoes the curve reads these three numbers and hard-codes none).
static func configure(material: ShaderMaterial, additive: bool) -> void:
	material.set_shader_parameter(&"fx_blend", 1 if additive else 0)
	material.set_shader_parameter(&"fx_exact", 1)
	material.set_shader_parameter(&"tonemap_curve", tonemap_curve(GraphicsSettings.tonemap_mode()))
	material.set_shader_parameter(&"tonemap_exposure", GraphicsSettings.tonemap_exposure())
	material.set_shader_parameter(&"tonemap_white", GraphicsSettings.tonemap_white())


## tonemap_inverse.gdshaderinc's `tonemap_curve` for an [enum Environment.ToneMapper]: 2 ACES, 1 Filmic, 0 anything
## else (linear) — the mapping MapEnvironment makes for the sky (map_environment.gd `_tonemap_curve`).
static func tonemap_curve(tonemap_mode: int) -> int:
	if tonemap_mode == Environment.TONE_MAPPER_ACES:
		return 2
	if tonemap_mode == Environment.TONE_MAPPER_FILMIC:
		return 1
	return 0


## Writes the reference's fog for the effects from [param environment] (null: no fog). The map's own numbers are what
## MapEnvironment.apply() put there: the ramp is `nearLimit` / `farLimit` (fog_depth_begin / _end), the colour is the
## map's `fogColor` as written (fog_light_color, a raw display colour), and fogAlpha is recovered from the density by
## inverting MapEnvironment.fog_density_for_alpha() (`density = fogAlpha^1.3 × 0.30`, map_environment.gd:1192-1193).
## ASSUMPTION: for the looks the reference never had — STORM's ×2.8 density, WINTER NIGHT's 0.22 at 5-210 m
## (WINTER_NIGHT_FOG_*), a weather effect's per-frame density — the same inversion gives their fogAlpha. The player's
## Fog row switches the effects' fog off with the map's (it writes fog_enabled).
static func sync_fog(environment: Environment) -> void:
	ensure_globals()
	var fog: Vector4 = Vector4(0.0, 1.0, 0.0, 0.0)
	var colour: Vector4 = _fog_colour
	if environment != null and environment.fog_enabled:
		var fog_alpha: float = MapEnvironment.fog_alpha_for_density(environment.fog_density)
		fog = Vector4(environment.fog_depth_begin, environment.fog_depth_end, fog_alpha, 1.0)
		var light: Color = environment.fog_light_color
		colour = Vector4(light.r, light.g, light.b, 1.0)
	if fog != _fog:
		_fog = fog
		RenderingServer.global_shader_parameter_set(GLOBAL_FOG, fog)
	if colour != _fog_colour:
		_fog_colour = colour
		RenderingServer.global_shader_parameter_set(GLOBAL_FOG_COLOUR, colour)


# --- Warm-up (WeaponWarmup; docs/WEAPONS_SPEC.md §4.3 "Warm-up") ---------------------------------------------------
#
# Every drawn effect class exposes `static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]`: it builds
# one instance of itself through its OWN factory, at the spot below, and hands the nodes back for WeaponWarmup to free
# a couple of frames later. What these helpers share is only where that instance stands, what stands in for a turret,
# and the blank texture it is drawn with — a pipeline (Forward+) and the driver's shader compile depend on the shader,
# the material's render state, the mesh's vertex format and the draw's specialization, never on what the texture holds,
# so a 2 × 2 white texture warms exactly the pipeline the weapon's own art will use, and no weapon art is read for it.

## Where a warm-up instance stands: this far in front of the camera, behind the loading overlay. ASSUMPTION: inside
## every camera's frustum and well past the near plane.
const WARM_DISTANCE_M: float = 2.0
## The side of a warm-up quad, metres — a few pixels at [constant WARM_DISTANCE_M].
## ASSUMPTION: the fragment work of a warm draw is meant to be nothing; only the compile matters.
const WARM_SIZE_M: float = 0.05
## How long a warm-up effect that takes a lifetime is asked to live, milliseconds: longer than any frame the load
## can take, so the warm-up's own countdown (WeaponWarmup.PREWARM_FRAMES) is what frees it. ASSUMPTION.
const WARM_LIFE_MS: int = 10000
## The blank texture's side, pixels. Two and not one so a frame grid cut from it still has a size.
const BLANK_TEXTURE_PX: int = 2

## The blank texture, built once per process (16 bytes; never cleared).
static var _blank_texture: ImageTexture = null


## The point [constant WARM_DISTANCE_M] in front of [param camera].
static func warm_spot(camera: Camera3D) -> Vector3:
	var view: Transform3D = camera.global_transform
	return view.origin - view.basis.z * WARM_DISTANCE_M


## A turret stand-in for the effects that hang under a turret (MuzzleFlash, ThunderBurst, ChargeSprite, the stream
## plane): a top-level [Node3D] under [param field] at [method warm_spot], whose gun axis (local −Z, `Weapon.gun_direction`)
## runs along the camera's right — across the view, so a plane locked to the gun and rolled toward the camera shows its
## face and not its edge. [param field] must be in the tree. The caller frees it with the effects under it.
static func warm_anchor(field: Node3D, camera: Camera3D) -> Node3D:
	var anchor: Node3D = Node3D.new()
	anchor.name = "WarmTurret"
	anchor.top_level = true
	anchor.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	field.add_child(anchor)
	var view: Basis = camera.global_basis
	# Columns x, y, z: x = the camera's forward (−view.z), y = its up, z = −right — right-handed (x × y = z) with −Z = right.
	anchor.global_transform = Transform3D(Basis(view.z, view.y, -view.x), warm_spot(camera))
	return anchor


## A 2 × 2 white RGBA8 texture: what a warm-up draws instead of weapon art (see the section comment).
static func blank_texture() -> Texture2D:
	if _blank_texture == null:
		var image: Image = Image.create_empty(BLANK_TEXTURE_PX, BLANK_TEXTURE_PX, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		_blank_texture = ImageTexture.create_from_image(image)
	return _blank_texture


## A one-frame [WeaponAssets.Sheet] over [method blank_texture] at [param fps], cut by WeaponAssets' own cutter
## (the one private call, as ThunderBurst makes BillboardSheet._build_material its own).
static func blank_sheet(fps: float) -> WeaponAssets.Sheet:
	return WeaponAssets._build_sheet(blank_texture(), BLANK_TEXTURE_PX, BLANK_TEXTURE_PX, fps)
