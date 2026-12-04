// Flash's GlowFilter (outer glow, knockout off, inner off, quality 1) for a CanvasGroup — the filter the reference
// puts on its battle HUD text:
//   BattlefieldMessages: GlowFilter(0x000000, alpha 1.0, blurX 6, blurY 6) with Flash's default strength 2
//     (client-main alternativa/tanks/models/battlefield/BattlefieldMessages.as:29);
//   every battle-log line: GlowFilter(0x000000, alpha 0.8, blurX 4, blurY 4, strength 3)
//     (client-main alternativa/tanks/models/battlefield/common/MessageLine.as:18).
// Quality 1 is ONE box-blur pass, blurX x blurY pixels wide, of the source's alpha. The glow's alpha is that blurred
// alpha times the strength, clamped to 1, times the colour's alpha, and the source is drawn over it. Flash's own
// rasteriser differs in detail (docs/ORIGINAL_UI_REBUILD.md "Scope and limits"); the kernel and the maths are Flash's.
//
// The CanvasGroup has already drawn its children into the screen texture with premultiplied alpha, so the source is
// read from there (Godot's CanvasGroup shader contract) and un-premultiplied at the end. The group's own modulate
// (COLOR) multiplies the result, which is how a whole battle-log line fades with its glow, as a Flash DisplayObject's
// alpha applies after its filters.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_nearest;
// GlowFilter.color + GlowFilter.alpha.
uniform vec4 glow_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
// GlowFilter.blurX / blurY, in screen pixels.
uniform vec2 blur = vec2(6.0, 6.0);
// GlowFilter.strength (Flash's default is 2).
uniform float strength = 2.0;

void fragment() {
	vec4 source = textureLod(screen_texture, SCREEN_UV, 0.0);
	// A box of width `blur` centred on the pixel: whole taps inside, a fractional weight on the two edge taps, so an
	// even width such as 6 is exactly 6 pixels wide (0.5 + 5 x 1 + 0.5).
	vec2 half_extent = max(blur, vec2(1.0)) * 0.5;
	int reach_x = int(ceil(half_extent.x));
	int reach_y = int(ceil(half_extent.y));
	float total = 0.0;
	float weights = 0.0;
	for (int y = -reach_y; y <= reach_y; y++) {
		float weight_y = clamp(half_extent.y + 0.5 - abs(float(y)), 0.0, 1.0);
		for (int x = -reach_x; x <= reach_x; x++) {
			float weight = clamp(half_extent.x + 0.5 - abs(float(x)), 0.0, 1.0) * weight_y;
			total += weight * textureLod(screen_texture, SCREEN_UV + vec2(float(x), float(y)) * SCREEN_PIXEL_SIZE, 0.0).a;
			weights += weight;
		}
	}
	float glow = clamp(total / max(weights, 0.0001) * strength, 0.0, 1.0) * glow_color.a;
	float alpha = source.a + glow * (1.0 - source.a);
	vec3 premultiplied = source.rgb + glow_color.rgb * glow * (1.0 - source.a);
	COLOR *= vec4(alpha > 0.0001 ? premultiplied / alpha : vec3(0.0), alpha);
}
