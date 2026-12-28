extends RefCounted
## What her face and head do with the line she is speaking.
##
## The voice service leaves a timeline beside each WAV (<name>.mouth.json): which
## vowel sounds when, where she pauses, which syllables she stresses. The lips
## follow the vowels, a blink falls into a pause, the head dips a little on a
## stress. Without a timeline the jaw follows loudness, as before.

const LIPS := {
	"a": {"あ": 0.78},
	"i": {"い": 0.72, "あ": 0.06},
	"u": {"う": 0.86},
	"e": {"え": 0.70},
	"o": {"お": 0.80},
	"n": {"い": 0.40, "あ": 0.10},
}
const LEAD := 0.04           # lips are in place just before the sound
const HALF_WINDOW := 0.045   # neighbouring vowels melt into each other
const CLOSED_WEIGHT := 2.2   # b, p and m must visibly meet
const MAX_KEYS := 4000
const BEAT_SECONDS := 0.42
const BLINK_REST := 1.6      # seconds between a blink and the next one in a pause

# Held under the timed presets for as long as she talks. Never a mouth shape.
const MOODS := {
	"neutral": {"笑い": 0.18},
	"happy": {"笑い": 0.34, "上": 0.12},
	"surprised": {"上": 0.36, "笑い": 0.08},
	"sad": {"困る": 0.52, "下瞼上げ": 0.10},
	"angry": {"怒り": 0.45, "じと目": 0.16},
	"shy": {"困る": 0.26, "笑い": 0.20, "下": 0.12},
	"thinking": {"笑い": 0.08, "じと目": 0.10},
}
const HELD := ["笑い", "上", "下", "困る", "怒り", "じと目", "下瞼上げ"]
const WARM := ["哈哈", "嘿嘿", "嘻嘻", "太好了", "好耶", "开心", "喜欢", "真棒", "好棒", "恭喜"]
const TENDER := ["对不起", "抱歉", "难过", "辛苦", "心疼", "呜", "别怕", "累了", "没关系", "可惜"]

var mood := "neutral"
var mood_request := ""
var strength := 1.0
var talking := false
var head := Vector3.ZERO     # degrees: nod (down is positive), turn, tilt
var keys: Array = []
var pauses: Array = []
var beats: Array = []
var length := 0.0
var asks := false
var line_face := {}
var _cursor := 0
var _pause := 0
var _side := 1.0


func set_mood(emotion: String, intensity: float, request_id: String) -> void:
	mood_request = request_id
	mood = emotion if MOODS.has(emotion) else "neutral"
	strength = clampf(0.6 + 0.5 * intensity, 0.6, 1.1) if is_finite(intensity) else 1.0


func begin(audio_path: String, text: String, seconds: float, request_id: String = "") -> void:
	end()
	if request_id != mood_request:  # a remark of her own does not inherit the last reply's mood
		set_mood("neutral", 0.8, request_id)
	talking = true
	length = seconds
	_side = -_side
	var line := text.strip_edges().trim_suffix("”").trim_suffix("」")
	asks = line.ends_with("？") or line.ends_with("?") or line.ends_with("？！")
	line_face = (MOODS[mood] as Dictionary).duplicate()
	for name in line_face:
		line_face[name] = float(line_face[name]) * strength
	if mood in ["neutral", "happy"]:
		if WARM.any(func(word: String) -> bool: return text.contains(word)):
			line_face["笑い"] = maxf(float(line_face.get("笑い", 0.0)), 0.36)
		elif TENDER.any(func(word: String) -> bool: return text.contains(word)):
			line_face = {"困る": 0.34, "笑い": 0.10}
	_read(audio_path.get_basename() + ".mouth.json")


func end() -> void:
	talking = false
	keys = []
	pauses = []
	beats = []
	line_face = {}
	asks = false
	_cursor = 0
	_pause = 0


func has_timeline() -> bool:
	return not keys.is_empty()


func _read(path: String) -> void:
	if path.length() < 12 or not FileAccess.file_exists(path):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or int(data.get("v", 0)) != 1:
		return
	keys = _rows(data.get("mouth"), 3)
	pauses = _rows(data.get("pauses"), 2)
	beats = _rows(data.get("beats"), 2)


static func _rows(value: Variant, width: int) -> Array:
	## Accept only a well-formed, ordered list: a damaged file means no timeline.
	if not value is Array or value.size() > MAX_KEYS:
		return []
	var last := -1.0
	for row in value:
		if not row is Array or row.size() != width or not row[0] is float or row[0] < last:
			return []
		if width == 3 and (not row[1] is String or not row[2] is float):
			return []
		if width == 2 and not row[1] is float:
			return []
		last = row[0]
	return value


func lips(seconds: float, loud: float) -> Dictionary:
	## Mouth shapes at this moment. `loud` is 0..1.
	if keys.is_empty():
		return {"あ": 0.72 * loud}
	var from := (seconds + LEAD - HALF_WINDOW) * 1000.0
	var to := (seconds + LEAD + HALF_WINDOW) * 1000.0
	if _cursor > 0 and float(keys[_cursor][0]) > from:
		_cursor = 0
	while _cursor + 1 < keys.size() and float(keys[_cursor + 1][0]) <= from:
		_cursor += 1
	var out := {}
	var total := 0.0
	var index := _cursor
	while index < keys.size() and float(keys[index][0]) < to:
		var stop := float(keys[index + 1][0]) if index + 1 < keys.size() else INF
		var share := minf(stop, to) - maxf(float(keys[index][0]), from)
		if share > 0.0:
			var shape := str(keys[index][1])
			if shape == "-":
				share *= CLOSED_WEIGHT
			total += share
			for name in LIPS.get(shape, {}):
				out[name] = float(out.get(name, 0.0)) + share * float(LIPS[shape][name]) * clampf(0.35 + 0.65 * float(keys[index][2]), 0.0, 1.0)
		index += 1
	# A soft syllable opens less; silence always closes.
	var volume := smoothstep(0.02, 0.30, loud) * (0.55 + 0.45 * loud)
	for name in out:
		out[name] = float(out[name]) / maxf(total, 0.001) * volume
	return out


func advance(seconds: float) -> bool:
	## Head for this moment; true when a pause begins and a blink would fit.
	var nod := 0.0
	for beat in beats:
		var since := seconds - float(beat[0]) / 1000.0 + 0.05
		if since < 0.0:
			break
		if since < BEAT_SECONDS:
			nod += sin(PI * pow(since / BEAT_SECONDS, 0.7)) * lerpf(0.8, 2.4, clampf(float(beat[1]), 0.0, 1.0))
	var closing := smoothstep(0.55, 0.85, seconds / maxf(length, 0.1)) if length > 0.0 else 0.0
	var tilt := 0.0
	if asks:
		tilt = 3.2 * closing * _side
		nod -= 1.2 * closing
	match mood:
		"sad": nod += 3.0
		"shy":
			nod += 2.2
			tilt += 1.6 * _side
	head = Vector3(nod, 0.0, tilt)
	if _pause < pauses.size() and seconds * 1000.0 >= float(pauses[_pause][0]):
		_pause += 1
		return true
	return false


func face(name: String, target: float, seconds: float, blink: float) -> float:
	## The mood stays on her face while she talks; timed expressions still win.
	if not talking or name not in HELD:
		return target
	var held := float(line_face.get(name, 0.0))
	if name == "上" and asks and length > 0.0:
		held = maxf(held, 0.42 * smoothstep(0.55, 0.85, seconds / length))
	if name in ["笑い", "じと目", "下瞼上げ"]:
		held *= 1.0 - clampf(blink, 0.0, 1.0)
	return maxf(target, held)
