class_name BattleHealthBars
extends Control
## Native tank-overhead bars from UserTitle/ProgressBar.as: bar width100, shadow8,
## two-pixel tips, four-pixel fill and weapon origin7 pixels below health.
##
## Supplies rebuild (docs/BATTLE_HUD_SPEC.md §6.2; owner request of 2026-09-24: TankiVerse parity): the local title's
## effects row. The reference's local title is `BIT_HEALTH | BIT_WEAPON | BIT_EFFECTS` (TankModel.as:1152-1158): a
## 106-px texture (the 100-px bar plus the 3-px margins, UserTitle.setupTexture :348-409) with the health bar at (3, 3),
## the weapon bar at (3, 10) and the effects row at y 22 (`setupComponents`, :410-440) — 19 px below the health bar's
## top. This node's origin is the health bar's (3, 3) (battle.gd places it), so the row ([BattleEffectIndicators]) sits
## at (−3, −3) and uses the reference's own centring formula with textureW = 106: nothing had to be assumed (A9 not
## needed).
const PREFIX: String = "alternativa.tanks.display.usertitle.ProgressBarSkin_"
const HEALTH_COLOR: Color = Color8(75, 191, 29)
## `ProgressBarSkin` colours (ProgressBarSkin.as COLOR_*): DM 4964125 / 2448911, blue 4691967 / 2181375, red 15741974 /
## 10556937, weapon 14207247 / 7758340.
const SKIN_COLORS: Dictionary[String, Array] = {
	"Dm": [4964125, 2448911],
	"Red": [15741974, 10556937],
	"Blue": [4691967, 2181375],
}
const WEAPON_COLORS: Array[int] = [14207247, 7758340]
## The local title's texture (UserTitle.setupTexture for HEALTH | WEAPON | EFFECTS): 100 + 2 × 3 px wide.
const LOCAL_TEXTURE_WIDTH: int = 106
## `effectIndicatorsY` of the local title: 3 + 8 + (−1 + 8) + 4 (UserTitle.setupComponents :410-440).
const LOCAL_EFFECTS_Y: int = 22
## The health bar's position in the title texture (`left = (106 − 100) >> 1`, `top = TEXTURE_MARGIN`).
const BAR_ORIGIN_IN_TEXTURE: Vector2i = Vector2i(3, 3)

var _health_ratio: float = 0.0
var _reload_ratio: float = 1.0
var _team: String = "Dm"
var _effect_row: BattleEffectIndicators = null


func _ready() -> void:
	_effect_row = BattleEffectIndicators.new()
	_effect_row.name = "EffectRow"
	_effect_row.position = -Vector2(BAR_ORIGIN_IN_TEXTURE)
	_effect_row.texture_width = LOCAL_TEXTURE_WIDTH
	_effect_row.row_y = LOCAL_EFFECTS_Y
	add_child(_effect_row)


## The setters redraw only when what [method _draw] paints changes (perf pass, research perf.md C6): BattleScreen sets
## the reload every frame, and the bars are drawn from whole pixels — `int(100 * ratio)` of each bar and the team's
## art — so a ratio that stays on the same pixel column draws the same bars.
func set_health(current: float, maximum: float) -> void:
	var ratio: float = clampf(current / maximum, 0.0, 1.0) if maximum > 0.0 else 0.0
	var changed: bool = _bar_width(ratio) != _bar_width(_health_ratio)
	_health_ratio = ratio
	if changed:
		queue_redraw()

func set_reload(ratio: float) -> void:
	var clamped: float = clampf(ratio, 0.0, 1.0)
	var changed: bool = _bar_width(clamped) != _bar_width(_reload_ratio)
	_reload_ratio = clamped
	if changed:
		queue_redraw()

func set_team(team: String) -> void:
	var art: String = team_art(team)
	if art == _team:
		return
	_team = art
	queue_redraw()


# --- Effects row (SUPPLIES_DESIGN §5.2, §6.4) ------------------------------------------------------------------------


## The local tank's effect started or was replaced (`TankModel.effectStarted` → `title.showIndicator`, :1013-1033).
func show_effect(effect_id: String, duration_ms: int) -> void:
	if _effect_row != null:
		_effect_row.show_effect(effect_id, duration_ms)


## The local tank's effect ended (`title.hideIndicator`): the indicator blinks out and the row re-packs.
func hide_effect(effect_id: String) -> void:
	if _effect_row != null:
		_effect_row.hide_effect(effect_id)


## Every indicator blinks out (`title.hideIndicators()` on the kill, TankModel.as:816, :848; at the finish,
## BattlefieldModel.as:526-531).
func hide_all_effects() -> void:
	if _effect_row != null:
		_effect_row.hide_all()


## The row as drawn (tools): [method BattleEffectIndicators.row_state] plus each icon's position relative to this node
## (`bars_x`, `bars_y`).
func effect_row_state() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if _effect_row == null:
		return result
	for entry: Dictionary in _effect_row.row_state():
		var copy: Dictionary = entry.duplicate()
		copy["bars_x"] = int(entry.get("x", 0)) - BAR_ORIGIN_IN_TEXTURE.x
		copy["bars_y"] = int(entry.get("y", 0)) - BAR_ORIGIN_IN_TEXTURE.y
		result.append(copy)
	return result


func get_effect_row() -> BattleEffectIndicators:
	return _effect_row


# --- Drawing -------------------------------------------------------------------------------------------------------


## The filled width in pixels [method _draw_bar] paints for [param ratio].
static func _bar_width(ratio: float) -> int:
	return int(100 * ratio)

static func health_color(_ratio: float) -> Color:
	return HEALTH_COLOR

## The ProgressBarSkin art name of a team: "Red", "Blue", or "Dm" for no team (UserTitle.setTeamType, :134-158).
static func team_art(team: String) -> String:
	return "Red" if team == "red" else ("Blue" if team == "blue" else "Dm")

func _draw() -> void:
	draw_health_bar(self, Vector2.ZERO, _health_ratio, _team)
	draw_progress_bar(self, Vector2(0, 7), _reload_ratio, "weaponLeft", "weaponRight", "weaponLeftBg", "weaponRightBg",
		WEAPON_COLORS[0], WEAPON_COLORS[1])


## One health bar (`ProgressBar.draw` with the team's skin) on [param canvas] at [param at] — the local bars and the
## allies' remote titles ([BattleUserTitles]) share it.
static func draw_health_bar(canvas: CanvasItem, at: Vector2, ratio: float, art: String) -> void:
	var colors: Array = SKIN_COLORS.get(art, SKIN_COLORS["Dm"])
	draw_progress_bar(canvas, at, ratio, "hpLeft" + art, "hpRight" + art, "hpLeftBg" + art, "hpRightBg" + art,
		int(colors[0]), int(colors[1]))


static func draw_progress_bar(canvas: CanvasItem, at: Vector2, ratio: float, left: String, right: String, left_bg: String,
		right_bg: String, fill: int, background: int) -> void:
	var x: float = at.x
	var y: float = at.y
	_bitmap(canvas, "barShadowLeft", Rect2(x, y, 4, 8))
	_bitmap(canvas, "barShadow", Rect2(x + 4, y, 96, 8))
	_bitmap(canvas, "barShadowRight", Rect2(x + 100, y, 4, 8))
	_bitmap(canvas, left_bg, Rect2(x + 2, y + 2, 2, 4))
	canvas.draw_rect(Rect2(x + 4, y + 2, 96, 4), Color.hex(background * 256 + 255))
	_bitmap(canvas, right_bg, Rect2(x + 100, y + 2, 2, 4))
	var width: int = _bar_width(ratio)
	if width < 2:
		return
	_bitmap(canvas, left, Rect2(x + 2, y + 2, 2, 4))
	if width > 2:
		canvas.draw_rect(Rect2(x + 4, y + 2, mini(width, 98) - 2, 4), Color.hex(fill * 256 + 255))
	if width == 100:
		_bitmap(canvas, right, Rect2(x + 100, y + 2, 2, 4))

static func _bitmap(canvas: CanvasItem, symbol: String, rect: Rect2) -> void:
	var texture: Texture2D = ClassicSkin.texture(PREFIX + symbol + "Cls")
	if texture != null:
		canvas.draw_texture_rect(texture, rect, false)
