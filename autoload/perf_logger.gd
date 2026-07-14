extends Node

## Логирует метрики производительности в CSV раз в секунду.
## Файл лежит в user://perf_logs/ — после сессии его можно найти и прислать.

const LOG_DIR := "user://perf_logs/"
const SAMPLE_INTERVAL := 1.0

var _file: FileAccess = null
var _timer: float = 0.0
var _biome: Node = null


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(LOG_DIR)

	var timestamp: String = Time.get_datetime_string_from_system().replace(":", "-")
	var path: String = LOG_DIR + "session_%s.csv" % timestamp

	_file = FileAccess.open(path, FileAccess.WRITE)
	if not _file:
		push_error("PerfLogger: не удалось открыть файл лога: " + path)
		return

	_write_header_info()
	_file.store_line("time_s,fps,frame_ms,active_chunks,queue,in_flight,static_mem_mb,vram_mb,draw_calls,objects,primitives")


func _write_header_info() -> void:
	_file.store_line("# device_os=%s" % OS.get_name())
	_file.store_line("# device_model=%s" % OS.get_model_name())
	_file.store_line("# cpu=%s cores=%d" % [OS.get_processor_name(), OS.get_processor_count()])
	_file.store_line("# renderer=%s" % RenderingServer.get_video_adapter_name())


func _process(delta: float) -> void:
	if not _file:
		return

	_timer += delta
	if _timer < SAMPLE_INTERVAL:
		return
	_timer = 0.0

	if not _biome:
		var found: Array = get_tree().get_nodes_in_group("meadow_biome")
		if not found.is_empty():
			_biome = found[0]

	var fps: int = Engine.get_frames_per_second()
	var frame_ms: float = 1000.0 / maxf(float(fps), 1.0)

	var active_chunks: int = -1
	var queue_size: int = -1
	var in_flight: int = -1
	if _biome and _biome.has_method("get_debug_stats"):
		var stats: Dictionary = _biome.get_debug_stats()
		active_chunks = stats["active_chunks"]
		queue_size = stats["queue_size"]
		in_flight = stats["in_flight"]

	var static_mem_mb: float = OS.get_static_memory_usage() / 1048576.0
	var vram_mb: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	var draw_calls: int = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	var objects: int = Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	var primitives: int = Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)

	var row: String = "%.1f,%d,%.2f,%d,%d,%d,%.1f,%.1f,%d,%d,%d" % [
		Time.get_ticks_msec() / 1000.0, fps, frame_ms,
		active_chunks, queue_size, in_flight,
		static_mem_mb, vram_mb, draw_calls, objects, primitives
	]
	_file.store_line(row)
	_file.flush()


func _exit_tree() -> void:
	if _file:
		_file.close()
