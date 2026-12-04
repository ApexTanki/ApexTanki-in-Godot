// The supply slot's layer group (docs/BATTLE_HUD_SPEC.md §6.1; owner request of 2026-09-24: TankiVerse parity).
//
// The reference puts the slot's layers — background, border, the dark cooldown disc, the coloured effect disc, the icon,
// the slot-number label and the lock overlay — into one Sprite (client-to-original battle/gui/inventory/
// InventoryPanelSlot.as:66-67, :87-93): the layers blend normally with each other inside the group, and the flattened
// group is composited OVER the picture beneath it — blend_mix, P + frame · (1 − A). The reference gives that Sprite
// `BlendMode.ADD` only `if (GPUCapabilities.gpuEnabled)` (:68-71; client-main InventoryPanelSlot.as:78 sets it always,
// in a client that also draws its 3D through Stage3D), i.e. only when the 3D view is Stage3D, which Flash draws beneath
// its whole display list; in software mode, with the 3D view on the display list, the Sprite stays NORMAL. INFERENCE
// (Flash Player's architecture, not provable from the repository): a display-list blend mode only meets the display
// list's own backdrop — empty under the slot group, whose light pillar is not ported — and ADD over nothing is the
// flattened group itself, so the player saw the group laid normally over the world. The art needs it: the black 40 %
// plate, the black 50 % cooldown disc and the black 30 % lock overlay would vanish under an ADD onto the world (owner
// report of 2026-09-24: with blend_add here the slots looked washed out, "Linear Dodge").
//
// A CanvasGroup is that group: its children are drawn into the screen texture with premultiplied alpha, and this shader
// reads them back and un-premultiplies — Godot's own CanvasGroup shader, plus the splash. The splash
// (battle/gui/inventory/splash/SplashController.as:92-103) is a ColorTransform on the same Sprite: multipliers 1 − w on
// every channel including alpha, offsets colour · w. It is applied here, before the composite, to the group's whole rect
// (the Sprite's bounds: the 40 × 40 bitmaps, fit_margin 0 on the node). tools/hud_blend_check.gd pins the result by
// pixels against a CPU straight-alpha OVER of the art on black, white, grey and battle frames.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_nearest;
// SplashColor (0xRRGGBBAA) as a colour, and the splash weight w (0 = no splash).
uniform vec4 splash_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float splash_weight : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec4 group = textureLod(screen_texture, SCREEN_UV, 0.0);
	if (group.a > 0.0001) {
		group.rgb /= group.a;
	}
	float w = clamp(splash_weight, 0.0, 1.0);
	vec3 rgb = group.rgb * (1.0 - w) + splash_color.rgb * w;
	float a = group.a * (1.0 - w) + splash_color.a * w;
	// COLOR carries the node's own modulate (the gold slot's visibility, a tool's fade); blend_mix weighs rgb by a and
	// the frame beneath by 1 − a.
	COLOR = vec4(clamp(rgb, 0.0, 1.0), clamp(a, 0.0, 1.0)) * COLOR;
}
