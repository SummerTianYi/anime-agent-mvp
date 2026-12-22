extends SceneTree
## Needs a display driver. Look 1.5 must be fully reversible: after switching
## away, materials, lights and the rendered picture equal the earlier look.

var failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("This verification requires a rendering display driver")
		quit(1)
		return
	OS.set_environment("AGENT_CORE_WS_URL", "ws://127.0.0.1:1/ws")
	OS.set_environment("ANIME_AGENT_NATURAL_MOTION", "0")
	OS.set_environment("ANIME_AGENT_MODEL_LOOK", "1.4")
	var runtime: Node = load("res://main.tscn").instantiate()
	root.add_child(runtime)
	await process_frame
	await process_frame
	runtime._cancel_authored_motion()
	runtime.set_process(false)
	runtime.skeleton.reset_bone_poses()
	for shape in runtime.face_mesh.get_blend_shape_count():
		runtime.face_mesh.set_blend_shape_value(shape, 0.0)
	var before := _state(runtime)
	var picture: Image = await _picture(runtime)
	for lap in 2:
		var began := Time.get_ticks_msec()
		runtime.set_model_look_version("")
		var switch_ms := Time.get_ticks_msec() - began
		_check(runtime.model_look_version == "1.5", "1.5 is the default look")
		_check(runtime.model_look_v15.materials.size() == 15, "15 surfaces styled")
		_check(runtime.key_light.shadow_enabled and not runtime.fill_light.visible, "stage light applied")
		var styled: Image = await _picture(runtime)
		var share := _difference(picture, styled) / _covered(picture)
		_check(share > 0.25, "look 1.5 changes the figure: %.4f of it" % share)
		print("LOOK15_CHANGED_SHARE ", share)
		_check(_grown(picture, styled) < 0.02, "silhouette grows only by the ink line: %.4f" % _grown(picture, styled))
		print("LOOK15_SWITCH_MS ", switch_ms)
		runtime.set_model_look_version("1.4")
		var after := _state(runtime)
		for i in before.size():
			_check(after[i] == before[i], "state %d restored: %s -> %s" % [i, before[i], after[i]])
		var restored: Image = await _picture(runtime)
		_check(_difference(picture, restored) <= 0.00001, "1.4 picture restored: %.8f" % _difference(picture, restored))
	for version in ["1.1", "1.2", "1.3"]:
		runtime.set_model_look_version("1.5")
		runtime.set_model_look_version(version)
		_check(runtime.model_look_version == version and runtime.fill_light.visible and not runtime.key_light.shadow_enabled, "leaves 1.5 cleanly for " + version)
	if failures.is_empty():
		print("GODOT_MODEL_LOOK_V15_OK")
		quit(0)
	else:
		for failure in failures:
			push_error(failure)
		print("GODOT_MODEL_LOOK_V15_FAIL ", failures)
		quit(1)


func _state(runtime: Node) -> Array:
	var out := [runtime.fill_light.visible]
	for property in ["light_color", "light_energy", "rotation", "shadow_enabled", "directional_shadow_mode", "directional_shadow_max_distance", "shadow_bias", "shadow_normal_bias", "shadow_blur"]:
		out.append(runtime.key_light.get(property))
	for surface in runtime.face_mesh.mesh.get_surface_count():
		out.append(runtime.face_mesh.get_surface_override_material(surface))
	return out


func _picture(runtime: Node) -> Image:
	for frame in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = runtime.avatar_render_viewport.get_texture().get_image()
	image.resize(480, 580, Image.INTERPOLATE_BILINEAR)
	return image


func _difference(a: Image, b: Image) -> float:
	var changed := 0
	for y in a.get_height():
		for x in a.get_width():
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			if absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b) + absf(p.a - q.a) > 0.02:
				changed += 1
	return float(changed) / (a.get_width() * a.get_height())


func _covered(image: Image) -> float:
	var drawn := 0
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).a > 0.02:
				drawn += 1
	return float(drawn) / (image.get_width() * image.get_height())


func _grown(a: Image, b: Image) -> float:
	var grown := 0
	for y in a.get_height():
		for x in a.get_width():
			if absf(a.get_pixel(x, y).a - b.get_pixel(x, y).a) > 0.25:
				grown += 1
	return float(grown) / (a.get_width() * a.get_height())


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
