@tool
extends FoldableContainer
class_name HFCollapsibleSection

## A reusable collapsible section for the HammerForge dock, backed by Godot's
## built-in FoldableContainer while preserving the HFCollapsibleSection API.

signal toggled(expanded: bool)

const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

var _content: VBoxContainer
var _expanded := true
var _section_name := ""
var _note := ""
var _fills_height := false
var _is_sub_section := false
var _applying_theme := false


func _init(section_name: String = "", start_expanded: bool = true) -> void:
	_section_name = section_name
	_expanded = start_expanded
	folded = not start_expanded
	focus_mode = Control.FOCUS_NONE
	clip_contents = true
	title_text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_update_header_text()

	_content = VBoxContainer.new()
	_content.name = "Content"
	add_child(_content)
	_apply_height_flags()


func _ready() -> void:
	folding_changed.connect(_on_folding_changed)
	_apply_height_flags()
	_apply_editor_theme_styles()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_apply_editor_theme_styles()
	elif what == NOTIFICATION_TRANSLATION_CHANGED:
		_update_header_text()


func _apply_editor_theme_styles() -> void:
	if _applying_theme:
		return
	_applying_theme = true
	var base: Control = EditorInterface.get_base_control() if Engine.is_editor_hint() else null
	var font_col := HFEditorTheme.get_editor_color(base, self, "font_color", Color(0.85, 0.85, 0.85))
	var hover_col := HFEditorTheme.get_editor_color(base, self, "font_hover_color", font_col)
	var base_col := HFEditorTheme.get_editor_color(base, self, "base_color", Color(0.22, 0.24, 0.28))
	var is_light := base_col.get_luminance() > 0.45

	var rest_col := font_col.lightened(0.10) if is_light else font_col.darkened(0.08)
	if _is_sub_section:
		rest_col = font_col.lightened(0.10) if is_light else font_col.darkened(0.08)
	var crisp_hover_col := hover_col
	if crisp_hover_col.is_equal_approx(font_col):
		crisp_hover_col = Color(0.08, 0.08, 0.08) if is_light else Color(0.98, 0.98, 0.98)

	var empty_focus := StyleBoxEmpty.new()
	add_theme_stylebox_override("focus", empty_focus)

	if _is_sub_section:
		clip_contents = false
		var empty_title := StyleBoxEmpty.new()
		empty_title.content_margin_left = 2
		empty_title.content_margin_right = 2
		empty_title.content_margin_top = 6
		empty_title.content_margin_bottom = 5
		add_theme_stylebox_override("title_collapsed_panel", empty_title)
		add_theme_stylebox_override("title_panel", empty_title.duplicate())
		add_theme_stylebox_override("title_collapsed_hover_panel", empty_title.duplicate())
		add_theme_stylebox_override("title_hover_panel", empty_title.duplicate())
		add_theme_stylebox_override("panel", HFEditorTheme.make_subband_stylebox(base, self, 2, 7, 7, 8))
	else:
		clip_contents = true
		var hdr_collapsed := HFEditorTheme.make_l2_flat_header_stylebox(base, self, true, 6)
		var hdr_expanded := HFEditorTheme.make_l2_flat_header_stylebox(base, self, false, 6)
		add_theme_stylebox_override("title_collapsed_panel", hdr_collapsed)
		add_theme_stylebox_override("title_collapsed_hover_panel", hdr_collapsed.duplicate())
		add_theme_stylebox_override("title_panel", hdr_expanded)
		add_theme_stylebox_override("title_hover_panel", hdr_expanded.duplicate())
		add_theme_stylebox_override("panel", HFEditorTheme.make_l2_flat_body_stylebox(base, self, 6))

	add_theme_color_override("font_color", rest_col)
	add_theme_color_override("collapsed_font_color", rest_col)
	add_theme_color_override("hover_font_color", crisp_hover_col)

	var v_sep := 3
	if base and base.has_theme_constant("v_separation", "EditorInspector"):
		v_sep = clampi(base.get_theme_constant("v_separation", "EditorInspector"), 2, 4)
	if _content:
		_content.add_theme_constant_override("separation", v_sep)

	var arrow_down := HFEditorTheme.find_editor_icon(base, self, ["GuiTreeArrowDown", "ArrowDown"])
	if arrow_down:
		add_theme_icon_override("expanded_arrow", arrow_down)
		add_theme_icon_override("expanded_arrow_mirrored", arrow_down)
	var arrow_right := HFEditorTheme.find_editor_icon(base, self, ["GuiTreeArrowRight", "ArrowRight"])
	if arrow_right:
		add_theme_icon_override("folded_arrow", arrow_right)
		add_theme_icon_override("folded_arrow_mirrored", arrow_right)
	if base and base.has_theme_font("bold", "EditorFonts"):
		add_theme_font_override("font", base.get_theme_font("bold", "EditorFonts"))
	_applying_theme = false


func get_section_key() -> String:
	return _section_name


func get_search_haystack() -> String:
	return (_section_name + " " + title).to_lower()


static func create(section_name: String, start_expanded: bool = true) -> HFCollapsibleSection:
	var section = HFCollapsibleSection.new(section_name, start_expanded)
	section.name = section_name.replace(" ", "").replace("&", "And")
	return section


func get_content() -> VBoxContainer:
	return _content


func set_expanded(value: bool) -> void:
	_expanded = value
	folded = not value
	_apply_height_flags()


func is_expanded() -> bool:
	return _expanded


func _on_folding_changed(is_folded: bool) -> void:
	var next_expanded := not is_folded
	if next_expanded == _expanded:
		return
	_expanded = next_expanded
	_apply_height_flags()
	toggled.emit(_expanded)


## Let the content take the height its column has left, for a section whose
## content scrolls on its own. Only while expanded, so a collapsed section does
## not push the ones under it to the bottom of the tab.
func set_sub_section(value: bool) -> void:
	if _is_sub_section == value:
		return
	_is_sub_section = value
	clip_contents = not value
	if is_node_ready():
		_apply_editor_theme_styles()


func is_sub_section() -> bool:
	return _is_sub_section


func set_fills_height(value: bool) -> void:
	_fills_height = value
	_apply_height_flags()


## A short line after the section's name, such as how many things it holds, so a
## status line does not cost a row of its own. It shows while collapsed too.
func set_note(text: String) -> void:
	_note = text
	_update_header_text()


func _apply_height_flags() -> void:
	var flags: int = Control.SIZE_FILL
	if _fills_height and _expanded:
		flags = Control.SIZE_EXPAND_FILL
	size_flags_vertical = flags
	if _content:
		_content.size_flags_vertical = flags


func _update_header_text() -> void:
	var shown_name := HFTranslationType.t(_section_name)
	title = shown_name + ("  ·  " + _note if _note != "" else "")
	tooltip_text = _note
