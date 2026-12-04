class_name MapGeometry
extends RefCounted
## What a map draws. A map's props are [MeshInstance3D] nodes under its Geometry group; code that walks them to count,
## measure or build an occluder from them asks here, so the walk (hidden nodes skipped, transforms chained) is one piece.
##
## One record per drawn mesh, a Dictionary with
##   "mesh"      the [Mesh],
##   "xform"     its [Transform3D] in the space of the root passed to [method instances],
##   "shadow"    a [enum GeometryInstance3D.ShadowCastingSetting],
##   "node"      the [MeshInstance3D] it comes from.
## Hidden nodes (and everything under them) are skipped: a hidden bush layer draws nothing.


## Every drawn mesh under [param root], in the order of a depth-first walk. [param root]'s own transform is not part of
## "xform"; the chain below it is. A root that is itself a MeshInstance3D is not looked at, only its children.
static func instances(root: Node) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	_collect(root, Transform3D.IDENTITY, found)
	return found


## How many meshes the map draws under [param root].
static func count(root: Node) -> int:
	return instances(root).size()


## The material surface [param surface] of record [param record] is drawn with (a MeshInstance3D may override its mesh's).
static func material_of(record: Dictionary, surface: int) -> Material:
	return (record["node"] as MeshInstance3D).get_active_material(surface)


static func _collect(node: Node, to_root: Transform3D, found: Array[Dictionary]) -> void:
	for child: Node in node.get_children():
		var spatial: Node3D = child as Node3D
		var here: Transform3D = to_root
		if spatial != null:
			if not spatial.visible:
				continue
			here = to_root * spatial.transform
		var instance: MeshInstance3D = child as MeshInstance3D
		if instance != null and instance.mesh != null:
			found.append({"mesh": instance.mesh, "xform": here, "shadow": instance.cast_shadow, "node": instance})
		_collect(child, here, found)
