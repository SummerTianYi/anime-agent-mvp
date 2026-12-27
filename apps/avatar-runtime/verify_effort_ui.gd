extends SceneTree

# 思考强度：输入框下的小药丸 + 三档弹层（碎碎念/帮帮忙/大展身手 = 低/中/高）。


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# UI prefs live in user://, shared with the installed pet: use a throwaway file.
	var prefs_path := OS.get_temp_dir().path_join("anime_agent_verify_ui_prefs.cfg")
	DirAccess.remove_absolute(prefs_path)
	OS.set_environment("ANIME_AGENT_UI_PREFS", prefs_path)
	var scene := load("res://main.tscn") as PackedScene
	if scene == null:
		_fail("Unable to load main scene")
		return
	var runtime := scene.instantiate()
	root.add_child(runtime)
	var ui: Node = runtime.interaction_ui
	if ui == null:
		_fail("Interaction UI missing")
		return

	# 1) 默认档 = 大展身手（保持历史行为），药丸文案 = 档名 · 低/中/高
	if str(ui.effort_level) != "deep":
		_fail("default effort must be deep, got %s" % str(ui.effort_level))
		return
	if str(ui.effort_button.text) != "大展身手 · 高":
		_fail("effort button text wrong: " + str(ui.effort_button.text))
		return
	if not str(ui.effort_button.tooltip_text).contains("高投入"):
		_fail("deep tooltip must state its real budget")
		return

	# 2) 打开弹层：三个选项，顺序低→高，当前档带勾
	ui._open_effort_popover()
	if ui.effort_overlay == null or ui.effort_options_box == null:
		_fail("effort popover did not open")
		return
	var names: Array = []
	for option in ui.effort_options_box.get_children():
		names.append(str(option.name))
	if names != ["chill", "standard", "deep"]:
		_fail("popover options wrong: " + str(names))
		return
	var popover_text := _texts(ui.effort_overlay)
	for needed in ["碎碎念", "帮帮忙", "大展身手", "低", "中", "高", "低投入", "3 轮 / 6 次"]:
		if not popover_text.has(needed) and not _any_contains(popover_text, needed):
			_fail("popover missing text: " + needed)
			return

	# 3) 点碎碎念：弹层关闭，药丸文案与说明联动
	(ui.effort_options_box.get_node("chill") as Button).pressed.emit()
	if ui.effort_overlay != null:
		_fail("selecting an option must close the popover")
		return
	if str(ui.effort_level) != "chill" or str(ui.effort_button.text) != "碎碎念 · 低":
		_fail("chill not applied: %s / %s" % [ui.effort_level, ui.effort_button.text])
		return
	if not str(ui.effort_button.tooltip_text).contains("低投入"):
		_fail("chill hint missing")
		return

	# 4) 点空白处关闭弹层，不改档
	ui._open_effort_popover()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	ui._on_effort_overlay_input(click)
	if ui.effort_overlay != null or str(ui.effort_level) != "chill":
		_fail("outside click must close without changing level")
		return

	# 5) 再切到帮帮忙，作为下一条消息的发送档
	ui._open_effort_popover()
	ui._select_effort("standard")
	if str(ui.effort_level) != "standard" or str(ui.effort_button.text) != "帮帮忙 · 中":
		_fail("expected standard to be queued for next message")
		return

	# 6) 发送路径携带档位（离线时如实提示，句子留在输入框里，档位值不变）
	ui.chat_input.text = "在吗"
	ui._send_current_message()
	if str(ui.effort_level) != "standard":
		_fail("effort level mutated by send")
		return
	if not str(ui.chat_status.text).contains("还没连上") or str(ui.chat_input.text) != "在吗":
		_fail("offline send must report the state and keep the sentence")
		return

	DirAccess.remove_absolute(prefs_path)
	print("GODOT_EFFORT_UI_OK", {
		"default": "deep",
		"levels": ["碎碎念 · 低", "帮帮忙 · 中", "大展身手 · 高"],
		"option_closes_popover": true,
		"send_effort": "standard",
	})
	quit(0)


func _texts(node: Node) -> Array:
	var out: Array = []
	if node is Label or node is Button:
		out.append(str(node.text))
	for child in node.get_children():
		out.append_array(_texts(child))
	return out


func _any_contains(texts: Array, needle: String) -> bool:
	for text in texts:
		if str(text).contains(needle):
			return true
	return false


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
