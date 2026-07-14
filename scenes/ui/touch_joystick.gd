extends Control

## Просто читает состояние из InputManager и рисует базу+стик — сам ввод
## не обрабатывает (вся логика касаний уже в InputManager, здесь только
## визуализация, чтобы не дублировать обработку событий в двух местах).

@export var base_radius: float = 70.0
@export var knob_radius: float = 32.0
@export var base_color: Color = Color(1, 1, 1, 0.18)
@export var knob_color: Color = Color(1, 1, 1, 0.35)


func _ready() -> void:
	set_process(true)


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	# Виджет не должен появляться ни намёком, если активное устройство ввода —
	# не тач (клавомышь/геймпад на ПК, или даже клавомышь/геймпад, подключённые
	# к телефону поверх сенсора) — см. InputManager.is_touch_active().
	if not InputManager.is_touch_active():
		return

	var state: Dictionary = InputManager.get_joystick_visual_state()
	if not state["active"]:
		return

	var base_pos: Vector2 = state["start"]
	var current_pos: Vector2 = state["current"]
	var radius: float = state["radius"]

	var offset: Vector2 = (current_pos - base_pos).limit_length(radius)
	var knob_pos: Vector2 = base_pos + offset

	draw_circle(base_pos, base_radius, base_color)
	draw_circle(knob_pos, knob_radius, knob_color)
