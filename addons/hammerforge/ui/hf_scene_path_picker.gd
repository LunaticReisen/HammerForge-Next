@tool
class_name HFScenePathPicker
extends HBoxContainer
## Compact one-row PackedScene selector styled like Godot's native inspector
## Script picker — displays only the scene filename without rendering a 3D preview.

signal resource_changed(resource: Resource)

const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFThemeUtils = preload("res://addons/hammerforge/ui/hf_theme_utils.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

var _edited_resource: Resource = null
var edited_resource: Resource:
	get:
		return _edited_resource
	set(value):
		_edited_resource = value as PackedScene
		_refresh_display()

var _pick_btn: Button = null
var _browse_btn: Button = null
var _clear_btn: Button = null
var _dialog: Window = null


func _init() -> void:
	name = "HFScenePathPicker"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 2)

	_pick_btn = Button.new()
	_pick_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pick_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_pick_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_pick_btn.clip_text = true
	_pick_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_pick_btn.focus_mode = Control.FOCUS_NONE
	_pick_btn.custom_minimum_size = Vector2(0, 24)
	_pick_btn.add_theme_constant_override("icon_max_width", 16)
	_pick_btn.add_theme_constant_override("h_separation", 6)
	_pick_btn.set_drag_forwarding(Callable(), _can_drop_scene, _drop_scene)
	_pick_btn.pressed.connect(_open_file_dialog)
	add_child(_pick_btn)

	_browse_btn = Button.new()
	_browse_btn.theme_type_variation = "FlatButton"
	_browse_btn.focus_mode = Control.FOCUS_NONE
	_browse_btn.custom_minimum_size = Vector2(24, 24)
	_browse_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_browse_btn.add_theme_constant_override("icon_max_width", 14)
	_browse_btn.tooltip_text = HFTranslationType.t("Select scene file...")
	_browse_btn.pressed.connect(_open_file_dialog)
	add_child(_browse_btn)

	_clear_btn = Button.new()
	_clear_btn.theme_type_variation = "FlatButton"
	_clear_btn.focus_mode = Control.FOCUS_NONE
	_clear_btn.custom_minimum_size = Vector2(24, 24)
	_clear_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_clear_btn.add_theme_constant_override("icon_max_width", 14)
	_clear_btn.tooltip_text = HFTranslationType.t("Clear")
	_clear_btn.pressed.connect(_on_clear_pressed)
	add_child(_clear_btn)


func _ready() -> void:
	_refresh_theme()
	_refresh_display()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_refresh_theme()
		_refresh_display()


func _get_base_control() -> Control:
	return EditorInterface.get_base_control() if Engine.is_editor_hint() else null


func _refresh_theme() -> void:
	var base := _get_base_control()
	var scene_icon := HFEditorTheme.find_editor_icon(base, self, ["PackedScene", "Node"])
	if _pick_btn:
		_pick_btn.icon = scene_icon
	if _browse_btn:
		var folder_icon := HFEditorTheme.find_editor_icon(base, self, ["Load", "Folder"])
		_browse_btn.icon = folder_icon
		_browse_btn.text = "" if folder_icon else "…"
	if _clear_btn:
		var clear_icon := HFEditorTheme.find_editor_icon(base, self, ["Clear", "Close", "Remove"])
		_clear_btn.icon = clear_icon
		_clear_btn.text = "" if clear_icon else "×"


func _refresh_display() -> void:
	if _pick_btn == null:
		return
	var base := _get_base_control()
	var has_scene := _edited_resource != null
	if has_scene:
		var path := _edited_resource.resource_path
		var label_text := path.get_file() if path != "" else _edited_resource.resource_name
		if label_text == "":
			label_text = "PackedScene"
		_pick_btn.text = label_text
		_pick_btn.tooltip_text = path if path != "" else label_text
		_pick_btn.remove_theme_color_override("font_color")
	else:
		_pick_btn.text = HFTranslationType.t("<Built-in Default>")
		var muted := (
			HFThemeUtils.muted_text(base)
			if base != null
			else HFEditorTheme.get_editor_color(null, self, "font_disabled_color", Color(0.55, 0.58, 0.62))
		)
		_pick_btn.add_theme_color_override("font_color", muted)
	if _clear_btn:
		_clear_btn.visible = has_scene


func _on_clear_pressed() -> void:
	if _edited_resource == null:
		return
	_edited_resource = null
	_refresh_display()
	resource_changed.emit(null)


func _can_drop_scene(_at_pos: Vector2, data: Variant) -> bool:
	return _extract_scene_path(data) != "" or _extract_packed_scene(data) != null


func _drop_scene(_at_pos: Vector2, data: Variant) -> void:
	var scene := _extract_packed_scene(data)
	if scene == null:
		var path := _extract_scene_path(data)
		if path != "":
			scene = ResourceLoader.load(path) as PackedScene
	if scene == null:
		return
	_edited_resource = scene
	_refresh_display()
	resource_changed.emit(scene)


func _extract_packed_scene(data: Variant) -> PackedScene:
	if not (data is Dictionary):
		return null
	var d := data as Dictionary
	if str(d.get("type", "")) == "resource" and d.get("resource") is PackedScene:
		return d.get("resource") as PackedScene
	return null


func _extract_scene_path(data: Variant) -> String:
	if not (data is Dictionary):
		return ""
	var d := data as Dictionary
	var files = d.get("files", PackedStringArray())
	if files is PackedStringArray or files is Array:
		for f in files:
			var p := str(f)
			var ext := p.get_extension().to_lower()
			if ext == "tscn" or ext == "scn":
				return p
	return ""


func _open_file_dialog() -> void:
	if _dialog and is_instance_valid(_dialog):
		_dialog.queue_free()
		_dialog = null
	var dlg: Node = null
	if Engine.is_editor_hint() and ClassDB.class_exists("EditorFileDialog"):
		dlg = ClassDB.instantiate("EditorFileDialog")
		dlg.set("file_mode", 0)  # FILE_MODE_OPEN_FILE
		dlg.set("access", 0)  # ACCESS_RESOURCES
	else:
		var fd := FileDialog.new()
		fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		fd.access = FileDialog.ACCESS_RESOURCES
		dlg = fd
	dlg.set("title", HFTranslationType.t("Select Playtest Player Scene"))
	dlg.call("add_filter", "*.tscn, *.scn", HFTranslationType.t("PackedScene"))
	dlg.connect("file_selected", _on_file_selected)
	add_child(dlg)
	_dialog = dlg as Window
	if _dialog:
		_dialog.popup_centered_ratio(0.5)


func _on_file_selected(path: String) -> void:
	var res := ResourceLoader.load(path) as PackedScene
	if res == null:
		return
	_edited_resource = res
	_refresh_display()
	resource_changed.emit(res)
