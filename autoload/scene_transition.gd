extends Node

const LOADING_SCENE_PATH := "res://scenes/ui/LoadingScreen.tscn"

var target_scene_path: String = ""
var status_text: String = "Загрузка…"

var _overlay: CanvasLayer = null
var _label: Label = null


func go_to(scene_path: String, label_text: String = "Загрузка…") -> void:
	target_scene_path = scene_path
	status_text = label_text
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	get_tree().change_scene_to_file(LOADING_SCENE_PATH)


func show_overlay(text: String) -> void:
	if _overlay:
		return
	_overlay = CanvasLayer.new()
	_overlay.layer = 100
	add_child(_overlay)

	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 1)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(bg)

	_label = Label.new()
	_label.text = text
	_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_overlay.add_child(_label)


func update_overlay(text: String) -> void:
	if _label:
		_label.text = text


func hide_overlay() -> void:
	if _overlay:
		_overlay.queue_free()
		_overlay = null
		_label = null
