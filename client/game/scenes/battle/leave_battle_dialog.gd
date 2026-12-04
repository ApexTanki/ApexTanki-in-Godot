class_name LeaveBattleDialog
extends Window
## "Leave the battle?" — the YES / NO alert the original shows before a battle is left from the top
## bar's BATTLES button (client-main PanelModel.as:1520-1545, showBattleSelect while isInBattle).
## The original locks the battle input while it is up (BattleInputLockType.MODAL_DIALOG) and only
## YES leaves (onExitFromBattle); NO unlocks and changes nothing. Here BattleScreen holds the tank
## through its dialog hold (_hold_for_dialog) and leaves on [signal leave_confirmed]; NO, Esc and the
## window's close all just hide the dialog, which hands the battle back.
##
## Texts: the question is the original's own sentence — PanelModel.as:1527 hardcodes it in English,
## so the Russian row of BATTLE_LEAVE_CONFIRM is a translation of ours (ASSUMPTION). YES / NO are
## the original's AlertAnswerYes / AlertAnswerNo (locale/en/Text.as:191-192, locale/ru/Text.as:193-194).

## YES was pressed. Emitted before the dialog hides itself, so the listener has started leaving by
## the time its visibility_changed arrives.
signal leave_confirmed

const POPUP_SIZE := Vector2i(420, 160)


func _ready() -> void:
	ClassicSkin.apply_window($Frame)
	%YesButton.pressed.connect(_on_yes_button_pressed)
	%NoButton.pressed.connect(hide)
	close_requested.connect(hide)
	window_input.connect(_on_window_input)
	_refresh_texts()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_refresh_texts()


## Shows the question centered. Neither button takes the keyboard focus, so a stray Space or Enter
## (fire is Space) answers nothing; only a click answers, and Esc is NO.
func open() -> void:
	_refresh_texts()
	if not is_inside_tree():
		push_warning("LeaveBattleDialog.open() called while the dialog is not inside the scene tree.")
		return
	popup_centered(POPUP_SIZE)


func _refresh_texts() -> void:
	if not is_node_ready():
		return
	%BodyLabel.text = tr("BATTLE_LEAVE_CONFIRM")
	%YesButton.text = tr("COMMON_YES")
	%NoButton.text = tr("COMMON_NO")


func _on_yes_button_pressed() -> void:
	leave_confirmed.emit()
	hide()


func _on_window_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		hide()
