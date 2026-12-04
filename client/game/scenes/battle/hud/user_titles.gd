class_name BattleUserTitles
extends Control
## The other tanks' titles (docs/BATTLE_HUD_SPEC.md §6.3; supplies rebuild, owner request of 2026-09-24: TankiVerse parity,
## decision D1) — client-main `alternativa/tanks/display/usertitle/UserTitle.as` configured by
## `logic/test/usertitles/DefaultUserTitlesRender.as`: the reference's only channel through which a player sees another
## tank's supply effects.
##
## Every other tank gets `BIT_LABEL | BIT_EFFECTS`, allies also `BIT_HEALTH` (`configurateTitle`, :102-119): the small
## rank icon and the name in the team's skin colour with a black GlowFilter(0, 0.8, 4, 4, 3) (`updateLabel`, :480-496),
## the ally's health bar (`ProgressBarSkin`, the local bar's art), and the effects row ([BattleEffectIndicators]). The
## texture geometry is the reference's (`setupTexture` / `setupComponents`, :348-440); the title's bottom edge sits on
## the anchor point, centred (Sprite3D `originY = 1`, :91-94), at constant pixel size (`perspectiveScale = false`).
##
## Visibility (`updateTitle`, :31-72): a tank at zero health hides; an enemy shows once the camera is closer than 70 m
## (7000) and hides from 70.5 m (7050) or when no visibility point of it is in line of sight from the camera; an ally
## always shows. A title fades at 0.002 alpha per ms (`updateVisibility`, UserTitle.as:537-563). In a deathmatch there
## are no allies (`isSameTeam` needs a team, :73-76).
##
## Rows come from [BattleScreen] every frame ([method update_titles]); effects from the `battle.effect.*` messages
## ([method show_effect] / [method hide_effect]). A mouse never reaches this node (mouse_filter IGNORE); the admin spectator's click on a
## plate is resolved by [method player_at] (owner request of 2026-10-06), and a spectator's plates have no distance limit
## ([method set_spectator_mode]): the whole map's players can be watched and clicked.
##
## Protection modules (owner request of 2026-10-25; 2018 `UserTitle.setResistance`): an ENEMY's title shows the 16-px
## resistance icons of the modules it fights with (the row's `resistances`, [ResistanceModules]) right of its name; an ally's
## title shows none.

## `titleShowDistance` / `titleHideDistance` (DefaultUserTitlesRender.as:22-23), 7000 / 7050 cm.
const SHOW_DISTANCE_M: float = 70.0
const HIDE_DISTANCE_M: float = 70.5
## `ALPHA_SPEED` (UserTitle.as:50), alpha per ms.
const ALPHA_SPEED: float = 0.002
## UserTitle.as:30-42.
const RANK_ICON_SIZE: int = 13
const LABEL_HEIGHT: int = 13
const RANK_ICON_OFFSET_Y: int = 3
const LABEL_SPACING: int = -3
const HEALTH_BAR_SPACING_Y: int = 2
const EFFECTS_SPACING_Y: int = 4
const EFFECTS_ICON_SIZE: int = 16
const EFFECTS_SPACING_X: int = 4
const BAR_WIDTH: int = 100
const BAR_HEIGHT: int = 8
const TEXTURE_MARGIN: int = 3
## `setupTexture` reserves room for four indicators (:380-393).
const NUM_EFFECTS: int = 4
## The label: controls/Label.as (MyriadPro 12, the 2 px TextField gutter) — the action feed's constants.
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const TEXT_GUTTER: float = 2.0
## `forms/ranks/SmallRankIcon` art (DefaultRanksBitmaps small ranks 1..31), as the action feed draws it.
const RANK_ICON_SYMBOL: String = "forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d"
const RANK_COUNT: int = 31
## `label.textColor = skin.color` (UserTitle.as:492): ProgressBarSkin COLOR_DM 4964125, COLOR_TEAM_RED 15741974,
## COLOR_TEAM_BLUE 4691967.
const LABEL_COLORS: Dictionary[String, int] = {"Dm": 4964125, "Red": 15741974, "Blue": 4691967}
## `GlowFilter(0, 0.8, 4, 4, 3)` (UserTitle.as:45) through the project's Flash glow shader.
const GLOW_SHADER: Shader = preload("res://scenes/battle/hud/flash_glow.gdshader")
const GLOW_COLOR: Color = Color(0.0, 0.0, 0.0, 0.8)
const GLOW_BLUR: Vector2 = Vector2(4.0, 4.0)
const GLOW_STRENGTH: float = 3.0
## The resistance icons (2018 `UserTitle.setResistance`): 16 x 16, 1 px apart, 3 px right of the name, centred on the label.
const RESISTANCE_ICON_SIZE: int = 16
const RESISTANCE_ICON_SPACING: int = 1
const RESISTANCE_GAP: int = 3


## One tank's title: the texture of UserTitle, as a Control whose origin is the texture's top-left.
class TitleView:
	extends Control
	var player_id: String = ""
	var label_text: String = ""
	var rank: int = 0
	## Premium account (owner request of 2026-10-25): the PremiumRankBitmaps small icon instead of the plain one.
	var premium: bool = false
	var art: String = "Dm"
	var ally: bool = false
	var health_ratio: float = 1.0
	## The module ids whose resistance icons the title shows (an enemy's only; [] for an ally).
	var resistances: PackedStringArray = PackedStringArray()
	var _resistance_icons: Array[Texture2D] = []
	var _resistance_x: int = 0
	var _resistance_y: int = 0
	## UserTitle's `hidden` (the target state) and the sprite's alpha / visibility.
	var title_hidden: bool = true
	var alpha: float = 0.0
	var texture_size: Vector2i = Vector2i.ZERO
	var health_top: int = 0
	var effects: BattleEffectIndicators = null
	var glow_group: CanvasGroup = null
	var rank_icon: TextureRect = null
	var name_label: Label = null
	var on_screen: bool = false
	var seen_update: int = -1

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		modulate.a = 0.0
		visible = false
		glow_group = CanvasGroup.new()
		var glow: ShaderMaterial = ShaderMaterial.new()
		glow.shader = GLOW_SHADER
		glow.set_shader_parameter("glow_color", GLOW_COLOR)
		glow.set_shader_parameter("blur", GLOW_BLUR)
		glow.set_shader_parameter("strength", GLOW_STRENGTH)
		glow_group.material = glow
		add_child(glow_group)
		rank_icon = TextureRect.new()
		rank_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		glow_group.add_child(rank_icon)
		name_label = Label.new()
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		name_label.add_theme_font_override("font", FONT)
		name_label.add_theme_font_size_override("font_size", FONT_SIZE)
		name_label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		glow_group.add_child(name_label)
		effects = BattleEffectIndicators.new()
		add_child(effects)

	## `setLabelText` / `setRank` / `setTeamType` / `setConfiguration` (:125-183): re-lays the texture on a change.
	## [param p_resistances]: the module ids of the tank's loadout (drawn for an enemy only).
	func configure(p_label: String, p_rank: int, p_art: String, p_ally: bool, p_premium: bool = false,
			p_resistances: PackedStringArray = PackedStringArray()) -> void:
		var shown: PackedStringArray = PackedStringArray() if p_ally else p_resistances
		if p_label == label_text and p_rank == rank and p_art == art and p_ally == ally and p_premium == premium \
				and shown == resistances and texture_size != Vector2i.ZERO:
			return
		resistances = shown
		label_text = p_label
		rank = p_rank
		premium = p_premium
		art = p_art
		ally = p_ally
		_layout()

	## `setupTexture` + `setupComponents` + `updateLabel` (UserTitle.as:348-440, :480-496).
	func _layout() -> void:
		var text_width: int = int(ceilf(FONT.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x))
		var label_width: int = RANK_ICON_SIZE + LABEL_SPACING + text_width
		# The resistance icons after the name (a module whose icon is not in the project is left out).
		_resistance_icons.clear()
		for module_id: String in resistances:
			var resistance_icon: Texture2D = ResistanceModules.module_icon(module_id)
			if resistance_icon != null:
				_resistance_icons.append(resistance_icon)
		var icons_width: int = 0
		if not _resistance_icons.is_empty():
			icons_width = RESISTANCE_GAP + _resistance_icons.size() * RESISTANCE_ICON_SIZE \
				+ (_resistance_icons.size() - 1) * RESISTANCE_ICON_SPACING
		label_width += icons_width
		var width: int = label_width
		var height: int = LABEL_HEIGHT
		if ally:
			width = maxi(width, BAR_WIDTH)
			height += HEALTH_BAR_SPACING_Y + BAR_HEIGHT
		var effects_width: int = NUM_EFFECTS * EFFECTS_ICON_SIZE + (NUM_EFFECTS - 1) * EFFECTS_SPACING_X
		width = maxi(width, effects_width)
		height += EFFECTS_SPACING_Y + EFFECTS_ICON_SIZE
		width += 2 * TEXTURE_MARGIN
		height += 2 * TEXTURE_MARGIN
		texture_size = Vector2i(width, height)
		size = Vector2(texture_size)
		var top: int = TEXTURE_MARGIN + LABEL_HEIGHT
		if ally:
			top += HEALTH_BAR_SPACING_Y
			health_top = top
			top += BAR_HEIGHT
		top += EFFECTS_SPACING_Y
		effects.texture_width = width
		effects.row_y = top
		# updateLabel: the icon at (left, margin + 3), the text field at (left + 13 − 3, margin).
		var left: int = (width - label_width) >> 1
		var icon: Texture2D = null
		if rank >= 1:
			icon = ClassicSkin.small_rank_texture(clampi(rank, 1, RANK_COUNT), premium)
		rank_icon.texture = icon
		# A premium icon (18 px) 2 px left and up of the plain one (12 px), as the kill feed places it.
		rank_icon.position = Vector2(left, TEXTURE_MARGIN + RANK_ICON_OFFSET_Y) \
				+ (BattleActionFeed.PREMIUM_RANK_SHIFT if premium and icon != null else Vector2.ZERO)
		rank_icon.size = icon.get_size() if icon != null else Vector2.ZERO
		name_label.text = label_text
		name_label.add_theme_color_override("font_color", Color.hex(int(LABEL_COLORS.get(art, LABEL_COLORS["Dm"])) * 256 + 255))
		name_label.position = Vector2(left + RANK_ICON_SIZE + LABEL_SPACING, TEXTURE_MARGIN) + Vector2(TEXT_GUTTER, TEXT_GUTTER)
		name_label.reset_size()
		# Centred on the rank icon's middle line, right after the name.
		_resistance_x = left + label_width - icons_width + RESISTANCE_GAP
		_resistance_y = TEXTURE_MARGIN + RANK_ICON_OFFSET_Y - ((RESISTANCE_ICON_SIZE - 12) >> 1)
		queue_redraw()

	func set_health_ratio(ratio: float) -> void:
		var clamped: float = clampf(ratio, 0.0, 1.0)
		if int(100 * clamped) != int(100 * health_ratio):
			health_ratio = clamped
			if ally:
				queue_redraw()
		else:
			health_ratio = clamped

	func _draw() -> void:
		for index: int in _resistance_icons.size():
			var x: int = _resistance_x + index * (RESISTANCE_ICON_SIZE + RESISTANCE_ICON_SPACING)
			draw_texture_rect(_resistance_icons[index], Rect2(x, _resistance_y, RESISTANCE_ICON_SIZE, RESISTANCE_ICON_SIZE), false)
		if ally:
			BattleHealthBars.draw_health_bar(self, Vector2((texture_size.x - BAR_WIDTH) >> 1, health_top), health_ratio,
				art)

	## `updateVisibility(delta)` (:537-563).
	func step_alpha(delta_ms: int) -> void:
		if title_hidden:
			if alpha > 0.0:
				alpha -= ALPHA_SPEED * float(delta_ms)
				if alpha <= 0.0:
					alpha = 0.0
		else:
			if alpha < 1.0:
				alpha = minf(alpha + ALPHA_SPEED * float(delta_ms), 1.0)
		modulate.a = alpha


## player id → TitleView.
var _titles: Dictionary = {}
## The admin spectator: every living tank's plate shows whatever the distance (an enemy's is otherwise limited to 70 m).
var _spectator_mode: bool = false
## The next title node's number ([method _title_of]).
var _title_serial: int = 0
var _time_source: Callable = Callable(Time, "get_ticks_msec")
var _last_time: int = -1
## Stamp existing titles instead of allocating a set of player IDs every rendered frame.
var _update_serial: int = 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## The clock the titles' fade and indicators read, in ms (tools).
func set_time_source(source: Callable) -> void:
	if not source.is_valid():
		return
	_time_source = source
	_last_time = -1
	for title: TitleView in _titles.values():
		title.effects.set_time_source(source)


## One frame of every title (DefaultUserTitlesRender.updateTitle + UserTitle.update). [param rows]: one per other tank —
## `{ id, name, rank: int (1..31), premium: bool (optional; premium account, 2026-10-25), resistances: PackedStringArray (optional; the
## module ids of the loadout, 2026-10-25), team, anchor: Vector3 (the
## title's bottom-centre point), position: Vector3 (body
## centre), health, max_health, alive: bool, los: bool }`. [param local_team] is the local player's team ("" in a
## deathmatch). A player with no row this frame is not drawn (its effects are kept; a player who LEFT goes through
## [method forget]).
func update_titles(camera: Camera3D, local_team: String, rows: Array[Dictionary]) -> void:
	var now: int = _now()
	var delta: int = 0 if _last_time < 0 else maxi(now - _last_time, 0)
	_last_time = now
	_update_serial += 1
	for row: Dictionary in rows:
		var player_id: String = str(row.get("id", ""))
		if player_id.is_empty():
			continue
		var title: TitleView = _title_of(player_id, true)
		title.seen_update = _update_serial
		var team: String = str(row.get("team", ""))
		var ally: bool = _is_same_team(local_team, team)
		title.configure(str(row.get("name", "")), int(row.get("rank", 0)), BattleHealthBars.team_art(team), ally,
			ClassicSkin.is_premium(row), _row_resistances(row))
		var max_health: float = float(row.get("max_health", 0.0))
		var health: float = float(row.get("health", 0.0))
		title.set_health_ratio(health / max_health if max_health > 0.0 else 0.0)
		# DefaultUserTitlesRender.updateTitle (:31-72).
		if health <= 0.0 or not bool(row.get("alive", true)):
			title.title_hidden = true
		elif _spectator_mode:
			title.title_hidden = false
		elif not ally:
			var body: Vector3 = row.get("position", Vector3.ZERO)
			var distance_squared: float = body.distance_squared_to(camera.global_position) if camera != null else INF
			if distance_squared >= HIDE_DISTANCE_M * HIDE_DISTANCE_M or not bool(row.get("los", true)):
				title.title_hidden = true
			elif distance_squared < SHOW_DISTANCE_M * SHOW_DISTANCE_M:
				title.title_hidden = false
		else:
			title.title_hidden = false
		title.step_alpha(delta)
		_place(title, camera, row.get("anchor", Vector3.ZERO))
	for player_id: Variant in _titles:
		var absent: TitleView = _titles[player_id]
		if absent.seen_update != _update_serial:
			absent.on_screen = false
			absent.visible = false


## The admin spectator's plates: no distance limit (`titleShowDistance` is the player's, not the spectator's — owner request of 2026-10-06).
func set_spectator_mode(on: bool) -> void:
	_spectator_mode = on


## The id of the player whose plate is under [param position] (screen pixels of this control's viewport), "" for none: only a
## plate that is on screen and shows (alpha above a third) counts; where two overlap the lower one, the nearer tank's, wins.
func player_at(position: Vector2) -> String:
	var found: String = ""
	var found_bottom: float = -INF
	for title: TitleView in _titles.values():
		if not title.on_screen or not title.visible or title.alpha < 0.34:
			continue
		var area: Rect2 = Rect2(title.position, Vector2(title.texture_size))
		if area.has_point(position) and area.end.y > found_bottom:
			found = title.player_id
			found_bottom = area.end.y
	return found


## A tank's effect started or was replaced (`TankModel.effectStarted` → `showIndicator`).
func show_effect(player_id: String, effect_id: String, duration_ms: int) -> void:
	if player_id.is_empty():
		return
	_title_of(player_id, true).effects.show_effect(effect_id, duration_ms)


## A tank's effect ended (`hideIndicator`).
func hide_effect(player_id: String, effect_id: String) -> void:
	var title: TitleView = _title_of(player_id, false)
	if title != null:
		title.effects.hide_effect(effect_id)


## That tank was killed (`title.hideIndicators()`, TankModel.as:816, :848).
func hide_effects(player_id: String) -> void:
	var title: TitleView = _title_of(player_id, false)
	if title != null:
		title.effects.hide_all()


## The battle finished: every tank's indicators (BattlefieldModel.as:526-531).
func hide_all_effects() -> void:
	for title: TitleView in _titles.values():
		title.effects.hide_all()


## [param player_id] left the battle: its title goes, indicators and all. The reference's UserTitle belongs to the Tank
## and is destroyed with it (client-main vehicles/tanks/Tank.as `_title`), and the server drops a leaver's effects
## silently (no `battle.effect.ended`, SUPPLIES_SPEC §3.8), so a player who rejoins must not get the old indicators
## back. BattleScreen calls it (through [method forget_absent]) when the roster drops the player; a player merely
## without a row keeps its title.
func forget(player_id: String) -> void:
	var title: TitleView = _title_of(player_id, false)
	if title == null:
		return
	_titles.erase(player_id)
	# Out of the tree at once, so a title made for the same id this frame never meets it.
	remove_child(title)
	title.queue_free()


## [method forget] for every player that is not a key of [param roster] (the other players still in the battle).
func forget_absent(roster: Dictionary) -> void:
	# keys() is a copy, so forgetting inside the loop is safe.
	for player_id: Variant in _titles.keys():
		if not roster.has(player_id):
			forget(str(player_id))


## Drops every title (the battle screen is left / re-seeded).
func clear() -> void:
	for title: TitleView in _titles.values():
		title.queue_free()
	_titles.clear()
	_last_time = -1


## What [param player_id]'s title shows (tools): `{ exists, visible, hidden, alpha, label, rank, team, ally,
## health_visible, health_ratio, texture_size: Vector2i, position: Vector2, effects: Array[Dictionary] }`.
func title_state(player_id: String) -> Dictionary:
	var title: TitleView = _title_of(player_id, false)
	if title == null:
		return {"exists": false, "visible": false, "alpha": 0.0, "effects": []}
	return {
		"exists": true,
		"visible": title.visible and title.alpha > 0.0,
		"hidden": title.title_hidden,
		"alpha": title.alpha,
		"label": title.label_text,
		"rank": title.rank,
		"premium": title.premium,
		"resistances": title.resistances,
		"team": title.art,
		"ally": title.ally,
		"health_visible": title.ally,
		"health_ratio": title.health_ratio,
		"texture_size": title.texture_size,
		"position": title.position,
		"effects": title.effects.row_state(),
	}


## The row's `resistances` (module ids, a PackedStringArray from the battle screen; [] without one).
static func _row_resistances(row: Dictionary) -> PackedStringArray:
	var value: Variant = row.get("resistances")
	return value if value is PackedStringArray else PackedStringArray()


## `isSameTeam(local, other)` (DefaultUserTitlesRender.as:73-76): only a real team matches.
static func _is_same_team(local_team: String, team: String) -> bool:
	return not local_team.is_empty() and local_team == team


## The Sprite3D at [param anchor] with `originY = 1`: bottom-centre on the projected point, whole pixels.
func _place(title: TitleView, camera: Camera3D, anchor: Vector3) -> void:
	if camera == null or camera.is_position_behind(anchor):
		title.on_screen = false
		title.visible = false
		return
	title.on_screen = true
	title.visible = title.alpha > 0.0
	var projected: Vector2 = camera.unproject_position(anchor)
	title.position = (projected - Vector2(float(title.texture_size.x) * 0.5, float(title.texture_size.y))).round()


func _title_of(player_id: String, create: bool) -> TitleView:
	if _titles.has(player_id):
		return _titles[player_id]
	if not create:
		return null
	var title: TitleView = TitleView.new()
	title.player_id = player_id
	# A serial, not the table size: after a [method forget] the size would repeat a live title's name.
	title.name = "Title_%d" % _title_serial
	_title_serial += 1
	title.effects.set_time_source(_time_source)
	add_child(title)
	_titles[player_id] = title
	return title


func _now() -> int:
	return int(_time_source.call())
