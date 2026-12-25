@tool
class_name HFPaintLayer
extends Node
## Minimal backward-compatibility stub for deprecated 2D Floor Paint scenes.

@export var grid: Resource = null
var layer_id: String = ""
var display_name: String = ""
var height_scale: float = 10.0
var chunk_size: int = 64


func get_chunk_ids() -> Array:
	return []


func get_height_noise() -> Dictionary:
	return {}
