shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Один физический набор текстур на все 4 "роли" — вариативность между уровнями
// даётся тонировкой/UV-масштабом/множителями, а не разными картинками.
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D roughness_mask_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D specular_mask_tex : filter_linear_mipmap, repeat_enable;

// Базовые физические параметры — как было в StandardMaterial3D (Roughness/
// Specular умножаются на синий канал соответствующей маски, как настроено
// в исходном terrain_sand_rocks.tres).
uniform float metallic_value : hint_range(0.0, 1.0) = 1.0;
uniform float specular_value : hint_range(0.0, 1.0) = 1.0;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.28;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;

// Веса приходят из VERTEX COLOR, посчитанного в meadow_biome.gd:
// R = низина, G = равнина, B = возвышенность, A = порода на уклоне.
// Тонировка на каждый уровень — тот же принцип, что раньше был один общий
// Albedo->Color (0.83, 0.74, 1.0), просто теперь их 4 и они смешиваются.
uniform vec4 tint_lowland : source_color = vec4(0.55, 0.5, 0.55, 1.0);
uniform vec4 tint_plain : source_color = vec4(0.83, 0.74, 1.0, 1.0);
uniform vec4 tint_highland : source_color = vec4(0.92, 0.9, 0.95, 1.0);
uniform vec4 tint_slope : source_color = vec4(0.4, 0.38, 0.35, 1.0);

uniform float uv_scale_lowland : hint_range(0.01, 2.0) = 0.15;
uniform float uv_scale_plain : hint_range(0.01, 2.0) = 0.15;
uniform float uv_scale_highland : hint_range(0.01, 2.0) = 0.18;
uniform float uv_scale_slope : hint_range(0.01, 2.0) = 0.25;

uniform float roughness_mult_lowland : hint_range(0.0, 3.0) = 1.3;
uniform float roughness_mult_plain : hint_range(0.0, 3.0) = 1.0;
uniform float roughness_mult_highland : hint_range(0.0, 3.0) = 0.8;
uniform float roughness_mult_slope : hint_range(0.0, 3.0) = 1.0;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Обычный триплан: смешивает проекции по трём осям весами из |нормали|.
vec4 triplanar_sample(sampler2D tex, vec3 pos, vec3 blend_weights, float scale) {
	vec2 uv_x = pos.zy * scale;
	vec2 uv_y = pos.xz * scale;
	vec2 uv_z = pos.xy * scale;
	vec4 cx = texture(tex, uv_x);
	vec4 cy = texture(tex, uv_y);
	vec4 cz = texture(tex, uv_z);
	return cx * blend_weights.x + cy * blend_weights.y + cz * blend_weights.z;
}

void fragment() {
	vec4 w = COLOR; // r=низина g=равнина b=возвышенность a=порода(уклон)

	vec3 n = abs(normalize(world_normal));
	n = n / max(n.x + n.y + n.z, 0.0001);

	// Единый смешанный UV-масштаб — избегаем сэмплинга каждой текстуры 4 раза,
	// это тот же самый один триплан-проход, что и раньше, просто с "плавающим"
	// масштабом вместо константы.
	float blended_scale = w.r * uv_scale_lowland + w.g * uv_scale_plain
		+ w.b * uv_scale_highland + w.a * uv_scale_slope;

	vec4 albedo_sample = triplanar_sample(albedo_tex, world_pos, n, blended_scale);
	vec4 rough_sample = triplanar_sample(roughness_mask_tex, world_pos, n, blended_scale);
	vec4 spec_sample = triplanar_sample(specular_mask_tex, world_pos, n, blended_scale);
	vec3 normal_sample = triplanar_sample(normal_tex, world_pos, n, blended_scale).rgb;

	vec3 tint = w.r * tint_lowland.rgb + w.g * tint_plain.rgb
		+ w.b * tint_highland.rgb + w.a * tint_slope.rgb;
	float roughness_mult = w.r * roughness_mult_lowland + w.g * roughness_mult_plain
		+ w.b * roughness_mult_highland + w.a * roughness_mult_slope;

	ALBEDO = albedo_sample.rgb * tint;
	METALLIC = metallic_value;
	SPECULAR = specular_value * spec_sample.b;
	ROUGHNESS = clamp(roughness_value * rough_sample.b * roughness_mult, 0.0, 1.0);
	NORMAL_MAP = normal_sample;
	NORMAL_MAP_DEPTH = normal_strength;
}
