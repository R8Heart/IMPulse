extends Control
## Пульсирующий круглый курсор для геймпада в меню. Двигается левым стиком
## (ui_left/right/up/down — у них уже есть аналоговая привязка к стику по
## умолчанию в Godot, отдельно настраивать Input Map не нужно), подсвечивает
## кнопку под собой через grab_focus() (бесплатно используем focus-стиль
## темы), A на Xbox-геймпаде (= ui_accept) — нажимает кнопку под курсором.
##
## Видим ТОЛЬКО когда активно устройство GAMEPAD (InputManager.active_device) —
## та же логика, что HUD использует для тач-виджетов: курсор не мигает от
## случайного шума других устройств, переключается по факту прихода событий.

@export var move_speed: float = 900.0        # px/сек при полном отклонении стика
@export var base_radius: float = 18.0
@export var pulse_amplitude: float = 4.0
@export var pulse_speed: float = 4.0

var _buttons: Array[Button] = []
var _hovered_button: Button = null
var _pulse_time: float = 0.0
var _was_gamepad_active: bool = false   # для отслеживания МОМЕНТА переключения устройства, не самого состояния


## Вызывать из владельца сцены (main_menu.gd) после того, как кнопки созданы:
## gamepad_cursor.register_buttons([new_game_button, continue_button])
func register_buttons(buttons: Array) -> void:
	_buttons.clear()
	for b in buttons:
		_buttons.append(b)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE   # курсор не должен сам ловить клики/наводку мыши
	top_level = true                              # позиция в глобальных координатах экрана, не зависит от родительских контейнеров
	position = get_viewport().get_mouse_position()   # стартуем СРАЗУ с текущей позиции мыши, а не с центра экрана — см. синхронизацию ниже
	_was_gamepad_active = InputManager.active_device == InputManager.Device.GAMEPAD


func _process(delta: float) -> void:
	# ЗАЩИТНЫЙ БАРЬЕР: если сцена, которой принадлежит этот узел, больше не
	# является активной (get_tree().current_scene) — курсор гарантированно
	# скрывается и ничего не делает, ДАЖЕ если по какой-то причине сам узел
	# не был уничтожен вместе со сценой меню.
	var current_scene: Node = get_tree().current_scene
	if current_scene == null or not current_scene.is_ancestor_of(self):
		visible = false
		return

	var is_gamepad_active: bool = InputManager.active_device == InputManager.Device.GAMEPAD

	# СИНХРОНИЗАЦИЯ ПОЗИЦИИ — момент ПЕРЕКЛЮЧЕНИЯ устройства (не каждый кадр!):
	# у мыши и у геймпадного курсора раньше были полностью независимые
	# позиции (мышь стоит там, где её физически оставили, геймпадный курсор —
	# там, где его в прошлый раз увёл стик), поэтому при переключении экран
	# "прыгал" на другую точку. Синхронизируем в обе стороны РОВНО в кадре
	# переключения, а не постоянно — постоянный синк перетягивал бы курсор
	# каждый кадр и не давал бы стику увести его в сторону от мыши.
	if is_gamepad_active and not _was_gamepad_active:
		# Мышь -> геймпад: геймпадный курсор стартует с текущей позиции
		# настоящей мыши, а не с той точки, где стик его оставил в прошлый раз.
		position = get_viewport().get_mouse_position()
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN   # прячем системный курсор — иначе на экране будет видно сразу два курсора одновременно
	elif not is_gamepad_active and _was_gamepad_active:
		# Геймпад -> мышь: телепортируем НАСТОЯЩУЮ мышь туда, где остановился
		# геймпадный курсор, и только потом возвращаем её видимость — иначе на
		# один кадр было бы видно, как системный курсор появляется в старом,
		# давно неактуальном месте.
		Input.warp_mouse(position)
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_was_gamepad_active = is_gamepad_active

	visible = is_gamepad_active
	if not visible:
		return

	var stick := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	position += stick * move_speed * delta
	position = position.clamp(Vector2.ZERO, get_viewport().get_visible_rect().size)

	_pulse_time += delta * pulse_speed
	queue_redraw()
	_update_hover()

	if _hovered_button and Input.is_action_just_pressed("ui_accept"):
		_hovered_button.emit_signal("pressed")


func _update_hover() -> void:
	var new_hover: Button = null
	for b in _buttons:
		if is_instance_valid(b) and b.get_global_rect().has_point(position):
			new_hover = b
			break

	if new_hover != _hovered_button:
		_hovered_button = new_hover
		if _hovered_button:
			_hovered_button.grab_focus()


func _draw() -> void:
	var r: float = base_radius + sin(_pulse_time) * pulse_amplitude
	draw_circle(Vector2.ZERO, r, Color(1, 1, 1, 0.85))
	draw_circle(Vector2.ZERO, r, Color(1, 1, 1, 0.3), false, 2.0)
