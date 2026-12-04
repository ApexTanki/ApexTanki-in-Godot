shader_type canvas_item;
// Flash ColorTransform (red/green/blue multipliers, no offsets) as TankiVerse's GiftOpenedView.colorize applies it to the
// rarity glows (GiftOpenedView.as:451-461, docs/GARAGE_SPEC.md §10). Flash clamps each transformed channel to 0..1
// before blending, so a multiplier above 1 saturates instead of over-brightening; this shader does the same. The
// node's modulate still carries the alpha.
uniform vec3 multiplier = vec3(1.0, 1.0, 1.0);

void fragment() {
	COLOR.rgb = min(COLOR.rgb * multiplier, vec3(1.0));
}
