class_name WeaponField
extends Node3D
## Where one battle's weapon effects live (docs/WEAPONS_SPEC.md §2.8): muzzle flashes, explosions,
## decals, tracers and the sounds that go with them.
##
## Effects are world-space and outlive the shot that made them, so none of them may hang under
## %TurretRoot — a turret that keeps turning would drag a finished explosion around with it. They
## hang here instead, one node beside the map, exactly the way BonusField owns its crates
## (client/game/scenes/battle/bonuses/bonus_field.gd).
##
## The original has no such node: `BattlefieldModel` adds every effect to a global list and an object
## pool hands the instances out (models/battlefield/BattlefieldModel.as). The pool is deliberately not
## ported — most of its effects never call `storeInPool()` in `destroy()`, so it leaks, and at eleven
## weapons' worth of one-shot sprites Godot does not need one.
##
## [method for_node] means a weapon never has to be told where its effects go, and a dev tool that
## builds a tank with no battle screen still gets working effects: the field makes itself.

## The group every field joins, so [method for_node] can find one that a battle screen installed.
const GROUP: StringName = &"weapon_field"
## The node name a self-made field takes, so a scene tree dump reads the same in a tool as in a
## battle.
const NODE_NAME: StringName = &"WeaponField"

## One field per SceneTree, keyed by the tree's instance id. A static cache and not a singleton
## because the dev tools build and tear down several trees in one process, and an autoload would
## make every one of them share a field (and outlive the battle).
static var _fields: Dictionary = {}


func _ready() -> void:
	add_to_group(GROUP)
	_sync_effect_fog()


## Every frame, the battle's fog for the weapon effects (docs/WEAPONS_SPEC.md §4.3): they draw the reference's own fog
## through effect_colour.gdshaderinc instead of Godot's, and the Environment's fog is rewritten by the map
## (MapEnvironment.apply), the player's Fog row and the weather at any moment — a blizzard every frame.
## EffectMaterial.sync_fog writes the globals only when a value changed.
func _process(_delta: float) -> void:
	_sync_effect_fog()


func _sync_effect_fog() -> void:
	var world: World3D = get_viewport().find_world_3d() if is_inside_tree() else null
	EffectMaterial.sync_fog(world.environment if world != null else null)


## The field [param node] should put its effects in: the one its battle screen installed, the one a
## previous call made, or a fresh one parented to the scene root. Null only when [param node] is not
## in a tree at all — a caller then falls back to its own parent, which is what [Weapon] does.
static func for_node(node: Node) -> WeaponField:
	if node == null or not node.is_inside_tree():
		return null
	var tree: SceneTree = node.get_tree()
	if tree == null:
		return null
	var key: int = tree.get_instance_id()
	var cached: WeaponField = _fields.get(key, null) as WeaponField
	if is_instance_valid(cached):
		return cached
	for member: Node in tree.get_nodes_in_group(GROUP):
		var found: WeaponField = member as WeaponField
		if found != null:
			_fields[key] = found
			return found
	var field: WeaponField = WeaponField.new()
	field.name = NODE_NAME
	var host: Node = tree.current_scene if tree.current_scene != null else tree.root
	# Deferred, because a weapon is built inside PlayerTank.setup() and the scene root may be busy
	# adding its own children at that moment. The field is returned already: effects parented to it
	# now simply enter the tree with it.
	host.add_child.call_deferred(field)
	_fields[key] = field
	return field


## Adds [param effect] to the field and puts it on the weapon visual layer, so an UPDATE_ONCE
## reflection probe cannot bake a muzzle flash into the map and a drop zone's ground icon is not
## painted onto an explosion standing over it (GraphicsSettings.WEAPON_VISUAL_LAYER).
func add_effect(effect: Node3D) -> void:
	if effect == null:
		return
	add_child(effect)
	_stamp_layer(effect)


## The camera the effects billboard toward: the battle's own, whichever is current.
func active_camera() -> Camera3D:
	if not is_inside_tree():
		return null
	return get_viewport().get_camera_3d()


## How many effects are alive right now. The weapon check reads it to prove a burst of shots leaves
## nothing behind (docs/WEAPONS_SPEC.md §7).
func effect_count() -> int:
	return get_child_count()


## Drops everything still playing — leaving a battle, or a dev tool moving on to its next case.
func clear_effects() -> void:
	for child: Node in get_children():
		child.queue_free()


## [method clear_effects] on the field of [param node]'s tree, if one exists — never makes one. The battle screen
## calls it as it leaves (perf pass, research perf.md C2): a self-made field hangs under the scene root and outlives the
## battle, and the baseline soak found 34 of its nodes, 10 of them craters, still there after every battle was left.
static func clear_for_node(node: Node) -> void:
	if node == null or not node.is_inside_tree():
		return
	var tree: SceneTree = node.get_tree()
	var cached: WeaponField = _fields.get(tree.get_instance_id(), null) as WeaponField
	if is_instance_valid(cached):
		cached.clear_effects()
	for member: Node in tree.get_nodes_in_group(GROUP):
		var found: WeaponField = member as WeaponField
		if found != null and found != cached:
			found.clear_effects()


## GraphicsSettings.WEAPON_VISUAL_LAYER over [param root] and everything under it, the same walk
## PlayerTank does for its own model (`_apply_visual_layer`).
static func _stamp_layer(root: Node3D) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var instance: VisualInstance3D = node as VisualInstance3D
		if instance != null:
			instance.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
		for child: Node in node.get_children():
			stack.append(child)
