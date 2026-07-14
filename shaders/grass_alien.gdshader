shader_type spatial;
// Раньше был blend_mix + ALPHA=1.0 в fragment() — шейдер НИКОГДА реально не
// был прозрачным (ALPHA константа), но одно наличие blend_mix+записи в ALPHA
// заставляло Godot класть его в дорогой прозрачный проход (без early-Z,
// с сортировкой) вместо дешёвого opaque — при миллионах травинок в кадре
// (см. CLAUDE.md, разбор perf_logger) это заметная часть нагрузки. Убрано
// вместе с ALPHA=1.0 ниже — трава визуально не меняется, но идёт по opaque.
render_mode cull_disabled, unshaded, shadows_disabled;

uniform float blade_height : hint_range(0.05, 2.0) = 0.4;

uniform vec4 base_color : source_color = vec4(0.02, 0.05, 0.055, 1.0);
uniform vec4 tip_glow_color : source_color = vec4(0.15, 0.85, 0.78, 1.0);
uniform float glow_strength : hint_range(0.0, 8.0) = 2.5;
uniform float glow_curve : hint_range(0.5, 4.0) = 2.2;

uniform vec4 gloss_color : source_color = vec4(0.85, 0.95, 1.0, 1.0);
uniform float gloss_power : hint_range(1.0, 64.0) = 24.0;
uniform float gloss_strength : hint_range(0.0, 4.0) = 1.3;
uniform float gloss_focus : hint_range(0.5, 6.0) = 3.0;

// --- Ветер: две гармоники для органичного покачивания ---
uniform float wind_strength : hint_range(0.0, 0.5) = 0.10;
uniform float wind_speed : hint_range(0.0, 5.0) = 1.4;
uniform float wind_turbulence : hint_range(0.0, 1.0) = 0.35; // вторая гармоника — "дрожание"

// --- Физический толчок ---
uniform float interaction_radius : hint_range(0.1, 6.0) = 1.4;
uniform float push_strength : hint_range(0.0, 3.0) = 0.75;

// --- Светящийся шлейф касания ---
uniform vec4 touch_glow_color : source_color = vec4(0.75, 0.95, 1.0, 1.0);
uniform float touch_glow_strength : hint_range(0.0, 30.0) = 22.0;
uniform float touch_flicker_speed : hint_range(0.0, 40.0) = 8.0;
uniform float touch_albedo_tint : hint_range(0.0, 1.0) = 0.55;

// --- Волна свечения по стеблю при касании ---
uniform float touch_wave_speed : hint_range(0.0, 10.0) = 3.5; // скорость волны вверх по стеблю
uniform float touch_wave_sharpness : hint_range(1.0, 8.0) = 3.0; // резкость фронта волны

// GRASS_TRAIL_LENGTH в meadow_biome.gd ДОЛЖЕН совпадать (20)
uniform vec3 trail_positions[20];
uniform float trail_ages[20];
uniform float trail_lifetime : hint_range(0.5, 10.0) = 3.5;
uniform float trail_radius : hint_range(0.5, 8.0) = 2.5;

varying float height_t;
varying float touch_factor;
varying float blade_phase;
varying vec3 blade_normal;

void vertex() {
	height_t = clamp(VERTEX.y / max(blade_height, 0.001), 0.0, 1.0);

	vec3 world_base = MODEL_MATRIX[3].xyz;
	blade_phase = world_base.x * 0.6 + world_base.z * 0.6;

	float bend_weight = height_t * height_t * (3.0 - 2.0 * height_t);

	// Двойная гармоника ветра: основная волна + высокочастотное дрожание
	float wind_main = sin(TIME * wind_speed + blade_phase) * wind_strength;
	float wind_turb = sin(TIME * wind_speed * 2.7 + blade_phase * 1.9 + 0.8) * wind_strength * wind_turbulence;
	float wind_z    = cos(TIME * wind_speed * 0.8 + blade_phase * 0.7) * wind_strength * 0.4;
	VERTEX.x += (wind_main + wind_turb) * bend_weight;
	VERTEX.z += wind_z * bend_weight;

	// Физический толчок — дуговой изгиб от основания стебля.
// push_dir — горизонтальный вектор ОТ игрока, в мировом пространстве.
// Вместо параллельного сдвига считаем угол наклона через sin/cos:
// верхушка описывает дугу, а не едет прямолинейно.
vec3 to_blade_now = world_base - trail_positions[0];
float dist_now = length(vec2(to_blade_now.x, to_blade_now.z));
float proximity_now = smoothstep(interaction_radius, 0.0, dist_now);
float lean_angle = proximity_now * push_strength * 1.2; // угол наклона в радианах (макс ~1.2 рад ≈ 70°)

if (lean_angle > 0.001) {
    // Горизонтальное направление толчка (от игрока)
    vec2 push_xz = vec2(to_blade_now.x, to_blade_now.z) / max(dist_now, 0.001);

    // Дуговое смещение: горизонталь растёт как sin(angle)*height_t,
    // вертикаль укорачивается как (cos(angle)-1)*height_t —
    // стебель "ложится", а не вытягивается
    float arc_xz = sin(lean_angle * bend_weight) * VERTEX.y;
    float arc_y  = (cos(lean_angle * bend_weight) - 1.0) * VERTEX.y;

    mat3 model3 = mat3(MODEL_MATRIX);
    vec3 local_push = normalize(transpose(model3) * vec3(push_xz.x, 0.0, push_xz.y));
    VERTEX += local_push * arc_xz;
    VERTEX.y += arc_y;
}

	// Шлейф — максимум по всем точкам следа. Результат одинаков для всех 60
	// вершин одной травинки (зависит только от world_base, не от VERTEX) —
	// вершинный шейдер не умеет посчитать это один раз на инстанс, GPU всё
	// равно выполнит цикл на каждой вершине. Но большая часть травы в кадре
	// физически ДАЛЕКО от недавнего пути игрока (dальность видимости травы
	// 90-105м, а весь буфер следа из 20 точек с интервалом записи 0.05с
	// покрывает от силы несколько десятков метров вокруг ТЕКУЩЕЙ позиции) —
	// дешёвая проверка по dist до САМОЙ СВЕЖЕЙ точки (trail_positions[0])
	// отсекает цикл целиком для такой травы. 40.0 — запас с большим
	// избытком (даже на максимальной скорости диска буфер не "размазывается"
	// настолько далеко от текущей позиции), чтобы не отрезать реальный шлейф.
	float trail_glow = 0.0;
	if (distance(world_base, trail_positions[0]) < trail_radius + 40.0) {
		for (int i = 0; i < 20; i++) {
			float d = distance(world_base, trail_positions[i]);
			float spatial = smoothstep(trail_radius, 0.0, d);
			float temporal = clamp(1.0 - trail_ages[i] / max(trail_lifetime, 0.01), 0.0, 1.0);
			trail_glow = max(trail_glow, spatial * temporal);
		}
	}
	touch_factor = trail_glow;

	blade_normal = NORMAL;
}

void fragment() {
	vec3 col = mix(base_color.rgb, tip_glow_color.rgb, pow(height_t, glow_curve));

	vec3 N = normalize(blade_normal);
	vec3 V = normalize(VIEW);
	vec3 fake_light_dir = normalize(vec3(0.35, 0.9, 0.3));
	vec3 half_vec = normalize(fake_light_dir + V);
	float spec = pow(clamp(dot(N, half_vec), 0.0, 1.0), gloss_power);
	float tip_focus = pow(height_t, gloss_focus);
	vec3 gloss = gloss_color.rgb * spec * tip_focus * gloss_strength;

	// Мерцание: более медленное, органичное
	float flicker = 0.5 + 0.5 * sin(TIME * touch_flicker_speed + blade_phase * 5.0)
		* sin(TIME * touch_flicker_speed * 0.63 + blade_phase * 2.1);

	// Волна свечения вверх по стеблю: фронт движется от земли к кончику
	// и зависит от возраста самой свежей точки касания
	float wave_phase = clamp(trail_ages[0] * touch_wave_speed, 0.0, 1.5);
	float wave_front = clamp(wave_phase - height_t, 0.0, 1.0); // 1 — если волна уже прошла этот ярус
	float wave_band  = pow(smoothstep(0.0, 1.0, wave_front), touch_wave_sharpness) * touch_factor;

	float touch_amount = touch_factor * (0.55 + 0.45 * flicker);
	// Суммируем: базовый шлейф + волна (она ярче и концентрированнее)
	float glow_total = touch_amount + wave_band * 1.4;

	vec3 touched_col = mix(col, touch_glow_color.rgb, clamp(glow_total * touch_albedo_tint, 0.0, 1.0));

	ALBEDO = touched_col;
	EMISSION = tip_glow_color.rgb * pow(height_t, glow_curve + 0.6) * glow_strength
		+ gloss
		+ touch_glow_color.rgb * glow_total * touch_glow_strength;
}