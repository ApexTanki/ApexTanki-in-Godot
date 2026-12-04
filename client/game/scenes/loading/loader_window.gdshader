shader_type canvas_item;
// The loader window picture the original builds with TransparentJPG.createImageFromRGBAndAlpha(WindowRGB, WindowAlpha):
// the RGB picture, and the mask's RED channel copied into the alpha (`copyChannel(alpha, …, RED, ALPHA)`).

uniform sampler2D alpha_mask : filter_nearest;

void fragment() {
	COLOR = vec4(texture(TEXTURE, UV).rgb, texture(alpha_mask, UV).r);
}
