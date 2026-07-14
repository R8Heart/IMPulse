extends Control

## Главное меню. Логика: "Новая игра" стартует новый сид и уходит через
## SceneTransition на экран загрузки; "Продолжить" читает сохранение
## (сид + позиция) и делает то же самое — мир сам подхватит позицию
## игрока из SaveManager в своём _ready().
##
## Ввод: мышь/тач кликают по кнопкам напрямую (курсор явно сделан видимым —
## иначе он остаётся CAPTURED из InputManager, который держит его так для
## геймплея). Геймпад — через GamepadCursor (см. gamepad_menu_cursor.gd),
## двигается левым стиком, A нажимает кнопку под курсором.

const WORLD_SCENE := "res://scenes/world/test_world.tscn"

@onready var new_game_button: Button = $CenterContainer/VBoxContainer/NewGameButton
@onready var continue_button: Button = $CenterContainer/VBoxContainer/ContinueButton
@onready var gamepad_cursor: Control = $GamepadCursor


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	continue_button.disabled = not SaveManager.has_save
	new_game_button.pressed.connect(_on_new_game_pressed)
	continue_button.pressed.connect(_on_continue_pressed)

	new_game_button.grab_focus()
	
	# Безопасный вызов регистрации кнопок
	if gamepad_cursor:
		gamepad_cursor.register_buttons([new_game_button, continue_button])


func _on_new_game_pressed() -> void:
	SaveManager.start_new_game()
	SceneTransition.go_to(WORLD_SCENE, "Генерация нового мира…")


func _on_continue_pressed() -> void:
	if not SaveManager.load_game():
		return
	SceneTransition.go_to(WORLD_SCENE, "Загрузка мира…")
