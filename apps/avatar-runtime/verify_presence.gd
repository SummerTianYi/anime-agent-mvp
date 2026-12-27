extends SceneTree

# 陪伴互动：头部抚摸/轻点与菜单的区分、害羞表情、“她记得的事”页、主动说话开关、
# 语音直接发送、空闲降帧。全部离线运行，不连 Core。

class StubAvatar extends Node:
	var online := true
	var sent: Array = []

	func _core_connected() -> bool:
		return online

	func send_chat_message(text: String, effort: String = "") -> void:
		sent.append(["chat", text, effort])

	func request_session_list() -> void:
		pass

	func request_memories() -> bool:
		sent.append(["list"])
		return online

	func edit_memory(id: int, text: String) -> bool:
		sent.append(["edit", id, text])
		return online

	func forget_memory(id: int) -> bool:
		sent.append(["forget", id])
		return online

	func set_proactive(on: bool) -> bool:
		sent.append(["proactive", on])
		return online


var failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	OS.set_environment("AGENT_CORE_WS_URL", "ws://127.0.0.1:1/ws")
	var prefs_path := OS.get_temp_dir().path_join("anime_agent_verify_presence.cfg")
	DirAccess.remove_absolute(prefs_path)
	OS.set_environment("ANIME_AGENT_UI_PREFS", prefs_path)
	var runtime: Node = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(runtime)
	await process_frame
	var ui: Node = runtime.interaction_ui
	var center: Vector2 = runtime.avatar_screen_center
	var head: Vector2 = center + (Vector2(280.0, 180.0) - runtime.BASE_AVATAR_CENTER)
	var body: Vector2 = center + (Vector2(280.0, 420.0) - runtime.BASE_AVATAR_CENTER)

	# 1) 点身体开菜单；点脸是戳她，不开菜单；菜单开着时点脸仍是收起菜单
	_click(runtime, body)
	_check(ui.menu_visible, "body tap must open the menu")
	_click(runtime, head)
	_check(not ui.menu_visible, "tap with the menu open must close it")
	_click(runtime, head)
	_check(not ui.menu_visible and runtime.emotion_preset.label == "惊讶", "face tap must poke, not open the menu")

	# 2) 在头上来回摸才算摸头；单向划过、按着键拖动都不算
	runtime.last_touch_ms = -5000
	runtime._clear_emotions()
	for x in [-30, -10, 10, 30]:
		_move(runtime, head + Vector2(x, 0))
	_check(not runtime.emotion_preset.active(), "passing over the head is not a pat")
	_move(runtime, body)
	for _turn in range(5):
		for x in [-24, 24]:
			_move(runtime, head + Vector2(x, 0))
	_check(runtime.emotion_preset.label == "害羞", "stroking the head must be felt")
	var stamp: int = runtime.last_touch_ms
	_check(not runtime.touch("head") and runtime.last_touch_ms == stamp, "touches must be rate limited")

	# 3) Core 的害羞指令、每个互动按钮都有落点
	runtime._clear_emotions()
	runtime.handle_agent_event("avatar.shy")
	_check(runtime.emotion_preset.label == "害羞", "avatar.shy is not handled")
	var labels := _texts(ui.interaction_panel)
	_check(not _contains(labels, "样片") and _contains(labels, "摸摸头"), "interaction panel still shows debug entries")

	# 4) 静止时降帧，有动作或面板时恢复
	runtime._clear_emotions()
	runtime.agent_state = "idle"
	runtime.action_name = "idle"
	runtime.last_pointer_ms = -100000
	ui.hide_all()
	runtime._pace_frames()
	_check(Engine.max_fps == runtime.IDLE_FPS, "resting avatar must not run at full rate")
	ui.toggle_menu()
	runtime._pace_frames()
	_check(Engine.max_fps == runtime.ACTIVE_FPS, "open panel needs the full rate")
	ui.hide_all()

	# 5) 她记得的事：分组、改、忘掉要再确认；推送不冲掉正在改的内容；离线说实话
	var stub := StubAvatar.new()
	var real_avatar: Node = ui.avatar
	ui.avatar = stub
	var soon := Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) + 3 * 86400)
	var items := [
		{"id": 1.0, "text": "你有个妹妹叫小满", "kind": "fact", "dueOn": null, "past": false, "savedOn": "2026-12-20"},
		{"id": 2.0, "text": "下周三面试", "kind": "event", "dueOn": soon, "past": false, "savedOn": "2026-12-26"},
		{"id": 3.0, "text": "一起听新歌", "kind": "promise", "dueOn": null, "past": false, "savedOn": "2026-12-26"},
	]
	ui._open_history_page("memory")
	_check(stub.sent.has(["list"]), "memory page must ask Core")
	ui.on_memories(items)
	var page := _texts(ui.journal_memory_page)
	_check(_contains(page, "你有个妹妹叫小满") and _contains(page, "关于你") and _contains(page, "约好的和快到的"), "memory page incomplete: %s" % [page])
	var row: Node = ui.journal_memory_page.find_child("memory_1", true, false)
	_button(row, "忘掉").pressed.emit()
	_check(not stub.sent.any(func(m: Array) -> bool: return m[0] == "forget"), "forgetting needs a second step")
	_button(ui.journal_memory_page.find_child("memory_1", true, false), "忘掉").pressed.emit()
	_check(stub.sent.has(["forget", 1]), "confirmed forget was not sent")
	_button(ui.journal_memory_page.find_child("memory_2", true, false), "改").pressed.emit()
	var field: LineEdit = ui.journal_memory_page.find_child("MemoryField", true, false)
	field.text = "下周四面试"
	ui.on_memories(items)
	_check(is_instance_valid(field) and field.is_inside_tree() and field.text == "下周四面试", "a push wiped the edit in progress")
	stub.online = false
	field.text_submitted.emit(field.text)
	_check(stub.sent.has(["edit", 2, "下周四面试"]) and _contains(_texts(ui.journal_memory_page), "没有改成"), "offline edit must be reported")
	stub.online = true
	ui._show_journal_tab("days")
	ui.on_memories(items)
	_check(_contains(_texts(ui.journal_days_page), "下周三面试"), "upcoming date missing from the days page")
	ui.close_windows()

	# 6) 主动说话开关跟随 Core，没送到就弹回
	ui.on_companion_settings(false)
	ui._open_settings("care")
	var switch: Button = ui.settings_pane.find_child("proactive", true, false)
	_check(not switch.button_pressed, "switch must show Core's value")
	stub.online = false
	switch.button_pressed = true
	_check(not switch.button_pressed and not ui.proactive_on, "unsent change must not look applied")
	stub.online = true
	switch.button_pressed = true
	_check(ui.proactive_on and stub.sent.has(["proactive", true]), "switch was not sent")
	ui.close_windows()

	# 7) 语音：默认直接发；打了一半的字保留；关掉后只填入输入框；离线留住这句话
	ui.chat_input.text = "打了一半"
	ui.on_voice_transcript("今天好累")
	_check(stub.sent.any(func(m: Array) -> bool: return m[0] == "chat" and m[1] == "今天好累") and ui.chat_input.text == "打了一半", "voice must be sent and keep the draft")
	ui.chat_input.text = ""
	stub.online = false
	ui.on_voice_transcript("还在吗")
	_check(ui.chat_input.text == "还在吗", "offline speech must not be lost")
	stub.online = true
	ui.kit.set_pref("voice_auto_send", false)
	var count := stub.sent.size()
	ui.on_voice_transcript("先别发")
	_check(ui.chat_input.text == "先别发" and stub.sent.size() == count, "manual mode must not send")

	ui.avatar = real_avatar
	stub.free()
	DirAccess.remove_absolute(prefs_path)
	print("GODOT_PRESENCE_", "OK" if failures.is_empty() else "FAIL %s" % [failures])
	quit(0 if failures.is_empty() else 1)


func _click(runtime: Node, at: Vector2) -> void:
	runtime.last_touch_ms = -5000
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = at
		runtime._input(event)


func _move(runtime: Node, at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	runtime._input(event)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)
		push_error(message)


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


func _contains(texts: Array, needle: String) -> bool:
	return texts.any(func(text: Variant) -> bool: return str(text).contains(needle))
