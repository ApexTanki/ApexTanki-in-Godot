class_name UiFx
extends Node
## Global, data-free presentation effect: every screen added to the ScreenContainer fades in
## (canvas-item alpha only; the 3D world renders in the root viewport and is not affected).
## Screens are discovered through SceneTree.node_added, so no scene has to know this node exists.

const FADE_SECONDS: float = 0.28

## Node whose direct children are the screens (main.gd assigns %ScreenContainer before the first screen).
var screen_container: Node = null


func _ready() -> void:
	get_tree().node_added.connect(_on_tree_node_added)


func _on_tree_node_added(node: Node) -> void:
	if node is CanvasItem and screen_container != null and node.get_parent() == screen_container:
		_fade_in(node as CanvasItem)


func _fade_in(screen: CanvasItem) -> void:
	var color: Color = screen.modulate
	color.a = 0.0
	screen.modulate = color
	var tween: Tween = screen.create_tween()
	tween.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_SINE)
	tween.tween_property(screen, "modulate:a", 1.0, FADE_SECONDS)
