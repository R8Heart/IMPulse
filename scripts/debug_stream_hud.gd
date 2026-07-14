extends Label

## Временный дебаг-оверлей: FPS + состояние чанкового стриминга MeadowBiome.
## Находит биом через группу "meadow_biome" — работает независимо от того,
## что Label лежит в HUD.tscn, а биом — в test_world.tscn (разные сцены,
## NodePath между ними напрямую не связать).
## ВАЖНО: узел с meadow_biome.gd должен быть добавлен в группу "meadow_biome"
## (Node → вкладка Groups в инспекторе → вписать "meadow_biome" → Add).

var _biome: Node = null

func _ready() -> void:
	# Уменьшаем шрифт оверлея — дефолтный слишком крупный для такого объёма текста.
	add_theme_font_size_override("font_size", 10)

func _process(_delta: float) -> void:
	if not _biome:
		var found: Array = get_tree().get_nodes_in_group("meadow_biome")
		if not found.is_empty():
			_biome = found[0]

	var fps: int = Engine.get_frames_per_second()
	var frame_ms: float = 1000.0 / maxf(float(fps), 1.0)

	var text: String = "FPS: %d (%.1f ms)" % [fps, frame_ms]

	if _biome and _biome.has_method("get_debug_stats"):
		var stats: Dictionary = _biome.get_debug_stats()
		text += "\nАктивные чанки: %d" % stats["active_chunks"]
		text += "\nВ очереди: %d" % stats["queue_size"]
		text += "\nСчитаются сейчас: %d / %d потоков" % [stats["in_flight"], stats["worker_count"]]
	else:
		text += "\n(биом не найден — проверь группу 'meadow_biome')"

	text += "\nЯдер CPU: %d" % OS.get_processor_count()

	var static_mem_mb: float = OS.get_static_memory_usage() / 1048576.0
	text += "\nПамять (static): %.1f МБ" % static_mem_mb

	var vram_mb: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	text += "\nВидеопамять: %.1f МБ" % vram_mb

	var draw_calls: int = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	var objects: int = Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	var primitives: int = Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	text += "\nDraw calls: %d | Объекты: %d | Примитивы: %d" % [draw_calls, objects, primitives]

	self.text = text
