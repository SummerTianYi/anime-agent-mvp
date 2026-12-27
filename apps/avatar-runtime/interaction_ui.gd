extends CanvasLayer

# Tianyi UI 2.0 (docs/design/companion-ui-v2). Two layers:
#  - companion layer, drawn on the desktop canvas and attached to her: click
#    menu, chat panel, interaction panel, subtitle bubble, status tag;
#  - separate OS windows opened on demand: the journal and the settings.
# Protocol, session ownership and send paths are unchanged from the 1.x UI.

const KIT_SCRIPT := preload("res://ui_kit.gd")
const VIEWPORT_SIZE := Vector2(560.0, 760.0)
const AVATAR_TEXTURE_PATH := "res://assets/luotianyi_avatar.jpg"
const HISTORY_SCROLL_STICK_RANGE := 60.0
const AVATAR_BODY_LEFT := 122.0
const AVATAR_BODY_RIGHT := 438.0
const AVATAR_HEAD_TOP := 138.0
const AVATAR_FEET := 694.0
const AVATAR_CENTER_X := 280.0
const SIDE_PANEL_GAP := 22.0
const SCREEN_MARGIN := 8.0
const CHAT_SIZE := Vector2(392.0, 584.0)
const INTERACTION_SIZE := Vector2(304.0, 452.0)
const JOURNAL_SIZE := Vector2(900.0, 600.0)
const SETTINGS_SIZE := Vector2(800.0, 580.0)
const WINDOW_PAD := 14.0
const MAX_BUBBLE_TEXT := 268.0
const COLOR_OK := Color("#5ED6A0")
const COLOR_DANGER := Color("#D9455F")
const TIANYI_BIRTHDAY := Vector2i(7, 12)
# MCP 工具名 mcp__<server>__<tool> 的服务器徽标中文映射（UI_REFERENCES 工具活动流）
const MCP_SERVER_LABELS := {
	"browser": "浏览器",
	"github": "GitHub",
	"search": "搜索",
	"gmail": "邮箱",
	"drive": "网盘",
}

# 思考强度档：素材在 res://assets/effort/<level>.png（授权未决只留本地），缺图回退头像。
const EFFORT_ORDER := ["chill", "standard", "deep"]
const EFFORT_LABELS := {"chill": "碎碎念", "standard": "帮帮忙", "deep": "大展身手"}
const EFFORT_TAGS := {"chill": "低", "standard": "中", "deep": "高"}
const EFFORT_HINTS := {
	"chill": "低投入 · 3 轮 / 6 次工具调用，回得最快",
	"standard": "中投入 · 6 轮 / 12 次工具调用，日常推荐",
	"deep": "高投入 · 9 轮 / 18 次工具调用，复杂的事交给它",
}
const STATE_TEXT := {
	"idle": "在听你说",
	"thinking": "在想…",
	"working": "在动手帮你做事…",
	"speaking": "正在说话",
	"error": "出了点小状况",
}
const TAG_TEXT := {
	"thinking": "在想…",
	"working": "在帮你做事…",
	"speaking": "正在说话",
	"error": "出了点小状况",
}

var avatar: Node
var kit
var avatar_texture: Texture2D
var backdrop: ColorRect
var menu_panel: VBoxContainer
var chat_panel: Control
var chat_overlay: Control
var interaction_panel: Control
var bubbles_scroll: ScrollContainer
var bubbles_box: VBoxContainer
var empty_hint: Control
var chat_input: LineEdit
var chat_status: Label
var voice_button: Button
var voice_cancel: Button
var send_button: Button
var recording_strip: Control
var recording_label: Label
var composer_box: PanelContainer
var composer_idle_style: StyleBoxFlat
var composer_focus_style: StyleBoxFlat
var header_status: Label
var header_dot: Label
var voice_hint := ""
var typing_row: Control = null
var approval_card: Control = null
var pending_actions: Dictionary = {}

var tool_card: PanelContainer = null
var tool_rows_box: VBoxContainer = null
var tool_count_label: Label = null
var tool_call_count := 0

var effort_level := "deep"
var effort_button: Button = null
var effort_overlay: Control = null
var effort_options_box: VBoxContainer = null

# 天依的手帐（独立窗口）：我们的对话 + 我们的日子，数据全部来自 session.list
var history_button: Button = null
var journal_window: Window = null
var history_page: PanelContainer = null
var history_search: LineEdit = null
var history_list_box: VBoxContainer = null
var journal_overlay: Control = null
var journal_tab := "conv"
var journal_tab_buttons := {}
var journal_conv_page: Control = null
var journal_days_page: VBoxContainer = null
var journal_count_label: Label = null

var settings_window: Window = null
var settings_overlay: Control = null
var settings_pane: VBoxContainer = null
var settings_section := "look"
var settings_nav_buttons := {}

var subtitle: PanelContainer = null
var subtitle_label: Label = null
var subtitle_tween: Tween = null
var status_tag: PanelContainer = null
var status_tag_label: Label = null
var status_tag_dot: Label = null
var agent_state := "idle"
var core_state := "offline"
var core_seen := false

# 她记得的事：来自 Core 的 memory.list.response，这里只显示和转发修改
var memories: Array = []
var memories_loaded := false
var memory_problem := ""
var memory_editing := 0
var memory_forgetting := 0
var journal_memory_page: VBoxContainer = null
var proactive_on := true

var sessions: Array = []
var current_conversation_id := -1
var new_session_request := ""
var tool_diagnostics := OS.get_environment("ANIME_AGENT_TOOL_DIAGNOSTICS") == "1"
var delete_overlay: ColorRect
# zcode: session id awaiting delete confirmation (-1 = the current chat);
# lets the memory-journal cards delete any conversation, not just the open one
var _pending_delete_id: int = -1

var menu_visible := false
var chat_visible := false
var interaction_visible := false
var canvas_origin := Vector2.ZERO
var side_right := true


func _init(avatar_node: Node) -> void:
	avatar = avatar_node
	kit = KIT_SCRIPT.new()
	effort_level = str(kit.pref("default_effort"))
	tool_diagnostics = tool_diagnostics or bool(kit.pref("dev_mode"))


func _ready() -> void:
	layer = 20
	avatar_texture = KIT_SCRIPT.circle_texture(AVATAR_TEXTURE_PATH)
	_build_backdrop()
	_build_menu()
	_build_chat()
	_build_interaction()
	_build_subtitle()
	_build_status_tag()
	kit.skin_changed.connect(_on_skin_changed)
	kit.scale_changed.connect(_on_scale_changed)
	get_viewport().size_changed.connect(_layout)
	var skin_clock := Timer.new()
	skin_clock.wait_time = 60.0
	skin_clock.autostart = true
	skin_clock.timeout.connect(kit.tick_time_skin)
	add_child(skin_clock)
	hide_all()
	_layout()


func set_canvas_origin(next_origin: Vector2) -> void:
	canvas_origin = next_origin
	offset = canvas_origin
	_layout()


func set_side_panel_direction(direction: int) -> void:
	var next := direction >= 0
	if next != side_right:
		side_right = next
		_layout()


func get_side_panel_width() -> float:
	return CHAT_SIZE.x * kit.ui_scale()


# ---------------------------------------------------------------- 布局

func _view_size() -> Vector2:
	var viewport := get_viewport()
	return viewport.get_visible_rect().size if viewport != null else VIEWPORT_SIZE


func _layout() -> void:
	if chat_panel == null:
		return
	var s: float = kit.ui_scale()
	var lo := Vector2(SCREEN_MARGIN, SCREEN_MARGIN) - canvas_origin
	var hi := _view_size() - Vector2(SCREEN_MARGIN, SCREEN_MARGIN) - canvas_origin
	_place_beside(chat_panel, CHAT_SIZE, AVATAR_FEET, s, lo, hi)
	_place_beside(interaction_panel, INTERACTION_SIZE, AVATAR_FEET - 40.0, s, lo, hi)
	menu_panel.scale = Vector2(s, s)
	menu_panel.reset_size()
	var menu_size: Vector2 = menu_panel.get_combined_minimum_size() * s
	var mx := AVATAR_BODY_RIGHT + SIDE_PANEL_GAP if side_right else AVATAR_BODY_LEFT - SIDE_PANEL_GAP - menu_size.x
	menu_panel.position = Vector2(clampf(mx, lo.x, maxf(lo.x, hi.x - menu_size.x)), clampf(250.0, lo.y, maxf(lo.y, hi.y - menu_size.y)))
	_place_subtitle()
	_place_status_tag()
	if backdrop != null:
		backdrop.position = lo - Vector2(SCREEN_MARGIN, SCREEN_MARGIN)
		backdrop.size = _view_size()


func _place_beside(panel: Control, base: Vector2, bottom: float, s: float, lo: Vector2, hi: Vector2) -> void:
	if panel == null:
		return
	var height := minf(base.y, (hi.y - lo.y) / s)
	panel.size = Vector2(base.x, height)
	panel.scale = Vector2(s, s)
	var w := base.x * s
	var h := height * s
	var x := AVATAR_BODY_RIGHT + SIDE_PANEL_GAP if side_right else AVATAR_BODY_LEFT - SIDE_PANEL_GAP - w
	panel.position = Vector2(clampf(x, lo.x, maxf(lo.x, hi.x - w)), clampf(bottom - h, lo.y, maxf(lo.y, hi.y - h)))


func _on_scale_changed() -> void:
	_layout()
	for win in [journal_window, settings_window]:
		if win != null:
			_scale_window(win, JOURNAL_SIZE if win == journal_window else SETTINGS_SIZE)


func _on_skin_changed() -> void:
	if settings_window != null and settings_window.visible:
		_render_settings()
	_update_status_tag()


# ---------------------------------------------------------------- 会话与消息

func on_session_list(items: Array) -> void:
	sessions = []
	for item in items:
		if item is Dictionary:
			sessions.append({
				"id": int(item.get("conversationId", 0)),
				"title": str(item.get("title", "会话")),
				"updated": str(item.get("updatedAt", "")),
			})
	if new_session_request.is_empty() and current_conversation_id < 0 and not sessions.is_empty():
		current_conversation_id = int(sessions[0]["id"])
		avatar.request_chat_history(current_conversation_id)
	_sync_session_options()


func on_session_switched(conversation_id: int, title: String, request_id: String = "") -> void:
	if not new_session_request.is_empty() and new_session_request != request_id:
		return
	new_session_request = ""
	current_conversation_id = conversation_id
	_upsert_session(conversation_id, title)
	_sync_session_options()
	_clear_bubbles()
	_show_pending_card()
	if chat_visible:
		chat_status.text = "已切换到「%s」" % title


func on_chat_history(conversation_id: int, messages: Array) -> void:
	if not new_session_request.is_empty():
		return
	if current_conversation_id > 0 and conversation_id != current_conversation_id:
		return
	# zcode: adopt the loaded session when we were on a fresh/empty page
	if conversation_id > 0 and current_conversation_id <= 0:
		current_conversation_id = conversation_id
	_clear_bubbles()
	for item in messages:
		if not (item is Dictionary):
			continue
		var role := "你" if str(item.get("role", "")) == "user" else "洛天依"
		_append_bubble(role, str(item.get("text", "")), _short_time(str(item.get("createdAt", ""))))
	_show_pending_card()
	_scroll_to_bottom()


func add_message(role: String, text: String, conversation_id: int = -1, foreground: bool = true) -> void:
	if conversation_id > 0 and (not new_session_request.is_empty() or (current_conversation_id <= 0 and not foreground)):
		return
	var safe_text := text.strip_edges()
	if safe_text.is_empty():
		return
	if conversation_id > 0 and current_conversation_id > 0 and conversation_id != current_conversation_id:
		return
	# zcode: adopt an unknown fresh-session id so follow-up messages stay in
	# the same conversation instead of opening yet another page each turn
	if conversation_id > 0 and current_conversation_id <= 0:
		current_conversation_id = conversation_id
	var time_text := Time.get_time_string_from_system().substr(0, 5)
	_append_bubble(role, safe_text, time_text, foreground)
	if foreground:
		_scroll_to_bottom()


func show_error(message: String) -> void:
	add_message("系统", message)
	chat_status.text = message


func get_current_conversation_id() -> int:
	return current_conversation_id


func _upsert_session(conversation_id: int, title: String) -> void:
	for item in sessions:
		if int(item["id"]) == conversation_id:
			item["title"] = title
			return
	sessions.push_front({"id": conversation_id, "title": title})


func _sync_session_options() -> void:
	# 会话的查看与切换统一走手帐窗口
	if history_page != null and history_page.visible and history_search != null:
		_refresh_history_list(history_search.text)
	if journal_count_label != null:
		journal_count_label.text = "一起聊过 %d 段对话" % sessions.size()
	if journal_days_page != null and journal_tab == "days":
		_render_days_page()


func _on_new_session_pressed() -> void:
	# zcode: flip locally FIRST - opening a fresh page must never depend on the
	# Core broadcast round-trip (a dropped session.switched used to leave the
	# button dead). Empty id = next outgoing message opens a brand-new session
	# (send_chat_message omits conversationId), and the late session.switched
	# from Core merely realigns ids when it arrives.
	current_conversation_id = -1
	_clear_bubbles()
	chat_status.text = "新的一页翻开啦，想聊点什么？"
	new_session_request = "new-%d-%d" % [get_instance_id(), Time.get_ticks_usec()]
	avatar.request_new_session(new_session_request)


func _on_delete_session_pressed() -> void:
	if current_conversation_id <= 0:
		chat_status.text = "当前没有可删除的会话"
		return
	_show_delete_dialog()


func _on_card_delete_pressed(conversation_id: int) -> void:
	_show_delete_dialog(conversation_id)


func _show_delete_dialog(session_id: int = -1) -> void:
	if delete_overlay != null:
		return
	_pending_delete_id = session_id
	var host: Control = journal_overlay if session_id > 0 and journal_overlay != null else chat_overlay
	delete_overlay = ColorRect.new()
	delete_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	delete_overlay.color = Color(0.0, 0.0, 0.0, 0.38)
	delete_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	delete_overlay.gui_input.connect(_on_delete_overlay_input)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_PASS
	var card := _card(18.0, 20.0, "panel")
	card.custom_minimum_size = Vector2(300.0, 0.0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.add_child(kit.label("删除这段对话？", 17, "text", true))
	var target_id := session_id if session_id > 0 else current_conversation_id
	var body: Label = kit.label("「%s」删除后就找不回来了。" % _session_title_of(target_id), 14, "text2")
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(260.0, 0.0)
	box.add_child(body)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 8)
	buttons.add_child(_ghost_button("不了", _hide_delete_dialog))
	buttons.add_child(_danger_button("删除", _on_delete_confirmed))
	box.add_child(buttons)
	_card_body(card).add_child(box)
	center.add_child(card)
	delete_overlay.add_child(center)
	host.add_child(delete_overlay)


func _hide_delete_dialog() -> void:
	if delete_overlay != null:
		delete_overlay.queue_free()
		delete_overlay = null


func _on_delete_overlay_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_hide_delete_dialog()


func _on_delete_confirmed() -> void:
	_hide_delete_dialog()
	# zcode: journal cards pass an explicit id; the header button keeps the
	# current-chat semantics via _pending_delete_id = -1
	var target := _pending_delete_id if _pending_delete_id > 0 else current_conversation_id
	_pending_delete_id = -1
	if target > 0:
		avatar.request_delete_session(target)


func on_session_title(conversation_id: int, title: String) -> void:
	if title.strip_edges().is_empty():
		return
	_upsert_session(conversation_id, title)
	_sync_session_options()


func _session_title_of(conversation_id: int) -> String:
	for item in sessions:
		if int(item["id"]) == conversation_id:
			return str(item["title"])
	return "当前会话" if conversation_id == current_conversation_id else "这段对话"


func on_session_deleted(conversation_id: int) -> void:
	var kept: Array = []
	for item in sessions:
		if int(item["id"]) != conversation_id:
			kept.append(item)
	sessions = kept
	pending_actions.erase(conversation_id)
	if current_conversation_id == conversation_id:
		current_conversation_id = -1
	_sync_session_options()
	chat_status.text = "已删除会话"


func on_wake_triggered() -> void:
	_open_chat()
	chat_status.text = "嗨～我在听，请讲"


func on_wake_idle() -> void:
	chat_status.text = "我在呢，想说什么随时再喊我哦"


func on_agent_tool(tool: String, ok: bool, outcome: String = "") -> void:
	if tool_diagnostics:
		_record_tool_call(tool, ok, outcome)


# ---------------------------------------------------------------- 状态 / 字幕

func on_agent_state(next_state: String) -> void:
	agent_state = next_state
	if header_status != null:
		_refresh_header_status()
	if next_state in ["thinking", "working"]:
		_set_typing(chat_visible or bubbles_box != null)
	else:
		_set_typing(false)
	_update_status_tag()


func on_core_status(next_state: String) -> void:
	if next_state == core_state:
		return
	core_state = next_state
	core_seen = core_seen or next_state == "online"
	_refresh_header_status()
	_update_status_tag()


func _refresh_header_status() -> void:
	if header_status == null:
		return
	var text: String = STATE_TEXT.get(agent_state, "在听你说")
	var color := COLOR_OK
	if core_state in ["offline", "connecting"]:
		text = "刚断开，正在重新连" if core_seen else "正在醒过来…"
		color = Color("#9AA3B5")
	elif _current_pending().size() > 0:
		text = "在等你点头"
		color = kit.c("gold")
	elif agent_state != "idle":
		color = kit.c("accent_soft")
	header_status.text = text
	header_dot.add_theme_color_override("font_color", color)


func on_speech_part(text: String, duration_ms: int = 0) -> void:
	var line := text.strip_edges()
	if subtitle == null or line.is_empty() or not bool(kit.pref("subtitles")) or chat_visible:
		return
	subtitle_label.text = line
	subtitle_label.custom_minimum_size = Vector2(minf(kit.text_width(line, 16) + 4.0, 300.0), 0.0)
	subtitle_label.visible_ratio = 0.0
	subtitle.visible = true
	subtitle.modulate.a = 1.0
	_place_subtitle()
	if subtitle_tween != null:
		subtitle_tween.kill()
	var speak := clampf(float(duration_ms) / 1000.0 if duration_ms > 0 else line.length() * 0.18, 0.6, 30.0)
	subtitle_tween = create_tween()
	subtitle_tween.tween_property(subtitle_label, "visible_ratio", 1.0, speak * 0.85)
	subtitle_tween.tween_interval(speak * 0.15 + 1.6)
	subtitle_tween.tween_property(subtitle, "modulate:a", 0.0, 0.35)
	subtitle_tween.tween_callback(func() -> void: subtitle.visible = false)


func _build_subtitle() -> void:
	subtitle = _card(20.0, 0.0, "panel")
	subtitle.theme = kit.theme
	subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var margin: MarginContainer = _card_body(subtitle)
	_margins(margin, 16, 10, 16, 12)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var who := HBoxContainer.new()
	who.add_theme_constant_override("separation", 5)
	who.add_child(KIT_SCRIPT.Icon.new(kit, "note", 14.0, "accent"))
	who.add_child(kit.label("洛天依", 12, "accent", true))
	who.add_child(KIT_SCRIPT.Sparkle.new(kit, 9.0, "spark2", 0.6))
	box.add_child(who)
	subtitle_label = kit.label("", 16, "text")
	subtitle_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(subtitle_label)
	margin.add_child(box)
	_ignore_mouse(subtitle)
	subtitle.visible = false
	add_child(subtitle)


func _place_subtitle() -> void:
	if subtitle == null:
		return
	var s: float = kit.ui_scale()
	subtitle.scale = Vector2(s, s)
	subtitle.reset_size()
	var sz: Vector2 = subtitle.get_combined_minimum_size() * s
	var lo := Vector2(SCREEN_MARGIN, SCREEN_MARGIN) - canvas_origin
	var hi := _view_size() - Vector2(SCREEN_MARGIN, SCREEN_MARGIN) - canvas_origin
	subtitle.position = Vector2(
		clampf(AVATAR_CENTER_X - sz.x * 0.5, lo.x, maxf(lo.x, hi.x - sz.x)),
		clampf(AVATAR_HEAD_TOP - 6.0 - sz.y, lo.y, maxf(lo.y, hi.y - sz.y))
	)


func _build_status_tag() -> void:
	status_tag = PanelContainer.new()
	status_tag.theme = kit.theme
	var style: StyleBoxFlat = kit.box("panel", 14.0, "line", 1, 6)
	style.content_margin_left = 12.0
	style.content_margin_right = 12.0
	style.content_margin_top = 3.0
	style.content_margin_bottom = 4.0
	status_tag.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	status_tag_dot = Label.new()
	status_tag_dot.text = "●"
	status_tag_dot.add_theme_font_size_override("font_size", 9)
	row.add_child(status_tag_dot)
	status_tag_label = kit.label("", 12, "text2")
	row.add_child(status_tag_label)
	status_tag.add_child(row)
	_ignore_mouse(status_tag)
	add_child(status_tag)
	_update_status_tag()


func _update_status_tag() -> void:
	if status_tag == null:
		return
	var text := ""
	var color: Color = kit.c("accent_soft")
	if core_state in ["offline", "connecting"]:
		text = "刚断开，正在重新连" if core_seen else "正在醒过来…"
		color = Color("#9AA3B5")
	elif TAG_TEXT.has(agent_state):
		text = TAG_TEXT[agent_state]
		if agent_state == "error":
			color = COLOR_DANGER
	status_tag.visible = bool(kit.pref("status_tag")) and not text.is_empty()
	status_tag_label.text = text
	status_tag_dot.add_theme_color_override("font_color", color)
	_place_status_tag()


func _place_status_tag() -> void:
	if status_tag == null:
		return
	var s: float = kit.ui_scale()
	status_tag.scale = Vector2(s, s)
	status_tag.reset_size()
	var sz: Vector2 = status_tag.get_combined_minimum_size() * s
	var hi := _view_size() - Vector2(SCREEN_MARGIN, SCREEN_MARGIN) - canvas_origin
	status_tag.position = Vector2(AVATAR_CENTER_X - sz.x * 0.5, minf(AVATAR_FEET + 6.0, hi.y - sz.y))


# ---------------------------------------------------------------- 工具活动卡（开发者模式）

# 同一回合的工具调用聚合成一张卡片，插在气泡流里；
# 用户发送新消息或切换会话时开新卡，参照 chatbox Work Mode 的单行时间线。

func _record_tool_call(tool: String, ok: bool, outcome: String) -> void:
	if bubbles_box == null:
		return
	if tool_card == null or not is_instance_valid(tool_card):
		_append_tool_card()
	_remove_empty_hint()
	tool_call_count += 1
	tool_count_label.text = "%d 次调用" % tool_call_count
	_append_tool_row(tool, ok, outcome)
	_stick_scroll_if_needed()


func _reset_tool_activity() -> void:
	tool_card = null
	tool_rows_box = null
	tool_count_label = null
	tool_call_count = 0


func _append_tool_card() -> void:
	_remove_empty_hint()
	tool_card = PanelContainer.new()
	tool_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var style: StyleBoxFlat = kit.box("panel2", 12.0, "line", 1)
	style.content_margin_left = 12.0
	style.content_margin_right = 12.0
	style.content_margin_top = 8.0
	style.content_margin_bottom = 8.0
	tool_card.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	tool_card.add_child(box)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	var title: Label = kit.label("工具活动 · 开发者模式", 12, "accent")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	tool_count_label = kit.label("动手中…", 12, "text3")
	header.add_child(tool_count_label)
	box.add_child(header)
	tool_rows_box = VBoxContainer.new()
	tool_rows_box.add_theme_constant_override("separation", 4)
	box.add_child(tool_rows_box)
	bubbles_box.add_child(tool_card)
	tool_call_count = 0


func _append_tool_row(tool: String, ok: bool, outcome: String) -> void:
	var parts := _tool_badge_parts(tool)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var badge := PanelContainer.new()
	var badge_style: StyleBoxFlat = kit.box("chip", 6.0)
	badge_style.content_margin_left = 6.0
	badge_style.content_margin_right = 6.0
	badge_style.content_margin_top = 1.0
	badge_style.content_margin_bottom = 1.0
	badge.add_theme_stylebox_override("panel", badge_style)
	badge.add_child(kit.label(str(parts[0]), 11, "accent"))
	row.add_child(badge)
	var name_label: Label = kit.label(str(parts[1]), 13, "text")
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	var state: String = outcome if not outcome.is_empty() else ("succeeded" if ok else "failed")
	var mark: String = {"succeeded":"✓","failed":"✗","awaiting_confirmation":"待确认","cancelled":"已取消",
		"expired":"已过期","executing":"执行中","unknown":"结果未知"}.get(state,"未执行")
	var mark_label := Label.new()
	mark_label.text = mark
	mark_label.add_theme_font_size_override("font_size", 13)
	mark_label.add_theme_color_override("font_color", COLOR_DANGER if state == "failed" else (COLOR_OK if ok else kit.c("text3")))
	row.add_child(mark_label)
	tool_rows_box.add_child(row)


func _tool_badge_parts(tool: String) -> Array:
	if tool.begins_with("mcp__"):
		var rest := tool.trim_prefix("mcp__")
		var parts := rest.split("__", true, 1)
		if parts.size() == 2:
			var label: String = MCP_SERVER_LABELS.get(str(parts[0]).to_lower(), str(parts[0]).capitalize())
			return [label, str(parts[1])]
		return ["MCP", rest]
	return ["本地", tool]


# ---------------------------------------------------------------- 动手前确认卡

func on_permission_pending(conversation_id: int, actions: Array) -> void:
	pending_actions[conversation_id] = actions
	if conversation_id == current_conversation_id:
		_show_pending_card()
	_refresh_header_status()


func _current_pending() -> Array:
	return pending_actions.get(current_conversation_id, []) if current_conversation_id > 0 else []


func _show_pending_card() -> void:
	if bubbles_box == null:
		return
	if approval_card != null and is_instance_valid(approval_card) and not approval_card.has_meta("answered"):
		approval_card.queue_free()
		approval_card = null
	var actions := _current_pending()
	if actions.is_empty():
		return
	_remove_empty_hint()
	approval_card = _make_approval_card(actions)
	bubbles_box.add_child(approval_card)
	_stick_scroll_if_needed()
	_refresh_header_status()


func _make_approval_card(actions: Array) -> Control:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var style: StyleBoxFlat = kit.box("panel2", 16.0, "line", 1)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 0.0
	style.content_margin_bottom = 12.0
	card.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var ribbon_holder := Control.new()
	ribbon_holder.custom_minimum_size = Vector2(20.0, 30.0)
	ribbon_holder.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var ribbon := KIT_SCRIPT.Fill.new(kit, "btn_a", "btn_b", 0.0)
	ribbon.ribbon = true
	ribbon.show_behind_parent = false
	ribbon_holder.add_child(ribbon)
	row.add_child(ribbon_holder)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 4)
	box.add_child(spacer)
	var question: String
	if actions.size() == 1:
		question = "我想%s，可以吗？" % _describe_action(actions[0])
	else:
		question = "我想做这 %d 件事，你看看哪件可以：" % actions.size()
	var ask: Label = kit.label(question, 15, "text")
	ask.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ask.custom_minimum_size = Vector2(240.0, 0.0)
	box.add_child(ask)
	var buttons := HFlowContainer.new()
	buttons.add_theme_constant_override("h_separation", 8)
	buttons.add_theme_constant_override("v_separation", 6)
	if actions.size() == 1:
		buttons.add_child(_primary_button("好呀", _answer_permission.bind(card, "确认", "你同意了 · " + _describe_action(actions[0]))))
		buttons.add_child(_ghost_button("先别", _answer_permission.bind(card, "取消", "你说先别 · 没有执行")))
	else:
		# With several displayed tickets Core binds nothing to a bare "确认";
		# it needs actions.NUMBERED_APPROVAL ("确认第N项", N = 1..9). The rest
		# come back as a fresh permission.pending after each answer.
		for i in range(mini(actions.size(), 9)):
			var line: Label = kit.label("%d. %s" % [i + 1, _describe_action(actions[i])], 13, "text2")
			line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			box.add_child(line)
			buttons.add_child(_primary_button("可以第 %d 件" % (i + 1), _answer_permission.bind(card, "确认第%d项" % (i + 1),
				"你同意了第 %d 件 · %s" % [i + 1, _describe_action(actions[i])])))
		buttons.add_child(_ghost_button("都先别", _answer_permission.bind(card, "取消", "你说先别 · 都没有执行")))
	box.add_child(buttons)
	var details := VBoxContainer.new()
	details.add_theme_constant_override("separation", 3)
	details.visible = false
	for action in actions:
		var what: Label = kit.label("要做的事：" + _describe_action(action), 12, "text2")
		what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		details.add_child(what)
		if tool_diagnostics:
			var raw: Label = kit.label("工具 %s · 参数 %s" % [str(action.get("tool", "")), JSON.stringify(action.get("arguments", {})).left(240)], 11, "text3")
			raw.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
			details.add_child(raw)
	var more := _link_button("要做什么？", func() -> void:
		details.visible = not details.visible
		_stick_scroll_if_needed())
	buttons.add_child(more)
	box.add_child(details)
	row.add_child(box)
	card.add_child(row)
	return card


func _answer_permission(card: Control, reply: String, receipt: String) -> void:
	if not is_instance_valid(card) or card.has_meta("answered"):
		return
	if core_state in ["offline", "connecting"]:
		chat_status.text = "还没连上她，等连上了再回答吧"
		return
	if not _send_text(reply):
		return
	_settle_card(card, receipt)


func _settle_card(card: Control, receipt: String) -> void:
	card.set_meta("answered", true)
	for child in card.get_children():
		child.queue_free()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.add_child(KIT_SCRIPT.Icon.new(kit, "check", 16.0, "accent"))
	row.add_child(kit.label(receipt, 13, "text2"))
	card.add_child(row)
	if card == approval_card:
		approval_card = null


func _describe_action(action: Variant) -> String:
	if not (action is Dictionary):
		return "做一件事"
	var tool := str(action.get("tool", ""))
	var args: Dictionary = action.get("arguments", {}) if action.get("arguments") is Dictionary else {}
	var target := ""
	for key in ["url", "query", "path", "command", "to", "repo", "name"]:
		if args.has(key):
			target = str(args[key]).strip_edges()
			break
	if target.length() > 60:
		target = target.left(57) + "…"
	if tool == "public_web_search" or tool.ends_with("search"):
		return "上网搜一下「%s」" % target if target != "" else "上网搜一下"
	if tool.begins_with("mcp__browser__"):
		return "用浏览器看看 %s" % target if target != "" else "用浏览器看看网页"
	if tool == "write_file":
		return "写入文件 %s" % target
	if tool == "run_command":
		return "运行命令 %s" % target
	if tool.begins_with("mcp__gmail__"):
		return "处理你的邮件"
	if tool.begins_with("mcp__github__"):
		return "在 GitHub 上操作 %s" % target
	if tool.begins_with("mcp__drive__"):
		return "处理网盘里的文件"
	return "用一下「%s」" % str(_tool_badge_parts(tool)[1])


# ---------------------------------------------------------------- 思考强度

func _effort_button_text() -> String:
	return "%s · %s" % [EFFORT_LABELS[effort_level], EFFORT_TAGS[effort_level]]


func _effort_knob_texture(level: String) -> Texture2D:
	var path := "res://assets/effort/%s.png" % level
	if ResourceLoader.exists(path):
		return load(path)
	return avatar_texture


func _open_effort_popover() -> void:
	if effort_overlay != null or chat_overlay == null:
		return
	effort_overlay = Control.new()
	effort_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	effort_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	effort_overlay.gui_input.connect(_on_effort_overlay_input)
	var card := _card(18.0, 10.0, "panel")
	card.position = Vector2(14.0, maxf(8.0, chat_panel.size.y - 380.0))
	card.custom_minimum_size = Vector2(CHAT_SIZE.x - 28.0, 0.0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var title := HBoxContainer.new()
	title.add_theme_constant_override("separation", 6)
	title.add_child(kit.label("思考强度", 13, "text2", true))
	title.add_child(KIT_SCRIPT.Sparkle.new(kit, 10.0, "gold", 0.4))
	box.add_child(title)
	effort_options_box = VBoxContainer.new()
	effort_options_box.add_theme_constant_override("separation", 4)
	for level in EFFORT_ORDER:
		effort_options_box.add_child(_make_effort_option(level))
	box.add_child(effort_options_box)
	box.add_child(KIT_SCRIPT.Rule.new(kit, "line"))
	var foot: Label = kit.label("只影响接下来的对话；默认值在 设置 › 对话 里改。", 12, "text3")
	foot.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	foot.custom_minimum_size = Vector2(CHAT_SIZE.x - 60.0, 0.0)
	box.add_child(foot)
	_card_body(card).add_child(box)
	effort_overlay.add_child(card)
	chat_overlay.add_child(effort_overlay)
	card.reset_size()
	card.position.y = maxf(8.0, chat_panel.size.y - 112.0 - card.get_combined_minimum_size().y)


func _make_effort_option(level: String) -> Button:
	var option := Button.new()
	option.name = level
	option.flat = true
	option.focus_mode = Control.FOCUS_NONE
	option.custom_minimum_size = Vector2(0.0, 80.0)
	var selected := level == effort_level
	for state in ["normal", "hover", "pressed", "focus"]:
		option.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var fill := KIT_SCRIPT.Fill.new(kit, "chip", "chip", 14.0)
	fill.border_key = "accent_soft" if selected else ""
	fill.border_width = 1.5
	fill.visible = selected
	option.add_child(fill)
	option.mouse_entered.connect(func() -> void: fill.visible = true)
	option.mouse_exited.connect(func() -> void: fill.visible = level == effort_level)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margins(margin, 10, 6, 12, 6)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var icon := TextureRect.new()
	icon.texture = _effort_knob_texture(level)
	icon.custom_minimum_size = Vector2(50.0, 50.0)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	var text_box := VBoxContainer.new()
	text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_box.alignment = BoxContainer.ALIGNMENT_CENTER
	text_box.add_theme_constant_override("separation", 2)
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 7)
	name_row.add_child(kit.label(EFFORT_LABELS[level], 16, "text"))
	name_row.add_child(_badge(EFFORT_TAGS[level]))
	var bars := KIT_SCRIPT.Bars.new(kit, EFFORT_ORDER.find(level) + 1)
	bars.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_row.add_child(bars)
	text_box.add_child(name_row)
	var hint: Label = kit.label(EFFORT_HINTS[level], 12, "text2")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(200.0, 0.0)
	text_box.add_child(hint)
	row.add_child(text_box)
	var check := KIT_SCRIPT.Icon.new(kit, "check", 18.0, "accent")
	check.visible = selected
	check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(check)
	margin.add_child(row)
	_ignore_mouse(margin)
	option.add_child(margin)
	option.pressed.connect(_select_effort.bind(level))
	return option


func _select_effort(level: String) -> void:
	if level not in EFFORT_ORDER:
		return
	effort_level = level
	_hide_effort_popover()


func _hide_effort_popover() -> void:
	if effort_overlay != null:
		effort_overlay.queue_free()
		effort_overlay = null
	effort_options_box = null
	_refresh_effort_button()


func _refresh_effort_button() -> void:
	if effort_button == null:
		return
	effort_button.text = _effort_button_text()
	effort_button.icon = _effort_knob_texture(effort_level)
	effort_button.tooltip_text = "思考强度：%s（%s）\n%s" % [EFFORT_LABELS[effort_level], EFFORT_TAGS[effort_level], EFFORT_HINTS[effort_level]]


func _on_effort_overlay_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		_hide_effort_popover()


# ---------------------------------------------------------------- 天依的手帐（独立窗口）

func _toggle_history_page() -> void:
	if history_page != null and history_page.visible:
		_close_history_page()
		return
	_open_history_page()


func _open_history_page(tab: String = "") -> void:
	if journal_window == null:
		_build_journal()
	if tab != "":
		journal_tab = tab
	history_page.visible = true
	_show_journal_tab(journal_tab)
	if history_search != null:
		_refresh_history_list(history_search.text)
	journal_count_label.text = "一起聊过 %d 段对话" % sessions.size()
	_show_window(journal_window, JOURNAL_SIZE)
	avatar.request_session_list()


func _close_history_page() -> void:
	if history_page != null:
		history_page.visible = false
	if journal_window != null:
		journal_window.hide()
	if delete_overlay != null and delete_overlay.get_parent() == journal_overlay:
		_hide_delete_dialog()


func _build_journal() -> void:
	var shell := _make_window("天依的手帐", JOURNAL_SIZE, _close_history_page)
	journal_window = shell["window"]
	history_page = shell["card"]
	journal_overlay = shell["overlay"]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	shell["body"].add_child(row)

	var cover := KIT_SCRIPT.ArtCover.new(kit, [22.0, 0.0, 0.0, 22.0])
	cover.custom_minimum_size = Vector2(310.0, 0.0)
	cover.mouse_filter = Control.MOUSE_FILTER_STOP
	_drag_handle(cover, journal_window)
	var caption := VBoxContainer.new()
	caption.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	caption.offset_left = 26.0
	caption.offset_right = -22.0
	caption.offset_top = -170.0
	caption.offset_bottom = -26.0
	caption.alignment = BoxContainer.ALIGNMENT_END
	caption.add_theme_constant_override("separation", 6)
	var title := Label.new()
	title.text = "天依的手帐"
	title.add_theme_font_override("font", kit.font_serif)
	title.add_theme_font_size_override("font_size", 32)
	title.add_theme_color_override("font_color", Color.WHITE)
	title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.5))
	caption.add_child(title)
	var sub := Label.new()
	sub.text = "我们聊过的、留下的，\n还有那些重要的日子。"
	sub.add_theme_font_size_override("font_size", 15)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
	caption.add_child(sub)
	var chip := PanelContainer.new()
	chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var chip_style := StyleBoxFlat.new()
	chip_style.bg_color = Color(1, 1, 1, 0.16)
	chip_style.border_color = Color(1, 1, 1, 0.35)
	chip_style.set_border_width_all(1)
	chip_style.set_corner_radius_all(14)
	chip_style.content_margin_left = 14.0
	chip_style.content_margin_right = 14.0
	chip_style.content_margin_top = 4.0
	chip_style.content_margin_bottom = 5.0
	chip.add_theme_stylebox_override("panel", chip_style)
	journal_count_label = Label.new()
	journal_count_label.add_theme_font_size_override("font_size", 14)
	journal_count_label.add_theme_color_override("font_color", Color("#FFE7A3"))
	chip.add_child(journal_count_label)
	caption.add_child(chip)
	_ignore_mouse(caption)
	cover.add_child(caption)
	var cover_star := KIT_SCRIPT.Sparkle.new(kit, 14.0, "spark", 0.3)
	cover_star.position = Vector2(18.0, 18.0)
	cover.add_child(cover_star)
	row.add_child(cover)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 0)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	var tabs_margin := MarginContainer.new()
	_margins(tabs_margin, 18, 0, 12, 0)
	tabs_margin.mouse_filter = Control.MOUSE_FILTER_STOP
	_drag_handle(tabs_margin, journal_window)
	for tab in [["conv", "我们的对话"], ["memory", "她记得的事"], ["days", "我们的日子"]]:
		var button := _ribbon_tab(str(tab[1]), _show_journal_tab.bind(str(tab[0])))
		journal_tab_buttons[str(tab[0])] = button
		tabs.add_child(button)
	var tab_spacer := Control.new()
	tab_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tabs.add_child(tab_spacer)
	var close := _icon_button("close", "关闭（Esc）", _close_history_page)
	close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tabs.add_child(close)
	tabs_margin.add_child(tabs)
	right.add_child(tabs_margin)

	var pages := MarginContainer.new()
	pages.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_margins(pages, 22, 14, 20, 18)
	journal_conv_page = VBoxContainer.new()
	journal_conv_page.add_theme_constant_override("separation", 10)
	history_search = LineEdit.new()
	history_search.placeholder_text = "搜索聊过的内容…"
	history_search.custom_minimum_size = Vector2(0.0, 40.0)
	history_search.clear_button_enabled = true
	history_search.right_icon = null
	history_search.text_changed.connect(_refresh_history_list)
	journal_conv_page.add_child(history_search)
	history_list_box = VBoxContainer.new()
	history_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	history_list_box.add_theme_constant_override("separation", 4)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.add_child(history_list_box)
	journal_conv_page.add_child(scroll)
	pages.add_child(journal_conv_page)
	var days_scroll := ScrollContainer.new()
	days_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	journal_days_page = VBoxContainer.new()
	journal_days_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	journal_days_page.add_theme_constant_override("separation", 10)
	days_scroll.add_child(journal_days_page)
	days_scroll.name = "DaysScroll"
	pages.add_child(days_scroll)
	var memory_scroll := ScrollContainer.new()
	memory_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	journal_memory_page = VBoxContainer.new()
	journal_memory_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	journal_memory_page.add_theme_constant_override("separation", 8)
	memory_scroll.add_child(journal_memory_page)
	pages.add_child(memory_scroll)
	right.add_child(pages)
	row.add_child(right)


func _show_journal_tab(tab: String) -> void:
	journal_tab = tab
	for key in journal_tab_buttons:
		_set_ribbon_selected(journal_tab_buttons[key], key == tab)
	if journal_conv_page == null:
		return
	journal_conv_page.visible = tab == "conv"
	journal_days_page.get_parent().visible = tab == "days"
	journal_memory_page.get_parent().visible = tab == "memory"
	if tab in ["memory", "days"] and avatar.has_method("request_memories"):
		avatar.request_memories()
	if tab == "days":
		_render_days_page()
	elif tab == "memory":
		memory_editing = 0
		memory_forgetting = 0
		_render_memory_page()


func on_memories(items: Array, problem: String = "") -> void:
	memories = items
	memories_loaded = true
	memory_problem = problem
	if journal_window == null or not journal_window.visible:
		return
	# A push from Core must not wipe a sentence the user is rewriting.
	if journal_tab == "memory" and memory_editing == 0:
		_render_memory_page()
	elif journal_tab == "days":
		_render_days_page()


func on_companion_settings(proactive: bool) -> void:
	proactive_on = proactive
	if settings_window != null and settings_window.visible and settings_section == "care":
		_render_settings()


func _render_memory_page() -> void:
	if journal_memory_page == null:
		return
	for child in journal_memory_page.get_children():
		journal_memory_page.remove_child(child)
		child.queue_free()
	if not memory_problem.is_empty():
		var warning: Label = kit.label(memory_problem, 13, "accent")
		warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		journal_memory_page.add_child(warning)
	var groups := {"约好的和快到的": [], "你最近的事": [], "关于你": []}
	for item in memories:
		if item is Dictionary:
			groups[_memory_group(item)].append(item)
	for group_name in groups:
		if groups[group_name].is_empty():
			continue
		journal_memory_page.add_child(kit.label("♪ " + group_name, 13, "text2", true))
		for item in groups[group_name]:
			journal_memory_page.add_child(_memory_row(item))
	if memories.is_empty():
		var empty: Label = kit.label("还没有记下什么，多和她聊聊就有了。" if memories_loaded else "正在翻她的小本子…", 14, "text3")
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.custom_minimum_size = Vector2(0.0, 120.0)
		empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		journal_memory_page.add_child(empty)
	var note: Label = kit.label("她会自己从聊天里记下这些，记错了可以改，不想让她记着就让她忘掉。密码、证件号这类她从来不记。", 12, "text3")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	journal_memory_page.add_child(note)


func _memory_group(item: Dictionary) -> String:
	var kind := str(item.get("kind", "fact"))
	if kind == "fact":
		return "关于你"
	return "你最近的事" if bool(item.get("past", false)) or _text_or_empty(item.get("dueOn")).is_empty() and kind == "event" else "约好的和快到的"


func _text_or_empty(value: Variant) -> String:
	return "" if value == null else str(value)


func _memory_row(item: Dictionary) -> Control:
	var id := int(item.get("id", 0))
	var card := PanelContainer.new()
	card.name = "memory_%d" % id
	var style: StyleBoxFlat = kit.box("panel2", 14.0, "accent_soft" if id in [memory_editing, memory_forgetting] else "line", 1)
	style.content_margin_left = 14.0
	style.content_margin_right = 10.0
	style.content_margin_top = 9.0
	style.content_margin_bottom = 9.0
	card.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	card.add_child(row)
	if id == memory_editing:
		var field := LineEdit.new()
		field.name = "MemoryField"
		field.text = str(item.get("text", ""))
		field.max_length = 200
		field.custom_minimum_size = Vector2(0.0, 36.0)
		field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var save := func() -> void: _save_memory(id, field.text)
		field.text_submitted.connect(func(_t: String) -> void: save.call())
		row.add_child(field)
		row.add_child(_primary_button("改好了", save))
		row.add_child(_ghost_button("算了", func() -> void:
			memory_editing = 0
			_render_memory_page()))
		field.ready.connect(func() -> void:
			field.grab_focus()
			field.caret_column = field.text.length())
		return card
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", 2)
	var text: Label = kit.label(str(item.get("text", "")), 15, "text")
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_child(text)
	var due := _text_or_empty(item.get("dueOn"))
	var saved := _text_or_empty(item.get("savedOn"))
	var caption := _short_date(due) if not due.is_empty() else ("%s记下的" % _short_date(saved) if not saved.is_empty() else "")
	if not caption.is_empty():
		words.add_child(kit.label(caption, 12, "text3"))
	row.add_child(words)
	if id == memory_forgetting:
		row.add_child(kit.label("真的忘掉吗？", 13, "text2"))
		row.add_child(_danger_button("忘掉", func() -> void:
			memory_forgetting = 0
			_tell_memory(avatar.has_method("forget_memory") and avatar.forget_memory(id))))
		row.add_child(_ghost_button("留着", func() -> void:
			memory_forgetting = 0
			_render_memory_page()))
	else:
		row.add_child(_link_button("改", func() -> void:
			memory_editing = id
			memory_forgetting = 0
			_render_memory_page()))
		row.add_child(_link_button("忘掉", func() -> void:
			memory_forgetting = id
			memory_editing = 0
			_render_memory_page()))
	return card


func _save_memory(id: int, text: String) -> void:
	var cleaned := text.strip_edges()
	if cleaned.is_empty():
		return
	memory_editing = 0
	_tell_memory(avatar.has_method("edit_memory") and avatar.edit_memory(id, cleaned))


func _tell_memory(sent: bool) -> void:
	memory_problem = "" if sent else "还没连上她，这次没有改成。"
	_render_memory_page()


func _short_date(iso: String) -> String:
	var parts := iso.split("-")
	if parts.size() < 3:
		return iso
	var today := Time.get_date_dict_from_system()
	var text := "%d 月 %d 日" % [int(parts[1]), int(parts[2])]
	return text if int(parts[0]) == int(today.year) else "%d 年 %s" % [int(parts[0]), text]


func _days_to_date(iso: String) -> int:
	var today := Time.get_unix_time_from_datetime_string(Time.get_date_string_from_system() + "T00:00:00")
	return int(round((Time.get_unix_time_from_datetime_string(iso + "T00:00:00") - today) / 86400.0))


func _refresh_history_list(filter: String = "") -> void:
	if history_list_box == null:
		return
	for child in history_list_box.get_children():
		history_list_box.remove_child(child)
		child.queue_free()

	var today_start := _day_start_utc(0)
	var yesterday_start := _day_start_utc(1)
	var week_start := _day_start_utc(6)
	var groups := {
		"今天": [], "昨天": [], "七天内": [], "更早": [],
	}
	for session in sessions:
		var title := str(session.get("title", ""))
		if filter.strip_edges() != "" and title.findn(filter.strip_edges()) < 0:
			continue
		var group := _history_group_of(str(session.get("updated", "")), today_start, yesterday_start, week_start)
		groups[group].append(session)

	var visible_count := 0
	for group_name in ["今天", "昨天", "七天内", "更早"]:
		var items: Array = groups[group_name]
		if items.is_empty():
			continue
		var header: Label = kit.label("♪ " + group_name, 13, "text2", true)
		history_list_box.add_child(header)
		for session in items:
			history_list_box.add_child(_make_history_card(session))
			visible_count += 1

	if visible_count == 0:
		history_list_box.add_child(_make_history_empty_state(filter))


func _tz_bias_sec() -> float:
	# 系统时区偏移（分钟，东八区为 480）
	var tz := Time.get_time_zone_from_system()
	return float(tz.get("bias", 0)) * 60.0


func _updated_utc(updated: String) -> float:
	# session.updatedAt 由 Core 以 UTC 存储；naive 解析即真 UTC 纪元
	return Time.get_unix_time_from_datetime_string(str(updated).replace(" ", "T").substr(0, 19))


func _day_start_utc(days_ago: int) -> float:
	# 本地零点：按本地墙钟构造 naive，再减时区偏移换回真 UTC
	var d := Time.get_datetime_dict_from_system()
	var naive_midnight := Time.get_unix_time_from_datetime_string(
		"%04d-%02d-%02dT00:00:00" % [d.year, d.month, d.day]
	)
	return naive_midnight - _tz_bias_sec() - days_ago * 86400.0


func _history_group_of(updated: String, today_start: float, yesterday_start: float, week_start: float) -> String:
	var unix := _updated_utc(updated)
	if unix <= 0:
		return "更早"
	if unix >= today_start:
		return "今天"
	if unix >= yesterday_start:
		return "昨天"
	if unix >= week_start:
		return "七天内"
	return "更早"


func _local_dict(updated: String) -> Dictionary:
	var unix := _updated_utc(updated)
	if unix <= 0:
		return {}
	return Time.get_datetime_dict_from_unix_time(int(unix + _tz_bias_sec()))


func _make_history_card(session: Dictionary) -> Control:
	var card := Button.new()
	card.custom_minimum_size = Vector2(0.0, 58.0)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.focus_mode = Control.FOCUS_NONE
	for state in ["normal", "hover", "pressed", "focus"]:
		card.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var fill := KIT_SCRIPT.Fill.new(kit, "panel2", "panel2", 14.0)
	fill.border_key = "line"
	fill.border_width = 1.0
	fill.visible = false
	card.add_child(fill)
	card.mouse_entered.connect(func() -> void: fill.visible = true)
	card.mouse_exited.connect(func() -> void: fill.visible = false)

	var box := HBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 12.0
	box.offset_right = -8.0
	box.add_theme_constant_override("separation", 12)
	card.add_child(box)
	box.add_child(_avatar_chip(32.0))

	var text_box := VBoxContainer.new()
	text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	text_box.add_theme_constant_override("separation", 2)
	var title_label: Label = kit.label(str(session.get("title", "会话")), 15, "text")
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text_box.add_child(title_label)
	var when := _local_dict(str(session.get("updated", "")))
	var when_text := "%02d-%02d %02d:%02d" % [when.month, when.day, when.hour, when.minute] if not when.is_empty() else ""
	text_box.add_child(kit.label(when_text, 12, "text3"))
	box.add_child(text_box)
	_ignore_mouse(box)

	# zcode: per-card delete - the inner Button consumes the click, so it never
	# bubbles into the card's switch-session press
	var card_delete := _icon_button("trash", "删除这段对话", _on_card_delete_pressed.bind(int(session["id"])))
	card_delete.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(card_delete)

	card.pressed.connect(_on_history_card_pressed.bind(int(session["id"])))
	return card


func _make_history_empty_state(filter: String) -> Control:
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 8)
	var tex := _effort_knob_texture("chill")
	if tex != null:
		var sticker := TextureRect.new()
		sticker.texture = tex
		sticker.custom_minimum_size = Vector2(84.0, 84.0)
		sticker.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sticker.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		sticker.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		box.add_child(sticker)
	var hint_text := "没找到和「%s」有关的对话" % filter.strip_edges() if filter.strip_edges() != "" else "还没有对话哦，去和她聊聊吧～"
	var hint: Label = kit.label(hint_text, 14, "text3")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(hint)
	return box


func _on_history_card_pressed(conversation_id: int) -> void:
	_close_history_page()
	if not chat_visible:
		_open_chat()
	if conversation_id == current_conversation_id:
		return
	current_conversation_id = conversation_id
	_sync_session_options()
	_clear_bubbles()
	chat_status.text = "正在翻开这段对话…"
	avatar.request_chat_history(conversation_id)


func _render_days_page() -> void:
	if journal_days_page == null:
		return
	for child in journal_days_page.get_children():
		journal_days_page.remove_child(child)
		child.queue_free()
	var earliest := {}
	var earliest_unix := 0.0
	for session in sessions:
		var unix := _updated_utc(str(session.get("updated", "")))
		if unix > 0 and (earliest_unix <= 0 or unix < earliest_unix):
			earliest_unix = unix
			earliest = _local_dict(str(session.get("updated", "")))
	var hero := KIT_SCRIPT.ArtCover.new(kit, [18.0, 18.0, 18.0, 18.0])
	hero.custom_minimum_size = Vector2(0.0, 150.0)
	var stats := HBoxContainer.new()
	stats.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stats.offset_left = 26.0
	stats.alignment = BoxContainer.ALIGNMENT_BEGIN
	stats.add_theme_constant_override("separation", 36)
	stats.add_child(_hero_stat(str(sessions.size()), "段对话"))
	if not earliest.is_empty():
		var days := int((Time.get_unix_time_from_system() - earliest_unix) / 86400.0) + 1
		stats.add_child(_hero_stat(str(days), "天前的第一段留存对话"))
	hero.add_child(stats)
	journal_days_page.add_child(hero)

	journal_days_page.add_child(kit.label("♪ 重要的日子", 13, "text2", true))
	var items: Array = []
	items.append({"m": TIANYI_BIRTHDAY.x, "d": TIANYI_BIRTHDAY.y, "t": "天依的生日", "s": "记得来陪我过呀～"})
	if not earliest.is_empty():
		items.append({"m": int(earliest.month), "d": int(earliest.day), "t": "第一段留存对话的纪念日", "s": "%d 年 · 手帐里最早的一页" % int(earliest.year)})
	for item in items:
		item["left"] = _days_until(int(item["m"]), int(item["d"]))
	for memory_item in memories:
		var due := _text_or_empty(memory_item.get("dueOn"))
		if due.is_empty() or bool(memory_item.get("past", false)):
			continue
		var parts := due.split("-")
		if parts.size() == 3:
			items.append({"m": int(parts[1]), "d": int(parts[2]), "t": str(memory_item.get("text", "")),
				"s": "约好的" if str(memory_item.get("kind", "")) == "promise" else "你跟她说过的", "left": _days_to_date(due)})
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["left"]) < int(b["left"]))
	for item in items:
		journal_days_page.add_child(_day_row(item))
	var note: Label = kit.label("聊天时说过的考试、出门、约定，她记下后会自己出现在这里。", 12, "text3")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	journal_days_page.add_child(note)


func _hero_stat(value: String, caption: String) -> Control:
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 0)
	var big := Label.new()
	big.text = value
	big.add_theme_font_override("font", kit.font_serif)
	big.add_theme_font_size_override("font_size", 38)
	big.add_theme_color_override("font_color", Color("#FFE7A3"))
	big.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
	box.add_child(big)
	var small := Label.new()
	small.text = caption
	small.add_theme_font_size_override("font_size", 13)
	small.add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
	box.add_child(small)
	return box


func _days_until(month: int, day: int) -> int:
	var now := Time.get_datetime_dict_from_system()
	var today := Time.get_unix_time_from_datetime_string("%04d-%02d-%02dT00:00:00" % [now.year, now.month, now.day])
	var target := Time.get_unix_time_from_datetime_string("%04d-%02d-%02dT00:00:00" % [now.year, month, day])
	if target < today:
		target = Time.get_unix_time_from_datetime_string("%04d-%02d-%02dT00:00:00" % [int(now.year) + 1, month, day])
	return int(round((target - today) / 86400.0))


func _day_row(item: Dictionary) -> Control:
	var soon := int(item["left"]) <= 30
	var card := PanelContainer.new()
	var style: StyleBoxFlat = kit.box("panel2", 16.0, "gold" if soon else "line", 2 if soon else 1)
	style.content_margin_left = 14.0
	style.content_margin_right = 16.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	card.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	var date := PanelContainer.new()
	var date_style: StyleBoxFlat = kit.box("chip", 12.0)
	date_style.content_margin_top = 4.0
	date_style.content_margin_bottom = 4.0
	date.add_theme_stylebox_override("panel", date_style)
	date.custom_minimum_size = Vector2(64.0, 0.0)
	var date_box := VBoxContainer.new()
	date_box.add_theme_constant_override("separation", -2)
	var day_label: Label = kit.label(str(item["d"]), 24, "accent", true)
	day_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	date_box.add_child(day_label)
	var month_label: Label = kit.label("%d 月" % int(item["m"]), 12, "text3")
	month_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	date_box.add_child(month_label)
	date.add_child(date_box)
	row.add_child(date)
	var what := VBoxContainer.new()
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	what.alignment = BoxContainer.ALIGNMENT_CENTER
	var day_title: Label = kit.label(str(item["t"]), 16, "text")
	day_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	what.add_child(day_title)
	what.add_child(kit.label(str(item["s"]), 12, "text3"))
	row.add_child(what)
	var left: Label = kit.label("就是今天！" if int(item["left"]) == 0 else "还有 %d 天" % int(item["left"]), 14, "gold" if soon else "text2")
	left.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(left)
	card.add_child(row)
	return card


# ---------------------------------------------------------------- 设置（独立窗口）

func _open_settings(section: String = "") -> void:
	if settings_window == null:
		_build_settings()
	if section != "":
		settings_section = section
	_render_settings()
	_show_window(settings_window, SETTINGS_SIZE)


func _close_settings() -> void:
	if settings_window != null:
		settings_window.hide()


func _build_settings() -> void:
	var shell := _make_window("设置", SETTINGS_SIZE, _close_settings)
	settings_window = shell["window"]
	settings_overlay = shell["overlay"]
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 0)
	shell["body"].add_child(outer)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	var head_margin := MarginContainer.new()
	_margins(head_margin, 20, 12, 12, 10)
	head_margin.mouse_filter = Control.MOUSE_FILTER_STOP
	_drag_handle(head_margin, settings_window)
	head.add_child(KIT_SCRIPT.Icon.new(kit, "gear", 20.0, "accent"))
	head.add_child(kit.label("设置", 19, "text", true))
	head.add_child(KIT_SCRIPT.Sparkle.new(kit, 11.0, "gold", 0.2))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(spacer)
	head.add_child(_icon_button("close", "关闭（Esc）", _close_settings))
	head_margin.add_child(head)
	outer.add_child(head_margin)
	outer.add_child(KIT_SCRIPT.Rule.new(kit))
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 0)
	var nav_margin := MarginContainer.new()
	_margins(nav_margin, 12, 14, 12, 14)
	var nav := VBoxContainer.new()
	nav.custom_minimum_size = Vector2(160.0, 0.0)
	nav.add_theme_constant_override("separation", 4)
	for entry in [["look", "spark", "外观"], ["care", "note", "陪伴"], ["chat", "chat", "对话"], ["adv", "gear", "高级"]]:
		var button := _nav_button(str(entry[1]), str(entry[2]), func() -> void:
			settings_section = str(entry[0])
			_render_settings())
		settings_nav_buttons[str(entry[0])] = button
		nav.add_child(button)
	nav_margin.add_child(nav)
	body.add_child(nav_margin)
	var divider := ColorRect.new()
	divider.custom_minimum_size = Vector2(1.0, 0.0)
	divider.color = kit.c("line")
	body.add_child(divider)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var pane_margin := MarginContainer.new()
	pane_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_margins(pane_margin, 24, 16, 24, 20)
	settings_pane = VBoxContainer.new()
	settings_pane.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_pane.add_theme_constant_override("separation", 0)
	pane_margin.add_child(settings_pane)
	scroll.add_child(pane_margin)
	body.add_child(scroll)
	outer.add_child(body)


func _render_settings() -> void:
	if settings_pane == null:
		return
	for key in settings_nav_buttons:
		_set_nav_selected(settings_nav_buttons[key], key == settings_section)
	for child in settings_pane.get_children():
		settings_pane.remove_child(child)
		child.queue_free()
	match settings_section:
		"look":
			_settings_heading("外观")
			var skins_box := VBoxContainer.new()
			skins_box.add_theme_constant_override("separation", 8)
			skins_box.add_child(_setting_text("主题", "取自三张插画，整套界面和手帐封面一起换"))
			var grid := HBoxContainer.new()
			grid.add_theme_constant_override("separation", 12)
			for name in KIT_SCRIPT.SKIN_ORDER:
				grid.add_child(_skin_card(name))
			skins_box.add_child(grid)
			_settings_block(skins_box)
			_settings_row("跟着时间换主题", "白天用「晴空」，晚上 7 点后换成「星夜」", _pref_switch("skin_by_time"))
			var scale_row := HBoxContainer.new()
			scale_row.add_theme_constant_override("separation", 10)
			var slider := HSlider.new()
			slider.min_value = 100
			slider.max_value = 150
			slider.step = 5
			slider.custom_minimum_size = Vector2(180.0, 24.0)
			slider.value = round(kit.ui_scale() * 100.0)
			var value_label: Label = kit.label("%d%%" % int(slider.value), 14, "text2")
			value_label.custom_minimum_size = Vector2(46.0, 0.0)
			slider.value_changed.connect(func(v: float) -> void: value_label.text = "%d%%" % int(v))
			slider.drag_ended.connect(func(_changed: bool) -> void: kit.set_pref("scale", slider.value / 100.0))
			scale_row.add_child(slider)
			scale_row.add_child(value_label)
			_settings_row("文字和界面大小", "聊天框、菜单和这些窗口一起放大", scale_row)
			_settings_row("闪光动效", "关掉后界面更安静，也更省电", _pref_switch("sparkles"))
		"care":
			_settings_heading("陪伴")
			var proactive := KIT_SCRIPT.Switch.new(kit, proactive_on)
			proactive.name = "proactive"
			proactive.toggled.connect(func(on: bool) -> void:
				if avatar.has_method("set_proactive") and avatar.set_proactive(on):
					proactive_on = on
				else:
					proactive.set_pressed_no_signal(proactive_on)
					proactive.queue_redraw())
			_settings_row("她会主动找你说话", "你回来的时候、坐太久的时候、约好的日子到了，她会自己开口；没什么可说就安安静静陪着", proactive)
			_settings_row("她记得的事", "看看她记下了什么，记错的可以改，也可以让她忘掉", _ghost_button("翻开看看", func() -> void:
				_close_settings()
				_open_history_page("memory")))
			_settings_row("说话时头顶出字幕", "聊天框收起时，她说的话会出现在头顶，说完自动淡出", _pref_switch("subtitles"))
			_settings_row("脚边的状态小标签", "她在想、在做事、在说话，或者没连上时显示一行小字", _pref_switch("status_tag"))
		"chat":
			_settings_heading("对话")
			_settings_row("说完直接发给她", "松开麦克风，识别出来的话直接发出去；关掉就先填进输入框，由你检查后再发", _pref_switch("voice_auto_send"))
			var effort_box := VBoxContainer.new()
			effort_box.add_theme_constant_override("separation", 8)
			effort_box.add_child(_setting_text("默认思考强度", "每次打开从这一档开始；聊天时也能在输入框下面临时换"))
			var cards := HBoxContainer.new()
			cards.add_theme_constant_override("separation", 12)
			for level in EFFORT_ORDER:
				cards.add_child(_effort_card(level))
			effort_box.add_child(cards)
			_settings_block(effort_box)
		"adv":
			_settings_heading("高级")
			var dev := _pref_switch("dev_mode")
			dev.toggled.connect(func(on: bool) -> void:
				tool_diagnostics = on or OS.get_environment("ANIME_AGENT_TOOL_DIAGNOSTICS") == "1")
			_settings_row("开发者模式", "在聊天里显示工具活动卡，确认卡里显示工具原名和参数", dev)
			var about: Label = kit.label("插画 © 上海禾念信息科技有限公司，仅本机个人使用。\n界面设置保存在：%s" % ProjectSettings.globalize_path(kit.prefs_path), 12, "text3")
			about.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
			_settings_block(about)


func _settings_heading(text: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.add_child(kit.label(text, 22, "text", true))
	row.add_child(KIT_SCRIPT.Sparkle.new(kit, 12.0, "gold", 0.0))
	settings_pane.add_child(row)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 8)
	settings_pane.add_child(gap)


func _setting_text(title: String, desc: String) -> Control:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 3)
	box.add_child(kit.label(title, 16, "text"))
	var d: Label = kit.label(desc, 13, "text2")
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(d)
	return box


func _settings_row(title: String, desc: String, control: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.add_child(_setting_text(title, desc))
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(control)
	_settings_block(row)


func _settings_block(content: Control) -> void:
	var margin := MarginContainer.new()
	_margins(margin, 0, 12, 0, 12)
	margin.add_child(content)
	settings_pane.add_child(margin)
	settings_pane.add_child(KIT_SCRIPT.Rule.new(kit, "line"))


func _pref_switch(key: String) -> Button:
	var switch := KIT_SCRIPT.Switch.new(kit, bool(kit.pref(key)))
	switch.name = "pref_" + key
	switch.toggled.connect(func(on: bool) -> void:
		kit.set_pref(key, on)
		if key in ["status_tag"]:
			_update_status_tag())
	return switch


func _skin_card(name: String) -> Button:
	var card := Button.new()
	card.name = "skin_" + name
	card.flat = true
	card.focus_mode = Control.FOCUS_NONE
	card.custom_minimum_size = Vector2(160.0, 128.0)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for state in ["normal", "hover", "pressed", "focus"]:
		card.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var art := KIT_SCRIPT.ArtCover.new(kit, [16.0, 16.0, 16.0, 16.0])
	art.skin_name = name
	art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	card.add_child(art)
	if name == kit.skin:
		var ring := KIT_SCRIPT.Frame.new(kit, 16.0, 3.0)
		ring.alpha = 1.0
		card.add_child(ring)
		var badge := _badge("使用中")
		badge.position = Vector2(10, 10)
		card.add_child(badge)
	var caption := VBoxContainer.new()
	caption.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	caption.offset_left = 12.0
	caption.offset_top = -52.0
	caption.add_theme_constant_override("separation", -2)
	var title := Label.new()
	title.text = str(KIT_SCRIPT.SKIN_META[name]["name"])
	title.add_theme_font_override("font", kit.font_serif)
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color.WHITE)
	caption.add_child(title)
	var sub := Label.new()
	sub.text = str(KIT_SCRIPT.SKIN_META[name]["sub"])
	sub.add_theme_font_size_override("font_size", 12)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	caption.add_child(sub)
	card.add_child(caption)
	_ignore_mouse(card)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.pressed.connect(func() -> void:
		kit.set_pref("skin_by_time", false)
		kit.set_pref("skin", name)
		_render_settings())
	return card


func _effort_card(level: String) -> Button:
	var card := Button.new()
	card.name = "effort_" + level
	card.flat = true
	card.focus_mode = Control.FOCUS_NONE
	card.custom_minimum_size = Vector2(150.0, 168.0)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for state in ["normal", "hover", "pressed", "focus"]:
		card.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var selected: bool = level == str(kit.pref("default_effort"))
	var fill := KIT_SCRIPT.Fill.new(kit, "chip" if selected else "panel2", "chip" if selected else "panel2", 16.0)
	fill.border_key = "accent_soft" if selected else "line"
	fill.border_width = 2.0 if selected else 1.0
	card.add_child(fill)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 10.0
	box.offset_right = -10.0
	box.offset_top = 12.0
	box.alignment = BoxContainer.ALIGNMENT_BEGIN
	box.add_theme_constant_override("separation", 6)
	var icon := TextureRect.new()
	icon.texture = _effort_knob_texture(level)
	icon.custom_minimum_size = Vector2(0.0, 64.0)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	box.add_child(icon)
	var name_row := HBoxContainer.new()
	name_row.alignment = BoxContainer.ALIGNMENT_CENTER
	name_row.add_theme_constant_override("separation", 6)
	name_row.add_child(kit.label(EFFORT_LABELS[level], 16, "text"))
	name_row.add_child(_badge(EFFORT_TAGS[level]))
	box.add_child(name_row)
	var hint: Label = kit.label(EFFORT_HINTS[level], 12, "text2")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hint)
	card.add_child(box)
	_ignore_mouse(box)
	card.pressed.connect(func() -> void:
		kit.set_pref("default_effort", level)
		effort_level = level
		_refresh_effort_button()
		_render_settings())
	return card


# ---------------------------------------------------------------- 窗口外壳

func _make_window(title: String, base: Vector2, on_close: Callable) -> Dictionary:
	if DisplayServer.get_name() != "headless" and DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS):
		get_viewport().gui_embed_subwindows = false
	var win := Window.new()
	win.title = "%s · 洛天依" % title
	win.borderless = true
	win.transparent = true
	win.transparent_bg = true
	win.unresizable = true
	win.transient = true
	win.wrap_controls = false
	win.visible = false
	win.theme = kit.theme
	win.close_requested.connect(on_close)
	win.window_input.connect(func(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			on_close.call())
	add_child(win)
	var root := MarginContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margins(root, int(WINDOW_PAD), int(WINDOW_PAD), int(WINDOW_PAD), int(WINDOW_PAD))
	win.add_child(root)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", kit.box("panel", 22.0, "", 0, 10, 0.985))
	root.add_child(card)
	var body := MarginContainer.new()
	card.add_child(body)
	card.add_child(KIT_SCRIPT.Frame.new(kit, 22.0, 1.6))
	var overlay := Control.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(overlay)
	_scale_window(win, base)
	return {"window": win, "card": card, "body": body, "overlay": overlay}


func _scale_window(win: Window, base: Vector2) -> void:
	var s: float = kit.ui_scale()
	win.content_scale_factor = s
	win.size = Vector2i((base + Vector2(WINDOW_PAD, WINDOW_PAD) * 2.0) * s)


func _show_window(win: Window, base: Vector2) -> void:
	_scale_window(win, base)
	if not win.visible:
		if DisplayServer.get_name() != "headless" and not win.is_embedded():
			var screen := DisplayServer.window_get_current_screen()
			var rect := DisplayServer.screen_get_usable_rect(screen)
			win.position = rect.position + (rect.size - win.size) / 2
		win.show()
	win.grab_focus()


func _drag_handle(control: Control, win: Window) -> void:
	control.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			if DisplayServer.get_name() != "headless" and not win.is_embedded():
				DisplayServer.window_start_drag(win.get_window_id()))


func close_windows() -> void:
	_close_history_page()
	_close_settings()


# ---------------------------------------------------------------- 界面构建

func _build_backdrop() -> void:
	backdrop = ColorRect.new()
	backdrop.position = Vector2.ZERO
	backdrop.size = VIEWPORT_SIZE
	backdrop.color = Color(0.0, 0.0, 0.0, 0.001)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.gui_input.connect(_on_backdrop_input)
	add_child(backdrop)


func _build_menu() -> void:
	menu_panel = VBoxContainer.new()
	menu_panel.theme = kit.theme
	menu_panel.add_theme_constant_override("separation", 10)
	menu_panel.add_child(_dock_button("chat", "聊聊天", _open_chat))
	menu_panel.add_child(_dock_button("book", "翻手帐", func() -> void:
		hide_all()
		_open_history_page()))
	menu_panel.add_child(_dock_button("note", "互动", _open_interaction))
	menu_panel.add_child(_dock_button("gear", "设置", func() -> void:
		hide_all()
		_open_settings()))
	add_child(menu_panel)


func _dock_button(kind: String, text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(150.0, 48.0)
	button.add_theme_stylebox_override("normal", kit.box("panel", 24.0, "line", 1, 8))
	button.add_theme_stylebox_override("hover", kit.box("panel", 24.0, "accent_soft", 1, 10))
	button.add_theme_stylebox_override("pressed", kit.box("panel2", 24.0, "accent", 1, 10))
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 7.0
	row.offset_right = -14.0
	row.add_theme_constant_override("separation", 10)
	var orb := Control.new()
	orb.custom_minimum_size = Vector2(34.0, 34.0)
	orb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var orb_fill := KIT_SCRIPT.Fill.new(kit, "btn_a", "btn_b", 17.0)
	orb_fill.show_behind_parent = false
	orb.add_child(orb_fill)
	var icon := KIT_SCRIPT.Icon.new(kit, kind, 18.0)
	icon.color_override = Color.WHITE
	icon.position = Vector2(8.0, 8.0)
	orb.add_child(icon)
	row.add_child(orb)
	var label: Label = kit.label(text, 16, "text")
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	_ignore_mouse(row)
	button.add_child(row)
	button.pressed.connect(callback)
	return button


func _build_chat() -> void:
	chat_panel = Control.new()
	chat_panel.theme = kit.theme
	chat_panel.size = CHAT_SIZE
	chat_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var card := _card(22.0, 12.0, "panel")
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	chat_panel.add_child(card)
	var margin: MarginContainer = _card_body(card)
	_margins(margin, 14, 12, 12, 12)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)
	box.add_child(_build_chat_header())
	box.add_child(KIT_SCRIPT.Rule.new(kit))

	bubbles_scroll = ScrollContainer.new()
	bubbles_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bubbles_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bubbles_box = VBoxContainer.new()
	bubbles_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bubbles_box.add_theme_constant_override("separation", 12)
	bubbles_scroll.add_child(bubbles_box)
	box.add_child(bubbles_scroll)

	chat_status = kit.label("按住麦克风说话，松开后文字会填进输入框", 12, "text3")
	chat_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(chat_status)
	box.add_child(_build_composer())
	chat_overlay = Control.new()
	chat_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	chat_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chat_panel.add_child(chat_overlay)
	add_child(chat_panel)
	_show_empty_hint()
	_refresh_header_status()


func _build_chat_header() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.add_child(_avatar_chip(42.0, true))
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 0)
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 6)
	name_row.add_child(kit.label("洛天依", 18, "text", true))
	var star := KIT_SCRIPT.Sparkle.new(kit, 11.0, "spark2", 0.8)
	star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_row.add_child(star)
	names.add_child(name_row)
	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 5)
	header_dot = Label.new()
	header_dot.text = "●"
	header_dot.add_theme_font_size_override("font_size", 9)
	status_row.add_child(header_dot)
	header_status = kit.label("在听你说", 12, "text2")
	status_row.add_child(header_status)
	names.add_child(status_row)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(names)
	history_button = _icon_button("book", "翻手帐：看看我们聊过的", _toggle_history_page)
	row.add_child(history_button)
	row.add_child(_icon_button("plus", "开一段新对话", _on_new_session_pressed))
	row.add_child(_icon_button("trash", "删除当前对话", _on_delete_session_pressed))
	row.add_child(_icon_button("gear", "设置", _open_settings.bind("")))
	row.add_child(_icon_button("min", "收起，回到安静陪伴", hide_all))
	return row


func _build_composer() -> Control:
	var composer := VBoxContainer.new()
	composer.add_theme_constant_override("separation", 8)
	composer_box = PanelContainer.new()
	composer_idle_style = kit.box("panel2", 20.0, "line", 1)
	composer_focus_style = kit.box("panel2", 20.0, "accent_soft", 2)
	for style in [composer_idle_style, composer_focus_style]:
		style.content_margin_left = 14.0
		style.content_margin_right = 5.0
		style.content_margin_top = 5.0
		style.content_margin_bottom = 5.0
	composer_box.add_theme_stylebox_override("panel", composer_idle_style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)

	chat_input = LineEdit.new()
	chat_input.placeholder_text = "和天依说点什么…"
	chat_input.custom_minimum_size = Vector2(0.0, 40.0)
	chat_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chat_input.focus_mode = Control.FOCUS_ALL
	chat_input.add_theme_font_size_override("font_size", 15)
	for state in ["normal", "focus", "read_only"]:
		chat_input.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	chat_input.text_submitted.connect(_on_chat_submitted)
	chat_input.text_changed.connect(func(_t: String) -> void: _sync_send_button())
	chat_input.focus_entered.connect(func() -> void: composer_box.add_theme_stylebox_override("panel", composer_focus_style))
	chat_input.focus_exited.connect(func() -> void: composer_box.add_theme_stylebox_override("panel", composer_idle_style))
	row.add_child(chat_input)

	recording_strip = HBoxContainer.new()
	recording_strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	recording_strip.add_theme_constant_override("separation", 8)
	var rec_star := KIT_SCRIPT.Sparkle.new(kit, 12.0, "accent_soft", 0.0)
	rec_star.period = 0.9
	rec_star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	recording_strip.add_child(rec_star)
	recording_label = kit.label("正在听你说… 松开结束", 15, "accent")
	recording_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	recording_strip.add_child(recording_label)
	recording_strip.visible = false
	row.add_child(recording_strip)

	voice_button = _icon_button("mic", "按住说话", _on_voice_pressed, 40.0)
	voice_button.pressed.disconnect(_on_voice_pressed)
	voice_button.button_down.connect(_on_voice_down)
	voice_button.button_up.connect(_on_voice_up)
	row.add_child(voice_button)

	send_button = Button.new()
	send_button.focus_mode = Control.FOCUS_NONE
	send_button.custom_minimum_size = Vector2(40.0, 40.0)
	send_button.tooltip_text = "发送（Enter）"
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		send_button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var send_fill := KIT_SCRIPT.Fill.new(kit, "btn_a", "btn_b", 20.0)
	send_fill.name = "Fill"
	send_button.add_child(send_fill)
	var send_icon := KIT_SCRIPT.Icon.new(kit, "send", 20.0)
	send_icon.color_override = Color.WHITE
	send_icon.position = Vector2(10.0, 10.0)
	send_button.add_child(send_icon)
	send_button.pressed.connect(_send_current_message)
	row.add_child(send_button)
	composer_box.add_child(row)
	composer.add_child(composer_box)

	var under := HBoxContainer.new()
	under.add_theme_constant_override("separation", 8)
	effort_button = Button.new()
	effort_button.focus_mode = Control.FOCUS_NONE
	effort_button.custom_minimum_size = Vector2(0.0, 34.0)
	effort_button.add_theme_font_size_override("font_size", 13)
	effort_button.add_theme_constant_override("icon_max_width", 26)
	effort_button.add_theme_constant_override("h_separation", 6)
	effort_button.add_theme_stylebox_override("normal", _pill_style("chip", ""))
	effort_button.add_theme_stylebox_override("hover", _pill_style("chip", "accent_soft"))
	effort_button.add_theme_stylebox_override("pressed", _pill_style("chip", "accent"))
	effort_button.pressed.connect(_open_effort_popover)
	kit.paint(effort_button, "font_color", "text2")
	kit.paint(effort_button, "font_hover_color", "text")
	under.add_child(effort_button)
	_refresh_effort_button()

	voice_cancel = _ghost_button("取消录音", func() -> void: avatar.cancel_voice_recording())
	voice_cancel.tooltip_text = "取消录音或识别，并丢弃迟到的转写结果"
	voice_cancel.visible = false
	under.add_child(voice_cancel)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	under.add_child(spacer)
	var tip: Label = kit.label("Enter 发送", 12, "text3")
	tip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	under.add_child(tip)
	composer.add_child(under)
	_sync_send_button()
	return composer


func _sync_send_button() -> void:
	if send_button == null or chat_input == null:
		return
	var ready := not chat_input.text.strip_edges().is_empty()
	send_button.disabled = not ready
	var fill := send_button.get_node_or_null("Fill")
	if fill != null:
		fill.key_a = "btn_a" if ready else "panel3"
		fill.key_b = "btn_b" if ready else "panel3"
		fill.queue_redraw()


func _build_interaction() -> void:
	interaction_panel = Control.new()
	interaction_panel.theme = kit.theme
	interaction_panel.size = INTERACTION_SIZE
	interaction_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var card := _card(22.0, 12.0, "panel")
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	interaction_panel.add_child(card)
	var margin: MarginContainer = _card_body(card)
	_margins(margin, 16, 12, 12, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 6)
	title_row.add_child(KIT_SCRIPT.Icon.new(kit, "note", 18.0, "accent"))
	var title: Label = kit.label("和天依互动", 18, "text", true)
	title_row.add_child(title)
	var star := KIT_SCRIPT.Sparkle.new(kit, 10.0, "gold", 0.3)
	star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_row.add_child(star)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(spacer)
	title_row.add_child(_icon_button("close", "收起", _close_overlay))
	box.add_child(title_row)
	box.add_child(KIT_SCRIPT.Rule.new(kit))

	for section in [
		["陪陪她", 2, [["摸摸头", "touch:head"], ["戳一戳", "touch:poke"]]],
		["动一动", 3, [["打招呼", "avatar.greet"], ["挥挥手", "avatar.wave"], ["点点头", "avatar.nod"],
			["转个圈", "avatar.pirouette"], ["想一想", "avatar.think"], ["听你说", "avatar.listen"]]],
		["换个表情", 3, [["笑一笑", "avatar.smile"], ["眨个眼", "avatar.wink"], ["害羞", "avatar.shy"],
			["吓一跳", "avatar.surprised"], ["生气", "avatar.angry"], ["哭哭", "avatar.tears"]]],
	]:
		box.add_child(kit.label("♪ " + str(section[0]), 13, "text2", true))
		var grid := GridContainer.new()
		grid.columns = int(section[1])
		grid.add_theme_constant_override("h_separation", 8)
		grid.add_theme_constant_override("v_separation", 8)
		for action in section[2]:
			var action_button := Button.new()
			action_button.text = str(action[0])
			action_button.focus_mode = Control.FOCUS_NONE
			action_button.custom_minimum_size = Vector2(0.0, 36.0)
			action_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			action_button.add_theme_font_size_override("font_size", 14)
			action_button.pressed.connect(_run_action.bind(str(action[1])))
			grid.add_child(action_button)
		box.add_child(grid)
	var hint: Label = kit.label("也可以直接来：在她头上来回摸一摸，\n或者点一下她的脸。右键拖动能让她转身。", 12, "text3")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hint)
	var front := _link_button("让她转回正面", _run_action.bind("avatar.reset"))
	front.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(front)
	add_child(interaction_panel)


# ---------------------------------------------------------------- 气泡

func _append_bubble(role: String, text: String, time_text: String, foreground: bool = true) -> void:
	_remove_empty_hint()
	var is_user := role == "你"
	if not is_user:
		_set_typing(false)
	elif approval_card != null and is_instance_valid(approval_card) and not approval_card.has_meta("answered"):
		_settle_card(approval_card, "你已经在对话里回复了")

	if role == "系统":
		var note := HBoxContainer.new()
		note.alignment = BoxContainer.ALIGNMENT_CENTER
		var chip := PanelContainer.new()
		var chip_style: StyleBoxFlat = kit.box("chip", 12.0)
		chip_style.content_margin_left = 12.0
		chip_style.content_margin_right = 12.0
		chip_style.content_margin_top = 4.0
		chip_style.content_margin_bottom = 5.0
		chip.add_theme_stylebox_override("panel", chip_style)
		var system_label: Label = kit.label(text, 13, "text2")
		system_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		system_label.custom_minimum_size = Vector2(minf(kit.text_width(text, 13) + 4.0, MAX_BUBBLE_TEXT + 40.0), 0.0)
		chip.add_child(system_label)
		note.add_child(chip)
		bubbles_box.add_child(note)
		if foreground:
			_stick_scroll_if_needed()
		return

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)

	var bubble := PanelContainer.new()
	var radius := 16.0
	if is_user:
		bubble.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		var fill := KIT_SCRIPT.Fill.new(kit, "me_a", "me_b", radius)
		fill.radii = [radius, radius, 5.0, radius]
		fill.show_behind_parent = false
		bubble.add_child(fill)
	else:
		var style: StyleBoxFlat = kit.box("her", radius, "line", 1)
		style.corner_radius_bottom_left = 5
		bubble.add_theme_stylebox_override("panel", style)
	var pad := MarginContainer.new()
	_margins(pad, 14, 9, 14, 10)
	var bubble_box := VBoxContainer.new()
	bubble_box.add_theme_constant_override("separation", 3)
	var label: Label = kit.label(text, 15, "me_text" if is_user else "her_text")
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var label_min_width := maxf(40.0, minf(kit.text_width(text, 15) + 2.0, MAX_BUBBLE_TEXT))
	label.custom_minimum_size = Vector2(label_min_width, 0.0)
	bubble_box.add_child(label)
	pad.add_child(bubble_box)
	bubble.add_child(pad)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	col.add_child(bubble)
	if time_text != "":
		var time_label: Label = kit.label(time_text, 11, "text3")
		time_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if is_user else HORIZONTAL_ALIGNMENT_LEFT
		col.add_child(time_label)

	if is_user:
		row.alignment = BoxContainer.ALIGNMENT_END
		row.add_child(col)
	else:
		row.alignment = BoxContainer.ALIGNMENT_BEGIN
		var dot := _avatar_chip(30.0)
		dot.size_flags_vertical = Control.SIZE_SHRINK_END
		row.add_child(dot)
		row.add_child(col)
	bubbles_box.add_child(row)
	if typing_row != null and is_instance_valid(typing_row):
		bubbles_box.move_child(typing_row, -1)
	if foreground:
		_stick_scroll_if_needed()


func _set_typing(on: bool) -> void:
	if bubbles_box == null:
		return
	if not on:
		if typing_row != null and is_instance_valid(typing_row):
			typing_row.queue_free()
		typing_row = null
		return
	if typing_row != null and is_instance_valid(typing_row):
		return
	_remove_empty_hint()
	typing_row = HBoxContainer.new()
	typing_row.add_theme_constant_override("separation", 8)
	var dot := _avatar_chip(30.0)
	dot.size_flags_vertical = Control.SIZE_SHRINK_END
	typing_row.add_child(dot)
	var bubble := PanelContainer.new()
	var style: StyleBoxFlat = kit.box("her", 16.0, "line", 1)
	style.corner_radius_bottom_left = 5
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	bubble.add_theme_stylebox_override("panel", style)
	var stars := HBoxContainer.new()
	stars.add_theme_constant_override("separation", 5)
	for i in range(3):
		var star := KIT_SCRIPT.Sparkle.new(kit, 10.0, "accent_soft", i * 0.25)
		star.period = 1.1
		star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		stars.add_child(star)
	if agent_state == "working":
		stars.add_child(kit.label("天依正在动手帮你做事…", 13, "text2"))
	bubble.add_child(stars)
	typing_row.add_child(bubble)
	bubbles_box.add_child(typing_row)
	_stick_scroll_if_needed()


func _show_empty_hint() -> void:
	if empty_hint != null or bubbles_box == null:
		return
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	var star := KIT_SCRIPT.Sparkle.new(kit, 16.0, "gold", 0.0)
	star.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(star)
	var hint: Label = kit.label("♪ 开始和天依聊天吧", 14, "text3")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hint)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 40)
	bubbles_box.add_child(spacer)
	box.set_meta("spacer", spacer)
	empty_hint = box
	bubbles_box.add_child(empty_hint)


func _remove_empty_hint() -> void:
	if empty_hint == null:
		return
	var spacer: Variant = empty_hint.get_meta("spacer", null)
	if spacer != null and is_instance_valid(spacer):
		if spacer.get_parent() != null:
			spacer.get_parent().remove_child(spacer)
		spacer.queue_free()
	if empty_hint.get_parent() != null:
		empty_hint.get_parent().remove_child(empty_hint)
	empty_hint.queue_free()
	empty_hint = null


func _clear_bubbles() -> void:
	if bubbles_box == null:
		return
	for child in bubbles_box.get_children():
		bubbles_box.remove_child(child)
		child.queue_free()
	empty_hint = null
	typing_row = null
	approval_card = null
	_reset_tool_activity()
	_show_empty_hint()


func _stick_scroll_if_needed() -> void:
	if bubbles_scroll == null:
		return
	var bar := bubbles_scroll.get_v_scroll_bar()
	if bar.value >= bar.max_value - bar.page - HISTORY_SCROLL_STICK_RANGE:
		_scroll_to_bottom()


func _scroll_to_bottom() -> void:
	await get_tree().process_frame
	if bubbles_scroll == null:
		return
	var bar := bubbles_scroll.get_v_scroll_bar()
	bubbles_scroll.scroll_vertical = int(bar.max_value)


func _short_time(created_at: String) -> String:
	# SQLite CURRENT_TIMESTAMP 形如 2026-08-29 18:08:38，取时分即可
	if created_at.length() >= 16:
		return created_at.substr(11, 5)
	return ""


# ---------------------------------------------------------------- 通用控件

func _card(radius: float, shadow: int, bg_key: String) -> PanelContainer:
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.add_theme_stylebox_override("panel", kit.box(bg_key, radius, "", 0, shadow))
	var body := MarginContainer.new()
	body.name = "Body"
	_margins(body, 16, 14, 16, 14)
	card.add_child(body)
	card.add_child(KIT_SCRIPT.Frame.new(kit, radius, 1.5))
	return card


func _card_body(card: PanelContainer) -> MarginContainer:
	return card.get_node("Body")


func _margins(margin: MarginContainer, left: int, top: int, right: int, bottom: int) -> void:
	margin.add_theme_constant_override("margin_left", left)
	margin.add_theme_constant_override("margin_top", top)
	margin.add_theme_constant_override("margin_right", right)
	margin.add_theme_constant_override("margin_bottom", bottom)


func _ignore_mouse(node: Node) -> void:
	if node is Control:
		node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_ignore_mouse(child)


func _avatar_chip(diameter: float, ring: bool = false) -> Control:
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(diameter, diameter)
	holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var image := TextureRect.new()
	image.texture = avatar_texture
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_SCALE
	image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var inset := 2.5 if ring else 0.0
	image.offset_left = inset
	image.offset_top = inset
	image.offset_right = -inset
	image.offset_bottom = -inset
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(image)
	if ring:
		holder.add_child(KIT_SCRIPT.Frame.new(kit, diameter * 0.5, 2.0))
	return holder


func _badge(text: String) -> PanelContainer:
	var badge := PanelContainer.new()
	badge.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var fill := KIT_SCRIPT.Fill.new(kit, "btn_a", "btn_b", 9.0)
	fill.show_behind_parent = false
	badge.add_child(fill)
	var margin := MarginContainer.new()
	_margins(margin, 7, 0, 7, 1)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 11)
	kit.paint(label, "font_color", "btn_text")
	margin.add_child(label)
	badge.add_child(margin)
	_ignore_mouse(badge)
	return badge


func _pill_style(bg_key: String, border_key: String) -> StyleBoxFlat:
	var style: StyleBoxFlat = kit.box(bg_key, 17.0, border_key, 1 if border_key != "" else 0)
	style.content_margin_left = 6.0
	style.content_margin_right = 12.0
	style.content_margin_top = 3.0
	style.content_margin_bottom = 3.0
	return style


func _icon_button(kind: String, tip: String, callback: Callable, side: float = 34.0) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = tip
	button.custom_minimum_size = Vector2(side, side)
	button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	var hover: StyleBoxFlat = kit.box("chip", 12.0)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", kit.box("chip", 12.0, "accent", 1))
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	var icon := KIT_SCRIPT.Icon.new(kit, kind, side * 0.56, "text2")
	icon.position = Vector2(side * 0.22, side * 0.22)
	button.add_child(icon)
	button.mouse_entered.connect(func() -> void:
		icon.key = "text"
		icon.queue_redraw())
	button.mouse_exited.connect(func() -> void:
		icon.key = "text2"
		icon.queue_redraw())
	button.pressed.connect(callback)
	return button


func _primary_button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(maxf(76.0, kit.text_width(text, 15) + 36.0), 36.0)
	button.add_theme_font_size_override("font_size", 15)
	for state in ["normal", "hover", "pressed", "focus"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	button.add_child(KIT_SCRIPT.Fill.new(kit, "btn_a", "btn_b", 18.0))
	for state in ["font_color", "font_hover_color", "font_pressed_color"]:
		kit.paint(button, state, "btn_text")
	button.mouse_entered.connect(func() -> void: button.modulate = Color(1.08, 1.08, 1.08))
	button.mouse_exited.connect(func() -> void: button.modulate = Color.WHITE)
	button.pressed.connect(callback)
	return button


func _ghost_button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(maxf(72.0, kit.text_width(text, 14) + 32.0), 34.0)
	button.add_theme_font_size_override("font_size", 14)
	button.add_theme_stylebox_override("normal", kit.box("", 17.0, "gold", 1))
	button.add_theme_stylebox_override("hover", kit.box("chip", 17.0, "gold", 1))
	button.add_theme_stylebox_override("pressed", kit.box("chip", 17.0, "accent", 1))
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for state in ["font_color", "font_hover_color", "font_pressed_color"]:
		kit.paint(button, state, "text")
	button.pressed.connect(callback)
	return button


func _danger_button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(76.0, 34.0)
	button.add_theme_font_size_override("font_size", 14)
	var normal := StyleBoxFlat.new()
	normal.bg_color = COLOR_DANGER
	normal.set_corner_radius_all(17)
	var hover := normal.duplicate()
	hover.bg_color = COLOR_DANGER.lightened(0.1)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", normal)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for state in ["font_color", "font_hover_color", "font_pressed_color"]:
		button.add_theme_color_override(state, Color.WHITE)
	button.pressed.connect(callback)
	return button


func _link_button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 13)
	for state in ["normal", "hover", "pressed", "focus"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	kit.paint(button, "font_color", "text2")
	kit.paint(button, "font_hover_color", "accent")
	button.pressed.connect(callback)
	return button


func _ribbon_tab(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(kit.text_width(text, 15) + 34.0, 54.0)
	button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.add_theme_font_size_override("font_size", 15)
	for state in ["normal", "hover", "pressed", "focus"]:
		var pad := StyleBoxEmpty.new()
		pad.content_margin_bottom = 10.0
		button.add_theme_stylebox_override(state, pad)
	var fill := KIT_SCRIPT.Fill.new(kit, "panel2", "panel2", 0.0)
	fill.name = "Fill"
	fill.ribbon = true
	fill.border_key = "line"
	fill.border_width = 1.0
	button.add_child(fill)
	button.pressed.connect(callback)
	return button


func _set_ribbon_selected(button: Button, selected: bool) -> void:
	var fill = button.get_node("Fill")
	fill.key_a = "btn_a" if selected else "panel2"
	fill.key_b = "btn_b" if selected else "panel2"
	fill.border_key = "" if selected else "line"
	fill.queue_redraw()
	for state in ["font_color", "font_hover_color", "font_pressed_color"]:
		kit.paint(button, state, "btn_text" if selected else "text2")


func _nav_button(kind: String, text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0.0, 44.0)
	for state in ["normal", "hover", "pressed", "focus"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var fill := KIT_SCRIPT.Fill.new(kit, "btn_a", "btn_b", 14.0)
	fill.name = "Fill"
	fill.visible = false
	button.add_child(fill)
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 14.0
	row.add_theme_constant_override("separation", 10)
	var icon := KIT_SCRIPT.Icon.new(kit, kind, 18.0, "text2")
	icon.name = "Icon"
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var label: Label = kit.label(text, 15, "text2")
	label.name = "Label"
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	row.name = "Row"
	_ignore_mouse(row)
	button.add_child(row)
	button.mouse_entered.connect(func() -> void:
		if not fill.visible:
			label.add_theme_color_override("font_color", kit.c("text")))
	button.mouse_exited.connect(func() -> void:
		if not fill.visible:
			label.add_theme_color_override("font_color", kit.c("text2")))
	button.pressed.connect(callback)
	return button


func _set_nav_selected(button: Button, selected: bool) -> void:
	button.get_node("Fill").visible = selected
	var icon = button.get_node("Row/Icon")
	icon.color_override = Color.WHITE if selected else Color(0, 0, 0, 0)
	icon.queue_redraw()
	kit.paint(button.get_node("Row/Label"), "font_color", "btn_text" if selected else "text2")


# ---------------------------------------------------------------- 开合与输入

func _open_chat() -> void:
	menu_visible = false
	interaction_visible = false
	chat_visible = true
	menu_panel.visible = false
	interaction_panel.visible = false
	chat_panel.visible = true
	backdrop.visible = true
	if subtitle != null:
		subtitle.visible = false
	_layout()
	_set_passthrough(false)
	chat_input.grab_focus()
	_scroll_to_bottom()


func _open_interaction() -> void:
	menu_visible = false
	chat_visible = false
	interaction_visible = true
	menu_panel.visible = false
	chat_panel.visible = false
	interaction_panel.visible = true
	backdrop.visible = true
	_hide_effort_popover()
	_layout()
	_set_passthrough(false)


func toggle_menu() -> void:
	if menu_visible:
		hide_all()
		return
	menu_visible = true
	chat_visible = false
	interaction_visible = false
	menu_panel.visible = true
	chat_panel.visible = false
	interaction_panel.visible = false
	backdrop.visible = true
	_hide_effort_popover()
	_layout()
	_set_passthrough(false)


func hide_all() -> void:
	menu_visible = false
	chat_visible = false
	interaction_visible = false
	if chat_input != null:
		chat_input.release_focus()
	if menu_panel != null:
		menu_panel.visible = false
	if chat_panel != null:
		chat_panel.visible = false
	if interaction_panel != null:
		interaction_panel.visible = false
	if backdrop != null:
		backdrop.visible = false
	if effort_overlay != null:
		_hide_effort_popover()
	_set_passthrough(true)


func _close_overlay() -> void:
	hide_all()


func _visible_panels() -> Array:
	var panels: Array = []
	for panel in [menu_panel, chat_panel, interaction_panel]:
		if panel != null and panel.visible:
			panels.append(panel)
	return panels


func has_open_panel() -> bool:
	return not _visible_panels().is_empty()


func is_pointer_over_ui(pointer: Vector2) -> bool:
	var local_pointer := pointer - canvas_origin
	for panel in _visible_panels():
		if Rect2(panel.position, panel.size * panel.scale).has_point(local_pointer):
			return true
	return false


func get_visible_interaction_rect() -> Rect2:
	var merged := Rect2()
	for panel in _visible_panels():
		var rect := Rect2(panel.position + canvas_origin, panel.size * panel.scale)
		merged = rect if merged.size == Vector2.ZERO else merged.merge(rect)
	return merged


func _on_backdrop_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.button_index == MOUSE_BUTTON_LEFT and not mouse_event.pressed:
			if not is_pointer_over_ui(mouse_event.position + canvas_origin):
				hide_all()


func _run_action(action_name: String) -> void:
	if action_name.begins_with("touch:"):
		avatar.touch(action_name.trim_prefix("touch:"))
		return
	avatar.handle_agent_event(action_name)


func _on_chat_submitted(_text: String) -> void:
	_send_current_message()


func _send_current_message() -> void:
	if chat_input == null:
		return
	var text := chat_input.text.strip_edges()
	if text.is_empty() and new_session_request.is_empty():
		return
	if _send_text(text):
		chat_input.clear()
		_sync_send_button()


func _send_text(text: String) -> bool:
	if not new_session_request.is_empty():
		chat_status.text = "正在打开新会话，你输入的内容会留在这里。"
		return false
	if text.is_empty():
		return false
	if avatar.has_method("_core_connected") and not avatar._core_connected():
		chat_status.text = "还没连上她，这句先留在输入框里。"
		if chat_input.text.strip_edges().is_empty():
			chat_input.text = text
			_sync_send_button()
		return false
	add_message("你", text)
	_reset_tool_activity()
	avatar.send_chat_message(text, effort_level)
	return true


func _on_voice_pressed() -> void:
	chat_status.text = _voice_tip()


func _on_voice_down() -> void:
	voice_hint = ""
	chat_status.text = "正在录音，松开结束"
	_show_recording("正在听你说… 松开结束")
	avatar.start_voice_recording()


func _on_voice_up() -> void:
	chat_status.text = "正在识别语音……"
	avatar.stop_voice_recording()


func _show_recording(text: String) -> void:
	if recording_strip == null:
		return
	var active := not text.is_empty()
	recording_strip.visible = active
	chat_input.visible = not active
	voice_cancel.visible = active
	if active:
		recording_label.text = text


func on_voice_state(next_state: String) -> void:
	if chat_status == null:
		return
	match next_state:
		"recording":
			chat_status.text = "正在录音，松开结束"
			_show_recording("正在听你说… 松开结束")
		"transcribing":
			chat_status.text = "正在识别语音……"
			_show_recording("正在把你说的话变成文字…")
		_:
			chat_status.text = voice_hint if not voice_hint.is_empty() else _voice_tip()
			_show_recording("")


func _voice_tip() -> String:
	return "按住麦克风说话，松开就发给她" if bool(kit.pref("voice_auto_send")) else "按住麦克风说话，松开后填进输入框"


func on_voice_hint(text: String) -> void:
	voice_hint = text
	if chat_status != null:
		chat_status.text = text


func on_voice_transcript(text: String) -> void:
	if chat_input == null:
		return
	_show_recording("")
	# A half-typed sentence stays where it is; only the spoken one goes out.
	if bool(kit.pref("voice_auto_send")) and not text.strip_edges().is_empty() and _send_text(text.strip_edges()):
		on_voice_hint(_voice_tip())
		return
	chat_input.text = text
	_sync_send_button()
	chat_input.grab_focus()
	on_voice_hint("看看对不对，没问题就发给她")


func _set_passthrough(enabled: bool) -> void:
	if avatar != null and avatar.has_method("set_ui_overlay_active"):
		avatar.set_ui_overlay_active(not enabled)
