shader_type canvas_item;
render_mode blend_add;
// The additive twin of container_color_transform.gdshader: Flash BlendMode.ADD bitmaps under a ColorTransform — the
// reveal's dust motes (Dust.as:33, GiftOpenedView.as:459) and star bitmaps (Stars.as:39, :89-99). Each transformed
// channel is clamped to 0..1 before it is added, like Flash.
uniform vec3 multiplier = vec3(1.0, 1.0, 1.0);

void fragment() {
	COLOR.rgb = min(COLOR.rgb * multiplier, vec3(1.0));
}
