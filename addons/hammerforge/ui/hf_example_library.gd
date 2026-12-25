@tool
extends VBoxContainer
## Example level library browser for the Manage tab.
##
## Lists built-in demo levels with descriptions, difficulty badges,
## and "Study This" annotations. Provides Load button to instantiate
## brushes/entities into the current LevelRoot.

const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFThemeUtils = preload("res://addons/hammerforge/ui/hf_theme_utils.gd")

signal load_requested(example_id: String)

const EXAMPLES_PATH := "res://addons/hammerforge/data/example_levels.json"

var _examples: Array = []
var _cards_container: VBoxContainer
var _search_field: LineEdit
var _annotation_panel: PanelContainer
var _annotation_list: VBoxContainer
var _applying_theme := false


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	_build_ui()
	_load_examples()
	_apply_theme_colors()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_apply_theme_colors()


func _theme_base() -> Control:
	return EditorInterface.get_base_control() if Engine.is_editor_hint() else null


func _difficulty_color(difficulty: String) -> Color:
	var base := _theme_base()
	match difficulty:
		"Beginner":
			return HFThemeUtils.success_color(base)
		"Intermediate":
			return HFThemeUtils.warning_color(base)
		"Advanced":
			return HFThemeUtils.error_color(base)
		_:
			return HFThemeUtils.primary_text(base)


func _make_tile_card_stylebox() -> StyleBoxFlat:
	var base := _theme_base()
	var pal := HFEditorTheme.get_palette(base, self)
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["tile"]
	sb.border_color = pal["tile_border"]
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


func _apply_theme_colors() -> void:
	if _applying_theme:
		return
	_applying_theme = true
	var base := _theme_base()
	var primary := HFThemeUtils.primary_text(base)
	var muted := HFThemeUtils.muted_text(base)
	var accent := HFThemeUtils.accent(base)
	if _annotation_panel and is_instance_valid(_annotation_panel):
		_annotation_panel.add_theme_stylebox_override(
			"panel", HFEditorTheme.make_l2_inner_card_stylebox(base, self, 8, 6, 4)
		)
	if _cards_container and is_instance_valid(_cards_container):
		var card_sb := _make_tile_card_stylebox()
		for card in _cards_container.get_children():
			if card is PanelContainer:
				card.add_theme_stylebox_override("panel", card_sb)
			_recolor_tagged(card, primary, muted, accent)
	if _annotation_list and is_instance_valid(_annotation_list):
		_recolor_tagged(_annotation_list, primary, muted, accent)
	_applying_theme = false


func _recolor_tagged(node: Node, primary: Color, muted: Color, accent: Color) -> void:
	if node is Label and node.has_meta("hf_role"):
		var role := str(node.get_meta("hf_role"))
		match role:
			"primary":
				(node as Label).add_theme_color_override("font_color", primary)
			"muted":
				(node as Label).add_theme_color_override("font_color", muted)
			"accent":
				(node as Label).add_theme_color_override("font_color", accent)
			"difficulty":
				(node as Label).add_theme_color_override(
					"font_color", _difficulty_color(str(node.get_meta("hf_difficulty", "")))
				)
	for child in node.get_children():
		_recolor_tagged(child, primary, muted, accent)


func _build_ui() -> void:
	# Search
	_search_field = LineEdit.new()
	_search_field.placeholder_text = "Search examples..."
	_search_field.clear_button_enabled = true
	_search_field.text_changed.connect(_on_search_changed)
	add_child(_search_field)

	# Cards container
	_cards_container = VBoxContainer.new()
	_cards_container.add_theme_constant_override("separation", 4)
	add_child(_cards_container)

	# Annotation panel (shown when "Study This" is clicked)
	_annotation_panel = PanelContainer.new()
	_annotation_panel.visible = false
	_annotation_panel.add_theme_stylebox_override(
		"panel", HFEditorTheme.make_l2_inner_card_stylebox(_theme_base(), self, 8, 6, 4)
	)
	add_child(_annotation_panel)

	_annotation_list = VBoxContainer.new()
	_annotation_list.add_theme_constant_override("separation", 4)
	_annotation_panel.add_child(_annotation_list)


func _load_examples() -> void:
	_examples.clear()
	if not FileAccess.file_exists(EXAMPLES_PATH):
		push_warning("HFExampleLibrary: examples file not found at %s" % EXAMPLES_PATH)
		return
	var file = FileAccess.open(EXAMPLES_PATH, FileAccess.READ)
	if not file:
		return
	var text = file.get_as_text()
	var parsed = JSON.parse_string(text)
	if parsed is Dictionary and parsed.has("examples"):
		_examples = parsed["examples"]
	_rebuild_cards()


func _rebuild_cards() -> void:
	# remove_child() before queue_free(): a freed child is still in the
	# container until the end of the frame, so the new cards would be appended
	# below the old ones and the search below - which indexes _examples by
	# child order - would filter the dying ones and never reach the live ones.
	for child in _cards_container.get_children():
		_cards_container.remove_child(child)
		child.queue_free()

	for example in _examples:
		var card := _create_card(example)
		_cards_container.add_child(card)


func _create_card(example: Dictionary) -> PanelContainer:
	var card = PanelContainer.new()
	card.name = "card_" + example.get("id", "unknown")
	# The search reads the id off the card rather than counting children, so a
	# card that is on its way out cannot be mistaken for the example at its
	# index.
	card.set_meta("example_id", example.get("id", ""))
	card.add_theme_stylebox_override("panel", _make_tile_card_stylebox())

	var base := _theme_base()
	var primary := HFThemeUtils.primary_text(base)
	var muted := HFThemeUtils.muted_text(base)

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 3)
	card.add_child(vbox)

	# Title row
	var title_row = HBoxContainer.new()
	vbox.add_child(title_row)

	var title = Label.new()
	title.text = example.get("title", "Untitled")
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", primary)
	title.set_meta("hf_role", "primary")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)

	# Difficulty badge
	var difficulty: String = example.get("difficulty", "Beginner")
	var badge = Label.new()
	badge.text = " " + str(difficulty) + " "
	badge.add_theme_font_size_override("font_size", 10)
	badge.add_theme_color_override("font_color", _difficulty_color(difficulty))
	badge.set_meta("hf_role", "difficulty")
	badge.set_meta("hf_difficulty", difficulty)
	title_row.add_child(badge)

	# Description
	var desc = Label.new()
	desc.text = example.get("description", "")
	desc.add_theme_font_size_override("font_size", 10)
	desc.add_theme_color_override("font_color", muted)
	desc.set_meta("hf_role", "muted")
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD
	vbox.add_child(desc)

	# Tags
	var tags: Array = example.get("tags", [])
	if not tags.is_empty():
		var tag_label = Label.new()
		var tag_parts: PackedStringArray = []
		for tag in tags:
			tag_parts.append(str(tag))
		tag_label.text = "Tags: " + ", ".join(tag_parts)
		tag_label.add_theme_font_size_override("font_size", 9)
		tag_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tag_label.add_theme_color_override("font_color", muted)
		tag_label.set_meta("hf_role", "muted")
		vbox.add_child(tag_label)

	# Buttons
	var btn_row = HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 6)
	vbox.add_child(btn_row)

	var load_btn = Button.new()
	load_btn.text = "Load"
	load_btn.tooltip_text = "Clear the current level and load this example"
	load_btn.pressed.connect(_on_load_pressed.bind(example.get("id", "")))
	btn_row.add_child(load_btn)

	var study_btn = Button.new()
	study_btn.text = "Study This"
	study_btn.tooltip_text = "Show annotations explaining the design"
	study_btn.pressed.connect(_on_study_pressed.bind(example))
	btn_row.add_child(study_btn)

	# Info: brush and entity counts
	var brushes: Array = example.get("brushes", [])
	var entities: Array = example.get("entities", [])
	var info = Label.new()
	var brush_count := HFTranslationType.tn("{count} brush", "{count} brushes", brushes.size())
	var entity_count := HFTranslationType.tn("{count} entity", "{count} entities", entities.size())
	info.text = (
		HFTranslationType
		. t("{brushes}, {entities}")
		. format(
			{
				"brushes": brush_count.format({"count": brushes.size()}),
				"entities": entity_count.format({"count": entities.size()}),
			}
		)
	)
	info.add_theme_font_size_override("font_size", 9)
	info.add_theme_color_override("font_color", muted)
	info.set_meta("hf_role", "muted")
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	btn_row.add_child(info)

	return card


func _on_load_pressed(example_id: String) -> void:
	load_requested.emit(example_id)


func _on_study_pressed(example: Dictionary) -> void:
	_show_annotations(example)


func _show_annotations(example: Dictionary) -> void:
	for child in _annotation_list.get_children():
		child.queue_free()

	var annotations: Array = example.get("annotations", [])
	if annotations.is_empty():
		_annotation_panel.visible = false
		return

	var base := _theme_base()
	var accent := HFThemeUtils.accent(base)
	var primary := HFThemeUtils.primary_text(base)

	# Header
	var header = Label.new()
	header.text = HFTranslationType.t("Study: {title}").format({"title": example.get("title", "")})
	header.add_theme_font_size_override("font_size", 12)
	header.add_theme_color_override("font_color", accent)
	header.set_meta("hf_role", "accent")
	_annotation_list.add_child(header)

	for i in range(annotations.size()):
		var ann: Dictionary = annotations[i]
		var row = HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)

		var num = Label.new()
		num.text = str(i + 1) + "."
		num.add_theme_font_size_override("font_size", 11)
		num.add_theme_color_override("font_color", accent)
		num.set_meta("hf_role", "accent")
		num.custom_minimum_size = Vector2(18, 0)
		row.add_child(num)

		var text = Label.new()
		text.text = ann.get("text", "")
		text.add_theme_font_size_override("font_size", 11)
		text.add_theme_color_override("font_color", primary)
		text.set_meta("hf_role", "primary")
		text.autowrap_mode = TextServer.AUTOWRAP_WORD
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text)

		_annotation_list.add_child(row)

	# Close button
	var close_btn = Button.new()
	close_btn.text = "Close"
	close_btn.pressed.connect(func(): _annotation_panel.visible = false)
	_annotation_list.add_child(close_btn)

	_annotation_panel.visible = true


func _on_search_changed(text: String) -> void:
	var query := text.strip_edges().to_lower()
	for i in range(_cards_container.get_child_count()):
		var card: Control = _cards_container.get_child(i)
		var example: Dictionary = get_example_data(str(card.get_meta("example_id", "")))
		if query.is_empty():
			card.visible = true
		elif example.is_empty():
			card.visible = false
		else:
			var title_match: bool = example.get("title", "").to_lower().contains(query)
			var desc_match: bool = example.get("description", "").to_lower().contains(query)
			var tag_match := false
			for tag in example.get("tags", []):
				if str(tag).to_lower().contains(query):
					tag_match = true
					break
			var diff_match: bool = example.get("difficulty", "").to_lower().contains(query)
			card.visible = title_match or desc_match or tag_match or diff_match


## Get example data by ID for loading.
func get_example_data(example_id: String) -> Dictionary:
	for example in _examples:
		if example.get("id", "") == example_id:
			return example
	return {}


## Get total count of available examples.
func get_example_count() -> int:
	return _examples.size()
