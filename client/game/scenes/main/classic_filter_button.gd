extends TextureButton
## ViewBattleList's 30 px CategoryButtonSkin with its unscaled mode bitmap.

var _art: Texture2D
var _up: ClassicStyleBox
var _over: ClassicStyleBox
var _active: ClassicStyleBox


func _ready() -> void:
	_art = texture_normal
	texture_normal = null
	_up = ClassicSkin.strip("assets.button.button_def_")
	_over = ClassicSkin.strip("assets.button.button_def_", "OVER")
	_active = ClassicStyleBox.new()
	_active.horizontal_strip = true
	_active.left_texture = ClassicSkin.texture("controls.buttons.h30px.GreenMediumButtonSkin_leftDownClass")
	_active.center_texture = ClassicSkin.texture("controls.buttons.h30px.GreenMediumButtonSkin_middleDownClass")
	_active.right_texture = ClassicSkin.texture("controls.buttons.h30px.GreenMediumButtonSkin_rightDownClass")
	_active.edge_size.x = _active.left_texture.get_width()
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)
	toggled.connect(_on_toggled)
	queue_redraw()


func _on_toggled(_pressed: bool) -> void:
	queue_redraw()


func _draw() -> void:
	if _up == null:
		return
	var skin: StyleBox = _active if button_pressed else (_over if is_hovered() else _up)
	draw_style_box(skin, Rect2(Vector2.ZERO, Vector2(30, 30)))
	if _art != null:
		draw_texture(_art, ((Vector2(30, 30) - _art.get_size()) * 0.5).floor())
