class_name ContainerStars
extends Node2D
## The twinkling stars of the container reward reveal — a port of TankiVerse's
## client-main/src/alternativa/tanks/model/gift/opened/Stars.as (owner request of 2026-09-24: TankiVerse parity,
## docs/GARAGE_SPEC.md §10).
##
## Construction (Stars.as:17-58): each star is a sprite holding the star bitmap (additive, tinted with
## the rarity colour by colorize(), :89-99) and the highlight bitmap (normal blending, never tinted),
## both scaled by 0.4 + random [0, 1) and centred; the sprite sits at a random angle and a distance of
## r/3 + random * 2r/3 from the centre (star 0 exactly at the centre) with a random rotation in
## [0°, 180°).
##
## step() is one Flash frame of Stars.update() (:59-88): the sprite turns 2°, and its alpha / scale
## follow the angle — t = rot / 90 while rot < 90, else 1 - (rot - 90) / 90; alpha = t,
## scale = 0.2 + 0.8 t. Flash keeps DisplayObject.rotation in [-180°, 180°]: 180° + 2° reads back as
## -178°, so the reference's `if (rotation > 180) rotation = 0` never fires and t goes negative for the
## second half of every turn — the star is then fully transparent. That is what TankiVerse shows (each
## star visible for 90 frames, hidden for 90), so rotation is normalised the same way here.

const TURN_PER_FRAME_DEGREES: float = 2.0

var _stars: Array[Node2D] = []
var _star_sprites: Array[Sprite2D] = []
## Each star's rotation in Flash degrees ([-180, 180]).
var _rotations: Array[float] = []


## Builds the stars once. [param rng] makes the placement reproducible for tools (reference: Math.random).
func build(star: Texture2D, highlight: Texture2D, count: int, radius: float, rng: RandomNumberGenerator, star_material: Material) -> void:
	for existing: Node2D in _stars:
		if is_instance_valid(existing):
			existing.queue_free()
	_stars.clear()
	_star_sprites.clear()
	_rotations.clear()
	for index: int in range(count):
		var holder: Node2D = Node2D.new()
		var sprite_scale: float = 0.4 + rng.randf()
		var star_sprite: Sprite2D = _make_sprite(star, sprite_scale)
		star_sprite.material = star_material
		holder.add_child(star_sprite)
		holder.add_child(_make_sprite(highlight, sprite_scale))
		var angle: float = rng.randf() * PI * 2.0
		var distance: float = radius / 3.0 + rng.randf() * radius * 2.0 / 3.0
		holder.position = Vector2(cos(angle) * distance, sin(angle) * distance)
		if index == 0:
			holder.position = Vector2.ZERO
		add_child(holder)
		_stars.append(holder)
		_star_sprites.append(star_sprite)
		_rotations.append(rng.randf() * 180.0)
		_apply(index)


## One Flash frame of Stars.update().
func step() -> void:
	for index: int in range(_stars.size()):
		var rotation_degrees_flash: float = flash_rotation(_rotations[index] + TURN_PER_FRAME_DEGREES)
		# Stars.as:70-73 — dead in Flash (the value is already normalised), kept for the record.
		if rotation_degrees_flash > 180.0:
			rotation_degrees_flash = 0.0
		_rotations[index] = rotation_degrees_flash
		_apply(index)


## Star count (tools).
func star_count() -> int:
	return _stars.size()


## A star's rotation (Flash degrees), alpha and scale (tools).
func star_state(index: int) -> Dictionary:
	if index < 0 or index >= _stars.size():
		return {}
	return {"rotation": _rotations[index], "alpha": _stars[index].modulate.a, "scale": _stars[index].scale.x,
		"visible": _stars[index].visible, "position": _stars[index].position}


## Flash's DisplayObject.rotation normalisation: any angle folded into [-180, 180].
static func flash_rotation(degrees: float) -> float:
	var folded: float = fmod(degrees, 360.0)
	if folded > 180.0:
		folded -= 360.0
	elif folded < -180.0:
		folded += 360.0
	return folded


## t of Stars.update(): the share of the turn the star is lit.
static func twinkle(rotation_flash: float) -> float:
	if rotation_flash < 90.0:
		return rotation_flash / 90.0
	return 1.0 - (rotation_flash - 90.0) / 90.0


func _apply(index: int) -> void:
	var holder: Node2D = _stars[index]
	var t: float = twinkle(_rotations[index])
	holder.rotation_degrees = _rotations[index]
	# A negative alpha is transparent in Flash; the negative scale that comes with it is never seen.
	holder.visible = t > 0.0
	holder.modulate.a = clampf(t, 0.0, 1.0)
	var holder_scale: float = 0.2 + 0.8 * t
	holder.scale = Vector2(holder_scale, holder_scale)


static func _make_sprite(texture: Texture2D, sprite_scale: float) -> Sprite2D:
	var sprite: Sprite2D = Sprite2D.new()
	sprite.texture = texture
	sprite.centered = true
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	sprite.scale = Vector2(sprite_scale, sprite_scale)
	return sprite
