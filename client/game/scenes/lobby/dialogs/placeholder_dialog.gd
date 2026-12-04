class_name PlaceholderDialog
extends Window
## "Coming soon" dialog (UI_SPEC "PlaceholderDialog").
##
## Used by the lobby shell for features that are stated placeholders (Shop, Missions,
## Friends, Clan). The caller passes an already translated title; body text and the OK
## button are translated here and refreshed when the locale changes.

const POPUP_SIZE := Vector2i(420, 160)


func _ready() -> void:
	ClassicSkin.apply_window($Frame)
	%CloseButton.pressed.connect(hide)
	close_requested.connect(hide)
	window_input.connect(_on_window_input)
	_refresh_texts()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_refresh_texts()


## Shows the dialog centered with [param title_text] as its title (pass tr("KEY") output).
func open(title_text: String) -> void:
	title = title_text
	_refresh_texts()
	if not is_inside_tree():
		push_warning("PlaceholderDialog.open() called while the dialog is not inside the scene tree.")
		return
	popup_centered(POPUP_SIZE)


func _refresh_texts() -> void:
	if not is_node_ready():
		return
	%TitleLabel.text = title
	%BodyLabel.text = tr("COMING_SOON")
	%CloseButton.text = tr("COMMON_OK")


func _on_window_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		hide()
