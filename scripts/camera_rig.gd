extends Node3D

@export var stick_sensitivity: float = 2.5      # рад/сек, для геймпада
@export var mouse_sensitivity: float = 0.0035   # рад/пиксель, для мыши
@export var pitch_min_deg: float = -60.0
@export var pitch_max_deg: float = 60.0         # было 15 — камера почти не могла подниматься вверх, отсюда слабый "взгляд вверх"
@export var rotation_smoothness: float = 10.0
@export var recenter_delay: float = 1.2
@export var recenter_speed: float = 2.5
@export var touch_follow_speed: float = 3.5     # рад/сек-подобный коэффициент — скорость доворота камеры за направлением движения, ПОКА держат тач-джойстик (аналог recenter_speed, но без задержки и только для тача)

@export_group("Форма: Диск — свой диапазон угла камеры")
@export var disc_pitch_min_deg: float = -75.0     # нижняя граница В ФОРМЕ ДИСКА (глубже, чем у сферы — больше запаса на пикирование)
@export var disc_pitch_max_deg: float = 30.0      # верхняя граница В ФОРМЕ ДИСКА (меньше, чем у сферы — не даём улететь взглядом в зенит)

@export_group("Коллизия камеры (SpringArm3D)")
@export var collision_shape_radius: float = 0.25   # сфера коллизии на конце руки — точнее, чем дефолтный тонкий луч, меньше шанс "провалиться" сквозь тонкий край геометрии
@export var collision_margin: float = 0.3          # запас перед поверхностью, чтобы камера не клипала текстуру впритык

@export_group("Динамический зум (отдаление на скорости)")
@export var zoom_min_distance: float = 4.0      # целевая дистанция SpringArm3D на низкой/нулевой скорости
@export var zoom_max_distance: float = 9.0      # целевая дистанция на скорости zoom_speed_reference и выше
@export var zoom_speed_reference: float = 20.0  # скорость (м/с), при которой зум выходит на максимум
@export var zoom_smoothness: float = 3.0        # 1/сек — сглаживание перехода дистанции (не дёргается кадр в кадр)

@export_group("Прозрачность игрока при близкой камере")
@export var player_fade_start_distance: float = 2.5   # с этой дистанции шарик начинает растворяться
@export var player_fade_end_distance: float = 1.0      # на этой дистанции — полностью прозрачный

var yaw: float = 0.0
var pitch: float = deg_to_rad(-15.0)
var target_yaw: float = 0.0
var target_pitch: float = deg_to_rad(-15.0)
var _time_since_input: float = 0.0
var _player_material: Material   # StandardMaterial3D (старый материал) ИЛИ ShaderMaterial (energy_core.gdshader)

@onready var player: Node3D = get_parent()
@onready var spring_arm: SpringArm3D = $SpringArm3D
@onready var player_mesh: MeshInstance3D = player.get_node("MeshPivot/SquashPivot/RollPivot/MeshVisual/MeshInstance3D")


func _ready() -> void:
	var shape := SphereShape3D.new()
	shape.radius = collision_shape_radius
	spring_arm.shape = shape
	spring_arm.margin = collision_margin

	# ВАЖНО: без этого рука камеры детектит СОБСТВЕННОЕ тело игрока как
	# препятствие (оба на одном физическом слое по умолчанию). Обычно это не
	# всплывает, потому что дуга поворота руки при взгляде "из-за спины" не
	# задевает тело — но при крутом взгляде вверх (см. pitch_max_deg = 60°)
	# дуга начинает проходить рядом/сквозь собственный коллайдер персонажа,
	# get_hit_length() резко падает от самостолкновения, и срабатывает фейд
	# прозрачности — хотя реальной близости к геометрии мира нет вообще.
	spring_arm.add_excluded_object(player.get_rid())

	# Берём материал, который реально назначен на меше (текстуру/шейдер персонажа),
	# и дублируем его для фейда — вместо создания нового пустого материала,
	# которое стирало бы текстуру. Дублируем ОБА типа материала одинаково —
	# ShaderMaterial.duplicate() работает так же, как у StandardMaterial3D
	# (шейдер общий, uniform-параметры — своя копия).
	var base_material: Material = player_mesh.get_active_material(0)
	if base_material:
		_player_material = base_material.duplicate()
	else:
		var fallback := StandardMaterial3D.new()
		fallback.albedo_color = Color(1, 1, 1, 1)
		_player_material = fallback

	# Прозрачность включаем только для StandardMaterial3D — у ShaderMaterial
	# (energy_core.gdshader) альфа уже управляется через uniform fade_alpha и
	# blend_mix прописан прямо в шейдере, отдельно включать ничего не нужно.
	if _player_material is StandardMaterial3D:
		(_player_material as StandardMaterial3D).transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	player_mesh.material_override = _player_material

	# Видимый меш (с фейдом) сам тень не отбрасывает — alpha-blend материалы
	# Godot исключает из прохода теней в принципе, независимо от текущей
	# прозрачности. Поэтому заводим отдельный невидимый дублёр той же формы,
	# который всегда непрозрачный и отвечает ТОЛЬКО за тень — так тень не
	# зависит от того, зафейдился шарик рядом с камерой или нет.
	player_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var shadow_caster := MeshInstance3D.new()
	shadow_caster.name = "ShadowCaster"
	shadow_caster.mesh = player_mesh.mesh
	shadow_caster.transform = player_mesh.transform
	shadow_caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	player_mesh.get_parent().add_child(shadow_caster)


func _process(delta: float) -> void:
	var stick_vector := InputManager.get_camera_stick_vector()
	var mouse_delta := InputManager.get_camera_mouse_delta()
	var touch_look_delta := InputManager.get_camera_touch_look_delta()
	var movement_vector := InputManager.get_movement_vector()

	var has_camera_input: bool = stick_vector.length() > 0.01 \
		or mouse_delta.length() > 0.5 \
		or touch_look_delta.length() > 0.5
	var has_movement_input: bool = movement_vector.length() > 0.01

	if stick_vector.length() > 0.01:
		target_yaw -= stick_vector.x * stick_sensitivity * delta
		target_pitch -= stick_vector.y * stick_sensitivity * delta

	if mouse_delta.length() > 0.0:
		target_yaw -= mouse_delta.x * mouse_sensitivity
		target_pitch -= mouse_delta.y * mouse_sensitivity

	if touch_look_delta.length() > 0.0:
		target_yaw -= touch_look_delta.x * InputManager.touch_look_sensitivity
		target_pitch -= touch_look_delta.y * InputManager.touch_look_sensitivity

	var is_disc: bool = player.current_form == InputManager.Form.DISC
	var min_deg: float = disc_pitch_min_deg if is_disc else pitch_min_deg
	var max_deg: float = disc_pitch_max_deg if is_disc else pitch_max_deg
	target_pitch = clampf(target_pitch, deg_to_rad(min_deg), deg_to_rad(max_deg))

	# Тач-джойстик — особый случай: пока его держат, камера должна АКТИВНО
	# доворачивать за направлением движения персонажа (get_facing_yaw()),
	# а не просто выжидать recenter_delay, как на геймпаде/клавиатуре.
	# Для геймпада/клавиатуры это намеренно ЗАБЛОКИРОВАНО (см. историю бага
	# в разделе 8.2 основного контекст-документа — мгновенный пересчёт
	# направления от сырого ввода там давал бесконечное вращение). На тач-
	# джойстике этой петли нет, потому что get_facing_yaw() берётся из уже
	# сглаженной скорости персонажа (рулёжка поворачивает её постепенно,
	# sphere_steering_turn_speed), а не из мгновенного сырого вектора.
	var is_touch_move: bool = InputManager.is_touch_movement_active()
	var has_keyboard_movement: bool = has_movement_input and not is_touch_move

	if has_camera_input or has_keyboard_movement:
		_time_since_input = 0.0
	elif is_touch_move:
		_time_since_input = 0.0
		var behind_yaw: float = player.get_facing_yaw()
		target_yaw = lerp_angle(target_yaw, behind_yaw, touch_follow_speed * delta)
	else:
		_time_since_input += delta
		if _time_since_input > recenter_delay:
			var behind_yaw: float = player.get_facing_yaw()
			target_yaw = lerp_angle(target_yaw, behind_yaw, recenter_speed * delta)

	yaw = lerp_angle(yaw, target_yaw, rotation_smoothness * delta)
	pitch = lerp(pitch, target_pitch, rotation_smoothness * delta)

	rotation.y = yaw
	rotation.x = pitch

	_update_zoom(delta)
	_update_player_fade()


## Дистанция камеры (целевая длина SpringArm3D, ДО учёта коллизии) растёт со
## скоростью игрока — отдаление показывает скорость, приближение при потере
## инерции. Коллизия/фейд игрока (_update_player_fade) работает уже ПОВЕРХ
## этого — если на большой дистанции камера упрётся в стену, get_hit_length()
## всё равно её честно обрежет, это не конфликтует.
func _update_zoom(delta: float) -> void:
	var speed: float = player.velocity.length()
	var speed_ratio: float = clampf(speed / zoom_speed_reference, 0.0, 1.0)
	var target_length: float = lerp(zoom_min_distance, zoom_max_distance, speed_ratio)
	spring_arm.spring_length = lerp(spring_arm.spring_length, target_length, clampf(zoom_smoothness * delta, 0.0, 1.0))


## Растворяет шарик, если фактическая длина SpringArm3D (get_hit_length() —
## сжимается автоматически при коллизии с геометрией, будь то стена, пол или
## просто низкий spring_length) опускается ниже player_fade_start_distance.
## На player_fade_end_distance персонаж полностью прозрачный — камера не
## "смотрит из его тела" и не выглядит залипшей.
func _update_player_fade() -> void:
	var current_length: float = spring_arm.get_hit_length()
	var t: float = clampf(
		(current_length - player_fade_end_distance) / (player_fade_start_distance - player_fade_end_distance),
		0.0, 1.0
	)
	if _player_material is ShaderMaterial:
		(_player_material as ShaderMaterial).set_shader_parameter("fade_alpha", t)
	elif _player_material is StandardMaterial3D:
		(_player_material as StandardMaterial3D).albedo_color.a = t
