@tool
class_name HFPaintLayerManager
extends Node
## Minimal backward-compatibility stub for deprecated 2D Floor Paint scenes.

@export var base_grid: Resource = null
var layers: Array = []
var active_layer_index: int = 0
var chunk_size: int = 64


func get_active_layer() -> Node:
	return null
