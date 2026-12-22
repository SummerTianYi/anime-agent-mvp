extends RefCounted
## Turns a requested smile (the 笑い weight) into a whole face.
##
## The official 笑い shape only bends the lids: held at 70-90 % it leaves a green
## slit, and added to a blink or wink it overshoots and crumples the lid. So the
## eyes rest in one of two poses, fully closed or slightly narrowed, the mouth
## smiles with them, and lid shapes are never summed past closed.

const LIDS := ["まばたき", "まばたき左", "まばたき右", "ウィンク", "ウィンク右"]
const SHAPES := ["笑い", "にやり", "下瞼上げ"]
const BEAM_FROM := 0.6      # requests this strong close the eyes
const OPEN_AGAIN := 0.9     # seconds of open-eyed smile before a beam ends
const BEAM := {"笑い": 1.0, "にやり": 0.75}
const SOFT := {"笑い": 0.28, "にやり": 0.7, "下瞼上げ": 0.3}
const RATE := 10.0          # softer than the 18.0 of the other shapes


## Returns the shapes to show instead of the raw targets.
static func resolve(targets: Dictionary, timers: Dictionary, speaking: bool) -> Dictionary:
	var wish := float(targets.get("笑い", 0.0))
	if wish <= 0.0:
		return {}
	var out := {}
	var left := float(timers.get("笑い", 0.0))
	var beaming := wish >= BEAM_FROM and (left <= 0.0 or left > OPEN_AGAIN)
	if beaming:
		out = BEAM.duplicate()
		for lid in LIDS:
			out[lid] = 0.0
	else:
		if wish >= BEAM_FROM:
			out = SOFT.duplicate()
		else:
			out = {"笑い": wish, "にやり": wish * 0.9}
		var closed := 0.0
		for lid in LIDS:
			closed = maxf(closed, float(targets.get(lid, 0.0)))
		out["笑い"] *= 1.0 - closed
	if speaking:
		out["にやり"] *= 0.6  # leave room for the jaw
	out["にやり"] = maxf(out["にやり"], float(targets.get("にやり", 0.0)))
	return out
