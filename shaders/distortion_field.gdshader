shader_type spatial;
render_mode blend_mix, cull_back, unshaded, depth_draw_never, shadows_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float energy : hint_range(0.0, 1.0) = 0.0;
uniform float pulse : hint_range(0.0, 1.0) = 0.0;
uniform float distortion_strength : hint_range(0.0, 0.15) = 0.035;
uniform float noise_speed : hint_range(0.0, 5.0) = 1.4;
uniform float rim_power : hint_range(0.5, 6.0) = 2.5;

// --- Лучи света, вырывающиеся из трещин ядра наружу ---
// UV — родной, встроенный, геометрия идентична ядру (см. _setup_distortion_shell
// в player.gd — тот же MeshResource и transform, что и у ядра).
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D emission_mask_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float beam_strength : hint_range(0.0, 280.0) = 280.0;

// "Нашёл акцентный цвет — жарь его" — ТОТ ЖЕ принцип, что в energy_core.gdshader:
// лучи светятся ТОЛЬКО там, где сама текстура лавово-яркая (автоопределение по
// яркости пикселя), а не там, где вручную покрашена emission_mask. Значения
// этих трёх uniform'ов должны СОВПАДАТЬ с тем, что стоит на материале ядра —
// player.gd синхронизирует их автоматически при apply_skin()/старте, крутить
// вручную нужно только material ядра, оболочка подхватит сама.
uniform float glow_threshold : hint_range(0.0, 1.0) = 0.35;
uniform float glow_softness : hint_range(0.01, 0.5) = 0.12;
uniform float glow_mask_contrast : hint_range(1.0, 8.0) = 3.0;

// Оболочка раздувается наружу относительно родной геометрии ядра прямо в
// вершинном шейдере (VERTEX += NORMAL * shell_offset). ВАЖНО: дефолт был
// случайно оставлен на МАКСИМУМЕ диапазона (20) — это раздувало оболочку в
// гигантскую (20 юнитов!) сферу вокруг персонажа ПОСТОЯННО, во всех формах.
// player.gd никогда не переопределяет shell_offset программно, так что в игре
// реально использовался именно этот дефолт. Из-за динамического зума камеры
// (отъезжает при разгоне/падении) и roста energy на скорости — на падении
// в кадр попадал явный силуэт этого пузыря = "бесцветные волны на большом
// расстоянии", гаснущие при посадке (скорость падает, камера приближается).
// Разумное значение — лёгкое раздутие чуть больше самого ядра, не отдельная сфера.
uniform float shell_offset : hint_range(0.0, 0.10) = 0.05;

void vertex() {
	VERTEX += NORMAL * shell_offset;
}

void fragment() {
	float fres = pow(clamp(1.0 - dot(NORMAL, VIEW), 0.0, 1.0), rim_power);
	float strength = distortion_strength * (0.25 + energy * 0.75 + pulse);

	vec2 offset = vec2(
		sin(VERTEX.y * 9.0 + TIME * noise_speed + VERTEX.x * 3.0),
		cos(VERTEX.x * 9.0 - TIME * noise_speed * 0.8 + VERTEX.z * 3.0)
	) * strength * fres;

	vec3 distorted_bg = textureLod(screen_tex, SCREEN_UV + offset, 0.0).rgb;

	vec3 albedo_raw = texture(albedo_tex, UV).rgb;
	float mask = texture(emission_mask_tex, UV).r;

	// Автоопределение "горячих" (лавовых) пикселей — тот же расчёт, что в
	// energy_core.gdshader, чтобы лучи оболочки СОВПАДАЛИ по форме с реальным
	// свечением на ядре, а не жили своей отдельной жизнью по старой маске.
	float raw_luma = dot(albedo_raw, vec3(0.299, 0.587, 0.114));
	float hot_mask = smoothstep(glow_threshold - glow_softness, glow_threshold + glow_softness, raw_luma);
	float combined_mask = pow(clamp(hot_mask * mask, 0.0, 1.0), 1.0 / glow_mask_contrast);

	// Лучи видны ТОЛЬКО там, где реально лава (combined_mask), пропорционально
	// energy — в покое beam=0 полностью, ядро остывшее. Цвет — из самой
	// текстуры (albedo_raw), не искусственный tint.
	float beam = combined_mask * energy * beam_strength * (0.7 + 0.3 * pulse);
	vec3 beam_emission = albedo_raw * beam;

	// Общее "марево" по краю оболочки (fresnel-подсветка силуэта) — тоже цвет
	// текстуры, не отдельный пресет-tint, чтобы аура читалась как та же лава,
	// а не случайный посторонний оттенок.
	vec3 rim_glow = albedo_raw * fres * (energy * 0.35 + pulse * 1.0) * combined_mask;

	ALBEDO = distorted_bg;
	EMISSION = rim_glow + beam_emission;
	ALPHA = clamp(fres * (0.2 + energy * 0.45 + pulse * 0.8) + combined_mask * energy * 0.6, 0.0, 1.0);
}