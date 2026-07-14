extends Control

## Рисует правую колонку тач-управления: центрированный слайдер-трансформация
## (диск сверху / сфера в остальной части трека) и кнопку магнетизма-импульса.
## Как и touch_joystick.gd — только визуализация, сам ввод целиком
## обрабатывается в InputManager.
##
## Виджет полностью скрыт, если активное устройство ввода — не тач (см.
## InputManager.is_touch_active()) — на ПК/с геймпадом эта колонка не должна
## быть видна вообще, даже намёком.

@export var track_color: Color = Color(1, 1, 1, 0.18)
@export var center_tick_color: Color = Color(1, 1, 1, 0.4)
@export var knob_color_idle: Color = Color(1, 1, 1, 0.35)
@export var knob_color_disc: Color = Color(0.4, 0.8, 1.0, 0.85)
@export var magnet_color_idle: Color = Color(1, 1, 1, 0.25)
@export var magnet_color_active: Color = Color(0.95, 0.55, 0.1, 0.85)


func _ready() -> void:
	set_process(true)


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	if not InputManager.is_touch_active():
		return
	_draw_slider()
	_draw_magnetism_button()


func _draw_slider() -> void:
	var state: Dictionary = InputManager.get_disc_slider_visual_state()
	var x: float = state["x"]
	var top_y: float = state["top_y"]
	var bottom_y: float = state["bottom_y"]
	var center_y: float = state["center_y"]
	var knob_y: float = state["knob_y"]
	var knob_radius: float = state["knob_radius"]
	var active: bool = state["active"]
	var form: int = state["form"]

	# Трек — вертикальная скруглённая полоса.
	var track_width: float = knob_radius * 0.7
	var track_rect := Rect2(
		Vector2(x - track_width * 0.5, top_y),
		Vector2(track_width, bottom_y - top_y)
	)
	draw_rect(track_rect, track_color, true)

	# Засечка центра — визуально показывает нейтральную позицию (сфера).
	draw_rect(Rect2(Vector2(x - track_width * 0.9, center_y - 1.5), Vector2(track_width * 1.8, 3.0)), center_tick_color, true)

	# Кнопка-бегунок — цвет отражает текущую форму, а не просто "активен/нет".
	var knob_color: Color = knob_color_idle
	if active and form == InputManager.Form.DISC:
		knob_color = knob_color_disc
	draw_circle(Vector2(x, knob_y), knob_radius, knob_color)


func _draw_magnetism_button() -> void:
	var state: Dictionary = InputManager.get_magnetism_button_visual_state()
	var center: Vector2 = state["center"]
	var radius: float = state["radius"]
	var active: bool = state["active"]

	var color: Color = magnet_color_active if active else magnet_color_idle
	draw_circle(center, radius, color)
	draw_arc(center, radius, 0.0, TAU, 32, Color(1, 1, 1, 0.5), 2.0)
