class_name BattleScoreboardRow
extends Control
## StatisticsListRenderer and TableConst geometry from library.swf.
const MISSING_VALUE: String = "—"
const DEFAULT_RANK_ID: String = "recruit"
## The rank icon's box in scoreboard_row.tscn, and the premium icon's place (see bind()).
const RANK_POSITION: Vector2 = Vector2(5, 3)
const RANK_SIZE: Vector2 = Vector2(13, 13)
const PREMIUM_RANK_POSITION: Vector2 = Vector2(2, 1)
var _is_header: bool = false
var _accent: Color = Color.GREEN
var _own: bool = false
var _background: BattleResultStyle
@onready var _ping_label: Label = %PingLabel
@onready var _rank_icon: TextureRect = %RankIcon
@onready var _name_label: Label = %NameLabel
@onready var _kills_label: Label = %KillsLabel
@onready var _deaths_label: Label = %DeathsLabel
@onready var _ratio_label: Label = %RatioLabel
@onready var _score_label: Label = %ScoreLabel

func _ready() -> void:
	# The name is the player's own text and can equal a translation key (a user may be called MODE_TDM); the header
	# caption is translated by _render_header() itself.
	_name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if _is_header:
		_render_header()

func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready() and _is_header:
		_render_header()

func bind_header(accent: Color) -> void:
	_is_header = true
	_accent = accent
	if is_node_ready():
		_render_header()

func bind(entry: Dictionary, is_own: bool, _row_index: int, accent: Color) -> void:
	_is_header = false
	_accent = accent
	_own = is_own
	_background = BattleResultStyle.make("SELECTED" if is_own else "NORMAL", _team_name())
	# Premium account (owner request of 2026-10-25): `SmallRankIcon(rank, isPremium)`, the premium icon 3 px left and 2 px
	# up of where the plain one sits (StatisticsListRenderer.as:121-126: `rankIcon.y -= 2` / `rankIcon.x += 3`).
	var premium: bool = ClassicSkin.is_premium(entry)
	_rank_icon.texture = ClassicSkin.rank_texture(_read_rank_id(entry), true, premium)
	_rank_icon.position = PREMIUM_RANK_POSITION if premium else RANK_POSITION
	_rank_icon.size = _rank_icon.texture.get_size() if premium and _rank_icon.texture != null else RANK_SIZE
	_name_label.text = _read_string(entry, "username")
	_kills_label.text = str(_read_int(entry, "kills", 0))
	_deaths_label.text = str(_read_int(entry, "deaths", 0))
	_ratio_label.text = ratio_text(_read_int(entry, "kills", 0), _read_int(entry, "deaths", 0))
	_score_label.text = str(_read_int(entry, "score", 0)) if entry.has("score") else MISSING_VALUE
	_ping_label.text = str(_read_int(entry, "pingMs", 0))
	_layout()
	queue_redraw()

func _team_name() -> String:
	if _accent.r > _accent.g and _accent.r > _accent.b:
		return "RED"
	return "BLUE" if _accent.b > _accent.g else "GREEN"

func _layout() -> void:
	var team: bool = _team_name() != "GREEN"
	_score_label.visible = team
	_name_label.position = Vector2(15 if _is_header else 19, 0)
	_name_label.size = Vector2(135 if _is_header else 131, 20)
	var x: float = 150.0
	_score_label.position = Vector2(x, 0)
	if team:
		x += 50
	_kills_label.position = Vector2(x, 0)
	_deaths_label.position = Vector2(x + 80, 0)
	_ratio_label.position = Vector2(x + 160, 0)

func _render_header() -> void:
	_background = BattleResultStyle.make("HEADER", _team_name())
	_rank_icon.texture = null
	_name_label.text = tr("BATTLE_SCORE_PLAYER")
	_kills_label.text = tr("BATTLE_SCORE_KILLS")
	_deaths_label.text = tr("BATTLE_SCORE_DEATHS")
	_ratio_label.text = tr("BATTLE_SCORE_RATIO")
	_score_label.text = tr("BATTLE_SCORE_SCORE")
	var color: Color = Color.hex(0x014601ff)
	if _team_name() == "RED":
		color = Color.hex(0x470800ff)
	elif _team_name() == "BLUE":
		color = Color.hex(0x002d46ff)
	for label: Label in [_name_label, _kills_label, _deaths_label, _ratio_label, _score_label]:
		label.add_theme_color_override("font_color", color)
	_layout()
	queue_redraw()

func _draw() -> void:
	if _background != null:
		_background.draw(get_canvas_item(), Rect2(0, 0, size.x, 18))

static func ping_color(ping_ms: int) -> Color:
	return Color.GREEN if ping_ms <= 80 else (Color.YELLOW if ping_ms <= 160 else Color.RED)

static func ratio_text(kills: int, deaths: int) -> String:
	return MISSING_VALUE if deaths <= 0 or kills == 0 else "%.2f" % (float(kills) / deaths)

static func _read_rank_id(entry: Dictionary) -> String:
	var rank_value: Variant = entry.get("rank")
	if rank_value is Dictionary:
		return str(rank_value.get("id", DEFAULT_RANK_ID))
	# PlayerRef.rank is the rank index 1..31 (docs/PROTOCOL.md "PlayerRef"); JSON numbers arrive as float.
	if rank_value is int or rank_value is float:
		return GarageFormat.RANK_IDS[clampi(int(rank_value), 1, GarageFormat.RANK_IDS.size()) - 1]
	return str(rank_value) if rank_value is String else DEFAULT_RANK_ID

static func _read_string(source: Dictionary, key: String) -> String:
	var value: Variant = source.get(key)
	return str(value) if value is String or value is StringName else ""

static func _read_int(source: Dictionary, key: String, fallback: int) -> int:
	var value: Variant = source.get(key)
	if value is int or value is float:
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return fallback
