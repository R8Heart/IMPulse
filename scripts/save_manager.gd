extends Node

## Единая точка сохранения/загрузки. Пока хранит МИНИМУМ: сид карты и
## последнюю позицию игрока. Полноценные diff-сохранения (что изменено
## в мире — разрушенные объекты и т.п.) добавим, когда появится сама
## механика, которая это меняет; пока сохранять нечего, кроме этого.

const SAVE_PATH := "user://savegame.json"

var world_seed: int = 0
var has_save: bool = false

var _pending_player_position: Vector3 = Vector3.ZERO
var _has_pending_position: bool = false


func _ready() -> void:
	has_save = FileAccess.file_exists(SAVE_PATH)


## Вызывается из главного меню при нажатии "Новая игра".
func start_new_game() -> void:
	world_seed = randi()
	_has_pending_position = false


## Вызывается миром периодически (и при выходе) — фиксирует прогресс.
func save_game(player_position: Vector3) -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if not file:
		push_error("SaveManager: не удалось открыть файл сохранения для записи")
		return

	var data := {
		"world_seed": world_seed,
		"player_position": {"x": player_position.x, "y": player_position.y, "z": player_position.z},
	}
	file.store_string(JSON.stringify(data))
	file.close()
	has_save = true


## Вызывается из главного меню при нажатии "Продолжить". Возвращает true,
## если сохранение успешно прочитано (после этого world_seed уже выставлен,
## а позицию мир заберёт через consume_pending_player_position()).
func load_game() -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return false

	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if not file:
		return false
	var text: String = file.get_as_text()
	file.close()

	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return false

	world_seed = parsed.get("world_seed", 0)

	var pos: Dictionary = parsed.get("player_position", {})
	if pos.has("x"):
		_pending_player_position = Vector3(pos["x"], pos["y"], pos["z"])
		_has_pending_position = true

	return true


func has_pending_player_position() -> bool:
	return _has_pending_position


## Мир вызывает это ОДИН РАЗ в _ready(), чтобы поставить игрока туда,
## где он был при сохранении. Флаг гасится сразу — повторный заход в ту же
## сессию (например, смерть/рестарт уровня без выхода в меню) не должен
## снова телепортировать игрока на старую точку.
func consume_pending_player_position() -> Vector3:
	_has_pending_position = false
	return _pending_player_position
