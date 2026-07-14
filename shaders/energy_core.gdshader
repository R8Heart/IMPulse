shader_type spatial;
// depth_prepass_alpha (было раньше) пишет глубину УСЛОВНО, по ALPHA_SCISSOR_THRESHOLD —
// не гарантирует запись в буфер глубины настолько надёжно, как depth_draw_always.
// Похоже, это и есть причина бага "игрок исчезает под водой/другими прозрачными
// поверхностями, даже когда физически ближе к камере": материал ядра прозрачный
// (ALPHA=fade_alpha, для фейда камеры вплотную), и без гарантированной записи
// глубины другие прозрачные материалы (вода — pond_water.gdshader, тоже
// blend_mix), отрисованные ПОСЛЕ (render_priority=-2 у ядра меньше, чем 0 у
// воды — рисуется раньше), не могут корректно проверить, что игрок ближе к
// камере, и просто закрашивают его сверху. Тот же класс проблемы уже был учтён
// для террейна (см. fade_material.depth_draw_mode = DEPTH_DRAW_ALWAYS в
// meadow_biome.gd) — здесь применяем то же решение. Побочный эффект: пока
// камера почти вплотную к игроку (fade_alpha→0), глубина всё равно пишется,
// как будто он непрозрачен — узкий случай, которым можно пренебречь.
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D emission_mask_tex : source_color, filter_linear_mipmap, repeat_enable;

uniform float contrast : hint_range(0.5, 2.5) = 1.35;
uniform float saturation_boost : hint_range(0.0, 2.0) = 1.25;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.55;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;

uniform float energy : hint_range(0.0, 1.0) = 0.0;
uniform float base_glow : hint_range(0.0, 2.0) = 0.04;
uniform float max_glow : hint_range(0.0, 30.0) = 6.0;
uniform float pulse_speed : hint_range(0.0, 10.0) = 2.2;

// Цвет "потухших" энергетических трещин в состоянии покоя (energy = 0).
uniform vec4 dormant_tint : source_color = vec4(0.06, 0.05, 0.05, 1.0);
uniform float dormant_darken_amount : hint_range(0.0, 1.0) = 0.9;

// "Нашёл акцентный цвет — жарь его": свечение НЕ красится в отдельный
// заданный тон — оно берёт ЦВЕТ ПРЯМО ИЗ ТЕКСТУРЫ (albedo_raw). Лавово-
// красный пиксель светится красным, чёрный запёкшийся — не светится вообще.
// glow_threshold отделяет "горячие" (яркие/акцентные) пиксели от "холодных"
// (тёмных/чёрных) по яркости самого пикселя — порог, а не ручная покраска.
uniform float glow_threshold : hint_range(0.0, 1.0) = 0.35;   // яркость (luma) albedo, ВЫШЕ которой пиксель считается "лавой" и должен светиться
uniform float glow_softness : hint_range(0.01, 0.5) = 0.12;    // ширина мягкого перехода вокруг порога — меньше = резче граница лава/запёкшееся
uniform float glow_mask_contrast : hint_range(1.0, 8.0) = 3.0; // доп. контраст поверх порога — выше = ещё резче отсекает полутона

uniform float rim_power : hint_range(0.5, 8.0) = 3.5;
uniform float rim_strength : hint_range(0.0, 2.0) = 0.35;

uniform float fade_alpha : hint_range(0.0, 1.0) = 1.0;

vec3 apply_contrast_saturation(vec3 col) {
	col = (col - 0.5) * contrast + 0.5;
	float luma = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(luma), col, saturation_boost);
	return clamp(col, 0.0, 1.0);
}

void fragment() {
	float mask = texture(emission_mask_tex, UV).r;

	vec3 albedo_raw = texture(albedo_tex, UV).rgb;
	vec3 albedo = apply_contrast_saturation(albedo_raw);

	// Автоопределение "горячих" пикселей по их СОБСТВЕННОЙ яркости (лава —
	// светлая/насыщенная, запёкшийся чёрный — тёмный). Работает прямо на
	// albedo_raw, до контраста/сатурации — это чистое исходное значение цвета.
	float raw_luma = dot(albedo_raw, vec3(0.299, 0.587, 0.114));
	float hot_mask = smoothstep(glow_threshold - glow_softness, glow_threshold + glow_softness, raw_luma);

	// emission_mask_tex — опциональный ДОПОЛНИТЕЛЬНЫЙ художественный контроль
	// (если конкретный скин красит маску вручную для точечной доводки), не
	// замена автоопределению — перемножается с hot_mask. Если маска не
	// покрашена и осталась белой по умолчанию — ни на что не влияет.
	float combined_mask = pow(clamp(hot_mask * mask, 0.0, 1.0), 1.0 / glow_mask_contrast);

	// Только область "горячих" пикселей темнеет в покое — холодный/чёрный
	// корпус не трогаем вообще, он должен выглядеть одинаково на любой скорости.
	vec3 dormant_albedo = mix(albedo, dormant_tint.rgb, combined_mask * dormant_darken_amount);
	albedo = mix(dormant_albedo, albedo, energy);
	ALBEDO = albedo;

	vec3 n = texture(normal_tex, UV).rgb;
	NORMAL_MAP = n;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = roughness_value;
	METALLIC = 0.05;

	float pulse = 0.5 + 0.5 * sin(TIME * pulse_speed + combined_mask * 6.2831);
	float glow_strength = mix(base_glow, max_glow, energy) * mix(0.8, 1.0, pulse);

	// Свечение — ЦВЕТ САМОЙ ТЕКСТУРЫ (albedo_raw), не искусственный тон:
	// лава светится своим лавовым красным, а не заданным снаружи цветом.
	vec3 emission_color = albedo_raw * combined_mask;

	float fresnel = pow(clamp(1.0 - dot(NORMAL, VIEW), 0.0, 1.0), rim_power);
	vec3 rim = albedo_raw * fresnel * rim_strength * energy * combined_mask;

	EMISSION = emission_color * glow_strength + rim;
	ALPHA = fade_alpha;
}