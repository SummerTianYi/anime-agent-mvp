extends RefCounted

# Tianyi UI 2.0 kit (docs/design/companion-ui-v2): three skins taken from the
# three reference illustrations, fonts, live re-skinning and drawn ornaments
# (iridescent frame, four-point sparkle, gradient fills, line icons).
# Every colour is looked up by key at draw/apply time, so switching skins
# repaints the open UI in place without rebuilding it or losing chat state.

signal skin_changed
signal scale_changed

const PREFS_ENV := "ANIME_AGENT_UI_PREFS"
const PREFS_DEFAULT_PATH := "user://ui_prefs.cfg"
const SKIN_ORDER := ["sky", "night", "gothic"]
const SKIN_META := {
	"sky": {"name": "晴空", "sub": "明亮 · 白天", "art": "res://assets/themes/sky.jpg", "focus": Vector2(0.5, 0.22)},
	"night": {"name": "星夜", "sub": "深蓝 · 夜晚", "art": "res://assets/themes/night.jpg", "focus": Vector2(0.42, 0.25)},
	"gothic": {"name": "童话夜", "sub": "烛光 · 节日", "art": "res://assets/themes/gothic.jpg", "focus": Vector2(0.5, 0.18)},
}
const SKINS := {
	"sky": {
		"panel": "#FFFFFFF5", "panel2": "#F0F7FF", "panel3": "#DCE9F8", "line": "#3C6EB429",
		"text": "#1B2742", "text2": "#4A5878", "text3": "#7584A3",
		"accent": "#1677BD", "accent_soft": "#66CCFF", "gold": "#C9932E",
		"spark": "#66CCFF", "spark2": "#E8B54A",
		"iri": ["#8EE3FF", "#C5B8FF", "#FFCDEB", "#FFE6A0", "#8EE3FF"],
		"btn_a": "#1677BD", "btn_b": "#5B5FD6", "btn_text": "#FFFFFF",
		"her": "#FFFFFF", "her_text": "#1B2742", "me_a": "#C8EEFF", "me_b": "#DCD6FF", "me_text": "#12304D",
		"chip": "#66CCFF29", "scrim": "#10244CD0", "shadow": "#28509A38",
	},
	"night": {
		"panel": "#0B1A3AF5", "panel2": "#13284F", "panel3": "#1E3868", "line": "#6EC8FF33",
		"text": "#EAF4FF", "text2": "#A8C3E4", "text3": "#7894BA",
		"accent": "#5CD3FF", "accent_soft": "#5CD3FF", "gold": "#F3C75B",
		"spark": "#BFF2FF", "spark2": "#F3C75B",
		"iri": ["#3FD0FF", "#9FF0FF", "#F3C75B", "#3FD0FF", "#7AB8FF"],
		"btn_a": "#1679B8", "btn_b": "#1BA3C9", "btn_text": "#FFFFFF",
		"her": "#172E5C", "her_text": "#EAF4FF", "me_a": "#17608F", "me_b": "#1585A8", "me_text": "#F2FAFF",
		"chip": "#5CD3FF24", "scrim": "#030818D8", "shadow": "#00000080",
	},
	"gothic": {
		"panel": "#221226F5", "panel2": "#331C37", "panel3": "#4A2A4E", "line": "#FF8CBE2E",
		"text": "#F8EEF5", "text2": "#D3B6CC", "text3": "#A98AA2",
		"accent": "#FF7AAE", "accent_soft": "#FF7AAE", "gold": "#E8C27A",
		"spark": "#FFD6E8", "spark2": "#E8C27A",
		"iri": ["#FF6FA8", "#B47CFF", "#E8C27A", "#FF6FA8"],
		"btn_a": "#A8336B", "btn_b": "#6E3CA8", "btn_text": "#FFFFFF",
		"her": "#3E2240", "her_text": "#F8EEF5", "me_a": "#8E2F5E", "me_b": "#5E3596", "me_text": "#FFF4FA",
		"chip": "#FF7AAE24", "scrim": "#0E0612DC", "shadow": "#0000008C",
	},
}
const DEFAULT_PREFS := {
	"skin": "night",
	"skin_by_time": false,
	"scale": 1.0,
	"sparkles": true,
	"status_tag": true,
	"subtitles": true,
	"default_effort": "deep",
	"voice_auto_send": true,
	"dev_mode": false,
}
const STAR := [
	Vector2(0.5, 0.0), Vector2(0.6, 0.4), Vector2(1.0, 0.5), Vector2(0.6, 0.6),
	Vector2(0.5, 1.0), Vector2(0.4, 0.6), Vector2(0.0, 0.5), Vector2(0.4, 0.4),
]

var skin := "night"
var prefs := {}
var prefs_path := PREFS_DEFAULT_PATH
var font_sans: SystemFont
var font_serif: SystemFont
var theme: Theme
var _boxes: Array = []     # [StyleBoxFlat, bg_key, border_key, alpha]
var _colors: Array = []    # [WeakRef(Control), theme property, key, alpha]
var _art_cache := {}


func _init() -> void:
	var env_path := OS.get_environment(PREFS_ENV)
	if not env_path.is_empty():
		prefs_path = env_path
	_load_prefs()
	font_sans = SystemFont.new()
	font_sans.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "PingFang SC", "Noto Sans CJK SC", "sans-serif"])
	font_sans.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	font_serif = SystemFont.new()
	font_serif.font_names = PackedStringArray(["Noto Serif SC", "Source Han Serif SC", "STZhongsong", "STSong", "SimSun", "serif"])
	font_serif.font_weight = 700
	font_serif.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	skin = _skin_for_now() if bool(prefs["skin_by_time"]) else str(prefs["skin"])
	theme = _build_theme()


# ---------------------------------------------------------------- prefs

func _load_prefs() -> void:
	prefs = DEFAULT_PREFS.duplicate()
	var config := ConfigFile.new()
	if config.load(prefs_path) != OK:
		return
	for key in DEFAULT_PREFS:
		if config.has_section_key("ui", key):
			prefs[key] = config.get_value("ui", key)
	if not SKINS.has(str(prefs["skin"])):
		prefs["skin"] = DEFAULT_PREFS["skin"]
	if str(prefs["default_effort"]) not in ["chill", "standard", "deep"]:
		prefs["default_effort"] = DEFAULT_PREFS["default_effort"]
	prefs["scale"] = clampf(float(prefs["scale"]), 1.0, 1.5)


func pref(key: String) -> Variant:
	return prefs.get(key, DEFAULT_PREFS.get(key))


func set_pref(key: String, value: Variant) -> void:
	if prefs.get(key) == value:
		return
	prefs[key] = value
	var config := ConfigFile.new()
	config.load(prefs_path)
	config.set_value("ui", key, value)
	var error := config.save(prefs_path)
	if error != OK:
		push_warning("Unable to save UI prefs: %s" % error_string(error))
	match key:
		"skin":
			set_skin(str(value))
		"skin_by_time":
			if bool(value):
				set_skin(_skin_for_now())
		"scale":
			scale_changed.emit()
		"sparkles":
			skin_changed.emit()


func tick_time_skin() -> void:
	if bool(prefs["skin_by_time"]):
		set_skin(_skin_for_now())


func _skin_for_now() -> String:
	var hour := int(Time.get_datetime_dict_from_system().hour)
	return "sky" if hour >= 7 and hour < 19 else "night"


func ui_scale() -> float:
	return float(prefs["scale"])


# ---------------------------------------------------------------- colours

func c(key: String, alpha: float = -1.0) -> Color:
	var palette: Dictionary = SKINS[skin]
	var color := Color.html(str(palette.get(key, "#FF00FF")))
	if alpha >= 0.0:
		color.a = alpha
	return color


func iri() -> PackedColorArray:
	var colors := PackedColorArray()
	for value in SKINS[skin]["iri"]:
		colors.append(Color.html(str(value)))
	return colors


func set_skin(next_skin: String) -> void:
	if not SKINS.has(next_skin) or next_skin == skin:
		return
	skin = next_skin
	_apply_registered()
	skin_changed.emit()


func _apply_registered() -> void:
	for entry in _boxes:
		var box: StyleBoxFlat = entry[0]
		box.bg_color = c(entry[1], entry[3]) if entry[1] != "" else Color(0, 0, 0, 0)
		if entry[2] != "":
			box.border_color = c(entry[2])
		box.shadow_color = c("shadow")
	var alive: Array = []
	for entry in _colors:
		var node: Control = entry[0].get_ref()
		if node == null:
			continue
		node.add_theme_color_override(entry[1], c(entry[2], entry[3]))
		alive.append(entry)
	_colors = alive
	_style_theme(theme)


func box(bg_key: String, radius: float, border_key: String = "", border: int = 0, shadow: int = 0, alpha: float = -1.0) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(int(radius))
	style.corner_detail = 10
	style.anti_aliasing = true
	if border > 0:
		style.set_border_width_all(border)
	style.shadow_size = shadow
	style.shadow_offset = Vector2(0, shadow * 0.35)
	_boxes.append([style, bg_key, border_key, alpha])
	style.bg_color = c(bg_key, alpha) if bg_key != "" else Color(0, 0, 0, 0)
	if border_key != "":
		style.border_color = c(border_key)
	style.shadow_color = c("shadow")
	return style


func paint(node: Control, prop: String, key: String, alpha: float = -1.0) -> void:
	_colors.append([weakref(node), prop, key, alpha])
	node.add_theme_color_override(prop, c(key, alpha))


func label(text: String, size: int, key: String = "text", serif: bool = false) -> Label:
	var node := Label.new()
	node.text = text
	node.add_theme_font_size_override("font_size", size)
	if serif:
		node.add_theme_font_override("font", font_serif)
	paint(node, "font_color", key)
	return node


func text_width(text: String, size: int, serif: bool = false) -> float:
	var font: Font = font_serif if serif else font_sans
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


# ---------------------------------------------------------------- theme

func _build_theme() -> Theme:
	var next := Theme.new()
	next.default_font = font_sans
	next.default_font_size = 15
	_style_theme(next)
	return next


func _style_theme(target: Theme) -> void:
	if target == null:
		return
	target.set_color("font_color", "Label", c("text"))
	for kind in ["LineEdit"]:
		target.set_stylebox("normal", kind, _flat("panel2", 14, "line", 1, 12, 8))
		target.set_stylebox("focus", kind, _flat("", 14, "accent_soft", 2, 12, 8))
		target.set_stylebox("read_only", kind, _flat("panel2", 14, "line", 1, 12, 8))
		target.set_color("font_color", kind, c("text"))
		target.set_color("font_placeholder_color", kind, c("text3"))
		target.set_color("caret_color", kind, c("accent"))
		target.set_color("selection_color", kind, c("accent_soft", 0.35))
		target.set_color("clear_button_color", kind, c("text3"))
	for kind in ["Button"]:
		target.set_stylebox("normal", kind, _flat("chip", 12, "", 0, 12, 6))
		target.set_stylebox("hover", kind, _flat("chip", 12, "accent_soft", 1, 12, 6))
		target.set_stylebox("pressed", kind, _flat("chip", 12, "accent", 1, 12, 6))
		target.set_stylebox("disabled", kind, _flat("panel3", 12, "", 0, 12, 6))
		target.set_stylebox("focus", kind, StyleBoxEmpty.new())
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
			target.set_color(state, kind, c("text"))
		target.set_color("font_disabled_color", kind, c("text3"))
	var grabber := _flat("accent_soft", 4, "", 0, 0, 0, 0.55)
	var grabber_hot := _flat("accent_soft", 4, "", 0, 0, 0, 0.85)
	for kind in ["VScrollBar", "HScrollBar"]:
		target.set_stylebox("grabber", kind, grabber)
		target.set_stylebox("grabber_highlight", kind, grabber_hot)
		target.set_stylebox("grabber_pressed", kind, grabber_hot)
		target.set_stylebox("scroll", kind, StyleBoxEmpty.new())
		target.set_stylebox("scroll_focus", kind, StyleBoxEmpty.new())
	target.set_stylebox("panel", "TooltipPanel", _flat("panel2", 8, "line", 1, 10, 6))
	target.set_color("font_color", "TooltipLabel", c("text"))
	target.set_stylebox("slider", "HSlider", _flat("panel3", 4, "", 0, 0, 3))
	target.set_stylebox("grabber_area", "HSlider", _flat("accent", 4, "", 0, 0, 3))
	target.set_stylebox("grabber_area_highlight", "HSlider", _flat("accent", 4, "", 0, 0, 3))


func _flat(bg_key: String, radius: int, border_key: String, border: int, pad_x: float, pad_y: float, alpha: float = -1.0) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(radius)
	style.corner_detail = 8
	style.bg_color = c(bg_key, alpha) if bg_key != "" else Color(0, 0, 0, 0)
	if border > 0:
		style.set_border_width_all(border)
		style.border_color = c(border_key)
	style.content_margin_left = pad_x
	style.content_margin_right = pad_x
	style.content_margin_top = pad_y
	style.content_margin_bottom = pad_y
	return style


# ---------------------------------------------------------------- assets

func art(skin_name: String) -> Texture2D:
	if _art_cache.has(skin_name):
		return _art_cache[skin_name]
	var path: String = SKIN_META[skin_name]["art"]
	var texture: Texture2D = null
	if ResourceLoader.exists(path):
		texture = load(path)
	else:
		var image := Image.load_from_file(ProjectSettings.globalize_path(path))
		if image != null and not image.is_empty():
			texture = ImageTexture.create_from_image(image)
	_art_cache[skin_name] = texture
	return texture


static func circle_texture(path: String) -> Texture2D:
	var image := Image.load_from_file(ProjectSettings.globalize_path(path))
	if image == null or image.is_empty():
		push_warning("Avatar texture not found: %s" % path)
		return null
	image.convert(Image.FORMAT_RGBA8)
	var texture_size := image.get_width()
	var radius := texture_size * 0.5
	var center := Vector2(radius, radius)
	for y in range(texture_size):
		for x in range(texture_size):
			var distance := Vector2(x + 0.5, y + 0.5).distance_to(center)
			var alpha := clampf((radius - distance) / 1.5, 0.0, 1.0)
			if alpha <= 0.0:
				image.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
			elif alpha < 1.0:
				var pixel := image.get_pixel(x, y)
				pixel.a *= alpha
				image.set_pixel(x, y, pixel)
	return ImageTexture.create_from_image(image)


static func rounded_rect(rect: Rect2, radii: Array, steps: int = 8) -> PackedVector2Array:
	# radii: [top_left, top_right, bottom_right, bottom_left]
	# Radii are clamped before the corner centres are placed, and coincident
	# points (pill shapes, where arcs meet) are dropped: both used to break
	# triangulation in draw_polygon.
	var limit := minf(rect.size.x, rect.size.y) * 0.5
	var r := PackedFloat32Array()
	for value in radii:
		r.append(clampf(float(value), 0.0, limit))
	var corners := [
		[rect.position + Vector2(r[0], r[0]), PI],
		[Vector2(rect.end.x - r[1], rect.position.y + r[1]), PI * 1.5],
		[rect.end - Vector2(r[2], r[2]), 0.0],
		[Vector2(rect.position.x + r[3], rect.end.y - r[3]), PI * 0.5],
	]
	var points := PackedVector2Array()
	for index in range(4):
		var centre: Vector2 = corners[index][0]
		var start: float = corners[index][1]
		var count := steps if r[index] > 0.5 else 0
		for i in range(count + 1):
			var angle := start + (PI * 0.5 * float(i) / float(count) if count > 0 else PI * 0.25)
			var point := centre + Vector2(cos(angle), sin(angle)) * r[index] if count > 0 else centre
			if points.is_empty() or points[points.size() - 1].distance_to(point) > 0.01:
				points.append(point)
	if points.size() > 2 and points[0].distance_to(points[points.size() - 1]) <= 0.01:
		points.remove_at(points.size() - 1)
	return points


static func gradient_at(colors: PackedColorArray, t: float) -> Color:
	if colors.is_empty():
		return Color.WHITE
	if colors.size() == 1:
		return colors[0]
	var scaled := clampf(t, 0.0, 1.0) * float(colors.size() - 1)
	var index := mini(int(floor(scaled)), colors.size() - 2)
	return colors[index].lerp(colors[index + 1], scaled - float(index))


# ================================================================ widgets

# Rounded fill with a diagonal two-stop gradient (buttons, my bubbles, nav).
class Fill extends Control:
	var kit
	var key_a := "btn_a"
	var key_b := "btn_b"
	var radii := [12.0, 12.0, 12.0, 12.0]
	var border_key := ""
	var border_width := 0.0
	var alpha := 1.0
	var ribbon := false   # bookmark-ribbon shape (journal tabs, approval note)

	func _init(ui_kit, a: String = "btn_a", b: String = "btn_b", radius: float = 12.0) -> void:
		kit = ui_kit
		key_a = a
		key_b = b
		radii = [radius, radius, radius, radius]
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		show_behind_parent = true
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	func _ready() -> void:
		kit.skin_changed.connect(queue_redraw)
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x < 1.0 or size.y < 1.0:
			return
		var points: PackedVector2Array
		if ribbon:
			points = PackedVector2Array([Vector2.ZERO, Vector2(size.x, 0), size,
				Vector2(size.x * 0.5, size.y - minf(9.0, size.y * 0.3)), Vector2(0, size.y)])
		else:
			points = kit.rounded_rect(Rect2(Vector2.ZERO, size), radii)
		if key_a != "":
			var a: Color = kit.c(key_a)
			var b: Color = kit.c(key_b if key_b != "" else key_a)
			a.a *= alpha
			b.a *= alpha
			var colors := PackedColorArray()
			var span := size.x + size.y
			for p in points:
				colors.append(a.lerp(b, (p.x + p.y) / span))
			draw_polygon(points, colors)
		if border_key != "" and border_width > 0.0:
			var outline := points.duplicate()
			outline.append(points[0])
			draw_polyline(outline, kit.c(border_key), border_width, true)


# Iridescent rounded outline, the signature edge of every window.
class Frame extends Control:
	var kit
	var radius := 22.0
	var width := 1.6
	var alpha := 0.9

	func _init(ui_kit, corner: float = 22.0, line_width: float = 1.6) -> void:
		kit = ui_kit
		radius = corner
		width = line_width
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	func _ready() -> void:
		kit.skin_changed.connect(queue_redraw)
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x < 4.0 or size.y < 4.0:
			return
		var inset := width * 0.5
		var rect := Rect2(Vector2(inset, inset), size - Vector2(width, width))
		var points: PackedVector2Array = kit.rounded_rect(rect, [radius, radius, radius, radius], 10)
		points.append(points[0])
		var palette: PackedColorArray = kit.iri()
		var colors := PackedColorArray()
		var span := size.x + size.y
		for p in points:
			var color: Color = kit.gradient_at(palette, (p.x + p.y) / span)
			color.a *= alpha
			colors.append(color)
		draw_polyline_colors(points, colors, width, true)


# Four-point sparkle that twinkles; hidden when the sparkles pref is off.
class Sparkle extends Control:
	var kit
	var key := "spark"
	var period := 3.2
	var phase := 0.0
	var _t := 0.0

	func _init(ui_kit, star_size: float = 12.0, color_key: String = "spark", delay: float = 0.0) -> void:
		kit = ui_kit
		key = color_key
		phase = delay
		custom_minimum_size = Vector2(star_size, star_size)
		size = custom_minimum_size
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		kit.skin_changed.connect(_sync)
		_sync()

	func _sync() -> void:
		visible = bool(kit.pref("sparkles"))
		set_process(visible)
		queue_redraw()

	func _process(delta: float) -> void:
		_t += delta
		queue_redraw()

	func _draw() -> void:
		var wave := 0.5 + 0.5 * sin((_t + phase) / period * TAU)
		var s := minf(size.x, size.y) * lerpf(0.6, 1.0, wave)
		var offset := (size - Vector2(s, s)) * 0.5
		var points := PackedVector2Array()
		for p in kit.STAR:
			points.append(offset + p * s)
		var color: Color = kit.c(key)
		color.a = lerpf(0.25, 1.0, wave)
		draw_colored_polygon(points, color)


# Gold hairline that fades out at both ends.
class Rule extends Control:
	var kit
	var key := "gold"

	func _init(ui_kit, color_key: String = "gold") -> void:
		kit = ui_kit
		key = color_key
		custom_minimum_size = Vector2(0, 1)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		kit.skin_changed.connect(queue_redraw)
		resized.connect(queue_redraw)

	func _draw() -> void:
		var color: Color = kit.c(key)
		var clear := Color(color, 0.0)
		color.a = 0.6
		var y := size.y * 0.5
		draw_polyline_colors(PackedVector2Array([Vector2(0, y), Vector2(size.x * 0.2, y), Vector2(size.x * 0.8, y), Vector2(size.x, y)]),
			PackedColorArray([clear, color, color, clear]), 1.0, true)


# Three signal bars for low / medium / high effort.
class Bars extends Control:
	var kit
	var level := 1

	func _init(ui_kit, filled: int = 1) -> void:
		kit = ui_kit
		level = filled
		custom_minimum_size = Vector2(14, 12)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		kit.skin_changed.connect(queue_redraw)

	func set_level(filled: int) -> void:
		level = filled
		queue_redraw()

	func _draw() -> void:
		for i in range(3):
			var h := 5.0 + 3.5 * i
			var rect := Rect2(Vector2(i * 5.0, size.y - h), Vector2(3.0, h))
			draw_rect(rect, kit.c("accent") if i < level else kit.c("panel3"))


# Simple line icons drawn in code (no icon font dependency).
class Icon extends Control:
	var kit
	var kind := "spark"
	var key := "text2"
	var color_override := Color(0, 0, 0, 0)

	func _init(ui_kit, icon_kind: String, icon_size: float = 20.0, color_key: String = "text2") -> void:
		kit = ui_kit
		kind = icon_kind
		key = color_key
		custom_minimum_size = Vector2(icon_size, icon_size)
		size = custom_minimum_size
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		kit.skin_changed.connect(queue_redraw)

	func _draw() -> void:
		var s := minf(size.x, size.y)
		var o := (size - Vector2(s, s)) * 0.5
		var col: Color = color_override if color_override.a > 0.0 else kit.c(key)
		var w := maxf(1.5, s * 0.085)
		var p := func(x: float, y: float) -> Vector2: return o + Vector2(x, y) * s
		match kind:
			"chat":
				draw_arc(p.call(0.5, 0.46), s * 0.34, PI * 0.72, PI * 2.62, 28, col, w, true)
				draw_polyline(PackedVector2Array([p.call(0.27, 0.68), p.call(0.18, 0.86), p.call(0.4, 0.78)]), col, w, true)
			"book":
				draw_polyline(PackedVector2Array([p.call(0.2, 0.84), p.call(0.2, 0.2), p.call(0.8, 0.2), p.call(0.8, 0.84), p.call(0.28, 0.84)]), col, w, true)
				draw_line(p.call(0.2, 0.72), p.call(0.8, 0.72), col, w, true)
				draw_line(p.call(0.38, 0.36), p.call(0.62, 0.36), col, w, true)
			"gear":
				draw_arc(p.call(0.5, 0.5), s * 0.17, 0, TAU, 20, col, w, true)
				for i in range(8):
					var a := TAU * i / 8.0
					draw_line(p.call(0.5, 0.5) + Vector2(cos(a), sin(a)) * s * 0.27, p.call(0.5, 0.5) + Vector2(cos(a), sin(a)) * s * 0.38, col, w * 1.3, true)
			"note":
				draw_circle(p.call(0.36, 0.74), s * 0.12, col)
				draw_line(p.call(0.47, 0.74), p.call(0.47, 0.18), col, w, true)
				draw_polyline(PackedVector2Array([p.call(0.47, 0.18), p.call(0.74, 0.28), p.call(0.74, 0.42), p.call(0.47, 0.34)]), col, w, true)
			"mic":
				draw_line(p.call(0.5, 0.22), p.call(0.5, 0.48), col, s * 0.22, true)
				draw_circle(p.call(0.5, 0.22), s * 0.11, col)
				draw_circle(p.call(0.5, 0.48), s * 0.11, col)
				draw_arc(p.call(0.5, 0.46), s * 0.25, 0.0, PI, 16, col, w, true)
				draw_line(p.call(0.5, 0.71), p.call(0.5, 0.86), col, w, true)
			"send":
				draw_line(p.call(0.22, 0.5), p.call(0.78, 0.5), col, w * 1.2, true)
				draw_polyline(PackedVector2Array([p.call(0.52, 0.26), p.call(0.78, 0.5), p.call(0.52, 0.74)]), col, w * 1.2, true)
			"close":
				draw_line(p.call(0.28, 0.28), p.call(0.72, 0.72), col, w, true)
				draw_line(p.call(0.72, 0.28), p.call(0.28, 0.72), col, w, true)
			"min":
				draw_line(p.call(0.26, 0.5), p.call(0.74, 0.5), col, w, true)
			"plus":
				draw_line(p.call(0.5, 0.24), p.call(0.5, 0.76), col, w, true)
				draw_line(p.call(0.24, 0.5), p.call(0.76, 0.5), col, w, true)
			"search":
				draw_arc(p.call(0.44, 0.44), s * 0.24, 0, TAU, 24, col, w, true)
				draw_line(p.call(0.62, 0.62), p.call(0.82, 0.82), col, w, true)
			"trash":
				draw_line(p.call(0.2, 0.28), p.call(0.8, 0.28), col, w, true)
				draw_line(p.call(0.4, 0.18), p.call(0.6, 0.18), col, w, true)
				draw_polyline(PackedVector2Array([p.call(0.28, 0.36), p.call(0.34, 0.84), p.call(0.66, 0.84), p.call(0.72, 0.36)]), col, w, true)
			"check":
				draw_polyline(PackedVector2Array([p.call(0.22, 0.52), p.call(0.42, 0.72), p.call(0.8, 0.3)]), col, w * 1.2, true)
			"lock":
				draw_rect(Rect2(p.call(0.24, 0.46), Vector2(s * 0.52, s * 0.38)), col, false, w)
				draw_arc(p.call(0.5, 0.46), s * 0.17, PI, TAU, 12, col, w, true)
			_:
				var points := PackedVector2Array()
				for q in kit.STAR:
					points.append(o + q * s)
				draw_colored_polygon(points, col)


# On/off switch drawn in skin colours.
class Switch extends Button:
	var kit

	func _init(ui_kit, on: bool) -> void:
		kit = ui_kit
		toggle_mode = true
		button_pressed = on
		flat = true
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(46, 26)
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			add_theme_stylebox_override(state, StyleBoxEmpty.new())

	func _ready() -> void:
		kit.skin_changed.connect(queue_redraw)
		toggled.connect(func(_on: bool) -> void: queue_redraw())

	func _draw() -> void:
		var track := Rect2(Vector2(0, (size.y - 26) * 0.5), Vector2(46, 26))
		var points: PackedVector2Array = kit.rounded_rect(track, [13, 13, 13, 13])
		var colors := PackedColorArray()
		for p in points:
			colors.append(kit.c("btn_a").lerp(kit.c("btn_b"), (p.x - track.position.x) / 46.0) if button_pressed else kit.c("panel3"))
		draw_polygon(points, colors)
		var knob_x := track.position.x + (33.0 if button_pressed else 13.0)
		draw_circle(Vector2(knob_x, track.position.y + 13), 10.0, Color.WHITE)


# Illustration crop with a reading scrim; corners follow the window shape.
class ArtCover extends Control:
	var kit
	var skin_name := ""
	var radii := [22.0, 0.0, 0.0, 22.0]
	var scrim := true

	func _init(ui_kit, corners: Array = [22.0, 0.0, 0.0, 22.0]) -> void:
		kit = ui_kit
		radii = corners
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		kit.skin_changed.connect(queue_redraw)
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x < 2.0 or size.y < 2.0:
			return
		var name: String = skin_name if skin_name != "" else kit.skin
		var points: PackedVector2Array = kit.rounded_rect(Rect2(Vector2.ZERO, size), radii)
		var texture: Texture2D = kit.art(name)
		if texture == null:
			var fallback := PackedColorArray()
			for p in points:
				fallback.append(kit.c("btn_a").lerp(kit.c("btn_b"), p.y / size.y))
			draw_polygon(points, fallback)
		else:
			var tex_size := texture.get_size()
			var cover := maxf(size.x / tex_size.x, size.y / tex_size.y)
			var view := size / cover
			var focus: Vector2 = kit.SKIN_META[name]["focus"]
			var origin := (tex_size * focus - view * 0.5).clamp(Vector2.ZERO, tex_size - view)
			var uvs := PackedVector2Array()
			var white := PackedColorArray()
			for p in points:
				uvs.append((origin + p / cover) / tex_size)
				white.append(Color.WHITE)
			draw_polygon(points, white, uvs, texture)
		if scrim:
			var shade: Color = kit.c("scrim")
			var colors := PackedColorArray()
			for p in points:
				var t := clampf((p.y / size.y - 0.4) / 0.6, 0.0, 1.0)
				colors.append(Color(shade, shade.a * t))
			draw_polygon(points, colors)
