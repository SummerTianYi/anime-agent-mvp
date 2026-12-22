extends SceneTree
## Offline. A smile must never crumple a lid (shapes summed past closed), never
## rest on a half-closed slit, and always smile with the mouth as well.

const DT := 1.0 / 60.0
const SIDES := {
	"L": ["まばたき", "笑い", "まばたき左", "ウィンク"],
	"R": ["まばたき", "笑い", "まばたき右", "ウィンク右"],
}
var failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	OS.set_environment("AGENT_CORE_WS_URL", "ws://127.0.0.1:1/ws")
	var runtime: Node = load("res://main.tscn").instantiate()
	root.add_child(runtime)
	runtime.set_process(false)
	for event in ["avatar.greet", "avatar.smile", "avatar.wink", "avatar.listen"]:
		for blink_at in [-1.0, 0.0, 0.3, 1.0, 1.9]:
			_watch(runtime, event, blink_at)
	for intensity in [0.2, 0.5, 0.7, 0.85, 1.0]:
		_watch(runtime, "avatar.smile", 0.5, intensity)
	if failures.is_empty():
		print("GODOT_SMILE_OK")
		quit(0)
	else:
		print("GODOT_SMILE_FAIL ", failures)
		quit(1)


func _watch(runtime: Node, event: String, blink_at: float, intensity: float = -1.0) -> void:
	for settle in 60:
		runtime._clear_emotions()
		for name in runtime.expression_ids:
			runtime._set_expression(name, 0.0)
		runtime._process_expressions(DT)
	var payload := {} if intensity < 0.0 else {"intensity": intensity}
	runtime.blink_timer = 99.0 if blink_at < 0.0 else blink_at
	runtime.handle_agent_event(event, payload)
	var title := "%s blink %.1f strength %.2f" % [event, blink_at, intensity]
	var mouth := 0.0
	var slit := {"L": 0, "R": 0}
	for frame in 180:
		runtime._process_expressions(DT)
		mouth = maxf(mouth, _shape(runtime, "にやり"))
		for side in SIDES:
			var closed := 0.0
			for name in SIDES[side]:
				closed += _shape(runtime, name)
			if closed > 1.06:
				_fail("%s: lid %s pushed to %.2f" % [title, side, closed])
				return
			slit[side] = slit[side] + 1 if closed > 0.6 and closed < 0.95 else 0
			if slit[side] > 15:
				_fail("%s: lid %s rests on a slit (%.2f)" % [title, side, closed])
				return
	if mouth < 0.15:
		_fail("%s: only the eyes smile (%.2f)" % [title, mouth])


func _shape(runtime: Node, name: String) -> float:
	return runtime.face_mesh.get_blend_shape_value(runtime.expression_ids[name])


func _fail(message: String) -> void:
	failures.append(message)
