extends Node

## Единая точка правды по вводу. Помимо абстрактных геттеров (движение,
## взгляд, форма, действия) отслеживает АКТИВНОЕ УСТРОЙСТВО ВВОДА — это нужно,
## чтобы HUD показывал сенсорные виджеты СТРОГО когда играют пальцем, и прятал
## их полностью (без намёка) при игре с клавомыши или геймпада, даже на
## телефоне с подключённой периферией. Устройство переключается по факту
## прихода события этого типа — никакой отдельной настройки не требуется.

enum Device { KEYBOARD_MOUSE, GAMEPAD, TOUCH }
enum Form { SPHERE, DISC }

@export var mouse_sensitivity: float = 6.0

@export_group("Тач — джойстик (левая половина экрана)")
@export var touch_joystick_radius: float = 160.0   # px — радиус полного отклонения (даёт вход 1.0)

@export_group("Тач — свободный взгляд (остаток правой половины)")
@export var touch_look_sensitivity: float = 0.006   # рад/px — чувствительность вращения камеры пальцем

@export_group("Тач — двойной тап в зоне взгляда = прыжок")
@export var tap_max_duration: float = 0.25   # сек — дольше этого палец на месте уже не тап, а начало взгляда/удержания
@export var tap_max_move: float = 30.0       # px — если палец увёл дальше этого расстояния, это не тап, а свайп взгляда
@export var double_tap_max_interval: float = 0.35   # сек — максимальный промежуток между двумя тапами, чтобы засчитать двойной

@export_group("Тач — колонка элементов у правого края")
@export var control_column_width: float = 100.0     # ширина зарезервированной полосы у края экрана
@export var control_column_right_margin: float = 40.0   # отступ всей колонки от самого края экрана — удобнее держать пальцем, не соскальзывает за границу
@export var slider_track_top_margin: float = 70.0   # отступ трека слайдера от верха экрана
@export var slider_track_height: float = 260.0      # полная высота трека (верхняя половина — диск, нижняя — тоже сфера)
@export var slider_knob_radius: float = 36.0
@export var slider_return_speed: float = 12.0       # 1/сек — скорость плавного возврата кнопки к центру (лерп)
@export var slider_dead_zone_fraction: float = 0.14 # доля половины трека вокруг центра, которая всё ещё считается "сфера"
@export var magnetism_button_gap: float = 30.0      # отступ между низом слайдера и кнопкой магнетизма/импульса
@export var magnetism_button_radius: float = 46.0

@export_group("Устройство ввода — пороги переключения")
@export var gamepad_axis_deadzone: float = 0.25   # игнорировать мелкий дрейф стика — иначе устройство "мигает" в GAMEPAD от шума
@export var mouse_motion_min_delta: float = 0.4   # px — минимальное движение мыши, которое считается реальным вводом (не дрожание тачпада-эмулятора)

var active_device: int = Device.KEYBOARD_MOUSE

var _mouse_delta: Vector2 = Vector2.ZERO

# --- Джойстик ---
var _joystick_touch_index: int = -1
var _joystick_start: Vector2 = Vector2.ZERO
var _joystick_current: Vector2 = Vector2.ZERO

# --- Свободный взгляд ---
var _look_touch_index: int = -1
var _look_delta: Vector2 = Vector2.ZERO
var _look_touch_start_time: float = 0.0
var _look_touch_start_pos: Vector2 = Vector2.ZERO

# --- Двойной тап -> прыжок ---
var _last_tap_time: float = -1000.0
var _touch_jump_flag: bool = false

# --- Слайдер-трансформация (сфера <-> диск), центрирован ---
var _slider_touch_index: int = -1
var _slider_knob_y: float = 0.0   # текущее Y кнопки в экранных координатах

# --- Кнопка магнетизма ---
var _magnetism_touch_index: int = -1
var _touch_impulse_release_flag: bool = false   # взводится в момент отпускания тач-кнопки


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_slider_knob_y = _slider_center_y()


func _process(delta: float) -> void:
	# Пока слайдер не держат — плавно возвращаем кнопку к ЦЕНТРУ (сфера).
	# Раньше кнопка возвращалась наверх (это было верно для бинарного шар<->диск),
	# центр и нижняя половина трека — сфера, верхняя половина — диск.
	if _slider_touch_index == -1:
		var center: float = _slider_center_y()
		_slider_knob_y = lerpf(_slider_knob_y, center, clampf(slider_return_speed * delta, 0.0, 1.0))


func _input(event: InputEvent) -> void:
	_update_active_device(event)

	if event is InputEventMouseMotion:
		_mouse_delta += event.relative
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	if event is InputEventScreenTouch:
		_handle_touch(event)
	elif event is InputEventScreenDrag:
		_handle_drag(event)


## Определяет активное устройство ПО ФАКТУ прихода события этого типа — без
## ручной настройки. Мышь/клавиатура и геймпад дают эффект немедленно (первое
## же нажатие/шевеление). Порог на движение мыши/стика отсекает ложные
## срабатывания от шума эмуляции ("Emulate Mouse From Touch" на Android,
## дрожание стика в нейтральном положении).
func _update_active_device(event: InputEvent) -> void:
	if event is InputEventKey or event is InputEventMouseButton:
		active_device = Device.KEYBOARD_MOUSE
	elif event is InputEventMouseMotion:
		if event.relative.length() > mouse_motion_min_delta:
			active_device = Device.KEYBOARD_MOUSE
	elif event is InputEventJoypadButton:
		active_device = Device.GAMEPAD
	elif event is InputEventJoypadMotion:
		if absf(event.axis_value) > gamepad_axis_deadzone:
			active_device = Device.GAMEPAD
	elif event is InputEventScreenTouch or event is InputEventScreenDrag:
		active_device = Device.TOUCH


## true, только если СЕЙЧАС активно именно сенсорное управление — HUD должен
## опираться строго на это, а не на "есть ли тачскрин у устройства".
func is_touch_active() -> bool:
	return active_device == Device.TOUCH


## Зона касания определяется ОДНОКРАТНО, в момент прикосновения — дальнейшая
## протяжка пальца никогда не меняет зону/роль этого касания, даже если палец
## уедет в другую часть экрана. Это даёт предсказуемое поведение (как в
## большинстве мобильных игр) и не даёт джойстику/слайдеру "срываться".
func _handle_touch(event: InputEventScreenTouch) -> void:
	var screen: Vector2 = get_viewport().get_visible_rect().size

	if event.pressed:
		var pos: Vector2 = event.position
		var column_x: float = screen.x - control_column_width - control_column_right_margin

		if pos.x < screen.x * 0.5:
			if _joystick_touch_index == -1:
				_joystick_touch_index = event.index
				_joystick_start = pos
				_joystick_current = pos
		elif pos.x >= column_x:
			var slider_rect := _get_slider_rect(screen)
			var magnet_rect := _get_magnetism_rect(screen)
			if slider_rect.has_point(pos) and _slider_touch_index == -1:
				_slider_touch_index = event.index
				_slider_knob_y = clampf(pos.y, slider_track_top_margin, slider_track_top_margin + slider_track_height)
			elif magnet_rect.has_point(pos) and _magnetism_touch_index == -1:
				_magnetism_touch_index = event.index
			# иначе — палец попал в "мёртвую" зону колонки (между слайдером и
			# кнопкой, либо ниже кнопки) — намеренно ничего не делаем.
		else:
			if _look_touch_index == -1:
				_look_touch_index = event.index
				_look_touch_start_time = Time.get_ticks_msec() / 1000.0
				_look_touch_start_pos = pos
	else:
		if event.index == _joystick_touch_index:
			_joystick_touch_index = -1
			_joystick_start = Vector2.ZERO
			_joystick_current = Vector2.ZERO
		elif event.index == _slider_touch_index:
			_slider_touch_index = -1   # возврат кнопки к центру анимируется в _process
		elif event.index == _magnetism_touch_index:
			_magnetism_touch_index = -1
			_touch_impulse_release_flag = true
		elif event.index == _look_touch_index:
			_look_touch_index = -1
			_check_double_tap(event.position)


## Тап засчитывается, только если палец в зоне взгляда не успел ни надолго
## задержаться (tap_max_duration), ни уехать далеко (tap_max_move) — иначе
## это было обычное вращение камеры пальцем, а не тап. Два таких тапа подряд
## в пределах double_tap_max_interval — прыжок.
func _check_double_tap(release_pos: Vector2) -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	var duration: float = now - _look_touch_start_time
	var moved: float = (release_pos - _look_touch_start_pos).length()

	if duration > tap_max_duration or moved > tap_max_move:
		return   # это было вращение камеры, а не тап — не считаем вообще

	if now - _last_tap_time <= double_tap_max_interval:
		_touch_jump_flag = true
		_last_tap_time = -1000.0   # сброс, чтобы третий быстрый тап не досчитался как ещё один двойной
	else:
		_last_tap_time = now


func _handle_drag(event: InputEventScreenDrag) -> void:
	if event.index == _joystick_touch_index:
		_joystick_current = event.position
	elif event.index == _slider_touch_index:
		_slider_knob_y = clampf(event.position.y, slider_track_top_margin, slider_track_top_margin + slider_track_height)
	elif event.index == _look_touch_index:
		_look_delta += event.relative


func _slider_center_y() -> float:
	return slider_track_top_margin + slider_track_height * 0.5


func _get_slider_rect(screen: Vector2) -> Rect2:
	return Rect2(
		screen.x - control_column_width - control_column_right_margin, slider_track_top_margin,
		control_column_width, slider_track_height
	)


func _get_magnetism_rect(screen: Vector2) -> Rect2:
	var top: float = slider_track_top_margin + slider_track_height + magnetism_button_gap
	return Rect2(
		screen.x - control_column_width - control_column_right_margin, top,
		control_column_width, magnetism_button_radius * 2.0
	)


func get_movement_vector() -> Vector2:
	if _joystick_touch_index != -1:
		var offset: Vector2 = (_joystick_current - _joystick_start).limit_length(touch_joystick_radius)
		return offset / touch_joystick_radius

	var input_vector := Vector2.ZERO
	input_vector.x = Input.get_axis("move_left", "move_right")
	input_vector.y = Input.get_axis("move_forward", "move_back")
	return input_vector


## true, пока джойстик держат пальцем — камера в этом случае должна активно
## доворачиваться за направлением движения (см. camera_rig.gd), в отличие от
## клавиатуры/геймпада, где авто-поворот на вводе движения намеренно блокируется.
func is_touch_movement_active() -> bool:
	return _joystick_touch_index != -1


func get_camera_stick_vector() -> Vector2:
	return Vector2(
		Input.get_axis("camera_look_left", "camera_look_right"),
		Input.get_axis("camera_look_up", "camera_look_down")
	)


func get_camera_mouse_delta() -> Vector2:
	var delta_copy := _mouse_delta
	_mouse_delta = Vector2.ZERO
	return delta_copy


## Дельта пальца в зоне свободного взгляда (правая половина за вычетом
## колонки элементов) — накапливается между кадрами и сбрасывается при чтении,
## по той же схеме, что и get_camera_mouse_delta().
func get_camera_touch_look_delta() -> Vector2:
	var delta_copy := _look_delta
	_look_delta = Vector2.ZERO
	return delta_copy


func is_transform_sphere_pressed() -> bool:
	return Input.is_action_just_pressed("transform_sphere")


func is_transform_disc_pressed() -> bool:
	return Input.is_action_just_pressed("transform_disc")


func is_impulse_charge_held() -> bool:
	return Input.is_action_pressed("impulse_charge") or _magnetism_touch_index != -1


func is_impulse_release_pressed() -> bool:
	if Input.is_action_just_released("impulse_charge"):
		return true
	if _touch_impulse_release_flag:
		_touch_impulse_release_flag = false
		return true
	return false


## Прыжок — с клавиатуры/геймпада как раньше, ИЛИ разовый флаг от двойного
## тапа в зоне взгляда (флаг взводится в _check_double_tap и гасится здесь же
## при чтении — тем же паттерном "just_pressed", что и обычный Input-экшен).
func is_jump_just_pressed() -> bool:
	if Input.is_action_just_pressed("jump"):
		return true
	if _touch_jump_flag:
		_touch_jump_flag = false
		return true
	return false


## --- Форма персонажа: единая бинарная логика для мыши/клавиатуры/геймпада/тача ---
##
## Раскладка по устройствам:
##   - Тач: центрированный слайдер (единственный источник для тача) — верхняя
##     половина трека = диск, нижняя половина и центр = сфера.
##   - Геймпад/клавиатура/мышь: transform_disc (held) = диск, отпущено = сфера.
func get_form_state() -> int:
	if _slider_touch_index != -1:
		return _touch_slider_form()

	if Input.is_action_pressed("transform_disc"):
		return Form.DISC
	return Form.SPHERE


## Позиция кнопки слайдера относительно центра трека: выше центра (за вычетом
## мёртвой зоны) — диск, везде остальное (центр и нижняя половина) — сфера.
func _touch_slider_form() -> int:
	var center: float = _slider_center_y()
	var half: float = slider_track_height * 0.5
	var offset: float = _slider_knob_y - center
	var dead: float = half * slider_dead_zone_fraction

	if offset < -dead:
		return Form.DISC
	return Form.SPHERE


## Оставлено для обратной совместимости — эквивалентно get_form_state() == DISC.
func is_glide_held() -> bool:
	return get_form_state() == Form.DISC


## --- Геометрия для отрисовки виджетов в HUD (см. touch_joystick.gd / touch_action_column.gd) ---

func get_joystick_visual_state() -> Dictionary:
	return {
		"active": _joystick_touch_index != -1,
		"start": _joystick_start,
		"current": _joystick_current,
		"radius": touch_joystick_radius,
	}


func get_disc_slider_visual_state() -> Dictionary:
	var screen: Vector2 = get_viewport().get_visible_rect().size
	return {
		"x": screen.x - control_column_right_margin - control_column_width * 0.5,
		"top_y": slider_track_top_margin,
		"bottom_y": slider_track_top_margin + slider_track_height,
		"center_y": _slider_center_y(),
		"knob_y": _slider_knob_y,
		"knob_radius": slider_knob_radius,
		"active": _slider_touch_index != -1,
		"form": _touch_slider_form() if _slider_touch_index != -1 else Form.SPHERE,
	}


func get_magnetism_button_visual_state() -> Dictionary:
	var screen: Vector2 = get_viewport().get_visible_rect().size
	var rect := _get_magnetism_rect(screen)
	return {
		"center": rect.get_center(),
		"radius": magnetism_button_radius,
		"active": _magnetism_touch_index != -1,
	}
