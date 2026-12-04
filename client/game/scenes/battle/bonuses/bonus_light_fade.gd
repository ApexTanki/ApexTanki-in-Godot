class_name BonusLightFade
extends Node3D
## The coloured glow a bonus leaves behind when it goes (docs/DROP_ZONES_SPEC.md §3).
##
## The original never switches the light off: `BattleBonus.removeLight()` copies it into a graphic
## effect (`rofa.Vyfeqyfy`) that stays in the scene for [constant DURATION] with its intensity
## falling as `(1 - t/T)^curve`. That is why a medkit taken at night leaves a green patch on the
## ground for a moment instead of the ground going dark on the frame the crate disappears.
##
## Both numbers are the original's: `FADEOUT_TIME` and `FADEOUT_CURVE` on `BattleBonus`.
##
## [b]This node makes no light.[/b] It used to copy the crate's OmniLight3D into a NEW one at the crate's full energy, which
## lit a crate's surroundings for the first time exactly at the touch whenever the crate had been left dark by the light
## budget (tools/bonus_light_check.gd, 2026-11-06). Now the crate's [BonusGlowQuad] — the fake glow every crate has — is
## handed to this node, which takes it down the curve from the strength it shows, and the crate's slot in the
## [BonusLightPool], if it held one, is handed to the pool's own fade of the same curve ([method BonusLightPool.hand_to_fade]):
## the light keeps the energy it showed and goes down from there. A crate with no real light shows only the quad's fade.

## Seconds the glow takes to go out — `FADEOUT_TIME` (1777 ms).
const DURATION: float = 1.777
## The exponent the fall is raised to — `FADEOUT_CURVE` (1 / 0.777). Above one, so the glow holds
## most of its strength for the first half and then drops away.
const CURVE: float = 1.0 / 0.777

var _glow: BonusGlowQuad = null
var _strength: float = 1.0
var _elapsed: float = 0.0


## The fraction of its starting glow a fade has left [param elapsed] seconds in: `(1 - t/T)^curve`, 1 at the start, 0 at
## [constant DURATION]. The pool's slot fade uses the same function, so the floor patch and the light go out together.
static func curve_value(elapsed: float) -> float:
	return pow(clampf(1.0 - elapsed / DURATION, 0.0, 1.0), CURVE)


## Takes [param glow] — the fake glow of the crate that has just been taken — under [param parent] and fades it out where it
## lies. [param glow] may be null (a crate that never had one).
static func start(parent: Node, glow: BonusGlowQuad) -> BonusLightFade:
	var fade: BonusLightFade = BonusLightFade.new()
	fade.name = "BonusGlowFade"
	fade.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	parent.add_child(fade)
	if glow != null and is_instance_valid(glow):
		fade._glow = glow
		fade._strength = maxf(glow.get_glow(), 0.0)
		# The quad is top_level: it keeps its own place whoever it hangs from.
		glow.reparent(fade, true)
	return fade


func _process(delta: float) -> void:
	_elapsed = minf(_elapsed + delta, DURATION)
	if _glow != null and is_instance_valid(_glow):
		_glow.set_glow(_strength * curve_value(_elapsed))
	if _elapsed >= DURATION:
		queue_free()
