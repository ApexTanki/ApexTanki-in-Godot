class_name ContainerDust
extends Node2D
## The falling motes of the container reward reveal — a port of TankiVerse's
## client-main/src/alternativa/tanks/model/gift/opened/Dust.as (owner request of 2026-09-24: TankiVerse parity,
## docs/GARAGE_SPEC.md §10).
##
## Construction (Dust.as:16-38): [param count] motes, mote i at x = i * width / count and a random
## y in [0, width) (the reference uses the width here, not the height), scale 0.2 + random [0, 1),
## additive blending. step() is one Flash frame (Dust.as:39-71): every mote falls 2 px, wraps to 0
## past [param bottom], and fades in over the first third of the fall, stays opaque in the middle
## third and fades out over the last third. ContainerReveal calls step() once per 1/60 s (the
## reference's frame rate, client-main Game.as:232 / client_user.as3proj), so the fall is 120 px/s
## whatever the display's rate.
##
## The rarity tint (Dust's transform.colorTransform, GiftOpenedView.as:459) is the node's material;
## its alpha is ContainerReveal's to set.

## Reference numbers of GiftOpenedView.as:122: 16 motes, width WINDOW_WIDTH - 100, bottom WINDOW_HEIGHT - 40.
const FALL_PER_FRAME: float = 2.0

var _motes: Array[Sprite2D] = []
var _bottom: float = 0.0


## Builds the motes once. [param rng] makes the scatter reproducible for tools; the reference uses Math.random.
func build(mote: Texture2D, count: int, width: float, bottom: float, rng: RandomNumberGenerator, material_for_motes: Material) -> void:
	for existing: Sprite2D in _motes:
		if is_instance_valid(existing):
			existing.queue_free()
	_motes.clear()
	_bottom = bottom
	if count <= 0:
		return
	var spacing: float = width / float(count)
	for index: int in range(count):
		var sprite: Sprite2D = Sprite2D.new()
		sprite.texture = mote
		sprite.centered = false
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		sprite.material = material_for_motes
		sprite.position = Vector2(index * spacing, rng.randf() * width)
		var mote_scale: float = 0.2 + rng.randf()
		sprite.scale = Vector2(mote_scale, mote_scale)
		add_child(sprite)
		_motes.append(sprite)
		_apply_alpha(sprite)


## One Flash frame of Dust.update().
func step() -> void:
	for sprite: Sprite2D in _motes:
		sprite.position.y += FALL_PER_FRAME
		if sprite.position.y > _bottom:
			sprite.position.y = 0.0
		_apply_alpha(sprite)


## Mote count (tools).
func mote_count() -> int:
	return _motes.size()


## A mote's current position and alpha (tools).
func mote_state(index: int) -> Dictionary:
	if index < 0 or index >= _motes.size():
		return {}
	var sprite: Sprite2D = _motes[index]
	return {"position": sprite.position, "alpha": sprite.modulate.a, "scale": sprite.scale.x}


func _apply_alpha(sprite: Sprite2D) -> void:
	var third: float = _bottom / 3.0
	var two_thirds: float = third + third
	var y: float = sprite.position.y
	var alpha: float = 1.0
	if third <= 0.0:
		alpha = 1.0
	elif y < third:
		alpha = y / third
	elif y < two_thirds:
		alpha = 1.0
	else:
		alpha = 1.0 - (y - two_thirds) / third
	sprite.modulate.a = clampf(alpha, 0.0, 1.0)
