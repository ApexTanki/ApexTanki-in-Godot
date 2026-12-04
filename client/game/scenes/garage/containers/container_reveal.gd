class_name ContainerReveal
extends Control
## The container opening animation — a port of the RSC client's LootBoxOpenDialog (the container dialog of the
## FlashTanki "RSC" client, `<local>/RSC\Client\library.swf`; decompile: RSCD
## alternativa/tanks/model/lootboxes/LootBoxOpenDialog.as, Present.as, Stars.as, Dust.as; owner request of 2026-10-06:
## "rewrite the whole opening animation from the RSC folder"). It replaces the TankiVerse GiftOpenedView port of
## 2026-09-24 and the effects layered on it the same day, which the owner found far too much. Purely presentational:
## it shows exactly the rewards it is handed (the server's answer) and never grants anything.
##
## The dialog (LootBoxOpenDialog.as:24-26, :217-296): a TankWindow 625 x 591 with the green inner 603 x 510 at (11, 11)
## (WINDOW_HEIGHT − 2·MARGIN − BUTTON_PANEL_HEIGHT − 5 high); three full-size pictures per layer — closed box, open box,
## light — one of them per box count (BgOne / BgThree / BgFive = 1 / 5 / 15 containers), stretched to the inner; the light
## layer is additive. The close button comes up in the window's bottom right corner (x = W − w − 11, y = H − h − 11).
##
## The animation, one state machine on the 60 fps frame clock (onEnterFrame, :158-342; the reference measures real time
## with getTimer(), this counts whole frames so every rate gives the same sequence; every number below is the reference's
## `n / 60`):
## - OPEN, 35 frames: the open box fades in over the closed one (alpha t / 35); then the closed box is removed;
## - LIGHT_UP, 35 frames: the light layer and the dust fade in (alpha t / 35);
## - DELAY: nothing until the present's `delay` is over (Present.as:46-62: 0 s common and uncommon, 0.5 s rare, 2 s
##   epic, 3 s legendary, 4 s exotic — the suspense); then the picture, the name (a 40 px label, H / 6 below the middle)
##   and the "xN" label are put on the present;
## - PRESENT: for 15 frames alpha = p and scale = 0.35 + 0.75 p with p = (t / 15)^(1/3); to 20 frames the shine sprites
##   (two 410 px copies of Shine, additive, turning +0.3° and −0.3° a frame), the dust and the stars (alpha 1) join and the
##   scale settles 1.1 → 1.0; held to 60 frames; then, for the LAST present, COMPLETE (the close button); for another one
##   whose successor is a different picture it fades out over 10 frames (to 70);
## - a successor with the SAME picture goes to MULTIPLIER instead: the "xN" label pops like a present (10 / 15 / 55 / 60
##   frames, the same curves), the picture stays, and N counts the identical presents in a row;
## - SWITCH, 30 frames: the colour of everything tinted (the light layer, the shines, the dust, the stars) is interpolated
##   from this present's colour to the next one's, then the next present's DELAY starts;
## - COMPLETE: Close. A reward's colour and delay are its category's (Present.as: COMMON (0.5, 0.5, 0.5) 0 s, UNCOMMON
##   (0.3, 1, 0.3) 0 s, RARE (0, 0.8, 2) 0.5 s, EPIC (1, 0.3, 1.5) 2 s, LEGENDARY (2, 0.7, 0.5) 3 s, EXOTIC (2, 0.1, 0) 4 s);
##   the server's `rarity` 0..4 is the category of that number (ASSUMPTION: this server has five rarities, so EXOTIC is
##   never sent). A Flash ColorTransform clamps each channel to 0..1, as the tint shaders do.
## - dust: 16 motes falling 2 px a frame (Dust.as); stars: 16, turning 2° a frame, folded by Flash's rotation rule
##   (Stars.as): both are the nodes ContainerDust / ContainerStars.
##
## The rewards come sorted by rarity, lowest first, identical ones next to each other (the RSC server sorts its prizes
## by prize order and then by category, LootboxPrizeService.kt: the rewards of one prize are adjacent, which is what the
## "xN" counting needs). Deviations, each ASSUMPTION: the reward picture is shown ×1.4 (the reference's pictures are
## larger than the ones this project ships); the name and the picture are this server's (rewards/*, the garage's paint
## previews); the reference's Russian "Открыть" captions are the project's translation keys. Sounds: none (the reference
## plays none). The reference has no Skip and no summary; neither has this.

signal sequence_finished()
signal dismiss_requested()

enum State { IDLE, OPEN, LIGHT_UP, DELAY, PRESENT, MULTIPLIER, SWITCH, COMPLETE }

const WINDOW_SIZE: Vector2 = Vector2(625, 591)
const MARGIN: float = 11.0
const BUTTON_PANEL_HEIGHT: float = 54.0
## The green inner: (W − 2·MARGIN) × (H − 2·MARGIN − BUTTON_PANEL_HEIGHT − 5).
const INNER_SIZE: Vector2 = Vector2(603, 510)
## present / stars / shines: (WINDOW_WIDTH / 2, WINDOW_HEIGHT / 2) in the inner's coordinates (:263-277).
const CENTER: Vector2 = Vector2(312.5, 295.5)
## The reference's frame rate: client-main Game.as:232 / client_user.as3proj.
const FRAMES_PER_SECOND: float = 60.0
## Every duration of LootBoxOpenDialog.as:92-108 in frames (the reference's `n / 60` seconds).
const OPEN_FRAMES: int = 35
const LIGHT_UP_FRAMES: int = 35
const PRESENT_MIDDLE_FRAMES: int = 15
const PRESENT_APPEAR_FRAMES: int = 20
const PRESENT_FRAMES: int = 60
const PRESENT_DISAPPEAR_FRAMES: int = 70
const SWITCH_FRAMES: int = 30
const MULTIPLIER_MIDDLE_FRAMES: int = 10
const MULTIPLIER_APPEAR_FRAMES: int = 15
const MULTIPLIER_FRAMES: int = 55
const MULTIPLIER_DISAPPEAR_FRAMES: int = 60
## An upper bound, in seconds, of what one reward adds to a reveal (the longest delay, 4 s, is never sent; 3 s + the pop
## and the switch is under 5 s) and of a lone one (the 70 frames of opening and light + 3 s + 1 s < 6 s): tools advance
## ITEM_SECONDS × the reward count to play any reveal out; [method total_frames] is the exact figure.
const ITEM_SECONDS: float = 6.0
## Shine.as sprites: 410 px wide copies of the 200 px picture, turning ±0.3° a frame (:152-178, :328-329).
const SHINE_SIZE: float = 410.0
const SHINE_PICTURE_SIZE: float = 200.0
const SHINE_TURN_DEGREES: float = 0.3
const PREVIEW_SCALE: float = 1.4
## `label.size = 40` and `multiplier.size = 40` (:260-272).
const LABEL_FONT_SIZE: int = 40
## Flash TextField gutter above the text.
const LABEL_GUTTER: float = 2.0
const DUST_COUNT: int = 16
const STAR_COUNT: int = 16
## Present.paramsByCategory: the colour multipliers and the delay (frames) of COMMON .. EXOTIC.
const RARITY_MULTIPLIERS: Array[Vector3] = [
	Vector3(0.5, 0.5, 0.5),
	Vector3(0.3, 1.0, 0.3),
	Vector3(0.0, 0.8, 2.0),
	Vector3(1.0, 0.3, 1.5),
	Vector3(2.0, 0.7, 0.5),
	Vector3(2.0, 0.1, 0.0),
]
const RARITY_DELAY_FRAMES: Array[int] = [0, 0, 30, 120, 180, 240]
const REWARD_ART_FOLDER: String = "res://assets/tankiverse/containers/rewards/"
const MOTE_TEXTURE: Texture2D = preload("res://assets/rsc/lootbox/Mote.jpg")
const STAR_TEXTURE: Texture2D = preload("res://assets/rsc/lootbox/Star.jpg")
const HIGHLIGHT_TEXTURE: Texture2D = preload("res://assets/rsc/lootbox/Blick.png")
const TINT_SHADER: Shader = preload("res://scenes/garage/containers/container_color_transform.gdshader")
const TINT_ADD_SHADER: Shader = preload("res://scenes/garage/containers/container_color_transform_add.gdshader")

## False = tools drive the clock themselves through advance().
@export var auto_advance: bool = true
## Seed of the dust / star scatter (the reference uses Math.random); 0 = a random seed.
@export var scatter_seed: int = 0

var _rewards: Array[Dictionary] = []
var _index: int = -1
var _state: State = State.IDLE
var _accumulator: float = 0.0
var _playing: bool = false
var _finished: bool = false
var _preview_attached: bool = false
var _multiplier: Vector3 = Vector3.ONE
var _light_material: ShaderMaterial
var _dust_material: ShaderMaterial
var _star_material: ShaderMaterial
var _shine_material: ShaderMaterial
var _is_initialized: bool = false
## The frame counter and the frame the state's timer was last reset on (`timer = getTimer()`).
var _frame_count: int = 0
var _timer: int = 0
var _box: int = 1
var _label_full: String = ""
var _closed_removed: bool = false
var _shines_shown: bool = false

@onready var _frame: Panel = %Frame
@onready var _inner: Panel = %Inner
@onready var _closed_layer: Control = %BgClosed
@onready var _open_layer: Control = %BgOpen
@onready var _light_layer: Control = %BgLight
@onready var _shine1: Node2D = %Shine1
@onready var _shine2: Node2D = %Shine2
@onready var _dust: ContainerDust = %Dust
@onready var _stars: ContainerStars = %Stars
@onready var _present: Node2D = %Present
@onready var _preview: Sprite2D = %Preview
@onready var _item_label: Label = %ItemLabel
@onready var _multiplier_label: Label = %MultiplierLabel
@onready var _close_button: Button = %CloseButton


func _ready() -> void:
	_frame.add_theme_stylebox_override("panel", ClassicSkin.window())
	_inner.add_theme_stylebox_override("panel", ClassicSkin.inner_window("green"))
	ContainerWindow.style_default_button(_close_button)
	_light_material = _make_material(TINT_ADD_SHADER)
	_dust_material = _make_material(TINT_ADD_SHADER)
	_star_material = _make_material(TINT_ADD_SHADER)
	_shine_material = _make_material(TINT_ADD_SHADER)
	for light: Node in _light_layer.get_children():
		(light as CanvasItem).material = _light_material
	for shine: Node2D in [_shine1, _shine2]:
		(shine.get_child(0) as CanvasItem).material = _shine_material
		shine.get_child(0).scale = Vector2.ONE * (SHINE_SIZE / SHINE_PICTURE_SIZE)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	if scatter_seed != 0:
		rng.seed = scatter_seed
	else:
		rng.randomize()
	_dust.build(MOTE_TEXTURE, DUST_COUNT, WINDOW_SIZE.x - 100.0, WINDOW_SIZE.y - 40.0, rng, _dust_material)
	_stars.build(STAR_TEXTURE, HIGHLIGHT_TEXTURE, STAR_COUNT, WINDOW_SIZE.x / 2.0 - 80.0, rng, _star_material)
	_preview.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_preview.scale = Vector2(PREVIEW_SCALE, PREVIEW_SCALE)
	# The name is the server's text, never a translation key.
	for label: Label in [_item_label, _multiplier_label]:
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		label.add_theme_font_size_override("font_size", LABEL_FONT_SIZE)
		label.add_theme_color_override("font_color", Color.WHITE)
	_close_button.pressed.connect(_on_close_button_pressed)
	_is_initialized = true
	_refresh_texts()
	_reset_view()
	# play() called before the node entered the tree: start now.
	if _playing:
		_start()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _is_initialized:
		_refresh_texts()


func _process(delta: float) -> void:
	if not _playing or not auto_advance:
		return
	advance(delta)


# --- Public API --------------------------------------------------------------------------------

## Starts the reveal of [param rewards] (ContainerRewardDto dictionaries exactly as the server sent them): by rarity,
## identical ones together, in the box picture of their count; Close after the last.
func play(rewards: Array) -> void:
	_rewards = sort_by_rarity(rewards)
	_index = -1
	_finished = false
	_accumulator = 0.0
	_playing = not _rewards.is_empty()
	if not _is_initialized:
		return
	_reset_view()
	if _playing:
		_start()
	else:
		_close_button.visible = true


## Advances the 60 fps frame clock by [param seconds] (whole 1/60 s frames; the remainder is kept).
func advance(seconds: float) -> void:
	if not _playing:
		return
	_accumulator += maxf(seconds, 0.0)
	var frame: float = 1.0 / FRAMES_PER_SECOND
	while _accumulator >= frame - 0.000001:
		_accumulator -= frame
		_flash_frame()


func is_playing() -> bool:
	return _playing


## Stops the clock without emitting anything (the dialog was closed some other way).
func stop() -> void:
	_playing = false


## True once the last present is up and Close is shown.
func is_finished() -> bool:
	return _finished


## The rewards in the order they are shown (tools).
func shown_rewards() -> Array[Dictionary]:
	return _rewards


## Index into shown_rewards() of the present on stage, -1 before the first.
func shown_index() -> int:
	return _index


func state_name() -> String:
	return State.keys()[_state]


func current_state() -> State:
	return _state


## The frames played so far (tools).
func frame_count() -> int:
	return _frame_count


func present_alpha() -> float:
	return _present.modulate.a


func present_scale() -> float:
	return _present.scale.x


func dust_alpha() -> float:
	return _dust.modulate.a


func stars_alpha() -> float:
	return _stars.modulate.a


## The open box's alpha (the closed one under it is removed once it is 1) and the light layer's.
func open_alpha() -> float:
	return _open_layer.modulate.a


func light_alpha() -> float:
	return _light_layer.modulate.a


func closed_visible() -> bool:
	return _closed_layer.visible and not _closed_removed


func shines_visible() -> bool:
	return _shine1.visible and _shine2.visible


## The shine sprites' rotations in degrees (tools): they turn +0.3° and −0.3° a frame.
func shine_rotations() -> Vector2:
	return Vector2(_shine1.rotation_degrees, _shine2.rotation_degrees)


## 1, 5 or 15: the box picture (BgOne / BgThree / BgFive) the reveal uses.
func shown_picture() -> int:
	return _box


## The colour multipliers in force on the light, shines, dust and stars (tools).
func tint() -> Vector3:
	return _multiplier


## The present's name while its picture is on the present ("" otherwise).
func item_text() -> String:
	return _label_full if _preview_attached else ""


func preview_texture() -> Texture2D:
	return _preview.texture if _preview_attached else null


## The "xN" label's text and alpha.
func multiplier_text() -> String:
	return _multiplier_label.text


func multiplier_alpha() -> float:
	return _multiplier_label.modulate.a


func close_button() -> Button:
	return _close_button


func dust() -> ContainerDust:
	return _dust


func stars() -> ContainerStars:
	return _stars


## Stable sort by rarity, lowest first, the rewards of one picture next to each other inside a rarity (the RSC server's
## order). Non-Dictionary entries are dropped.
static func sort_by_rarity(rewards: Array) -> Array[Dictionary]:
	var sorted: Array[Dictionary] = []
	for entry: Variant in rewards:
		if not (entry is Dictionary):
			continue
		var reward: Dictionary = entry
		var rarity: int = reward_rarity(reward)
		var at: int = sorted.size()
		while at > 0 and reward_rarity(sorted[at - 1]) > rarity:
			at -= 1
		sorted.insert(at, reward)
	# Inside one rarity: a reward that has an identical one earlier in the run moves up beside it.
	var grouped: Array[Dictionary] = []
	var start: int = 0
	while start < sorted.size():
		var end: int = start
		while end < sorted.size() and reward_rarity(sorted[end]) == reward_rarity(sorted[start]):
			end += 1
		var keys: Array[String] = []
		for index: int in range(start, end):
			var key: String = reward_key(sorted[index])
			if not keys.has(key):
				keys.append(key)
		for key: String in keys:
			for index: int in range(start, end):
				if reward_key(sorted[index]) == key:
					grouped.append(sorted[index])
		start = end
	return grouped


## What makes two rewards the same picture (the reference compares the BitmapData of the two presents): kind, item,
## count and the server's English name.
static func reward_key(reward: Dictionary) -> String:
	return "%s|%s|%d|%s" % [str(reward.get("kind", "")), str(reward.get("itemId", "")), int(reward.get("count", 0)),
		GarageFormat.localized(reward.get("name"), "en")]


## The box picture for [param reward_count] rewards: BgOne for one, BgThree for up to five, BgFive above (the dialog's
## select(mode) of the Open 1 / Open 5 / Open 15 button, :140-168).
static func picture_for(reward_count: int) -> int:
	if reward_count > 5:
		return 15
	if reward_count > 1:
		return 5
	return 1


static func rarity_multiplier(rarity: int) -> Vector3:
	return RARITY_MULTIPLIERS[clampi(rarity, 0, RARITY_MULTIPLIERS.size() - 1)]


## The frames a present waits before it comes up (Present.delay × 60).
static func rarity_delay_frames(rarity: int) -> int:
	return RARITY_DELAY_FRAMES[clampi(rarity, 0, RARITY_DELAY_FRAMES.size() - 1)]


static func reward_rarity(reward: Dictionary) -> int:
	var value: Variant = reward.get("rarity", 0)
	if value is int or value is float:
		return clampi(int(value), 0, RARITY_MULTIPLIERS.size() - 1)
	return 0


## The frames from play() to COMPLETE for [param rewards]: the opening, then every present's delay and beat, a switch
## between two different pictures and a multiplier beat for each repeat. Computed from the same rules the state machine
## follows (the check plays a reveal out and compares).
static func total_frames(rewards: Array) -> int:
	var sorted: Array[Dictionary] = sort_by_rarity(rewards)
	if sorted.is_empty():
		return 0
	var frames: int = OPEN_FRAMES + LIGHT_UP_FRAMES
	var index: int = 0
	while true:
		# DELAY ends one frame after the delay, the present then holds PRESENT_FRAMES; a successor of the same picture
		# starts a multiplier beat after PRESENT_DISAPPEAR_FRAMES instead.
		frames += rarity_delay_frames(reward_rarity(sorted[index])) + 1
		var last: bool = index == sorted.size() - 1
		if last:
			return frames + PRESENT_FRAMES
		frames += PRESENT_DISAPPEAR_FRAMES
		while index + 1 < sorted.size() and reward_key(sorted[index + 1]) == reward_key(sorted[index]):
			index += 1
			if index == sorted.size() - 1:
				return frames + MULTIPLIER_FRAMES
			frames += MULTIPLIER_DISAPPEAR_FRAMES
		# A different successor: the switch.
		frames += SWITCH_FRAMES
		index += 1
	return frames


## The reward's picture: GiftView's lookup (`<id>_m0_preview`, `<id>_m0`, `<id>`, `<id>_preview`,
## GiftView.as:239-249) resolved once into the copied art — crystals → effects/crys.png, a supply → its
## inventory picture, a paint → its colormap preview. "" when there is none. A skin (docs/GARAGE_2017_2019_SPEC.md §6.9,
## reward kind "skin", `itemId` the catalog skin id) → its 64 x 64 type icon, the picture the garage shows for it
## everywhere (§5.10).
static func reward_texture_path(reward: Dictionary) -> String:
	var kind: String = str(reward.get("kind", ""))
	var item_id: String = str(reward.get("itemId", ""))
	if not item_id.is_valid_filename():
		return ""
	var path: String = ""
	match kind:
		"crystals":
			path = REWARD_ART_FOLDER + "crystals.png"
		"supply":
			path = REWARD_ART_FOLDER + item_id + ".png"
		"supply_set":
			# "100 of every supply" (2018 container): one picture for the whole set, the Repair Kit's.
			path = REWARD_ART_FOLDER + "repair_kit.png"
		"premium":
			path = REWARD_ART_FOLDER + "premium.png"
		"paint":
			# The TankiVerse paints (PNG) and the folder paints (WebP): one lookup (GarageFormat.paint_preview_path).
			path = GarageFormat.paint_preview_path(item_id)
		"skin":
			var symbol: String = GarageFormat.skin_icon_symbol_of_id(item_id)
			if symbol.is_empty():
				return ""
			path = ClassicSkin.ASSET_ROOT + symbol + ".png"
		_:
			return ""
	return path if ResourceLoader.exists(path) else ""


## The reward's name as the server wrote it ({en, ru}), in [param locale].
static func reward_text(reward: Dictionary, locale: String) -> String:
	var text: String = GarageFormat.localized(reward.get("name"), locale).strip_edges()
	return text if not text.is_empty() else str(reward.get("itemId", ""))


# --- The state machine (LootBoxOpenDialog.onEnterFrame) --------------------------------------------------------------

## startOpeningBox (:131-156): the open box, the light, the dust, the stars and the present go over the closed box.
func _start() -> void:
	_index = 0
	_finished = false
	_frame_count = 0
	_timer = 0
	_box = picture_for(_rewards.size())
	_select_box(_box)
	_colorize(rarity_multiplier(reward_rarity(_rewards[0])))
	_open_layer.modulate.a = 0.0
	_light_layer.modulate.a = 0.0
	_dust.modulate.a = 0.0
	_stars.modulate.a = 0.0
	_present.modulate.a = 0.0
	_close_button.visible = false
	_enter_state(State.OPEN)


## One reference frame. The elapsed time is counted in frames since the last `timer = getTimer()`.
func _flash_frame() -> void:
	_frame_count += 1
	var elapsed: int = _frame_count - _timer
	var current: Dictionary = _rewards[_index]
	var next: Dictionary = _rewards[_index + 1] if _index + 1 < _rewards.size() else {}
	var has_next: bool = not next.is_empty()
	var repeats: int = 1
	var back: int = _index - 1
	while back >= 0 and reward_key(_rewards[back]) == reward_key(current):
		repeats += 1
		back -= 1
	_multiplier_label.modulate.a = 1.0 if repeats > 1 and _state == State.COMPLETE else 0.0
	_set_multiplier_text("x%d" % repeats)
	match _state:
		State.MULTIPLIER:
			_step_multiplier(elapsed, current, next, has_next)
		State.OPEN:
			_step_open(elapsed)
		State.LIGHT_UP:
			_step_light_up(elapsed)
		State.DELAY:
			_step_delay(elapsed, current)
		State.PRESENT:
			_step_present(elapsed, current, next, has_next)
		State.SWITCH:
			_step_switch(elapsed, current, next)
		_:
			pass
	_shine1.rotation_degrees += SHINE_TURN_DEGREES
	_shine2.rotation_degrees -= SHINE_TURN_DEGREES
	_dust.step()
	_stars.step()


func _step_open(elapsed: int) -> void:
	var p: float = float(elapsed) / float(OPEN_FRAMES)
	if p < 1.0:
		_open_layer.modulate.a = p
		return
	_open_layer.modulate.a = 1.0
	_closed_removed = true
	_closed_layer.visible = false
	_timer = _frame_count
	_enter_state(State.LIGHT_UP)


func _step_light_up(elapsed: int) -> void:
	var p: float = float(elapsed) / float(LIGHT_UP_FRAMES)
	if p < 1.0:
		_light_layer.modulate.a = p
		_dust.modulate.a = p
		return
	_light_layer.modulate.a = 1.0
	_dust.modulate.a = 1.0
	_timer = _frame_count
	_enter_state(State.DELAY)


func _step_delay(elapsed: int, current: Dictionary) -> void:
	if elapsed <= rarity_delay_frames(reward_rarity(current)):
		return
	var texture_path: String = reward_texture_path(current)
	_preview.texture = load(texture_path) as Texture2D if not texture_path.is_empty() else null
	if str(current.get("kind", "")) == "shot_effect":
		_preview.texture = ShotEffects.icon(str(current.get("sourceItemId", "")), str(current.get("itemId", "")))
	_preview_attached = true
	_preview.visible = _preview.texture != null
	_label_full = reward_text(current, TranslationServer.get_locale())
	_item_label.text = _label_full
	_item_label.visible = true
	_multiplier_label.visible = true
	_layout_labels()
	_present.modulate.a = 0.0
	_timer = _frame_count
	_enter_state(State.PRESENT)


func _step_present(elapsed: int, current: Dictionary, next: Dictionary, has_next: bool) -> void:
	if elapsed < PRESENT_MIDDLE_FRAMES:
		var p: float = pow(float(elapsed) / float(PRESENT_MIDDLE_FRAMES), 1.0 / 3.0)
		_present.modulate.a = p
		_set_present_scale(0.35 + (0.65 + 0.1) * p)
	elif elapsed < PRESENT_APPEAR_FRAMES:
		_show_shines()
		_dust.modulate.a = 1.0
		_stars.modulate.a = 1.0
		var settle: float = 1.0 - float(elapsed - PRESENT_MIDDLE_FRAMES) / float(PRESENT_APPEAR_FRAMES - PRESENT_MIDDLE_FRAMES)
		_present.modulate.a = 1.0
		_set_present_scale(1.0 + 0.1 * settle)
	elif elapsed < PRESENT_FRAMES:
		_present.modulate.a = 1.0
		_set_present_scale(1.0)
	elif elapsed < PRESENT_DISAPPEAR_FRAMES:
		if has_next:
			if reward_key(current) != reward_key(next):
				_present.modulate.a = 1.0 - float(elapsed - PRESENT_FRAMES) / float(PRESENT_DISAPPEAR_FRAMES - PRESENT_FRAMES)
		else:
			_timer = _frame_count
			_complete()
	else:
		if has_next and reward_key(next) == reward_key(current):
			_enter_state(State.MULTIPLIER)
			_index += 1
		else:
			_enter_state(State.SWITCH)
			_present.modulate.a = 0.0
			_remove_picture()
		_timer = _frame_count


func _step_multiplier(elapsed: int, current: Dictionary, next: Dictionary, has_next: bool) -> void:
	if elapsed < MULTIPLIER_MIDDLE_FRAMES:
		var p: float = pow(float(elapsed) / float(MULTIPLIER_MIDDLE_FRAMES), 1.0 / 3.0)
		_multiplier_label.modulate.a = p
		_set_label_scale(_multiplier_label, 0.35 + (0.65 + 0.1) * p)
	elif elapsed < MULTIPLIER_APPEAR_FRAMES:
		var settle: float = 1.0 - float(elapsed - MULTIPLIER_MIDDLE_FRAMES) / float(MULTIPLIER_APPEAR_FRAMES - MULTIPLIER_MIDDLE_FRAMES)
		_multiplier_label.modulate.a = 1.0
		_set_label_scale(_multiplier_label, 1.0 + 0.1 * settle)
	elif elapsed < MULTIPLIER_FRAMES:
		_multiplier_label.modulate.a = 1.0
		_set_label_scale(_multiplier_label, 1.0)
	elif elapsed < MULTIPLIER_DISAPPEAR_FRAMES:
		if _index < _rewards.size() - 1:
			_multiplier_label.modulate.a = 1.0 - float(elapsed - MULTIPLIER_FRAMES) / float(MULTIPLIER_DISAPPEAR_FRAMES - MULTIPLIER_FRAMES)
		else:
			_timer = _frame_count
			_complete()
	else:
		_multiplier_label.modulate.a = 0.0
		if has_next and reward_key(current) != reward_key(next):
			_remove_picture()
			_item_label.visible = false
			_enter_state(State.SWITCH)
		elif not has_next:
			_complete()
		else:
			_index += 1
		_timer = _frame_count


func _step_switch(elapsed: int, current: Dictionary, next: Dictionary) -> void:
	if elapsed < SWITCH_FRAMES:
		var start_color: Vector3 = rarity_multiplier(reward_rarity(current))
		var end_color: Vector3 = rarity_multiplier(reward_rarity(next))
		_colorize(start_color + (end_color - start_color) * (float(elapsed) / float(SWITCH_FRAMES)))
		return
	_colorize(rarity_multiplier(reward_rarity(next)))
	_index += 1
	_timer = _frame_count
	_enter_state(State.DELAY)


## STATE_COMPLETE: the close button is added (once) and the sequence is announced.
func _complete() -> void:
	if _finished:
		return
	_finished = true
	_enter_state(State.COMPLETE)
	_close_button.visible = true
	sequence_finished.emit()


func _remove_picture() -> void:
	_preview_attached = false
	_preview.visible = false
	_item_label.visible = false


func _enter_state(state: State) -> void:
	_state = state


## The shine sprites join the display list in the middle of the first PRESENT (:292-298).
func _show_shines() -> void:
	_shines_shown = true
	_shine1.visible = true
	_shine2.visible = true


func _set_present_scale(value: float) -> void:
	_present.scale = Vector2(value, value)


func _set_label_scale(label: Label, value: float) -> void:
	label.scale = Vector2(value, value)


## colorize (:359-366): the light layer, the two shines, the dust and the star bitmaps.
func _colorize(multiplier: Vector3) -> void:
	_multiplier = multiplier
	for material: ShaderMaterial in [_light_material, _dust_material, _star_material, _shine_material]:
		material.set_shader_parameter(&"multiplier", multiplier)


## select(mode) (:140-168): one of the three pictures of each layer.
func _select_box(count: int) -> void:
	for layer: Control in [_closed_layer, _open_layer, _light_layer]:
		var children: Array[Node] = layer.get_children()
		for index: int in range(children.size()):
			(children[index] as CanvasItem).visible = index == (0 if count == 1 else (1 if count == 5 else 2))


## The labels are children of the present: the name centred, H / 6 below its middle; "xN" 40 px below that (:268-272).
func _layout_labels() -> void:
	_item_label.reset_size()
	var label_size: Vector2 = _item_label.get_combined_minimum_size()
	_item_label.size = label_size
	_item_label.position = Vector2(-label_size.x / 2.0, WINDOW_SIZE.y / 6.0 + LABEL_GUTTER)
	_position_multiplier()


func _set_multiplier_text(text: String) -> void:
	if _multiplier_label.text == text:
		return
	_multiplier_label.text = text
	_position_multiplier()


func _position_multiplier() -> void:
	_multiplier_label.reset_size()
	var label_size: Vector2 = _multiplier_label.get_combined_minimum_size()
	_multiplier_label.size = label_size
	_multiplier_label.pivot_offset = label_size / 2.0
	_multiplier_label.position = Vector2(-label_size.x / 2.0, WINDOW_SIZE.y / 6.0 + 40.0 + LABEL_GUTTER)


func _reset_view() -> void:
	_state = State.IDLE
	_index = -1
	_frame_count = 0
	_timer = 0
	_preview_attached = false
	_preview.visible = false
	_item_label.visible = false
	_multiplier_label.visible = false
	_multiplier_label.modulate.a = 0.0
	_label_full = ""
	_present.modulate.a = 0.0
	_present.scale = Vector2.ONE
	_present.position = CENTER
	_dust.modulate.a = 0.0
	_stars.modulate.a = 0.0
	_open_layer.modulate.a = 0.0
	_light_layer.modulate.a = 0.0
	_closed_removed = false
	_closed_layer.visible = true
	_shines_shown = false
	_shine1.visible = false
	_shine2.visible = false
	_shine1.rotation_degrees = 0.0
	_shine2.rotation_degrees = 0.0
	_close_button.visible = false
	_select_box(1)
	_colorize(rarity_multiplier(0))


func _refresh_texts() -> void:
	_close_button.text = tr("CONTAINER_CLOSE")
	if _index >= 0 and _index < _rewards.size() and _preview_attached:
		_label_full = reward_text(_rewards[_index], TranslationServer.get_locale())
		_item_label.text = _label_full
		_layout_labels()


static func _make_material(shader: Shader) -> ShaderMaterial:
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter(&"multiplier", Vector3.ONE)
	return material


func _on_close_button_pressed() -> void:
	if not _close_button.visible:
		return
	_playing = false
	dismiss_requested.emit()
