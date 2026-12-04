class_name ClassicTankCheckBox
extends Button
## The reference create form's check box: `controls.TankCheckBox` (TankiVerse-main/client-main/lib/TankGUI4.swc,
## decompiled with FFDec; docs/BATTLE_SPEC.md §8.8). A 27 × 27 box whose frame follows the mouse — 1 up, 2 over,
## 3 down, 4 disabled — with the text at (29, 7) (`_label.x = 29; _label.y = 7`). The box shows its PICTOGRAM
## (`assets.icons.CheckIcons`, frame = [member check_type]) only while it is checked (`changeState():
## typeChek.visible = _checked`), nudged 1 px down while the button is held (`typeChek.y = 1` on MOUSE_DOWN).
##
## A toggle Button, so `toggled` / `button_pressed` / `set_pressed_no_signal` behave like any Godot check box and the
## form reads it the same way. Its text is a translation key, drawn with tr() so a locale change is picked up on the
## next redraw.

## TankCheckBox's type constants, which are also the CheckIcons frames (TankCheckBox.as / CheckIcons.as).
const TYPE_FRIENDLY_FIRE: int = 1
const TYPE_INVITE_ONLY: int = 2
const TYPE_AUTO_BALANCE: int = 3
const TYPE_CHECK_SIGN: int = 4
const TYPE_CAPTURE_THE_FLAG: int = 5
const TYPE_PAY: int = 6
const TYPE_INVENTORY: int = 7

const BOX_ART: Dictionary[String, String] = {
	"up": "res://assets/tankiverse/lobby/create_battle/tank_checkbox_up.png",
	"over": "res://assets/tankiverse/lobby/create_battle/tank_checkbox_over.png",
	"down": "res://assets/tankiverse/lobby/create_battle/tank_checkbox_down.png",
	"disabled": "res://assets/tankiverse/lobby/create_battle/tank_checkbox_disabled.png",
}
## The box is 27 px square; the text starts 29 px in, 7 px down (its baseline is where a 12 px font puts it).
const BOX_SIZE: float = 27.0
const LABEL_X: float = 29.0
const LABEL_BASELINE: float = 19.0
const FONT_SIZE: int = 12

## Which pictogram the checked box shows — a CheckIcons frame, 1..7. TankCheckBox's constructor sets CHECK_SIGN, which
## is what the reference's Equipment change box keeps (it never sets a type).
@export_range(1, 7) var check_type: int = TYPE_CHECK_SIGN:
	set(value):
		check_type = clampi(value, 1, 7)
		queue_redraw()

## The caption's colour (white in the reference). A row that has no gameplay yet is greyed with it (the create form's
## BattleSettingsPanel); a disabled box still halves whatever this is.
var ink: Color = Color.WHITE:
	set(value):
		ink = value
		queue_redraw()

var _box_textures: Dictionary[String, Texture2D] = {}
## True while the mouse button is held on the box (TankCheckBox's MOUSE_DOWN frame 3, until MOUSE_UP / MOUSE_OUT).
var _held: bool = false


func _ready() -> void:
	toggle_mode = true
	focus_mode = Control.FOCUS_NONE
	var empty: StyleBoxEmpty = StyleBoxEmpty.new()
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		add_theme_stylebox_override(state, empty)
	# The Button's own text is hidden: _draw() paints it at the reference's offset.
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"font_disabled_color", "font_focus_color"]:
		add_theme_color_override(state, Color.TRANSPARENT)
	for key: String in BOX_ART:
		var path: String = BOX_ART[key]
		if ResourceLoader.exists(path):
			_box_textures[key] = load(path) as Texture2D
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(_on_mouse_exited)
	button_down.connect(_on_button_down)
	button_up.connect(_on_button_up)
	toggled.connect(_on_toggled)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		queue_redraw()


## The width the box and its text need, for the form's layout.
func natural_width() -> float:
	var font: Font = get_theme_font("font")
	if font == null:
		return BOX_SIZE
	return LABEL_X + font.get_string_size(tr(text), HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x


func _on_toggled(_checked: bool) -> void:
	queue_redraw()


func _on_button_down() -> void:
	_held = true
	queue_redraw()


func _on_button_up() -> void:
	_held = false
	queue_redraw()


func _on_mouse_exited() -> void:
	_held = false
	queue_redraw()


func _draw() -> void:
	var state: String = "up"
	if disabled:
		state = "disabled"
	elif _held:
		state = "down"
	elif is_hovered():
		state = "over"
	var box: Texture2D = _box_textures.get(state)
	if box != null:
		draw_texture(box, Vector2(0.0, floorf((size.y - BOX_SIZE) * 0.5)))
	if button_pressed:
		var mark: Texture2D = ClassicSkin.texture("assets.icons.CheckIcons@%d" % check_type)
		if mark != null:
			var nudge: float = 1.0 if state == "down" else 0.0
			draw_texture(mark, Vector2(0.0, floorf((size.y - BOX_SIZE) * 0.5) + nudge))
	var font: Font = get_theme_font("font")
	if font != null:
		var caption_ink: Color = ink
		if disabled:
			caption_ink.a *= 0.5
		var baseline: float = floorf((size.y - BOX_SIZE) * 0.5) + LABEL_BASELINE
		draw_string(font, Vector2(LABEL_X, baseline), tr(text), HORIZONTAL_ALIGNMENT_LEFT, maxf(0.0, size.x - LABEL_X),
				FONT_SIZE, caption_ink)
