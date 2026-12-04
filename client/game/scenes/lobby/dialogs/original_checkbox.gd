extends Button
## SWF CheckBoxBase: unscaled 27px art, text begins at (29,7).

func _ready() -> void:
	toggle_mode = true
	var empty: StyleBoxEmpty = StyleBoxEmpty.new()
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		add_theme_stylebox_override(state, empty)
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_disabled_color", "font_focus_color"]:
		add_theme_color_override(state, Color.TRANSPARENT)
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)
	toggled.connect(_on_toggled)


func _on_toggled(_checked: bool) -> void:
	queue_redraw()


func _draw() -> void:
	var suffix: String = "checkboxUpClass"
	if is_hovered() and not disabled:
		suffix = "checkboxDownClass" if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) else "checkboxOverClass"
	var base: Texture2D = ClassicSkin.texture("controls.checkbox.CheckBoxBase_" + suffix)
	var tint: Color = Color(1, 1, 1, 0.5 if disabled else 1.0)
	if base != null:
		draw_texture(base, Vector2.ZERO, tint)
	if button_pressed:
		var mark: Texture2D = ClassicSkin.texture("controls.checkbox.CheckBoxBase_defaultCheckedClass")
		if mark != null:
			draw_texture(mark, Vector2.ZERO, tint)
	var font: Font = get_theme_font("font")
	draw_string(font, Vector2(29, 19), tr(text), HORIZONTAL_ALIGNMENT_LEFT, maxf(0, size.x - 29), 12, tint)
