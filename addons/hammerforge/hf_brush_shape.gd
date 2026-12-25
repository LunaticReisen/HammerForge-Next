@tool
extends RefCounted
class_name HFBrushShape

enum BrushShape {
	BOX,
	CYLINDER,
	SPHERE,
	CONE,
	WEDGE,
	PYRAMID,
	PRISM_TRI,
	PRISM_PENT,
	ELLIPSOID,
	CAPSULE,
	TORUS,
	TETRAHEDRON,
	OCTAHEDRON,
	DODECAHEDRON,
	ICOSAHEDRON,
	CUSTOM  # Polygon/path tool brushes with custom face data (not axis-aligned)
}
