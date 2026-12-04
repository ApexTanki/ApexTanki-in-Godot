class_name BattleOverdriveLogo
extends Control
## The overdrive's logo in the bottom-left corner of the battle HUD, as the RSC client draws it (owner request of
## 2026-11-05: "overdrive on Shift, a logo in the bottom-left corner, the same look and activation effect as RSC, delete
## the old system"). RSC's class is `alternativa.tanks.models.battle.gui.ultimate.UltimateIndicator`, read from the
## decompiled library.swf; the four pictures are its own (assets/overdrive/PROVENANCE.txt).
##
## A 78 x 78 square 10 px from the left edge and 90 px above the bottom (RSC: x 10, y stageHeight - 50 - 40):
##   * the grey rounded ground (overdriveBg2x) and the logo on it (overdriveIcon), white;
##   * the charge: a dark overlay (dark2x) over the part that is not charged yet, a pie that is revealed clockwise from
##     twelve o'clock as the charge rises (CooldownIndicator + SectorMask.setProgress(charge, 1)), gone at a full charge;
##   * the charge in per cent above the square, "37 %", white with a black glow while it can be used and grey while it
##     cannot (InventoryPanelSlot.QUANTITY_COLOR_GRAY, 0xB2B2B2);
##   * the key, "Shift", in the lower right corner, only while the overdrive can be used;
##   * the lock: the whole dark overlay again while the tank is dead or spawning, or the charge is not full;
##   * the flash: when the charge becomes full, or the tank spawns with a full charge, the whole logo goes white and back
##     (SplashController: 0.1 s up, 0.25 s down), and again 0.35 s later (UltimateIndicator.onCharged, a setTimeout of 350).
## It is a picture, not a button: RSC's only way to use the overdrive is the key, and a click here does nothing.
##
## The server alone decides what it holds (`battle.overdrive.charge`, 0..1, which the screen feeds into [method set_charge]);
## the screen feeds the tank's state in with [method set_inactive] and the key's name with [method set_key_text].

const LOGO_SIZE: float = 78.0
## RSC's UltimateIndicator.doResize: the container is at x 10, y stageHeight - PANEL_OFFSET_Y (50) - 40.
const MARGIN_LEFT: float = 10.0
const MARGIN_BOTTOM: float = 12.0
const BG_ART: Texture2D = preload("res://assets/overdrive/logo_bg.png")
const ICON_ART: Texture2D = preload("res://assets/overdrive/logo_icon.png")
const DARK_ART: Texture2D = preload("res://assets/overdrive/logo_dark.png")
## Where the percentage stands: above the square (y -19), centred over it.
const PERCENT_TOP: float = -19.0
const PERCENT_FONT_SIZE: int = 12
const PERCENT_COLOR_READY: Color = Color(1.0, 1.0, 1.0, 1.0)
## InventoryPanelSlot.QUANTITY_COLOR_GRAY = 11711154 = 0xB2B2B2.
const PERCENT_COLOR_LOCKED: Color = Color(178.0 / 255.0, 178.0 / 255.0, 178.0 / 255.0, 1.0)
## RSC's GlowFilter(0, 0.8, 4, 4, 3): a black glow at 80 %.
const PERCENT_OUTLINE_COLOR: Color = Color(0.0, 0.0, 0.0, 0.8)
const PERCENT_OUTLINE_SIZE: int = 4
## The key's corner: right edge 6 px in from the square's, top 20 px up from its bottom (KEY_ICON_OFFSET_X / _Y).
const KEY_RIGHT_INSET: float = 6.0
const KEY_TOP: float = LOGO_SIZE - 20.0
const KEY_FONT_SIZE: int = 12
const KEY_OUTLINE_SIZE: int = 3
## SplashController.SPLASH_SHOW_DURATION / SPLASH_FADE_DURATION, and the second flash of onCharged.
const FLASH_SHOW_SECONDS: float = 0.1
const FLASH_FADE_SECONDS: float = 0.25
const SECOND_FLASH_DELAY_SECONDS: float = 0.35
## SectorMask's radius, ceil(sqrt(2 * 78^2) / 2), and how many segments a full turn of the pie has.
const SECTOR_RADIUS: float = 56.0
const SECTOR_SEGMENTS: int = 72

var _charge: float = 0.0
## True while the tank is dead, spawning or off the field (RSC: `disabled`, true until the first spawn and again from a
## kill): the charge is kept, but the logo is locked and takes no key.
var _inactive: bool = true
var _key_text: String = ""
var _key_label: Label = null
var _percent_label: Label = null
## Seconds since the flash began, or a negative number while none runs; the second flash waits for [member _second_at].
var _flash_age: float = -1.0
var _second_at: float = -1.0
var _flash_clock: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(LOGO_SIZE, LOGO_SIZE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	# Bottom-left of its parent, wherever the parent's size is: 10 px from the left, 90 px up to 12 px up.
	anchor_left = 0.0
	anchor_right = 0.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = MARGIN_LEFT
	offset_right = MARGIN_LEFT + LOGO_SIZE
	offset_top = -(MARGIN_BOTTOM + LOGO_SIZE)
	offset_bottom = -MARGIN_BOTTOM


func _ready() -> void:
	_percent_label = Label.new()
	_percent_label.name = "PercentLabel"
	_percent_label.position = Vector2(0.0, PERCENT_TOP)
	_percent_label.size = Vector2(LOGO_SIZE, 18.0)
	_percent_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_percent_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_percent_label.add_theme_font_size_override("font_size", PERCENT_FONT_SIZE)
	_percent_label.add_theme_color_override("font_outline_color", PERCENT_OUTLINE_COLOR)
	_percent_label.add_theme_constant_override("outline_size", PERCENT_OUTLINE_SIZE)
	add_child(_percent_label)
	_key_label = Label.new()
	_key_label.name = "KeyLabel"
	_key_label.position = Vector2(0.0, KEY_TOP)
	_key_label.size = Vector2(LOGO_SIZE - KEY_RIGHT_INSET, 18.0)
	_key_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_key_label.add_theme_font_size_override("font_size", KEY_FONT_SIZE)
	_key_label.add_theme_color_override("font_color", Color.WHITE)
	_key_label.add_theme_color_override("font_outline_color", PERCENT_OUTLINE_COLOR)
	_key_label.add_theme_constant_override("outline_size", KEY_OUTLINE_SIZE)
	_key_label.text = _key_text
	add_child(_key_label)
	set_process(false)
	_refresh()


func _process(delta: float) -> void:
	_flash_clock += delta
	if _flash_age >= 0.0:
		_flash_age += delta
		if _flash_age >= FLASH_SHOW_SECONDS + FLASH_FADE_SECONDS:
			_flash_age = -1.0
	if _second_at >= 0.0 and _flash_clock >= _second_at:
		_second_at = -1.0
		_flash_age = 0.0
	if _flash_age < 0.0 and _second_at < 0.0:
		set_process(false)
	queue_redraw()


func _draw() -> void:
	var rect: Rect2 = Rect2(Vector2.ZERO, Vector2(LOGO_SIZE, LOGO_SIZE))
	draw_texture_rect(BG_ART, rect, false)
	draw_texture_rect(ICON_ART, rect, false)
	# The part that is not charged yet, dark: a pie from the charge's angle clockwise round to twelve o'clock.
	if locked():
		draw_texture_rect(DARK_ART, rect, false)
	if _charge < 1.0:
		_draw_remaining_sector(rect)
	var flash: float = flash_value()
	if flash > 0.0:
		# SplashController.interpolate: every channel goes towards white by [param flash]. The ground's own shape is
		# whitened: its grey is multiplied far past 1, which the display clamps to white, at an alpha of [param flash].
		draw_texture_rect(BG_ART, rect, false, Color(6.0, 6.0, 6.0, flash))


## SectorMask.setProgress(charge, 1) drawn as a fan of the dark picture: from `charge * 360` degrees clockwise from the top
## to the top again, clipped to the square (the mask's circle is a little larger than the square).
func _draw_remaining_sector(rect: Rect2) -> void:
	var start: float = deg_to_rad(_charge * 360.0 - 90.0)
	var sweep: float = deg_to_rad((1.0 - _charge) * 360.0)
	var centre: Vector2 = rect.size * 0.5
	var steps: int = maxi(2, ceili(float(SECTOR_SEGMENTS) * (1.0 - _charge)))
	var points: PackedVector2Array = PackedVector2Array([centre])
	for step: int in steps + 1:
		var angle: float = start + sweep * float(step) / float(steps)
		points.append(centre + Vector2(cos(angle), sin(angle)) * SECTOR_RADIUS)
	var square: PackedVector2Array = PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end,
		Vector2(rect.position.x, rect.end.y)])
	for polygon: PackedVector2Array in Geometry2D.intersect_polygons(points, square):
		var uvs: PackedVector2Array = PackedVector2Array()
		for point: Vector2 in polygon:
			uvs.append(point / LOGO_SIZE)
		draw_polygon(polygon, PackedColorArray([Color.WHITE]), uvs, DARK_ART)


# --- Public API ------------------------------------------------------------------------------------------------------


## The server's charge, 0..1 (`battle.overdrive.charge`). Anything outside the range is clamped. A charge that becomes
## full on a tank that can use it flashes the logo (UltimateModel.showUltimateCharged -> onCharged).
func set_charge(charge: float) -> void:
	var clamped: float = clampf(charge, 0.0, 1.0)
	if is_equal_approx(clamped, _charge):
		return
	var was_ready: bool = is_ready()
	_charge = clamped
	_refresh()
	if is_ready() and not was_ready and not _inactive:
		_start_flashes()


func get_charge() -> float:
	return _charge


## A full charge. A dead or spawning tank's logo is still "ready" here (the charge is kept through a death); whether it may
## be used right now is [method can_use].
func is_ready() -> bool:
	return _charge >= 1.0


## A full charge on a tank that can use it: ready and not inactive.
func can_use() -> bool:
	return is_ready() and not _inactive


## The lock is on: the tank is inactive or the charge is not full (UltimateIndicator.updateState: disabled || !charged).
func locked() -> bool:
	return _inactive or not is_ready()


## The tank is dead, spawning or off the field (true) or active again (false). Becoming active with a full charge flashes
## the logo again, as RSC's enableUltimate does. The charge it shows is untouched.
func set_inactive(inactive: bool) -> void:
	if _inactive == inactive:
		return
	_inactive = inactive
	_refresh()
	if not inactive and is_ready():
		_start_flashes()


func is_inactive() -> bool:
	return _inactive


## The name of the key bound to the overdrive action now ("" hides it).
func set_key_text(text: String) -> void:
	_key_text = text
	if _key_label != null:
		_key_label.text = text


func get_key_text() -> String:
	return _key_text


## How white the flash makes the logo now, 0..1 (SplashController's curve: up over 0.1 s, down over 0.25 s).
func flash_value() -> float:
	if _flash_age < 0.0:
		return 0.0
	if _flash_age < FLASH_SHOW_SECONDS:
		return _flash_age / FLASH_SHOW_SECONDS
	return clampf(1.0 - (_flash_age - FLASH_SHOW_SECONDS) / FLASH_FADE_SECONDS, 0.0, 1.0)


## Jumps to [param age] seconds into the first flash, for the tools' stills. The second flash is not queued.
func seek_flash(age: float) -> void:
	_flash_age = maxf(age, 0.0)
	_second_at = -1.0
	set_process(false)
	queue_redraw()


## What the logo shows, for the tools.
func state() -> Dictionary:
	return {
		"charge": _charge,
		"percent_text": _percent_label.text if _percent_label != null else "",
		"percent_gray": _percent_label != null and _percent_label.get_theme_color("font_color") == PERCENT_COLOR_LOCKED,
		"ready": is_ready(),
		"inactive": _inactive,
		"can_use": can_use(),
		"locked": locked(),
		"key": _key_label.text if _key_label != null else _key_text,
		"key_visible": _key_label != null and _key_label.visible,
		"flash": flash_value(),
		"flashing": _flash_age >= 0.0 or _second_at >= 0.0,
	}


# --- Internals -------------------------------------------------------------------------------------------------------


func _refresh() -> void:
	if _percent_label != null:
		_percent_label.text = "%d %%" % floori(_charge * 100.0)
		_percent_label.add_theme_color_override("font_color", PERCENT_COLOR_LOCKED if locked() else PERCENT_COLOR_READY)
	if _key_label != null:
		_key_label.visible = not locked()
	queue_redraw()


## UltimateIndicator.onCharged: a flash now and another [constant SECOND_FLASH_DELAY_SECONDS] later.
func _start_flashes() -> void:
	_flash_age = 0.0
	_flash_clock = 0.0
	_second_at = SECOND_FLASH_DELAY_SECONDS
	set_process(true)
