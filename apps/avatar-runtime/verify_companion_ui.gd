extends SceneTree

# UI 2.0 贴身层与独立窗口：确认卡、字幕、状态标签、思考中提示、设置持久化、
# 手帐「我们的日子」、面板跟随她的位置与字号缩放。全部离线运行，不连 Core。

const KIT_SCRIPT := preload("res://ui_kit.gd")


class StubAvatar extends Node:
	var sent: Array = []

	func send_chat_message(text: String, effort: String = "") -> void:
		sent.append([text, effort])

	func request_session_list() -> void:
		pass


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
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
	var real_avatar: Node = ui.avatar
	var stub := StubAvatar.new()
	var search := {"action_id": "a1", "revision": 1, "args_hash": "h", "taskId": 1,
		"tool": "public_web_search", "arguments": {"query": "明天上海天气"}}
	var write := {"action_id": "a2", "revision": 1, "args_hash": "h2", "taskId": 1,
		"tool": "write_file", "arguments": {"path": "D:/notes/todo.txt", "content": "x"}}

	# 1) 确认卡：只为当前会话出卡，人话描述，离线时不假装已回答
	ui.on_session_switched(5, "测试会话")
	ui.on_core_status("offline")
	ui.on_permission_pending(9, [search])
	if ui.approval_card != null:
		_fail("pending of another conversation must not show here")
		return
	ui.on_permission_pending(5, [search])
	if ui.approval_card == null or not _any_contains(_texts(ui.approval_card), "上网搜一下「明天上海天气」"):
		_fail("approval card missing or not friendly: " + str(_texts(ui.approval_card) if ui.approval_card else []))
		return
	if _any_contains(_texts(ui.approval_card), "public_web_search"):
		_fail("raw tool name must stay hidden outside developer mode")
		return
	var card: Control = ui.approval_card
	_button(card, "好呀").pressed.emit()
	if card.has_meta("answered") or not str(ui.chat_status.text).contains("还没连上"):
		_fail("offline answer must not settle the card")
		return

	# 2) 在线：header 提示在等点头；「好呀」发「确认」并收成回执
	ui.on_core_status("online")
	if str(ui.header_status.text) != "在等你点头":
		_fail("header should say waiting for approval, got " + str(ui.header_status.text))
		return
	ui.avatar = stub
	_button(card, "好呀").pressed.emit()
	if stub.sent.size() != 1 or str(stub.sent[0][0]) != "确认":
		_fail("approve must send 确认, sent " + str(stub.sent))
		return
	if not card.has_meta("answered") or ui.approval_card != null:
		_fail("answered card must settle into a receipt")
		return

	# 3) 多项待确认：Core 对多张票的裸「确认」不绑定任何一项，必须发「确认第N项」
	ui.on_permission_pending(5, [search, write])
	var multi: Control = ui.approval_card
	if multi == null or _button(multi, "可以第 2 件") == null or not _any_contains(_texts(multi), "写入文件 D:/notes/todo.txt"):
		_fail("multi-action card wrong: " + str(_texts(multi) if multi else []))
		return
	_button(multi, "可以第 2 件").pressed.emit()
	if str(stub.sent[-1][0]) != "确认第2项":
		_fail("numbered approve must send 确认第2项, sent " + str(stub.sent))
		return
	ui.on_permission_pending(5, [search, write])
	_button(ui.approval_card, "都先别").pressed.emit()
	if str(stub.sent[-1][0]) != "取消":
		_fail("decline-all must send 取消, sent " + str(stub.sent))
		return
	ui.on_permission_pending(5, [search])
	_button(ui.approval_card, "先别").pressed.emit()
	if str(stub.sent[-1][0]) != "取消":
		_fail("single decline must send 取消 (先不执行 is not a decline in chat_channels), sent " + str(stub.sent))
		return
	ui.on_permission_pending(5, [search])
	ui.on_permission_pending(5, [])
	if ui.approval_card != null:
		_fail("an empty pending list must remove the open card")
		return
	ui.avatar = real_avatar
	stub.free()

	# 4) 开发者模式下确认卡展示工具原名
	ui.tool_diagnostics = true
	ui.on_permission_pending(5, [search])
	if not _any_contains(_texts(ui.approval_card), "public_web_search"):
		_fail("developer mode must expose the raw tool name")
		return
	ui.tool_diagnostics = false
	ui.on_permission_pending(5, [])

	# 5) 思考中提示：thinking 出三颗星，她回话后消失
	ui.on_agent_state("thinking")
	if ui.typing_row == null:
		_fail("typing indicator missing while thinking")
		return
	ui.add_message("洛天依", "我查到啦", 5)
	if ui.typing_row != null:
		_fail("typing indicator must go away when she replies")
		return

	# 6) 状态小标签：在想/在线空闲隐藏/离线提示
	ui.on_agent_state("thinking")
	if not ui.status_tag.visible or str(ui.status_tag_label.text) != "在想…":
		_fail("status tag should say 在想…")
		return
	ui.on_agent_state("idle")
	if ui.status_tag.visible:
		_fail("status tag must hide when idle and online")
		return
	ui.on_core_status("offline")
	if not ui.status_tag.visible or not str(ui.status_tag_label.text).contains("没连上"):
		_fail("status tag must report offline")
		return
	ui.on_core_status("online")

	# 7) 头顶字幕：聊天框收起时出现，打开聊天框时不出现，可关闭
	ui.hide_all()
	ui.on_speech_part("今天也要开心呀", 900)
	if not ui.subtitle.visible or str(ui.subtitle_label.text) != "今天也要开心呀":
		_fail("subtitle missing while chat is closed")
		return
	if ui.subtitle.position.y + ui.subtitle.size.y * ui.subtitle.scale.y > ui.AVATAR_HEAD_TOP:
		_fail("subtitle must sit above her head")
		return
	ui.subtitle.visible = false
	ui._open_chat()
	ui.on_speech_part("聊天框开着", 900)
	if ui.subtitle.visible:
		_fail("subtitle must stay hidden while the chat panel is open")
		return

	# 8) 面板贴在她身侧并随方向翻转；交互矩形覆盖面板（模拟桌面大小的画布）
	root.size = Vector2i(1920, 1080)
	ui.set_canvas_origin(Vector2(680.0, 200.0))
	ui.set_side_panel_direction(1)
	if ui.chat_panel.position.x < ui.AVATAR_BODY_RIGHT:
		_fail("chat panel should sit to her right")
		return
	ui.set_side_panel_direction(-1)
	if ui.chat_panel.position.x + ui.chat_panel.size.x * ui.chat_panel.scale.x > ui.AVATAR_BODY_LEFT:
		_fail("chat panel should flip to her left")
		return
	var chat_rect := Rect2(ui.chat_panel.position + ui.canvas_origin, ui.chat_panel.size * ui.chat_panel.scale)
	if not ui.get_visible_interaction_rect().encloses(chat_rect):
		_fail("interaction rect must cover the chat panel")
		return
	ui.set_side_panel_direction(1)

	# 9) 设置窗口：默认思考强度、开发者模式、主题、字号，全部持久化
	ui._open_settings("chat")
	if ui.settings_window == null or not ui.settings_window.visible:
		_fail("settings window did not open")
		return
	(ui.settings_pane.find_child("effort_chill", true, false) as Button).pressed.emit()
	if str(ui.effort_level) != "chill" or str(ui.effort_button.text) != "碎碎念 · 低":
		_fail("default effort card must also switch the current level")
		return
	ui._open_settings("adv")
	var dev := ui.settings_pane.find_child("pref_dev_mode", true, false) as Button
	dev.button_pressed = true
	if not ui.tool_diagnostics:
		_fail("developer mode switch must enable tool diagnostics")
		return
	ui._open_settings("look")
	(ui.settings_pane.find_child("skin_sky", true, false) as Button).pressed.emit()
	if str(ui.kit.skin) != "sky":
		_fail("skin card did not switch the theme")
		return
	var width_before: float = ui.get_side_panel_width()
	ui.kit.set_pref("scale", 1.3)
	if absf(ui.chat_panel.scale.x - 1.3) > 0.001 or ui.get_side_panel_width() <= width_before:
		_fail("font scale must scale the companion panels")
		return
	var reloaded = KIT_SCRIPT.new()
	if str(reloaded.pref("default_effort")) != "chill" or not bool(reloaded.pref("dev_mode")) \
			or str(reloaded.pref("skin")) != "sky" or absf(float(reloaded.pref("scale")) - 1.3) > 0.001:
		_fail("settings were not persisted: " + str(reloaded.prefs))
		return

	# 10) 手帐「我们的日子」只放真实数据
	ui.on_session_list([{"conversationId": 5, "title": "测试会话", "updatedAt": "2026-10-01 08:00:00"}])
	ui._open_history_page("days")
	var day_text := _texts(ui.journal_days_page)
	if not _any_contains(day_text, "天依的生日") or not _any_contains(day_text, "第一段留存对话的纪念日"):
		_fail("days page missing real items: " + str(day_text))
		return
	ui.close_windows()
	if ui.journal_window.visible or ui.settings_window.visible:
		_fail("close_windows must hide journal and settings")
		return

	DirAccess.remove_absolute(prefs_path)
	print("GODOT_COMPANION_UI_OK", {
		"approval": ["确认", "确认第2项", "取消"],
		"offline_answer_blocked": true,
		"subtitle": true,
		"status_tag": true,
		"side_flip": true,
		"prefs_persisted": true,
		"days_page": true,
	})
	quit(0)


func _button(node: Node, text: String) -> Button:
	if node is Button and str(node.text) == text:
		return node
	for child in node.get_children():
		var found := _button(child, text)
		if found != null:
			return found
	return null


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
