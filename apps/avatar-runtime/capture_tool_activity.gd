extends SceneTree

# 离线预览捕获：真实 UI 2.0 组件 + 模拟事件（零 GLM 调用、不连 Core）。
# 每个主题各出：贴身层聊天+确认卡、思考强度弹层、手帐窗口、设置窗口；
# 星夜额外出：点她弹出的菜单 + 头顶字幕 + 状态标签、手帐「我们的日子」、开发者模式工具卡。
# 用法（窗口模式，渲染需要真实显示驱动；会短暂弹出桌宠和两个小窗）：
#   ..\tools\godot-4.7.2\Godot_v4.7.2-stable_win64_console.exe --display-driver windows --path apps\avatar-runtime --script res://capture_tool_activity.gd
# 输出目录：环境变量 ANIME_AGENT_CAPTURE_DIR，默认 <系统临时目录>/tianyi_ui_capture。

var out_dir := ""
var ui: Node


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	out_dir = OS.get_environment("ANIME_AGENT_CAPTURE_DIR")
	if out_dir.is_empty():
		out_dir = OS.get_temp_dir().path_join("tianyi_ui_capture")
	DirAccess.make_dir_recursive_absolute(out_dir)
	# 界面偏好写到临时文件，不碰已安装桌宠共用的 user://ui_prefs.cfg
	var prefs_path := out_dir.path_join("ui_prefs.cfg")
	DirAccess.remove_absolute(prefs_path)
	OS.set_environment("ANIME_AGENT_UI_PREFS", prefs_path)

	var scene := load("res://main.tscn") as PackedScene
	if scene == null:
		_fail("Unable to load main scene")
		return
	var runtime := scene.instantiate()
	root.add_child(runtime)
	ui = runtime.interaction_ui
	if ui == null:
		_fail("Interaction UI missing")
		return
	for _i in range(4):
		await process_frame
	ui.on_core_status("online")
	ui.on_session_list([
		{"conversationId": 21, "title": "明天去看演唱会穿什么", "updatedAt": _recent_stamp(0)},
		{"conversationId": 22, "title": "帮我整理周末的歌单", "updatedAt": _recent_stamp(0)},
		{"conversationId": 23, "title": "谁的仓鼠最大", "updatedAt": _recent_stamp(1)},
		{"conversationId": 24, "title": "帮我读一下笔记", "updatedAt": _recent_stamp(3)},
		{"conversationId": 25, "title": "第一次见面", "updatedAt": _recent_stamp(40)},
	])

	for skin in ["night", "sky", "gothic"]:
		ui.kit.set_pref("skin", skin)
		_fill_chat()
		ui._open_chat()
		ui.chat_input.text = ""
		ui._sync_send_button()
		ui.chat_input.release_focus()
		await _settle()
		_save(_crop_companion(), "%s_chat.png" % skin)

		ui._open_effort_popover()
		await _settle()
		_save(_crop_companion(), "%s_effort.png" % skin)
		ui._hide_effort_popover()

		ui._open_history_page("conv")
		await _settle()
		_save(_window_image(ui.journal_window), "%s_journal.png" % skin)
		if skin == "night":
			ui._show_journal_tab("days")
			await _settle()
			_save(_window_image(ui.journal_window), "%s_journal_days.png" % skin)
			ui._show_journal_tab("memory")
			ui.on_memories(_sample_memories())
			await _settle()
			_save(_window_image(ui.journal_window), "%s_journal_memory.png" % skin)
			ui._show_journal_tab("conv")
		ui._close_history_page()

		ui._open_settings("look")
		await _settle()
		_save(_window_image(ui.settings_window), "%s_settings.png" % skin)
		if skin == "night":
			ui._open_settings("care")
			await _settle()
			_save(_window_image(ui.settings_window), "%s_settings_care.png" % skin)
			ui._open_settings("chat")
			await _settle()
			_save(_window_image(ui.settings_window), "%s_settings_chat.png" % skin)
		ui._close_settings()

		if skin == "night":
			ui.hide_all()
			ui.toggle_menu()
			ui.on_agent_state("thinking")
			ui.on_speech_part("你回来啦～今天想聊点什么？", 4000)
			if ui.subtitle_tween != null:
				ui.subtitle_tween.kill()
			ui.subtitle_label.visible_ratio = 1.0
			ui.subtitle.modulate.a = 1.0
			await _settle()
			_save(_crop_companion(), "%s_menu_subtitle.png" % skin)
			ui.on_agent_state("idle")
			ui.subtitle.visible = false
			ui.hide_all()
			ui._open_interaction()
			ui.avatar.handle_agent_event("avatar.shy")
			for _i in range(30):
				await process_frame
			await _settle()
			_save(_crop_companion(), "%s_interaction.png" % skin)
			ui.hide_all()

			ui.tool_diagnostics = true
			ui.on_permission_pending(21, [])
			ui._open_chat()
			ui._clear_bubbles()
			ui.add_message("你", "天依，帮我看看 GitHub 上有什么新动静？")
			ui.on_agent_tool("get_time", true)
			ui.on_agent_tool("mcp__github__get_me", true)
			ui.on_agent_tool("mcp__browser__navigate", false)
			ui.add_message("洛天依", "看过啦！GitHub 上有一条新的 CI 通知；浏览器那条没打开，是网络的小脾气～")
			await _settle()
			_save(_crop_companion(), "%s_dev_tools.png" % skin)
			ui.tool_diagnostics = false

	print("UI_CAPTURE_DONE ", out_dir)
	quit(0)


func _sample_memories() -> Array:
	var due := _recent_stamp(-4).split(" ")[0]
	var saved := _recent_stamp(2).split(" ")[0]
	return [
		{"id": 1, "text": "你约了她周末一起整理歌单", "kind": "promise", "dueOn": due, "past": false, "savedOn": saved},
		{"id": 2, "text": "你最近在准备期末考试，睡得有点晚", "kind": "event", "dueOn": null, "past": false, "savedOn": saved},
		{"id": 3, "text": "你喜欢喝不加糖的美式", "kind": "fact", "dueOn": null, "past": false, "savedOn": saved},
	]


func _fill_chat() -> void:
	ui.on_session_switched(21, "明天去看演唱会穿什么")
	ui._clear_bubbles()
	ui.add_message("你", "明天去看演唱会，你觉得穿什么好？", 21)
	ui.add_message("洛天依", "我想想～要看天气哦。晚上可能会有点凉，带件薄外套总没错！", 21)
	ui.on_permission_pending(21, [{"action_id": "cap", "revision": 1, "args_hash": "cap", "taskId": 1,
		"tool": "public_web_search", "arguments": {"query": "明天上海天气"}}])


func _settle() -> void:
	for _i in range(3):
		await process_frame
	await RenderingServer.frame_post_draw


func _crop_companion() -> Image:
	var full := root.get_texture().get_image()
	if full == null or full.is_empty():
		return null
	var area := Rect2(ui.canvas_origin + Vector2(60.0, 40.0), Vector2(440.0, 700.0))
	for panel in [ui.chat_panel, ui.menu_panel, ui.interaction_panel, ui.subtitle]:
		if panel.visible:
			area = area.merge(Rect2(ui.canvas_origin + panel.position, panel.size * panel.scale))
	area = area.grow(18.0).intersection(Rect2(Vector2.ZERO, full.get_size()))
	return full.get_region(Rect2i(area))


func _window_image(win: Window) -> Image:
	if win == null:
		return null
	return win.get_texture().get_image()


func _save(img: Image, file_name: String) -> void:
	if img == null or img.is_empty():
		push_error("Empty capture: " + file_name)
		return
	var path := out_dir.path_join(file_name)
	var err := img.save_png(path)
	if err != OK:
		push_error("Cannot save %s: %s" % [path, error_string(err)])
		return
	print("UI_CAPTURE_SAVED ", path, " ", img.get_width(), "x", img.get_height())


func _fail(message: String) -> void:
	push_error(message)
	quit(1)


func _recent_stamp(days_ago: int) -> String:
	var unix := Time.get_unix_time_from_system() - 3600.0 - days_ago * 86400.0
	var dict := Time.get_datetime_dict_from_unix_time(int(unix))
	return "%04d-%02d-%02d %02d:%02d:00" % [dict.year, dict.month, dict.day, dict.hour, dict.minute]
