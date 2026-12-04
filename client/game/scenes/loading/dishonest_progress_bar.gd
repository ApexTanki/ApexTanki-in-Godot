class_name DishonestProgressBar
extends Control
## The original loader's green bar (alternativa.tanks.loader.dishonestprogressbar.DishonestProgressBar of the Tanki
## Online library.swf; the decompiled source is TankiVerse client-main logic/gui/dishonestprogressbar/DishonestProgressBar.as).
## It is dishonest on purpose: it never knows how much is loaded. [method start] sets it creeping — a step of 1 px a
## frame that shrinks by 0.001 px every frame down to 0.05 px — and it stops at 98 % of its length whatever happens;
## [method forcibly_finish] runs it to the end in ten frames and [signal completed] follows 100 ms later.
##
## Every number is the original's, and the original counts in Flash frames (ENTER_FRAME): they are replayed here as
## fixed ticks of [constant TICKS_PER_SECOND], so the bar moves the same on any frame rate.
##
## Drawn the original's way: the empty bar (left cap, the 1 px centre column stretched, right cap), the green line over
## it with OVERLAY (dishonest_progress_line.gdshader) and the "blick" — a 64 px shine tiled along the line, sliding 3 px
## a frame — over that with ADD at half opacity.

## Emitted once the bar was run to the end by [method forcibly_finish] (the original's onCompleted, COMPLETE_DELAY after).
signal completed

const DEFAULT_WIDTH: int = 585
const DEFAULT_HEIGHT: int = 30
const MAX_PROGRESS_LINE_WIDTH: int = 581
const FAKE_RIGHT_BORDER_IN_PERCENT: float = 0.98
const MIN_STEP: float = 0.05
const STEP_DEC: float = 0.001
## start() resets `_normalStep` to 1.
const START_STEP: float = 1.0
## forciblyFinish(): the rest of the line in ten equal steps.
const FORCIBLY_FINISH_STEPS: float = 10.0
## COMPLETE_DELAY, 100 ms.
const COMPLETE_DELAY_SECONDS: float = 0.1
## `_blickMatrix.tx += 3` every frame.
const BLICK_STEP: float = 3.0
## The Flash frames the numbers above are counted in.
const TICKS_PER_SECOND: float = 60.0
## A long hitch (the main thread busy loading) catches up at most this many frames at once, so the line never jumps.
const MAX_TICKS_PER_FRAME: int = 4
## `_progressLine.x = 2; _progressLine.y = 2`, and the line picture's own height.
const LINE_OFFSET: Vector2 = Vector2(2.0, 2.0)
const LINE_HEIGHT: float = 26.0

const BGD_LEFT: Texture2D = preload("res://assets/legacy/alternativa.tanks.loader.dishonestprogressbar.DishonestProgressBar_bgdLeftClass.png")
const BGD_CENTER: Texture2D = preload("res://assets/legacy/alternativa.tanks.loader.dishonestprogressbar.DishonestProgressBar_bgdCenterClass.png")
const BGD_RIGHT: Texture2D = preload("res://assets/legacy/alternativa.tanks.loader.dishonestprogressbar.DishonestProgressBar_bgdRightClass.png")
const PROGRESS_LINE: Texture2D = preload("res://assets/legacy/alternativa.tanks.loader.dishonestprogressbar.DishonestProgressBar_progressLineClass.png")
const BLICK: Texture2D = preload("res://assets/legacy/alternativa.tanks.loader.dishonestprogressbar.DishonestProgressBar_blickClass.png")
const LINE_SHADER: Shader = preload("res://scenes/loading/dishonest_progress_line.gdshader")

var _line: Control = null
var _blick: Control = null
var _line_material: ShaderMaterial = null
var _progress_line_width: float = 0.0
## `int(MAX_PROGRESS_LINE_WIDTH * FAKE_RIGHT_BORDER_IN_PERCENT)`: 569 px.
var _fake_right_limit: int = int(MAX_PROGRESS_LINE_WIDTH * FAKE_RIGHT_BORDER_IN_PERCENT)
var _normal_step: float = START_STEP
var _forcibly_step: float = 0.0
var _is_forcibly_finish: bool = false
var _blick_tx: float = 0.0
var _running: bool = false
var _tick_clock: float = 0.0
## Seconds until [signal completed]; negative while nothing is pending.
var _complete_left: float = -1.0


func _init() -> void:
	custom_minimum_size = Vector2(DEFAULT_WIDTH, DEFAULT_HEIGHT)
	size = custom_minimum_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	_line_material = ShaderMaterial.new()
	_line_material.shader = LINE_SHADER
	_line_material.set_shader_parameter(&"bgd_left", BGD_LEFT)
	_line_material.set_shader_parameter(&"bgd_center", BGD_CENTER)
	_line_material.set_shader_parameter(&"bgd_right", BGD_RIGHT)
	_line_material.set_shader_parameter(&"line_offset", LINE_OFFSET)
	_line_material.set_shader_parameter(&"line_height", LINE_HEIGHT)
	_line_material.set_shader_parameter(&"bar_width", DEFAULT_WIDTH)
	_line_material.set_shader_parameter(&"cap_width", BGD_LEFT.get_width())
	_line = Control.new()
	_line.name = "ProgressLine"
	_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line.position = LINE_OFFSET
	_line.material = _line_material
	_line.draw.connect(_draw_line)
	add_child(_line)
	var blick_material: CanvasItemMaterial = CanvasItemMaterial.new()
	blick_material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_blick = Control.new()
	_blick.name = "ProgressLineBlick"
	_blick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blick.position = LINE_OFFSET
	_blick.material = blick_material
	_blick.self_modulate = Color(1.0, 1.0, 1.0, 0.5)
	_blick.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	_blick.draw.connect(_draw_blick)
	add_child(_blick)
	_redraw_progress_line_and_blick(0.0)
	set_process(false)


## The original's start(): an empty line, the step back to 1 px and the clock running.
func start() -> void:
	_complete_left = -1.0
	_is_forcibly_finish = false
	_progress_line_width = 0.0
	_blick_tx = 0.0
	_normal_step = START_STEP
	_tick_clock = 0.0
	_running = true
	_redraw_progress_line_and_blick(0.0)
	set_process(true)


## The original's forciblyFinish(): whatever is left of the line in ten frames, then [signal completed].
func forcibly_finish() -> void:
	_forcibly_step = (float(MAX_PROGRESS_LINE_WIDTH) - _progress_line_width) / FORCIBLY_FINISH_STEPS
	_is_forcibly_finish = true
	if not _running:
		_running = true
		set_process(true)


## The original's forciblyStop(): the bar freezes where it is and no [signal completed] comes.
func forcibly_stop() -> void:
	_running = false
	_complete_left = -1.0
	set_process(false)


## The line's width in pixels, 0 … [constant MAX_PROGRESS_LINE_WIDTH] (for tools and checks).
func get_progress_line_width() -> float:
	return _progress_line_width


func _process(delta: float) -> void:
	if _complete_left >= 0.0:
		_complete_left -= delta
		if _complete_left < 0.0:
			set_process(false)
			completed.emit()
		return
	if not _running:
		set_process(false)
		return
	_tick_clock += delta * TICKS_PER_SECOND
	var ticks: int = mini(int(_tick_clock), MAX_TICKS_PER_FRAME)
	_tick_clock = minf(_tick_clock - float(ticks), 1.0)
	for _tick: int in ticks:
		_on_enter_frame()
		if not _running:
			break


## One Flash frame of the original's onEnterFrame.
func _on_enter_frame() -> void:
	if _is_forcibly_finish:
		_progress_line_width += _forcibly_step
		if _progress_line_width >= MAX_PROGRESS_LINE_WIDTH:
			_running = false
			_progress_line_width = MAX_PROGRESS_LINE_WIDTH
			_complete_left = COMPLETE_DELAY_SECONDS
	else:
		_normal_step = maxf(_normal_step - STEP_DEC, MIN_STEP)
		_progress_line_width = minf(_progress_line_width + _normal_step, float(_fake_right_limit))
	_redraw_progress_line_and_blick(_progress_line_width)
	_blick_tx += BLICK_STEP
	if _blick_tx > BLICK.get_width():
		# `tx = -tx % width`: ActionScript's % keeps the dividend's sign, as fmod does.
		_blick_tx = fmod(-_blick_tx, float(BLICK.get_width()))


## redrawProgressLineAndBlick(param1:int): the width is a whole number of pixels.
func _redraw_progress_line_and_blick(width: float) -> void:
	var whole: float = floorf(minf(width, MAX_PROGRESS_LINE_WIDTH))
	var line_size: Vector2 = Vector2(whole, LINE_HEIGHT)
	_line.size = line_size
	_blick.size = line_size
	_line_material.set_shader_parameter(&"line_width", whole)
	_line.queue_redraw()
	_blick.queue_redraw()


func _draw() -> void:
	draw_texture(BGD_LEFT, Vector2.ZERO)
	var right_x: float = float(DEFAULT_WIDTH - BGD_RIGHT.get_width())
	draw_texture_rect(BGD_CENTER, Rect2(float(BGD_LEFT.get_width()), 0.0, right_x - float(BGD_LEFT.get_width()), DEFAULT_HEIGHT), false)
	draw_texture(BGD_RIGHT, Vector2(right_x, 0.0))


func _draw_line() -> void:
	if _line.size.x > 0.0:
		_line.draw_texture_rect(PROGRESS_LINE, Rect2(Vector2.ZERO, _line.size), false)


func _draw_blick() -> void:
	if _blick.size.x > 0.0:
		_blick.draw_texture_rect_region(BLICK, Rect2(Vector2.ZERO, _blick.size), Rect2(-_blick_tx, 0.0, _blick.size.x, LINE_HEIGHT))
