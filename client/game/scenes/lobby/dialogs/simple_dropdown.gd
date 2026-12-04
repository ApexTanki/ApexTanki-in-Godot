class_name SimpleDropdown
extends OptionButton
## The "simpler" drop-down the Settings dialog's GRAPHICS page had (the owner's request of 2026-09-23: no checkboxes,
## "a drop-down list, but simpler"), made a component of its own so every other screen that needs a drop-down uses the
## very same control (the owner's request of 2026-09-24 for the create-battle form: "their appearance and interaction
## must match the existing dropdown component in the game's graphics settings … prefer reusing the existing
## component"). NOTHING INSTANTIATES IT SINCE 2026-10-13: the settings screen became rows that day (docs/UI_SPEC.md
## "SettingsDialog") and the create form's Format combo has been the form's own since 2026-10-10; tools/lobby_check.gd
## names the class to prove the form holds none. The look moved here unchanged from the old page's
## SettingsDialog._style_simple_dropdown() (docs/UI_SPEC.md
## "The simple drop-down"): a flat dark box with a thin border — brighter under the mouse and while its list is open —
## holding the value and the theme's arrow, and a plain list whose hovered row is a muted green (the lobby's own green,
## darkened, rather than the theme's bright one) and whose current value is marked by a small dot instead of the
## theme's radio circles, every other row by a blank of the same size so the texts stay aligned.
##
## Two ways to use it: [code]SimpleDropdown.new()[/code] is an OptionButton that already wears the look (and keeps the
## width its layout gives it, [member OptionButton.fit_to_longest_item] off), and [method apply_style] dresses an
## OptionButton made elsewhere. The colours are the project's own (the settings dialog of 2026-09-23), not reference
## content: the reference has no such control (its TankCombo is the glossy strip the theme gives OptionButton).

## The box's height on every page that uses it (the old GRAPHICS page's drop-downs were 170 x 30).
const HEIGHT: float = 30.0
const DROPDOWN_FONT_SIZE: int = 13
const DROPDOWN_BACKGROUND: Color = Color(0.09, 0.10, 0.09, 0.92)
const DROPDOWN_BACKGROUND_OPEN: Color = Color(0.14, 0.16, 0.14, 0.95)
const DROPDOWN_BORDER: Color = Color(0.34, 0.36, 0.34, 1.0)
const DROPDOWN_BORDER_HOVER: Color = Color(0.58, 0.62, 0.58, 1.0)
const DROPDOWN_HOVER_ROW: Color = Color(0.22, 0.34, 0.16, 1.0)
const DROPDOWN_TEXT: Color = Color(0.93, 0.94, 0.93, 1.0)
const DROPDOWN_TEXT_DISABLED: Color = Color(0.55, 0.55, 0.55, 1.0)
## The dot beside the current value in the list, and the blank of the same size beside the others.
const DROPDOWN_MARK_SIZE: int = 6
const DROPDOWN_MARK_COLOR: Color = Color(0.55, 0.85, 0.35, 1.0)

## The list's two marks, drawn once and shared by every drop-down ([method _ensure_marks]).
static var _mark: ImageTexture = null
static var _blank: ImageTexture = null


func _init() -> void:
	fit_to_longest_item = false
	apply_style(self)


## Dresses [param dropdown] in the simple look: its box in every state, its text colours and size, and its list's
## panel, hovered row, text and marks. Only per-instance overrides, so the project theme is left as it is.
static func apply_style(dropdown: OptionButton) -> void:
	dropdown.add_theme_stylebox_override(&"normal", box(DROPDOWN_BACKGROUND, DROPDOWN_BORDER))
	dropdown.add_theme_stylebox_override(&"hover", box(DROPDOWN_BACKGROUND, DROPDOWN_BORDER_HOVER))
	dropdown.add_theme_stylebox_override(&"pressed", box(DROPDOWN_BACKGROUND_OPEN, DROPDOWN_BORDER_HOVER))
	dropdown.add_theme_stylebox_override(&"hover_pressed", box(DROPDOWN_BACKGROUND_OPEN, DROPDOWN_BORDER_HOVER))
	dropdown.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	dropdown.add_theme_stylebox_override(&"disabled", box(DROPDOWN_BACKGROUND, DROPDOWN_BORDER))
	dropdown.add_theme_font_size_override(&"font_size", DROPDOWN_FONT_SIZE)
	for color_name: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color",
			&"font_hover_pressed_color", &"font_focus_color"]:
		dropdown.add_theme_color_override(color_name, DROPDOWN_TEXT)
	dropdown.add_theme_color_override(&"font_disabled_color", DROPDOWN_TEXT_DISABLED)

	var popup: PopupMenu = dropdown.get_popup()
	var panel: StyleBoxFlat = box(DROPDOWN_BACKGROUND_OPEN, DROPDOWN_BORDER)
	panel.content_margin_left = 2.0
	panel.content_margin_right = 2.0
	panel.content_margin_top = 2.0
	panel.content_margin_bottom = 2.0
	popup.add_theme_stylebox_override(&"panel", panel)
	var hover_row: StyleBoxFlat = StyleBoxFlat.new()
	hover_row.bg_color = DROPDOWN_HOVER_ROW
	popup.add_theme_stylebox_override(&"hover", hover_row)
	popup.add_theme_font_size_override(&"font_size", DROPDOWN_FONT_SIZE)
	popup.add_theme_color_override(&"font_color", DROPDOWN_TEXT)
	popup.add_theme_color_override(&"font_hover_color", DROPDOWN_TEXT)
	popup.add_theme_constant_override(&"v_separation", 6)
	_ensure_marks()
	for icon_name: StringName in [&"radio_checked", &"radio_checked_disabled"]:
		popup.add_theme_icon_override(icon_name, _mark)
	for icon_name: StringName in [&"radio_unchecked", &"radio_unchecked_disabled"]:
		popup.add_theme_icon_override(icon_name, _blank)


## The box of one state: [param background] with a 1 px [param border], corner radius 3, content margins 8 / 3.
static func box(background: Color, border: Color) -> StyleBoxFlat:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(3)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 3.0
	style.content_margin_bottom = 3.0
	return style


## The list's current-value mark (the dot), for checks that compare a drop-down against the component.
static func mark_texture() -> ImageTexture:
	_ensure_marks()
	return _mark


## The list's two marks: a DROPDOWN_MARK_SIZE dot in DROPDOWN_MARK_COLOR and a transparent blank of the same size.
## Drawn once into Images, so the look needs no asset file.
static func _ensure_marks() -> void:
	if _mark != null:
		return
	var mark: Image = Image.create_empty(DROPDOWN_MARK_SIZE, DROPDOWN_MARK_SIZE, false, Image.FORMAT_RGBA8)
	var blank: Image = Image.create_empty(DROPDOWN_MARK_SIZE, DROPDOWN_MARK_SIZE, false, Image.FORMAT_RGBA8)
	var centre: float = (DROPDOWN_MARK_SIZE - 1) * 0.5
	var radius: float = DROPDOWN_MARK_SIZE * 0.5
	for y: int in range(DROPDOWN_MARK_SIZE):
		for x: int in range(DROPDOWN_MARK_SIZE):
			var coverage: float = clampf(radius - Vector2(x - centre, y - centre).length(), 0.0, 1.0)
			mark.set_pixel(x, y, Color(DROPDOWN_MARK_COLOR, DROPDOWN_MARK_COLOR.a * coverage))
			blank.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
	_mark = ImageTexture.create_from_image(mark)
	_blank = ImageTexture.create_from_image(blank)
