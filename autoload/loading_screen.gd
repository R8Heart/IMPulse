extends Control

@onready var status_label: Label = $CenterContainer/VBoxContainer/StatusLabel
@onready var progress_bar: ProgressBar = $CenterContainer/VBoxContainer/ProgressBar

var _stage: String = "load"


func _ready() -> void:
	status_label.text = SceneTransition.status_text
	progress_bar.value = 0
	SceneTransition.show_overlay("Загрузка…")
	ResourceLoader.load_threaded_request(SceneTransition.target_scene_path)
	await get_tree().process_frame


func _process(_delta: float) -> void:
	if _stage != "load":
		return

	var progress: Array = []
	var status: int = ResourceLoader.load_threaded_get_status(SceneTransition.target_scene_path, progress)

	match status:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			if progress.size() > 0:
				progress_bar.value = progress[0] * 100.0
			SceneTransition.update_overlay("Загрузка… %d%%" % int(progress_bar.value))

		ResourceLoader.THREAD_LOAD_LOADED:
			_stage = "world"
			SceneTransition.update_overlay("Генерация мира…")
			await get_tree().process_frame

			var packed: PackedScene = ResourceLoader.load_threaded_get(SceneTransition.target_scene_path)
			var world: Node = packed.instantiate()

			print("[loading_screen] target_scene_path=", SceneTransition.target_scene_path)
			print("[loading_screen] world root name=", world.name, "  class=", world.get_class(), "  script=", world.get_script())
			_print_tree_recursive(world, 0)

			var biome: Node = _find_biome_recursive(world)
			print("[loading_screen] biome_found=", biome != null, "  has_signal=", biome != null and biome.has_signal("world_ready"))
			var need_wait: bool = biome != null and biome.has_signal("world_ready")

			if need_wait:
				biome.world_ready.connect(_on_world_ready, CONNECT_ONE_SHOT)
				print("[loading_screen] connected to world_ready, is_connected=", biome.world_ready.is_connected(_on_world_ready))

			get_tree().root.add_child(world)
			get_tree().current_scene = world
			# НЕ делаем queue_free здесь — ждём сигнала

			if not need_wait:
				_finish()

		ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			_stage = "error"
			SceneTransition.update_overlay("Ошибка загрузки.")
			push_error("SceneTransition: не удалось загрузить " + SceneTransition.target_scene_path)


func _on_world_ready() -> void:
	print("CAUGHT world_ready")
	_finish()


## Ищет узел MeadowBiome ГДЕ УГОДНО в дереве только что инстанциированной (ещё
## не добавленной в SceneTree) сцены — по классу скрипта (class_name MeadowBiome),
## а не по имени узла. Жёсткая привязка к имени "MeadowBiome" ломалась, если
## узел в .tscn называется иначе (например, переименован вручную в инспекторе) —
## get_node_or_null("MeadowBiome") в этом случае тихо возвращал null, экран
## загрузки не находил сигнал world_ready и просто зависал навсегда без ошибки.
func _print_tree_recursive(node: Node, depth: int) -> void:
	var indent: String = "  ".repeat(depth)
	var script_path: String = ""
	if node.get_script():
		script_path = node.get_script().resource_path
	print("[loading_screen] ", indent, node.name, "  (", node.get_class(), ")  script=", script_path)
	for child in node.get_children():
		_print_tree_recursive(child, depth + 1)


func _find_biome_recursive(node: Node) -> Node:
	if node.has_signal("world_ready"):
		return node
	for child in node.get_children():
		var found: Node = _find_biome_recursive(child)
		if found:
			return found
	return null


func _finish() -> void:
	SceneTransition.hide_overlay()
	queue_free()
