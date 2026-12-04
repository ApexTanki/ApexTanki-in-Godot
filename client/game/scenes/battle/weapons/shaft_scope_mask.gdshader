shader_type canvas_item;

// The black surround of Shaft's sniper scope: a full-screen rect that is opaque black everywhere
// outside a circle centred on the screen and clear inside it. shaft_weapon.gd puts the circle's
// radius at the reticle ring's outer edge (half of the 484 px Indicator_aim_m<N>.png) so the ring
// draws over the seam, and fades `opacity` with the zoom so the black comes in and goes out with it.
//
// The maths is in pixels of the rect (`rect_px`, written by the weapon on every resize) and not in
// UV, so the circle stays a circle at any window shape and keeps the same size as the reticle.

uniform vec2 rect_px = vec2(1920.0, 1080.0);
uniform float radius_px = 242.0;
uniform float feather_px = 2.0;
uniform float opacity : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	float distance_px = length((UV - vec2(0.5)) * rect_px);
	float outside = smoothstep(radius_px - feather_px, radius_px, distance_px);
	COLOR = vec4(0.0, 0.0, 0.0, outside * opacity);
}
