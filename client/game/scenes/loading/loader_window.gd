class_name LoaderWindow
extends Control
## The original game's loading window, the one with a tip picture and the green bar (alternativa.tanks.loader.LoaderWindow,
## TipBlock and LoaderTips of the Tanki Online library.swf, read from its bytecode): the riveted background tile over the
## whole screen (BackgroundService), the window picture centred on it, a tip in it and a DishonestProgressBar under the tip.
##
## The mechanism is the original's:
##  - [method show_loader] (LoaderWindow.show) puts the window up, starts the bar and shows a tip at once;
##  - a new tip every [constant NEXT_TIP_SECONDS] (nextTipDelay 9000 ms), picked at random (LoaderTips.getTip:
##    `Math.floor(Math.random() * items.length)`, so the same tip can come twice);
##  - [method hide_loader] (LoaderWindow.hide) stops the tips and runs the bar to the end (forciblyFinish); the window
##    goes away when the bar reports it is full (progressBarFinished), and [signal finished] is emitted then.
##
## The tips are this game's own pictures (res://assets/loading_tips/, made by tools/build_loading_tips.gd); the
## original printed its caption into each picture in each language, here the caption is a translated string drawn
## over the picture's dark band, so the Russian client reads it in Russian and the English one in English.

## The window is gone: the bar ran to the end after [method hide_loader].
signal finished

## LoaderWindow.nextTipDelay.
const NEXT_TIP_SECONDS: float = 9.0
## LoaderWindow_WindowRGB's size; align() centres it on whole pixels (`(stageWidth - width) >>> 1`).
const WINDOW_SIZE: Vector2 = Vector2(608.0, 281.0)

## Every tip: its picture (tip_<name>.png in TIPS_FOLDER) and the translation key of its caption. Captions
## may carry [color] BBCode for a key name. A `localized` tip shows game interface text, so it has a Russian twin,
## tip_<name>_ru.png, used while the game speaks Russian.
const TIPS: Array[Dictionary] = [
	{"name": "ranks", "text": "LOADING_TIP_RANKS", "localized": true},
	{"name": "combine", "text": "LOADING_TIP_COMBINE"},
	{"name": "upgrade", "text": "LOADING_TIP_UPGRADE"},
	{"name": "battle_list", "text": "LOADING_TIP_BATTLE_LIST", "localized": true},
	{"name": "controls", "text": "LOADING_TIP_CONTROLS"},
	{"name": "weapons", "text": "LOADING_TIP_WEAPONS"},
	{"name": "statistics", "text": "LOADING_TIP_STATISTICS", "localized": true},
]
const TIPS_FOLDER: String = "res://assets/loading_tips/"

@onready var _window: Control = %Window
@onready var _tip: TextureRect = %Tip
@onready var _caption: RichTextLabel = %Caption
@onready var _bar: DishonestProgressBar = %Bar

var _tip_index: int = -1
var _next_tip_left: float = 0.0
var _showing: bool = false
var _hiding: bool = false
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	visible = false
	_rng.randomize()
	_bar.completed.connect(_on_bar_completed)
	resized.connect(_align)
	_align()
	set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_refresh_tip()


## LoaderWindow.show(): the window up, the bar started, the first tip at once and the tip clock running.
func show_loader() -> void:
	_hiding = false
	_showing = true
	visible = true
	_align()
	_bar.start()
	_show_random_tip()
	_next_tip_left = NEXT_TIP_SECONDS
	set_process(true)


## LoaderWindow.hide(): no more tips, the bar runs to the end, and the window goes when it is full ([signal finished]).
## A loader that is not up finishes at once.
func hide_loader() -> void:
	if not _showing:
		visible = false
		finished.emit()
		return
	if _hiding:
		return
	_hiding = true
	set_process(false)
	_bar.forcibly_finish()


## Takes the loader away at once, with no [signal finished] (an error state replaces it).
func cancel() -> void:
	_showing = false
	_hiding = false
	visible = false
	set_process(false)
	_bar.forcibly_stop()


func is_showing() -> bool:
	return _showing


## The tip on show, as an index into [constant TIPS] (-1 before the first one), for tools and checks.
func get_tip_index() -> int:
	return _tip_index


## Shows tip [param index] of [constant TIPS] (tools/ui_shot.gd photographs each one through this).
func show_tip(index: int) -> void:
	_tip_index = clampi(index, 0, TIPS.size() - 1)
	_refresh_tip()


func _process(delta: float) -> void:
	_next_tip_left -= delta
	if _next_tip_left <= 0.0:
		_next_tip_left += NEXT_TIP_SECONDS
		_show_random_tip()


func _show_random_tip() -> void:
	show_tip(_rng.randi_range(0, TIPS.size() - 1))


## The tip's picture in the game's language and its translated caption (again on a language change).
func _refresh_tip() -> void:
	if _caption == null or _tip_index < 0:
		return
	var tip: Dictionary = TIPS[_tip_index]
	var russian: bool = bool(tip.get("localized", false)) and TranslationServer.get_locale().begins_with("ru")
	var path: String = "%stip_%s%s.png" % [TIPS_FOLDER, str(tip["name"]), "_ru" if russian else ""]
	_tip.texture = load(path) as Texture2D
	_caption.text = "[center]%s[/center]" % tr(str(tip["text"]))


## progressBarFinished: the window leaves once the bar is full.
func _on_bar_completed() -> void:
	_showing = false
	_hiding = false
	visible = false
	finished.emit()


func _align() -> void:
	if _window != null:
		_window.position = ((size - WINDOW_SIZE) * 0.5).floor()
