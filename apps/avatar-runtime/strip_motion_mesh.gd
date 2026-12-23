@tool
extends EditorScenePostImport
## Motion GLBs carry a full copy of the avatar mesh (85 MB each once imported).
## Only their skeleton and animation are used, so the mesh is left out of the
## import. The GLB files themselves stay untouched.


func _post_import(scene: Node) -> Object:
	for mesh in scene.find_children("*", "MeshInstance3D", true, false):
		mesh.get_parent().remove_child(mesh)
		mesh.free()
	return scene
