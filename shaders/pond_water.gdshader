shader_type spatial;
render_mode blend_mix, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Вода пруда — сознательно БЕЗ hint_screen_texture (см. CLAUDE_INSTRUCTIONS.md,
// раздел "Известное ограничение рендера: SCREEN_TEXTURE на Mobile-рендерере" —
// задокументированные баги Godot 4 Forward Mobile с textureLod от экрана).
// Вместо рефракции — обычная альфа-прозрачность + процедурная рябь (без текстур,
// две наложенные синусоиды) и fresnel по краю. Дёшево и безопасно на мобилке.

uniform vec4 water_color_shallow : source_color = vec4(0.35, 0.55, 0.55, 0.75);
uniform vec4 water_color_deep : source_color = vec4(0.05, 0.15, 0.23, 0.92);
uniform float wave_speed : hint_range(0.0, 3.0) = 0.6;
uniform float wave_scale : hint_range(0.1, 5.0) = 1.4;
uniform float wave_height : hint_range(0.0, 0.3) = 0.05;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.12;
uniform float fresnel_power : hint_range(0.5, 6.0) = 3.0;
uniform float sparkle_strength : hint_range(0.0, 2.0) = 0.35;

float wave_h(vec3 pos, float t) {
	return sin(pos.x * wave_scale + t * wave_speed) * cos(pos.z * wave_scale * 0.8 - t * wave_speed * 0.7);
}

void vertex() {
	VERTEX.y += wave_h(VERTEX, TIME) * wave_height;
}

void fragment() {
	// Процедурная нормаль ряби через конечные разности функции высоты волны —
	// не зависит от плотности сетки меша (эффект в основном на глаз читается
	// через освещение, не через реальную геометрию, поэтому дешёвый плоский диск
	// в качестве меша пруда — это нормально, а не недоделка).
	float e = 0.35;
	float h_c = wave_h(VERTEX, TIME);
	float h_x = wave_h(VERTEX + vec3(e, 0.0, 0.0), TIME);
	float h_z = wave_h(VERTEX + vec3(0.0, 0.0, e), TIME);
	vec3 n = normalize(vec3(-(h_x - h_c) * wave_height, e, -(h_z - h_c) * wave_height));
	NORMAL = n;

	float fres = pow(clamp(1.0 - dot(NORMAL, VIEW), 0.0, 1.0), fresnel_power);
	vec3 col = mix(water_color_deep.rgb, water_color_shallow.rgb, fres);

	float sparkle = pow(clamp(h_c, 0.0, 1.0), 4.0) * sparkle_strength;

	ALBEDO = col;
	ROUGHNESS = roughness_value;
	SPECULAR = 0.6;
	ALPHA = mix(water_color_deep.a, water_color_shallow.a, fres);
	EMISSION = col * (fres * 0.12 + sparkle);
}
