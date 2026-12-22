extends SceneTree
## Offline regression for the natural motion layer: hand-over continuity, planted
## feet, untouched source poses, strand integrity, pirouette framing, rollback.
## It bounds the motions listed here; it is not a promise about future clips.

const DT := 1.0 / 60.0
const WATCHED := ["頭", "上半身2", "腕.L", "腕.R", "ひじ.L", "ひじ.R", "手首.L", "手首.R"]
# Largest model-space turn of any watched bone in one 60 Hz frame, in degrees.
# The same scenarios peaked at 168 (interruptions) and 162 (pirouette end) before.
const SCENARIOS := [
	["nod", [[0.6, "avatar.nod"]], 3.0, 4.0],
	["wave", [[0.6, "avatar.wave"]], 4.0, 12.0],
	["greet", [[0.6, "avatar.greet"]], 4.0, 12.0],
	["listen", [[0.6, "rec"], [3.6, "norec"]], 6.5, 6.0],
	["think", [[0.6, "avatar.think"]], 10.8, 6.0],
	["interrupt", [[0.6, "avatar.think"], [3.6, "rec"], [5.0, "norec"], [5.5, "avatar.wave"], [6.6, "avatar.nod"]], 8.5, 20.0],
	["pirouette", [[0.6, "avatar.pirouette"]], 4.5, 30.0],
]
var failures: Array[String] = []
var report := {}
var pose := {}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	OS.set_environment("AGENT_CORE_WS_URL", "ws://127.0.0.1:1/ws")
	OS.set_environment("ANIME_AGENT_NATURAL_MOTION", "0")
	var plain: Node = load("res://main.tscn").instantiate()
	root.add_child(plain)
	_check(plain.natural_motion == null, "switch off removes the layer")
	_check(is_equal_approx(plain.authored_motion_player.get_animation(&"pirouette").length, _source_length()), "switch off keeps the original pirouette")
	var plain_idle: Quaternion = plain.rest_bone_rotations[plain.skeleton.find_bone("腕.R")]
	plain.free()
	OS.set_environment("ANIME_AGENT_NATURAL_MOTION", "1")

	var runtime: Node = load("res://main.tscn").instantiate()
	root.add_child(runtime)
	runtime.set_process(false)
	var rig: Skeleton3D = runtime.skeleton
	var layer: SkeletonModifier3D = runtime.natural_motion
	_check(layer != null and layer.ropes.size() == 9 and layer.skirt.size() == 16, "layer covers pigtails, tie, ribbons and skirt")
	runtime.authored_motion_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	rig.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
	rig.skeleton_updated.connect(func() -> void:
		for bone_name in WATCHED + ["足首D.L", "足首D.R", "下半身", "Skirt_2_4"]:
			pose[bone_name] = rig.get_bone_global_pose(rig.find_bone(bone_name)))
	runtime._play_default_idle_motion()
	var arm := rig.find_bone("腕.R")
	var feet: Array = []
	var strayed := 0.0
	for frame in 600:
		_step(runtime)
		if frame == 30:
			feet = [pose["足首D.L"].origin, pose["足首D.R"].origin]
		elif frame > 30:
			strayed = maxf(strayed, maxf(feet[0].distance_to(pose["足首D.L"].origin), feet[1].distance_to(pose["足首D.R"].origin)))
	_check(strayed < 0.0015, "feet stay planted in idle, moved %.5f m" % strayed)
	_check(rig.get_bone_pose_rotation(arm).angle_to(plain_idle) < 0.0005, "source pose stays readable and unmodified")
	report["feet_mm"] = snappedf(strayed * 1000.0, 0.001)

	for scenario in SCENARIOS:
		_scenario(runtime, scenario)
		_upright(runtime, str(scenario[0]))
	# The spin moves the body centre, which idle has no keys for.
	for after in [0.4, 1.0, 1.7]:
		for next in ["avatar.greet", "avatar.think", "rec"]:
			_scenario(runtime, ["spin cut", [[0.1, "avatar.pirouette"], [0.1 + after, next], [2.6, "norec"]], 14.0 if next == "avatar.think" else 6.5, 180.0])
			_upright(runtime, "a spin cut by %s at %.1f s" % [next, after])
	for turn in ["avatar.turn_left", "avatar.reset"]:
		runtime.handle_agent_event(turn)
		for frame in 90:
			_step(runtime)
	# A stall (window drag, sleep) must not explode the strands.
	runtime.authored_motion_player.advance(3.0)
	runtime._process(3.0)
	_settle(rig, 3.0)
	for frame in 60:
		_step(runtime)
	_strands(layer, "after a 3 s stall")

	var budget := []
	for frame in 240:
		runtime.authored_motion_player.advance(DT)
		var began := Time.get_ticks_usec()
		_settle(rig, DT)
		budget.append(Time.get_ticks_usec() - began)
	budget.sort()
	report["layer_ms_median"] = budget[120] / 1000.0
	report["layer_ms_p95"] = budget[228] / 1000.0
	_check(budget[120] < 6000, "layer cost %.2f ms" % report["layer_ms_median"])
	if failures.is_empty():
		print("GODOT_NATURAL_MOTION_OK", report)
		quit(0)
	else:
		for failure in failures:
			push_error(failure)
		print("GODOT_NATURAL_MOTION_FAIL ", failures, report)
		quit(1)


func _step(runtime: Node) -> void:
	runtime.authored_motion_player.advance(DT)
	runtime._process(DT)
	_settle(runtime.skeleton, DT)


func _upright(runtime: Node, title: String) -> void:
	## Whatever she just did, back in idle she has to stand straight again.
	for frame in 900:
		if runtime.authored_motion_name == &"idle" and runtime.action_name == "idle":
			break
		_step(runtime)
	for frame in 120:
		_step(runtime)
	var rig: Skeleton3D = runtime.skeleton
	var spots := {}
	for bone_name in ["頭", "足首D.L", "足首D.R"]:
		spots[bone_name] = rig.get_bone_global_pose(rig.find_bone(bone_name)).origin
	var body: Vector3 = spots["頭"] - (spots["足首D.L"] + spots["足首D.R"]) * 0.5
	var lean := rad_to_deg(body.angle_to(Vector3.UP))
	report["lean_after"] = maxf(float(report.get("lean_after", 0.0)), snappedf(lean, 0.1))
	_check(lean < 3.0, "she still leans %.1f degrees after %s" % [lean, title])


func _settle(rig: Skeleton3D, delta: float) -> void:
	# advance() only queues the modifiers; run the queued update right away.
	rig.advance(delta)
	rig.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)


func _scenario(runtime: Node, scenario: Array) -> void:
	var events: Array = scenario[1].duplicate(true)
	var before := {}
	var widest := 0.0
	var where := ""
	var facing: Array[float] = []
	for frame in int(float(scenario[2]) / DT):
		while not events.is_empty() and frame * DT >= float(events[0][0]):
			match str(events[0][1]):
				"rec": runtime._set_voice_motion_state("recording")
				"norec": runtime._set_voice_motion_state("idle")
				_: runtime.handle_agent_event(events[0][1])
			events.pop_front()
		_step(runtime)
		for bone_name in WATCHED:
			var now: Quaternion = pose[bone_name].basis.get_rotation_quaternion()
			if before.has(bone_name):
				var turn := rad_to_deg((before[bone_name] as Quaternion).angle_to(now))
				if turn > widest:
					widest = turn
					where = "%s at %.2f s" % [bone_name, frame * DT]
			before[bone_name] = now
		if runtime.authored_motion_name == &"pirouette":
			facing.append(absf(rad_to_deg((pose["下半身"].basis * runtime.skeleton.get_bone_global_rest(runtime.skeleton.find_bone("下半身")).basis.inverse() * Vector3.BACK).signed_angle_to(Vector3.BACK, Vector3.UP))))
	report[scenario[0]] = snappedf(widest, 0.1)
	_check(widest < float(scenario[3]), "%s: %.1f degrees in one frame, %s" % [scenario[0], widest, where])
	_check(runtime.authored_motion_name == runtime.default_idle_motion, "%s returns to idle" % scenario[0])
	_strands(runtime.natural_motion, scenario[0])
	if scenario[0] == "pirouette":
		_check(facing.size() > 60 and facing[0] < 30.0 and facing[-1] < 30.0, "pirouette opens and closes facing the viewer: %s" % [[facing[0], facing[-1]]])
		_check(facing.max() > 150.0, "pirouette still turns fully around")


func _strands(layer: SkeletonModifier3D, moment: String) -> void:
	for rope in layer.ropes:
		for i in range(1, rope.at.size()):
			var point: Vector3 = rope.at[i]
			var rest: float = layer.skeleton.get_bone_rest(rope.bones[i]).origin.length()
			if not point.is_finite() or absf(point.distance_to(rope.at[i - 1]) - rest) > 0.003:
				_check(false, "%s link %d broke or stretched %s" % [rope.group, i, moment])
				return


func _source_length() -> float:
	var take: Node = load("res://assets/motions/luotianyi_pirouette.glb").instantiate()
	var player: AnimationPlayer = take.find_children("*", "AnimationPlayer", true, false)[0]
	var length := 0.0
	for clip in player.get_animation_list():
		if clip != &"RESET":
			length = player.get_animation(clip).length
	take.free()
	return length


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
