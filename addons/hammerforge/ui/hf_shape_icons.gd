@tool
class_name HFShapeIcons
extends RefCounted
## HammerForge-owned brush-shape icons.
##
## Editor icon names vary between Godot releases, so the shape palette uses
## these SVG resources first and treats the editor theme as a fallback only.

const ICON_PATHS := {
	"BOX": "res://addons/hammerforge/icons/shapes/shape_box.svg",
	"CYLINDER": "res://addons/hammerforge/icons/shapes/shape_cylinder.svg",
	"SPHERE": "res://addons/hammerforge/icons/shapes/shape_sphere.svg",
	"CONE": "res://addons/hammerforge/icons/shapes/shape_cone.svg",
	"WEDGE": "res://addons/hammerforge/icons/shapes/shape_wedge.svg",
	"PYRAMID": "res://addons/hammerforge/icons/shapes/shape_pyramid.svg",
	"PRISM_TRI": "res://addons/hammerforge/icons/shapes/shape_prism_tri.svg",
	"PRISM_PENT": "res://addons/hammerforge/icons/shapes/shape_prism_pent.svg",
	"ELLIPSOID": "res://addons/hammerforge/icons/shapes/shape_ellipsoid.svg",
	"CAPSULE": "res://addons/hammerforge/icons/shapes/shape_capsule.svg",
	"TORUS": "res://addons/hammerforge/icons/shapes/shape_torus.svg",
	"TETRAHEDRON": "res://addons/hammerforge/icons/shapes/shape_tetrahedron.svg",
	"OCTAHEDRON": "res://addons/hammerforge/icons/shapes/shape_octahedron.svg",
	"DODECAHEDRON": "res://addons/hammerforge/icons/shapes/shape_dodecahedron.svg",
	"ICOSAHEDRON": "res://addons/hammerforge/icons/shapes/shape_icosahedron.svg",
}

static var _icon_cache: Dictionary = {}


static func get_icon(shape_key: String) -> Texture2D:
	if _icon_cache.has(shape_key):
		return _icon_cache[shape_key] as Texture2D
	var path := str(ICON_PATHS.get(shape_key, ""))
	if path == "" or not ResourceLoader.exists(path):
		return null
	var icon := ResourceLoader.load(path) as Texture2D
	if icon:
		_icon_cache[shape_key] = icon
	return icon


## Crisp 16x16 monochrome SVG icons for floating HUD bars & Vertex/Edge/Cut actions.
## Drawn in pure white so Godot's icon_*_color overrides tint them cleanly across
## both light and dark editor themes.
const HUD_ICON_SVGS := {
	"merge": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><circle cx='3.5' cy='4' r='1.7'/><circle cx='3.5' cy='12' r='1.7'/><circle cx='12.5' cy='8' r='2' fill='#ffffff'/><path d='M5.2 4.8L10.3 7.1M5.2 11.2L10.3 8.9'/></svg>",
	"dissolve": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><rect x='2.5' y='2.5' width='11' height='11' rx='1.2'/><line x1='4.5' y1='11.5' x2='11.5' y2='4.5' stroke-dasharray='2.1 2.1' opacity='0.85'/></svg>",
	"split": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><line x1='2.5' y1='12.5' x2='13.5' y2='3.5'/><circle cx='8' cy='8' r='2.3' fill='#ffffff'/></svg>",
	"connect": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><rect x='2.5' y='2.5' width='11' height='11' rx='1' opacity='0.65'/><line x1='2.8' y1='13.2' x2='13.2' y2='2.8'/><circle cx='3.2' cy='12.8' r='1.6' fill='#ffffff'/><circle cx='12.8' cy='3.2' r='1.6' fill='#ffffff'/></svg>",
	"loop_cut": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linecap='round' stroke-linejoin='round'><rect x='2.5' y='2.5' width='11' height='11' rx='1.2' opacity='0.65'/><line x1='8' y1='2' x2='8' y2='14' stroke-width='1.9'/></svg>",
	"bevel": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><path d='M3 13V8.2L8.2 3H13'/><path d='M3 13H13V3' opacity='0.45' stroke-dasharray='2 2'/></svg>",
	"convex": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linejoin='round'><polygon points='8,2.2 13.4,6 11.4,13 4.6,13 2.6,6'/></svg>",
	"snap_grid": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round'><path d='M2 5.5h12M2 10.5h12M5.5 2v12M10.5 2v12'/></svg>",
	"align_grid": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round'><line x1='2.5' y1='2.5' x2='2.5' y2='13.5'/><rect x='5.5' y='4' width='7.5' height='3' rx='0.6'/><rect x='5.5' y='9' width='5' height='3' rx='0.6'/></svg>",
	"keep_both": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16'><rect x='1.8' y='3' width='5.2' height='10' rx='1' fill='#ffffff'/><rect x='9' y='3' width='5.2' height='10' rx='1' fill='#ffffff'/></svg>",
	"keep_front": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16'><rect x='1.8' y='3' width='5.2' height='10' rx='1' fill='#ffffff'/><rect x='9' y='3' width='5.2' height='10' rx='1' fill='none' stroke='#ffffff' stroke-width='1.3' stroke-dasharray='2 1.6' opacity='0.6'/></svg>",
	"keep_back": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16'><rect x='1.8' y='3' width='5.2' height='10' rx='1' fill='none' stroke='#ffffff' stroke-width='1.3' stroke-dasharray='2 1.6' opacity='0.6'/><rect x='9' y='3' width='5.2' height='10' rx='1' fill='#ffffff'/></svg>",
	"cut_through": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linecap='round'><rect x='2.5' y='3.5' width='11' height='9' rx='1' opacity='0.72'/><line x1='1.2' y1='12.2' x2='14.8' y2='3.8' stroke-width='1.8'/></svg>",
	"cut_surface": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linecap='round' stroke-linejoin='round'><polygon points='3,11.5 6.8,4 13,6.2 9.2,13.2' opacity='0.72'/><polyline points='4.5,9 8,7.4 10.6,10.8' stroke-width='1.7'/></svg>",
	"cross_brush": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linecap='round'><rect x='2' y='3.5' width='4.8' height='9' rx='0.8'/><rect x='9.2' y='3.5' width='4.8' height='9' rx='0.8'/><line x1='0.8' y1='8' x2='15.2' y2='8' stroke-dasharray='2 1.6'/></svg>",
	"brush_mode": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linejoin='round'><path d='M8 1.8l5.5 3.1v6.2L8 14.2 2.5 11.1V4.9L8 1.8z'/><path d='M2.5 4.9L8 8l5.5-3.1M8 8v6.2'/></svg>",
	"vertex_mode": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><path d='M3 12L8 3.5l5 8.5H3z'/><circle cx='8' cy='3.5' r='1.8' fill='#ffffff'/><circle cx='3' cy='12' r='1.5' fill='#ffffff'/><circle cx='13' cy='12' r='1.5' fill='#ffffff'/></svg>",
	"edge_mode": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round'><line x1='3' y1='13' x2='13' y2='3' stroke-width='2'/><circle cx='3' cy='13' r='1.7' fill='#ffffff'/><circle cx='13' cy='3' r='1.7' fill='#ffffff'/></svg>",
	"face_mode": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><rect x='2.5' y='2.5' width='11' height='11' rx='1' fill='#ffffff' fill-opacity='0.28'/></svg>",
	"trash": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><path d='M3 4.5h10M6 4.5V3h4v1.5M4.5 4.5l.6 8.5h5.8l.6-8.5'/></svg>",
	"close_x": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.7' stroke-linecap='round'><path d='M4 4l8 8M12 4l-8 8'/></svg>",
	"undo_pt": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><path d='M5.5 4.5L2.5 7.5l3 3'/><path d='M2.5 7.5h7a3.2 3.2 0 1 1 0 6.4'/></svg>",
	"apply_check": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'><path d='M3 8.5l3.2 3.2L13 4.8'/></svg>",
	"pencil": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linejoin='round'><path d='M11.2 2.5l2.3 2.3L5.6 12.7 2.5 13.5l.8-3.1 7.9-7.9z'/></svg>",
	"nodraw_cube": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.35' stroke-linejoin='round' stroke-linecap='round'><path d='M8 1.6L13.5 4.8V11.2L8 14.4L2.5 11.2V4.8Z' stroke-dasharray='2.4 1.7'/><path d='M2.5 4.8L8 8L13.5 4.8' stroke-dasharray='2.1 1.7' opacity='0.68'/><path d='M8 8V14.4' stroke-dasharray='2.1 1.7' opacity='0.68'/></svg>",
	"draw_on_face": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linejoin='round' stroke-linecap='round'><path d='M2.5 10.5L8 13.5l5.5-3L8 7.5z' fill='#ffffff' fill-opacity='0.24'/><path d='M8 7.5V2.5M6 4.5L8 2.5l2 2'/></svg>",
	"blend_brush": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><path d='M12.5 2.5a1.5 1.5 0 0 1 1 2.5L7.3 11.2 4.8 8.7 11 2.5a1.5 1.5 0 0 1 1.5 0z' fill='#ffffff' fill-opacity='0.22'/><path d='M4.8 8.7c-1.5.4-2.1 1.6-2.3 3.8 2.2-.2 3.4-.8 3.8-2.3'/></svg>",
	"brush_radius": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45'><circle cx='8' cy='8' r='5.5' stroke-dasharray='2.5 1.6'/><circle cx='8' cy='8' r='1.5' fill='#ffffff'/></svg>",
	"brush_strength": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linejoin='round'><path d='M8 2.2C8 2.2 3.5 7.1 3.5 10.2a4.5 4.5 0 0 0 9 0C12.5 7.1 8 2.2 8 2.2z'/><path d='M8 5.2v8.2a3.3 3.3 0 0 0 3.2-3.2C11.2 8.2 9.4 6.4 8 5.2z' fill='#ffffff' fill-opacity='0.42' stroke='none'/></svg>",
	"weight_heatmap": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linecap='round' stroke-linejoin='round'><path d='M8 2.5L2 5.8 8 9.1l6-3.3L8 2.5z' fill='#ffffff' fill-opacity='0.24'/><path d='M2 8.8L8 12.1l6-3.3'/><path d='M2 11.4L8 14.5l6-3.1'/></svg>",
	"reset_undo": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><path d='M3.5 7a5 5 0 1 1 1.4 4.2'/><path d='M3.5 3.5V7H7'/></svg>",
	"auto_merge": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><circle cx='4.5' cy='8' r='2'/><circle cx='11.5' cy='8' r='2'/><path d='M6.5 8h3M8 3v2M8 11v2'/></svg>",
	"hollow": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linejoin='round'><rect x='2.5' y='2.5' width='11' height='11' rx='1'/><rect x='5.5' y='5.5' width='5' height='5' rx='0.5'/></svg>",
	"array": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><rect x='2.5' y='2.5' width='4.4' height='4.4' rx='0.6'/><rect x='9.1' y='2.5' width='4.4' height='4.4' rx='0.6'/><rect x='2.5' y='9.1' width='4.4' height='4.4' rx='0.6'/><rect x='9.1' y='9.1' width='4.4' height='4.4' rx='0.6'/></svg>",
	"rotate_ccw": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><path d='M4.2 5.4A5 5 0 1 1 3.2 9.2'/><path d='M4.2 2.6v2.8h2.8'/></svg>",
	"rotate_cw": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><path d='M11.8 5.4A5 5 0 1 0 12.8 9.2'/><path d='M11.8 2.6v2.8H9'/></svg>",
	"more_dots": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='#ffffff'><circle cx='3.5' cy='8' r='1.25'/><circle cx='8' cy='8' r='1.25'/><circle cx='12.5' cy='8' r='1.25'/></svg>",
	"inset": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><rect x='2.5' y='2.5' width='11' height='11' rx='1'/><rect x='5.8' y='5.8' width='4.4' height='4.4' rx='0.5' fill='#ffffff' fill-opacity='0.28'/></svg>",
	"bridge": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round'><path d='M2.8 3.2v9.6M13.2 3.2v9.6M2.8 5.5h10.4M2.8 10.5h10.4'/></svg>",
	"merge_faces": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><rect x='2.5' y='3.5' width='11' height='9' rx='1'/><line x1='8' y1='3.5' x2='8' y2='12.5' stroke-dasharray='2 2' opacity='0.55'/></svg>",
	"uv_grid": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><rect x='2.5' y='2.5' width='11' height='11' rx='1'/><path d='M2.5 8h11M8 2.5v11'/></svg>",
	"io_signals": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round'><circle cx='3.5' cy='8' r='1.8'/><circle cx='12.5' cy='4.5' r='1.6'/><circle cx='12.5' cy='11.5' r='1.6'/><path d='M5.3 7.3L10.9 5.1M5.3 8.7l5.6 2.2'/></svg>",
	"props_edit": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round'><path d='M3 4.5h10M3 8h7M3 11.5h10'/></svg>",
	"highlight_eye": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linejoin='round'><path d='M2 8s2.4-4 6-4 6 4 6 4-2.4 4-6 4-6-4-6-4z'/><circle cx='8' cy='8' r='1.8' fill='#ffffff'/></svg>",
	"duplicate": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><rect x='5.5' y='5.5' width='8' height='8' rx='1'/><path d='M10.5 5.5V3.5a1 1 0 0 0-1-1h-6a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2'/></svg>",
	"prefab_box": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><path d='M8 2l5.2 3v6L8 14l-5.2-3V5L8 2z'/><path d='M8 8l5.2-3M8 8L2.8 5M8 8v6' opacity='0.7'/></svg>",
	"grid_align_sel": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linecap='round' stroke-linejoin='round'><path d='M2.5 11.5L8 8.6l5.5 2.9L8 14.3l-5.5-2.8z'/><path d='M8 2.2v4.6M5.8 4.4L8 2.2l2.2 2.2'/></svg>",
	"align_menu": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><line x1='2.8' y1='2.5' x2='2.8' y2='13.5'/><rect x='5.5' y='4' width='5' height='3' rx='0.5'/><rect x='5.5' y='9' width='8' height='3' rx='0.5'/></svg>",
	"align_x_min": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><line x1='2.5' y1='2.2' x2='2.5' y2='13.8'/><rect x='5' y='4' width='4.8' height='3' rx='0.5' fill='#ffffff' fill-opacity='0.3'/><rect x='5' y='9' width='8.2' height='3' rx='0.5' fill='#ffffff' fill-opacity='0.3'/></svg>",
	"align_x_center": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><line x1='8' y1='2' x2='8' y2='14' stroke-dasharray='2 1.5'/><rect x='4.8' y='4' width='6.4' height='3' rx='0.5' fill='#ffffff' fill-opacity='0.3'/><rect x='2.8' y='9' width='10.4' height='3' rx='0.5' fill='#ffffff' fill-opacity='0.3'/></svg>",
	"align_x_max": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><line x1='13.5' y1='2.2' x2='13.5' y2='13.8'/><rect x='6.2' y='4' width='4.8' height='3' rx='0.5' fill='#ffffff' fill-opacity='0.3'/><rect x='2.8' y='9' width='8.2' height='3' rx='0.5' fill='#ffffff' fill-opacity='0.3'/></svg>",
	"dist_x": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><line x1='2.5' y1='2.5' x2='2.5' y2='13.5'/><line x1='13.5' y1='2.5' x2='13.5' y2='13.5'/><rect x='6.2' y='4.2' width='3.6' height='7.6' rx='0.5' fill='#ffffff' fill-opacity='0.35'/></svg>",
	"align_y_min": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><line x1='2.2' y1='13.5' x2='13.8' y2='13.5'/><rect x='4' y='6.2' width='3' height='4.8' rx='0.5' fill='#ffffff' fill-opacity='0.3'/><rect x='9' y='2.8' width='3' height='8.2' rx='0.5' fill='#ffffff' fill-opacity='0.3'/></svg>",
	"align_y_center": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><line x1='2' y1='8' x2='14' y2='8' stroke-dasharray='2 1.5'/><rect x='4' y='4.8' width='3' height='6.4' rx='0.5' fill='#ffffff' fill-opacity='0.3'/><rect x='9' y='2.8' width='3' height='10.4' rx='0.5' fill='#ffffff' fill-opacity='0.3'/></svg>",
	"align_y_max": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'><line x1='2.2' y1='2.5' x2='13.8' y2='2.5'/><rect x='4' y='5' width='3' height='4.8' rx='0.5' fill='#ffffff' fill-opacity='0.3'/><rect x='9' y='5' width='3' height='8.2' rx='0.5' fill='#ffffff' fill-opacity='0.3'/></svg>",
	"dist_y": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><line x1='2.5' y1='2.5' x2='13.5' y2='2.5'/><line x1='2.5' y1='13.5' x2='13.5' y2='13.5'/><rect x='4.2' y='6.2' width='7.6' height='3.6' rx='0.5' fill='#ffffff' fill-opacity='0.35'/></svg>",
	"align_z_min": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><line x1='2.2' y1='12.8' x2='11.2' y2='14.2'/><polygon points='4.5,10 8.5,6.8 13,7.5 9,10.7' fill='#ffffff' fill-opacity='0.35'/><path d='M12.5 2.5L9 5.5' stroke-dasharray='1.8 1.5'/></svg>",
	"align_z_center": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><line x1='2.5' y1='11.8' x2='13.5' y2='4.2' stroke-dasharray='2 1.6'/><polygon points='5,10 9,10 11,6 7,6' fill='#ffffff' fill-opacity='0.35'/></svg>",
	"align_z_max": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><line x1='4.8' y1='1.8' x2='13.8' y2='3.2'/><polygon points='3,8.5 7,5.3 11.5,6 7.5,9.2' fill='#ffffff' fill-opacity='0.35'/><path d='M3.5 13.5L7 10.5' stroke-dasharray='1.8 1.5'/></svg>",
	"dist_z": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><path d='M2.5 13.5L13.5 2.5' stroke-dasharray='2 1.6' opacity='0.7'/><circle cx='3.8' cy='12.2' r='1.7' fill='#ffffff'/><circle cx='8' cy='8' r='1.7' fill='#ffffff'/><circle cx='12.2' cy='3.8' r='1.7' fill='#ffffff'/></svg>",
	"uv_fit": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linecap='round' stroke-linejoin='round'><path d='M2.5 6V2.5H6M10 2.5h3.5V6M13.5 10v3.5H10M6 13.5H2.5V10'/></svg>",
	"uv_center": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linecap='round'><rect x='2.5' y='2.5' width='11' height='11' rx='1' opacity='0.6'/><circle cx='8' cy='8' r='2' fill='#ffffff'/></svg>",
	"tex_gizmo": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><path d='M8 2v12M2 8h12M6 4l2-2 2 2M6 12l2 2 2-2M4 6L2 8l2 2M12 6l2 2-2 2'/></svg>",
	"eyedropper": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><path d='M12.5 3.5a1.5 1.5 0 0 1 0 2.1l-1.4 1.4-2.1-2.1 1.4-1.4a1.5 1.5 0 0 1 2.1 0zM9 4.9L3.5 10.4 3 13l2.6-.5L11.1 7'/></svg>",
	"paste_look": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4' stroke-linejoin='round'><rect x='3.5' y='4' width='9' height='9.5' rx='1'/><path d='M6 4V2.8h4V4'/></svg>",
	"uv_world": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.4'><circle cx='8' cy='8' r='5.5'/><ellipse cx='8' cy='8' rx='2.4' ry='5.5'/><line x1='2.5' y1='8' x2='13.5' y2='8'/></svg>",
	"nodraw_eye": "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16' fill='none' stroke='#ffffff' stroke-width='1.45' stroke-linecap='round' stroke-linejoin='round'><path d='M2 8s2.4-4 6-4 6 4 6 4-2.4 4-6 4-6-4-6-4z' opacity='0.6'/><line x1='2.5' y1='13.5' x2='13.5' y2='2.5'/></svg>",
}

static var _hud_icon_cache: Dictionary = {}


static func get_hud_icon(icon_key: String) -> Texture2D:
	if _hud_icon_cache.has(icon_key):
		return _hud_icon_cache[icon_key] as Texture2D
	var svg_src := str(HUD_ICON_SVGS.get(icon_key, ""))
	if svg_src == "":
		return null
	var img := Image.new()
	if img.load_svg_from_string(svg_src, 1.0) != OK:
		return null
	var tex := ImageTexture.create_from_image(img)
	_hud_icon_cache[icon_key] = tex
	return tex
