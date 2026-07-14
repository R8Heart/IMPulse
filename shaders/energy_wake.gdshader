shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float distortion_strength : hint_range(0.0, 0.2) = 0.05;
uniform float noise_speed : hint_range(0.0, 6.0) = 2.0;
uniform vec4 tint : source_color = vec4(0.85, 0.9, 0.95, 1.0);

// Направление полёта диска в мировых координатах (горизонтальная скорость,
// нормализованная). Обновляется из player.gd каждый кадр в _update_disc_trail().
// Это ОСЬ билборда — квад крутится вокруг неё к камере, а не разворачивается
// на камеру целиком. Благодаря этому "право/лево" квада (UV.x) — это всегда
// настоящее право/лево диска, а не право/лево экрана, и волна не "съезжает"
// при повороте камеры вокруг игрока.
uniform vec3 wake_axis = vec3(0.0, 0.0, 1.0);

// Билборд вокруг одной оси (как флаг/лента), а не полный разворот на камеру.
// MODEL_MATRIX[3] — мировая позиция частицы, INV_VIEW_MATRIX[3] — мировая
// позиция камеры (стандартный способ достать её из вьюпорта в spatial-шейдере).
void vertex() {
	vec3 scale = vec3(
		length(MODEL_MATRIX[0].xyz),
		length(MODEL_MATRIX[1].xyz),
		length(MODEL_MATRIX[2].xyz)
	);

	vec3 axis = normalize(wake_axis);
	vec3 cam_pos = INV_VIEW_MATRIX[3].xyz;
	vec3 to_cam = cam_pos - MODEL_MATRIX[3].xyz;

	// Проекция направления на камеру в плоскость, перпендикулярную оси —
	// именно вокруг axis мы разворачиваемся, а не полностью на камеру.
	vec3 to_cam_flat = to_cam - axis * dot(to_cam, axis);
	float flat_len = length(to_cam_flat);
	// Защита от вырожденного случая (камера почти строго вдоль оси движения) —
	// тогда просто берём любой вектор, перпендикулярный оси.
	vec3 view_flat = flat_len > 0.001
		? to_cam_flat / flat_len
		: normalize(cross(axis, vec3(0.0, 1.0, 0.0) + vec3(0.0001, 0.0, 0.0)));

	vec3 right = normalize(cross(axis, view_flat));

	mat4 billboard_model = mat4(
		vec4(right * scale.x, 0.0),
		vec4(view_flat * scale.y, 0.0),
		vec4(axis * scale.z, 0.0),
		MODEL_MATRIX[3]
	);

	MODELVIEW_MATRIX = VIEW_MATRIX * billboard_model;
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float dist = length(uv);

	// Мягкая круглая маска — плавное затухание к краю квада, без резких швов
	// между соседними частицами.
	float mask = pow(clamp(1.0 - dist, 0.0, 1.0), 2.6) * COLOR.a;
	float seed = COLOR.r * 13.0;

	// uv.x теперь — настоящее "влево/вправо" от диска (см. vertex()).
	// Волна расходится от центральной оси в обе стороны, а не ползёт снизу
	// вверх: фаза зависит от |uv.x| (расстояние от оси), а знак offset
	// зависит от стороны (sign(uv.x)) — так волна "обтекает" диск по бокам,
	// как воздух вокруг крыла.
	float lateral = uv.x;
	float wave = sin(abs(lateral) * 6.0 - TIME * noise_speed * 2.0 + seed);

	vec2 offset = vec2(
		wave * sign(lateral),
		wave * 0.35
	) * distortion_strength * mask;

	vec3 distorted_bg = textureLod(screen_tex, SCREEN_UV + offset, 0.0).rgb;

	ALBEDO = distorted_bg;
	// Эмиссия почти на нуле и нейтральный tint — эффект читается как чистое
	// искажение фона (линза), а не цветное пятно.
	EMISSION = tint.rgb * mask * 0.02;
	ALPHA = mask * 0.55;
}
