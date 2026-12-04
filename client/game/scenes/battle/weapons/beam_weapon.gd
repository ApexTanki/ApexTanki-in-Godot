class_name BeamWeapon
extends Weapon
## The charge-then-pierce gun: the trigger starts a charge, and when the charge runs out one line is
## traced through everything on it. Railgun is the weapon this is written from, and it is the base shaft
## extends: the charge, the pierce and the beam are here, and everything shaft does differently is one of
## the overridable methods at the bottom of the file.
##
## MECHANICS — the RSC railgun (docs/RSC_PORT_SPEC.md §2.4, §3.4; `AS/` = the decompiled RSC client
## `RSC\Client\library.swf`, `O/` = `AS/obfuscation/`, `TG/` = `AS/alternativa/tanks/models/weapons/targeting/`,
## `SD` = `D/shots-data.json`): the model `O/zoniseg/Nel.as`, the weapon `O/zoniseg/Gyly.as`, the data
## `O/zoniseg/Gobu.as` (`chargingTimeMsec`, `weakeningCoeff`) and the targeting `TG/Mybuwine.as`.
##   * Build (`Nel.as:131-136,203-215`): `Gobu(chargingTimeMsec, weakeningCoeff)` from the row's
##     `special_entity` (`BC:363-370`); the reload is shots-data `reload` (`Nel.as:212`); the forces are the
##     garage `physics` block (`WeaponForces(impactForce×5e6, kickback×5e6)`, `Nel.as:211`); the targeting is
##     `Mybuwine(self, id, weakeningCoeff)` — the sector loop with the penetrating caster and the `Rarimequ`
##     priority, line factor `weakeningCoeff` ([method WeaponTargetSystem.Targeting.for_stats]).
##   * Clock (`Gyly.as:111-155`): idle and `now ≥ next` with the trigger held → the charge starts:
##     `next = now + chargingTime`, charge effects, `start_fire` (`:147-155`); while charging the shot goes
##     when `now ≥ next` (`:130-136`). Releasing the trigger does not cancel a charge. The HUD value is
##     `(next − now)/chargingTime` while charging, `1 − (next − now)/reload` otherwise (`:119-126`). The cycle is
##     shot → reload → (trigger) → charge → shot.
##   * Shot `pekuna` (`Gyly.as:157-180`): `next = now + reload` first (`:161`); the recoil `kickback` at the
##     MUZZLE along −gun (`:163`); then, only if the turret is above ground (`BattleUtils.cetyryju`, `:165`):
##     the targeting, and every tank on the winning line, front to back, is pushed at its own hit point along
##     the SHOT direction by `impactForce × weakeningCoeff^i` (`gos`, `:182-196`); effects; `fire_target`.
##     Below ground it is `fire_dummy` (`:176-179`) — no line and no beam, the recoil already applied; `battle.shot`
##     carries `dummy` ([method Weapon.last_shot_dummy], WC-11), and a copy plays a relayed one with no line
##     ([method replay_shot_ex]; RSC `O/zoniseg/Fupufigu.as:147-152`).
##   * Damage is the server's (spec §0.6 P-SERVER); the report this client makes per target is the RSC
##     roll × `weakeningCoeff^i` with an independent roll per target (O-W3, ASSUMPTION A-5; spec §4.4).
##
## PRESENTATION — unchanged from the TankiVerse port (spec §0.4, D4): `weapon/railgun/RailgunModel.as`'s
## end-point and drawn-point rules and `sfx/shoot/railgun/{RailgunSFXModel,ChargeEffect,BeamEffect,ShotTrail}.as`
## — the charge sprite, the one charge-and-bang sample started at the charge and anchored at the muzzle's world
## point of that moment (RailgunSFXModel.as:147-155), the beam, its lights, the crater and the owner's contact flash on
## a pierced tank — except that, on the owner's requests of 2026-10-04, the beam is the original's rail rebuilt as a 3D beam
## with zaps and sparks ([ZapShot], with the contact flash) and the charge sprite is the original's own glow, raised in quality
## and smoothness ([ChargeSprite]). Two
## shipped bugs of that client stay fixed (00_PORT_SPEC §8.2 D-10, §6.4 item 14):
## one charge effect per press — on another player's tank, one per `battle.charge.started`
## ([method replay_charge]) — and none spawned by a spawn ([method reset] drops a running charge).

## One resolved pierce line — the RSC railgun shot result `Gezoriz` (`O/zoniseg/Gezoriz.as:8-46`, filled from
## the targeting's `Sib` by `dyri`) with the surface normals the Godot ray gives, the end-of-line flag and the
## line's score. Built by [method _line_from]; the bots, the checks and the tools read it.
class PierceResult extends RefCounted:
	## The winning direction — `Gezoriz.shotDirection` = `Sib.jesenebo()` (`Gezoriz.as:38`). The impulses are
	## applied along THIS, not along the gun axis (`Gyly.as:192`).
	var direction: Vector3 = Vector3.FORWARD
	## Every tank the line went through, nearest first — `Gezoriz.targets` (`:41-45`). A tank the marginal
	## collider flagged stays a target: `Sib.pibyli` keeps any tank hit as a tank (`TG/Sib.as:51-65`), and
	## `Gyly.gos` pushes every listed target (`Gyly.as:186-195`).
	var targets: Array[PlayerTank] = []
	## One point per target in the same order, plus the map point at the end when the line ended on the
	## map — `Gezoriz.zedusyqaf` and `lozybom` (`:32-45`).
	var points: PackedVector3Array = PackedVector3Array()
	## The surface normal at each of [member points].
	var normals: PackedVector3Array = PackedVector3Array()
	## True when the line ended on static geometry — `Gezoriz.hasStaticHit` (`:32`); false when it ran out of
	## things to hit, or ended on a tank.
	var ended_on_map: bool = false
	## The line's score — `Fylem.wacezu` over the line (`TG/priority/Fylem.as:41-62`); 0 when no direction
	## scored and the plain gun axis was taken (`TG/Fetajid.as:43,59-63`), and on a replayed line.
	var effectivity: float = 0.0


## The charging glow at the muzzle: `sfx/shoot/railgun/ChargeEffect.as` over the 30-frame sheet
## `RailgunSFXModel.createChargeTexture` composites at runtime (RailgunSFXModel.as:208-298,
## 00_PORT_SPEC §4.7) — the original's glow, which the owner asked back on 2026-10-04 after a few hours of the owner's
## own 30-frame orb sheet ("bring the old effect back; just raise its quality and boost its fps"), with those two changes
## and white on the XT skin.
##
## There is no sheet on disk. The original draws the three 256 × 256 parts into a 6300 × 210 atlas
## once, frame by frame, with per-frame alpha, rotation and scale (RailgunSFXModel.as:223-298), and
## then plays the atlas as a flipbook. This node evaluates the same three curves per pixel in a
## shader with the frame as a uniform: the composition rule is transcribed line for line, nothing is baked to a file
## outside the repository or composited on the CPU at load.
##
## FPS. The original steps the flipbook — `sprite.frame = int(currFrame)` (ChargeEffect.as:74) — so the glow advances in
## 25 pictures a second, and the curves above are written for whole frames only. The shader's frame is a float here and
## the curves are continuous in it, so every rendered frame is a new picture (60 a second on a 60 Hz display, more on a
## faster one) and the part that turns, the part that swells and the fades move smoothly. The playhead runs frames 1 → 30
## over exactly the charge, read off the wall clock the charge itself counts on (`Time.get_ticks_msec()`) and not summed
## from render deltas, which start a frame late: the original stops at frame 29 (`ChargeEffect.as:65-68`), 7 % before the
## shot with the glow still at a fifth of its opacity, and pops off; this one has faded to nothing as the beam goes.
##
## QUALITY. The parts are 256 px and were sampled bilinearly, unmipmapped, in straight alpha — soft when the glow is
## bigger than 256 px on screen, shimmering when it is smaller, and fringed where a rotated edge meets a transparent
## texel. [method hd_part] now resizes each part to twice its size with a Lanczos filter in PREMULTIPLIED alpha
## (filtering colour that carries no alpha is what fringes), builds its mipmaps, and the shader samples it trilinearly and
## composites in premultiplied alpha. The picture is the same art; it is sharper at size and calm at a distance.
##
## `AnimSprite` is a camera-facing sprite, so the quad copies the camera's basis every frame the way
## [BillboardSheet] does, and it is re-placed from the turret's matrix every frame
## (ChargeEffect.as:69-73, the `MuzzlePositionProvider` idea), which is why it hangs under the turret
## and not under the field: a charge whose tank is gone is gone with it.
class ChargeSprite extends MeshInstance3D:
	## `effect.init(user, 310, 310, …)` (RailgunSFXModel.as:109): 310 centimetres square.
	const SIZE_M: float = 3.10
	## `this.localMuzzlePosition.y = (this.localMuzzlePosition.y + 10)` (ChargeEffect.as:45): the sprite
	## sits 10 cm further down the barrel than the muzzle marker. Tanki's +Y is this project's −Z.
	const FORWARD_OFFSET_M: float = 0.10
	## `numFrames = 30` (RailgunSFXModel.as:210): the atlas has thirty cells and the material sequence
	## thirty entries, which is also `this.numFrames = materials.length` (ChargeEffect.as:47).
	const FRAME_COUNT: int = 30
	## `CHARGE_FRAME_SIZE = 210` pixels (RailgunSFXModel.as:46): the cell each 256 px part is centred in
	## and clipped to.
	const CELL_PX: float = 210.0
	## `this.currFrame = 1` and `this.sprite.frame = 1` (ChargeEffect.as:48, :51): frame 0 is never
	## drawn, and the counter starts one frame in.
	const FIRST_FRAME: float = 1.0
	## `this.sprite.softAttenuation = 140` centimetres (ChargeEffect.as:52), as proximity fade in
	## metres when the player's soft-particles setting is on — the same mapping [BillboardSheet] makes
	## for its own 130.
	const SOFT_ATTENUATION_M: float = 1.40
	## The floor under a charge time, so a malformed 0 ms cannot divide by nothing. An **assumption**;
	## every charge time the source writes is 1060-1160.
	const MIN_CHARGE_MS: int = 1
	## How much larger than the file the parts are made, and the key under which the part's own size in file pixels
	## — the unit the curves below are written in — is kept on its texture.
	const UPSCALE: int = 2
	const META_SOURCE_PX: StringName = &"source_px"

	## The three curves of `drawPart1` / `drawPart2` / `drawPart3` (RailgunSFXModel.as:223-298),
	## evaluated per pixel for the frame in the `frame` uniform. Coordinates are the cell's own pixels
	## with y down, which is `BitmapData` space, so the sign of every rotation is the source's:
	##   * part 1 is centred and static: `tx = 0.5 × (frameSize − width)` (:241-242); alpha
	##     `(frame − 1) / 14` for frames 1–14, 1 for 15–25, `1 − (frame − 25) / 5` after (:225-239);
	##   * part 2 is rotated `+2° × (frame − 1)` about the cell centre (:262-265); alpha `(frame − 1) / 5`
	##     for 1–5, 1 for 6–25, the same tail (:247-261);
	##   * part 3 is rotated `2° × (1 − frame)` and scaled (:292-296): frames 1–24 `k = (frame − 1) / 24`,
	##     alpha `k`, scale `0.4 + 0.6k`; frame 25 alpha 1, scale 1; frames 26–30 `k = 1 − (frame − 25) / 5`,
	##     alpha `k`, scale `0.2 + 0.8k` (:272-291).
	## Each draw is `blendMode = "normal"` onto a transparent bitmap (:212, :243) — source-over — so
	## the three are composited over one another in that order. Unshaded and no shadow because the
	## sprite is `useLight = false`, `useShadowMap = false` (ChargeEffect.as:106-108). It IS depth
	## tested: the third flag there, `useDepth = false`, only keeps the sprite out of the SSAO and
	## deferred-lighting depth-map reads (TextureMaterial.as:247, :250, :376, :380 — `param6.useDepth`
	## gates nothing else), and the depth test is a separate `Sprite3D.depthTest`, true by default
	## (Alternativa3D711.swc, decompiled: objects/Sprite3D.as:54; Camera3D.as:844-847 switches the test
	## to "always" only for a sprite that cleared it), which the original clears only on HUD-like
	## sprites (UserTitle.as:97, the local player's title; DamageUpEffect.as:41) and never on this one.
	## Without the test the glow painted over the local turret and barrel in front of it whenever
	## soft particles were off (docs/WEAPONS_SPEC.md A-13). The parts are composited in display space, which is where
	## `BitmapData.draw` composited them (here premultiplied, which is the same arithmetic on better-filtered texels),
	## and the sprite itself is drawn blendMode "normal" — ChargeEffect sets none — through [EffectMaterial]'s composite
	## (docs/WEAPONS_SPEC.md §4.3): a bluish glow with a white core, not the white additive starburst the port drew
	## before. The proximity-fade block is the one [BillboardSheet] carries, for the same reason: a ShaderMaterial gets
	## no fade from [BaseMaterial3D]'s generator.
	##
	## `white_amount` is 1 on the XT skin (owner-directed, 2026-10-04): the glow's colour is taken to its own brightness
	## in grey, a little lifted, so the modification's hue is gone and the white-hot core and the shape are not.
	const SHADER_BODY: String = """
uniform sampler2D part1 : filter_linear_mipmap, repeat_disable;
uniform sampler2D part2 : filter_linear_mipmap, repeat_disable;
uniform sampler2D part3 : filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// The flipbook frame, 1..30 and fractional — ChargeEffect.as:74 `sprite.frame = int(currFrame)`, here not truncated.
uniform float frame = 1.0;
// The atlas cell in pixels (CHARGE_FRAME_SIZE) and the parts' own size in FILE pixels (the texture holds more).
uniform float cell_px = 210.0;
uniform float part_px = 256.0;
// 1 on the XT skin: the glow in grey.
uniform float white_amount = 0.0;
// Metres of proximity fade; 0 switches the fade off (the player's soft-particles setting).
uniform float fade_distance = 0.0;

// A premultiplied texel of a part at `source_px` file pixels; nothing outside the part. Sampled unconditionally so the
// texture's derivatives — and with them its mip level — are defined everywhere; the part's border is transparent.
vec4 sample_part(sampler2D part, vec2 source_px) {
	vec2 uv = source_px / part_px;
	vec2 inside = step(vec2(0.0), uv) * step(uv, vec2(1.0));
	return texture(part, uv) * (inside.x * inside.y);
}

// Source-over of premultiplied colours: BitmapData.draw with blendMode "normal".
vec4 over(vec4 below, vec4 above) {
	return above + below * (1.0 - above.a);
}

void fragment() {
	float f = clamp(frame, 1.0, 30.0);
	vec2 p = UV * cell_px;
	vec2 centre = vec2(0.5 * cell_px);
	vec2 half_part = vec2(0.5 * part_px);
	vec2 d = p - centre;
	// part 1 — RailgunSFXModel.as:223-244
	float a1 = f < 15.0 ? (f - 1.0) / 14.0 : (f < 25.0 ? 1.0 : 1.0 - (f - 25.0) / 5.0);
	vec4 c1 = sample_part(part1, p - (centre - half_part)) * clamp(a1, 0.0, 1.0);
	// part 2 — :245-267, rotated +2 degrees per frame about the cell centre
	float a2 = f < 6.0 ? (f - 1.0) / 5.0 : (f < 25.0 ? 1.0 : 1.0 - (f - 25.0) / 5.0);
	float theta2 = 2.0 * (f - 1.0) * PI / 180.0;
	float c = cos(theta2);
	float s = sin(theta2);
	vec2 src2 = vec2(c * d.x + s * d.y, -s * d.x + c * d.y) + half_part;
	vec4 c2 = sample_part(part2, src2) * clamp(a2, 0.0, 1.0);
	// part 3 — :268-298, rotated -2 degrees per frame and scaled
	float a3;
	float sc;
	if (f < 25.0) {
		float k = (f - 1.0) / 24.0;
		a3 = k;
		sc = 0.4 + 0.6 * k;
	} else {
		float k = 1.0 - (f - 25.0) / 5.0;
		a3 = k;
		sc = 0.2 + 0.8 * k;
	}
	float theta3 = -theta2;
	c = cos(theta3);
	s = sin(theta3);
	vec2 src3 = vec2(c * d.x + s * d.y, -s * d.x + c * d.y) / sc + half_part;
	vec4 c3 = sample_part(part3, src3) * clamp(a3, 0.0, 1.0);
	vec4 texel = over(over(c1, c2), c3);
	float texel_alpha = clamp(texel.a, 0.0, 1.0);
	vec3 display_rgb = clamp(texel.rgb / max(texel.a, 0.0001), 0.0, 1.0);
	float luma = dot(display_rgb, vec3(0.299, 0.587, 0.114));
	display_rgb = mix(display_rgb, vec3(clamp(luma * 1.1, 0.0, 1.0)), white_amount);
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		texel_alpha *= clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	vec4 fx = fx_composite(display_rgb, texel_alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

	## The one compiled [Shader], shared by every charge; only the material in front of it is per
	## charge. A `static var` because a Shader is a constructor call, not a constant expression.
	static var _shader: Shader = null
	## The parts after [method hd_part], by the path they were asked for under, so a turret swap costs a lookup.
	static var _hd_parts: Dictionary = {}

	## The turret the glow follows — `this.turret` (ChargeEffect.as:46).
	var _turret: Node3D = null
	## The muzzle marker plus [constant FORWARD_OFFSET_M] down the barrel, turret-local metres.
	var _local_anchor: Vector3 = Vector3.ZERO
	## When the glow started, on [method Time.get_ticks_msec]'s clock — the one the charge counts down on.
	var _start_ms: int = 0
	## The playhead, in frames — fractional: [constant FIRST_FRAME] at the press, [constant FRAME_COUNT] at the shot.
	var _frame: float = FIRST_FRAME
	## Frames per millisecond: the 29 frames from the first to the last in the charge time.
	var _frames_per_ms: float = 0.0
	## The per-charge material, kept so the frame write needs no lookup.
	var _material: ShaderMaterial = null

	## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): one glow through
	## [method play] on a turret stand-in ([method EffectMaterial.warm_anchor]) with the blank texture as all
	## three parts — the charge shader's pipeline — charging [constant EffectMaterial.WARM_LIFE_MS] so the
	## caller's countdown frees it (with the anchor, which is what is returned). Nothing when [param field] is not
	## in the tree.
	static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
		var nodes: Array[Node] = []
		if field == null or camera == null or not field.is_inside_tree():
			return nodes
		var anchor: Node3D = EffectMaterial.warm_anchor(field, camera)
		var blank: Texture2D = EffectMaterial.blank_texture()
		var sprite: ChargeSprite = play(anchor, Vector3.ZERO, EffectMaterial.WARM_LIFE_MS, blank, blank, blank, false)
		if sprite == null:
			anchor.free()
			return nodes
		nodes.append(anchor)
		return nodes

	## The part at [param relative_path] below the resource-server folder, made ready for the glow: twice its size by a
	## Lanczos resize in premultiplied alpha, with mipmaps — see the class comment. Cached. Null when the file is
	## missing. A part that cannot be converted is returned as it is (the shader reads its size off its meta).
	static func hd_part(relative_path: String) -> Texture2D:
		if _hd_parts.has(relative_path):
			return _hd_parts[relative_path]
		var source: Texture2D = WeaponAssets.texture(relative_path)
		if source == null:
			return null
		var made: Texture2D = source
		var image: Image = source.get_image()
		if image != null and not image.is_empty() and not image.is_compressed():
			var source_px: int = image.get_width()
			image = image.duplicate() as Image
			image.convert(Image.FORMAT_RGBA8)
			image.premultiply_alpha()
			image.resize(image.get_width() * UPSCALE, image.get_height() * UPSCALE, Image.INTERPOLATE_LANCZOS)
			image.generate_mipmaps()
			var upscaled: ImageTexture = ImageTexture.create_from_image(image)
			upscaled.set_meta(META_SOURCE_PX, source_px)
			made = upscaled
		else:
			source.set_meta(META_SOURCE_PX, source.get_width())
		_hd_parts[relative_path] = made
		return made

	## Starts the glow on [param turret] at [param local_muzzle] (turret-local metres) for a charge of
	## [param charge_ms], drawn from the three parts of [method hd_part] (white when [param white]: the XT skin), and
	## returns the node — or null when a part is missing, which is what the original threw on
	## (RailgunSFXModel.as:188-206).
	static func play(turret: Node3D, local_muzzle: Vector3, charge_ms: int, part1: Texture2D,
			part2: Texture2D, part3: Texture2D, white: bool) -> ChargeSprite:
		if turret == null or part1 == null or part2 == null or part3 == null:
			return null
		var sprite: ChargeSprite = ChargeSprite.new()
		sprite.name = "ChargeSprite"
		sprite._turret = turret
		# Tanki's +Y is the barrel; after the axis swap (tanki_space.gd:16-17) that is local −Z here.
		sprite._local_anchor = local_muzzle + Vector3(0.0, 0.0, -FORWARD_OFFSET_M)
		sprite._frames_per_ms = float(FRAME_COUNT - 1) / float(maxi(charge_ms, MIN_CHARGE_MS))
		sprite._start_ms = Time.get_ticks_msec()
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(SIZE_M, SIZE_M)
		sprite.mesh = quad
		sprite._material = _build_material(part1, part2, part3, white)
		sprite.material_override = sprite._material
		# `useShadowMap = false` (ChargeEffect.as:108); a glow that lives a second is no part of a GI bake.
		sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sprite.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		sprite.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
		# Driven per rendered frame, so it must not also be interpolated between physics ticks.
		sprite.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		# Under the turret and not under the WeaponField, for the reason [MuzzleFlash] gives: it must
		# follow the barrel for its whole life and must not outlive the tank.
		turret.add_child(sprite)
		sprite._material.set_shader_parameter(&"frame", sprite._frame)
		sprite._place()
		return sprite

	## Ends the glow now — `ChargeEffect.kill` (ChargeEffect.as:86-89), which pushes the counter past
	## the end. Safe to call twice.
	func stop() -> void:
		set_process(false)
		if not is_queued_for_deletion():
			queue_free()

	## The frame the playhead has passed, 1 … [constant FRAME_COUNT] — for the check.
	func current_frame() -> int:
		return clampi(floori(_frame), 1, FRAME_COUNT)

	## The playhead's exact position, frames — for the check.
	func playhead() -> float:
		return _frame

	## How fast the playhead runs, frames a second — for the check.
	func frames_per_second() -> float:
		return _frames_per_ms * 1000.0

	func _process(_delta: float) -> void:
		if not is_instance_valid(_turret) or not _turret.is_inside_tree():
			queue_free()
			return
		_frame = FIRST_FRAME + float(Time.get_ticks_msec() - _start_ms) * _frames_per_ms
		# The glow is over when the playhead reaches the last frame: the shot's own moment, the frame's opacity 0.
		if _frame >= float(FRAME_COUNT):
			queue_free()
			return
		_place()
		_material.set_shader_parameter(&"frame", _frame)

	## `matrix.setMatrix(turret…); matrix.transformVector(localMuzzlePosition, globalPosition)`
	## (ChargeEffect.as:69-73), then the camera's own basis, which is what an `AnimSprite` faces.
	func _place() -> void:
		if not is_inside_tree() or not is_instance_valid(_turret) or not _turret.is_inside_tree():
			return
		var anchor: Vector3 = _turret.global_transform * _local_anchor
		var camera: Camera3D = get_viewport().get_camera_3d()
		if camera == null:
			global_position = anchor
			return
		# The quad's normal is local +Z and a camera looks down its own −Z, so copying the camera's
		# basis turns the face back toward it; `rotation = 0` (RailgunSFXModel.as:109) adds no roll.
		global_transform = Transform3D(camera.global_basis, anchor)

	## The shared [Shader], compiled on first use.
	static func _shader_instance() -> Shader:
		if _shader == null:
			_shader = EffectMaterial.make_shader(SHADER_BODY)
		return _shader

	## One charge's material: the shared shader, the reference's blend ("normal") and the frame's tone
	## mapper, the three parts, the parts' own size in file pixels (read off the part's meta — the atlas recipe
	## centres by `sourceBitmapData.width`, RailgunSFXModel.as:241) and the proximity fade the player's
	## soft-particles setting asks for.
	static func _build_material(part1: Texture2D, part2: Texture2D, part3: Texture2D, white: bool) -> ShaderMaterial:
		var material: ShaderMaterial = ShaderMaterial.new()
		material.shader = _shader_instance()
		EffectMaterial.configure(material, false)
		material.set_shader_parameter(&"part1", part1)
		material.set_shader_parameter(&"part2", part2)
		material.set_shader_parameter(&"part3", part3)
		material.set_shader_parameter(&"cell_px", CELL_PX)
		material.set_shader_parameter(&"part_px", float(maxi(int(part1.get_meta(META_SOURCE_PX, part1.get_width())), 1)))
		material.set_shader_parameter(&"white_amount", 1.0 if white else 0.0)
		material.set_shader_parameter(&"fade_distance",
			SOFT_ATTENUATION_M if GraphicsSettings.soft_particles_enabled() else 0.0)
		return material


# --- The RSC keys and the numbers that are code (docs/RSC_PORT_SPEC.md §2.4, §3.4) -------------------

## The row's charge, milliseconds — `special_entity.chargingTimeMsec`, 1160 / 1127 / 1093 / 1060 on M0–M3
## (`SD:371 / 417 / 284 / 310`), read into `Gobu` (`BC:363-370`; `O/zoniseg/Nel.as:131-136`;
## `O/zoniseg/Gobu.as:15-30`) and handed to `Gyly` as its charge time (`Nel.as:212`). WeaponCatalog carries it in
## `stats.extras` for the railgun alone; [method WeaponStats.charge_ms] reads it.
const KEY_CHARGING_TIME: String = "chargingTimeMsec"
## The row's pierce factor — `special_entity.weakeningCoeff`, 0.3536 / 0.569 / 0.7845 / 1 on M0–M3
## (`SD:372 / 418 / 285 / 311`; garage "Penetration" `WEAPON_WEAKENING_COEFF` 35.36 … 100 %, `W/railgun.json:52 /
## 214 / 376 / 538`). Target `i` (0-based, front to back) is pushed with `impactForce × k^i` (`Gyly.as:186-195`),
## the line score weights it the same way (`TG/Mybuwine.as:14-17`), and the damage report takes the same factor
## (O-W3).
const KEY_WEAKENING_COEFF: String = "weakeningCoeff"
## `INFINITY = 20000` centimetres (RailgunModel.as:40): how far the beam is DRAWN when the line ended
## on nothing — `muzzle + INFINITY × gunDirection` with no hit at all (:322-324), and the last hit
## point pushed out to this distance from the muzzle when the line only went through tanks (:332).
const BEAM_DRAW_LENGTH_M: float = 200.0
## `DECAL_RADIUS = 50` centimetres (RailgunModel.as:36) — a 0.50 m crater on the terminal point, and
## unlike smoky it is dropped whether or not the line went through tanks first (:355, :359).
const DECAL_RADIUS_M: float = 0.50
## `SOUND_VOLUME = 1` (RailgunSFXModel.as:47) — the one sample, at the charge.
const SHOT_SOUND_VOLUME: float = 1.0
## The colours of the railgun's beam ([ZapShot]) on M0 … M3: the original's own, which the owner asked to keep ("don't lose
## the colours of M0–M3", 2026-10-04). The original draws the beam from two textures per modification, `railgun.png` (the
## core) and `sh.png` (the glow); each tint is the mean colour of the saturated pixels of its texture (weight = alpha ×
## (largest − smallest channel)), measured on the resource server's files on 2026-10-04. Glow: #E2F2FB pale ice-blue,
## #7DF5FF cyan, #DC7DFF violet, #FEEF7D yellow. Core: #BEE5EE, #79E4EE, #A77DFA, #D8C976. The lights have colours of their
## own (sfx_data.json) and are not touched; the charge glow ([ChargeSprite]) needs none, its parts carry theirs.
const BEAM_GLOW_TINTS: Array[Color] = [
	Color8(0xE2, 0xF2, 0xFB),
	Color8(0x7D, 0xF5, 0xFF),
	Color8(0xDC, 0x7D, 0xFF),
	Color8(0xFE, 0xEF, 0x7D),
]
const BEAM_CORE_TINTS: Array[Color] = [
	Color8(0xBE, 0xE5, 0xEE),
	Color8(0x79, 0xE4, 0xEE),
	Color8(0xA7, 0x7D, 0xFA),
	Color8(0xD8, 0xC9, 0x76),
]
## The beam on the XT skin: white (owner-directed, 2026-10-04), on every modification; the charge glow goes grey-white
## there too ([method _wears_xt_skin]).
const BEAM_TINT_XT: Color = Color.WHITE
## The ending of the turret skin id that is the XT look — `railgun_xt` (docs/GARAGE_2017_2019_SPEC.md §4.2).
const XT_SKIN_SUFFIX: String = "_xt"
## Where a REPLAYED railgun shot enters the one sample, milliseconds — an ASSUMPTION measured on the file,
## not a number of the source; see [method replay_shot].
const REPLAY_SOUND_SEEK_MS: int = 1040
## How late past the end of a REPLAYED charge its shot may arrive and still be the shot whose bang that charge's
## sample already carries, milliseconds — and how long past its end a replayed charge whose shot never came keeps its
## sample playing. An ASSUMPTION, not a number of the source (whose remote railgun has no delay and no timeout): the
## charge and the shot travel the same FIFO with the same render delay ([method RemoteTank.schedule_replay_charge]), so
## they arrive the charge time apart give or take the network's jitter, which this bounds. See [method replay_shot].
const REPLAY_CHARGE_MATCH_SLACK_MS: int = 1000

## How far one ray reaches, metres. RSC's railgun and shaft cast 1·10¹⁰ cm (`TG/Mybuwine.as:12`;
## `WP/shaft/Fofewago.as:58,184`) — its way of saying "unlimited" — which WeaponCatalog transcribes as
## `stats.max_range_m`; owner decision O-W15 keeps Arena's 1 000 m physics cap
## ([constant WeaponTargetSystem.PHYSICS_RAY_CAP_M]): a 1·10⁸ m segment resolves its hit fraction in single
## precision, which quantises the hit point to metres, and no map is that wide.
const RAY_LENGTH_CAP_M: float = WeaponTargetSystem.PHYSICS_RAY_CAP_M
## `TubeLightEffect.CAMERA_DISTANCE_COEF = 1.5` (models/sfx/TubeLightEffect.as:17): the beam light is
## no longer than `camera.farClipping / 1.5` (:75-77).
const TUBE_LIGHT_CAMERA_DISTANCE_COEF: float = 1.5
## The most lights the chain that stands in for the tube light may have. An **ASSUMPTION**: a performance bound and not
## a number of the source, whose tube is one capsule. The chain was one light per `attenuationEnd` of the curve — 5 m — so
## a 200 m shot made 41 of them, and each registers with GraphicsSettings (a pass over every effect light) and again
## when it frees itself. Past this many the spacing is stretched, so the chain still runs the length of the beam.
const TUBE_LIGHT_MAX_COUNT: int = 8
## Below this the direction from the muzzle to the end point has no length and the beam is drawn
## down the gun axis instead; an **assumption** the size of a floating-point epsilon, because the
## original normalises the vector without a guard (RailgunModel.as:365).
const MIN_REACH_SQUARED: float = 0.000001

## How many rays the last sector targeting of a beam ([method _trace], shaft's quick shot) cast — every cast of the
## RSC loop, each recast past a pierced tank included ([member WeaponTargetSystem.rays_cast_last_call]). Diagnostic
## only, for the checks.
static var rays_cast_last_call: int = 0
## How many candidate directions the last sector targeting of a beam had — the `Wit` split's directions plus the gun
## axis `Fetajid` adds (`TG/Fetajid.as:42-44`; [member WeaponTargetSystem.directions_last_call] + 1); the loop casts
## them best-first and stops early. A replayed line walks the wire's direction and leaves it alone (the tools reset it
## to −1 to see that). Diagnostic only.
static var directions_scored_last_call: int = 0

## The three charge parts, `turret/<id>/m<N>/charge_part{1,2,3}.png`, 256 × 256 each (verified on
## disk for all four modifications): `<shotEffectId>_chargingPart1..3` (WeaponsManager.as:77 →
## resourceImages.json:4579-4580 and its siblings), as [method ChargeSprite.hd_part] makes them ready.
var _charge_parts: Array[Texture2D] = [null, null, null]
## The crater, `railgun/RailgunModel_DECAL.png`, 32 × 32 (RailgunModel_DECAL.as:6).
var _decal_texture: Texture2D = null
## `railgun_shot` → `turret/railgun/railgun.mp3` (manifests/resourceSound.json:221-222), 5.46 s of
## charge and bang in one sample.
var _shot_sound: AudioStream = null

## True from the press to the shot — RSC's `hafireco` (`O/zoniseg/Gyly.as:50,130,149,160`). A flag and not a
## comparison against the clock, so the frame on which the time runs out still belongs to the charge until
## [method tick] has resolved the shot.
var _charging: bool = false
## The millisecond the charge ends, on [method Time.get_ticks_msec]'s clock — RSC's `rosizeny = now +
## chargingTime` while charging (`Gyly.as:150`), the same `getTimer()` clock its reload stamp runs on (`:161`).
var _charge_end_ms: int = 0
## The glow playing for the current charge, or null.
var _charge_sprite: ChargeSprite = null
## The charge light — `chargeLightEffect` (RailgunSFXModel.as:61), one at a time (:115-118).
var _charge_light: WeaponLight = null
## The charge-and-bang voice started with the current charge, or null.
var _charge_voice: AudioStreamPlayer3D = null
## When (on [method Time.get_ticks_msec]'s clock) the charge now showing on ANOTHER player's tank was replayed
## ([method replay_charge]), or −1 when none is waiting for its shot. Never set on a local weapon.
var _replay_charge_ms: int = -1


## Resolves this modification's art. Everything is cached inside [WeaponAssets] (the charge parts, made ready, inside
## [ChargeSprite]), so a turret swap costs a dictionary lookup and a missing data folder costs one warning and a silent
## weapon. A weapon that does not charge (shaft) has no glow and does not load the parts.
func _on_setup() -> void:
	if has_charge():
		_charge_parts = [
			ChargeSprite.hd_part(_asset_path("charge_part1.png")),
			ChargeSprite.hd_part(_asset_path("charge_part2.png")),
			ChargeSprite.hd_part(_asset_path("charge_part3.png")),
		]
	_decal_texture = WeaponAssets.decal_texture(_decal_path())
	_shot_sound = WeaponAssets.sound(_sound_path())


## The trigger came up. Only the flag moves: a charge already running goes on to its shot — RSC's
## `fivuli` fires a running charge whatever the trigger does (`O/zoniseg/Gyly.as:130-136`).
func deactivate(now_ms: int, notify: bool = true) -> void:
	super.deactivate(now_ms, notify)


## RSC `Gyly.fivuli` (`O/zoniseg/Gyly.as:128-145`), in its order: while charging, the shot when `now ≥ next`
## (`:130-136`); otherwise, `now ≥ next` with the trigger held starts the charge (`:137-142`) — so a held trigger
## charges again the moment the reload ends, and nothing is read while either clock runs. Returns the RSC status
## (`getStatus`, `:119-126`): `(next − now)/chargingTime` while charging — the bar drains 1 → 0 — and
## `1 − (next − now)/reload` otherwise.
func tick(now_ms: int, _delta_ms: int) -> float:
	_expire_replay_charge(now_ms)
	var charge: int = _charge_ms()
	if _charging:
		var left: int = _charge_end_ms - now_ms
		if left <= 0:
			left = 0
			_charging = false
			# `pekuna` stamps `next = now + reload` before anything else (`Gyly.as:161`), so a shot that finds
			# nothing — or a dummy shot from a turret inside the map — still costs a full reload.
			stamp_reload(now_ms)
			_on_charge_finished(now_ms)
			_fire_shot(now_ms)
		return float(left) / float(maxi(charge, 1))
	if now_ms < _next_ready_ms:
		return get_indicator(now_ms)
	if _trigger_pressed:
		if charge > 0:
			_start_charge(now_ms)
		else:
			# No charge at all — a subclass that asks for none, or a row without the key. The base
			# gate of [method Weapon.tick] then applies unchanged.
			stamp_reload(now_ms)
			_shots += 1
			_fire_shot(now_ms)
			return 0.0
	return 1.0


## The HUD value without advancing anything: RSC `getStatus` (`O/zoniseg/Gyly.as:119-126`) —
## `(next − now)/chargingTime` while charging (the bar drains 1 → 0 over the charge) and
## `1 − (next − now)/reload` otherwise, which is the number [method Weapon.get_indicator] gives.
func get_indicator(now_ms: int) -> float:
	if _charging:
		return clampf(float(charge_left_ms(now_ms)) / float(maxi(_charge_ms(), 1)), 0.0, 1.0)
	return super.get_indicator(now_ms)


## True when a press right now would start a charge: neither charging nor reloading (`Gyly.as:130,139`).
func is_ready(now_ms: int) -> bool:
	return not _charging and super.is_ready(now_ms)


## Back to the state a fresh spawn leaves: RSC `Gyly.reset` (`O/zoniseg/Gyly.as:111-117`) — `next = 0`, not
## charging, the charge effects dropped (`effects.tesebelyd()`), the trigger up. No charge effect is spawned by a
## spawn (the TankiVerse client's `setLocalUser` did, D-10).
func reset() -> void:
	super.reset()
	_charging = false
	_charge_end_ms = 0
	_drop_charge_effects()


## Death, a turret swap or leaving the battle: the charge effects are the only thing this weapon
## holds — the beam and its lights belong to the field and outlive the tank, as `BeamEffect` does
## (its `owner` is null, BeamEffect.as:94-97) — and the charge itself goes with them. PlayerTank goes on ticking the
## weapon of a dead or phantom tank, so a countdown left running fired its shot up to the charge time later from a
## tank that was no longer there to fire it: beam, crater, lights and kickback, and a `battle.shot` the server
## refuses as not_alive. The original ends a charge at the respawn (`reset`, RailgunModel.as:296-300; its
## `stopEffects` is empty, :301-303); here the weapon is ticked in between, so it ends here, as in [method reset].
func stop_effects() -> void:
	_charging = false
	_charge_end_ms = 0
	_drop_charge_effects()


## True from the press until the shot goes off.
func is_charging() -> bool:
	return _charging


## True when this weapon charges before it fires — a railgun row with `chargingTimeMsec`; false for shaft, whose
## [method _charge_ms] is 0.
func has_charge() -> bool:
	return _charge_ms() > 0


## True while ANOTHER player's charge is drawn on this tank: the glow a replayed charge put under the turret
## ([method replay_charge]) is still showing. For the checks.
func is_replay_charging() -> bool:
	return not is_local and is_instance_valid(_charge_sprite) and not _charge_sprite.is_queued_for_deletion()


## Milliseconds of charge left at [param now_ms] — RSC `rosizeny − now` while `hafireco` (`Gyly.as:123`); 0 when not
## charging.
func charge_left_ms(now_ms: int) -> int:
	if not _charging:
		return 0
	return maxi(_charge_end_ms - now_ms, 0)


# --- The charge (RailgunModel.as:272-289) ----------------------------------------------------------


## A press on a ready weapon — RSC `Gyly.sygydyjo` (`O/zoniseg/Gyly.as:147-155`): `next = now + chargingTime`,
## the charge effects (`effects.qis(…, chargingTime)`), `start_fire` (`callback.nafyd` → `Nel.as:229-232`).
func _start_charge(now_ms: int) -> void:
	_charging = true
	_charge_end_ms = now_ms + _charge_ms()
	# The tap has produced its shot: a release cannot cancel the charge (`Gyly.as:130-136`), so the shot one
	# charge from now is already certain, and [method Weapon.try_fire] — which is PlayerTank.fire() — reports it
	# now rather than never.
	_shots += 1
	_play_charge_effects(_barrel_index(), _charge_ms())
	# `start_fire` right after the effects (`Gyly.as:151-154`): [BattleScreen] sends it as `battle.charge`, so every
	# other client shows this charge too.
	if is_local:
		charge_started.emit(_barrel_index())
	_on_charge_started(now_ms)


## The charge glow, the charge light and the one sound. All three are started at the press
## (RailgunModel.as:278-287), and the sound is anchored at the muzzle's world point of that moment —
## `createSoundShotEffect(turret, user, _globalMuzzlePosition)` (:283, RailgunSFXModel.as:147-155) —
## so it does not follow a tank that drives off while it charges.
func _play_charge_effects(index: int, charge_ms: int) -> void:
	_drop_charge_effects()
	var parent: Node3D = _effect_parent()
	var local_muzzle: Vector3 = _tank.get_muzzle_local(index)
	var muzzle_world: Vector3 = muzzle_transform(index).origin
	if _turret != null:
		_charge_sprite = ChargeSprite.play(_turret, local_muzzle, charge_ms, _charge_parts[0], _charge_parts[1],
			_charge_parts[2], false)
	# `getLightDataMuzzle` is the CHARGE light for this weapon (RailgunSFXModel.as:122): the 600 ms
	# `_muzzle` curve played over the whole charge with `initFromTime`, welded to the turret at the
	# muzzle by a `MuzzlePositionProvider` (:120-122). The curve never reaches zero — it settles at
	# intensity 0.3 and 8.00 m (sfx_data.json:644) and simply ends with the charge.
	var charge_light: Dictionary = WeaponLights.animation(_light_id("muzzle"))
	if not charge_light.is_empty() and parent != null:
		_charge_light = WeaponLight.play_over(parent, charge_light, charge_ms, muzzle_world, _turret, local_muzzle)
	if _shot_sound != null and parent != null:
		_charge_voice = WeaponAudio.play_3d(parent, _shot_sound, muzzle_world, SHOT_SOUND_VOLUME, 0)


## Drops whatever the current charge is still showing. The original kills only the previous charge
## LIGHT when a new charge starts (RailgunSFXModel.as:115-118) and lets the sprite run out; the sound
## it cuts through `SoundManager.killEffectsByOwner` when the owning tank dies mid-charge
## (SoundManager.as:163-178, recon 01 §3.7). All three go together here: a charge that was dropped
## has nothing left to show or say.
func _drop_charge_effects() -> void:
	if is_instance_valid(_charge_sprite):
		_charge_sprite.stop()
	_charge_sprite = null
	if is_instance_valid(_charge_light):
		_charge_light.stop()
	_charge_light = null
	if is_instance_valid(_charge_voice):
		_charge_voice.queue_free()
	_charge_voice = null
	_replay_charge_ms = -1


## The glow and its light live under the turret and the field, and the charge-and-bang voice under the field with
## no owner: a weapon freed with its tank — a REMOTE tank whose player left mid-charge (the roster frees it) — takes
## them along, as the original's `destroy` → `stopEffects` does (client-to-original RemoteRailgunWeapon.as:45-48,
## RailgunEffects.as:247-263). The same rule [ShaftWeapon], [HealWeapon] and [SpinupWeapon] follow for their loops.
func _exit_tree() -> void:
	_drop_charge_effects()


# --- Another player's charge (docs/WEAPONS_SPEC.md §2.13) -----------------------------------------


## `battle.charge.started`: the owner pressed and its charge began — the original's remote `startFire`
## (client-main RailgunModel.as:97-137, reached through BattleController.as:602-605 and `parseStartFire`, :1413-1419):
## the same charge glow on this tank's turret at its muzzle (:121), the same charge light welded to the muzzle
## (RailgunSFXModel.as:104-124) and the same charge-and-bang sample anchored at the muzzle's world point (:133-137,
## RailgunSFXModel.as:147-155) — [method _play_charge_effects], the three the shooter's own screen shows. The countdown
## is NOT started: the shot is the owner's and arrives as its own `battle.shot.fired` ([method replay_shot]); a copy
## that counted down itself would fire a second, self-made shot. One charge per message — the original's `firstshot`
## double charge (:126-131) is D-10.
func replay_charge(now_ms: int) -> void:
	if is_local or not has_charge():
		return
	_play_charge_effects(_barrel_index(), _charge_ms())
	_replay_charge_ms = now_ms


## A replayed charge whose shot has not come [constant REPLAY_CHARGE_MATCH_SLACK_MS] after the charge's end — its
## owner's `battle.shot` refused, or lost with a round's finish — is dropped: its glow and light have already run out,
## and the rest of its sample goes. A shot that came is the end of the wait ([method replay_shot]).
func _expire_replay_charge(now_ms: int) -> void:
	if _replay_charge_ms < 0 or now_ms - _replay_charge_ms <= _charge_ms() + REPLAY_CHARGE_MATCH_SLACK_MS:
		return
	_drop_charge_effects()


# --- The shot (RailgunModel.as:308-378) -----------------------------------------------------------


## The railgun's shot as another player's tank fires it. `battle.shot.fired` is sent when the beam
## GOES (that is when [signal shot_fired] is emitted), so the replay is the shot: the pierce line, the
## beam, the lights and the crater, at once. The charge before it came as its own message
## ([method replay_charge]), and its sample already carries the bang: the original's remote `fire` plays
## no sound at all (client-main RailgunModel.as:139-218), and neither does this when the charge it
## follows was replayed here — the shot arriving within the charge plus [constant REPLAY_CHARGE_MATCH_SLACK_MS]
## with that charge's voice still playing. The glow and light are not cut at the shot: the original lets
## `ChargeEffect` run its own life.
##
## The FALLBACK, for a shot whose charge this client never replayed (a late join, a tank rebuilt from a roster
## change mid-charge, a charge the server refused or its voice culled by the voice budget (BattleAudio.MAX_SOUNDS_3D, 21 slots)): the copy
## plays the one sample from the beat where the bang starts. ASSUMPTION, measured and not read from the
## ActionScript: the sample, `turret/railgun/railgun.mp3` (5.46 s), is the whole charge-then-bang and the
## shooter starts it at the press (see [method _play_charge_effects]); its loudness steps from about 3 000 to
## about 11 000 RMS at 1.02-1.06 s (20 ms windows of the file decoded at 8 kHz mono, 2026-09-22) and stays
## there until 1.4 s, around the shot's 1.2 s. [constant REPLAY_SOUND_SEEK_MS] enters it there, so the bang
## lands on the beam.
var _replaying_line: bool = false
var _replay_origin: Vector3
var _replay_direction: Vector3
## True while [method replay_shot_ex] resolves a relayed `fire_dummy` (`battle.shot.fired.dummy`, WC-11).
var _replay_dummy: bool = false

func replay_shot(now_ms: int, origin: Vector3, direction: Vector3, muzzle_index: int) -> void:
	if is_local:
		return
	var charged: bool = _replay_charge_ms >= 0 and is_instance_valid(_charge_voice) \
		and now_ms - _replay_charge_ms <= _charge_ms() + REPLAY_CHARGE_MATCH_SLACK_MS
	_replay_charge_ms = -1
	# The wire's direction is walked only when it can be normalised. [RemoteTank] refuses non-finite vectors and lets a
	# zero-length one through, which drew a zero-length beam (and emitted a zero direction); like ProjectileWeapon's
	# replay for its launch direction, a degenerate one leaves the line to this tank's own fan, with the same
	# guard ([constant ProjectileWeapon.MIN_WIRE_DIRECTION_SQUARED]) — an **ASSUMPTION**: the original's sender always writes the aim.
	_replaying_line = direction.is_finite() and direction.length_squared() > ProjectileWeapon.MIN_WIRE_DIRECTION_SQUARED
	_replay_origin = origin
	_replay_direction = direction.normalized() if _replaying_line else Vector3.ZERO
	super(now_ms, origin, direction, muzzle_index)
	_replaying_line = false
	var parent: Node3D = _effect_parent()
	if not charged and _shot_sound != null and parent != null:
		WeaponAudio.play_3d(parent, _shot_sound, muzzle_transform(_barrel_index()).origin,
			SHOT_SOUND_VOLUME, 0, REPLAY_SOUND_SEEK_MS)


## [method replay_shot] with the wire's optional fields: `dummy` (RSC `fire_dummy`, `battle.shot.fired.dummy`, WC-11) makes
## the copy play the recoil and nothing of the line — the remote railgun's `nakole` (`O/zoniseg/Fupufigu.as:147-152`), routed
## by `AS/BattleController.as:1709-1731` — whatever its own pose says; a shot without it walks the owner's line.
func replay_shot_ex(now_ms: int, origin: Vector3, direction: Vector3, muzzle_index: int, extras: Dictionary) -> void:
	_replay_dummy = bool(extras.get("dummy", false))
	replay_shot(now_ms, origin, direction, muzzle_index)
	_replay_dummy = false


## The charge has run out: RSC `Gyly.pekuna` (`O/zoniseg/Gyly.as:157-180`) in its order. The reload has already
## been stamped by [method tick] (`:161`).
##   1. the recoil — `addWorldForceScaled(muzzle, gunDirection, −kickback×5e6)` at the MUZZLE (`:162-163`; spec
##      §3.1.7), applied whatever the shot then meets;
##   2. RSC `BattleUtils.cetyryju` (`:165`; [method Weapon.is_turret_above_ground]): a turret inside the map fires
##      a DUMMY shot — `fire_dummy` (`:176-179`), no targeting, no impulse, no `syh` effects, so no beam;
##      [signal Weapon.shot_fired] goes out with [method Weapon.last_shot_dummy] true — `battle.shot.dummy` (WC-11), so
##      the server's reload clock runs and the other clients' copies play it with no line — and no target is reported.
##      A replaying copy runs no gate of its own: the wire's `dummy` decides ([method replay_shot_ex]);
##   3. otherwise the sector targeting ([method _trace]), every tank on the winning line pushed in order
##      (`gos`, `:182-196`; [method _apply_pierce]), the effects (`syh`, `:198-218` — the beam, its lights and the
##      crater are the TankiVerse presentation kept as it was), `fire_target` (`:174`).
func _fire_shot(_now_ms: int) -> void:
	var index: int = _barrel_index()
	var origin: Vector3 = _aim_origin(index)
	var direction: Vector3 = gun_direction()
	var muzzle: Vector3 = _beam_origin(index)

	# `Gyly.as:163` — the shooter's shove, at the muzzle along −gun, before the gate.
	apply_kickback(index, false, recoil_coeff())
	# `Gyly.as:165,176-179` — the dummy shot: the owner's own gate, the wire's word on a copy.
	_last_shot_dummy = _replay_dummy if not is_local else not is_turret_above_ground(index)
	if _last_shot_dummy:
		shot_fired.emit(origin, direction, index)
		return

	# `Gyly.as:167-168` — the targeting: this tank's own sector loop, or, for another player's shot, the line along
	# the direction its owner reported (see [method replay_shot]).
	var line: PierceResult
	if _replaying_line:
		origin = _replay_origin
		direction = _replay_direction
		line = _replay_line(origin, direction)
	else:
		line = _trace(origin, direction)

	# The end point (TankiVerse presentation, RailgunModel.as:320-334): 200 m down the gun with no hit at all,
	# otherwise the last hit point, pushed out to 200 m from the muzzle when the line only went through tanks.
	var end_point: Vector3 = muzzle + direction * BEAM_DRAW_LENGTH_M
	if line != null and not line.points.is_empty():
		end_point = line.points[line.points.size() - 1]
		if not line.ended_on_map:
			var reach: Vector3 = end_point - muzzle
			if reach.length_squared() > MIN_REACH_SQUARED:
				end_point = muzzle + reach.normalized() * BEAM_DRAW_LENGTH_M
		# `Gyly.as:169-172` — every tank on the line; then the crater on the terminal point (presentation).
		direction = line.direction
		_apply_pierce(line, origin)
		if line.ended_on_map and _decal_texture != null:
			var parent: Node3D = _effect_parent()
			if parent != null:
				var last: int = line.points.size() - 1
				WeaponDecal.drop(parent, line.points[last], line.normals[last], DECAL_RADIUS_M,
					_decal_texture, true)

	shot_fired.emit(origin, direction, index)

	# The classic rail, with the TankiVerse source's own guard against an end point behind the muzzle.
	_play_shot_effects(index, muzzle, _drawn_end_point(muzzle, end_point, direction),
		line != null and line.ended_on_map)


## What every tank on the line gets, front to back — RSC `Gyly.gos` (`O/zoniseg/Gyly.as:182-196`): target `i`
## (0-based) is pushed at its own hit point along the SHOT direction (`Gezoriz.shotDirection`, the winning
## direction) with `impactForce × k^i`, `k` = the row's `weakeningCoeff` ([method pierce_coeff]). The damage this
## client reports for it is the server's default formula (O-W3, spec §4.4): an independent roll per target
## (ASSUMPTION A-5, as `K/battles/weapons/RailgunWeaponHandler.kt:34-36` rolls per target) × `k^i`. The
## contact flash at each tank hit is the owner's presentation, drawn by [ZapShot.contact] in the beam's glow hue.
func _apply_pierce(line: PierceResult, origin: Vector3) -> void:
	var pierce_factor: float = 1.0
	for i: int in line.targets.size():
		var victim: PlayerTank = line.targets[i]
		var point: Vector3 = line.points[i]
		var parent: Node3D = _effect_parent()
		if parent != null:
			ZapShot.contact(parent, point, _beam_glow_tint(), _zap_style())
		apply_impulse_coeff(victim, point, line.direction, stats.impact_coeff * pierce_factor)
		damage_dealt.emit(victim, stats.roll_damage() * pierce_factor, point)
		target_hit.emit(point, line.normals[i], victim, origin.distance_to(point))
		pierce_factor *= pierce_coeff()
	if line.ended_on_map:
		var last: int = line.points.size() - 1
		target_hit.emit(line.points[last], line.normals[last], null, origin.distance_to(line.points[last]))


## `RailgunModel.as:365-373`: when the end point sits behind the muzzle — `vCosAngle` against the gun
## direction negative — the beam is drawn to the point mirrored through the muzzle instead. With the
## end on the gun axis it never triggers; it is here because the source has it.
func _drawn_end_point(muzzle: Vector3, end_point: Vector3, direction: Vector3) -> Vector3:
	var reach: Vector3 = end_point - muzzle
	if reach.length_squared() <= MIN_REACH_SQUARED:
		return muzzle + direction * BEAM_DRAW_LENGTH_M
	if reach.normalized().dot(direction) < 0.0:
		return muzzle * 2.0 - end_point
	return end_point


# --- The targeting (docs/RSC_PORT_SPEC.md §3.1.4-3.1.5, §3.4) --------------------------------------


## This turret's RSC sector targeting from [param origin] along [param direction] (the barrel origin and the gun
## axis of a shot; the tools pass their own): the railgun's `Mybuwine(self, id, weakeningCoeff)` — sectors, the
## 16-way split, the best-first loop with the penetrating caster `Wega` and the `Rarimequ` priority, line factor
## `weakeningCoeff` (`O/zoniseg/Nel.as:210`; `TG/Mybuwine.as:12-17`; [method WeaponTargetSystem.Targeting.for_stats]).
## Shaft's quick shot runs the same call with its own row (`Tirufyne`, single hit). The RSC line, untouched: rays keep the
## gun's azimuth (`O/reniril/Wit.as:63-87`; `TG/Fetajid.as:37-66`), so a tank whose bounding sphere the sector search
## admits but whose weapon volume lies beside the gun's vertical plane is not hit — no horizontal assist (owner decision
## r4, O-R4). Null only when the tank has no physics space to ask.
func _trace(origin: Vector3, direction: Vector3) -> PierceResult:
	if _tank == null or not _tank.is_inside_tree():
		return null
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	var frame: WeaponTargetSystem.GunFrame = _frame_at(origin, direction)
	var targeting: WeaponTargetSystem.Targeting = WeaponTargetSystem.Targeting.for_stats(stats, aim_team())
	if targeting == null or frame == null:
		return _replay_line(origin, direction)
	var result: WeaponTargetSystem.Result = targeting.target(space, frame)
	rays_cast_last_call = WeaponTargetSystem.rays_cast_last_call
	directions_scored_last_call = WeaponTargetSystem.directions_last_call + 1
	return _line_from(result)


## One line along [param direction] from [param origin], no direction search: what a replayed shot walks (the
## direction its owner's targeting chose came on the wire) — RSC's remote railgun draws and pushes along the
## owner's line (`O/zoniseg/Fupufigu.as:82-145`). The penetrating caster (`Wega`, `O/kajiz/Wega.as:41-56`) for the
## railgun, the single-hit one (`Dapynoc`, `O/kajiz/Dapynoc.as:33-43`) for shaft's quick shot; the marginal rule
## as everywhere ([method WeaponTargetSystem.is_marginal]). Leaves [member directions_scored_last_call] alone.
func _replay_line(origin: Vector3, direction: Vector3) -> PierceResult:
	var result: WeaponTargetSystem.Result = WeaponTargetSystem.Result.new()
	result.direction = direction.normalized()
	if _tank == null or not _tank.is_inside_tree():
		return _line_from(result)
	var frame: WeaponTargetSystem.GunFrame = _frame_at(origin, direction)
	if frame == null:
		return _line_from(result)
	var caster: WeaponTargetSystem.Caster = WeaponTargetSystem.Caster.new(minf(stats.max_range_m, RAY_LENGTH_CAP_M),
		_pierces(), false)
	result.take(direction.normalized(), caster.cast(_tank.get_world_3d().direct_space_state, frame,
		direction.normalized()), 0.0)
	return _line_from(result)


## Whether this weapon's line goes through tanks — the railgun's `Wega`; shaft overrides it with false (`Dapynoc`).
func _pierces() -> bool:
	return true


## The RSC gun frame of barrel 0 ([method Weapon.gun_frame]) with its ray origin and direction replaced by
## [param origin] / [param direction]. Null before setup.
func _frame_at(origin: Vector3, direction: Vector3) -> WeaponTargetSystem.GunFrame:
	var frame: WeaponTargetSystem.GunFrame = gun_frame(_barrel_index())
	if frame == null:
		return null
	frame.barrel_origin = origin
	if direction.length_squared() > 0.0:
		frame.direction = direction.normalized()
	return frame


## A targeting result as a [PierceResult] — `Gezoriz.dyri` (`O/zoniseg/Gezoriz.as:28-46`): the winning direction,
## every tank hit in order with its point and normal, then the static hit when the line ended on the map.
static func _line_from(result: WeaponTargetSystem.Result) -> PierceResult:
	var line: PierceResult = PierceResult.new()
	if result == null:
		return line
	line.direction = result.direction
	line.effectivity = result.score
	for hit: WeaponTargetSystem.Hit in result.hits:
		if hit.victim == null:
			continue
		line.targets.append(hit.victim)
		line.points.append(hit.point)
		line.normals.append(hit.normal)
	if result.static_hit != null:
		line.points.append(result.static_hit.point)
		line.normals.append(result.static_hit.normal)
		line.ended_on_map = true
	return line


# --- The shot's presentation (RailgunSFXModel.as:94-146) ------------------------------------------


## The zap and the beam's two lights. No sound: the sample started at the charge, and there is no impact sound to play
## (D-14). The zap is [ZapShot], which replaced the original's rail (`BeamEffect`, two scrolling strips) on the owner's
## request of 2026-10-04; [param at_surface] is whether the line ended on the map, where it also draws an impact flash.
func _play_shot_effects(_index: int, from_point: Vector3, to_point: Vector3, at_surface: bool = false) -> void:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	# The 3D HD rail (owner 2026-10-24: "bring back 3d hd version modern effect"), in the hues of the shot effect worn.
	ZapShot.play(parent, from_point, to_point, _beam_glow_tint(), _beam_core_tint(), at_surface, _zap_style())
	# `createShotLightEffect(startPosition, …)` (RailgunSFXModel.as:100, :138-146): the EXPLOSION
	# curve — 300 ms, 0.7 → 0 — at the start point, fixed, which makes it the shot's muzzle flash.
	var flash: Dictionary = WeaponLights.animation(_light_id("explosion"))
	if not flash.is_empty():
		WeaponLight.play(parent, flash, from_point, null, Vector3.ZERO)
	_play_beam_light(parent, from_point, to_point)


## `createRailLightEffect` (RailgunSFXModel.as:101, :126-137): a `TubeLightEffect` from the muzzle
## to the end point playing the `_shot` curve — 1800 ms, 0.5 → 0, radius 5.00 m collapsing to 0.02 m
## (sfx_data.json:606). Godot has no tube light. This is a chain of [WeaponLight]s along the beam,
## one every `attenuationEnd` of the curve's first keyframe — the radius the capsule starts with, so
## neighbours overlap to the midpoint and the wall beside the beam is lit without beads — each
## playing the same curve, and the chain is no longer than `camera.far / 1.5`
## (TubeLightEffect.as:17, :75-77). The spacing is derived from the data, not chosen; that a chain
## of omnis stands in for the capsule is the recon's own suggestion (00_PORT_SPEC §6.4 item 11).
##
## Two bounds on top, both performance and neither the source's: the chain is not made at all below Lighting Medium
## — [method GraphicsSettings.register_effect_light] keeps every effect light dark there, so it would only cost — and it is never
## more than [constant TUBE_LIGHT_MAX_COUNT] lights, the spacing stretched to keep it as long as the beam.
func _play_beam_light(parent: Node3D, from_point: Vector3, to_point: Vector3) -> void:
	var tube: Dictionary = WeaponLights.animation(_light_id("shot"))
	if tube.is_empty():
		return
	if GraphicsSettings.lighting_level() < SettingsStore.QUALITY_MEDIUM:
		return
	var span: Vector3 = to_point - from_point
	var length_m: float = span.length()
	if length_m <= 0.0:
		return
	var camera: Camera3D = null
	var field: WeaponField = parent as WeaponField
	if field != null:
		camera = field.active_camera()
	if camera == null and is_inside_tree():
		camera = get_viewport().get_camera_3d()
	if camera != null:
		length_m = minf(length_m, camera.far / TUBE_LIGHT_CAMERA_DISTANCE_COEF)
	var spacing_m: float = float(tube.get(WeaponLight.KEY_ATTENUATION_END_FROM, 0.0))
	var count: int = 1
	if spacing_m > 0.0:
		spacing_m = maxf(spacing_m, length_m / float(TUBE_LIGHT_MAX_COUNT - 1))
		count = mini(int(floorf(length_m / spacing_m)) + 1, TUBE_LIGHT_MAX_COUNT)
	var along: Vector3 = span / span.length()
	for i: int in count:
		WeaponLight.play(parent, tube, from_point + along * (spacing_m * float(i)), null, Vector3.ZERO)


# --- The seams shaft extends -----------------------------------------------------------------------


## Which barrel fires. Railgun has one (`muzzles[0]`, RailgunModel.as:237, :275).
func _barrel_index() -> int:
	return 0


## Milliseconds from the press to the shot: the row's `chargingTimeMsec` through [method WeaponStats.charge_ms] —
## 1160 / 1127 / 1093 / 1060 on M0–M3 (`SD:371 / 417 / 284 / 310`; `O/zoniseg/Gobu.as:15-30`). 0 for a row without
## it, and the weapon then fires on the press.
func _charge_ms() -> int:
	return stats.charge_ms() if stats != null else 0


## Where the line is traced from: the barrel origin — RSC `AllGlobalGunParams.hiwanu`, the muzzle marker with its
## forward component dropped (`WP/WeaponUtils.as:19-32`), which the casters start from (`O/kajiz/Vopefow.as:45-48`).
## Shaft's aimed shot aims from its camera instead.
func _aim_origin(index: int) -> Vector3:
	return barrel_origin(index)


## Where the beam is DRAWN from: the muzzle's world point, `_globalMuzzlePosition`
## (RailgunModel.as:368, :372) — not the barrel origin the line was traced from.
func _beam_origin(index: int) -> Vector3:
	return muzzle_transform(index).origin


## The pierce factor `k` of this row — `weakeningCoeff` (`SD:372 / 418 / 285 / 311`): target `i` of a line takes
## `impactForce × k^i` (`O/zoniseg/Gyly.as:186-195`) and its line score is weighted by `k^i` (`TG/Mybuwine.as:14-17`,
## `TG/priority/Fylem.as:41-62`). 0 for a row without it — only the first target then counts. Shaft overrides it:
## its shots hit one tank (`TG/Tirufyne.as:12-16`; `WP/shaft/Hora.as:500-542`).
func pierce_coeff() -> float:
	return float(stats.extras.get(KEY_WEAKENING_COEFF, 0.0)) if stats != null else 0.0


## The coefficient points of this weapon's recoil — `WeaponForces.razo()`: the row's `kickback` for the railgun
## (`O/zoniseg/Nel.as:211`); shaft recoils with its `impactForce` instead (`WP/shaft/Fofewago.as:185`). The tools read
## it to know what the shooter is shoved with.
func recoil_coeff() -> float:
	return stats.kickback_coeff


## Subclass hook: a charge has just started at [param _now_ms]. Nothing here by default; shaft's
## scoped mode is the caller that needs it.
func _on_charge_started(_now_ms: int) -> void:
	pass


## Subclass hook: the charge has run out and the shot is about to resolve. Nothing here by default.
func _on_charge_finished(_now_ms: int) -> void:
	pass


## `turret/<asset id>/m<N>/<file>` under the weapons data folder.
func _asset_path(file_name: String) -> String:
	return ShotEffects.legacy_path(stats.turret_id, shot_effect_id, file_name, "turret/%s/m%d/%s" % [stats.asset_id, stats.art_modification, file_name])


## The sound for [param _event] — and the railgun has one sample for every event it could name: the
## charge and the bang are one file, `railgun_shot` → `turret/railgun/railgun.mp3`
## (manifests/resourceSound.json:221-222), which `RailgunSFXModel.as:86` loads by its literal id, skin
## or not, and which sits one level above the modification folders because every modification shares
## it. The event is the seam shaft needs, whose shot, aim and zoom are three files.
func _sound_path(_event: String = "shot") -> String:
	return "turret/%s/%s.mp3" % [stats.asset_id, stats.asset_id]


## The crater PNG, relative to the decal folder — `[Embed(source="RailgunModel_DECAL.png")]`
## (railgun/RailgunModel_DECAL.as:6).
func _decal_path() -> String:
	return "railgun/RailgunModel_DECAL.png"


## The `sfx_data.json` key for one of this turret's light animations: `<turret>_m<N>_<event>`,
## exactly as `LightDataManager` keys them (LightDataManager.as:39-50). The railgun's three are
## `_muzzle` (the charge), `_shot` (the beam) and `_explosion` (the flash at the shot).
func _light_id(event: String) -> String:
	return ShotEffects.event_light(stats.turret_id, shot_effect_id, event, "%s_m%d_%s" % [stats.asset_id, stats.art_modification, event])


## True when the turret drawn on this tank is the XT skin. Read when an effect starts, so it is the skin that is drawn
## then — also on another player's tank, whose skin [RemoteTank] was built with.
func _wears_xt_skin() -> bool:
	return _tank != null and _tank.get_turret_skin().ends_with(XT_SKIN_SUFFIX)


## The glow hue of this tank's beam, its zaps' flashes and the contact flashes: a coloured shot effect's own
## ([method ShotEffects.trail_tints]), else white on the XT skin, else this modification's ([constant BEAM_GLOW_TINTS]).
func _beam_glow_tint() -> Color:
	var effect: Array[Color] = ShotEffects.trail_tints(stats.turret_id, shot_effect_id)
	if not effect.is_empty():
		return effect[0]
	if _wears_xt_skin():
		return BEAM_TINT_XT
	return BEAM_GLOW_TINTS[clampi(stats.modification, 0, BEAM_GLOW_TINTS.size() - 1)]


## The character of this railgun's rail: its shot effect's ([constant ZapShot.STYLES]; owner 2026-10-24), the standard
## rail for the standard effect and for any other turret drawing a [ZapShot] (shaft's quick shot).
func _zap_style() -> ZapShot.Style:
	if stats == null or stats.turret_id != "railgun":
		return ZapShot.style_for("standard")
	return ZapShot.style_for(str(ShotEffects.profile(stats.turret_id, shot_effect_id).get("id", "standard")))


## The hue of the beam's core, chosen as [method _beam_glow_tint] chooses ([constant BEAM_CORE_TINTS]).
func _beam_core_tint() -> Color:
	var effect: Array[Color] = ShotEffects.trail_tints(stats.turret_id, shot_effect_id)
	if not effect.is_empty():
		return effect[1]
	if _wears_xt_skin():
		return BEAM_TINT_XT
	return BEAM_CORE_TINTS[clampi(stats.modification, 0, BEAM_CORE_TINTS.size() - 1)]


## Where a world-space effect goes: the battle's [WeaponField], or — in a dev tool that built a tank
## with no field in the tree — the tank's own parent, which is the nearest node that does not turn
## with the turret. The same rule [HitscanWeapon] applies.
func _effect_parent() -> Node3D:
	if _field != null and is_instance_valid(_field):
		return _field
	_field = WeaponField.for_node(self)
	if _field != null:
		return _field
	if _tank != null and _tank.get_parent() is Node3D:
		return _tank.get_parent() as Node3D
	return _tank
