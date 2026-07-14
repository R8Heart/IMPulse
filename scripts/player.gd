extends CharacterBody3D

@export_group("Гравитация")
@export var gravity_strength: float = 12.0
@export_group("Диагностика (временно)")
@export var debug_print_floor_state: bool = false
## Печатает в консоль каждый тик в форме диска: держится ли крен по мнению
## игры (is_impulse_charge_held), текущий/целевой тангаж в градусах,
## control_authority. Нужно, чтобы РАЗДЕЛИТЬ две разные возможные причины
## "крен врубается сам": (а) игра ошибочно считает кнопку зажатой (input-баг,
## тогда is_impulse_charge_held=true без нажатия) — (б) кнопка НЕ считается
## зажатой, но тангаж всё равно уезжает вниз (баг в самой физике полёта,
## тогда target_pitch должен показывать +15°/disc_climb_pitch_deg, а
## current_pitch — расходиться с ним). Включить перед тестом, посмотреть
## Output в Godot.
@export var debug_print_disc_state: bool = false
@export_group("Форма: Сфера — обычное движение")
@export var sphere_input_accel: float = 18.0        # сила разгона от обычного ввода (м/с²) — добавляет СКОРОСТЬ, работает только до потолка
@export var sphere_air_control: float = 0.35        # множитель силы ввода в воздухе (0..1)
@export var sphere_max_speed: float = 14.0          # потолок скорости, которую МОГУТ дать ТОЛЬКО кнопки движения (разгон, не рулёжка)
@export var sphere_rolling_friction: float = 0.12   # базовое трение о поверхность (всегда, не зависит от заряда)
@export var sphere_slope_influence: float = 1.0     # влияние обычной гравитации на скатывание/торможение по склону
@export var sphere_steering_turn_speed: float = 5.0 # рад/сек — как быстро кнопки могут довернуть направление скорости
@export var sphere_brake_rate: float = 2.0          # 1/сек — доля скорости, снимаемая в секунду при торможении (ввод назад)

@export_group("Магнетизм — притяжение к поверхности (кнопка заряда, удержание)")
@export var magnetism_max_pull: float = 400.0
@export var magnetism_growth_rate: float = 1.6
@export var magnetism_instant_fraction: float = 0.3
@export var magnetism_air_pull_multiplier: float = 1.0
@export var magnetism_air_turn_speed: float = 4.0
@export var air_magnetism_coyote_time: float = 0.06

@export_group("Трение при ОТПУЩЕННОЙ кнопке заряда")
@export var air_friction: float = 0.05

@export_group("Меш")
@export var mesh_rotation_speed: float = 10.0

@export_group("Качение — визуальное вращение геометрии (RollPivot)")
@export var sphere_roll_radius: float = 0.5   # реальный радиус шара — влияет на скорость видимого вращения
@export var disc_roll_radius: float = 2.0     # радиус диска (шире шара — крутится медленнее при той же скорости)

@export_group("Контакт с полом (анти-подпрыгивание на неровном рельефе)")
@export var floor_snap_low_speed: float = 0.3
@export var floor_snap_high_speed: float = 0.02
@export var floor_snap_speed_threshold: float = 10.0
@export var floor_max_angle_deg: float = 75.0

@export_group("Прыжок")
@export var jump_velocity: float = 8.0
@export var max_jumps: int = 2

@export_group("Форма: Диск — визуальное сплющивание и трение")
@export var disc_transform_speed: float = 6.0            # скорость визуального сплющивания шар↔диск
@export var disc_scale_flat: Vector3 = Vector3(2.0, 0.14, 2.0)   # заметно площе прежнего — это диск, не галька
@export var disc_rolling_friction_multiplier: float = 12.0 # во сколько раз трение о поверхность у диска сильнее, чем у шара — поднято с 3.5 (диск слишком скользил при посадке), тюнить дальше по ощущениям
@export var disc_orientation_speed: float = 8.0           # рад/сек — скорость довода наклона носа/лежачего положения. ВАЖНО: это одновременно и "инерция носа" в аэродинамике ниже — чем медленнее, тем дольше держится угол атаки и тем заметнее рывок при активации.

@export_group("Форма: Диск — аэродинамика (угол траектории определяет поведение)")
@export var disc_steering_turn_speed: float = 1.6    # рад/сек — как быстро КУРС (влево/вправо) доворачивается туда, куда смотрит камера, НА ПОЛНОЙ скорости (см. disc_full_control_speed ниже). НЕ влияет на тангаж — см. disc_pitch_correction_speed.
## Отдельная от disc_steering_turn_speed скорость доворота ПО ТАНГАЖУ (баг
## найден 2026-07-12 диагностикой debug_print_disc_state — Sergio: "крен
## врубается сам", хотя кнопка НЕ была зажата). Диагностика показала:
## target_pitch честно держался на +15° (disc_climb_pitch_deg) всё время, но
## реальный тангаж стабильно падал — рулёжка физически СЛИШКОМ СЛАБАЯ, чтобы
## удержать нос против честной гравитации (gravity_strength=24, сценовый
## оверрайд). Это не баг логики, а несоотнесённый баланс чисел.
##
## Первая попытка (12.0) дала РАВНОВЕСИЕ (не бесконечное падение — прогресс),
## но само равновесие оказалось НИЖЕ горизонта (например -3.4° при
## control_authority=0.73, скорость 8.5 м/с) — недостаточно для требования
## Sergio "нос ДОЛЖЕН быть выше горизонта, это не обсуждается". Формула
## равновесия (баланс рулёжки и гравитации по углу): miss_angle ≈
## gravity_strength / (speed * disc_pitch_correction_speed * control_authority),
## equilibrium_pitch = disc_climb_pitch_deg - miss_angle. Подобрано 70.0 —
## при control_authority=1 (скорость ≥10) даёт miss ~2-3° (нос почти точно на
## +15°), при con_auth=0.73/скорость 8.5 — miss~3° (нос ~12°, выше горизонта
## с запасом). При con_auth=1 (delta~0.017с) это уже clamp'ится в 1.0
## (мгновенный доворот к цели за кадр, легчайшее дрожание от гравитации между
## кадрами — не проблема). Равновесие пересекает горизонт (0°) примерно на
## скорости ~5 м/с (там, где control_authority=(speed/10)² уже ощутимо
## просело) — ВЫШЕ этой скорости нос держится над горизонтом с запасом, НИЖЕ —
## начинает проваливаться, и чем меньше скорость, тем сильнее (быстро
## растущий miss) — то самое "чем меньше скорость, тем быстрее падает", но не
## раньше настоящего почти-сваливания.
@export var disc_pitch_correction_speed: float = 70.0
@export var disc_full_control_speed: float = 10.0    # скорость, на которой рулёжка работает на 100%. Ниже — рулевая эффективность падает КВАДРАТИЧНО (резкий обрыв ближе к нулю, а не плавное угасание) — нет обдува = нет управляемости, как реальное сваливание
## ИСТОРИЯ (2026-07-12, для контекста — несколько итераций за один день):
## 1) штраф-за-сваливание disc_stall_extra_gravity;
## 2) отдельная "подъёмная сила" Lift~v² (сперва вдоль current_up, потом
##    перпендикулярно направлению полёта) — УБРАНА ПОЛНОСТЬЮ, лишняя
##    абстракция, набор высоты не должен быть отдельной силой;
## 3) промежуточная версия держала нос по умолчанию на фиксированном целевом
##    угле "вверх" (disc_climb_pitch_deg), рулёжка боролась за него с
##    гравитацией каждый тик — тоже убрано: без кнопки крена нос вообще не
##    должен управляться рулёжкой, только гравитацией.
## ФИНАЛЬНАЯ модель: БЕЗ кнопки крена рулёжка (_apply_disc_flight, slerp к
## look_dir) доворачивает ТОЛЬКО курс — тангаж целью не задаётся вообще
## (target_pitch = текущий угол velocity_dir), поэтому нос не поднимается и
## не опускается сам по себе. Единственное, что меняет вертикальный угол —
## честная гравитация (ниже) — диск летит и постепенно проседает по дуге,
## теряя скорость от сопротивления, пока не потеряет её полностью. Кнопка
## крена (зажата) — ЕДИНСТВЕННЫЙ способ активно опустить нос: рулёжка тогда
## доворачивает к disc_dive_pitch_deg, гравитация честно разгоняет
## получившееся пикирование, сопротивление минимально (disc_dive_drag_reduction).
## Было 0.08, потом поднято до 0.22 (нерф "летит в бесконечность") — но
## РЕАЛЬНАЯ причина той бесконечности оказалась не в трении, а в двух багах
## (лифт вдоль current_up вместо перпендикуляра к полёту + _apply_input_force
## переписывал скорость поверх аэродинамики), оба исправлены отдельно. Раздутое
## трение поверх исправленной физики просто гасило скорость слишком резко,
## "по жёсткому алгоритму" вместо инерционного затухания (Sergio, 2026-07-12).
## Возвращено ближе к исходному — экспоненциальное затухание (velocity *= 1-drag*dt)
## само по себе уже "физично" (как линейное сопротивление воздуха), важен только
## разумный масштаб, не костыль поверх багов.
@export var disc_glide_drag: float = 0.1
@export var disc_climb_drag_extra: float = 3.5        # было 3.0 → 6.0 (тот же ошибочный нерф) → возвращено близко к исходному, см. комментарий выше
@export var disc_dive_drag_reduction: float = 0.85     # было 0.7 — при пикировании сопротивление почти исчезает ("режешь воздух"), это ЕДИНСТВЕННЫЙ способ разогнаться быстрее шара, поэтому выигрыш должен быть явным
## disc_climb_pitch_deg: целевой угол тангажа НОСА ВВЕРХ (град.) по умолчанию
## (кнопка крена отпущена) — "летит прямо и немного вверх". Был удалён
## 2026-07-12 в промежуточной правке (казалось, что сама ИДЕЯ дефолтной цели
## по тангажу — причина самопроизвольного пикирования), но настоящей причиной
## был отдельный баг: общий 3D slerp курс+тангаж "утекал" курсовой доворот в
## тангаж (см. _apply_disc_flight — курс и тангаж теперь считаются раздельно,
## без утечки). С этим фиксом дефолтная цель по тангажу снова нужна и работает
## штатно — возвращена.
@export var disc_climb_pitch_deg: float = 15.0
@export var disc_dive_pitch_deg: float = 35.0         # целевой угол тангажа НОСА ВНИЗ (град.) — ПОКА ЗАЖАТА кнопка крена/пикирования (бывшая кнопка магнетизма — в форме диска магнетизм не используется, кнопка свободна): единственный способ АКТИВНО опустить нос и начать разгоняться пикированием.

@export_group("Форма: Диск — активация в воздухе (буст носа)")
@export var disc_transform_nose_lift_deg: float = 25.0   # градусы, на сколько поднимаем нос ВВЕРХ в момент превращения в диск, ЕСЛИ нос (направление скорости) в этот момент смотрит НИЖЕ горизонта (пикирование). Если уже выше горизонта — не трогаем.
@export var disc_transform_boost_speed: float = 4.0      # м/с — кратковременный импульс скорости, добавляется В ДОПОЛНЕНИЕ к текущей скорости в момент активации (по новому, уже приподнятому направлению)
@export var disc_transform_boost_burn_time: float = 0.6  # сек — за это время добавленный импульс линейно "сгорает" (вычитается сам из себя), основная скорость, которая была до превращения, при этом не трогается

@export_group("Форма: Диск — посадка (застревание / скольжение)")
@export var disc_landing_angle_threshold_deg: float = 55.0     # угол падения ОТ НОРМАЛИ поверхности (как угол падения в оптике: 0° = падает прямо в поверхность, 90° = скользит по касательной). МЕНЬШЕ порога — острый угол падения — диск ВРЕЗАЕТСЯ и застревает. БОЛЬШЕ порога — тупой угол — короткое скольжение + отскок.
@export var disc_landing_bounce_restitution: float = 0.0        # 0..1 — какая доля скорости ПО НОРМАЛИ поверхности возвращается как отскок при скольжении. Было 0.35 — отскок подбрасывал диск обратно в воздух при каждом касании, а трение (_apply_rolling_friction) работает ТОЛЬКО пока is_grounded, поэтому оно не успевало сработать: диск скакал сериями отскоков как мячик. Обнулено — нормальная составляющая гасится полностью при посадке, диск сразу переходит в скольжение, и уже там его тормозит трение (disc_rolling_friction_multiplier).
@export var disc_landing_tangential_retention: float = 0.55    # 0..1 — какая доля скорости ВДОЛЬ поверхности сохраняется при приземлении со скольжением (остальное гасится сразу, а то что осталось — догасит обычное трение диска о землю)

@export_group("Форма: Диск — визуальный шлейф")
@export var trail_min_speed: float = 4.0
@export var trail_full_speed: float = 16.0
@export var trail_amount: int = 24               # на КАЖДЫЙ из двух краевых шлейфов (было 48 на один широкий)
@export var trail_lifetime: float = 0.35
@export var trail_quad_size: float = 0.7          # тоньше прежнего широкого квада (1.6) — узкая заметная лента
@export var trail_wing_offset_fraction: float = 0.9   # доля от полурадиуса диска — 1.0 = точно на кромке, меньше = чуть внутрь

@export_group("Энергия ядра — общее визуальное состояние")
@export var energy_speed_reference: float = 16.0
@export var energy_charge_weight: float = 0.7
@export var energy_smoothing: float = 5.0
@export var energy_curve_power: float = 2.2
@export var energy_charge_growth_rate: float = 0.8   # 1/сек, отдельная от магнетизма (growth_rate=1.6) — специально медленнее и БЕЗ мгновенного скачка (magnetism_instant_fraction), т.к. геймплейный ramp намеренно резкий для отзывчивости магнетизма, а визуальному свечению это только мешало выглядеть плавным

@export_group("Энергия — искажающее поле вокруг ядра (марево, заменяет ауру/кольца)")
@export var pulse_decay_rate: float = 2.2           # 1/сек — как быстро затухает всплеск после прыжка/посадки/буста

@export_group("Свечение ядра — реальный источник света")

@export var core_light_max_energy: float = 4.0                 # яркость (light_energy) при energy = 1.0
@export var core_light_range: float = 4.5                      # м — радиус, до которого реально долетает свет
@export var core_light_min_visible_energy: float = 0.04        # ниже этого — свет полностью ВЫКЛЮЧАЕТСЯ (visible = false), не просто гаснет до нуля; на мобильном рендерере лишний активный источник света в кадре не бесплатен, даже с energy=0
@export var core_light_shadows_enabled: bool = false            # тени от точечного света на мобильном — заметно дороже; включай только если реально нужно и после проверки FPS

@export_group("Visual Deform")
@export var squash_accel_ref: float = 20.0      # ускорение (м/с²), при котором растяжение максимально
@export var squash_rise_speed: float = 10.0      # скорость нарастания эффекта
@export var squash_decay_speed: float = 16.0     # скорость затухания (быстрее, чем нарастание)
@export var squash_max_amount: float = 0.18

@export var impact_spring_stiffness: float = 220.0
@export var impact_spring_damping: float = 14.0
@export var impact_spring_max_offset: float = 0.35

const ENERGY_WAKE_SHADER: Shader = preload("res://shaders/energy_wake.gdshader")
const DISTORTION_SHADER: Shader = preload("res://shaders/distortion_field.gdshader")

## Скин по умолчанию — если назначен в инспекторе, применяется автоматически
## при старте. Смена на лету — Player.apply_skin(другой_skin) откуда угодно.
@export var default_skin: PlayerSkin

var current_up: Vector3 = Vector3.UP
var _charge_hold_time: float = 0.0
var _facing_yaw: float = 0.0
var _last_floor_normal: Vector3 = Vector3.UP
var _air_time: float = 0.0
var _jumps_used: int = 0

# --- Диск: буст носа при активации в воздухе ---
var _disc_boost_velocity: Vector3 = Vector3.ZERO   # "сгорающая" добавка к скорости, отдельно от основной
var _disc_boost_timer: float = 0.0

# --- Диск: застревание при посадке под острым углом ---
var _disc_stuck: bool = false

# Форма — единый источник правды: InputManager.Form (SPHERE/DISC), чтобы
# логика ввода (тач-слайдер/мышь-комбо, см. get_form_state())
# и логика физики персонажа никогда не расходились в трактовке текущей формы.
const FormState := InputManager.Form
var current_form: int = FormState.SPHERE
var _mesh_scale_current: Vector3 = Vector3.ONE

var _trail_left: GPUParticles3D
var _trail_right: GPUParticles3D
var _trail_material: ParticleProcessMaterial
var _trail_surface_material: ShaderMaterial

# --- Энергия ядра / искажающее поле / импульс ---
var _core_material: ShaderMaterial       # шейдер шара (energy_core.gdshader), берётся с mesh_instance
var _core_light: OmniLight3D
var _distortion_material: ShaderMaterial # шейдер оболочки-марева (distortion_field.gdshader)
var _energy_display: float = 0.0         # сглаженное 0..1, кормится в оба шейдера каждый кадр
var _pulse_value: float = 0.0            # кратковременный всплеск (прыжок/посадка/буст/разряд), сам затухает
var _last_charge_ramp: float = 0.0       # ramp магнетизма, зафиксированный ПОКА кнопка ещё зажата
var _was_charging: bool = false

var _spring_offset: float = 0.0
var _spring_velocity: float = 0.0
var _squash_current: float = 0.0
var _prev_speed: float = 0.0

@onready var camera_pivot: Node3D = $CameraPivot
@onready var mesh_pivot: Node3D = $MeshPivot
@onready var roll_pivot: Node3D = $MeshPivot/SquashPivot/RollPivot
@onready var mesh_visual: Node3D = $MeshPivot/SquashPivot/RollPivot/MeshVisual
@onready var mesh_instance: MeshInstance3D = $MeshPivot/SquashPivot/RollPivot/MeshVisual/MeshInstance3D
@onready var squash_pivot: Node3D = $MeshPivot/SquashPivot

func _ready() -> void:
	floor_max_angle = deg_to_rad(floor_max_angle_deg)
	_setup_disc_trail()
	_setup_energy_material()
	_setup_core_light()
	_setup_distortion_shell()


func _physics_process(delta: float) -> void:
	_update_floor_snap()
	_update_form(delta)
	_process_disc_boost(delta)

	if _disc_stuck:
		velocity = Vector3.ZERO
		_update_disc_trail()
		_update_energy(delta)
		_update_visual_deform(delta)
		move_and_slide()
		return

	var was_grounded: bool = is_on_floor()
	if was_grounded:
		_last_floor_normal = get_floor_normal()
		_air_time = 0.0
		_jumps_used = 0
	else:
		_air_time += delta

	var coyote_grounded: bool = was_grounded or _air_time < air_magnetism_coyote_time
	var floor_normal: Vector3 = _last_floor_normal if coyote_grounded else current_up
	var is_grounded: bool = was_grounded

	if debug_print_floor_state:
		print("t=%.3f  grounded=%s  coyote=%s  speed=%.2f  form=%s  snap=%.3f" % [
			Time.get_ticks_msec() / 1000.0,
			is_grounded,
			coyote_grounded,
			velocity.length(),
			current_form,
			floor_snap_length
		])

	if is_grounded:
		_apply_slope_gravity(delta, floor_normal)
		velocity -= current_up * 6.0 * delta
	elif current_form != FormState.DISC:
		velocity += -current_up * gravity_strength * delta
	# Для ДИСКА гравитация в воздухе — часть аэродинамической модели ниже
	# (_apply_disc_flight), зависит от угла траектории, а не от фиксированного
	# коэффициента.

	_apply_jump()
	# _apply_input_force — сферное движение (разгон/торможение/руление по
	# камере, потолок sphere_max_speed). Раньше вызывался ДЛЯ ЛЮБОЙ формы без
	# проверки — в форме диска это означало, что КАЖДЫЙ кадр, пока зажата
	# кнопка движения, эта функция переписывала горизонтальную составляющую
	# velocity (steering current_dir к камере + разгон/торможение), а СРАЗУ
	# ПОСЛЕ неё _apply_disc_flight пыталась применить свою честную аэродинамику
	# поверх уже переписанного вектора — два независимых механизма управления
	# скоростью боролись за одну и ту же переменную каждый тик (баг найден
	# 2026-07-12 — Sergio: "лечу с зажатой кнопкой вперёд, она явно даёт буст",
	# "ни пикирование, ни набор высоты не работают корректно"). Диск управляется
	# ИСКЛЮЧИТЕЛЬНО камерой через _apply_disc_flight (курс+тангаж), сферный
	# input не должен вмешиваться вообще, ни в воздухе, ни на земле.
	if current_form != FormState.DISC:
		_apply_input_force(delta, floor_normal)

	if current_form == FormState.DISC:
		_apply_disc_flight(delta, coyote_grounded)
	else:
		_apply_magnetism(delta, floor_normal, coyote_grounded)

	if is_grounded:
		_apply_rolling_friction(delta, floor_normal)

	if current_form == FormState.DISC:
		_update_disc_orientation(delta, floor_normal, is_grounded)
	else:
		_rotate_mesh_towards_velocity(delta, floor_normal)

	# _apply_rolling крутит roll_pivot как КОЛЕСО (вращение вокруг оси,
	# перпендикулярной направлению движения) — это верно для сферы, но для диска
	# ломает картину: диск уже плашмя ориентирован через _update_disc_orientation
	# выше, а поверх этого крутящийся roll_pivot выглядел как "перекручивание
	# сферой". Диску это вращение не нужно вообще — он либо скользит, либо
	# крутится вокруг своей вертикали (это отдельная задача на будущее, не
	# текущий "колёсный" roll).
	if current_form != FormState.DISC:
		_apply_rolling(delta, floor_normal)

	_update_disc_trail()
	_update_energy(delta)

	var pre_slide_speed: float = velocity.length()
	var pre_slide_velocity: Vector3 = velocity

	_update_visual_deform(delta)

	move_and_slide()

	var now_grounded: bool = is_on_floor()

	if current_form == FormState.DISC:
		if now_grounded and not was_grounded:
			_trigger_pulse(clampf(pre_slide_speed / max(energy_speed_reference, 0.01), 0.0, 1.0))
			_resolve_disc_landing(get_floor_normal(), pre_slide_velocity, pre_slide_speed)
	elif now_grounded and not was_grounded:
		_trigger_pulse(clampf(pre_slide_speed / max(energy_speed_reference, 0.01), 0.0, 1.0))
		var landing_normal: Vector3 = get_floor_normal()
		var tangential: Vector3 = velocity - landing_normal * velocity.dot(landing_normal)
		if tangential.length() > 0.01:
			velocity = tangential.normalized() * pre_slide_speed


func _update_floor_snap() -> void:
	if current_form == FormState.DISC:
		floor_snap_length = floor_snap_high_speed
		return
	var speed: float = velocity.length()
	var t: float = clampf(speed / floor_snap_speed_threshold, 0.0, 1.0)
	floor_snap_length = lerpf(floor_snap_low_speed, floor_snap_high_speed, t)


func get_facing_yaw() -> float:
	return _facing_yaw


func get_magnetism_ramp() -> float:
	if not InputManager.is_impulse_charge_held():
		return 0.0
	var t_ramp: float = 1.0 - exp(-magnetism_growth_rate * _charge_hold_time)
	return magnetism_instant_fraction + (1.0 - magnetism_instant_fraction) * t_ramp

## Отдельная от get_magnetism_ramp() кривая — специально ДЛЯ визуального
## свечения. get_magnetism_ramp() намеренно резкая (мгновенный скачок +
## быстрая экспонента) ради отзывчивости самого магнетизма в геймплее —
## переиспользовать её для света означало наследовать эту резкость. Здесь —
## чистая экспонента БЕЗ мгновенного скачка, растёт настолько плавно,
## насколько нужно именно свечению, вообще не влияя на силу/скорость
## самого магнетизма.
func _get_visual_charge_ratio() -> float:
	if not InputManager.is_impulse_charge_held():
		return 0.0
	return 1.0 - exp(-energy_charge_growth_rate * _charge_hold_time)

func _slope_data(floor_normal: Vector3) -> Array:
	var gravity_vector: Vector3 = -current_up * gravity_strength
	var tangential: Vector3 = gravity_vector - floor_normal * gravity_vector.dot(floor_normal)
	var slope_factor: float = clampf(tangential.length() / gravity_strength, 0.0, 1.0)
	var downhill_dir: Vector3 = tangential.normalized() if slope_factor > 0.01 else Vector3.ZERO
	return [slope_factor, downhill_dir]


func _apply_slope_gravity(delta: float, floor_normal: Vector3) -> void:
	var gravity_vector: Vector3 = -current_up * gravity_strength
	var slope_component: Vector3 = gravity_vector - floor_normal * gravity_vector.dot(floor_normal)
	velocity += slope_component * sphere_slope_influence * delta


func _apply_input_force(delta: float, floor_normal: Vector3) -> void:
	var input_vector := InputManager.get_movement_vector()
	var input_strength: float = clampf(input_vector.length(), 0.0, 1.0)
	if input_strength < 0.01:
		return

	var cam_basis := camera_pivot.global_transform.basis
	var forward := -cam_basis.z
	var right := cam_basis.x

	forward = (forward - floor_normal * forward.dot(floor_normal)).normalized()
	right = (right - floor_normal * right.dot(floor_normal)).normalized()

	var move_direction: Vector3 = (forward * -input_vector.y + right * input_vector.x).normalized()
	var control: float = 1.0 if is_on_floor() else sphere_air_control

	var normal_component: Vector3 = floor_normal * velocity.dot(floor_normal)
	var planar_velocity: Vector3 = velocity - normal_component
	var speed: float = planar_velocity.length()

	if speed < 0.05:
		planar_velocity += move_direction * sphere_input_accel * input_strength * control * delta
		velocity = planar_velocity + normal_component
		return

	var current_dir: Vector3 = planar_velocity / speed
	var forward_dot: float = move_direction.dot(current_dir)
	var perp_strength: float = sqrt(clampf(1.0 - forward_dot * forward_dot, 0.0, 1.0))

	if forward_dot < 0.0:
		var brake_fraction: float = sphere_brake_rate * (-forward_dot) * input_strength * control * delta
		speed *= clampf(1.0 - brake_fraction, 0.0, 1.0)
	elif speed < sphere_max_speed:
		speed = min(speed + sphere_input_accel * forward_dot * input_strength * control * delta, sphere_max_speed)

	if perp_strength > 0.01:
		var turn_amount: float = clampf(sphere_steering_turn_speed * perp_strength * input_strength * control * delta, 0.0, 1.0)
		current_dir = current_dir.slerp(move_direction, turn_amount)

	velocity = current_dir * speed + normal_component


## Потолок скорости от магнетизма (magnetism_max_speed) убран по просьбе —
## разгон должен быть ограничен только реальной физикой (склон + удержание
## заряда, плюс trение sphere_rolling_friction, которое работает ВСЕГДА,
## заряжен ли магнетизм или нет — см. _apply_rolling_friction в _physics_process),
## а не искусственным потолком. Разгон при этом остаётся "нерезким" за счёт
## самого ramp'а (get_magnetism_ramp — instant_fraction + экспонента), это не
## трогали — убрали именно жёсткий верхний потолок, не сам темп разгона.
func _apply_magnetism(delta: float, floor_normal: Vector3, is_grounded: bool) -> void:
	var charging_held: bool = InputManager.is_impulse_charge_held()

	if not charging_held:
		_charge_hold_time = 0.0
		if not is_grounded:
			velocity *= clampf(1.0 - air_friction * delta, 0.0, 1.0)
		return

	_charge_hold_time += delta
	var ramp: float = get_magnetism_ramp()
	_last_charge_ramp = ramp

	if is_grounded:
		var slope_data := _slope_data(floor_normal)
		var slope_factor: float = slope_data[0]
		if slope_factor > 0.01:
			var downhill_dir: Vector3 = slope_data[1]
			velocity += downhill_dir * magnetism_max_pull * slope_factor * ramp * delta
	else:
		var target_dir: Vector3 = -current_up
		var speed: float = velocity.length()
		if speed > 0.5:
			var current_dir: Vector3 = velocity.normalized()
			var turn_amount: float = clampf(magnetism_air_turn_speed * ramp * delta, 0.0, 1.0)
			var new_dir: Vector3 = current_dir.slerp(target_dir, turn_amount)
			velocity = new_dir * speed
		velocity += target_dir * magnetism_max_pull * magnetism_air_pull_multiplier * ramp * delta


func _apply_rolling_friction(delta: float, floor_normal: Vector3) -> void:
	var friction_rate: float = sphere_rolling_friction
	if current_form == FormState.DISC:
		friction_rate *= disc_rolling_friction_multiplier

	var normal_component: Vector3 = floor_normal * velocity.dot(floor_normal)
	var tangential: Vector3 = velocity - normal_component
	tangential *= clampf(1.0 - friction_rate * delta, 0.0, 1.0)
	velocity = tangential + normal_component


func _apply_jump() -> void:
	if not InputManager.is_jump_just_pressed():
		return
	if _jumps_used >= max_jumps:
		return

	var up_component: float = velocity.dot(current_up)
	velocity -= current_up * up_component
	velocity += current_up * jump_velocity
	_jumps_used += 1
	_trigger_pulse(0.3 + 0.3 * float(_jumps_used - 1))


func _rotate_mesh_towards_velocity(delta: float, floor_normal: Vector3) -> void:
	var normal_component: Vector3 = floor_normal * velocity.dot(floor_normal)
	var planar_velocity: Vector3 = velocity - normal_component

	if planar_velocity.length() > 0.3:
		var target_transform := mesh_pivot.global_transform.looking_at(
			mesh_pivot.global_position + planar_velocity.normalized(),
			current_up
		)
		mesh_pivot.global_transform.basis = mesh_pivot.global_transform.basis.slerp(
			target_transform.basis, mesh_rotation_speed * delta
		)
		_facing_yaw = mesh_pivot.rotation.y


func _apply_rolling(delta: float, floor_normal: Vector3) -> void:
	var normal_component: Vector3 = floor_normal * velocity.dot(floor_normal)
	var planar_velocity: Vector3 = velocity - normal_component
	var speed: float = planar_velocity.length()
	if speed < 0.05:
		return

	var travel_dir: Vector3 = planar_velocity / speed
	var axis: Vector3 = floor_normal.cross(travel_dir)
	if axis.length_squared() < 0.0001:
		return
	axis = axis.normalized()

	var radius: float = disc_roll_radius if current_form == FormState.DISC else sphere_roll_radius
	var angle: float = speed * delta / radius

	roll_pivot.global_transform.basis = (Basis(axis, angle) * roll_pivot.global_transform.basis).orthonormalized()


func _update_form(delta: float) -> void:
	var new_form: int = InputManager.get_form_state()
	if new_form == FormState.DISC and current_form != FormState.DISC:
		roll_pivot.transform.basis = Basis.IDENTITY
		if not is_on_floor():
			_trigger_disc_activation_boost()
	if new_form != FormState.DISC:
		_disc_stuck = false
	current_form = new_form

	var target_scale: Vector3 = Vector3.ONE
	if current_form == FormState.DISC:
		target_scale = disc_scale_flat
	_mesh_scale_current = _mesh_scale_current.lerp(target_scale, disc_transform_speed * delta)
	mesh_visual.scale = _mesh_scale_current


## В момент превращения в диск В ВОЗДУХЕ: если направление скорости в этот
## момент смотрит НИЖЕ горизонта (нос пикирует) — поднимаем нос на
## disc_transform_nose_lift_deg градусов И даём кратковременный импульс
## скорости disc_transform_boost_speed (в направлении УЖЕ ПОСЛЕ подъёма носа).
## Импульс не подмешивается в основную скорость навсегда — он хранится
## отдельно (_disc_boost_velocity) и сгорает сам (см. _process_disc_boost),
## поэтому его легко ощутимо потрогать параметрами, не трогая базовую физику.
func _trigger_disc_activation_boost() -> void:
	var speed: float = velocity.length()
	if speed < 0.05:
		return

	var dir: Vector3 = velocity / speed
	var vertical: float = clampf(dir.dot(current_up), -1.0, 1.0)

	# Нос ниже горизонта = пикирование.
	if vertical < 0.0:
		var horizontal_dir: Vector3 = (dir - current_up * vertical)
		if horizontal_dir.length() > 0.001:
			horizontal_dir = horizontal_dir.normalized()
			var pitch: float = asin(vertical)
			var new_pitch: float = clampf(pitch + deg_to_rad(disc_transform_nose_lift_deg), -PI * 0.49, PI * 0.49)
			dir = horizontal_dir * cos(new_pitch) + current_up * sin(new_pitch)
			velocity = dir * speed

	var boost_vec: Vector3 = dir * disc_transform_boost_speed
	velocity += boost_vec
	_disc_boost_velocity = boost_vec
	_disc_boost_timer = disc_transform_boost_burn_time


## Линейно "сжигает" добавку от буста активации, не трогая остальную скорость
## (которая продолжает жить своей жизнью — гравитация/руление/сопротивление).
func _process_disc_boost(delta: float) -> void:
	if _disc_boost_timer <= 0.0:
		return

	var burn_time: float = maxf(disc_transform_boost_burn_time, 0.001)
	var decay_fraction: float = clampf(delta / burn_time, 0.0, 1.0)
	var decay_amount: Vector3 = _disc_boost_velocity * decay_fraction

	velocity -= decay_amount
	_disc_boost_velocity -= decay_amount
	_disc_boost_timer -= delta

	if _disc_boost_timer <= 0.0:
		velocity -= _disc_boost_velocity
		_disc_boost_velocity = Vector3.ZERO
		_disc_boost_timer = 0.0


## Посадка диска. Угол падения меряем ОТ НОРМАЛИ поверхности (как угол падения
## в оптике): 0° — падает прямо в поверхность вдоль нормали, 90° — скользит
## по касательной. Острый угол (меньше порога) — диск втыкается и застревает
## (стоит на месте, пока игрок не станет сферой). Тупой угол (больше порога) —
## короткое скольжение с отскоком: гасим часть скорости по нормали и по
## касательной, а не обнуляем всё — остаток сам погасится обычным трением
## диска о землю (_apply_rolling_friction) за следующие кадры.
func _resolve_disc_landing(floor_normal: Vector3, pre_velocity: Vector3, pre_speed: float) -> void:
	if pre_speed < 0.05:
		velocity = Vector3.ZERO
		return

	var incoming_dir: Vector3 = pre_velocity / pre_speed
	# Угол между -incoming_dir и нормалью = угол падения от нормали.
	var alignment: float = clampf((-incoming_dir).dot(floor_normal), -1.0, 1.0)
	var angle_from_normal_deg: float = rad_to_deg(acos(alignment))

	if angle_from_normal_deg < disc_landing_angle_threshold_deg:
		# Острый угол — втыкается и застревает.
		velocity = Vector3.ZERO
		_disc_stuck = true
		return

	# Тупой угол — короткое скольжение + отскок.
	var normal_component: Vector3 = floor_normal * pre_velocity.dot(floor_normal)
	var tangential_component: Vector3 = pre_velocity - normal_component

	var bounced_normal: Vector3 = -normal_component * disc_landing_bounce_restitution
	var retained_tangential: Vector3 = tangential_component * disc_landing_tangential_retention

	velocity = retained_tangential + bounced_normal


## Полёт в форме диска — ЧЕСТНАЯ инерция, без двигателей и без отдельной
## "подъёмной силы" (была и убрана 2026-07-12 — см. историю выше по файлу).
## Диск летит на импульсе, унаследованном от формы "сфера", и дальше живёт по
## трём правилам:
##   1) Курс рулится камерой ВСЕГДА. Тангаж рулится к целевому углу: БЕЗ крена
##      цель — disc_climb_pitch_deg (нос слегка вверх, "летит прямо и немного
##      вверх"), С зажатым креном — disc_dive_pitch_deg (нос вниз, активное
##      пикирование). Курс и тангаж считаются РАЗДЕЛЬНО (см. ниже, почему это
##      важно), рулёжка не меняет модуль скорости, только направление, и её
##      сила ограничена control_authority (падает квадратично ниже
##      disc_full_control_speed — "нет обдува = нет управляемости");
##   2) Гравитация ВСЕГДА полная, как у шара, БЕЗ компенсации. Пока control_authority
##      хватает, рулёжка (правило 1) честно удерживает нос у своей цели против
##      гравитации — диск летит вдоль почти прямой (слегка восходящей без
##      крена, нисходящей с креном) линии. Когда скорость (и control_authority)
##      падает настолько, что рулёжка слабеет — гравитация побеждает сама,
##      диск естественно проседает;
##   3) Трение о воздух — растёт при подъёме (угол атаки сопротивляется сильнее,
##      "тормозит снизу"), падает при пикировании ("режешь воздух") — НО только
##      при ОСОЗНАННОМ пикировании по кнопке (diving_held), не от одного лишь
##      факта, что нос смотрит вниз (см. историю ниже, баг 2026-07-13:
##      пассивное сваливание иначе тоже получало бонус и не давало диску честно
##      упасть). Трение есть ВСЕГДА, двигателя нет — "шар разгоняется, даёт
##      скорость, диск эту скорость использует для полёта, пока она не иссякнет".
func _apply_disc_flight(delta: float, is_grounded: bool) -> void:
	if is_grounded:
		return

	var speed: float = velocity.length()
	var climb_sin: float = 0.0
	var control_authority: float = 0.0   # 0 = нет управления вообще (сваливание), 1 = полный контроль

	# Поднято в начало функции (было объявлено внутри блока рулёжки) —
	# нужно и в расчёте сопротивления ниже, см. комментарий там про баг
	# 2026-07-13 "самоподдерживающееся планирование на исходе скорости".
	var diving_held: bool = InputManager.is_impulse_charge_held()

	if speed >= 0.05:
		var velocity_dir: Vector3 = velocity / speed

		# Курс (влево/вправо) — ВСЕГДА от горизонтальной составляющей взгляда камеры.
		# Тангаж — цель disc_climb_pitch_deg (нос слегка вверх) БЕЗ крена,
		# disc_dive_pitch_deg С креном — рулёжка честно доворачивает к цели в
		# обоих случаях.
		#
		# ВАЖНО (баг найден 2026-07-12): предыдущая версия слерпила velocity_dir
		# НАПРЯМУЮ к look_dir одним общим 3D slerp (курс+тангаж вместе). Это
		# ломалось двумя разными способами по очереди:
		# (а) когда целью по тангажу без крена был ФИКСИРОВАННЫЙ disc_climb_pitch_deg
		#     — рулёжка боролась за него с честной гравитацией КАЖДЫЙ тик, и на
		#     угасающей скорости гравитация постепенно побеждала (нос "сам"
		#     уезжал вниз) — тогда это показалось причиной самой ИДЕИ дефолтной
		#     цели, и её убрали (target_pitch = текущий угол);
		# (б) но и с "целью = текущий угол" самопроизвольное пикирование
		#     осталось — обычный 3D slerp между ДВУМЯ точками сферы с ОДИНАКОВЫМ
		#     тангажем и РАЗНЫМ курсом геометрически НЕ идёт по кривой
		#     постоянного тангажа — дуга большого круга "прогибается" к полюсу
		#     и УСИЛИВАЕТ уже имеющийся тангаж (проверяется: slerp(v1,v2,0.5)
		#     для двух векторов с тангажем 30° и разным курсом даёт результат
		#     с тангажем ЗАМЕТНО больше 30°). Курс камеры почти НИКОГДА не
		#     совпадает с курсом полёта (в этом суть рулёжки) — поэтому каждый
		#     тик рулёжки понемногу усиливал ЛЮБОЙ уже имеющийся тангаж, и это
		#     накапливалось в самопроизвольное пикирование САМО ПО СЕБЕ, вне
		#     зависимости от того, какая цель по тангажу задана.
		# НАСТОЯЩАЯ причина — только (б). Исправлено: курс и тангаж считаются
		# РАЗДЕЛЬНО. Курс — slerp ТОЛЬКО горизонтальных направлений (оба
		# вектора лежат в одной плоскости через центр сферы — её большой круг
		# это и есть сама плоскость, прогиба к полюсу там просто не может
		# быть). Тангаж — отдельный скалярный угол (lerp_angle) к
		# disc_climb_pitch_deg/disc_dive_pitch_deg — с раздельным курсом эта
		# цель больше не "утекает" из-за доворота курса, дефолтная цель
		# "нос вверх" снова работает штатно.
		var cam_basis := camera_pivot.global_transform.basis
		var cam_forward: Vector3 = -cam_basis.z
		var cam_horizontal: Vector3 = cam_forward - current_up * cam_forward.dot(current_up)
		if cam_horizontal.length_squared() > 0.0001:
			cam_horizontal = cam_horizontal.normalized()

			# Квадратичное затухание, а не линейное — управляемость держится увереннее
			# на средней скорости и обрывается РЕЗКО ближе к нулю, а не тает плавно.
			# Это и даёт ощутимый момент "сваливания", а не бесконечное угасание.
			var speed_ratio: float = clampf(speed / disc_full_control_speed, 0.0, 1.0)
			control_authority = speed_ratio * speed_ratio
			var turn_amount: float = clampf(disc_steering_turn_speed * control_authority * delta, 0.0, 1.0)
			# Отдельная (обычно куда большая) скорость доворота ПО ТАНГАЖУ —
			# см. disc_pitch_correction_speed выше, почему это отдельная
			# переменная от курсового turn_amount.
			var pitch_turn_amount: float = clampf(disc_pitch_correction_speed * control_authority * delta, 0.0, 1.0)

			var current_vertical: float = clampf(velocity_dir.dot(current_up), -1.0, 1.0)
			var current_pitch: float = asin(current_vertical)
			var horizontal_dir: Vector3 = velocity_dir - current_up * current_vertical
			var horizontal_len: float = horizontal_dir.length()
			if horizontal_len > 0.0001:
				horizontal_dir /= horizontal_len
			else:
				horizontal_dir = cam_horizontal   # полёт строго вертикально — своего курса нет, берём курс камеры
			horizontal_dir = horizontal_dir.slerp(cam_horizontal, turn_amount).normalized()

			# БЕЗ крена — цель disc_climb_pitch_deg (нос слегка вверх, "летит
			# прямо и немного вверх"). С креном — disc_dive_pitch_deg. Раньше
			# (до разделения курса/тангажа) дефолтная цель "нос вверх" сама по
			# себе казалась причиной самопроизвольного пикирования — на самом
			# деле причиной была утечка курса в тангаж через общий 3D slerp
			# (см. комментарий выше), а не сама идея дефолтной цели. С честным
			# раздельным расчётом курса/тангажа цель снова работает штатно.
			var target_pitch: float = deg_to_rad(disc_climb_pitch_deg)
			if diving_held:
				target_pitch = -deg_to_rad(disc_dive_pitch_deg)
			var new_pitch: float = lerp_angle(current_pitch, target_pitch, pitch_turn_amount)

			if debug_print_disc_state:
				print("t=%.2f  diving_held=%s  control_authority=%.2f  current_pitch=%.1f°  target_pitch=%.1f°  new_pitch=%.1f°  speed=%.2f" % [
					Time.get_ticks_msec() / 1000.0, diving_held, control_authority,
					rad_to_deg(current_pitch), rad_to_deg(target_pitch), rad_to_deg(new_pitch), speed
				])

			velocity_dir = (horizontal_dir * cos(new_pitch) + current_up * sin(new_pitch)).normalized()
			velocity = velocity_dir * speed

		climb_sin = clampf(velocity_dir.dot(current_up), -1.0, 1.0)

	# Честная гравитация — ровно такая же, как у шара, никаких скидок за "форму
	# диска" и БЕЗ отдельной подъёмной силы (см. историю выше по файлу). Рулёжка
	# (правило 1 выше) честно борется с этой гравитацией за тангаж, ПОКА хватает
	# control_authority — как только скорость истощается настолько, что рулёжка
	# слабеет, гравитация побеждает сама, диск естественно проседает.
	velocity += -current_up * gravity_strength * delta

	# Сопротивление воздуха — асимметричное трение сверх гравитации.
	var climb_factor: float = clampf(climb_sin, 0.0, 1.0)
	var dive_factor: float = clampf(-climb_sin, 0.0, 1.0)

	# БАГ (найден 2026-07-13): срезание сопротивления раньше зависело только от
	# ФАКТИЧЕСКОГО угла (climb_sin), а не от намерения игрока. На исходе скорости
	# control_authority слабеет, рулёжка больше не держит нос у disc_climb_pitch_deg,
	# гравитация честно проседает нос ниже горизонта (это и есть задуманное
	# сваливание) — но dive_factor > 0 тут же включал disc_dive_drag_reduction,
	# как будто игрок сам зажал пикирование. Заниженное трение давало гравитации
	# разогнать скорость обратно, control_authority частично восстанавливался —
	# и диск заходил в бесконечный слабый цикл "проседает-разгоняется-планирует"
	# вместо честного падения. Бонус "режешь воздух" должен доставаться только
	# ОСОЗНАННОМУ пикированию по кнопке — пассивное сваливание падает с обычным
	# (не заниженным) трением, как честный баллистический полёт без буста.
	var drag: float
	if climb_factor > 0.0:
		drag = disc_glide_drag * (1.0 + disc_climb_drag_extra * climb_factor)
	elif diving_held:
		drag = disc_glide_drag * (1.0 - disc_dive_drag_reduction * dive_factor)
	else:
		drag = disc_glide_drag

	velocity *= clampf(1.0 - drag * delta, 0.0, 1.0)


func _update_disc_orientation(delta: float, floor_normal: Vector3, is_grounded: bool) -> void:
	var target_basis: Basis

	if is_grounded:
		var up_axis: Vector3 = floor_normal
		var travel: Vector3 = velocity - up_axis * velocity.dot(up_axis)
		var forward_dir: Vector3
		if travel.length() > 0.1:
			forward_dir = travel.normalized()
		else:
			forward_dir = -mesh_pivot.global_transform.basis.z
			forward_dir = (forward_dir - up_axis * forward_dir.dot(up_axis)).normalized()

		var right_axis: Vector3 = forward_dir.cross(up_axis).normalized()
		target_basis = Basis(right_axis, up_axis, -forward_dir)
	else:
		var speed: float = velocity.length()
		var look_dir: Vector3 = velocity.normalized() if speed > 0.3 else -mesh_pivot.global_transform.basis.z
		target_basis = Basis.looking_at(look_dir, current_up)

	mesh_pivot.global_transform.basis = mesh_pivot.global_transform.basis.slerp(
		target_basis, disc_orientation_speed * delta
	)
	_facing_yaw = mesh_pivot.rotation.y


func _setup_disc_trail() -> void:
	# Общая геометрия и оба материала РАСШАРЕНЫ между двумя эмиттерами —
	# отличается только позиция самого узла GPUParticles3D (левая/правая
	# кромка диска). Это не только экономит память (одна ткань шейдера/меш
	# вместо двух), но и решает проблему "диск пропадает сквозь шлейф":
	# раньше один широкий шлейф перекрывал ВЕСЬ диск по ширине, и при взгляде
	# вдоль своего же следа прямо на диск экранный эффект (SCREEN_TEXTURE)
	# рисовался поверх всего силуэта. Теперь по центру, где как раз находится
	# сам диск, шлейфа просто нет — только у кромок.
	var quad := QuadMesh.new()
	quad.size = Vector2(trail_quad_size, trail_quad_size)

	_trail_surface_material = ShaderMaterial.new()
	_trail_surface_material.shader = ENERGY_WAKE_SHADER
	_trail_surface_material.set_shader_parameter("distortion_strength", 0.09)
	_trail_surface_material.set_shader_parameter("noise_speed", 2.0)
	_trail_surface_material.set_shader_parameter("tint", Color(0.85, 0.9, 0.95, 1.0))
	_trail_surface_material.render_priority = 0
	quad.material = _trail_surface_material

	_trail_material = ParticleProcessMaterial.new()
	_trail_material.direction = Vector3(0, 0, 1)
	_trail_material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_POINT
	_trail_material.spread = 1.5
	_trail_material.initial_velocity_min = 0.5
	_trail_material.initial_velocity_max = 1.5
	_trail_material.gravity = Vector3.ZERO
	_trail_material.scale_min = 1.0
	_trail_material.scale_max = 1.4

	var fade_curve := CurveTexture.new()
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(1.0, 0.0))
	fade_curve.curve = curve
	_trail_material.alpha_curve = fade_curve

	var wing_offset: float = disc_scale_flat.x * 0.5 * trail_wing_offset_fraction
	var back_offset: float = disc_scale_flat.x * 0.5

	_trail_left = _spawn_trail_emitter(quad, Vector3(-wing_offset, 0.0, back_offset))
	_trail_right = _spawn_trail_emitter(quad, Vector3(wing_offset, 0.0, back_offset))


## Создаёт один эмиттер шлейфа в заданной ЛОКАЛЬНОЙ (относительно mesh_pivot)
## точке — используется дважды, для левой и правой кромки диска.
func _spawn_trail_emitter(quad: QuadMesh, local_pos: Vector3) -> GPUParticles3D:
	var emitter := GPUParticles3D.new()
	emitter.name = "DiscTrail"
	emitter.emitting = false
	emitter.amount = trail_amount
	emitter.lifetime = trail_lifetime
	emitter.local_coords = false
	emitter.draw_pass_1 = quad
	emitter.process_material = _trail_material
	emitter.position = local_pos
	mesh_pivot.add_child(emitter)
	return emitter


func _update_disc_trail() -> void:
	# ВАЖНО: активность и wake_axis считаются по ГОРИЗОНТАЛЬНОЙ скорости
	# (flat_vel), а не по полной velocity.length(). Раньше "active" включался по
	# полной скорости (с учётом падения), а wake_axis обновлялся только когда
	# flat_vel.length() > 0.1 — при почти отвесном падении диска горизонтальная
	# скорость около нуля, а полная скорость выше порога: шлейф включался, а
	# wake_axis оставался старым/вырожденным значением. Билборд с такой осью
	# ориентировался некорректно, и вместе с чтением экранной текстуры для
	# искажения это давало те самые "волны на большом расстоянии" — которые
	# пропадали при посадке, когда скорость снова становится горизонтальной.
	# Заодно это и смысловое исправление: "wake" — это след от рассечения
	# воздуха горизонтально, при вертикальном падении его быть не должно.
	var flat_vel := Vector3(velocity.x, 0.0, velocity.z)
	var flat_speed: float = flat_vel.length()
	var active: bool = current_form == FormState.DISC and flat_speed > trail_min_speed
	_trail_left.emitting = active
	_trail_right.emitting = active
	if active:
		var t: float = clampf((flat_speed - trail_min_speed) / max(trail_full_speed - trail_min_speed, 0.01), 0.0, 1.0)
		# Материал общий на оба эмиттера — одно обновление красит сразу оба.
		_trail_material.initial_velocity_min = lerp(0.3, 2.0, t)
		_trail_material.initial_velocity_max = _trail_material.initial_velocity_min + 1.0

		# flat_speed > trail_min_speed здесь ГАРАНТИРОВАНО (условие active),
		# так что деление всегда безопасно — не может быть близко к нулю.
		_trail_surface_material.set_shader_parameter("wake_axis", flat_vel / flat_speed)


## Применяет набор текстур скина к материалу ядра. Можно вызывать когда
## угодно (не только при старте) — например, из будущего UI выбора скина.
## Текстуры, не заданные в конкретном skin (null), не трогаются — можно
## сделать "частичный" скин, который меняет только emission_mask, например.
func apply_skin(skin: PlayerSkin) -> void:
	if not _core_material or not skin:
		return
	if skin.albedo_texture:
		_core_material.set_shader_parameter("albedo_tex", skin.albedo_texture)
		if _distortion_material:
			_distortion_material.set_shader_parameter("albedo_tex", skin.albedo_texture)
	if skin.normal_texture:
		_core_material.set_shader_parameter("normal_tex", skin.normal_texture)
	if skin.emission_mask_texture:
		_core_material.set_shader_parameter("emission_mask_tex", skin.emission_mask_texture)
		if _distortion_material:
			_distortion_material.set_shader_parameter("emission_mask_tex", skin.emission_mask_texture)
	_core_material.set_shader_parameter("dormant_tint", skin.dormant_tint)
	if _distortion_material:
		_distortion_material.set_shader_parameter("glow_threshold", _core_material.get_shader_parameter("glow_threshold"))
		_distortion_material.set_shader_parameter("glow_softness", _core_material.get_shader_parameter("glow_softness"))
		_distortion_material.set_shader_parameter("glow_mask_contrast", _core_material.get_shader_parameter("glow_mask_contrast"))
	

func _setup_energy_material() -> void:
	var mat: Material = mesh_instance.get_active_material(0)
	if mat is ShaderMaterial:
		_core_material = mat
		# Явный приоритет ниже остальных прозрачных эффектов игрока — ядро
		# ВСЕГДА должно попасть в кадр раньше оболочки и шлейфа, иначе их
		# SCREEN_TEXTURE читает фон без диска и "стирает" его визуально
		# (это и был баг с исчезающим диском сквозь шлейф).
		_core_material.render_priority = -2
		if default_skin:
			apply_skin(default_skin)
	else:
		push_warning("Player: на MeshInstance3D шара не назначен ShaderMaterial с energy_core.gdshader — свечение ядра работать не будет, пока материал не заменён в редакторе (см. инструкцию).")


## Настоящий источник света, физически освещающий рельеф/объекты вокруг
## игрока — в отличие от EMISSION в шейдере (см. energy_core.gdshader),
## который красит только сам меш, и bloom в WorldEnvironment, который лишь
## постобработка экрана. Ни то ни другое не может осветить окружение на
## Mobile-рендерере (нет SDFGI/VoxelGI) — единственный способ реально
## подсветить траву/землю рядом с шаром — обычный Light3D.
##
## Висит на mesh_pivot (НЕ на squash_pivot/roll_pivot!) — та часть иерархии
## не деформируется squash/disc-сплющиванием, так что дальность света не
## "плющится" вместе с мешем.
func _setup_core_light() -> void:
	_core_light = OmniLight3D.new()
	_core_light.name = "CoreLight"
	
	_core_light.omni_range = core_light_range
	_core_light.light_energy = 0.0
	_core_light.visible = false
	_core_light.shadow_enabled = core_light_shadows_enabled
	mesh_pivot.add_child(_core_light)

## Оболочка искажения — раньше была ОТДЕЛЬНОЙ геометрией (своя SphereMesh
## "с нуля", без поворота ядра), из-за чего лучи света из трещин приходилось
## аналитически пересчитывать в UV-пространство ядра (не сработало надёжно,
## см. distortion_field.gdshader). Теперь оболочка использует ТОТ ЖЕ РЕСУРС
## SphereMesh и ТОТ ЖЕ ЛОКАЛЬНЫЙ TRANSFORM, что и mesh_instance ядра, и висит
## РЯДОМ С НИМ, тем же родителем (mesh_visual) — поэтому родительские
## трансформации (поворот меша к скорости и т.п.) применяются к обоим
## одинаково, и их UV гарантированно совпадают 1:1 без всякого пересчёта.
## "Раздутие" наружу (визуальный размер оболочки больше ядра) теперь делает
## сам шейдер вершинным сдвигом (VERTEX += NORMAL * shell_offset).
func _setup_distortion_shell() -> void:
	var shell := MeshInstance3D.new()
	shell.name = "DistortionShell"
	shell.mesh = mesh_instance.mesh              # тот же ресурс геометрии — гарантия совпадения UV
	shell.transform = mesh_instance.transform    # тот же локальный transform (включая поворот скина)
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_distortion_material = ShaderMaterial.new()
	_distortion_material.shader = DISTORTION_SHADER
	shell.material_override = _distortion_material
	# Между ядром (-2) и шлейфом (0) — так её собственный SCREEN_TEXTURE
	# тоже гарантированно видит уже отрисованное ядро под собой.
	_distortion_material.render_priority = -1

	if _core_material:
		_distortion_material.set_shader_parameter("albedo_tex", _core_material.get_shader_parameter("albedo_tex"))
		_distortion_material.set_shader_parameter("emission_mask_tex", _core_material.get_shader_parameter("emission_mask_tex"))
		_distortion_material.set_shader_parameter("glow_threshold", _core_material.get_shader_parameter("glow_threshold"))
		_distortion_material.set_shader_parameter("glow_softness", _core_material.get_shader_parameter("glow_softness"))
		_distortion_material.set_shader_parameter("glow_mask_contrast", _core_material.get_shader_parameter("glow_mask_contrast"))
	# Оболочка — сосед mesh_instance под тем же родителем (mesh_visual), как
	# и раньше по иерархии — но теперь с ЕГО ЖЕ mesh-ресурсом и transform'ом,
	# а не с независимой геометрией "с нуля".
	mesh_visual.add_child(shell)


func _update_energy(delta: float) -> void:
	var speed_ratio: float = clampf(velocity.length() / max(energy_speed_reference, 0.01), 0.0, 1.0)
	var charge_ratio: float = _get_visual_charge_ratio() * energy_charge_weight	
	var linear_energy: float = clampf(speed_ratio + charge_ratio, 0.0, 1.0)

	# Степенная кривая ПОВЕРХ линейной суммы скорости+заряда: energy_curve_power > 1
	# растягивает низкие/средние значения (свет разгорается медленно, плавно),
	# и только у самого потолка резко долетает до максимума — вместо равномерного
	# линейного роста, который ощущался как "слишком быстро выходит на максимум".
	var target_energy: float = pow(linear_energy, energy_curve_power)

	_energy_display = lerp(_energy_display, target_energy, clampf(energy_smoothing * delta, 0.0, 1.0))
	_pulse_value = maxf(_pulse_value - pulse_decay_rate * delta, 0.0)

	if _core_material:
		_core_material.set_shader_parameter("energy", _energy_display)

	if _distortion_material:
		_distortion_material.set_shader_parameter("energy", _energy_display)
		_distortion_material.set_shader_parameter("pulse", _pulse_value)

	var charging_held: bool = InputManager.is_impulse_charge_held()
	if _was_charging and not charging_held:
		_trigger_pulse(_last_charge_ramp)


func _trigger_pulse(strength: float) -> void:
	_pulse_value = maxf(_pulse_value, clampf(strength, 0.0, 1.0))


func get_charge_display() -> Dictionary:
	if current_form == FormState.DISC:
		# В форме диска та же кнопка управляет пикированием, а не магнетизмом
		# (_apply_magnetism для диска не вызывается) — это бинарное состояние,
		# без плавного ramp, поэтому полоса просто полностью заполнена/пуста.
		var diving: bool = InputManager.is_impulse_charge_held()
		return {
			"ratio": 1.0 if diving else 0.0,
			"label": "Пикирование: Вкл" if diving else "Пикирование: Выкл",
		}

	var ramp: float = get_magnetism_ramp()
	return {"ratio": ramp, "label": "Магнетизм: %d%%" % int(ramp * 100.0)}

func _update_visual_deform(delta: float) -> void:
	var speed = Vector3(velocity.x, 0.0, velocity.z).length()
	var accel = (speed - _prev_speed) / delta
	_prev_speed = speed

	var accel_ratio = clamp(accel / squash_accel_ref, 0.0, 1.0)
	var target_squash = pow(accel_ratio, 2.0) * squash_max_amount

	var rate = squash_rise_speed if target_squash > _squash_current else squash_decay_speed
	_squash_current = lerp(_squash_current, target_squash, 1.0 - exp(-rate * delta))

	var spring_accel = -impact_spring_stiffness * _spring_offset - impact_spring_damping * _spring_velocity
	_spring_velocity += spring_accel * delta
	_spring_offset = clamp(_spring_offset + _spring_velocity * delta, -impact_spring_max_offset, impact_spring_max_offset)

	var stretch = _squash_current + _spring_offset
	var forward_scale = 1.0 + stretch
	var side_scale = 1.0 - stretch * 0.6
	squash_pivot.scale = Vector3(forward_scale, side_scale, side_scale)
