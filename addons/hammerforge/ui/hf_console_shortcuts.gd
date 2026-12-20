@tool
class_name HFConsoleShortcuts
extends VBoxContainer
## Searchable shortcut reference tab for the bottom Console panel.

const HFKeymapType = preload("../hf_keymap.gd")
const HFEditorTheme = preload("hf_editor_theme.gd")
const HFTranslationType = preload("../hf_translation.gd")

var _search: LineEdit = null
var _cat_filter: OptionButton = null
var _tree: Tree = null
var _base_control: Control = null
var _keymap: HFKeymapType = null
var _all_rows: Array[Dictionary] = []


func _init() -> void:
	add_theme_constant_override("separation", 6)
	_build()


func _build() -> void:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	add_child(header)

	_search = LineEdit.new()
	_search.placeholder_text = HFTranslationType.t("Filter shortcuts...")
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t: String): _rebuild_tree())
	header.add_child(_search)

	_cat_filter = OptionButton.new()
	_cat_filter.custom_minimum_size.x = 140
	_cat_filter.add_item(HFTranslationType.t("All"), 0)
	_cat_filter.item_selected.connect(func(_idx: int): _rebuild_tree())
	header.add_child(_cat_filter)

	_tree = Tree.new()
	_tree.columns = 2
	_tree.column_titles_visible = true
	_tree.set_column_title(0, HFTranslationType.t("Action"))
	_tree.set_column_title(1, HFTranslationType.t("Shortcut"))
	_tree.set_column_expand(0, true)
	_tree.set_column_expand(1, false)
	_tree.set_column_custom_minimum_width(1, 180)
	_tree.hide_root = true
	_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_tree)

	reload_keymap()


func set_theme_source(base_control: Control) -> void:
	_base_control = base_control
	if _tree and is_instance_valid(_tree):
		_tree.add_theme_stylebox_override("panel", HFEditorTheme.make_l2_inner_card_stylebox(_base_control, self, 4, 4, 4))
	if _search and is_instance_valid(_search) and Engine.is_editor_hint():
		_search.right_icon = HFEditorTheme.find_editor_icon(_base_control, self, ["Search"])


func reload_keymap(keymap: HFKeymapType = null) -> void:
	_keymap = keymap if keymap != null else HFKeymapType.load_or_default("")
	_all_rows.clear()
	var cats: Array[String] = []
	var seen_cats: Dictionary = {}

	for action in _keymap.get_actions():
		var act := str(action)
		var cat := HFKeymapType.get_category(act)
		var label := HFKeymapType.get_action_label(act)
		var keys_text := _keymap.format_chords("{%s}" % act)
		if keys_text == "{%s}" % act:
			keys_text = "-"
		if cat != "" and not seen_cats.has(cat):
			seen_cats[cat] = true
			cats.append(cat)
		_all_rows.append({
			"category": cat,
			"action": act,
			"label": label,
			"keys": keys_text,
		})

	for fixed_id in HFKeymapType.FIXED_KEYS:
		var spec: Dictionary = HFKeymapType.FIXED_KEYS[fixed_id]
		var chords: Array = spec.get("chords", [])
		var parts := PackedStringArray()
		for ch in chords:
			parts.append(HFKeymapType.chord_text(ch))
		var cat := "Modes & Navigation"
		if not seen_cats.has(cat):
			seen_cats[cat] = true
			cats.append(cat)
		_all_rows.append({
			"category": cat,
			"action": str(fixed_id),
			"label": str(spec.get("label", fixed_id)),
			"keys": " / ".join(parts),
		})

	if _cat_filter:
		var prev_cat := ""
		if _cat_filter.selected > 0:
			prev_cat = str(_cat_filter.get_item_metadata(_cat_filter.selected))
		_cat_filter.clear()
		_cat_filter.add_item(HFTranslationType.t("All"), 0)
		_cat_filter.set_item_metadata(0, "")
		for i in cats.size():
			var c := cats[i]
			_cat_filter.add_item(HFTranslationType.t(c), i + 1)
			_cat_filter.set_item_metadata(i + 1, c)
			if c == prev_cat:
				_cat_filter.select(i + 1)

	_rebuild_tree()


func _rebuild_tree() -> void:
	if _tree == null:
		return
	_tree.clear()
	var root_item := _tree.create_item()
	var query := _search.text.strip_edges().to_lower() if _search else ""
	var selected_cat := ""
	if _cat_filter and _cat_filter.selected > 0:
		selected_cat = str(_cat_filter.get_item_metadata(_cat_filter.selected))

	for row in _all_rows:
		var cat := str(row["category"])
		if selected_cat != "" and cat != selected_cat:
			continue
		var label_en := str(row["label"])
		var label_tr := HFTranslationType.t(label_en)
		var keys := str(row["keys"])
		if query != "":
			var hay := ("%s %s %s %s" % [label_en, label_tr, keys, cat]).to_lower()
			if not hay.contains(query):
				continue
		var item := _tree.create_item(root_item)
		item.set_text(0, "%s  (%s)" % [label_tr, HFTranslationType.t(cat)] if selected_cat == "" and cat != "" else label_tr)
		item.set_text(1, keys)
		item.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
		item.set_selectable(0, false)
		item.set_selectable(1, false)
