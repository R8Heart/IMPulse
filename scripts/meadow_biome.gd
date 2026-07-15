@tool
extends Node3D
class_name MeadowBiome

## Чанковый стриминг луга (Ultra-Optimized + Anti-Stutter).
##
## НОВОЕ В ЭТОЙ ВЕРСИИ (борьба с фризами/провалами при высокой скорости):
## 1. АНАЛИТИЧЕСКИЙ СТРАХОВОЧНЫЙ ПОЛ — не зависит от того, успел ли чанк собраться.
##    Использует ту же чистую функцию высоты, что и генерация, поэтому знает
##    "правильную" высоту рельефа В ЛЮБОЙ точке мира мгновенно, без ожидания меша.
## 2. ПРОПСЫ ЧЕРЕЗ MultiMesh вместо узла на каждый камень/дерево — раньше сборка
##    "тяжёлого" чанка (много пропсов) создавала десятки Node3D/MeshInstance3D
##    за один кадр это и было главным источником фризов на сборке.
## 3. ПЛАВНОЕ ПОЯВЛЕНИЕ — терраин/камни/деревья фейдятся дизерингом
##    (transparency, не двигает/не масштабирует модель), трава "прорастает"
##    по масштабу — за fade_in_duration/content_fade_in_duration секунд,
##    вместо мгновенного попа геометрии.
## 4. АВТОТУМАН — привязан к текущей эффективной дальности прогрузки, скрывает
##    границу, где чанки ещё не готовы, вместо чёткого "конца мира".
## 5. АДАПТИВНЫЙ СТРИМИНГ — эффективная дальность и приоритет очереди растут
##    вместе со скоростью игрока и смещаются в сторону движения.
## 6. КОНТЕНТ ЧАНКА ПО КАДРАМ — пропсы/деревья/коллизия-пропсов/трава одного
##    чанка не строятся все разом за один вызов, а разносятся маленькими
##    шагами по нескольким кадрам (см. _content_queue/_process_content_queue) —
##    в плотных лесных/каменистых чанках раньше это давало один фриз до ~100мс
##    вместо нескольких маленьких. Прореживание камней/деревьев по дистанции
##    (prop_thin_*) — та же идея, что уже была у травы, снижает и суммарную
##    плотность контента в дальних чанках.

@export_group("Стриминг мира")
@export var player_path: NodePath = ^"../Player"
@export var chunk_size: float = 64.0
@export var world_extent: float = 2500.0   # половина стороны мира (2500 → мир 5000×5000)
@export var render_distance: int = 4          # базовый радиус видимых/загруженных чанков
@export var keep_margin: int = 1              # гистерезис — выгружаем только дальше эфф. дальности+keep_margin
@export var max_concurrent_jobs: int = 4      # сколько фоновых потоков реально считают одновременно
@export var max_assembles_per_frame: int = 1  # сколько готовых чанков собираем в сцену за один кадр — снижено с 3, см. CLAUDE.md про фризы 250+ мс при пачке сборок
## Террейн+коллизия чанка собираются здесь же, сразу (дёшево, см. CLAUDE.md —
## после ухода от дублирования материала это доли мс). Но пропсы/деревья/
## коллизия-пропсов/трава ("контент") — отдельная очередь, разнесённая по
## кадрам маленькими шагами (см. _content_queue/_process_content_queue), а не
## строятся все разом в _assemble_chunk_in_main_thread — в плотных лесных/
## каменистых чанках это раньше давало один огромный фриз (до ~100мс на
## телефоне) вместо нескольких маленьких, размазанных по кадрам.
@export var max_content_steps_per_frame: int = 2
@export var resolution: float = 2.0   # полная детализация — применяется только к ближним чанкам, см. LOD ниже

@export_group("LOD терраина по дистанции (визуальный меш, коллизия — всегда полная)")
@export var terrain_lod_enabled: bool = true
@export var terrain_lod_near_chunks: int = 1     # дальность (в чанках) с ПОЛНЫМ resolution
@export var terrain_lod_mid_chunks: int = 2       # дальность с resolution * lod_mid_factor
@export var terrain_lod_mid_factor: float = 0.5
@export var terrain_lod_far_factor: float = 0.25  # всё, что дальше terrain_lod_mid_chunks

@export_group("Уклон-based окраска terrain")
@export var slope_coloring_enabled: bool = true
@export var slope_rock_color: Color = Color(0.4, 0.38, 0.35)
@export var slope_flat_threshold: float = 0.92   # normal.y выше этого — считается плоским (полностью цвет по высоте)
@export var slope_steep_threshold: float = 0.72  # normal.y ниже этого — считается склоном (полностью slope_rock_color)

@export_group("Предиктивная загрузка (по скорости игрока)")
@export var lookahead_enabled: bool = true
@export var lookahead_seconds: float = 2.5   # на сколько секунд вперёд прогнозируем позицию
@export var streaming_update_interval: float = 0.2   # как часто пересчитываем очередь

@export_group("Адаптивная дальность по скорости (новое)")
@export var speed_boost_threshold: float = 10.0        # м/с, после которой дальность начинает расти
@export var speed_render_distance_per_ms: float = 0.15 # доп. чанков дальности на каждый м/с сверх порога
@export var max_render_distance_boost: int = 1          # потолок добавки к базовой дальности — снижено с 3: при render_distance=2 буст +3 почти утраивал радиус (и в ~6 раз — площадь/число чанков/draw calls) именно на скорости, когда меньше всего запаса FPS
@export var direction_priority_weight: float = 1.5      # насколько сильно чанки по курсу движения "кажутся ближе" в очереди

@export_group("Страховочный пол (анти-провал)")
@export var safety_floor_enabled: bool = true
@export var safety_floor_margin: float = 0.6   # м — насколько ниже аналитической высоты допустимо провиснуть, прежде чем скорректировать

@export_group("Плавное появление")
@export var fade_in_duration: float = 0.45   # террейн (большая сплошная поверхность — заметно даже за короткое время)
## Отдельная, более длинная длительность для пропсов/деревьев/травы — на
## маленьком дискретном объекте 0.45с почти незаметны глазу (в отличие от
## огромной поверхности террейна, где та же длительность хорошо видна),
## особенно с учётом того, что сборка контента теперь размазана по кадрам
## (см. _content_queue) и объект может появиться уже вне первого внимания
## игрока. Дольше — заметнее, что это именно плавное появление, а не попап.
@export var content_fade_in_duration: float = 1.1
@export var prop_grow_start_scale: float = 0.05  # с какого масштаба "прорастает" трава (единственное, что теперь растёт по scale — камни/деревья фейдятся transparency, см. _fading_chunks)

@export_group("Автотуман (скрывает границу прогрузки)")
@export var enable_auto_fog: bool = true
@export var fog_color: Color = Color(0.78, 0.66, 0.48)
## История: было 0.78 → жалоба "мир кажется маленьким" → поднято до 0.92
## (уже, а не 0.78) в попытке начать туман позже. Это была ОШИБКА: fog_depth_end
## не менялся, поэтому подъём fog_start_fraction к 1.0 не убрал "стену", а
## СЖАЛ зону перехода (было ~28м на 0.78, стало ~10м на 0.92) — туман стал
## гуще нарастать на КОРОТКОМ участке, отсюда жалоба "вакуум видимости"/
## резкая стена. Возвращено к более широкой зоне перехода — реальный рычаг
## против "стены" не ширина/положение перехода, а fog_density (см. ниже,
## настраивается на ресурсе Environment в сцене, не здесь).
@export var fog_start_fraction: float = 0.7

@export_group("Отладка")
@export var debug_logging: bool = false
@export var world_seed: int = 0:
	set(v):
		world_seed = v
		_dirty = true
@export var base_noise: FastNoiseLite:
	set(v):
		base_noise = v
		_dirty = true
@export var micro_noise: FastNoiseLite:
	set(v):
		micro_noise = v
		_dirty = true
@export var forest_noise: FastNoiseLite:
	set(v):
		forest_noise = v
		_dirty = true

@export_group("Настройки холмов и прудов")
## Раньше были фиксированные абсолютные числа (num_hills=15, num_ponds=8),
## подобранные ещё под маленькую тестовую карту. На полном мире 5000×5000
## (25 км²) это давало километровые пустые плоские перегоны между холмами —
## "мир огромный, контента ничтожно мало". Плотность на км² вместо
## абсолютного числа — масштабируется сама, если world_extent вырастет
## (см. план "новые биомы" в приоритетах), не нужно будет вручную поднимать
## константы снова при следующем расширении мира.
@export var hill_density_per_km2: float = 4.5
@export var pond_density_per_km2: float = 1.4
@export var hill_noise_amp: float = 15.0
@export var pond_noise_amp: float = 12.0
## Совмещение объектов: доля прудов, которые сперва пытаются встать в
## впадину между двумя близкими холмами вместо чисто случайной точки.
@export var pond_saddle_bias_chance: float = 0.5
@export var pond_saddle_search_attempts: int = 6

@export_group("Пропсы (камни/деревья) — детерминированная сетка")
@export var prop_cell_size: float = 16.0
@export var tree_chance: float = 0.2
@export_group("Лесные массивы")
## Порог/мягкость маски леса (по forest_noise, диапазон шума -1..1) — НИЖЕ
## порога снаружи маски используется редкий tree_chance (одиночные деревья,
## как раньше), ВЫШЕ — forest_tree_chance (плотный массив). Мягкость задаёт
## ширину переходной зоны опушки, не резкую границу "стена леса".
@export var forest_mask_threshold: float = -0.05
@export var forest_mask_softness: float = 0.25
@export var forest_tree_chance: float = 0.85
## Частота forest_noise ЗАДАЁТСЯ КОДОМ (см. _initialize_generator_data), а не
## настройками самого ресурса в инспекторе — так гарантированно получаются
## НЕМНОГО, но КРУПНЫХ лесных пятна на весь мир, а не много мелких клякс,
## независимо от того, какой FastNoiseLite назначен в forest_noise.
@export var forest_patch_frequency: float = 0.0016
## Внутри леса на одну "занятую" ячейку спавнится не одно дерево, а целая
## группа (то же самое решение, что уже работает у камней-семей) — иначе
## максимум плотности физически ограничен 1 деревом на 16×16м ячейку, а
## это слишком редко для "настоящего лесного массива".
@export var tree_forest_cluster_min: int = 2
@export var tree_forest_cluster_max: int = 5
@export var tree_forest_cluster_spread: float = 6.0   # м — разброс деревьев кластера вокруг ячейки
## Совмещение объектов: у берега пруда лес спавнится даже вне своего
## низкочастотного пятна (forest_noise) — "прибрежная роща" вокруг воды.
@export var forest_water_attraction_radius: float = 45.0
@export var safe_zone_radius: float = 14.0   # ничего не спавним у мировой точки (0,0) — старт игры
@export var prop_visibility_end: float = 110.0     # дальность, на которой пропсы полностью исчезают (дизеринг-фейд движка)
@export var prop_visibility_margin: float = 20.0   # ширина зоны дизеринг-фейда перед этим
## Деревья раньше рендерились БЕЗ отсечения по дистанции вообще (visibility_end=0.0
## в _build_trees_container — см. историю бага "деревья телепортируются"), то
## есть на любой дальности стриминга (при бусте скорости — до ~190м). При этом
## fog_density=1.0 в сцене УЖЕ полностью скрывает всё дальше ~128м (базовый
## fog_depth_end = render_distance*chunk_size) — деревья за туманом рендерились
## (и отбрасывали тени) совершенно впустую. 130/25 подобраны БЛИЗКО к базовому
## фейду тумана, чтобы дизеринг-угасание деревьев было незаметно на фоне уже
## непрозрачного тумана, а не давало собственный видимый "попап".
@export var tree_visibility_end: float = 130.0
@export var tree_visibility_margin: float = 25.0

@export_group("Камни — кластерный спавн")
## Камни больше НЕ бросаются независимо в каждой 16м-ячейке (это давало
## "ленивую кашу" — равномерную мелкую россыпь). Вместо этого решение
## принимается на укрупнённой макро-ячейке (prop_cell_size * 3 = 48м):
## пусто / одиночный камень / семья из нескольких камней вокруг общего центра.
@export var rock_cluster_empty_chance: float = 0.28
@export var rock_cluster_single_chance: float = 0.30   # остаток — семья
@export var rock_family_min: int = 4
@export var rock_family_max: int = 9
@export var rock_family_spread: float = 7.0   # м — разброс камней семьи вокруг якоря
## Совмещение объектов: камни предпочитают склоны/подножья холмов, а не
## ровные луга — локальный уклон рельефа под макро-ячейкой снижает шанс
## "пусто" и повышает плотность кластера.
@export var rock_slope_reference: float = 0.5   # уклон (м/м), при котором бонус выходит на максимум
@export var rock_slope_empty_reduction: float = 0.4   # насколько (0..1) снижается rock_cluster_empty_chance на полном уклоне

@export_group("Камни/деревья — прореживание по дистанции")
## Та же идея, что уже работает у травы (grass_thin_*) — вблизи полная
## плотность, дальше пропсов физически меньше. Раньше камни/деревья не
## прореживались по дистанции вообще (только грасс) — в плотных лесных/
## каменистых зонах это давало одинаково высокую плотность контента что рядом
## с игроком, что на границе прогрузки, и в сумме по всем видимым чанкам разом
## — ощутимую нагрузку именно когда перед игроком много объектов сразу.
## ВАЖНО: применяется на уровне ЦЕЛОГО чанка (по дистанции ЭТОГО чанка от
## игрока), а не по позиции конкретной ячейки — упрощение ценой редкого
## неидеального шва на границе чанков (одна и та же ячейка-"маргин" соседнего
## чанка может получить другой прог-фактор от разных чанков-соседей) — на глаз
## незаметно, тот же класс компромисса, что уже принят у стыков рельефа.
@export var prop_thinning_enabled: bool = true
@export var prop_thin_near_chunks: int = 1
@export var prop_thin_mid_chunks: int = 2
@export var prop_thin_mid_factor: float = 0.6
@export var prop_thin_far_factor: float = 0.3

@export_group("Пруды — вода (шейдер)")
@export var pond_water_enabled: bool = true
@export var pond_water_level: float = -2.0        # УСТАРЕЛО, не используется напрямую — см. _compute_pond_water_level(); оставлено на случай отладки/сравнения
@export var pond_water_radius_factor: float = 0.8  # доля от pond_radii — реальное "днище" пруда обычно чуть меньше радиуса влияния
@export var pond_water_visibility_end: float = 220.0
@export var pond_water_visibility_margin: float = 30.0
@export var pond_edge_samples: int = 16            # сколько точек по кольцу на краю диска проверяем на реальную высоту рельефа
@export var pond_water_edge_margin: float = 0.15   # м — насколько ниже самой низкой точки края ставим воду (гарантия перекрытия берега)

@export_group("Трава — прореживание по дистанции")
@export var grass_thinning_enabled: bool = true
@export var grass_thin_near_chunks: int = 0  # снижено с 1 — даже ближнее кольцо (9 чанков) на полной плотности давало ~5.9 млн треугольников само по себе
@export var grass_thin_mid_chunks: int = 2
@export var grass_thin_mid_factor: float = 0.5
@export var grass_thin_far_factor: float = 0.15
## Дальность видимости травы (см. _build_grass_multimesh) — ДОЛЖНА совпадать
## с visibility_range_end/margin, которые реально стоят на MultiMeshInstance3D
## травы. Нужна здесь отдельно, чтобы _grass_density_factor_for_distance могла
## заранее (ещё до генерации) понять: чанк, ближайший край которого гарантированно
## дальше этой дистанции, всё равно будет полностью скрыт движковым fade —
## тратить фоновый поток на его травинки незачем (см. комментарий в самой функции).
@export var grass_visibility_end: float = 90.0
@export var grass_visibility_margin: float = 15.0

@export_group("Трава и материалы")
@export var grass_mesh: QuadMesh          # УСТАРЕЛО — не используется, трава теперь процедурная (см. _prepare_shared_meshes/_generate_grass_blade_arrays)
@export var grass_material: StandardMaterial3D   # УСТАРЕЛО — заменено на _grass_shader_material (grass_alien.gdshader)
@export var terrain_material: StandardMaterial3D
@export var grass_density_per_m2: float = 8.0   # 2.5 -> 4.5 не хватило по фидбеку, поднято сильнее (следить за FPS/Draw calls)
@export var grass_place_chance: float = 0.9  # <1.0 слегка ломает регулярность сетки

@export_group("Трава — инопланетная (визуал)")
@export var grass_blade_height: float = 1.0    # ~размер игрока, как просили — не больше
@export var grass_blade_width: float = 0.16
@export var grass_base_color: Color = Color(0.02, 0.05, 0.055)   # тёмный, почти чёрный, с лёгким бирюзовым подтоном у земли
@export var grass_tip_glow_color: Color = Color(0.15, 0.85, 0.78)   # яркая бирюза на кончике — спокойное состояние в покое, без касания
@export var grass_glow_strength: float = 2.5
@export var grass_glow_curve: float = 2.2       # выше — свечение резче сосредоточено у самого кончика
@export var grass_wind_strength: float = 0.06
@export var grass_wind_speed: float = 1.2

@export_group("Трава — глянцевый блик на кончике")
@export var grass_gloss_color: Color = Color(0.85, 0.95, 1.0)
@export var grass_gloss_power: float = 24.0    # резкость блика — выше = точечнее "искра"
@export var grass_gloss_strength: float = 1.3
@export var grass_gloss_focus: float = 3.0     # выше — блик держится ближе к самому кончику

@export_group("Трава — реакция на игрока")
@export var grass_interaction_radius: float = 1.4   # м — радиус ФИЗИЧЕСКОГО отклонения травы (узкий, вплотную к игроку)
@export var grass_push_strength: float = 0.55        # насколько сильно отклоняется кончик вплотную к игроку
@export var grass_touch_glow_color: Color = Color(0.75, 0.95, 1.0)   # горячий бело-голубой — читается как чистый СВЕТ/искра, не смена окраски
@export var grass_touch_glow_strength: float = 15.0   # высокая яркость — основной эффект теперь EMISSION (настоящий свет), не перекраска
@export var grass_touch_flicker_speed: float = 14.0   # скорость "пестрящего" мерцания при касании
@export var grass_touch_albedo_tint: float = 0.4       # 0..1 — насколько касание подмешивается в ALBEDO; намеренно слабо, основной эффект несёт свет, не цвет

@export_group("Трава — светящийся шлейф касания")
@export var grass_trail_record_interval: float = 0.05   # сек — как часто оставляем новую "точку следа" по пути игрока
@export var grass_trail_lifetime: float = 3.5            # сек — сколько времени точка следа ещё светится, прежде чем полностью погаснуть ("медленнее затухает")
@export var grass_trail_radius: float = 2.2               # м — радиус подсветки вокруг КАЖДОЙ точки следа; шире, чем grass_interaction_radius — свет заметно "толще" полосы примятой травы

@export_group("Дерево — модель (назначь сам)")
## Деревья больше НЕ процедурная геометрия и НЕ жёстко зашитый ассет —
## расстановка (позиция/поворот/масштаб/кластеры леса) остаётся процедурной,
## как и раньше, а САМА модель дерева назначается здесь, в инспекторе.
## tree_scene — перетащи сюда .glb/.tscn с моделью (можно с уже настроенными
## материалами/текстурами внутри — я их не трогаю). tree_trunk_albedo_texture/
## tree_crown_albedo_texture — опционально, если нужно быстро подменить
## текстуру без правки самой модели, ОТДЕЛЬНО для ствола и кроны (сопоставление
## по имени материала — см. комментарий у metallic-текстур ниже, та же логика).
## Если tree_scene не назначен — деревья просто не расставляются (это
## нормальное состояние, не ошибка).
@export var tree_scene: PackedScene
@export var tree_trunk_albedo_texture: Texture2D
@export var tree_crown_albedo_texture: Texture2D
## Metallic-текстуры ОТДЕЛЬНО для ствола и для кроны — сопоставляются по
## имени материала модели (регистронезависимо, по подстроке): ствол ищется
## по "bark"/"trunk"/"wood"/"stem", крона — по "leaf"/"leaves"/"crown"/
## "foliage"/"branch". Если имя материала не подходит ни под один вариант —
## текстура на него не накатится (переименуй материал в модели или попроси
## добавить свой вариант ключевых слов).
@export var tree_trunk_metallic_texture: Texture2D
@export var tree_crown_metallic_texture: Texture2D
## Общий масштаб дерева (охват + высота вместе) — подними диапазон, если
## модель на "естественном" размере (scale=1) выглядит как саженец, а не
## взрослое дерево.
@export var tree_scale_min: float = 1.8
@export var tree_scale_max: float = 4.0
## Дополнительная вариативность ТОЛЬКО по высоте поверх общего масштаба —
## одни деревья на выходе получаются повыше/потоньше, другие пониже/пошире,
## а не просто "уменьшенная/увеличенная копия" друг друга.
@export var tree_height_variance: float = 0.3

@export_group("Синхронизация (шаг 1 — тест гейта по категории, черновая система)")
## ЧЕРНОВОЙ первый шаг системы "Спящее ядро" (см. CLAUDE.md/CLAUDE_INSTRUCTIONS.md,
## "Система синхронизации") — проверяет только саму идею: гейт видимости ПО
## КАТЕГОРИИ поверх уже существующей дистанционной системы (LOD/visibility_range/
## fade), как ОРТОГОНАЛЬНАЯ, независимая ось, а не замена ей. Дефолт 100.0 —
## ничего не меняется в текущем геймплее, пока Sergio сам не понизит значение
## в инспекторе (Play → Remote → MeadowBiome) для теста.
@export_range(0.0, 100.0) var sync_percent: float = 100.0
## Порог ОДНОЙ тестовой категории (трава) — простое show/hide, БЕЗ призрачного
## материала/радиуса восприятия/тумана — те следующие шаги, см. CLAUDE.md.
@export_range(0.0, 100.0) var grass_sync_threshold: float = 50.0

# --- Данные макро-рельефа ---
var _hill_centers: Array[Vector2] = []
var _hill_radii: Array[float] = []
var _hill_heights: Array[float] = []
var _hill_types: Array[int] = []          # 0=пологий курган, 1=скалистый выступ с плато, 2=гряда-хребет
var _hill_axis: Array[Vector2] = []       # ось вытянутости (используется типом 2)
var _hill_elongation: Array[float] = []   # во сколько раз растянут хребет вдоль оси (1.0 = круглый в основе)
var _pond_centers: Array[Vector2] = []
var _pond_radii: Array[float] = []
var _pond_depths: Array[float] = []
var _pond_axis: Array[Vector2] = []
var _pond_elongation: Array[float] = []

# --- Кэш общих мешей пропсов (ВСЕ пропсы одного типа делят один Mesh — вариативность только через Transform) ---
# Камни: 3 силуэта вместо одного — индекс 0=галька, 1=валун, 2=скальный обломок.
var _cached_rock_meshes: Array[ArrayMesh] = []
var _cached_grass_mesh: ArrayMesh    # инопланетная травинка — крест из 2 плоскостей, 2 яруса по высоте
var _grass_shader_material: ShaderMaterial

# Деревья — готовая модель, назначается в инспекторе (tree_scene, см. группу
# экспортов "Дерево — модель"), см. _prepare_tree_models. Батчится через
# MultiMesh (_build_trees_container), по одному MultiMeshInstance3D на
# model_kind — _tree_model_templates хранит transform-поправку импорта
# (поворот/ground_offset) + override-материалы per-surface для чтения,
# _tree_model_render_meshes — готовый меш с уже запечёнными материалами
# (посчитан один раз, не на каждую сборку чанка).
var _tree_model_templates: Array[Node3D] = []                  # "top"-узлы (прямые потомки корня tree_scene) со всей своей внутренней иерархией
var _tree_model_render_meshes: Array[Mesh] = []                 # индекс совпадает с _tree_model_templates
var _tree_collision_unit_shapes: Array[CylinderShape3D] = []   # radius=1,height=1 — реальный размер даёт Transform.scale инстанса
var _tree_collision_sizes: Array[Vector2] = []                 # x=радиус(м), y=высота(м) при tree_scale=1, для данного model_kind

const GRASS_SHADER: Shader = preload("res://shaders/grass_alien.gdshader")

## ВАЖНО: должно совпадать с размером массивов trail_positions[]/trail_ages[]
## в grass_alien.gdshader (сейчас 20) — GLSL не читает размер массива извне,
## синхронизировать оба числа вручную при изменении любого из них.
const GRASS_TRAIL_LENGTH: int = 20
var _trail_positions: PackedVector3Array = PackedVector3Array()
var _trail_ages: PackedFloat32Array = PackedFloat32Array()
var _trail_record_timer: float = 0.0

# --- Кэш общих ФОРМ КОЛЛИЗИИ пропсов — общие Shape3D-ресурсы, переиспользуются
# на всех инстансах (как и меши). Коллизия камня — Convex hull по силуэту.
# Коллизия дерева — см. _tree_collision_unit_shapes/_tree_collision_sizes выше. ---
var _cached_rock_shapes: Array[ConvexPolygonShape3D] = []


const POND_WATER_SHADER: Shader = preload("res://shaders/pond_water.gdshader")
var _pond_water_material: ShaderMaterial
signal world_ready

var _initial_chunks_needed: int = 0
var _initial_chunks_assembled: int = 0
var _world_ready_fired: bool = false
# --- Стриминг: очередь задач, пул воркеров, готовые результаты ---
var _pending_queue: Array[Dictionary] = []   # {"coord": Vector2i, "resolution": float}
var _in_flight: Dictionary = {}          # coord -> true, пока чанк в очереди ИЛИ считается потоком
var _active_chunks: Dictionary = {}      # coord -> Node3D, уже собран и в сцене
var _finished_chunks_data: Array = []

var _worker_threads: Array[Thread] = []
var _queue_mutex: Mutex
var _data_mutex: Mutex
var _wake_semaphore: Semaphore
var _shutdown: bool = false

var _current_player_chunk: Vector2i = Vector2i(99999, 99999)
var _player: Node3D = null
var _player_safety_applied: bool = false
var _dirty: bool = false
var _streaming_update_timer: float = 0.0

# --- Плавное появление: список независимых записей-фейдов ---
# Каждая запись: {kind: "transparency"|"scale_grow", node, elapsed, duration}.
# "transparency" (террейн, камни, деревья) — GeometryInstance3D.transparency
# 1→0 (дизеринг, дёшево, не двигает/не масштабирует модель) — единственный
# вариант для камней/деревьев: рост по scale от угла чанка визуально "вылетал"
# к настоящей позиции (камни) или "перелетал" через полчанка (деревья, см.
# историю бага у _build_trees_container), читалось не как появление, а как
# посторонняя анимация. "scale_grow" (только трава) — node.scale растёт от
# prop_grow_start_scale до 1.0 — здесь это, наоборот, уместно: трава визуально
# "прорастает" из земли, тематически подходящий эффект именно для травы.
var _fading_chunks: Array = []

# --- Контент чанка (пропсы/деревья/коллизия-пропсов/трава), разнесённый по
# кадрам небольшими шагами — см. _process_content_queue(). Каждая запись задачи:
# {kind, chunk_node, coord, props?, grass_count?, grass_buffer?}.
var _content_queue: Array[Dictionary] = []
# chunk_node.get_instance_id() -> сколько задач контента для этого чанка ещё
# не выполнено. Ключ по instance_id, а не по coord, — coord может переиспользоваться
# (чанк выгрузили и загрузили заново), instance_id никогда не повторяется.
var _chunk_content_remaining: Dictionary = {}

# --- Синхронизация (шаг 1) — все живые узлы травы, для гейта sync_percent/
# grass_sync_threshold, см. _update_grass_sync_gate(). Невалидные (чанк
# выгружен) чистятся лениво прямо в этой функции — та же схема, что уже
# использует _fading_chunks, отдельный код на выгрузку чанка не нужен. ---
var _grass_nodes: Array[MultiMeshInstance3D] = []
var _grass_synced_cache: bool = true

# --- Автотуман ---
var _managed_environment: Environment = null
var _fog_source_is_own: bool = false

func _ready() -> void:
	if Engine.is_editor_hint():
		return

	add_to_group("meadow_biome")

	# Убираем старые/чужие ноды
	for child in get_children():
		if not child.name.begins_with("Chunk_"):
			child.queue_free()

	_queue_mutex = Mutex.new()
	_data_mutex = Mutex.new()
	_wake_semaphore = Semaphore.new()

	_initialize_generator_data()
	_prepare_shared_meshes()
	_setup_auto_fog()
	_setup_pond_water()

	if not player_path.is_empty():
		_player = get_node_or_null(player_path)

	if _player:
		var p_pos: Vector3 = _player.global_position
		_current_player_chunk = _world_to_chunk(p_pos)
	else:
		_current_player_chunk = Vector2i(0, 0)

	for i in range(max_concurrent_jobs):
		var t := Thread.new()
		t.start(_worker_loop)
		_worker_threads.append(t)

	_update_streaming()
	# Ждём ПОЛНЫЙ render_distance, не урезанный — иначе экран загрузки снимался
	# раньше, чем догружалась вся заявленная дальность, и игрок видел, как
	# дальние чанки долетают уже во время игры.
	var r: int = render_distance
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			_initial_chunks_needed += 1
	print("[world_ready] _initial_chunks_needed=", _initial_chunks_needed, "  player_found=", _player != null, "  current_player_chunk=", _current_player_chunk)

func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	_shutdown = true
	for i in range(_worker_threads.size()):
		_wake_semaphore.post()
	for t in _worker_threads:
		t.wait_to_finish()

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		if _dirty:
			_initialize_generator_data()
			_dirty = false
		return

	if _trail_positions.is_empty():
		_init_grass_trail()

	if not _player:
		_player = get_node_or_null(player_path)
		if not _player:
			return

	if _grass_shader_material:
		_update_grass_trail(delta)

	_data_mutex.lock()
	var ready_count: int = mini(_finished_chunks_data.size(), max_assembles_per_frame)
	var to_assemble: Array = []
	for i in range(ready_count):
		to_assemble.append(_finished_chunks_data.pop_front())
	_data_mutex.unlock()

	for chunk_data in to_assemble:
		var coord: Vector2i = chunk_data.coord
		_in_flight.erase(coord)
		if _is_beyond_keep_radius(coord):
			continue   # Игрок ушёл слишком далеко
		_assemble_chunk_in_main_thread(chunk_data)

	_process_content_queue()

	# СТРАХОВОЧНЫЙ ПОЛ — работает КАЖДЫЙ кадр, независимо от состояния стриминга.
	# Не ждёт чанк: аналитическая функция высоты даёт ответ мгновенно в любой
	# точке мира. Это последний рубеж защиты от провала под карту — даже если
	# стриминг сильно отстал (лаг диска/потока, резкий рывок скорости), игрок
	# физически не может провалиться ниже настоящего рельефа.
	if safety_floor_enabled:
		_apply_safety_floor()
	
	_apply_world_bounds()

	_update_fading_chunks(delta)
	_update_grass_sync_gate()

	_streaming_update_timer += delta
	var player_chunk: Vector2i = _world_to_chunk(_player.global_position)
	var chunk_changed: bool = player_chunk != _current_player_chunk
	if chunk_changed:
		_current_player_chunk = player_chunk

	if chunk_changed or _streaming_update_timer >= streaming_update_interval:
		_streaming_update_timer = 0.0
		_update_streaming()
		_update_auto_fog()

func get_debug_stats() -> Dictionary:
	_queue_mutex.lock()
	var queue_size: int = _pending_queue.size()
	_queue_mutex.unlock()
	return {
		"active_chunks": _active_chunks.size(),
		"queue_size": queue_size,
		"in_flight": _in_flight.size(),
		"worker_count": _worker_threads.size(),
		"effective_render_distance": _effective_render_distance(),
		"fading_chunks": _fading_chunks.size(),
	}

## Публичный доступ к аналитической высоте рельефа — используется страховочным
## полом, а также может пригодиться другим системам (например, спавну объектов
## извне биома), не дожидаясь готовности чанка.
func get_height_at(x: float, z: float) -> float:
	return _height(x, z)

func _world_to_chunk(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / chunk_size)), int(floor(pos.z / chunk_size)))

func _is_beyond_keep_radius(coord: Vector2i) -> bool:
	var d: int = maxi(absi(coord.x - _current_player_chunk.x), absi(coord.y - _current_player_chunk.y))
	return d > _effective_render_distance() + keep_margin

## LOD терраина — ТОЛЬКО визуальный меш (resolution), коллизия у чанка всегда
## строится полной (HeightMapShape3D не зависит от resolution в _thread_generate_chunk).
## Дистанция считается на момент постановки в очередь (_update_streaming), а не
## пересчитывается в потоке — так не нужно тащить _current_player_chunk (который
## пишет главный поток) в фоновый worker без синхронизации.
func _lod_resolution_for_distance(dist: int) -> float:
	if not terrain_lod_enabled:
		return resolution
	if dist <= terrain_lod_near_chunks:
		return resolution
	elif dist <= terrain_lod_mid_chunks:
		return resolution * terrain_lod_mid_factor
	return resolution * terrain_lod_far_factor

## Множитель плотности травы по дистанции (в чанках) — та же идея, что LOD
## терраина: считается один раз при постановке в очередь (главный поток),
## передаётся воркеру готовым числом в job, а не пересчитывается в потоке.
func _grass_density_factor_for_distance(dist: int) -> float:
	if not grass_thinning_enabled:
		return 1.0
	# Чанк на дистанции dist (в чанках) своим БЛИЖАЙШИМ краем не может быть
	# ближе (dist-1)*chunk_size к игроку (игрок в худшем случае стоит у
	# дальнего края своего чанка). Если даже этот минимум гарантированно
	# дальше дальности видимости травы (grass_visibility_end/margin — те же
	# числа, что стоят на visibility_range_end/margin в _build_grass_multimesh),
	# ВСЯ трава в чанке всё равно будет невидима движковому fade-по-дистанции —
	# а фоновый поток + главный поток + память уже потрачены впустую. Раньше
	# такие чанки всё равно считались с grass_thin_far_factor (0.15): при
	# дальности стриминга 2-3 чанка это было ~40 из 49 активных чанков,
	# генерирующих траву, которую физически никто не увидит (см. CLAUDE.md,
	# разбор perf_logger CSV от 2026-07-11).
	var closest_possible_dist: float = float(maxi(dist - 1, 0)) * chunk_size
	if closest_possible_dist > grass_visibility_end + grass_visibility_margin:
		return 0.0
	if dist <= grass_thin_near_chunks:
		return 1.0
	elif dist <= grass_thin_mid_chunks:
		return grass_thin_mid_factor
	return grass_thin_far_factor

## Прореживание камней/деревьев по дистанции ЧАНКА (не по позиции конкретной
## ячейки — см. комментарий у prop_thinning_enabled про компромисс на стыках).
func _prop_density_factor_for_distance(dist: int) -> float:
	if not prop_thinning_enabled:
		return 1.0
	if dist <= prop_thin_near_chunks:
		return 1.0
	elif dist <= prop_thin_mid_chunks:
		return prop_thin_mid_factor
	return prop_thin_far_factor

## ---------------------------------------------------------------
## СТРАХОВОЧНЫЙ ПОЛ
## ---------------------------------------------------------------
func _apply_safety_floor() -> void:
	if not _player:
		return
	var pos: Vector3 = _player.global_position
	var analytic_h: float = _height(pos.x, pos.z)
	if pos.y < analytic_h - safety_floor_margin:
		_player.global_position.y = analytic_h + 0.2
		# Гасим падение, если у игрока есть характерное CharacterBody3D.velocity —
		# иначе в следующем же кадре гравитация снова утащит его вниз через
		# только что скорректированную позицию, и коррекция будет мигать.
		if "velocity" in _player:
			var vel: Vector3 = _player.velocity
			if vel.y < 0.0:
				vel.y = 0.0
			_player.velocity = vel

## ---------------------------------------------------------------
## АДАПТИВНАЯ ДАЛЬНОСТЬ СТРИМИНГА ПО СКОРОСТИ
## ---------------------------------------------------------------
func _effective_render_distance() -> int:
	if not _player or not ("velocity" in _player):
		return render_distance
	var speed: float = (_player.velocity as Vector3).length()
	if speed <= speed_boost_threshold:
		return render_distance
	var extra: int = int(clampf(floor((speed - speed_boost_threshold) * speed_render_distance_per_ms), 0.0, float(max_render_distance_boost)))
	return render_distance + extra

## ---------------------------------------------------------------
## ПУЛ ПОТОКОВ
## ---------------------------------------------------------------
func _worker_loop() -> void:
	while true:
		_wake_semaphore.wait()
		if _shutdown:
			return

		_queue_mutex.lock()
		if _pending_queue.is_empty():
			_queue_mutex.unlock()
			continue
		var job: Dictionary = _pending_queue.pop_front()
		_queue_mutex.unlock()

		var result: Dictionary = _thread_generate_chunk(job.coord, job.resolution, job.grass_factor, job.prop_factor)

		_data_mutex.lock()
		_finished_chunks_data.append(result)
		_data_mutex.unlock()

func _update_streaming() -> void:
	var eff_distance: int = _effective_render_distance()
	var centers: Array[Vector2i] = [_current_player_chunk]

	if lookahead_enabled and _player:
		var vel: Vector3 = Vector3.ZERO
		if "velocity" in _player:
			vel = _player.velocity
		var speed: float = vel.length()
		if speed > 1.0:
			var dir: Vector3 = vel / speed
			var lookahead_distance: float = speed * lookahead_seconds
			var steps: int = int(ceil(lookahead_distance / chunk_size))
			for step in range(1, steps + 1):
				var sample_pos: Vector3 = _player.global_position + dir * (float(step) * chunk_size)
				var sample_chunk: Vector2i = _world_to_chunk(sample_pos)
				if sample_chunk != _current_player_chunk:
					centers.append(sample_chunk)

	var max_chunk_coord: int = int(floor(world_extent / chunk_size))

	var wanted_set: Dictionary = {}
	for center in centers:
		for x in range(center.x - eff_distance, center.x + eff_distance + 1):
			for z in range(center.y - eff_distance, center.y + eff_distance + 1):
				if absi(x) > max_chunk_coord or absi(z) > max_chunk_coord:
					continue
				wanted_set[Vector2i(x, z)] = true

	var to_remove: Array = []
	for coord in _active_chunks.keys():
		if _is_beyond_keep_radius(coord):
			to_remove.append(coord)
	for coord in to_remove:
		var chunk_node: Node3D = _active_chunks[coord]
		_active_chunks.erase(coord)
		_cancel_fade_for_node(chunk_node)
		chunk_node.queue_free()

	_queue_mutex.lock()
	for coord in wanted_set.keys():
		if not _active_chunks.has(coord) and not _in_flight.has(coord):
			_in_flight[coord] = true
			var dist: int = maxi(absi(coord.x - _current_player_chunk.x), absi(coord.y - _current_player_chunk.y))
			_pending_queue.append({
				"coord": coord,
				"resolution": _lod_resolution_for_distance(dist),
				"grass_factor": _grass_density_factor_for_distance(dist),
				"prop_factor": _prop_density_factor_for_distance(dist),
			})

	# Приоритет очереди: базовая дистанция до игрока МИНУС бонус за совпадение
	# с направлением движения — чанки прямо по курсу считаются "ближе" и
	# обрабатываются раньше тех, что сбоку/сзади на том же расстоянии. Это и
	# есть "адекватное живое поведение" — мир в первую очередь достраивается
	# именно там, куда игрок реально летит, а не равномерно во все стороны.
	var player_chunk := _current_player_chunk
	var vel_dir_2d := Vector2.ZERO
	if _player and "velocity" in _player:
		var v: Vector3 = _player.velocity
		if v.length() > 1.0:
			vel_dir_2d = Vector2(v.x, v.z).normalized()
	var weight := direction_priority_weight
	_pending_queue.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _chunk_priority(a.coord, player_chunk, vel_dir_2d, weight) < _chunk_priority(b.coord, player_chunk, vel_dir_2d, weight)
	)
	var new_jobs: int = _pending_queue.size()
	_queue_mutex.unlock()

	if debug_logging:
		print("[MeadowBiome] очередь=%d  в работе=%d  активны=%d  fps=%d  дальность=%d" % [
			new_jobs, _in_flight.size(), _active_chunks.size(), Engine.get_frames_per_second(), eff_distance
		])

	for i in range(new_jobs):
		_wake_semaphore.post()

func _chunk_priority(coord: Vector2i, player_chunk: Vector2i, vel_dir_2d: Vector2, weight: float) -> float:
	var to_chunk := Vector2(coord.x - player_chunk.x, coord.y - player_chunk.y)
	var dist: float = to_chunk.length()
	if vel_dir_2d.length_squared() > 0.01 and dist > 0.01:
		var alignment: float = vel_dir_2d.dot(to_chunk.normalized())   # -1..1
		dist -= alignment * weight
	return dist

## ---------------------------------------------------------------
## АВТОТУМАН
## ---------------------------------------------------------------
func _setup_auto_fog() -> void:
	if not enable_auto_fog:
		return

	var world_env: WorldEnvironment = _find_world_environment(get_tree().root)
	if world_env and world_env.environment:
		_managed_environment = world_env.environment
		_fog_source_is_own = false
	else:
		# Своего WorldEnvironment в сцене нет — создаём собственный, минимальный,
		# только чтобы включить туман. Не трогаем чужие настройки неба/тонмаппинга,
		# если WorldEnvironment уже существует где-то в сцене.
		var new_env := Environment.new()
		new_env.background_mode = Environment.BG_COLOR
		new_env.background_color = fog_color
		var new_we := WorldEnvironment.new()
		new_we.name = "AutoFogEnvironment"
		new_we.environment = new_env
		add_child(new_we)
		_managed_environment = new_env
		_fog_source_is_own = true

	_managed_environment.fog_enabled = true
	_managed_environment.fog_light_color = fog_color
	_update_auto_fog()

func _find_world_environment(node: Node) -> WorldEnvironment:
	if node is WorldEnvironment:
		return node
	for child in node.get_children():
		var found := _find_world_environment(child)
		if found:
			return found
	return null

func _update_auto_fog() -> void:
	if not enable_auto_fog or not _managed_environment:
		return
	# Намеренно НЕ _effective_render_distance() — та скачет вместе со скоростью
	# игрока (буст до +max_render_distance_boost), из-за чего граница тумана
	# "дышала"/дёргалась при разгоне-торможении. Туман должен маскировать
	# базовую границу прогрузки, а не гоняться за текущим ускорением.
	var total_view_dist: float = float(render_distance) * chunk_size
	_managed_environment.fog_depth_begin = total_view_dist * fog_start_fraction
	_managed_environment.fog_depth_end = total_view_dist
	# Было 2.0 (квадратичное нарастание — большая часть непрозрачности
	# накапливается ближе к самому концу перехода, читается как более резкая
	# "стена" на подходе к границе). 1.0 — линейное, нарастает равномерно по
	# всей зоне перехода, меньше ощущение внезапной стены.
	_managed_environment.fog_depth_curve = 1.0

## ---------------------------------------------------------------
## ВОДА ПРУДОВ
## ---------------------------------------------------------------
## Прудов на весь мир немного (pond_density_per_km2, по умолчанию ~35 на весь мир 5000×5000) — в отличие от травы/
## камней/деревьев им НЕ нужен чанковый стриминг: спавним все разом при старте,
## по одному тонкому диску на пруд, с общим (одним на всех) ShaderMaterial —
## общий материал значит, что твик параметра в инспекторе применится сразу ко
## всем прудам, а TIME-анимация ряби идёт полностью в шейдере, без единой
## строчки в _process.
## Реальный уровень воды для КОНКРЕТНОГО пруда — вместо единой константы на
## весь мир. Форма пруда в рельефе искажена шумом по углу (см. _get_pond_depth),
## поэтому глубина/край у разных прудов и в разных направлениях отличаются.
## Сэмплируем аналитическую высоту рельефа в pond_edge_samples точках по кольцу
## РОВНО на краю диска воды (тот же radius, что и у самого MeshInstance) и
## берём минимум — самую "мелкую" точку берега по всему периметру. Ставим воду
## на pond_water_edge_margin ниже неё, так что вода гарантированно оказывается
## под землёй по всему краю, а не "примерно" на глобальной высоте.
func _compute_pond_water_level(center: Vector2, radius: float, axis: Vector2, elongation: float) -> float:
	var min_edge_height: float = INF
	for i in range(pond_edge_samples):
		var t: float = (float(i) / float(pond_edge_samples)) * TAU
		# Точка на ЭЛЛИПСЕ (не окружности) — вдоль axis радиус растянут в
		# elongation раз, поперёк — обычный radius. Та же геометрия, что и
		# фактическая форма впадины в _get_pond_depth, иначе кольцо сэмплов
		# не совпадёт с реальным неправильным берегом.
		var local_x: float = radius * elongation * cos(t)
		var local_z: float = radius * sin(t)
		var sx: float = center.x + local_x * axis.x - local_z * axis.y
		var sz: float = center.y + local_x * axis.y + local_z * axis.x
		var h: float = _height(sx, sz)
		min_edge_height = minf(min_edge_height, h)
	return min_edge_height - pond_water_edge_margin

func _setup_pond_water() -> void:
	if not pond_water_enabled or _pond_centers.is_empty():
		return

	_pond_water_material = ShaderMaterial.new()
	_pond_water_material.shader = POND_WATER_SHADER

	var container := Node3D.new()
	container.name = "PondWater"
	add_child(container)

	for i in range(_pond_centers.size()):
		var center: Vector2 = _pond_centers[i]
		var radius: float = _pond_radii[i] * pond_water_radius_factor
		var axis: Vector2 = _pond_axis[i]
		var elongation: float = _pond_elongation[i]

		var disc := CylinderMesh.new()
		disc.top_radius = radius
		disc.bottom_radius = radius
		disc.height = 0.05
		disc.radial_segments = 24

		var mi := MeshInstance3D.new()
		mi.name = "Pond_%d" % i
		mi.mesh = disc
		mi.material_override = _pond_water_material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = pond_water_visibility_end
		mi.visibility_range_end_margin = pond_water_visibility_margin
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		container.add_child(mi)
		# Раньше тут была ОДНА pond_water_level на ВСЕ пруды — "грубое
		# приближение", без проверки, что реальный рельеф под конкретным
		# прудом (форма которого искажена шумом по углу, см. _get_pond_depth)
		# действительно ниже этого уровня по всему краю диска. Из-за этого
		# вода местами зависала над землёй с видимым зазором (см. скриншот
		# бага) — константа не гарантировала совпадение с берегом, просто
		# предполагала его. Теперь берём РЕАЛЬНУЮ аналитическую высоту рельефа
		# в нескольких точках по кольцу на краю ИМЕННО ЭТОГО диска и ставим
		# воду чуть ниже самой низкой из них — так край воды гарантированно
		# оказывается под землёй по всему периметру, а не "примерно совпадает".
		var water_y: float = _compute_pond_water_level(center, radius, axis, elongation)
		mi.global_position = Vector3(center.x, water_y, center.y)

		# Пруд теперь неправильной, вытянутой формы (см. _get_pond_depth) —
		# круглый диск воды либо торчал бы за берег по бокам, либо не
		# докрывал вытянутый залив по длинной оси. Строим базис ПРЯМО по
		# axis/elongation: локальная X-ось меша идёт вдоль направления
		# впадины и растянута в elongation раз, локальная Z — поперёк,
		# без масштабирования. Та же геометрия эллипса, что и в самой
		# формуле глубины и в сэмплинге края выше — вода честно повторяет
		# контур земли, а не "примерно накрывает" его сверху.
		mi.transform.basis = Basis(
			Vector3(axis.x, 0.0, axis.y) * elongation,
			Vector3(0.0, 1.0, 0.0),
			Vector3(-axis.y, 0.0, axis.x)
		)

## ---------------------------------------------------------------
## ГЕНЕРАЦИЯ МАКРО-РЕЛЬЕФА И ОБЩИЕ МЕШИ
## ---------------------------------------------------------------
func _prepare_shared_meshes() -> void:
	# 3 силуэта камня: галька (низкая, сильно приплюснутая, почти окатанная),
	# валун (старая форма — средняя приплюснутость), скальный обломок (почти
	# не приплюснут, крупный джиттер — угловатый, вытянутый вверх).
	_cached_rock_meshes.clear()
	_cached_rock_shapes.clear()
	var rock_configs: Array = [
		{"seed": 9001, "y_scale": 0.55, "jitter": 0.10},   # 0 = галька
		{"seed": 9002, "y_scale": 0.78, "jitter": 0.16},   # 1 = валун (как раньше)
		{"seed": 9003, "y_scale": 0.95, "jitter": 0.28},   # 2 = скальный обломок
	]
	for cfg in rock_configs:
		var gen_result: Array = _generate_rock_arrays(cfg["seed"], cfg["y_scale"], cfg["jitter"])
		var arrays: Array = gen_result[0]
		var unique_verts: Array[Vector3] = gen_result[1]

		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true   # шейдинг по граням печётся в vertex color
		mat.roughness = 0.9
		mesh.surface_set_material(0, mat)
		_cached_rock_meshes.append(mesh)

		# ТОЧНАЯ collision-форма — выпуклая оболочка по ТЕМ ЖЕ джиттерованным
		# вершинам, что и render-mesh (не приближение боксом — раньше коробка
		# торчала за пределы видимого камня по диагоналям, "врезался в пустоту
		# перед камнем"). Convex hull повторяет реальный скруглённый контур.
		var shape := ConvexPolygonShape3D.new()
		shape.points = PackedVector3Array(unique_verts)
		_cached_rock_shapes.append(shape)

	_prepare_tree_models()

	# Инопланетная трава — геометрия строится один раз здесь (общая на все
	# травинки, вариативность только через Transform в _build_grass_multimesh,
	# как и у камней/деревьев выше). Материал — общий ShaderMaterial, читает
	# параметры из группы экспортов "Трава — инопланетная (визуал)".
	var grass_arrays := _generate_grass_blade_arrays(grass_blade_height, grass_blade_width)
	_cached_grass_mesh = ArrayMesh.new()
	_cached_grass_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, grass_arrays)

	_grass_shader_material = ShaderMaterial.new()
	_grass_shader_material.shader = GRASS_SHADER
	_grass_shader_material.set_shader_parameter("blade_height", grass_blade_height)
	_grass_shader_material.set_shader_parameter("base_color", grass_base_color)
	_grass_shader_material.set_shader_parameter("tip_glow_color", grass_tip_glow_color)
	_grass_shader_material.set_shader_parameter("glow_strength", grass_glow_strength)
	_grass_shader_material.set_shader_parameter("glow_curve", grass_glow_curve)
	_grass_shader_material.set_shader_parameter("wind_strength", grass_wind_strength)
	_grass_shader_material.set_shader_parameter("wind_speed", grass_wind_speed)
	_grass_shader_material.set_shader_parameter("interaction_radius", grass_interaction_radius)
	_grass_shader_material.set_shader_parameter("push_strength", grass_push_strength)
	_grass_shader_material.set_shader_parameter("gloss_color", grass_gloss_color)
	_grass_shader_material.set_shader_parameter("gloss_power", grass_gloss_power)
	_grass_shader_material.set_shader_parameter("gloss_strength", grass_gloss_strength)
	_grass_shader_material.set_shader_parameter("gloss_focus", grass_gloss_focus)
	_grass_shader_material.set_shader_parameter("touch_glow_color", grass_touch_glow_color)
	_grass_shader_material.set_shader_parameter("touch_glow_strength", grass_touch_glow_strength)
	_grass_shader_material.set_shader_parameter("touch_flicker_speed", grass_touch_flicker_speed)
	_grass_shader_material.set_shader_parameter("touch_albedo_tint", grass_touch_albedo_tint)
	_grass_shader_material.set_shader_parameter("trail_lifetime", grass_trail_lifetime)
	_grass_shader_material.set_shader_parameter("trail_radius", grass_trail_radius)
	_cached_grass_mesh.surface_set_material(0, _grass_shader_material)

## Сопоставляет имя материала модели (регистронезависимо, по подстроке) с
## текстурой ствола/кроны, назначенной в инспекторе (используется и для
## albedo, и для metallic — логика подстрок одна и та же). Возвращает null,
## если ни одно ключевое слово не подошло, или подходящая текстура не
## назначена — тогда материал не трогаем вообще.
func _tree_part_texture_for_material(material_name: String, trunk_tex: Texture2D, crown_tex: Texture2D) -> Texture2D:
	var name_lower: String = material_name.to_lower()
	if trunk_tex:
		for kw in ["bark", "trunk", "wood", "stem"]:
			if name_lower.contains(kw):
				return trunk_tex
	if crown_tex:
		for kw in ["leaf", "leaves", "crown", "foliage", "branch"]:
			if name_lower.contains(kw):
				return crown_tex
	return null

## Достаёт модель(и) дерева из tree_scene (назначается в инспекторе, см.
## группу экспортов "Дерево — модель"), как ОТДЕЛЬНЫЕ шаблоны для дублирования
## на каждое размещённое дерево (см. _build_trees_container). НЕ MultiMesh —
## деревьев на чанк немного (в отличие от травы/камней), а per-node подход
## исключает риски ручной пересборки transform/материалов импортированной
## модели.
##
## КАЖДЫЙ найденный MeshInstance3D — своя НЕЗАВИСИМАЯ модель дерева (не
## группируем по общему родителю). Предыдущая версия поднималась от меша до
## его "прямого потомка root" в расчёте, что так найдётся правильный уровень
## обёртки — но импортёр .glb иногда кладёт ВСЕ объекты сцены под ОДНИМ общим
## промежуточным узлом, и в этом случае "прямой потомок root" оказывался
## ОДИН на все модели сразу — вместо 5 разных деревьев получалась одна
## слипшаяся с ними куча (баг: деревья "парили"/мерцали — на самом деле
## рендерились ВСЕ модели сразу, наложенные друг на друга и на позиции
## оригинального превью). Поэтому вместо угадывания глубины обёртки берём
## mi.global_transform НАПРЯМУЮ — это ВСЕГДА корректный итоговый transform
## меша относительно root, сколько бы обёрток ни добавил импортёр.
func _prepare_tree_models() -> void:
	_tree_model_templates.clear()
	_tree_model_render_meshes.clear()
	_tree_collision_unit_shapes.clear()
	_tree_collision_sizes.clear()

	if tree_scene == null:
		print("[tree] tree_scene не назначен в инспекторе — деревья не расставляются")
		return   # нормальное состояние до того, как модель назначат в инспекторе — не ошибка

	var root: Node = tree_scene.instantiate()
	# Временно добавляем в ЖИВОЕ дерево сцены — иначе global_transform ниже
	# не гарантированно посчитан правильно (Godot обновляет кэш transform'ов
	# по нотификациям от SceneTree; на только что созданной, ещё ничем не
	# родительской иерархии полагаться на global_transform рискованно).
	# Убираем и освобождаем сразу же после чтения нужных данных, до конца кадра.
	add_child(root)

	var found_any: bool = false
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh == null:
			continue
		found_any = true

		for surf_idx in range(mi.mesh.get_surface_count()):
			var mat: Material = mi.get_surface_override_material(surf_idx)
			if mat == null:
				mat = mi.mesh.surface_get_material(surf_idx)

			if not (mat is BaseMaterial3D):
				continue

			var albedo_tex: Texture2D = _tree_part_texture_for_material(mat.resource_name, tree_trunk_albedo_texture, tree_crown_albedo_texture)
			var metallic_tex: Texture2D = _tree_part_texture_for_material(mat.resource_name, tree_trunk_metallic_texture, tree_crown_metallic_texture)
			if albedo_tex == null and metallic_tex == null:
				continue   # нечего переопределять на этом материале — не трогаем/не дублируем зря

			var dup_mat: BaseMaterial3D = (mat as BaseMaterial3D).duplicate()
			if albedo_tex:
				dup_mat.albedo_texture = albedo_tex
			if metallic_tex:
				dup_mat.metallic_texture = metallic_tex
				dup_mat.metallic = 1.0   # metallic-текстура умножается на этот множитель — без него (по умолчанию 0) текстура не будет видна
			mi.set_surface_override_material(surf_idx, dup_mat)

		# Итоговый transform меша относительно root — учитывает ВСЕ
		# промежуточные узлы разом, какой бы ни была реальная глубина
		# вложенности после импорта.
		var correction: Transform3D = mi.global_transform

		# Мировой AABB (в системе координат root) — по 8 углам локального
		# AABB меша, чтобы не зависеть от версии Godot API трансформации AABB.
		var local_aabb: AABB = mi.mesh.get_aabb()
		var min_pt := Vector3(INF, INF, INF)
		var max_pt := Vector3(-INF, -INF, -INF)
		for cx in range(2):
			for cy in range(2):
				for cz in range(2):
					var corner := local_aabb.position + Vector3(local_aabb.size.x * cx, local_aabb.size.y * cy, local_aabb.size.z * cz)
					var world_c: Vector3 = correction * corner
					min_pt.x = minf(min_pt.x, world_c.x); min_pt.y = minf(min_pt.y, world_c.y); min_pt.z = minf(min_pt.z, world_c.z)
					max_pt.x = maxf(max_pt.x, world_c.x); max_pt.y = maxf(max_pt.y, world_c.y); max_pt.z = maxf(max_pt.z, world_c.z)

		var size: Vector3 = max_pt - min_pt
		var world_radius: float = maxf(size.x, size.z) * 0.12   # ствол заметно уже полного силуэта кроны
		var world_height: float = size.y
		var ground_offset: float = -min_pt.y   # сдвиг вверх (при tree_scale=1), чтобы нижняя точка модели легла на y=0

		# Новый пустой узел с САМИМ mesh-ресурсом (без исходных родителей) —
		# transform ставим в поворот/масштаб из correction, позиция — ТОЛЬКО
		# ground_offset по Y (X/Z исходной позиции — часто произвольный сдвиг
		# "разложить модели в ряд для превью" в паке ассетов, к размещению в
		# игре отношения не имеет).
		var template := MeshInstance3D.new()
		template.mesh = mi.mesh
		for surf_idx in range(mi.mesh.get_surface_count()):
			var override_mat: Material = mi.get_surface_override_material(surf_idx)
			if override_mat:
				template.set_surface_override_material(surf_idx, override_mat)
		template.transform = Transform3D(correction.basis, Vector3(0.0, ground_offset, 0.0))
		_tree_model_templates.append(template)

		# Меш с уже запечёнными override-материалами — считается ОДИН РАЗ здесь,
		# а не на каждую сборку чанка (_build_trees_container раньше дублировал
		# mesh + переставлял материалы для КАЖДОГО чанка с деревьями — лишняя
		# работа, т.к. материалы для этого model_kind не меняются между чанками).
		#
		# ВАЖНО: раньше здесь был mi.mesh.duplicate(true) — полная копия
		# ресурса СО ВСЕМИ данными импорта, включая generate_lods=true и
		# create_shadow_meshes=true (см. Normal Trees.fbx.import) — то есть
		# несколько уровней детализации + отдельный упрощённый shadow_mesh.
		# MultiMeshInstance3D не умеет корректно выбирать LOD ПО КАЖДОМУ
		# инстансу отдельно (эта система рассчитана на одиночный MeshInstance3D)
		# — судя по всему, именно это давало "рваную"/деформированную геометрию
		# кроны и ствола вблизи (баг найден 2026-07-12). Вместо дубликата —
		# собираем ЗАНОВО чистый ArrayMesh только из базовых (полнодетальных)
		# arrays каждой поверхности, без LOD-цепочки и без shadow_mesh —
		# MultiMesh гарантированно рисует одну и ту же, полную геометрию
		# независимо от дистанции.
		var render_mesh := ArrayMesh.new()
		for surf_idx in range(mi.mesh.get_surface_count()):
			var arrays: Array = mi.mesh.surface_get_arrays(surf_idx)
			render_mesh.add_surface_from_arrays(mi.mesh.surface_get_primitive_type(surf_idx), arrays)
			var override_mat2: Material = mi.get_surface_override_material(surf_idx)
			var mat2: Material = override_mat2 if override_mat2 else mi.mesh.surface_get_material(surf_idx)
			if mat2:
				render_mesh.surface_set_material(surf_idx, mat2)
		_tree_model_render_meshes.append(render_mesh)
		# Временная диагностика — проверяем, что пересобранный render_mesh
		# реально сохранил ОБЕ поверхности (кора+листва) с материалами, а не
		# потерял одну при пересборке из surface_get_arrays().
		print("[tree-render-mesh] kind=", _tree_model_render_meshes.size() - 1,
			" surfaces=", render_mesh.get_surface_count(),
			" orig_surfaces=", mi.mesh.get_surface_count())
		for surf_idx in range(render_mesh.get_surface_count()):
			var m: Material = render_mesh.surface_get_material(surf_idx)
			print("  surf=", surf_idx, " material=", (m.get_class() if m else "null"), " resource_name='", (m.resource_name if m else ""), "'")

		var unit_shape := CylinderShape3D.new()
		unit_shape.radius = 1.0
		unit_shape.height = 1.0
		_tree_collision_unit_shapes.append(unit_shape)
		_tree_collision_sizes.append(Vector2(world_radius, world_height))

	remove_child(root)
	root.free()

	if not found_any:
		push_warning("MeadowBiome: tree_scene назначен, но в нём не нашлось ни одного MeshInstance3D с мешем — деревья не будут расставлены")
	else:
		print("[tree] подготовлено моделей дерева: ", _tree_model_templates.size())

func _initialize_generator_data() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	if base_noise:
		base_noise.seed = world_seed
	if micro_noise:
		micro_noise.seed = world_seed + 12345
	if forest_noise:
		forest_noise.seed = world_seed + 54321
		# Низкая частота = немного, но КРУПНЫХ лесных пятен на весь мир —
		# задаётся здесь явно, а не полагается на ручную настройку ресурса
		# в инспекторе (см. forest_patch_frequency).
		forest_noise.frequency = forest_patch_frequency

	# Площадь мира в км² — world_extent это ПОЛОВИНА стороны, сторона = extent*2.
	var world_area_km2: float = pow((world_extent * 2.0) / 1000.0, 2.0)
	var target_hill_count: int = maxi(1, int(round(hill_density_per_km2 * world_area_km2)))
	var target_pond_count: int = maxi(1, int(round(pond_density_per_km2 * world_area_km2)))

	_hill_centers.clear(); _hill_radii.clear(); _hill_heights.clear()
	_hill_types.clear(); _hill_axis.clear(); _hill_elongation.clear()
	for i in range(target_hill_count):
		_hill_centers.append(Vector2(rng.randf_range(-world_extent, world_extent), rng.randf_range(-world_extent, world_extent)))
		_hill_radii.append(rng.randf_range(80.0, 250.0))
		_hill_heights.append(rng.randf_range(15.0, 45.0))
		var htype: int = rng.randi_range(0, 2)
		_hill_types.append(htype)
		var axis_angle: float = rng.randf_range(0.0, TAU)
		_hill_axis.append(Vector2(cos(axis_angle), sin(axis_angle)))
		# Вытянутость вдоль оси имеет смысл только для гряды-хребта (type 2) —
		# для купола/плато оставляем 1.0 (круглые в основе).
		_hill_elongation.append(rng.randf_range(2.2, 3.6) if htype == 2 else 1.0)

	_pond_centers.clear(); _pond_radii.clear(); _pond_depths.clear()
	_pond_axis.clear(); _pond_elongation.clear()
	for i in range(target_pond_count):
		var placed_in_saddle: bool = false
		# Совмещение объектов: с шансом pond_saddle_bias_chance пруд ищет
		# впадину МЕЖДУ двумя существующими холмами вместо полностью
		# случайной точки — "между двумя холмами образовалась длинная
		# впадина, туда идеально вписывается вода" (см. план, пункт 5).
		# Несколько случайных попыток найти подходящую пару холмов —
		# достаточно близких друг к другу, чтобы между ними реально был
		# узкий провал, а не просто два холма в разных концах карты.
		if target_hill_count >= 2 and rng.randf() < pond_saddle_bias_chance:
			for attempt in range(pond_saddle_search_attempts):
				var hi: int = rng.randi_range(0, target_hill_count - 1)
				var hj: int = rng.randi_range(0, target_hill_count - 1)
				if hi == hj:
					continue
				var ci: Vector2 = _hill_centers[hi]
				var cj: Vector2 = _hill_centers[hj]
				var gap_dist: float = ci.distance_to(cj)
				var radius_sum: float = _hill_radii[hi] + _hill_radii[hj]
				# Валидная "седловина": холмы достаточно близко, чтобы между
				# ними реально была впадина, но не настолько близко, что их
				# склоны уже полностью перекрылись.
				if gap_dist < radius_sum * 1.35 and gap_dist > radius_sum * 0.45:
					var mid: Vector2 = (ci + cj) * 0.5
					var along_dir: Vector2 = (cj - ci).normalized()
					_pond_centers.append(mid)
					# Радиус — часть зазора между холмами, не весь gap_dist
					# (иначе пруд наедет на сами склоны).
					var saddle_radius: float = clampf(gap_dist * 0.16, 30.0, 110.0)
					_pond_radii.append(saddle_radius)
					_pond_depths.append(rng.randf_range(6.0, 16.0))
					_pond_axis.append(along_dir)
					# Вытягиваем пруд вдоль линии между холмами так, чтобы он
					# заполнял большую часть впадины — не круглое озерцо
					# посередине, а вытянутый "ручей между холмами".
					_pond_elongation.append(clampf(gap_dist / (saddle_radius * 2.2), 1.0, 3.2))
					placed_in_saddle = true
					break
		if placed_in_saddle:
			continue

		_pond_centers.append(Vector2(rng.randf_range(-world_extent, world_extent), rng.randf_range(-world_extent, world_extent)))
		_pond_radii.append(rng.randf_range(60.0, 180.0))
		_pond_depths.append(rng.randf_range(8.0, 22.0))
		# Раньше пруд был строго круглым в основе (только шум по углу мял
		# край). Теперь у КАЖДОГО пруда своя случайная ось и вытянутость —
		# как у холма-хребта — озеро становится вытянутой впадиной, а не
		# всегда "мятым кругом". 1.0..2.2 — от почти круглого до заметно
		# вытянутого, без экстремальных значений холмов-хребтов (там до 3.6),
		# чтобы вода не превращалась в узкую канаву.
		var pond_axis_angle: float = rng.randf_range(0.0, TAU)
		_pond_axis.append(Vector2(cos(pond_axis_angle), sin(pond_axis_angle)))
		_pond_elongation.append(rng.randf_range(1.0, 2.2))

## ---------------------------------------------------------------
## ДЕТЕРМИНИРОВАННАЯ СЕТКА ДЕРЕВЬЕВ (камни теперь отдельно, см. ниже — кластеры)
## ---------------------------------------------------------------
## Низкочастотная маска леса — независимый от рельефа шумовой слой (свой
## forest_noise, НЕ base_noise, чтобы не путать позицию леса с формой
## холмов на этом этапе). 0 = точно вне леса (редкие одиночные деревья),
## 1 = глубина лесного массива. smoothstep даёт мягкую опушку вместо стены
## на границе.
## Совмещение объектов (пункт 5 плана): у берега пруда лес спавнится даже
## там, где шумовое пятно леса его не "выбрало" — итоговая маска берёт
## МАКСИМУМ из шумового пятна и близости к воде, так вокруг прудов
## естественно нарастает прибрежная роща, а не только в отдельных
## независимых лесных пятнах.
func _forest_mask(x: float, z: float) -> float:
	var mask: float = 0.0
	if forest_noise:
		var n: float = forest_noise.get_noise_2d(x, z)
		mask = smoothstep(forest_mask_threshold - forest_mask_softness, forest_mask_threshold + forest_mask_softness, n)

	if forest_water_attraction_radius > 0.0 and not _pond_centers.is_empty():
		var nearest_shore_dist: float = INF
		for i in range(_pond_centers.size()):
			# Приближённая (не точная эллиптическая) дистанция до берега —
			# для бонусной маски этого достаточно, не нужна геометрическая
			# точность, как в самом рельефе.
			var d: float = Vector2(x, z).distance_to(_pond_centers[i]) - _pond_radii[i]
			nearest_shore_dist = minf(nearest_shore_dist, d)
		var water_bonus: float = 1.0 - smoothstep(0.0, forest_water_attraction_radius, nearest_shore_dist)
		mask = maxf(mask, water_bonus)

	return mask

func _make_tree_entry(rng: RandomNumberGenerator, gx: float, gz: float) -> Variant:
	if _tree_model_templates.is_empty():
		return null   # tree_scene не назначен в инспекторе (или в нём нет мешей) — не расставляем сломанные пропсы
	var h: float = _height(gx, gz)
	if h < 1.5 or h > 16.0:
		return null
	# Готовая модель (назначается в инспекторе, см. tree_scene) + случайный
	# масштаб — вариативность теперь только выбор модели и размер, без
	# процедурной геометрии. tree_height_mult — отдельная вариативность по
	# высоте поверх общего масштаба (см. tree_height_variance), чтобы деревья
	# не были просто уменьшенными/увеличенными копиями друг друга.
	return {
		"type": "tree", "gx": gx, "gz": gz, "h": h,
		"rot": Vector3(0, rng.randf_range(0, TAU), 0),
		"model_kind": rng.randi_range(0, _tree_model_templates.size() - 1),
		"tree_scale": rng.randf_range(tree_scale_min, tree_scale_max),
		"tree_height_mult": 1.0 + rng.randf_range(-tree_height_variance, tree_height_variance),
	}

func _resolve_prop_cell(cell_x: int, cell_z: int, prop_factor: float = 1.0) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(hash(Vector3i(cell_x, cell_z, 777))) ^ world_seed
	var results: Array = []

	var roll: float = rng.randf()
	var center_x: float = (cell_x + 0.5) * prop_cell_size
	var center_z: float = (cell_z + 0.5) * prop_cell_size
	var jitter_x: float = rng.randf_range(-prop_cell_size * 0.4, prop_cell_size * 0.4)
	var jitter_z: float = rng.randf_range(-prop_cell_size * 0.4, prop_cell_size * 0.4)
	var gx: float = center_x + jitter_x
	var gz: float = center_z + jitter_z

	if Vector2(gx, gz).length() < safe_zone_radius:
		return results

	# Внутри маски леса шанс "эта ячейка занята деревьями" резко выше
	# (forest_tree_chance), снаружи — редкая одиночность, как и было раньше
	# (tree_chance). Ячейка внутри маски всё ещё может промахнуться (roll не
	# выпал) — так лес не превращается в идеально сплошную стену без просветов.
	var mask: float = _forest_mask(gx, gz)
	var effective_tree_chance: float = lerp(tree_chance, forest_tree_chance, mask) * prop_factor

	if roll >= effective_tree_chance:
		return results

	# Максимум плотности одной независимой ячейки — 1 дерево на 16×16м, этого
	# физически мало для "настоящего лесного массива". Внутри леса (mask > 0)
	# ячейка даёт не одно дерево, а целую группу вокруг себя — та же идея,
	# что уже работает у камней-семей (_make_rock_entry/family). Вне леса
	# (mask ~ 0) count вырождается в 1 — старое поведение не меняется.
	var count: int = 1
	if mask > 0.0:
		count = int(round(lerp(1.0, float(rng.randi_range(tree_forest_cluster_min, tree_forest_cluster_max)), mask)))

	for i in range(count):
		var tx: float = gx
		var tz: float = gz
		if i > 0:
			var ang: float = rng.randf_range(0.0, TAU)
			var dist: float = rng.randf_range(0.0, tree_forest_cluster_spread)
			tx += cos(ang) * dist
			tz += sin(ang) * dist
		var entry: Variant = _make_tree_entry(rng, tx, tz)
		if entry != null:
			results.append(entry)

	return results

## ---------------------------------------------------------------
## КЛАСТЕРНЫЙ СПАВН КАМНЕЙ — макро-ячейка 48м (prop_cell_size * 3)
## ---------------------------------------------------------------
## На одну макро-ячейку — один бросок "типа скопления": пусто / одиночный
## камень / семья из rock_family_min..rock_family_max камней вокруг общего
## якоря. Читается как настоящее нагромождение, а не равномерная россыпь.
func _rock_macro_cell_size() -> float:
	return prop_cell_size * 3.0

func _make_rock_entry(rng: RandomNumberGenerator, gx: float, gz: float, h: float, is_anchor: bool = false) -> Dictionary:
	var kind: int = rng.randi_range(0, 2)   # 0=галька, 1=валун, 2=скальный обломок
	var base_scale: Vector3
	match kind:
		0:
			base_scale = Vector3(rng.randf_range(0.8, 1.6), rng.randf_range(0.4, 0.7), rng.randf_range(0.8, 1.6))
		2:
			base_scale = Vector3(rng.randf_range(1.8, 3.2), rng.randf_range(2.2, 4.0), rng.randf_range(1.8, 3.2))
		_:
			base_scale = Vector3(rng.randf_range(2.0, 4.0), rng.randf_range(1.5, 3.0), rng.randf_range(2.0, 4.0))
	if is_anchor:
		base_scale *= rng.randf_range(1.2, 1.6)   # якорь семьи — самый крупный камень в группе
	return {
		"type": "rock", "gx": gx, "gz": gz, "h": h, "rock_kind": kind,
		"rot": Vector3(rng.randf_range(-0.1, 0.1), rng.randf_range(0, TAU), 0),
		"scale": base_scale,
	}

## Локальный уклон рельефа (м подъёма / м расстояния) через центральную
## разность по обеим осям — используется, чтобы камни предпочитали склоны,
## а не ровные луга (см. rock_slope_reference/rock_slope_empty_reduction).
func _local_slope(x: float, z: float) -> float:
	var eps: float = 2.5
	var h_c: float = _height(x, z)
	var h_x: float = _height(x + eps, z)
	var h_z: float = _height(x, z + eps)
	var dhx: float = (h_x - h_c) / eps
	var dhz: float = (h_z - h_c) / eps
	return sqrt(dhx * dhx + dhz * dhz)

func _resolve_rock_macro_cell(macro_x: int, macro_z: int, prop_factor: float = 1.0) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(hash(Vector3i(macro_x, macro_z, 4242))) ^ world_seed
	var macro_size: float = _rock_macro_cell_size()
	var center_x: float = (macro_x + 0.5) * macro_size
	var center_z: float = (macro_z + 0.5) * macro_size
	var roll: float = rng.randf()
	var results: Array = []

	# Совмещение объектов: на склоне шанс "пусто" ощутимо ниже — камни
	# скапливаются у подножий и на боках холмов, ровный луг остаётся
	# заметно чище от камней, как и в природе.
	var slope: float = _local_slope(center_x, center_z)
	var slope_factor: float = clampf(slope / rock_slope_reference, 0.0, 1.0)
	var effective_empty_chance: float = rock_cluster_empty_chance - slope_factor * rock_slope_empty_reduction
	# Прореживание по дистанции: сдвигаем шанс "пусто" к 1.0 пропорционально
	# тому, насколько prop_factor < 1.0 (дальние чанки) — при prop_factor=1.0
	# (рядом с игроком) ничего не меняется.
	effective_empty_chance = lerp(1.0, effective_empty_chance, prop_factor)

	if roll < effective_empty_chance:
		return results

	if roll < effective_empty_chance + rock_cluster_single_chance:
		# Одиночный камень — случайное смещение внутри макро-ячейки (не в центре,
		# иначе будет видно регулярную сетку).
		var jx: float = rng.randf_range(-macro_size * 0.5 + 2.0, macro_size * 0.5 - 2.0)
		var jz: float = rng.randf_range(-macro_size * 0.5 + 2.0, macro_size * 0.5 - 2.0)
		var gx: float = center_x + jx
		var gz: float = center_z + jz
		if Vector2(gx, gz).length() < safe_zone_radius:
			return results
		var h: float = _height(gx, gz)
		if h < -1.0:
			return results
		results.append(_make_rock_entry(rng, gx, gz, h))
		return results

	# Семья камней вокруг общего якоря.
	var anchor_jx: float = rng.randf_range(-macro_size * 0.5 + 8.0, macro_size * 0.5 - 8.0)
	var anchor_jz: float = rng.randf_range(-macro_size * 0.5 + 8.0, macro_size * 0.5 - 8.0)
	var anchor_x: float = center_x + anchor_jx
	var anchor_z: float = center_z + anchor_jz
	if Vector2(anchor_x, anchor_z).length() < safe_zone_radius:
		return results
	var count: int = rng.randi_range(rock_family_min, rock_family_max)
	for i in range(count):
		var ang: float = rng.randf_range(0.0, TAU)
		var is_anchor: bool = i == 0
		var dist: float = rng.randf_range(0.0, rock_family_spread) * (0.25 if is_anchor else 1.0)
		var gx: float = anchor_x + cos(ang) * dist
		var gz: float = anchor_z + sin(ang) * dist
		var h: float = _height(gx, gz)
		if h < -1.0:
			continue
		results.append(_make_rock_entry(rng, gx, gz, h, is_anchor))
	return results

func _owned_rock_macro_cells(min_x: float, max_x: float, min_z: float, max_z: float) -> Array[Vector2i]:
	var macro_size: float = _rock_macro_cell_size()
	var result: Array[Vector2i] = []
	var cell_x_start: int = int(floor(min_x / macro_size)) - 1
	var cell_x_end: int = int(floor(max_x / macro_size)) + 1
	var cell_z_start: int = int(floor(min_z / macro_size)) - 1
	var cell_z_end: int = int(floor(max_z / macro_size)) + 1

	for cx in range(cell_x_start, cell_x_end + 1):
		var center_x: float = (cx + 0.5) * macro_size
		if center_x < min_x or center_x >= max_x:
			continue
		for cz in range(cell_z_start, cell_z_end + 1):
			var center_z: float = (cz + 0.5) * macro_size
			if center_z < min_z or center_z >= max_z:
				continue
			result.append(Vector2i(cx, cz))
	return result

func _owned_prop_cells(min_x: float, max_x: float, min_z: float, max_z: float) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var cell_x_start: int = int(floor(min_x / prop_cell_size)) - 1
	var cell_x_end: int = int(floor(max_x / prop_cell_size)) + 1
	var cell_z_start: int = int(floor(min_z / prop_cell_size)) - 1
	var cell_z_end: int = int(floor(max_z / prop_cell_size)) + 1

	for cx in range(cell_x_start, cell_x_end + 1):
		var center_x: float = (cx + 0.5) * prop_cell_size
		if center_x < min_x or center_x >= max_x:
			continue
		for cz in range(cell_z_start, cell_z_end + 1):
			var center_z: float = (cz + 0.5) * prop_cell_size
			if center_z < min_z or center_z >= max_z:
				continue
			result.append(Vector2i(cx, cz))
	return result

## ---------------------------------------------------------------
## ЭТА ФУНКЦИЯ ВЫПОЛНЯЕТСЯ В ФОНОВОМ ПОТОКЕ (SUPER OPTIMIZED)
## ---------------------------------------------------------------
func _thread_generate_chunk(coord: Vector2i, chunk_resolution: float, grass_factor: float, prop_factor: float = 1.0) -> Dictionary:
	var segments: int = int(round(chunk_size * chunk_resolution))
	var vertex_count: int = segments + 1
	var step: float = chunk_size / float(segments)

	var world_offset_x: float = coord.x * chunk_size
	var world_offset_z: float = coord.y * chunk_size

	# --- ОПТИМИЗАЦИЯ 1: Локальный AABB куллинг холмов и прудов ---
	var local_hills_c: Array[Vector2] = []
	var local_hills_r: Array[float] = []
	var local_hills_h: Array[float] = []
	var local_hills_t: Array[int] = []
	var local_hills_ax: Array[Vector2] = []
	var local_hills_el: Array[float] = []
	for i in range(_hill_centers.size()):
		var hc: Vector2 = _hill_centers[i]
		var elong: float = _hill_elongation[i]
		# Радиус влияния хребта (type 2) растянут вдоль оси в `elong` раз —
		# куллинг-радиус ОБЯЗАН это учитывать, иначе дальний конец хребта
		# будет вырезан на границе чанка (новая "бритва" на стыке).
		var hr: float = _hill_radii[i] * 2.0 * elong
		var cx: float = clampf(hc.x, world_offset_x, world_offset_x + chunk_size)
		var cz: float = clampf(hc.y, world_offset_z, world_offset_z + chunk_size)
		if (hc.x - cx) * (hc.x - cx) + (hc.y - cz) * (hc.y - cz) <= hr * hr:
			local_hills_c.append(hc)
			local_hills_r.append(_hill_radii[i])
			local_hills_h.append(_hill_heights[i])
			local_hills_t.append(_hill_types[i])
			local_hills_ax.append(_hill_axis[i])
			local_hills_el.append(elong)

	var local_ponds_c: Array[Vector2] = []
	var local_ponds_r: Array[float] = []
	var local_ponds_d: Array[float] = []
	var local_ponds_ax: Array[Vector2] = []
	var local_ponds_el: Array[float] = []
	for i in range(_pond_centers.size()):
		var pc: Vector2 = _pond_centers[i]
		var pelong: float = _pond_elongation[i]
		# Как и у хребтов — радиус влияния растянут вдоль оси в `pelong` раз,
		# куллинг-радиус обязан это учитывать, иначе дальний конец вытянутого
		# пруда обрежется на границе чанка.
		var pr: float = _pond_radii[i] * 1.8 * pelong
		var cx: float = clampf(pc.x, world_offset_x, world_offset_x + chunk_size)
		var cz: float = clampf(pc.y, world_offset_z, world_offset_z + chunk_size)
		if (pc.x - cx) * (pc.x - cx) + (pc.y - cz) * (pc.y - cz) <= pr * pr:
			local_ponds_c.append(pc)
			local_ponds_r.append(_pond_radii[i])
			local_ponds_d.append(_pond_depths[i])
			local_ponds_ax.append(_pond_axis[i])
			local_ponds_el.append(pelong)

	var height_data := PackedFloat32Array()
	height_data.resize(vertex_count * vertex_count)

	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	vertices.resize(vertex_count * vertex_count)
	colors.resize(vertex_count * vertex_count)
	uvs.resize(vertex_count * vertex_count)

	for z_idx in range(vertex_count):
		for x_idx in range(vertex_count):
			var local_x: float = x_idx * step
			var local_z: float = z_idx * step
			var gx: float = world_offset_x + local_x
			var gz: float = world_offset_z + local_z

			var h: float = _local_height(gx, gz, local_hills_c, local_hills_r, local_hills_h, local_hills_t, local_hills_ax, local_hills_el, local_ponds_c, local_ponds_r, local_ponds_d, local_ponds_ax, local_ponds_el)
			var idx: int = z_idx * vertex_count + x_idx
			height_data[idx] = h

			vertices[idx] = Vector3(local_x, h, local_z)
			uvs[idx] = Vector2(local_x / chunk_size, local_z / chunk_size)

	# Второй проход — цвет. Уклон считается по УЖЕ ГОТОВЫМ соседним высотам
	# (центральная разность), без единого лишнего вызова _local_height — просто
	# чтение уже посчитанного массива. На краях чанка (нет соседа с одной
	# стороны) берём одностороннюю разность — на глаз незаметно, а лишней
	# синхронизации между соседними чанками ради идеального шва не требует.
	for z_idx in range(vertex_count):
		for x_idx in range(vertex_count):
			var idx: int = z_idx * vertex_count + x_idx
			var h: float = height_data[idx]

			var color := Color(0.24, 0.42, 0.18)
			if h < -4.0:
				color = Color(0.12, 0.22, 0.35)
			elif h < -1.5:
				color = Color(0.68, 0.62, 0.45)
			elif h > 20.0:
				color = Color(0.45, 0.45, 0.45)
			elif slope_coloring_enabled:
				var x0: int = maxi(x_idx - 1, 0)
				var x1: int = mini(x_idx + 1, segments)
				var z0: int = maxi(z_idx - 1, 0)
				var z1: int = mini(z_idx + 1, segments)
				var run_x: float = float(x1 - x0) * step
				var run_z: float = float(z1 - z0) * step
				var dh_dx: float = 0.0 if run_x <= 0.0 else (height_data[z_idx * vertex_count + x1] - height_data[z_idx * vertex_count + x0]) / run_x
				var dh_dz: float = 0.0 if run_z <= 0.0 else (height_data[z1 * vertex_count + x_idx] - height_data[z0 * vertex_count + x_idx]) / run_z
				var slope_normal_y: float = Vector3(-dh_dx, 1.0, -dh_dz).normalized().y
				var flatness: float = smoothstep(slope_steep_threshold, slope_flat_threshold, slope_normal_y)
				color = slope_rock_color.lerp(color, flatness)

			colors[idx] = color

	var indices := PackedInt32Array()
	for z_idx in range(segments):
		for x_idx in range(segments):
			var row0: int = z_idx * vertex_count
			var row1: int = (z_idx + 1) * vertex_count
			indices.append(row0 + x_idx)
			indices.append(row0 + (x_idx + 1))
			indices.append(row1 + x_idx)
			indices.append(row0 + (x_idx + 1))
			indices.append(row1 + (x_idx + 1))
			indices.append(row1 + x_idx)

	var arr_mesh := ArrayMesh.new()
	var mesh_arrays: Array = []
	mesh_arrays.resize(Mesh.ARRAY_MAX)
	mesh_arrays[Mesh.ARRAY_VERTEX] = vertices
	mesh_arrays[Mesh.ARRAY_COLOR] = colors
	mesh_arrays[Mesh.ARRAY_TEX_UV] = uvs
	mesh_arrays[Mesh.ARRAY_INDEX] = indices
	arr_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh_arrays)

	var st := SurfaceTool.new()
	st.create_from(arr_mesh, 0)
	st.generate_normals()
	var final_mesh: ArrayMesh = st.commit()

	var height_shape := HeightMapShape3D.new()
	height_shape.map_width = vertex_count
	height_shape.map_depth = vertex_count
	height_shape.map_data = height_data

	# --- Кэшируем позиции пропсов с пограничным запасом ---
	# ВАЖНО: теперь на "свой" проп собираются только компактные ЧИСЛА (позиция/
	# поворот/масштаб), а НЕ геометрия — вся геометрия общая (см. _prepare_shared_meshes).
	var calculated_props: Array = []
	var all_nearby_props_pos: Array[Vector2] = []

	# --- Деревья: старая детерминированная сетка 16м, независимый бросок на ячейку ---
	var expanded_cells: Array[Vector2i] = _owned_prop_cells(
		world_offset_x - 16.0, world_offset_x + chunk_size + 16.0,
		world_offset_z - 16.0, world_offset_z + chunk_size + 16.0
	)

	for cell in expanded_cells:
		var cell_props: Array = _resolve_prop_cell(cell.x, cell.y, prop_factor)
		if cell_props.is_empty():
			continue

		var center_x: float = (cell.x + 0.5) * prop_cell_size
		var center_z: float = (cell.y + 0.5) * prop_cell_size
		var cell_owned: bool = center_x >= world_offset_x and center_x < world_offset_x + chunk_size and \
			center_z >= world_offset_z and center_z < world_offset_z + chunk_size

		for prop in cell_props:
			all_nearby_props_pos.append(Vector2(prop["gx"], prop["gz"]))

			if cell_owned:
				var local_pos := Vector3(prop["gx"] - world_offset_x, prop["h"], prop["gz"] - world_offset_z)
				calculated_props.append({
					"type": "tree",
					"pos": Vector3(local_pos.x, local_pos.y - 0.5, local_pos.z),
					"rot": prop["rot"],
					"model_kind": prop["model_kind"],
					"tree_scale": prop["tree_scale"],
					"tree_height_mult": prop["tree_height_mult"],
				})

	# --- Камни: кластерная логика, макро-ячейка 48м (см. _resolve_rock_macro_cell) ---
	var macro_size: float = _rock_macro_cell_size()
	var expanded_macro_cells: Array[Vector2i] = _owned_rock_macro_cells(
		world_offset_x - macro_size, world_offset_x + chunk_size + macro_size,
		world_offset_z - macro_size, world_offset_z + chunk_size + macro_size
	)

	for macro_cell in expanded_macro_cells:
		var rocks: Array = _resolve_rock_macro_cell(macro_cell.x, macro_cell.y, prop_factor)
		if rocks.is_empty():
			continue

		var owner_center_x: float = (macro_cell.x + 0.5) * macro_size
		var owner_center_z: float = (macro_cell.y + 0.5) * macro_size
		var owned_by_this_chunk: bool = owner_center_x >= world_offset_x and owner_center_x < world_offset_x + chunk_size and \
			owner_center_z >= world_offset_z and owner_center_z < world_offset_z + chunk_size

		for rock in rocks:
			all_nearby_props_pos.append(Vector2(rock["gx"], rock["gz"]))
			if not owned_by_this_chunk:
				continue
			var local_pos := Vector3(rock["gx"] - world_offset_x, rock["h"], rock["gz"] - world_offset_z)
			calculated_props.append({
				"type": "rock",
				"rock_kind": rock["rock_kind"],
				"pos": Vector3(local_pos.x, local_pos.y - 0.4, local_pos.z),
				"rot": rock["rot"],
				"scale": rock["scale"],
			})

	# --- Трава (билинейная интерполяция высот, плоский массив пропсов) ---
	var grass_transforms: Array[Transform3D] = []
	if true:  # раньше — "if grass_mesh:"; трава теперь процедурная и строится всегда, см. _cached_grass_mesh
		var grass_cell_size: float = 1.0 / sqrt(max(grass_density_per_m2, 0.01))
		var gx_start: int = int(floor(world_offset_x / grass_cell_size))
		var gx_end: int = int(floor((world_offset_x + chunk_size) / grass_cell_size))
		var gz_start: int = int(floor(world_offset_z / grass_cell_size))
		var gz_end: int = int(floor((world_offset_z + chunk_size) / grass_cell_size))

		for gcx in range(gx_start, gx_end + 1):
			var cell_center_x: float = (gcx + 0.5) * grass_cell_size
			if cell_center_x < world_offset_x or cell_center_x >= world_offset_x + chunk_size:
				continue
			for gcz in range(gz_start, gz_end + 1):
				var cell_center_z: float = (gcz + 0.5) * grass_cell_size
				if cell_center_z < world_offset_z or cell_center_z >= world_offset_z + chunk_size:
					continue

				var grng := RandomNumberGenerator.new()
				grng.seed = int(hash(Vector3i(gcx, gcz, 555))) ^ world_seed
				if grng.randf() > grass_place_chance * grass_factor:
					continue

				var jx: float = grng.randf_range(-grass_cell_size * 0.5, grass_cell_size * 0.5)
				var jz: float = grng.randf_range(-grass_cell_size * 0.5, grass_cell_size * 0.5)
				var world_gx: float = cell_center_x + jx
				var world_gz: float = cell_center_z + jz

				var under_prop: bool = false
				var p_test := Vector2(world_gx, world_gz)
				for ppos in all_nearby_props_pos:
					if p_test.distance_squared_to(ppos) < 12.25:
						under_prop = true
						break
				if under_prop:
					continue

				var local_gx: float = world_gx - world_offset_x
				var local_gz: float = world_gz - world_offset_z

				var fx: float = (local_gx / chunk_size) * segments
				var fz: float = (local_gz / chunk_size) * segments

				var x0: int = clampi(int(floor(fx)), 0, segments - 1)
				var z0: int = clampi(int(floor(fz)), 0, segments - 1)
				var x1: int = x0 + 1
				var z1: int = z0 + 1

				var tx: float = fx - x0
				var tz: float = fz - z0

				var h00: float = height_data[z0 * vertex_count + x0]
				var h10: float = height_data[z0 * vertex_count + x1]
				var h01: float = height_data[z1 * vertex_count + x0]
				var h11: float = height_data[z1 * vertex_count + x1]

				var h: float = lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)

				if h <= 0.4 or h >= 16.0:
					continue

				var t := Transform3D()
				t = t.rotated(Vector3.UP, grng.randf_range(0, TAU))
				# Горизонтальный (ширина листа) и вертикальный (высота) разброс
				# теперь РАЗДЕЛЕНЫ — раньше один общий "s" на все оси делал
				# высокие травинки заодно и шире, что читалось скорее как
				# "разного размера копии", а не естественный разнобой высоты
				# на одной и той же грядке.
				var s_xz: float = grng.randf_range(0.85, 1.15)
				var s_y: float = grng.randf_range(0.75, 1.3)
				t = t.scaled(Vector3(s_xz, s_y, s_xz))
				# Переменная глубина посадки основания в землю — тот самый
				# "садить нижнюю точку на разной высоте", который просили:
				# добавляет разнобой силуэта поверх разброса по s_y, не
				# трогая саму геометрию/масштаб.
				var sink: float = grng.randf_range(0.02, 0.22)
				t.origin = Vector3(local_gx, h - sink, local_gz)
				grass_transforms.append(t)

	# Упаковка в PackedFloat32Array — здесь, в ФОНОВОМ потоке, не на главном.
	# Раньше это делалось на главном потоке в _build_grass_multimesh за один
	# цикл на десятки тысяч травинок и было основным источником фризов сборки
	# чанка (см. диагностику [assemble-slow] — grass=8-55мс). Упаковка не
	# трогает RenderingServer/движковые API, только математику — безопасно
	# считать в потоке. Главному потоку остаётся только mm.buffer = ... —
	# одно быстрое присваивание вместо цикла по всем инстансам.
	var grass_count: int = grass_transforms.size()
	var grass_buffer: PackedFloat32Array = _pack_transforms_buffer(grass_transforms)

	return {
		"coord": coord,
		"mesh": final_mesh,
		"height_shape": height_shape,
		"step": step,
		"props": calculated_props,
		"grass_count": grass_count,
		"grass_buffer": grass_buffer,
	}

## ---------------------------------------------------------------
## СБОРКА В ГЛАВНОМ ПОТОКЕ
## ---------------------------------------------------------------
## Временная диагностика фризов (см. CLAUDE.md, раздел производительности) —
## печатает только если конкретный шаг занял дольше ASSEMBLE_LOG_THRESHOLD_MS,
## чтобы не спамить консоль на каждый недорогой чанк. Террейн+коллизия
## (быстрый, синхронный путь) и контент (пропсы/деревья/коллизия-пропсов/
## трава, разнесённый по кадрам через _content_queue) логируются раздельно —
## "[assemble-slow]" и "[content-slow]" соответственно, см. _assemble_chunk_in_main_thread/_process_content_queue.
const ASSEMBLE_LOG_THRESHOLD_MS: float = 8.0

func _assemble_chunk_in_main_thread(data: Dictionary) -> void:
	var t_start: int = Time.get_ticks_usec()

	var chunk_node := Node3D.new()
	chunk_node.name = "Chunk_%d_%d" % [data.coord.x, data.coord.y]
	_active_chunks[data.coord] = chunk_node
	add_child(chunk_node)
	chunk_node.global_position = Vector3(data.coord.x * chunk_size, 0, data.coord.y * chunk_size)

	# Плавное появление — через встроенный дизеринг-фейд GeometryInstance3D.transparency
	# (1.0=невидим, 0.0=непрозрачен), НЕ через дублирование материала + alpha-blend,
	# как было раньше (fade_material = terrain_material.duplicate() на КАЖДЫЙ чанк).
	# На реальном телефоне (Poco X3 NFC, Adreno 618) это дублирование давало
	# 50-90мс хитч НА КАЖДЫЙ вновь собранный чанк (см. [assemble-slow] в
	# CLAUDE.md, "terrain=..." — постоянно, не только при первой загрузке) —
	# судя по всему, создание нового Material-ресурса (6 текстур, трипланар)
	# на мобильном Vulkan-драйвере стоит ощутимо дороже, чем на десктопе.
	# terrain_material теперь ОБЩИЙ (не дублируется), а transparency — свойство
	# конкретного MeshInstance3D, не материала, поэтому несколько одновременно
	# фейдящихся чанков могут независимо иметь разный transparency, деля один
	# и тот же Material. Дизеринг остаётся в opaque-очереди рендера (в отличие
	# от alpha-блендинга) — заодно снимает саму причину, из-за которой раньше
	# требовался depth_draw_mode=DEPTH_DRAW_ALWAYS.
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = data.mesh
	if terrain_material:
		mesh_instance.material_override = terrain_material
	mesh_instance.transparency = 1.0
	chunk_node.add_child(mesh_instance)
	_fading_chunks.append({"kind": "transparency", "node": mesh_instance, "elapsed": 0.0, "duration": fade_in_duration})

	var static_body := StaticBody3D.new()
	var collision_shape := CollisionShape3D.new()
	collision_shape.shape = data.height_shape
	collision_shape.scale = Vector3(data.step, 1.0, data.step)
	collision_shape.position = Vector3(chunk_size * 0.5, 0, chunk_size * 0.5)
	static_body.add_child(collision_shape)
	chunk_node.add_child(static_body)
	# Коллизия НИКОГДА не масштабируется/не участвует в фейд-анимации — она должна
	# быть на 100% готова и на правильном месте сразу же, страховочный пол выше
	# не пускает игрока ниже неё до полной сборки в любом случае.

	var t_core_ms: float = (Time.get_ticks_usec() - t_start) / 1000.0
	if t_core_ms >= ASSEMBLE_LOG_THRESHOLD_MS:
		print("[assemble-slow] coord=", data.coord, " terrain+collision=", t_core_ms, "ms")

	# --- Контент (пропсы/деревья/коллизия-пропсов/трава) ---
	# НЕ строится здесь синхронно — раньше всё строилось разом в этом же вызове,
	# и в плотных лесных/каменистых чанках это давало один фриз до ~100мс на
	# телефоне (деревья/коллизия пропсов, см. CLAUDE.md, раунд 5) вместо
	# нескольких маленьких шагов, размазанных по нескольким кадрам. Вместо
	# этого — каждый "вид контента" становится ОТДЕЛЬНОЙ задачей в общей
	# очереди _content_queue, разбираемой по max_content_steps_per_frame штук
	# за кадр в _process_content_queue(), а не по одному целому чанку за раз.
	var content_tasks: Array[Dictionary] = []
	if not data.props.is_empty():
		content_tasks.append({"kind": "props", "chunk_node": chunk_node, "props": data.props})
		content_tasks.append({"kind": "trees", "chunk_node": chunk_node, "props": data.props})
		content_tasks.append({"kind": "props_collision", "chunk_node": chunk_node, "props": data.props})
	if data.grass_count > 0:
		content_tasks.append({"kind": "grass", "chunk_node": chunk_node, "grass_count": data.grass_count, "grass_buffer": data.grass_buffer})

	if content_tasks.is_empty():
		_on_chunk_content_done()
	else:
		var chunk_id: int = chunk_node.get_instance_id()
		_chunk_content_remaining[chunk_id] = content_tasks.size()
		for task in content_tasks:
			task["chunk_id"] = chunk_id
			_content_queue.append(task)

	if not _player_safety_applied and data.coord == _current_player_chunk and _player:
		_player_safety_applied = true
		var safe_h: float = _height(_player.global_position.x, _player.global_position.z) + 1.0
		if _player.global_position.y < safe_h:
			_player.global_position.y = safe_h


## Разбирает до max_content_steps_per_frame задач очереди контента за кадр —
## по одному "виду контента" одного чанка за шаг (пропсы / деревья / коллизия
## пропсов / трава), а не весь чанк целиком синхронно, как было раньше.
func _process_content_queue() -> void:
	var steps: int = 0
	while steps < max_content_steps_per_frame and not _content_queue.is_empty():
		var task: Dictionary = _content_queue.pop_front()
		steps += 1
		var chunk_node: Node3D = task.get("chunk_node")
		if is_instance_valid(chunk_node):
			var t_step: int = Time.get_ticks_usec()
			match task.kind:
				"props":
					# Камни: transparency-дизеринг на каждом MultiMeshInstance3D
					# (по силуэту), а не scale_grow всего контейнера — раньше
					# рост от 0.05 до 1.0 масштабировал ВЕСЬ props_node от его
					# origin (угол чанка), из-за чего камни визуально "вылетали"
					# из угла к своей настоящей позиции по мере роста масштаба
					# — читалось не как плавное появление, а как посторонняя
					# анимация. Дизеринг не двигает узел вообще, только альфа.
					var props_node: Node3D = _build_props_multimesh(task.props)
					props_node.name = "Props"
					chunk_node.add_child(props_node)
					for child in props_node.get_children():
						if child is GeometryInstance3D:
							child.transparency = 1.0
							_fading_chunks.append({"kind": "transparency", "node": child, "elapsed": 0.0, "duration": content_fade_in_duration})
				"trees":
					# Деревья: transparency-фейд, НЕ scale_grow (см. историю бага
					# "перелёт через полчанка" у роста от угла чанка — tree_visibility_end
					# выше). MultiMeshInstance3D — тоже GeometryInstance3D, transparency
					# работает на нём так же, как на террейне: не двигает/не
					# масштабирует модель, только дизерит альфу.
					var trees_node := _build_trees_container(task.props)
					if trees_node:
						trees_node.name = "Trees"
						chunk_node.add_child(trees_node)
						for child in trees_node.get_children():
							if child is GeometryInstance3D:
								child.transparency = 1.0
								_fading_chunks.append({"kind": "transparency", "node": child, "elapsed": 0.0, "duration": content_fade_in_duration})
				"props_collision":
					# Коллизия пропсов — готова сразу на полном размере, не
					# участвует в фейд-анимации (страховка не должна ждать,
					# пока что-то "вырастет"/проявится).
					var props_collision := _build_props_collision(task.props)
					if props_collision:
						chunk_node.add_child(props_collision)
				"grass":
					var grass_node: MultiMeshInstance3D = _build_grass_multimesh(task.grass_count, task.grass_buffer)
					grass_node.scale = Vector3.ONE * prop_grow_start_scale
					chunk_node.add_child(grass_node)
					_fading_chunks.append({"kind": "scale_grow", "node": grass_node, "elapsed": 0.0, "duration": content_fade_in_duration})
					# Синхронизация (шаг 1) — гейт по категории, ОРТОГОНАЛЬНЫЙ
					# дизеринг-фейду выше: .visible не трогает scale/transparency,
					# просто скрывает/показывает узел целиком поверх них.
					grass_node.visible = _grass_synced_cache
					_grass_nodes.append(grass_node)
			var t_step_ms: float = (Time.get_ticks_usec() - t_step) / 1000.0
			if t_step_ms >= ASSEMBLE_LOG_THRESHOLD_MS:
				print("[content-slow] kind=", task.kind, " ", t_step_ms, "ms")
		# else: чанк уже выгружен раньше, чем эта задача дошла до исполнения —
		# просто пропускаем, ничего не строим на невалидном узле.

		var chunk_id: int = task.get("chunk_id", -1)
		if _chunk_content_remaining.has(chunk_id):
			_chunk_content_remaining[chunk_id] -= 1
			if _chunk_content_remaining[chunk_id] <= 0:
				_chunk_content_remaining.erase(chunk_id)
				_on_chunk_content_done()


## Единая точка учёта "чанк полностью готов, включая контент" — используется
## гейтом загрузочного экрана (world_ready). Раньше засчитывалось сразу после
## террейна+коллизии, до того, как контент вообще начинал строиться — экран
## загрузки мог закрыться до появления пропсов/деревьев/травы стартовых чанков.
func _on_chunk_content_done() -> void:
	if not _world_ready_fired:
		_initial_chunks_assembled += 1
		print("[world_ready] content done, progress=", _initial_chunks_assembled, "/", _initial_chunks_needed)
		if _initial_chunks_assembled >= _initial_chunks_needed:
			_world_ready_fired = true
			print("EMITTING world_ready, assembled: ", _initial_chunks_assembled, " needed: ", _initial_chunks_needed)
			emit_signal("world_ready")

## Камни батчатся через MultiMeshInstance3D (максимум 3 узла на чанк, по числу
## силуэтов). Деревья ТОЖЕ батчатся через MultiMesh, по одному
## MultiMeshInstance3D на model_kind (см. _build_trees_container ниже) — этот
## комментарий раньше утверждал обратное ("НЕ батчатся, отдельный Node3D на
## дерево"), что было верно ДО перехода на MultiMesh (см. историю правок в
## CLAUDE.md, "деревья батчатся через MultiMesh" — устранило всплески
## 15-28мс на лесных чанках).
## Коллизия камней — один StaticBody3D на чанк, по одному CollisionShape3D на
## инстанс с ОБЩИМ (переиспользуемым) Shape3D-ресурсом на силуэт. Коллизия
## дерева — тоже в этом StaticBody3D, приближённый цилиндр по AABB модели
## (см. _prepare_tree_models), крона коллизии не имеет.
func _build_props_collision(props: Array) -> StaticBody3D:
	var has_any: bool = false
	for p in props:
		if p.type == "rock" or p.type == "tree":
			has_any = true
			break
	if not has_any:
		return null

	var body := StaticBody3D.new()
	body.name = "PropsCollision"

	for p in props:
		if p.type == "rock":
			var kind: int = clampi(int(p.rock_kind), 0, _cached_rock_shapes.size() - 1)
			# kind=0 (галька) — самый мелкий силуэт, чисто декоративный, не
			# несёт геймплейного смысла как препятствие. В плотных кластерах
			# камней (rock_family до 9 штук на макро-ячейку) отдельный
			# CollisionShape3D на КАЖДУЮ гальку заметно раздувал число фигур
			# на чанк — на реальном телефоне (Jolt Physics) регистрация формы
			# оказалась ощутимо дороже, чем на десктопе (см. CLAUDE.md,
			# props_collision/collision до 25-30мс на плотных чанках). Валун
			# и скальный обломок (kind 1/2) коллизию сохраняют — они крупнее
			# и реально мешают проходу.
			if kind == 0:
				continue
			var cs := CollisionShape3D.new()
			cs.shape = _cached_rock_shapes[kind]
			cs.transform = Transform3D(Basis.from_euler(p.rot).scaled(p.scale), p.pos)
			body.add_child(cs)
		elif p.type == "tree":
			if _tree_collision_unit_shapes.is_empty():
				continue   # модели не загрузились (см. _prepare_tree_models) — без коллизии, но не падаем
			var kind: int = clampi(int(p.model_kind), 0, _tree_collision_unit_shapes.size() - 1)
			var size: Vector2 = _tree_collision_sizes[kind]   # x=радиус(м), y=высота(м) при tree_scale=1
			var s: float = p.tree_scale
			var h_mult: float = p.tree_height_mult
			var cs := CollisionShape3D.new()
			cs.shape = _tree_collision_unit_shapes[kind]   # radius=1,height=1 — реальный размер даёт transform.scale ниже
			cs.transform = Transform3D(Basis.from_euler(p.rot).scaled(Vector3(size.x * s, size.y * s * h_mult, size.x * s)), p.pos + Vector3(0, size.y * s * h_mult * 0.5, 0))
			body.add_child(cs)

	return body

func _build_props_multimesh(props: Array) -> Node3D:
	var container := Node3D.new()

	# По одному массиву трансформов на каждый силуэт камня — индекс совпадает
	# с _cached_rock_meshes (0=галька, 1=валун, 2=скальный обломок).
	var rock_transforms_by_kind: Array = [
		[] as Array[Transform3D], [] as Array[Transform3D], [] as Array[Transform3D]
	]
	for p in props:
		if p.type == "rock":
			var t := Transform3D(Basis.from_euler(p.rot).scaled(p.scale), p.pos)
			var kind: int = clampi(int(p.rock_kind), 0, 2)
			rock_transforms_by_kind[kind].append(t)

	var rock_names: Array[String] = ["Rocks_Pebble", "Rocks_Boulder", "Rocks_Shard"]
	for kind in range(3):
		var transforms: Array[Transform3D] = rock_transforms_by_kind[kind]
		if not transforms.is_empty() and kind < _cached_rock_meshes.size():
			container.add_child(_make_multimesh_instance(rock_names[kind], _cached_rock_meshes[kind], transforms))

	return container

## Деревья — ОТДЕЛЬНЫЙ узел от _build_props_multimesh, НЕ участвует в
## scale-анимации (prop_grow_start_scale) — тот эффект масштабирует ВЕСЬ
## контейнер от его origin (угол чанка), для дерева в полный рост это давало
## откровенный "прилёт" модели через полчанка на свою позицию при загрузке
## (по той же причине камни в _process_content_queue тоже больше НЕ растут по
## scale — см. историю там). Появление деревьев теперь через
## GeometryInstance3D.transparency (дизеринг), назначается в вызывающем коде
## (_process_content_queue), не здесь — эта функция просто строит геометрию.
##
## Батчится через MultiMesh, по одному MultiMeshInstance3D на model_kind (было
## per-node duplicate() — в густых лесных чанках это давало всплески 15-28мс
## на сборку одного чанка, см. диагностику [assemble-slow] в CLAUDE.md).
## Материал общий на весь model_kind (ствол/крона), не per-дерево — батчинг
## этому не мешает, per-инстансовая кастомизация материала не поддерживалась
## и раньше.
func _build_trees_container(props: Array) -> Node3D:
	if _tree_model_templates.is_empty():
		return null   # модели не загрузились (см. _prepare_tree_models) — без деревьев, но не падаем

	var transforms_by_kind: Array = []
	for i in range(_tree_model_templates.size()):
		transforms_by_kind.append([] as Array[Transform3D])

	for p in props:
		if p.type != "tree":
			continue
		var kind: int = clampi(int(p.model_kind), 0, _tree_model_templates.size() - 1)
		var tree_scale_vec := Vector3(p.tree_scale, p.tree_scale * p.tree_height_mult, p.tree_scale)
		var placement := Transform3D(Basis.from_euler(p.rot).scaled(tree_scale_vec), p.pos)
		# MultiMesh даёт только ОДИН transform на инстанс — совмещаем размещение
		# с поправкой импорта (поворот/ground_offset), однократно посчитанной
		# в _prepare_tree_models и хранящейся в transform шаблона.
		transforms_by_kind[kind].append(placement * _tree_model_templates[kind].transform)

	var has_any: bool = false
	for arr in transforms_by_kind:
		if not arr.is_empty():
			has_any = true
			break
	if not has_any:
		return null

	var container := Node3D.new()
	for kind in range(_tree_model_templates.size()):
		var transforms: Array[Transform3D] = transforms_by_kind[kind]
		if transforms.is_empty():
			continue
		# Меш с уже запечёнными override-материалами — посчитан один раз в
		# _prepare_tree_models (_tree_model_render_meshes), не на каждую
		# сборку чанка.
		# tree_visibility_end/margin — дальность отсечения, подобранная под уже
		# непрозрачный на этой дистанции туман сцены (см. комментарий у
		# tree_visibility_end выше). Раньше здесь стояло 0.0, 0.0 (без отсечения
		# вообще) — деревья рендерились и отбрасывали тени далеко за туманом,
		# где их всё равно не видно.
		# ВАЖНО: fade_mode=FADE_DISABLED (резкое скрытие), а НЕ FADE_SELF
		# (дизеринг), как у камней/травы. Дизеринг-дизеринг сначала стоял и
		# здесь, но вызвал видимый регресс — кроны деревьев (материалы из
		# импортированной модели, дублированные под override-текстуры в
		# _prepare_tree_models) рендерились "рвано"/частично на границе
		# дизеринг-фейда. Резкий pop на дистанции, где и так уже туман
		# (fog_density=1.0), визуально незаметен — не нужен дизеринг ради
		# него, только его риск.
		var mmi := _make_multimesh_instance("Tree_%d" % kind, _tree_model_render_meshes[kind], transforms, tree_visibility_end, tree_visibility_margin, GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED)
		container.add_child(mmi)

	return container

## Пишет трансформы напрямую в MultiMesh.buffer одним куском, вместо цикла
## set_instance_transform(idx, ...) — тот вызов идёт через Variant-обёртку с
## проверками на каждый инстанс и на тысячах травинок/камней на чанк давал
## реальные фризы сборки (см. диагностику [assemble-slow] в CLAUDE.md).
## Формат буфера TRANSFORM_3D — 12 float на инстанс, построчно: см.
## https://docs.godotengine.org/en/stable/classes/class_multimesh.html#class-multimesh-property-buffer
static func _pack_transforms_buffer(transforms: Array[Transform3D]) -> PackedFloat32Array:
	var buffer := PackedFloat32Array()
	buffer.resize(transforms.size() * 12)
	for idx in range(transforms.size()):
		var t: Transform3D = transforms[idx]
		var base: int = idx * 12
		buffer[base + 0] = t.basis.x.x
		buffer[base + 1] = t.basis.y.x
		buffer[base + 2] = t.basis.z.x
		buffer[base + 3] = t.origin.x
		buffer[base + 4] = t.basis.x.y
		buffer[base + 5] = t.basis.y.y
		buffer[base + 6] = t.basis.z.y
		buffer[base + 7] = t.origin.y
		buffer[base + 8] = t.basis.x.z
		buffer[base + 9] = t.basis.y.z
		buffer[base + 10] = t.basis.z.z
		buffer[base + 11] = t.origin.z
	return buffer

## visibility_end < 0 означает "взять дефолт из prop_visibility_end/margin"
## (камни). Деревья раньше (до батчинга через MultiMesh) вообще не скрывались
## по дистанции — только выгружались вместе с чанком, поэтому для них
## передаём visibility_end=0.0 (выключает дизеринг-фейд движка), чтобы не
## добавить новый визуальный регресс (внезапно исчезающие деревья на 110м)
## заодно с чисто перфомансной правкой.
func _make_multimesh_instance(node_name: String, mesh: Mesh, transforms: Array[Transform3D], visibility_end: float = -1.0, visibility_margin: float = -1.0, fade_mode: int = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	mm.buffer = _pack_transforms_buffer(transforms)
	mmi.multimesh = mm
	# Дизеринг-фейд движка на расстоянии — прячет и появление, и исчезновение
	# камней/деревьев на границе прогрузки, встроенными средствами, без единой
	# лишней операции в _process. Тот же принцип, что уже был у травы.
	mmi.visibility_range_end = visibility_end if visibility_end >= 0.0 else prop_visibility_end
	mmi.visibility_range_end_margin = visibility_margin if visibility_margin >= 0.0 else prop_visibility_margin
	mmi.visibility_range_fade_mode = fade_mode
	return mmi

## buffer приходит УЖЕ упакованным из _thread_generate_chunk (фоновый поток) —
## главный поток здесь не считает ничего по инстансам, только присваивает
## готовый PackedFloat32Array. См. комментарий у возврата _thread_generate_chunk.
func _build_grass_multimesh(count: int, buffer: PackedFloat32Array) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Grass"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _cached_grass_mesh
	mm.instance_count = count
	mm.buffer = buffer
	mmi.multimesh = mm
	# Числа СИНХРОНИЗИРОВАНЫ с grass_visibility_end/margin — на них опирается
	# _grass_density_factor_for_distance, чтобы вообще не генерировать траву
	# для чанков заведомо за пределами этой дальности (см. комментарий там).
	mmi.visibility_range_end = grass_visibility_end
	mmi.visibility_range_end_margin = grass_visibility_margin
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	return mmi

## ---------------------------------------------------------------
## ПЛАВНОЕ ПОЯВЛЕНИЕ — обновление активных фейдов
## ---------------------------------------------------------------
## Каждая запись независима (kind: "transparency" или "scale_grow", своя
## duration) — террейн, пропсы/трава и КАЖДЫЙ MultiMeshInstance3D дерева
## фейдятся своим собственным таймером, стартующим в момент их фактического
## создания (которое теперь, после разноса контента по кадрам — см.
## _process_content_queue, — может произойти на несколько кадров позже
## террейна). Стаггер получается сам собой, без специального кода для этого.
func _update_fading_chunks(delta: float) -> void:
	if _fading_chunks.is_empty():
		return

	var still_fading: Array = []
	for entry in _fading_chunks:
		if not is_instance_valid(entry.node):
			continue   # узел уже выгружен раньше, чем фейд завершился — просто дропаем запись

		entry.elapsed += delta
		var duration: float = entry.duration if entry.has("duration") else fade_in_duration
		var t: float = clampf(entry.elapsed / maxf(duration, 0.001), 0.0, 1.0)
		var eased: float = t * t * (3.0 - 2.0 * t)   # smoothstep — мягче на глаз, чем линейный рост

		if entry.kind == "transparency":
			# GeometryInstance3D.transparency — дизеринг-фейд движка, не трогает
			# позицию/масштаб узла. Общий механизм для террейна (свой общий
			# terrain_material, ничего не дублируется), камней и деревьев
			# (каждый MultiMeshInstance3D — своя запись).
			entry.node.transparency = 1.0 - eased
			if t >= 1.0:
				entry.node.transparency = 0.0
		else:   # "scale_grow" — трава, растёт от prop_grow_start_scale до 1.0 ("прорастание")
			entry.node.scale = Vector3.ONE * lerpf(prop_grow_start_scale, 1.0, eased)
			if t >= 1.0:
				entry.node.scale = Vector3.ONE

		if t < 1.0:
			still_fading.append(entry)

	_fading_chunks = still_fading

## ---------------------------------------------------------------
## СИНХРОНИЗАЦИЯ (шаг 1) — гейт видимости травы по sync_percent
## ---------------------------------------------------------------
## Простое show/hide, БЕЗ фейда/шейдера — проверяет саму идею категорийного
## гейта поверх дистанционной системы (LOD/visibility_range/scale-фейд), не
## трогая её. Список узлов чистится от невалидных (чанк выгружен) КАЖДЫЙ кадр
## — иначе, если порог ни разу не пересечён за сессию, список рос бы
## бесконечно, ни разу не отфильтровавшись. .visible пишется в узлы, только
## если состояние (synced) реально изменилось с прошлого кадра.
func _update_grass_sync_gate() -> void:
	var synced: bool = sync_percent >= grass_sync_threshold
	var state_changed: bool = synced != _grass_synced_cache
	_grass_synced_cache = synced
	if _grass_nodes.is_empty():
		return
	var still_alive: Array[MultiMeshInstance3D] = []
	for node in _grass_nodes:
		if not is_instance_valid(node):
			continue
		still_alive.append(node)
		if state_changed:
			node.visible = synced
	_grass_nodes = still_alive

func _cancel_fade_for_node(chunk_node: Node3D) -> void:
	if _fading_chunks.is_empty():
		return
	var kept: Array = []
	for entry in _fading_chunks:
		# is_ancestor_of, а не прямое сравнение родителя — деревья фейдятся
		# ПО ОТДЕЛЬНОСТИ на уровне вложенного MultiMeshInstance3D (внутри
		# промежуточного узла "Trees"), не прямые дети chunk_node.
		var belongs: bool = is_instance_valid(entry.node) and chunk_node.is_ancestor_of(entry.node)
		if not belongs:
			kept.append(entry)
	_fading_chunks = kept

## ---------------------------------------------------------------
## МАКРО-РЕЛЬЕФ
## ---------------------------------------------------------------
func _local_height(x: float, z: float, h_c: Array[Vector2], h_r: Array[float], h_h: Array[float], h_t: Array[int], h_ax: Array[Vector2], h_el: Array[float], p_c: Array[Vector2], p_r: Array[float], p_d: Array[float], p_ax: Array[Vector2], p_el: Array[float]) -> float:
	var h: float = 0.0
	if base_noise:
		h += base_noise.get_noise_2d(x, z) * 6.0
	for i in range(h_c.size()):
		h += _get_hill_height(x, z, h_c[i], h_r[i], h_h[i], h_t[i], h_ax[i], h_el[i])
	for i in range(p_c.size()):
		h -= _get_pond_depth(x, z, p_c[i], p_r[i], p_d[i], p_ax[i], p_el[i])
	if micro_noise:
		h += micro_noise.get_noise_2d(x, z) * 0.4
	return h

func _height(x: float, z: float) -> float:
	var h: float = 0.0
	if base_noise:
		h += base_noise.get_noise_2d(x, z) * 6.0
	for i in range(_hill_centers.size()):
		h += _get_hill_height(x, z, _hill_centers[i], _hill_radii[i], _hill_heights[i], _hill_types[i], _hill_axis[i], _hill_elongation[i])
	for i in range(_pond_centers.size()):
		h -= _get_pond_depth(x, z, _pond_centers[i], _pond_radii[i], _pond_depths[i], _pond_axis[i], _pond_elongation[i])
	if micro_noise:
		h += micro_noise.get_noise_2d(x, z) * 0.4
	return h

func _get_hill_height(x: float, z: float, center: Vector2, radius: float, max_h: float, htype: int, axis: Vector2, elongation: float) -> float:
	var dx: float = x - center.x
	var dz: float = z - center.y
	var dist_sq: float = dx * dx + dz * dz
	var max_r: float = radius * 2.0 * elongation

	if dist_sq > max_r * max_r:
		return 0.0

	# Анизотропная дистанция — растягивает круглое основание в вытянутый
	# хребет вдоль `axis` (elongation=1.0 для купола/плато даёт обычный круг,
	# формула вырождается в d = sqrt(dx²+dz²), т.е. старое поведение).
	var along: float = dx * axis.x + dz * axis.y
	var perp: float = -dx * axis.y + dz * axis.x
	var d: float = sqrt((along / elongation) * (along / elongation) + perp * perp)

	var angle: float = atan2(dz, dx)
	var noise_val: float = 0.0
	var noise_val2: float = 0.0
	if base_noise:
		noise_val = base_noise.get_noise_2d(cos(angle) * 50.0, sin(angle) * 50.0)
		# Второй, более мелкий слой углового шума — ломает "одна гармоника по
		# кругу" вид, контур холма перестаёт быть идеально гладким овалом.
		noise_val2 = base_noise.get_noise_2d(cos(angle) * 140.0 + 300.0, sin(angle) * 140.0 + 300.0)
	var combined_noise: float = noise_val * 0.7 + noise_val2 * 0.3

	var r_perturbed: float = radius * (1.0 + combined_noise * 0.25)
	if d > r_perturbed:
		return 0.0
	var r_noise_add: float = combined_noise * hill_noise_amp * (1.0 - (d / r_perturbed))

	var shape: float = 0.0
	match htype:
		1:
			# Скалистый выступ с плато — плоская "шапка" до ~35% радиуса,
			# затем падение к краю. Это НЕ резкий обрыв: smoothstep даёт
			# гладкий переход плато → склон → ноль, тот же принцип, что
			# защищает от бритвы ниже (edge_falloff).
			var t_norm: float = clampf(d / r_perturbed, 0.0, 1.0)
			shape = 1.0 - smoothstep(0.35, 0.95, t_norm)
		2:
			# Гряда-хребет — форма купола та же, что у кургана, но по уже
			# растянутой (анизотропной) дистанции d, поэтому в мире выглядит
			# вытянутым хребтом, а не круглым холмом.
			var arg2: float = d / (r_perturbed * 0.5)
			shape = exp(-arg2 * arg2)
		_:
			# Пологий курган — шире делитель, чем раньше (0.6 вместо 0.5) —
			# мягче склоны, менее "остроконечный" силуэт по умолчанию.
			var arg0: float = d / (r_perturbed * 0.6)
			shape = exp(-arg0 * arg0)

	var raw_height: float = max_h * shape + r_noise_add
	# Тот же анти-бритва принцип, что и раньше — гасим к нулю самим краем
	# через smoothstep, а не обрываем ровно на границе.
	var edge_falloff: float = smoothstep(0.0, 1.0, clampf(1.0 - d / r_perturbed, 0.0, 1.0))
	return raw_height * edge_falloff

func _get_pond_depth(x: float, z: float, center: Vector2, radius: float, max_d: float, axis: Vector2, elongation: float) -> float:
	var dx: float = x - center.x
	var dz: float = z - center.y
	var max_r: float = radius * 1.8 * elongation
	var dist_sq: float = dx * dx + dz * dz

	if dist_sq > max_r * max_r:
		return 0.0

	# Анизотропная дистанция — та же схема, что и у холма-хребта: растягивает
	# круглую впадину в вытянутую вдоль `axis`. elongation=1.0 вырождается в
	# обычный круг (старое поведение).
	var along: float = dx * axis.x + dz * axis.y
	var perp: float = -dx * axis.y + dz * axis.x
	var d: float = sqrt((along / elongation) * (along / elongation) + perp * perp)

	# Угол считаем УЖЕ в растянутых (along/perp) координатах, а не от сырых
	# dx/dz — иначе на вытянутой оси угловой шум "не попадает" в реальную
	# форму впадины (шум размечен по кругу, а впадина уже не круг). Так шум
	# честно ложится на итоговый контур при любой elongation.
	var angle: float = atan2(perp, along)
	var noise_val: float = 0.0
	var noise_val2: float = 0.0
	if base_noise:
		noise_val = base_noise.get_noise_2d(cos(angle) * 40.0 + 500, sin(angle) * 40.0 + 500)
		# Вторая, более мелкая гармоника — ломает "один мятый круг" вид,
		# край впадины перестаёт быть гладким овалом с одной волной.
		noise_val2 = base_noise.get_noise_2d(cos(angle) * 110.0 + 800, sin(angle) * 110.0 + 800)
	var combined_noise: float = noise_val * 0.65 + noise_val2 * 0.35

	var r_perturbed: float = radius * (1.0 + combined_noise * 0.28)
	if d > r_perturbed:
		return 0.0
	var r_noise_add: float = combined_noise * pond_noise_amp * (1.0 - (d / r_perturbed))
	var arg: float = d / (r_perturbed * 0.45)
	var raw_depth: float = max_d * exp(-arg * arg) + r_noise_add
	# Тот же баг "обрыва", что и в _get_hill_height — плавно гасим к нулю
	# самим краем, а не режем ровно на границе.
	var edge_falloff: float = smoothstep(0.0, 1.0, clampf(1.0 - d / r_perturbed, 0.0, 1.0))
	return raw_depth * edge_falloff

## Низкополигональный камень — икосаэдр (12 вершин, 20 граней) с детермини-
## рованным джиттером радиуса каждой вершины (fixed seed = общий mesh одинаков
## при каждом запуске). Параметризован под 3 силуэта (galька/валун/обломок) —
## y_scale приплюскивает по высоте, jitter_amp задаёт "гранёность". Нормали и
## цвет — per-face (вершины НЕ переиспользуются между гранями, поэтому шейдинг
## честно плоский — читается как гранёный камень, а не сглаженный шар).
## Возвращает [render_arrays, unique_jittered_vertices] — вторые нужны, чтобы
## собрать ТОЧНУЮ (не приближённую) collision-форму того же контура (см.
## _prepare_shared_meshes → ConvexPolygonShape3D).
func _generate_rock_arrays(jitter_seed: int, y_scale: float, jitter_amp: float) -> Array:
	var phi: float = (1.0 + sqrt(5.0)) / 2.0
	var base_verts: Array[Vector3] = [
		Vector3(-1, phi, 0), Vector3(1, phi, 0), Vector3(-1, -phi, 0), Vector3(1, -phi, 0),
		Vector3(0, -1, phi), Vector3(0, 1, phi), Vector3(0, -1, -phi), Vector3(0, 1, -phi),
		Vector3(phi, 0, -1), Vector3(phi, 0, 1), Vector3(-phi, 0, -1), Vector3(-phi, 0, 1),
	]
	var faces: Array = [
		[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
		[1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
		[4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
	]

	var rng := RandomNumberGenerator.new()
	rng.seed = jitter_seed
	var jittered: Array[Vector3] = []
	for v in base_verts:
		var n: Vector3 = v.normalized()
		var r: float = 1.0 + rng.randf_range(-jitter_amp, jitter_amp)
		jittered.append(n * r * Vector3(1.0, y_scale, 1.0))

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var base_color := Color(0.4, 0.39, 0.37)

	for f in faces:
		var a: Vector3 = jittered[f[0]]
		var b: Vector3 = jittered[f[1]]
		var c: Vector3 = jittered[f[2]]
		# Порядок (a, c, b) — см. историю бага "камень наизнанку": стандартный
		# список граней икосаэдра в порядке (a, b, c) даёт winding order,
		# обратный конвенции Godot. Разворачиваем + пересчитываем нормаль под
		# новый порядок.
		var face_normal: Vector3 = (c - a).cross(b - a).normalized()
		var shade: float = clampf(0.75 + face_normal.y * 0.25, 0.55, 1.0)
		var face_color: Color = Color(base_color.r * shade, base_color.g * shade, base_color.b * shade, 1.0)
		vertices.append(a); vertices.append(c); vertices.append(b)
		normals.append(face_normal); normals.append(face_normal); normals.append(face_normal)
		colors.append(face_color); colors.append(face_color); colors.append(face_color)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	return [arrays, jittered]

## Строит один эталонный конус (радиус 1, высота 1, вершина в base+Vector3.UP).
## Используется как общий Mesh для ВСЕХ крон деревьев — вариативность размера
## достигается масштабом в Transform3D конкретного инстанса (см. _build_props_multimesh).
func _generate_cone_arrays(base: Vector3, radius: float, height: float, color: Color) -> Array:
	var sides: int = 6
	var ring: Array = []
	for i in range(sides):
		var angle: float = (float(i) / float(sides)) * TAU
		ring.append(base + Vector3(cos(angle) * radius, 0, sin(angle) * radius))
	var top: Vector3 = base + Vector3(0, height, 0)

	var vertices := PackedVector3Array()
	var colors := PackedColorArray()

	for i in range(sides):
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % sides]
		vertices.append(top); vertices.append(b); vertices.append(a)
		colors.append(color); colors.append(color); colors.append(color)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	return arrays

## Заводит буфер следа заведомо "пустым" — все точки далеко и старые, чтобы
## трава по всей карте не засветилась в момент старта игры.
func _init_grass_trail() -> void:
	_trail_positions.resize(GRASS_TRAIL_LENGTH)
	_trail_ages.resize(GRASS_TRAIL_LENGTH)
	for i in range(GRASS_TRAIL_LENGTH):
		_trail_positions[i] = Vector3(0.0, -10000.0, 0.0)
		_trail_ages[i] = 9999.0


## Кольцевой буфер "хлебных крошек" позиции игрока — даёт эффекту ПАМЯТЬ ВО
## ВРЕМЕНИ, которой раньше не было вообще (реакция была чистой функцией
## ТЕКУЩЕГО расстояния — как только игрок отъезжал за interaction_radius,
## свет гас мгновенно). Индекс 0 — всегда самая свежая точка (почти текущая
## позиция игрока, физический толчок травы использует ТОЛЬКО её). Остальные
## индексы — след позади игрока, каждый гаснет сам по возрасту в течение
## grass_trail_lifetime секунд, независимо от того, где игрок находится сейчас.
func _update_grass_trail(delta: float) -> void:
	for i in range(GRASS_TRAIL_LENGTH):
		_trail_ages[i] += delta

	_trail_record_timer += delta
	if _trail_record_timer >= grass_trail_record_interval:
		_trail_record_timer = 0.0
		for i in range(GRASS_TRAIL_LENGTH - 1, 0, -1):
			_trail_positions[i] = _trail_positions[i - 1]
			_trail_ages[i] = _trail_ages[i - 1]
		_trail_positions[0] = _player.global_position
		_trail_ages[0] = 0.0

	_grass_shader_material.set_shader_parameter("trail_positions", _trail_positions)
	_grass_shader_material.set_shader_parameter("trail_ages", _trail_ages)


## Строит одну травинку — крест из 2 плоскостей (классическая billboard-crossed
## трава), КАЖДАЯ плоскость из 3 ярусов по высоте (было 2 — добавлен ещё один
## промежуточный сегмент: с одним внутренним стыком изгиб при ветре/касании
## читался как заметный "перелом", с двумя стыками кривая интерполируется по
## большему числу вершин и выглядит как настоящий гнущийся стебель, см. также
## smoothstep-кривую bend_weight в grass_alien.gdshader). Основание в
## VERTEX.y=0, кончик в VERTEX.y=height — grass_alien.gdshader берёт "долю
## высоты" прямо из VERTEX.y, отдельный vertex color канал не нужен.
## Общий меш на ВСЕ травинки — вариативность только через Transform в
## _build_grass_multimesh, как и у камней/деревьев.
## Теперь также пишутся честные НОРМАЛИ (раньше отсутствовали) — нужны шейдеру
## для fake-specular блика на кончике (см. gloss_* в grass_alien.gdshader).
func _generate_grass_blade_arrays(height: float, width: float) -> Array:
	var tier_t: Array = [0.0, 0.2, 0.42, 0.63, 0.82, 1.0]
	var tier_w: Array = [width, width * 0.88, width * 0.7, width * 0.48, width * 0.25, width * 0.1]

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()

	for plane_i in range(2):
		var dir: Vector3 = Vector3(1, 0, 0) if plane_i == 0 else Vector3(0, 0, 1)
		# Нормаль плоскости перпендикулярна её собственной плоскости, а не
		# направлению dir: для dir=X плоскость лежит в XY → нормаль Z, и
		# наоборот. cull_disabled всё равно рисует обе стороны листа, но
		# теперь шейдеру нужна честная нормаль (не просто "обе стороны видны").
		var plane_normal: Vector3 = Vector3(0, 0, 1) if plane_i == 0 else Vector3(1, 0, 0)

		for seg in range(tier_t.size() - 1):
			var y0: float = tier_t[seg] * height
			var y1: float = tier_t[seg + 1] * height
			var w0: float = tier_w[seg] * 0.5
			var w1: float = tier_w[seg + 1] * 0.5

			var a: Vector3 = -dir * w0 + Vector3(0, y0, 0)
			var b: Vector3 = dir * w0 + Vector3(0, y0, 0)
			var c: Vector3 = dir * w1 + Vector3(0, y1, 0)
			var d: Vector3 = -dir * w1 + Vector3(0, y1, 0)

			# cull_disabled в шейдере — обе стороны плоскости видны, второй
			# намотки треугольника не нужно.
			vertices.append(a); vertices.append(b); vertices.append(c)
			vertices.append(a); vertices.append(c); vertices.append(d)
			for _n in range(6):
				normals.append(plane_normal)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	return arrays


func _apply_world_bounds() -> void:
	if not _player:
		return
	var pos: Vector3 = _player.global_position
	var clamped_x: float = clampf(pos.x, -world_extent, world_extent)
	var clamped_z: float = clampf(pos.z, -world_extent, world_extent)
	if clamped_x != pos.x or clamped_z != pos.z:
		_player.global_position.x = clamped_x
		_player.global_position.z = clamped_z
		if "velocity" in _player:
			var vel: Vector3 = _player.velocity
			if clamped_x != pos.x:
				vel.x = 0.0
			if clamped_z != pos.z:
				vel.z = 0.0
			_player.velocity = vel
