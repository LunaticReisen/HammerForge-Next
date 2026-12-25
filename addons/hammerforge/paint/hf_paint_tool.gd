@tool
class_name HFPaintTool
extends Node
## Minimal backward-compatibility stub for deprecated 2D Floor Paint scenes.

@export var layer_manager: Node = null
var tool: int = 0
var connector_defs: Array = []


func capture_connector_defs() -> Array:
	return []


func restore_connector_defs(_defs: Array) -> void:
	pass


func confirmed_keys() -> Dictionary:
	return {}
