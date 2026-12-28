extends SkeletonModifier3D
## Natural motion layer. Runs after every existing pose writer and never edits
## their data: scripts still read the untouched pose, and removing this node
## (ANIME_AGENT_NATURAL_MOTION=0) restores the previous behaviour exactly.
##   1. inertial hand-over when the motion source changes (no one-frame snaps)
##   2. breathing, weight shift with planted feet, relaxed fingers, eye darts
##   3. engine spring bones for hair, tie, ribbons and skirt, with body capsules

const SPRING_GROUPS := {
	# prefix list, stiffness, drag, joint radius, stiffness falloff, colliders
	"trinket": {"stiffness": 1.6, "drag": 0.35, "radius": 0.006, "tip": 0.8, "hit": ["torso", "arm"]},
	"skirt": {"stiffness": 3.2, "drag": 0.55, "radius": 0.012, "tip": 0.8, "hit": ["leg", "arm"]},
	"hair": {"stiffness": 11.0, "drag": 0.72, "radius": 0.004, "tip": 0.7, "hit": []},
}
const BODY_CAPSULES := [
	# id, group, bone, from, to (rest pose, skeleton space), radius
	["ChestL", "torso", "上半身2", Vector3(0.045, 1.15, 0.030), Vector3(0.045, 1.24, 0.000), 0.075],
	["ChestR", "torso", "上半身2", Vector3(-0.045, 1.15, 0.030), Vector3(-0.045, 1.24, 0.000), 0.075],
	["WaistL", "torso", "上半身", Vector3(0.030, 1.02, 0.022), Vector3(0.030, 1.12, 0.022), 0.070],
	["WaistR", "torso", "上半身", Vector3(-0.030, 1.02, 0.022), Vector3(-0.030, 1.12, 0.022), 0.070],
	["HipL", "torso", "下半身", Vector3(0.045, 0.90, 0.010), Vector3(0.040, 1.00, 0.018), 0.080],
	["HipR", "torso", "下半身", Vector3(-0.045, 0.90, 0.010), Vector3(-0.040, 1.00, 0.018), 0.080],
	["ThighL", "leg", "足D.L", Vector3(0.060, 0.86, -0.004), Vector3(0.054, 0.60, -0.004), 0.066],
	["ThighR", "leg", "足D.R", Vector3(-0.060, 0.86, -0.004), Vector3(-0.054, 0.60, -0.004), 0.066],
	["ShinL", "leg", "ひざD.L", Vector3(0.053, 0.56, -0.006), Vector3(0.056, 0.16, -0.030), 0.050],
	["ShinR", "leg", "ひざD.R", Vector3(-0.053, 0.56, -0.006), Vector3(-0.056, 0.16, -0.030), 0.050],
	["UpperArmL", "arm", "腕.L", Vector3(0.130, 1.263, -0.029), Vector3(0.315, 1.263, -0.029), 0.034],
	["UpperArmR", "arm", "腕.R", Vector3(-0.130, 1.263, -0.029), Vector3(-0.315, 1.263, -0.029), 0.034],
	["ForearmL", "arm", "ひじ.L", Vector3(0.325, 1.263, -0.029), Vector3(0.500, 1.263, -0.029), 0.034],
	["ForearmR", "arm", "ひじ.R", Vector3(-0.325, 1.263, -0.029), Vector3(-0.500, 1.263, -0.029), 0.034],
	["HandL", "arm", "手首.L", Vector3(0.520, 1.258, -0.029), Vector3(0.600, 1.250, -0.029), 0.026],
	["HandR", "arm", "手首.R", Vector3(-0.520, 1.258, -0.029), Vector3(-0.600, 1.250, -0.029), 0.026],
]
const ROPE_GROUPS := {
	# Long chains. root/tip: how fast each end returns to its animated place.
	"pigtail": {"root": 3.4, "tip": 1.15, "damping": 0.42, "radius": 0.014, "bend": 13.0, "hit": ["torso", "arm", "leg"]},
	"tie": {"root": 5.0, "tip": 2.4, "damping": 0.40, "radius": 0.008, "bend": 25.0, "hit": ["torso", "arm"]},
	"ribbon": {"root": 3.2, "tip": 1.2, "damping": 0.35, "radius": 0.009, "bend": 15.0, "hit": ["leg", "arm"]},
}
const SKIRT_CLEARANCE := 0.082
const SKIRT_MAX_LIFT := 1.75
const CARRY := 0.78  # share of the body's own turn and travel the strands follow
const ROPE_SPEED := 4.5
const PUSH_LIMIT := 0.9  # m/s: a hand brushing past must not flick the strand
const BREATH_SECONDS := 3.7
const FINGERS := ["人指", "中指", "薬指", "小指"]
const FINGER_CURL := [9.0, 13.0, 9.0]

var runtime: Node
var skeleton: Skeleton3D
var springs: SpringBoneSimulator3D
var ropes: Array[Dictionary] = []
var capsules: Array[Dictionary] = []
var baked_hair := 0.0
var guard := {"L": Vector3.ZERO, "R": Vector3.ZERO}
var skirt_bone := -1
var skirt: Array[Dictionary] = []
var carrier := -1
var carrier_pose := Transform3D.IDENTITY
var clock := 0.0
var last_key := ""
var last_position := 0.0
# Inertial hand-over: critically damped rotation-vector offset per bone.
var body_bones := PackedInt32Array()
var root_bones := PackedInt32Array()
var last_rotation: Array[Quaternion] = []
var prior_rotation: Array[Quaternion] = []
var offset := PackedVector3Array()
var offset_velocity := PackedVector3Array()
var last_root := PackedVector3Array()
var root_offset := PackedVector3Array()
var root_velocity := PackedVector3Array()
var omega := 12.0
var settling := false
var primed := false
var fresh := 0
# Overlay
var life := 0.0
var arm_life := 0.0
var gesture := 0.0
var gesture_name := ""
var axes := {}
var eye := Vector2.ZERO
var eye_target := Vector2.ZERO
var eye_timer := 1.2
var speech_head := Vector3.ZERO
var rng := RandomNumberGenerator.new()


static func attach(owner_runtime: Node) -> SkeletonModifier3D:
	var layer: SkeletonModifier3D = load("res://natural_motion.gd").new()
	layer.name = "NaturalMotion"
	layer.runtime = owner_runtime
	owner_runtime.skeleton.add_child(layer)
	layer._setup()
	return layer


static func align_clip(animation: Animation, plan: Dictionary, root_path: NodePath, above: Transform3D) -> void:
	## Re-frame a mocap take without touching its file: keep only [start, end],
	## turn the whole take so it opens facing the camera, and hold her in place.
	var start := float(plan.get("start", 0.0))
	var stop := float(plan.get("end", animation.length))
	var speed := float(plan.get("speed", 1.0))
	var turn := Quaternion(Vector3.UP, deg_to_rad(float(plan.get("yaw", 0.0))))
	var from: Array = plan.get("from", [0.0, 0.0])
	var to: Array = plan.get("to", from)
	var span: Array = plan.get("travel", [start, stop])
	var frames := int(ceil((stop - start) / speed * 60.0))
	for track in range(animation.get_track_count() - 1, -1, -1):
		var kind := animation.track_get_type(track)
		if kind not in [Animation.TYPE_POSITION_3D, Animation.TYPE_ROTATION_3D, Animation.TYPE_SCALE_3D]:
			animation.remove_track(track)
			continue
		if animation.track_get_key_count(track) < 2:
			continue
		var values := []
		for i in frames + 1:
			var at := minf(start + i / 60.0 * speed, stop)
			match kind:
				Animation.TYPE_POSITION_3D: values.append(animation.position_track_interpolate(track, at))
				Animation.TYPE_ROTATION_3D: values.append(animation.rotation_track_interpolate(track, at))
				_: values.append(animation.scale_track_interpolate(track, at))
		if kind == Animation.TYPE_ROTATION_3D:
			values = _calm(values)
		while animation.track_get_key_count(track) > 0:
			animation.track_remove_key(track, animation.track_get_key_count(track) - 1)
		for i in values.size():
			animation.track_insert_key(track, i / 60.0, values[i])
	# `above` maps the carrying bone's parent space to model space.
	var into := above.affine_inverse()
	for track in animation.get_track_count():
		if animation.track_get_path(track) != root_path:
			continue
		for key in animation.track_get_key_count(track):
			var value: Variant = animation.track_get_key_value(track, key)
			if animation.track_get_type(track) == Animation.TYPE_ROTATION_3D:
				animation.track_set_key_value(track, key, (into.basis.get_rotation_quaternion() * turn * above.basis.get_rotation_quaternion() * value).normalized())
			elif animation.track_get_type(track) == Animation.TYPE_POSITION_3D:
				var way := smoothstep(float(span[0]), float(span[1]), start + animation.track_get_key_time(track, key) * speed)
				var ground := Vector3(lerpf(from[0], to[0], way), 0.0, lerpf(from[1], to[1], way))
				animation.track_set_key_value(track, key, into * (turn * (above * (value as Vector3) - ground)))
	animation.length = frames / 60.0


static func _calm(keys: Array) -> Array:
	## Removes single-frame capture glitches (a wrist that flips for two frames)
	## with a short Gaussian window; slower movement passes unchanged.
	var out := []
	for i in keys.size():
		var centre: Quaternion = keys[i]
		var sum := Vector4.ZERO
		for k in range(-5, 6):
			var q: Quaternion = keys[clampi(i + k, 0, keys.size() - 1)]
			var weight := exp(-0.5 * pow(k / 2.2, 2.0)) * (-1.0 if q.dot(centre) < 0.0 else 1.0)
			sum += Vector4(q.x, q.y, q.z, q.w) * weight
		sum = sum.normalized()
		out.append(Quaternion(sum.x, sum.y, sum.z, sum.w))
	return out


func _setup() -> void:
	skeleton = runtime.skeleton
	rng.randomize()
	var driven := {}
	var player: AnimationPlayer = runtime.authored_motion_player
	if player != null:
		for clip_name in player.get_animation_list():
			var clip := player.get_animation(clip_name)
			for track in clip.get_track_count():
				var path := clip.track_get_path(track)
				if path.get_subname_count() == 1:
					driven[skeleton.find_bone(str(path.get_subname(0)))] = true
	for bone in runtime.base_bone_rotations:
		driven[bone] = true
	driven.erase(-1)
	for chain in runtime.pigtail_chains:
		for bone in chain:
			driven.erase(bone)
	var ordered := driven.keys()
	ordered.sort()
	body_bones = PackedInt32Array(ordered)
	for name in ["全ての親", "センター", "グルーブ", "腰"]:
		var bone := skeleton.find_bone(name)
		if bone >= 0:
			root_bones.append(bone)
	for bone in body_bones:
		last_rotation.append(skeleton.get_bone_pose_rotation(bone))
		prior_rotation.append(last_rotation[-1])
	offset.resize(body_bones.size())
	offset_velocity.resize(body_bones.size())
	last_root.resize(root_bones.size())
	root_offset.resize(root_bones.size())
	root_velocity.resize(root_bones.size())
	skirt_bone = skeleton.find_bone("下半身")
	_cache_skirt()
	_build_springs()


func _process_modification_with_delta(delta: float) -> void:
	if skeleton == null or runtime == null:
		return
	delta = clampf(delta, 0.0, 0.05)
	clock += delta
	_hand_over(delta)
	_overlay(delta)
	_guard_arms(clip_allows_guard(), delta)
	_lift_skirt()
	_swing_ropes(delta)


# --- 1. inertial hand-over -------------------------------------------------

func _motion_key() -> String:
	if runtime.farewell_exit.closing:
		return last_key  # the exit take already blends from the live pose
	return "%s|%s|%s" % [runtime.authored_motion_active, runtime.authored_motion_name, runtime.action_name]


func _hand_over(delta: float) -> void:
	var key := _motion_key()
	var position := 0.0
	if runtime.authored_motion_active and runtime.authored_motion_player != null:
		position = runtime.authored_motion_player.current_animation_position
	var looped: bool = key == last_key and position + 0.5 < last_position and not runtime.authored_motion_returning
	# Cancelling a clip can flush the skeleton once with a reset pose before the
	# next clip writes its first frame, so the following update counts as well.
	if primed and (key != last_key or looped):
		fresh = 2
	var changed := fresh > 0
	fresh = maxi(fresh - 1, 0)
	last_key = key
	last_position = position
	var widest := 0.0
	var dt := maxf(delta, 0.001)
	for i in body_bones.size():
		var raw := skeleton.get_bone_pose_rotation(body_bones[i])
		if changed:
			var gap := _rotation_vector(raw.inverse() * last_rotation[i])
			var speed := _rotation_vector(prior_rotation[i].inverse() * last_rotation[i]) / dt if delta > 0.004 else offset_velocity[i]
			offset[i] = gap
			offset_velocity[i] = speed.limit_length(7.0)
			widest = maxf(widest, gap.length())
		var out := raw
		if settling or changed:
			out = (raw * _from_vector(offset[i])).normalized()
			skeleton.set_bone_pose_rotation(body_bones[i], out)
		prior_rotation[i] = last_rotation[i]
		last_rotation[i] = out
	for i in root_bones.size():
		var raw := skeleton.get_bone_pose_position(root_bones[i])
		if changed:
			root_offset[i] = last_root[i] - raw
			root_velocity[i] = Vector3.ZERO
			widest = maxf(widest, root_offset[i].length() * 4.0)
		if settling or changed:
			raw += root_offset[i]
			skeleton.set_bone_pose_position(root_bones[i], raw)
		last_root[i] = raw
	if changed:
		omega = lerpf(15.0, 7.5, clampf(widest / 2.4, 0.0, 1.0))
		settling = true
	primed = true
	if not settling:
		return
	# Exact step of x'' = -2wx' - w^2 x: stable at any frame rate.
	var decay := exp(-omega * delta)
	var remaining := 0.0
	for i in offset.size():
		var pull := offset_velocity[i] + offset[i] * omega
		offset_velocity[i] = (offset_velocity[i] - pull * omega * delta) * decay
		offset[i] = (offset[i] + pull * delta) * decay
		remaining = maxf(remaining, offset[i].length_squared())
	for i in root_offset.size():
		var pull := root_velocity[i] + root_offset[i] * omega
		root_velocity[i] = (root_velocity[i] - pull * omega * delta) * decay
		root_offset[i] = (root_offset[i] + pull * delta) * decay
		remaining = maxf(remaining, root_offset[i].length_squared())
	settling = remaining > 1e-9


static func _rotation_vector(q: Quaternion) -> Vector3:
	if q.w < 0.0:
		q = -q
	var v := Vector3(q.x, q.y, q.z)
	var s := v.length()
	return v * 2.0 if s < 1e-6 else v / s * (2.0 * atan2(s, q.w))


static func _from_vector(v: Vector3) -> Quaternion:
	var angle := v.length()
	return Quaternion.IDENTITY if angle < 1e-7 else Quaternion(v / angle, angle)


# --- 2. living overlay -----------------------------------------------------

func _overlay(delta: float) -> void:
	var clip := {}
	if runtime.authored_motion_active:
		clip = runtime.authored_motion_clips.get(String(runtime.authored_motion_name), {})
	var whole_body := str(clip.get("bone_layer", "upper_body")) == "full_body"
	var idle: bool = runtime.authored_motion_name == runtime.default_idle_motion and runtime.authored_motion_active
	var ease := 1.0 - exp(-delta * 3.5)
	life = lerpf(life, 0.0 if whole_body else (1.0 if idle else 0.7), ease)
	arm_life = lerpf(arm_life, 1.0 if idle and not runtime.farewell_exit.closing else 0.0, ease)
	var gesturing: bool = not runtime.authored_motion_active and runtime.action_name in ["wave", "greet", "nod"] and not runtime.farewell_exit.closing
	if gesturing:
		gesture_name = runtime.action_name
	var fading: bool = gesturing and runtime.action_elapsed > runtime.action_duration - 0.45
	gesture = lerpf(gesture, 1.0 if gesturing and not fading else 0.0, 1.0 - exp(-delta * 7.0))

	var breath := sin(clock * TAU / BREATH_SECONDS)
	var sway := sin(clock * 0.62) * 0.7 + sin(clock * 0.27 + 1.3) * 0.3
	var drift := sin(clock * 0.41 + 0.6) * 0.6 + sin(clock * 0.93 + 2.1) * 0.4
	_shift_weight(sway, drift, breath)

	var x := Vector3.RIGHT
	var y := Vector3.UP
	var z := Vector3.BACK  # she faces +Z
	_turn("上半身", z, (sway * 1.5) * life)
	_turn("上半身2", x, (-0.75 * breath) * life)
	_turn("上半身2", y, (0.9 * drift) * life)
	_turn("首", x, (0.45 * breath) * life)
	_turn("頭", z, (-0.9 * sway + 0.5 * drift) * life)
	for side in ["L", "R"]:
		var s := 1.0 if side == "L" else -1.0
		_turn("肩." + side, z, s * 0.9 * breath * life)
		if arm_life > 0.001:
			var lag := sin(clock * 0.62 - 0.7 + (0.5 if side == "L" else 0.0))
			_turn("腕." + side, z, (-s * 0.7 * breath + 0.9 * lag) * arm_life)
			_turn("ひじ." + side, y, -s * (6.0 + 1.2 * lag) * arm_life)
			for finger in FINGERS:
				for joint in 3:
					_turn(finger + "１２３"[joint] + "." + side, z, -s * FINGER_CURL[joint] * arm_life)
	if gesture > 0.001:
		if gesture_name == "nod":
			_turn("上半身2", x, 2.2 * gesture)
		else:
			_turn("上半身", z, 2.0 * gesture)
			_turn("上半身2", z, 1.6 * gesture)
			_turn("頭", z, -5.5 * gesture + 1.2 * gesture * sin(runtime.action_elapsed * PI * 2.2))
			_turn("肩.R", z, -6.0 * gesture)

	var talking: bool = runtime.speech_face.talking
	speech_head = speech_head.lerp(runtime.speech_face.head if talking else Vector3.ZERO, 1.0 - exp(-delta * (14.0 if talking else 5.0)))
	if speech_head.length_squared() > 0.0001 and not runtime.farewell_exit.closing:
		_turn("首", x, speech_head.x * 0.4 * life)
		_turn("頭", x, speech_head.x * 0.6 * life)
		_turn("頭", z, speech_head.z * life)

	eye_timer -= delta
	if eye_timer <= 0.0:
		eye_timer = rng.randf_range(0.7, 3.2)
		eye_target = Vector2.ZERO if rng.randf() < (0.7 if talking else 0.45) else Vector2(rng.randf_range(-3.0, 3.0), rng.randf_range(-1.4, 1.2))
	eye = eye.lerp(eye_target, 1.0 - exp(-delta * 28.0))
	for name in ["目.L", "目.R"]:
		_turn(name, y, eye.x * life)
		_turn(name, x, eye.y * life)


func _turn(bone_name: String, model_axis: Vector3, degrees: float) -> void:
	## Small rotation about a model-space axis, expressed at the rest pose.
	if absf(degrees) < 0.001:
		return
	var key := bone_name + str(model_axis)
	if not axes.has(key):
		var found := skeleton.find_bone(bone_name)
		var parent := skeleton.get_bone_parent(found) if found >= 0 else -1
		var basis := skeleton.get_bone_global_rest(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
		axes[key] = [found, (basis.inverse() * model_axis).normalized()]
	var entry: Array = axes[key]
	if entry[0] >= 0:
		skeleton.set_bone_pose_rotation(entry[0], Quaternion(entry[1], deg_to_rad(degrees)) * skeleton.get_bone_pose_rotation(entry[0]))


func _shift_weight(sway: float, drift: float, breath: float) -> void:
	if life < 0.002:
		return
	var waist := skeleton.find_bone("腰")
	var feet: Array[Transform3D] = []
	for side in ["L", "R"]:
		feet.append(skeleton.get_bone_global_pose(skeleton.find_bone("足首D." + side)))
	var move := Vector3(0.013 * sway, -0.0035 - 0.0022 * absf(sway) + 0.0008 * breath, 0.004 * drift) * life
	skeleton.set_bone_pose_position(waist, skeleton.get_bone_pose_position(waist) + _parent_rest(waist).inverse() * move)
	_turn("腰", Vector3.BACK, -1.1 * sway * life)
	_turn("腰", Vector3.UP, 1.3 * drift * life)
	for i in 2:
		_plant_leg("L" if i == 0 else "R", feet[i])


func _parent_rest(bone: int) -> Basis:
	var parent := skeleton.get_bone_parent(bone)
	return skeleton.get_bone_global_rest(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY


func _plant_leg(side: String, foot: Transform3D) -> void:
	## Two-bone IK on the skinned leg bones, so the pelvis moves over still feet.
	var hip := skeleton.find_bone("足D." + side)
	var knee := skeleton.find_bone("ひざD." + side)
	var ankle := skeleton.find_bone("足首D." + side)
	var hip_pose := skeleton.get_bone_global_pose(hip)
	var knee_pose := skeleton.get_bone_global_pose(knee)
	var ankle_pose := skeleton.get_bone_global_pose(ankle)
	var upper := hip_pose.origin.distance_to(knee_pose.origin)
	var lower := knee_pose.origin.distance_to(ankle_pose.origin)
	var line := foot.origin - hip_pose.origin
	var reach := clampf(line.length(), 0.05, (upper + lower) * 0.99999)
	line = line.normalized()
	var bend := knee_pose.origin - hip_pose.origin
	bend = (bend - line * bend.dot(line)) + Vector3(0.0, 0.0, 0.002)
	bend = (bend - line * bend.dot(line)).normalized()
	var along := (upper * upper - lower * lower + reach * reach) / (2.0 * reach)
	var knee_at := hip_pose.origin + line * along + bend * sqrt(maxf(upper * upper - along * along, 0.0))
	_aim(hip, hip_pose, knee_pose.origin - hip_pose.origin, knee_at - hip_pose.origin)
	knee_pose = skeleton.get_bone_global_pose(knee)
	ankle_pose = skeleton.get_bone_global_pose(ankle)
	_aim(knee, knee_pose, ankle_pose.origin - knee_pose.origin, foot.origin - knee_pose.origin)
	_set_global_rotation(ankle, foot.basis)


func _aim(bone: int, pose: Transform3D, from: Vector3, to: Vector3) -> void:
	_set_global_rotation(bone, Basis(Quaternion(from.normalized(), to.normalized())) * pose.basis)


func _set_global_rotation(bone: int, basis: Basis) -> void:
	var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(bone)).basis.orthonormalized()
	skeleton.set_bone_pose_rotation(bone, (parent.inverse() * basis.orthonormalized()).get_rotation_quaternion())


func freeze() -> void:
	## Hold still for image comparisons: shows the source pose until thawed.
	active = false
	springs.active = false


# --- 2a. keep free-moving arms outside the body ----------------------------

func clip_allows_guard() -> bool:
	## Listening and thinking deliberately touch the body and were approved as is.
	if runtime.farewell_exit.closing:
		return false
	if not runtime.authored_motion_active:
		return true
	var clip: Dictionary = runtime.authored_motion_clips.get(String(runtime.authored_motion_name), {})
	return clip.has("align") or bool(clip.get("preserve_limb_readability", true))


func _guard_arms(enabled: bool, delta: float) -> void:
	for side in ["L", "R"]:
		var wanted := Vector3.ZERO
		var shoulder := skeleton.find_bone("腕." + side)
		var pivot := skeleton.get_bone_global_pose(shoulder)
		if enabled:
			var wrist := skeleton.get_bone_global_pose(skeleton.find_bone("手首." + side))
			var elbow := skeleton.get_bone_global_pose(skeleton.find_bone("ひじ." + side)).origin
			var palm := wrist.origin + (wrist.origin - elbow).normalized() * 0.075
			for link in [[elbow, wrist.origin, 0.030], [wrist.origin, palm, 0.026]]:
				for capsule in capsules:
					if capsule.group != "torso":
						continue
					var pose := skeleton.get_bone_global_pose(capsule.bone)
					var pair := Geometry3D.get_closest_points_between_segments(link[0], link[1], pose * (capsule.a as Vector3), pose * (capsule.b as Vector3))
					var away := pair[0] - pair[1]
					var gap := away.length()
					var reach: float = float(capsule.radius) + float(link[2]) + (0.045 if capsule.bone == skirt_bone else 0.012)
					if gap >= reach or gap < 1e-4:
						continue
					var arm := pair[0] - pivot.origin
					var turn := Quaternion(arm.normalized(), (arm + away / gap * (reach - gap)).normalized())
					var vector := _rotation_vector(turn)
					if vector.length() > wanted.length():
						wanted = vector
		wanted = wanted.limit_length(0.55)
		var eased: Vector3 = (guard[side] as Vector3).lerp(wanted, 1.0 - exp(-delta * 16.0))
		guard[side] = eased
		if eased.length() > 0.001:
			_set_global_rotation(shoulder, Basis(_from_vector(eased)) * pivot.basis)


# --- 2b. skirt panels make room for a raised thigh -------------------------

func _lift_skirt() -> void:
	## Turns whole skirt bones outward, by the smallest angle that clears the
	## thigh. No vertex is moved, so panels cannot stretch.
	if skirt.is_empty():
		return
	var pelvis := skeleton.get_bone_global_pose(skirt[0].parent)
	var thighs := []
	var busy := false
	for side in ["L", "R"]:
		var hip := skeleton.get_bone_global_pose(skeleton.find_bone("足D." + side)).origin
		var knee := skeleton.get_bone_global_pose(skeleton.find_bone("ひざD." + side)).origin
		thighs.append([hip, knee])
		busy = busy or (pelvis.basis.inverse() * (knee - hip)).angle_to(skirt[0]["thigh" + side]) > 0.06
	if not busy:
		return
	var angles := PackedFloat32Array()
	for panel in skirt:
		angles.append(maxf(_panel_angle(panel, pelvis, thighs) - panel.bias, 0.0))
	for pass_index in 2:
		var spread := angles.duplicate()
		for i in angles.size():
			spread[i] = maxf(angles[i], 0.62 * maxf(angles[i - 1], angles[(i + 1) % angles.size()]))
		angles = spread
	for i in skirt.size():
		if angles[i] > 0.001:
			var pose := skeleton.get_bone_global_pose(skirt[i].bone)
			_set_global_rotation(skirt[i].bone, Basis(Quaternion((pelvis.basis * (skirt[i].hinge as Vector3)).normalized(), angles[i])) * pose.basis)


func _panel_angle(panel: Dictionary, pelvis: Transform3D, thighs: Array) -> float:
	var root: Vector3 = pelvis * (panel.root as Vector3)
	var down: Vector3 = pelvis.basis * (panel.down as Vector3)
	var hinge: Vector3 = (pelvis.basis * (panel.hinge as Vector3)).normalized()
	var angle := 0.0
	for attempt in 4:
		var turn := Quaternion(hinge, angle)
		var outward: Vector3 = turn * hinge.cross(down).normalized()
		var short := 0.0
		for thigh in thighs:
			var pair := Geometry3D.get_closest_points_between_segments(root, root + turn * down, thigh[0], thigh[1])
			var side_gap: float = (pair[0] - pair[1]).dot(outward)
			var gap: float = pair[0].distance_to(pair[1]) * (1.0 if side_gap >= 0.0 else -1.0)
			if absf(side_gap) < 0.35 * absf(gap):
				continue  # beside this thigh, not over it
			short = maxf(short, (SKIRT_CLEARANCE - gap) / maxf(pair[0].distance_to(root), 0.09))
		if short <= 0.002:
			break
		angle = minf(angle + short, SKIRT_MAX_LIFT)
	return angle


func _cache_skirt() -> void:
	var standing := []
	for side in ["L", "R"]:
		standing.append([skeleton.get_bone_global_rest(skeleton.find_bone("足D." + side)).origin, skeleton.get_bone_global_rest(skeleton.find_bone("ひざD." + side)).origin])
	for n in 16:
		var bone := skeleton.find_bone("Skirt_0_%d" % n)
		var last := skeleton.find_bone("Skirt_2_%d" % n)
		if bone < 0 or last < 0:
			skirt.clear()
			return
		var parent := skeleton.get_bone_parent(bone)
		var pelvis := skeleton.get_bone_global_rest(parent)
		var root := skeleton.get_bone_global_rest(bone).origin
		var down := (skeleton.get_bone_global_rest(last).origin - root) * 1.25
		var centre := Vector3(0.0, root.y, 0.018)
		var hinge := down.cross(root - centre).normalized()
		var into := pelvis.affine_inverse()
		var panel := {"bone": bone, "parent": parent, "root": into * root, "down": into.basis * down, "hinge": into.basis * hinge, "bias": 0.0}
		for side in ["L", "R"]:
			panel["thigh" + side] = into.basis * (skeleton.get_bone_global_rest(skeleton.find_bone("ひざD." + side)).origin - skeleton.get_bone_global_rest(skeleton.find_bone("足D." + side)).origin)
		panel.bias = _panel_angle(panel, pelvis, standing)  # already accepted at rest
		skirt.append(panel)


# --- 3a. long chains: a rope pulled towards its animated shape --------------
# The engine solver hangs each link on its parent, which whips long chains.
# Pulling every joint to its own animated position is stable at any length.

func _swing_ropes(delta: float) -> void:
	if delta <= 0.0:
		return
	var world := skeleton.global_transform
	if carrier < 0:
		carrier = skeleton.find_bone("上半身2")
		carrier_pose = (world * skeleton.get_bone_global_pose(carrier)).orthonormalized()
	var now := (world * skeleton.get_bone_global_pose(carrier)).orthonormalized()
	var moved := now * carrier_pose.affine_inverse()
	var spun := moved.basis.get_rotation_quaternion()
	carrier_pose = now
	var solid := {}
	for capsule in capsules:
		var pose := world * skeleton.get_bone_global_pose(capsule.bone)
		solid.get_or_add(capsule.group, []).append([pose * (capsule.a as Vector3), pose * (capsule.b as Vector3), capsule.radius])
	# The approved thinking take carries its own hand-made hair path over the arm.
	var baked := false
	if runtime.authored_motion_active:
		baked = bool(runtime.authored_motion_clips.get(String(runtime.authored_motion_name), {}).get("authored_pigtails", false))
	baked_hair = move_toward(baked_hair, 1.0 if baked else 0.0, delta * 3.0)
	for rope in ropes:
		var spec: Dictionary = rope.spec
		var follow := 1.0 + (3.0 * baked_hair if rope.group == "pigtail" else 0.0)
		var bones: PackedInt32Array = rope.bones
		var goal := PackedVector3Array()
		for bone in bones:
			goal.append(world * skeleton.get_bone_global_pose(bone).origin)
		var at: PackedVector3Array = rope.at
		var speed: PackedVector3Array = rope.speed
		if at.is_empty():
			at = goal.duplicate()
			speed.resize(goal.size())
		var last := goal.size() - 1
		var lengths := PackedFloat32Array([0.0])
		for i in range(1, last + 1):
			lengths.append(goal[i].distance_to(goal[i - 1]))
		var share := Quaternion.IDENTITY.slerp(spun, CARRY)
		for i in range(1, last + 1):
			at[i] = at[i].lerp(moved * at[i], CARRY)
			speed[i] = share * speed[i]
		var before := at.duplicate()
		at[0] = goal[0]
		var step := delta * 0.5
		for pass_index in 2:
			for i in range(1, last + 1):
				var w := TAU * lerpf(spec.root, spec.tip, float(i) / last) * follow
				speed[i] = (speed[i] + (goal[i] - at[i]) * w * w * step) / (1.0 + 2.0 * float(spec.damping) * w * step)
				at[i] += speed[i] * step
			_keep_shape(at, goal, lengths, spec.bend)
		for group in spec.hit:
			if group == "arm" and follow > 1.0:
				continue
			_push_out(at, lengths, solid.get(group, []), spec.radius, PUSH_LIMIT * delta)
		_keep_shape(at, goal, lengths, spec.bend)
		for i in range(1, last + 1):
			at[i] = before[i] + (at[i] - before[i]).limit_length(ROPE_SPEED * delta)
			at[i] = at[i - 1] + (at[i] - at[i - 1]).normalized() * lengths[i]
			speed[i] = ((at[i] - before[i]) / delta).limit_length(ROPE_SPEED)
		rope.at = at
		rope.speed = speed
		var local := world.affine_inverse()
		for i in last:
			var pose := skeleton.get_bone_global_pose(bones[i])
			var child := skeleton.get_bone_global_pose(bones[i + 1]).origin
			_aim(bones[i], pose, child - pose.origin, local * at[i + 1] - pose.origin)


func _keep_shape(at: PackedVector3Array, goal: PackedVector3Array, lengths: PackedFloat32Array, bend: float) -> void:
	## Fixed link length, and no joint may kink further than `bend` degrees away
	## from the curve the animation (or the rest pose) gives it.
	var limit := deg_to_rad(bend)
	var carried := Quaternion.IDENTITY
	for i in range(1, at.size()):
		var shape := (goal[i] - goal[i - 1]).normalized()
		var expected := carried * shape
		var actual := (at[i] - at[i - 1]).normalized()
		var angle := expected.angle_to(actual)
		if angle > limit:
			actual = expected.slerp(actual, (limit + (angle - limit) * 0.5) / angle).normalized()
		at[i] = at[i - 1] + actual * lengths[i]
		carried = Quaternion(shape, actual) if shape.dot(actual) > -0.999 else carried


func _push_out(at: PackedVector3Array, lengths: PackedFloat32Array, solid: Array, radius: float, limit: float) -> void:
	for i in range(1, at.size()):
		var push := Vector3.ZERO
		for shape in solid:
			var a: Vector3 = shape[0]
			var b: Vector3 = shape[1]
			var reach: float = shape[2] + radius
			if at[i].distance_squared_to((a + b) * 0.5) > pow(a.distance_to(b) * 0.5 + reach + lengths[i], 2.0):
				continue
			# Closest points of this link and the limb, not just its joint.
			var pair := Geometry3D.get_closest_points_between_segments(at[i - 1], at[i], a, b)
			var away := pair[0] - pair[1]
			var gap := away.length()
			if gap < reach and gap > 1e-5:
				push += away / gap * (reach - gap)
		at[i] += push.limit_length(limit)


# --- 3. spring bones --------------------------------------------------------

func _build_springs() -> void:
	springs = SpringBoneSimulator3D.new()
	springs.name = "NaturalSprings"
	skeleton.add_child(springs)
	var by_group := {}
	for entry in BODY_CAPSULES:
		var bone := skeleton.find_bone(entry[2])
		if bone < 0:
			continue
		var capsule := SpringBoneCollisionCapsule3D.new()
		capsule.name = entry[0]
		capsule.set_meta("group", entry[1])
		springs.add_child(capsule)
		capsule.bone = bone
		var rest := skeleton.get_bone_global_rest(bone).orthonormalized()
		var from: Vector3 = entry[3]
		var to: Vector3 = entry[4]
		capsule.position_offset = rest.affine_inverse() * ((from + to) * 0.5)
		capsule.rotation_offset = (rest.basis.inverse() * Basis(Quaternion(Vector3.UP, (to - from).normalized()))).get_rotation_quaternion()
		capsule.radius = entry[5]
		capsule.height = from.distance_to(to) + 2.0 * float(entry[5])
		by_group.get_or_add(entry[1], []).append(entry[0])
	var chains := _spring_chains()
	for chain in runtime.pigtail_chains:
		_add_rope("pigtail", chain[0])
	_add_rope("tie", skeleton.find_bone("LingDai_01_01"))
	for side in ["L", "R"]:
		for n in 3:
			_add_rope("ribbon", skeleton.find_bone("PiaoDai_%s_0%d_01" % [side, n + 1]))
	_fit_capsules(chains)
	for capsule: SpringBoneCollisionCapsule3D in springs.get_children():
		var half := capsule.height * 0.5 - capsule.radius
		var shape := Transform3D(Basis(capsule.rotation_offset), capsule.position_offset)
		capsules.append({"group": capsule.get_meta("group"), "bone": capsule.bone, "radius": capsule.radius,
			"a": shape * Vector3(0.0, half, 0.0), "b": shape * Vector3(0.0, -half, 0.0)})
	springs.setting_count = chains.size()
	for i in chains.size():
		var chain: Array = chains[i]
		var group: Dictionary = SPRING_GROUPS[chain[0]]
		springs.set_root_bone(i, chain[1])
		springs.set_end_bone(i, chain[2])
		springs.set_extend_end_bone(i, true)
		springs.set_end_bone_length(i, 0.04)
		springs.set_stiffness(i, group.stiffness)
		springs.set_drag(i, group.drag)
		springs.set_radius(i, group.radius)
		springs.set_gravity(i, 0.0)  # the rest pose already hangs correctly
		var falloff := Curve.new()
		falloff.add_point(Vector2(0.0, 1.0))
		falloff.add_point(Vector2(1.0, group.tip))
		springs.set_stiffness_damping_curve(i, falloff)
		springs.set_enable_all_child_collisions(i, false)
		var paths: Array[NodePath] = []
		for hit in group.hit:
			for capsule_name in by_group.get(hit, []):
				paths.append(NodePath(capsule_name))
		springs.set_collision_count(i, paths.size())
		for k in paths.size():
			springs.set_collision_path(i, k, paths[k])


func _add_rope(group: String, root: int) -> void:
	if root < 0:
		return
	var chain := PackedInt32Array([root])
	while skeleton.get_bone_children(chain[-1]).size() == 1:
		chain.append(skeleton.get_bone_children(chain[-1])[0])
	if chain.size() > 2:
		ropes.append({"group": group, "spec": ROPE_GROUPS[group], "bones": chain, "at": PackedVector3Array(), "speed": PackedVector3Array()})


func _fit_capsules(chains: Array) -> void:
	## A capsule may never touch a strand that hangs at rest: otherwise it would
	## change the approved standing look and jitter against the return spring.
	for capsule: SpringBoneCollisionCapsule3D in springs.get_children():
		var group: String = capsule.get_meta("group")
		if group == "arm":
			continue
		var pose := skeleton.get_bone_global_pose(capsule.bone).orthonormalized() * Transform3D(Basis(capsule.rotation_offset), capsule.position_offset)
		var half := capsule.height * 0.5 - capsule.radius
		var a := pose * Vector3(0.0, half, 0.0)
		var b := pose * Vector3(0.0, -half, 0.0)
		var room := capsule.radius
		for chain in chains:
			var spec: Dictionary = SPRING_GROUPS[chain[0]]
			if not group in spec.hit:
				continue
			var bone: int = chain[2]
			while bone != chain[1]:
				var point := skeleton.get_bone_global_pose(bone).origin
				room = minf(room, point.distance_to(Geometry3D.get_closest_point_to_segment(point, a, b)) - float(spec.radius) - 0.003)
				bone = skeleton.get_bone_parent(bone)
		for rope in ropes:
			if not group in rope.spec.hit:
				continue
			for i in range(2, rope.bones.size()):
				var point := skeleton.get_bone_global_pose(rope.bones[i]).origin
				room = minf(room, point.distance_to(Geometry3D.get_closest_point_to_segment(point, a, b)) - float(rope.spec.radius) - 0.004)
		capsule.radius = maxf(room, 0.001)
		capsule.height = 2.0 * (half + capsule.radius)


func _spring_chains() -> Array:
	var chains := []
	var roots := {"trinket": ["GuaShi_01_01"], "skirt": [], "hair": ["MaHuaBian_01_01"]}
	for n in 16:
		roots.skirt.append("Skirt_0_%d" % n)
	for bone in skeleton.get_bone_count():
		var name := skeleton.get_bone_name(bone)
		if (name.begins_with("TouFa_") or name.begins_with("QianFa_")) and name.ends_with("_01") and name.count("_") >= 2:
			roots.hair.append(name)
	for group in roots:
		for name in roots[group]:
			var root := skeleton.find_bone(name)
			if root < 0:
				continue
			var end := root
			while skeleton.get_bone_children(end).size() == 1:
				end = skeleton.get_bone_children(end)[0]
			if end != root:
				chains.append([group, root, end])
	return chains
