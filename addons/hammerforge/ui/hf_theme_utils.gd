@tool
class_name HFThemeUtils
extends RefCounted
## Shared theme-aware color helpers for HammerForge custom UI.
## Resolves Godot EditorTheme semantic colors first, with dark/light fallbacks
## for headless tests where no editor theme exists.


static func _editor_theme(base: Control = null) -> Theme:
	if Engine.is_editor_hint():
		var ed_theme := EditorInterface.get_editor_theme()
		if ed_theme:
			return ed_theme
	if base and base.theme:
		return base.theme
	return null


static func _semantic_color(
	base: Control, color_name: String, theme_type: String = "Editor"
) -> Variant:
	if base and base.has_theme_color(color_name, theme_type):
		return base.get_theme_color(color_name, theme_type)
	var t := _editor_theme(base)
	if t and t.has_color(color_name, theme_type):
		return t.get_color(color_name, theme_type)
	return null


static func is_dark_theme(base: Control = null) -> bool:
	var base_color := _get_base_color(base)
	return base_color.get_luminance() < 0.5


static func panel_bg(base: Control = null) -> Color:
	var t := _editor_theme(base)
	if t:
		for pair in [["Background", "EditorStyles"], ["panel", "PanelContainer"]]:
			if t.has_stylebox(pair[0], pair[1]):
				var sb := t.get_stylebox(pair[0], pair[1])
				if sb is StyleBoxFlat:
					var bg := (sb as StyleBoxFlat).bg_color
					bg.a = 0.95
					return bg
		var base_col = _semantic_color(base, "base_color", "Editor")
		if base_col is Color:
			var col := base_col as Color
			col.a = 0.95
			return col
	if is_dark_theme(base):
		return Color(0.1, 0.12, 0.16, 0.95)
	return Color(0.92, 0.93, 0.95, 0.95)


static func panel_border(base: Control = null) -> Color:
	var disabled = _semantic_color(base, "font_disabled_color", "Editor")
	if disabled is Color:
		var col := disabled as Color
		col.a = 0.5
		return col
	if is_dark_theme(base):
		return Color(0.3, 0.4, 0.6, 0.5)
	return Color(0.6, 0.62, 0.68, 0.5)


static func muted_text(base: Control = null) -> Color:
	var disabled = _semantic_color(base, "font_disabled_color", "Editor")
	if disabled is Color:
		return disabled as Color
	var font_col = _semantic_color(base, "font_color", "Editor")
	if font_col is Color:
		var c := font_col as Color
		c.a = 0.65
		return c
	if is_dark_theme(base):
		return Color(0.7, 0.75, 0.85, 0.8)
	return Color(0.3, 0.32, 0.38, 0.8)


static func primary_text(base: Control = null) -> Color:
	var font_col = _semantic_color(base, "font_color", "Editor")
	if font_col is Color:
		return font_col as Color
	if is_dark_theme(base):
		return Color(0.9, 0.92, 0.96, 1.0)
	return Color(0.1, 0.1, 0.12, 1.0)


static func accent(base: Control = null) -> Color:
	var accent_col = _semantic_color(base, "accent_color", "Editor")
	if accent_col is Color:
		return accent_col as Color
	if is_dark_theme(base):
		return Color(0.35, 0.55, 0.9, 1.0)
	return Color(0.2, 0.4, 0.8, 1.0)


static func success_color(base: Control = null) -> Color:
	var col = _semantic_color(base, "success_color", "Editor")
	if col is Color:
		return col as Color
	if is_dark_theme(base):
		return Color(0.2, 0.85, 0.35, 1.0)
	return Color(0.1, 0.65, 0.25, 1.0)


static func warning_color(base: Control = null) -> Color:
	var col = _semantic_color(base, "warning_color", "Editor")
	if col is Color:
		return col as Color
	if is_dark_theme(base):
		return Color(0.95, 0.8, 0.2, 1.0)
	return Color(0.75, 0.6, 0.05, 1.0)


static func error_color(base: Control = null) -> Color:
	var col = _semantic_color(base, "error_color", "Editor")
	if col is Color:
		return col as Color
	if is_dark_theme(base):
		return Color(0.95, 0.3, 0.3, 1.0)
	return Color(0.8, 0.15, 0.15, 1.0)


static func toast_bg(base: Control = null) -> Color:
	return panel_bg(base)


static func toast_warning_bg(base: Control = null) -> Color:
	var bg := panel_bg(base)
	return bg.lerp(warning_color(base), 0.25)


static func toast_error_bg(base: Control = null) -> Color:
	var bg := panel_bg(base)
	return bg.lerp(error_color(base), 0.25)


static func toast_text(base: Control = null) -> Color:
	return primary_text(base)


static func make_panel_stylebox(base: Control = null) -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = panel_bg(base)
	style.set_corner_radius_all(6)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	style.border_width_bottom = 2
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_color = panel_border(base)
	return style


static func _get_base_color(base: Control = null) -> Color:
	if Engine.is_editor_hint():
		var es = EditorInterface.get_editor_settings()
		if es:
			return es.get_setting("interface/theme/base_color")
	if base and base.theme:
		var style = base.theme.get_stylebox("panel", "PanelContainer")
		if style is StyleBoxFlat:
			return style.bg_color
	return Color(0.15, 0.15, 0.17, 1.0)
