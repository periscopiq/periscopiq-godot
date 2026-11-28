@tool
extends EditorPlugin

func _enter_tree() -> void:
	add_custom_type(
		"PeriscopIQClient",
		"Node",
		preload("res://addons/periscopiq/periscopiq_node.gd"),
		null
	)

func _exit_tree() -> void:
	remove_custom_type("PeriscopIQClient")
