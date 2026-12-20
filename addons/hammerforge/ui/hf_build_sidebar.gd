@tool
class_name HFBuildSidebar
extends PanelContainer
## Left-side 3D viewport Build sidebar hosting HammerForge's brush creation
## and selection tools (`CONTAINER_SPATIAL_EDITOR_SIDE_LEFT`).

const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorTheme = preload("hf_editor_theme.gd")

const EXPANDED_WIDTH := 248.0
const COLLAPSED_WIDTH := 28.0

var _vbox: VBoxContainer = null
var _header: HBoxContainer = null
var _title_label: Label = null
var _toggle_btn: Button = null
var _content_host: VBoxContainer = null
var _content: Control = null
var _collapsed: bool = false
var _base_control: Control = null


func _init() -> void:
	name = "HFBuildSidebar"
	custom_minimum_size = Vector2(EXPANDED_WIDTH, 0.0)
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 4)
	margin.add_theme_constant_override("margin_right", 4)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(margin)

	_vbox = VBoxContainer.new()
	_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_vbox.add_theme_constant_override("separation", 4)
	margin.add_child(_vbox)

	_header = HBoxContainer.new()
	_header.add_theme_constant_override("separation", 4)
	_vbox.add_child(_header)

	_title_label = Label.new()
	_title_label.text = HFTranslationType.t("Build")
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header.add_child(_title_label)

	_toggle_btn = Button.new()
	_toggle_btn.flat = true
	_toggle_btn.focus_mode = Control.FOCUS_NONE
	_toggle_btn.pressed.connect(_on_toggle_pressed)
	_header.add_child(_toggle_btn)

	_content_host = VBoxContainer.new()
	_content_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_vbox.add_child(_content_host)

	_sync_collapsed_ui()


func attach_content(content: Control) -> void:
	if content == null or not is_instance_valid(content):
		return
	if content.get_parent() and content.get_parent() != _content_host:
		content.get_parent().remove_child(content)
	if content.get_parent() != _content_host:
		_content_host.add_child(content)
	content.visible = true
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content = content
	_sync_collapsed_ui()


func set_collapsed(collapsed: bool) -> void:
	if _collapsed == collapsed:
		return
	_collapsed = collapsed
	_sync_collapsed_ui()


func is_collapsed() -> bool:
	return _collapsed


func refresh_theme_colors(base_control: Control = null) -> void:
	if base_control:
		_base_control = base_control
	var sb := HFEditorTheme.resolve_stylebox(_base_control, "PanelForeground", "EditorStyles")
	if sb == null:
		sb = HFEditorTheme.resolve_stylebox(_base_control, "panel", "PanelContainer")
	if sb:
		add_theme_stylebox_override("panel", sb)
	_update_toggle_visual()


func _on_toggle_pressed() -> void:
	set_collapsed(not _collapsed)


func _sync_collapsed_ui() -> void:
	if _title_label:
		_title_label.visible = not _collapsed
	if _content_host:
		_content_host.visible = not _collapsed
	custom_minimum_size.x = COLLAPSED_WIDTH if _collapsed else EXPANDED_WIDTH
	_update_toggle_visual()


func _update_toggle_visual() -> void:
	if _toggle_btn == null:
		return
	var icon_names := ["Forward", "ArrowRight"] if _collapsed else ["Back", "ArrowLeft"]
	var fallback := "▶" if _collapsed else "◀"
	var icon := HFEditorTheme.find_editor_icon(_base_control, self, icon_names)
	_toggle_btn.icon = icon
	_toggle_btn.text = "" if icon else fallback
	_toggle_btn.tooltip_text = HFTranslationType.t(
		"Expand Build Panel" if _collapsed else "Collapse Build Panel"
	)
