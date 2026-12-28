extends SceneTree
## Offline check of the speaking face: lips follow the timeline, close in pauses
## and on b/p/m, moods hold without touching the mouth, bad files fall back.

const Face := preload("res://speech_face.gd")
var checks := 0
var failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)


func _write(path: String, data: Variant) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(data if data is String else JSON.stringify(data))
	file.close()


func _strongest(shapes: Dictionary) -> String:
	var best := ""
	for name in shapes:
		if best.is_empty() or shapes[name] > shapes[best]:
			best = name
	return best if best != "" and float(shapes[best]) > 0.05 else ""


func _run() -> void:
	var wav := OS.get_user_data_dir() + "/face-test.wav"
	var side := OS.get_user_data_dir() + "/face-test.mouth.json"
	_write(side, {"v": 1, "mouth": [[0, "a", 1.0], [300, "i", 0.6], [600, "-", 0.0], [900, "u", 0.6], [1200, "e", 0.75],
		[1500, "o", 0.85], [1700, "-", 0.0], [1790, "a", 1.0], [2100, "-", 0.0]], "pauses": [[600, 900]], "beats": [[300, 1.0]]})
	var face := Face.new()
	face.begin(wav, "你是认真的吗？", 2.2)
	_check(face.has_timeline() and face.asks, "timeline and question are read")
	for expected in [[0.15, "あ"], [0.45, "い"], [1.05, "う"], [1.35, "え"], [1.6, "お"], [1.95, "あ"]]:
		_check(_strongest(face.lips(expected[0], 0.9)) == expected[1], "vowel at %.2f" % expected[0])
	_check(_strongest(face.lips(0.75, 0.9)) == "", "lips close in a pause")
	var open_a := float(face.lips(1.95, 0.9).get("あ", 0.0))
	var closure := 0.0
	for value in face.lips(1.70, 0.9).values():
		closure += value
	_check(closure < open_a * 0.35, "b/p/m brings the lips together")
	_check(float(face.lips(0.15, 0.0).get("あ", 0.0)) < 0.001, "silence keeps the mouth shut")
	_check(float(face.lips(0.15, 0.3).get("あ", 0.0)) < float(face.lips(0.15, 1.0).get("あ", 0.0)), "louder opens wider")
	_check(_strongest(face.lips(0.15, 0.9)) == "あ", "seeking back works")
	var highest := 0.0
	var pauses := 0
	for frame in 132:
		pauses += 1 if face.advance(frame / 60.0) else 0
		highest = maxf(highest, absf(face.head.x) + absf(face.head.z))
	_check(pauses == 1, "one pause, one chance to blink")
	_check(highest > 0.8 and highest < 7.0, "head moves a little: %.2f" % highest)
	_check(face.face("上", 0.0, 2.1, 0.0) > 0.3 and face.face("上", 0.0, 0.2, 0.0) < 0.05, "brows rise at the end of a question")
	_check(face.face("あ", 0.0, 0.2, 0.0) == 0.0, "a mood never writes the mouth")
	for mood in Face.MOODS:
		face.set_mood(mood, 1.0, "r")
		face.begin(wav, "今天天气不错。", 2.2, "r")
		for name in Face.HELD:
			var value := face.face(name, 0.0, 1.0, 0.0)
			_check(value >= 0.0 and value <= 0.6, "bounded " + mood + " " + name)
	face.set_mood("sad", 0.8, "r")
	face.begin(wav, "我有点难过。", 2.2, "r")
	_check(face.face("困る", 0.0, 1.0, 0.0) > 0.4 and face.face("笑い", 0.0, 1.0, 0.0) == 0.0, "sad words are not said with a smile")
	face.begin(wav, "哎呀。", 2.2, "someone-else")
	_check(face.face("困る", 0.0, 1.0, 0.0) == 0.0, "the mood ends with its reply")
	face.end()
	_check(face.face("笑い", 0.0, 1.0, 0.0) == 0.0 and not face.has_timeline(), "nothing is held after the line")
	for bad in ["{", "[]", {"v": 2, "mouth": [[0, "a", 1.0]]}, {"v": 1, "mouth": [[300, "a", 1.0], [100, "i", 1.0]]},
			{"v": 1, "mouth": [[0, 5, 1.0]]}, {"v": 1, "mouth": "a"}, {"v": 1}]:
		_write(side, bad)
		face.begin(wav, "好。", 1.0)
		_check(not face.has_timeline() and float(face.lips(0.2, 1.0).get("あ", 0.0)) > 0.6, "damaged file falls back to loudness")
	DirAccess.remove_absolute(side)
	print("GODOT_SPEECH_FACE_", "PASS " if failures.is_empty() else "FAIL ", {"checks": checks, "failures": failures})
	quit(0 if failures.is_empty() else 1)
