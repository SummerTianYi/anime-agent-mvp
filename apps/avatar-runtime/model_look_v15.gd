extends RefCounted
## Look 1.5: two-tone cel shading, ink line and real self-shadowing on the
## official textures. Geometry, skeleton and textures are untouched. Unlike
## 1.2-1.4 it also owns the stage light, so leave() puts every light back.

const TOON := preload("res://toon_v15.gdshader")
const LINE := preload("res://outline_v15.gdshader")
const FACE_DETAIL := preload("res://face_detail_v14.gdshader")

const SKIN := {"shade": Vector3(0.91, 0.79, 0.785), "lit": Vector3(0.99, 0.97, 0.955), "edge": 0.0, "soft": 0.26, "form": 0.9, "cast": 0.7, "volume": 0.4, "under": 0.04, "turn": 0.3, "turn_tint": Vector3(0.86, 0.68, 0.68)}
const FACE := {"shade": Vector3(0.94, 0.84, 0.84), "lit": Vector3(0.995, 0.98, 0.97), "edge": -0.3, "soft": 0.32, "form": 0.75, "cast": 0.45, "graze": 1.0, "neutral_mix": 1.0, "volume": 0.05, "under": 0.0, "turn": 0.25, "turn_tint": Vector3(0.90, 0.75, 0.75)}
const HAIR := {"shade": Vector3(0.73, 0.73, 0.85), "lit": Vector3(0.98, 0.985, 1.01), "saturation": 1.10, "edge": 0.10, "soft": 0.20, "cast": 0.55, "graze": 0.55, "rim": 0.08, "gloss": 0.09, "volume": 0.4, "under": 0.09, "turn": 0.2}
const CLOTH := {"shade": Vector3(0.72, 0.75, 0.86), "lit": Vector3(0.945, 0.95, 0.965), "saturation": 1.06, "edge": 0.06, "soft": 0.20, "cast": 0.65, "graze": 0.5, "rim": 0.04, "volume": 0.5, "under": 0.11, "turn": 0.35, "turn_tint": Vector3(0.68, 0.71, 0.85)}
const DARK := {"shade": Vector3(0.75, 0.75, 0.88), "lit": Vector3(1.07, 1.07, 1.11), "saturation": 1.05, "edge": 0.05, "soft": 0.30, "rim": 0.11, "volume": 0.45, "under": 0.06, "turn": 0.2}
const SKIN_INK := Vector3(0.55, 0.30, 0.30)
const HAIR_INK := Vector3(0.30, 0.30, 0.46)
const CLOTH_INK := Vector3(0.28, 0.30, 0.45)
const SURFACES := {
	"face": [FACE, SKIN_INK], "body": [SKIN, SKIN_INK], "hand": [SKIN, SKIN_INK], "leg": [SKIN, SKIN_INK],
	"stockings": [DARK, CLOTH_INK],
	"fronthair": [HAIR, HAIR_INK], "backhair": [HAIR, HAIR_INK], "tail": [HAIR, HAIR_INK],
	"hairband": [CLOTH, CLOTH_INK], "tie": [CLOTH, CLOTH_INK], "trinket": [CLOTH, CLOTH_INK],
	"clothes1": [CLOTH, CLOTH_INK], "clothes2": [CLOTH, CLOTH_INK], "skirt": [CLOTH, CLOTH_INK], "underwear": [CLOTH, CLOTH_INK],
}
## Depth-only offset in metres along the view ray: an under-layer keeps its place
## on screen but loses against the garment above it, so it cannot poke through.
const UNDER_LAYER := {"hand": 0.004, "body": 0.004, "leg": 0.030, "underwear": 0.028, "stockings": 0.026}
const LINE_WIDTH := 1.3
const SHADOW_ATLAS := 8192

var target: MeshInstance3D
var key: DirectionalLight3D
var fill: DirectionalLight3D
var materials := {}
var previous_overrides := {}
var previous_light := {}
var active := false


func enter(mesh_instance: MeshInstance3D, key_light: DirectionalLight3D, fill_light: DirectionalLight3D) -> void:
	if active:
		return
	target = mesh_instance
	key = key_light
	fill = fill_light
	if materials.is_empty():
		_build()
	for surface in materials:
		previous_overrides[surface] = target.get_surface_override_material(surface)
		target.set_surface_override_material(surface, materials[surface])
	previous_light = {"fill": fill.visible, "transform": key.transform}
	for property in _stage():
		previous_light[property] = key.get(property)
		key.set(property, _stage()[property])
	fill.visible = false
	RenderingServer.directional_shadow_atlas_set_size(SHADOW_ATLAS, false)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_ULTRA)
	active = true


func leave() -> void:
	if not active:
		return
	for surface in previous_overrides:
		target.set_surface_override_material(surface, previous_overrides[surface])
	for property in _stage():
		key.set(property, previous_light[property])
	key.transform = previous_light.transform  # exact; Euler angles round
	fill.visible = previous_light.fill
	var base := "rendering/lights_and_shadows/directional_shadow/"
	RenderingServer.directional_shadow_atlas_set_size(
		int(ProjectSettings.get_setting_with_override(base + "size")), bool(ProjectSettings.get_setting_with_override(base + "16_bits")))
	RenderingServer.directional_soft_shadow_filter_set_quality(
		int(ProjectSettings.get_setting_with_override(base + "soft_shadow_filter_quality")))
	active = false


func _stage() -> Dictionary:
	# The shader is calibrated for one white key light with shadows enabled.
	return {
		"light_color": Color.WHITE, "light_energy": 1.0, "rotation_degrees": Vector3(-36.0, -30.0, 0.0),
		"shadow_enabled": true, "directional_shadow_mode": DirectionalLight3D.SHADOW_ORTHOGONAL,
		"directional_shadow_max_distance": 4.0, "shadow_bias": 0.02, "shadow_normal_bias": 0.6, "shadow_blur": 1.6,
	}


func _build() -> void:
	var mesh := target.mesh
	var atlases := {}
	for surface in mesh.get_surface_count():
		var name: String = mesh.surface_get_name(surface)
		var source := mesh.surface_get_material(surface) as BaseMaterial3D
		if not SURFACES.has(name) or source == null or source.emission_texture == null:
			continue
		var imported := source.emission_texture
		if not atlases.has(imported):
			atlases[imported] = _full_quality(imported)
		var atlas: Texture2D = atlases[imported]
		var push := float(UNDER_LAYER.get(name, 0.0))
		var material := ShaderMaterial.new()
		material.resource_name = name + "_1.5"
		material.shader = TOON
		material.set_shader_parameter("tex", atlas)
		material.set_shader_parameter("push", push)
		var profile: Dictionary = SURFACES[name][0]
		for parameter in profile:
			material.set_shader_parameter(parameter, profile[parameter])
		var line := ShaderMaterial.new()
		line.shader = LINE
		line.set_shader_parameter("tex", atlas)
		line.set_shader_parameter("tint", SURFACES[name][1])
		line.set_shader_parameter("width_px", LINE_WIDTH)
		# Pushed back on the face so that lids and lips do not get a second line.
		line.set_shader_parameter("push", 0.030 if name == "face" else maxf(push, 0.001))
		material.next_pass = line
		if name == "face":
			var detail := ShaderMaterial.new()
			detail.shader = FACE_DETAIL
			detail.set_shader_parameter("face_atlas", imported)
			line.next_pass = detail
		materials[surface] = material


static func _full_quality(imported: Texture2D) -> Texture2D:
	## A DXT1 import shows as blotches on flat cel colours, so read the original
	## PNG instead. A BC7 import (scripts/apply-lean-imports.ps1) is close to the
	## PNG at a quarter of its memory and is used as it is.
	if imported is CompressedTexture2D and imported.load_path.contains(".bptc."):
		return imported
	var path := imported.resource_path
	if not FileAccess.file_exists(path) or path.get_extension().to_lower() != "png":
		return imported
	var image := Image.new()
	if image.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
		return imported
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
