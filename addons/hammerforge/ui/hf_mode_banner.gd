@tool
class_name HFModeBanner
extends PanelContainer
## Ultra-minimal centered mode switch banner floated directly above the bottom
## context toolbar. Shows borderless shadowed plain text — no pill, no dot.
## Auto-fades after ~1.5s and replaces in place without stacking.

var _last_mode_key: String = ""
var _initialized: bool = false
var _title_label: Label = null
var _fade_tween: Tween = null


func _init() -> void:
	name = "HFModeBanner"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_build_ui()
	apply_theme(null)


func _build_ui() -> void:
	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 2)
	margin.add_theme_constant_override("margin_bottom", 2)
	add_child(margin)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	margin.add_child(row)

	_title_label = Label.new()
	_title_label.name = "BannerTitle"
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label.add_theme_font_size_override("font_size", 13)
	row.add_child(_title_label)


func apply_theme(base_control: Control = null) -> void:
	if base_control and base_control.theme:
		theme = base_control.theme
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	if _title_label:
		_title_label.add_theme_font_size_override("font_size", 13)
		_title_label.add_theme_color_override("font_color", Color(0.96, 0.97, 0.99, 0.96))
		_title_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.42))
		_title_label.add_theme_constant_override("shadow_offset_x", 0)
		_title_label.add_theme_constant_override("shadow_offset_y", 1)
		_title_label.add_theme_constant_override("shadow_outline_size", 2)
		_title_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.0))
		_title_label.add_theme_constant_override("outline_size", 0)


func set_initial_mode(mode_key: String) -> void:
	_last_mode_key = mode_key
	_initialized = true
	visible = false


func flash_mode(mode_key: String, title: String, _dot_color: Color = Color.WHITE) -> void:
	if not _initialized:
		set_initial_mode(mode_key)
		return
	if mode_key == _last_mode_key:
		return
	_last_mode_key = mode_key
	if _title_label:
		_title_label.text = title
	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	modulate.a = 1.0
	visible = true
	if is_inside_tree():
		_fade_tween = create_tween()
		_fade_tween.tween_interval(1.3)
		_fade_tween.tween_property(self, "modulate:a", 0.0, 0.25)
		_fade_tween.tween_callback(func():
			if is_instance_valid(self):
				visible = false
				modulate.a = 1.0
		)


func get_banner_text() -> String:
	return _title_label.text if _title_label else ""
