@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFBuildLeftRailType = preload("res://addons/hammerforge/ui/hf_build_left_rail.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# T1: Version & Knife icon
	var rel := HFVersionType.release(true)
	_check(HFVersionType.display(true) == "%s-p36" % rel, "T1.1 HFVersion.display() is %s-p36" % rel)
	_check(HFBuildLeftRailType.get_knife_icon() != null, "T1.2 HFBuildLeftRail.get_knife_icon() returns Texture2D")

	# T2: Disambiguated Cut Keep translations + Search placeholder + Back navigation intact
	HFTranslationType.apply_language("zh_CN")
	_check(HFTranslationType.t("Both Sides") == "双方", "T2.1 Both Sides -> 双方")
	_check(HFTranslationType.t("Front Side") == "正面", "T2.2 Front Side -> 正面")
	_check(HFTranslationType.t("Back Side") == "背面", "T2.3 Back Side -> 背面")
	_check(HFTranslationType.t("Back") == "返回", "T2.4 Navigation Back stays 返回")
	_check(HFTranslationType.t("Search textures...") == "搜索纹理…", "T2.5 Search textures... translated")
	_check(HFTranslationType.t("Thumbnail size") == "缩略图大小", "T2.6 Thumbnail size translated")

	# T3: HFMaterialBrowser inline-material (resource_path == "") cache isolation
	var lr := LevelRootType.new()
	get_root().add_child(lr)
	if lr.material_manager == null:
		lr._ready()
	var img_chk := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img_chk.fill(Color(0.95, 0.2, 0.2, 1.0))
	var m_tex := StandardMaterial3D.new()
	m_tex.resource_name = "red_tex"
	m_tex.albedo_texture = ImageTexture.create_from_image(img_chk)

	var m_orange := StandardMaterial3D.new()
	m_orange.resource_name = "orange_solid"
	m_orange.albedo_color = Color(1.0, 0.5, 0.1, 1.0)

	var m_blue := StandardMaterial3D.new()
	m_blue.resource_name = "glass_blue"
	m_blue.albedo_color = Color(0.2, 0.6, 1.0, 0.55)
	m_blue.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	var shd := Shader.new()
	shd.code = "shader_type spatial; uniform vec4 tint : source_color = vec4(0.2, 0.9, 0.5, 1.0); void fragment() { ALBEDO = tint.rgb; }"
	var m_shd := ShaderMaterial.new()
	m_shd.resource_name = "emerald_shader"
	m_shd.shader = shd
	m_shd.set_shader_parameter("tint", Color(0.2, 0.9, 0.5, 1.0))

	lr.material_manager.add_material(m_tex)
	lr.material_manager.add_material(m_orange)
	lr.material_manager.add_material(m_blue)
	lr.material_manager.add_material(m_shd)

	var mb := HFMaterialBrowserType.new()
	get_root().add_child(mb)
	mb.set_material_manager(lr.material_manager)
	await process_frame

	var t0: Texture2D = mb._get_thumbnail(m_tex, "")
	var t1: Texture2D = mb._get_thumbnail(m_orange, "")
	var t2: Texture2D = mb._get_thumbnail(m_blue, "")
	var t3: Texture2D = mb._get_thumbnail(m_shd, "")
	_check(
		t0 != null and t1 != null and t2 != null and t3 != null
		and t0 != t1 and t1 != t2 and t2 != t3 and t0 != t3,
		"T3.1 Inline materials with empty resource_path produce 4 distinct thumbnails"
	)

	var c1: Color = t1.get_image().get_pixel(32, 32)
	var c2: Color = t2.get_image().get_pixel(32, 32)
	var c3: Color = t3.get_image().get_pixel(32, 32)
	_check(c1.r > 0.85 and c1.g > 0.35 and c1.b < 0.25, "T3.2 orange_solid swatch center is orange (got %s)" % str(c1))
	_check(c2.b > c2.r + 0.2, "T3.3 glass_blue swatch center is bluish (got %s)" % str(c2))
	_check(c3.g > c3.r + 0.2, "T3.4 emerald_shader swatch center is greenish (got %s)" % str(c3))

	# Verify actual cell TextureRects match distinct textures too
	var cell_texs: Array[Texture2D] = []
	for cell in mb._grid.get_children():
		var found := cell.find_children("*", "TextureRect", true, false)
		if not found.is_empty():
			cell_texs.append((found[0] as TextureRect).texture)
	_check(
		cell_texs.size() >= 4
		and cell_texs[0] != cell_texs[1]
		and cell_texs[1] != cell_texs[2]
		and cell_texs[2] != cell_texs[3],
		"T3.5 Rendered grid cells display 4 distinct textures"
	)
	_check(mb._search_line.placeholder_text == "搜索纹理…", "T3.6 Search placeholder is translated in browser")
	mb.queue_free()

	if _fails.is_empty():
		print("ALL PATCH 36 PROBES PASSED")
		quit(0)
	else:
		print("PATCH 36 PROBES FAILED: ", _fails)
		quit(1)
