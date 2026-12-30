class_name VoxelWorld
extends Node3D
## Владелец воксельного мира (спецификация 2026-12-29: фронтальный срез мира).
##
## Воксельная сетка: X — горизонталь (128), Y — вертикаль вверх (96), Z — глубина
## от камеры внутрь экрана (3 ряда: 0 — передний, 1 — средний, 2 — дальний).
## Воксель 0.5×0.5×0.5 м ⇒ мир 64×48×1.5 м.
##
## Выбор пути построения (сверено с фактическим API Voxel Tools v1.7.0 GDExtension):
##   - VoxelTerrain создаётся и настраивается В КОДЕ в _ready(), затем добавляется
##     в дерево. Это исключает промежуточное состояние «VoxelTerrain в сцене без
##     генератора/мешера/потока» и держит все параметры мира в одном скрипте;
##   - МАСШТАБ ВОКСЕЛЯ: свойства voxel_size у VoxelTerrain/VoxelNode в v1.7.0 НЕТ
##     (проверено ClassDB.class_get_property_list). Поэтому размер вокселя 0.5 м
##     задан масштабом узла terrain: _terrain.scale = Vector3.ONE * VOXEL_SIZE.
##     Границы (set_bounds) и все координаты VoxelTool остаются в ВОКСЕЛЬНЫХ
##     единицах: AABB(Vector3.ZERO, Vector3(128, 96, 3)). Меш и коллизии Voxel
##     Terrain масштабируются вместе с узлом, world-координаты — в метрах;
##   - генерация — детерминированная, через VoxelGeneratorScript
##     (структура мира — в шапке scripts/world/voxel_terrain_generator.gd);
##   - чанки/блоки 16³ — дефолт Voxel Tools (data block = mesh block = 16):
##     8×6×1 = 48 data-блоков (Z=3 < 16 — верхние 13 рядов блока пустые);
##   - материалы (7 моделей blocky): 0 пустота, 1 мягкий грунт, 2 плотный грунт,
##     3 камень, 4 неразрушаемая порода, 5 руда, 6 обычная земля (v0.10.0) —
##     VoxelBlockyModelCube с разными цветами (цвета уходят в вершинные цвета
##     меша). Игровые свойства (прочность и т.п.) — в MaterialDefs
##     (scripts/world/material_defs.gd);
##   - меши: VoxelMesherBlocky (основной) + физика из воксельных данных штатно
##     (generate_collisions = true, ConcavePolygonShape3D из меша);
##   - альтернатива: VoxelMesherTransvoxel (smooth) — переключатель mesher_mode
##     (@export + set_mesher_mode()). Переключение через VoxelTerrain.set_mesher()
##     вызывает remesh_all_blocks() (проверено в исходниках аддона) — блоки
##     перестраиваются на месте, перегенерация данных не требуется;
##   - cutaway: terrain.material_override = ShaderMaterial (cutaway_clip.gdshader).
##     Скрывает передние ряды Z (мировой z < cut_z) ТОЛЬКО в отображении; данные
##     вокселей не меняются;
##   - игровая логика работает с грунтом ТОЛЬКО через VoxelWorldAdapter
##     (get_adapter()); get_voxel_tool()/get_terrain() остаются API уровня
##     backend'а для тестов/зондов и самого адаптера.

enum MesherMode { BLOCKY, SMOOTH }

## Размер мира в вокселях (совпадает с VoxelTerrainGenerator.WORLD_SIZE):
## X — горизонталь 128, Y — вертикаль 96, Z — глубина 3 ряда.
const WORLD_SIZE_VOXELS := Vector3i(128, 96, 3)
## Размер вокселя в метрах (задаётся масштабом узла terrain — см. шапку).
const VOXEL_SIZE := 0.5
## Физический размер мира в метрах: 64×48×1.5 (ширина × высота × глубина).
const WORLD_SIZE_METERS := Vector3(64.0, 48.0, 1.5)

## Слои физики terrain (битовые значения слоёв Godot):
##   - слой 1 — общий физический: капсулы персонажей/тестов (default collision_mask=1);
##     (защита от окклюзии камеры убрана вместе с наклонной камерой — фронтальная
##     ортокамера всегда стоит перед миром, z < 0);
##   - слой 2 — выделенный слой terrain для лучей по грунту (VoxelWorldAdapter.
##     raycast_surface использует маску только этого слоя, чтобы будущие тела на
##     слое 1 — гномы/здания — не перехватывали луч по грунту).
const PHYSICS_LAYER_GENERAL := 1
const PHYSICS_LAYER_TERRAIN := 2
## Итоговый collision_layer terrain: оба слоя (1 | 2 = 3).
const TERRAIN_COLLISION_LAYERS := 3

var _mesher_mode: MesherMode = MesherMode.BLOCKY

## @export-переключатель типа поверхности (ТЗ §3.2: сравнить blocky/smooth на
## стенде; визуальное сравнение снимет AL-tester). Изменение в инспекторе до
## запуска применяется в _ready(); в runtime — через этот же сеттер или
## set_mesher_mode().
@export var mesher_mode: MesherMode = MesherMode.BLOCKY:
	get:
		return _mesher_mode
	set(value):
		if _mesher_mode == value:
			return
		_mesher_mode = value
		if _terrain != null:
			_apply_mesher()

var _terrain: VoxelTerrain
var _blocky_mesher: VoxelMesherBlocky
var _smooth_mesher: VoxelMesherTransvoxel
var _cutaway_material: ShaderMaterial
var _adapter: VoxelWorldAdapter

@onready var _camera: VoxelGameCamera = get_node_or_null("VoxelGameCamera") as VoxelGameCamera


func _ready() -> void:
	_terrain = VoxelTerrain.new()
	_terrain.name = "VoxelTerrain"
	_configure_terrain()
	_apply_mesher()
	add_child(_terrain)
	_adapter = VoxelWorldAdapter.new(self)


## Полная настройка VoxelTerrain: границы, формат, поток, генератор, мешеры,
## коллизии, cutaway-материал. Вызывается до add_child — все сеттеры VoxelTerrain
## работают и вне дерева (проверено зондом).
func _configure_terrain() -> void:
	# Воксель 0.5 м: масштаб узла terrain (свойства voxel_size в v1.7.0 нет).
	# Границы — в воксельных единицах: AABB(0,0,0, 128,96,3).
	_terrain.scale = Vector3.ONE * VOXEL_SIZE
	_terrain.set_bounds(AABB(
		Vector3.ZERO,
		Vector3(
			float(WORLD_SIZE_VOXELS.x),
			float(WORLD_SIZE_VOXELS.y),
			float(WORLD_SIZE_VOXELS.z))))
	# Формат данных: дефолт VoxelFormat.new() (type 16 бит, sdf 16 бит) — хватает
	# для ID материалов (0..6) и квантованного SDF. ВАЖНО: поля type_depth/sdf_depth
	# — это Depth-enum (0..3), а не число бит; установка type_depth = 8 роняет
	# аддон (проверено зондом) — дефолты не трогаем.
	_terrain.format = VoxelFormat.new()
	# Поток: in-memory. Мир детерминированно пересоздаётся генератором при каждом
	# запуске; сохранение изменений — Этап 6 (ТЗ §11).
	_terrain.stream = VoxelStreamMemory.new()
	# Детерминированный генератор структуры грунта (ТЗ §4).
	var generator := VoxelGeneratorScript.new()
	generator.set_script(load("res://scripts/world/voxel_terrain_generator.gd"))
	_terrain.generator = generator
	# Мешеры: blocky (основной) и transvoxel (smooth-альтернатива для сравнения).
	_blocky_mesher = VoxelMesherBlocky.new()
	_blocky_mesher.library = _build_blocky_library()
	_smooth_mesher = VoxelMesherTransvoxel.new()
	# Cutaway-материал: единый material_override на весь terrain. Вершинные цвета
	# от blocky-мешера (цвета моделей) читаются шейдером как альбедо.
	_cutaway_material = ShaderMaterial.new()
	_cutaway_material.shader = load("res://scripts/shaders/cutaway_clip.gdshader")
	_terrain.material_override = _cutaway_material
	# Коллизии из воксельных данных — штатный механизм Voxel Terrain.
	# Слои: 1 (общая физика: капсулы) + 2 (выделенный слой лучей по грунту)
	# → collision_layer = 3; collision_mask = 1 (как было).
	_terrain.generate_collisions = true
	_terrain.collision_layer = TERRAIN_COLLISION_LAYERS
	_terrain.collision_mask = PHYSICS_LAYER_GENERAL
	# Чанки 16³ — дефолт Voxel Tools (mesh_block_size = 16), ТЗ §3.4; не трогаем.
	# Потолок радиуса загрузки блоков для VoxelViewer: по умолчанию
	# max_view_distance = 128 вокселей (64 м) и ОБРЕЗАЕТ view_distance зрителя
	# (в сцене он 400). Наклонённой камере (pitch до 60°, distance 60 м) радиуса
	# 128 вокселей не хватает — дальние блоки мира выгружались бы (дыры в мире,
	# промахи физического луча). Поднимаем потолок до 512 вокселей: мир мал
	# (48 блоков), лишних блоков не появится, а весь мир всегда в радиусе зрителя.
	_terrain.max_view_distance = 512


## Библиотека blocky-моделей: индекс модели == ID вокселя (канал TYPE).
## Порядок жёстко фиксирован и совпадает с MaterialDefs (0..6).
func _build_blocky_library() -> VoxelBlockyLibrary:
	var library := VoxelBlockyLibrary.new()
	library.add_model(VoxelBlockyModelEmpty.new())  # 0 — пустота (AIR)
	library.add_model(_make_colored_cube(Color(0.62, 0.45, 0.26)))  # 1 — мягкий грунт (светло-коричневый)
	library.add_model(_make_colored_cube(Color(0.36, 0.24, 0.14)))  # 2 — плотный грунт (тёмно-коричневый)
	library.add_model(_make_colored_cube(Color(0.56, 0.57, 0.60)))  # 3 — камень (серый)
	library.add_model(_make_colored_cube(Color(0.10, 0.10, 0.12)))  # 4 — неразрушаемая порода (чёрно-серая)
	library.add_model(_make_colored_cube(Color(0.95, 0.76, 0.16)))  # 5 — руда (золотисто-жёлтая)
	library.add_model(_make_colored_cube(Color(0.50, 0.34, 0.20)))  # 6 — обычная земля (средне-коричневый, v0.10.0)
	library.bake()
	return library


func _make_colored_cube(color: Color) -> VoxelBlockyModelCube:
	var model := VoxelBlockyModelCube.new()
	# Цвет модели blocky-мешер пишет в вершинные цвета меша (проверено в исходниках:
	# modulate_color = voxel.color * tint, TINT_NONE => tint белый); шейдер cutaway
	# читает их через COLOR.
	model.set_color(color)
	return model


## Применяет выбранный мешер к terrain и синхронизирует параметры cutaway-материала.
func _apply_mesher() -> void:
	if _terrain == null:
		return
	match _mesher_mode:
		MesherMode.BLOCKY:
			_terrain.set_mesher(_blocky_mesher)
		MesherMode.SMOOTH:
			_terrain.set_mesher(_smooth_mesher)
	_update_cutaway_material_params()


## BLOCKY: цвета моделей приходят вершинными цветами (use_vertex_color = true).
## SMOOTH: Transvoxel вершинные цвета не пишет — включается ровный albedo,
## чтобы smooth-стенд был читаемым (ТЗ §3.2: сравнение формы, не цвета).
func _update_cutaway_material_params() -> void:
	if _cutaway_material == null:
		return
	var use_vertex_color: bool = _mesher_mode == MesherMode.BLOCKY
	_cutaway_material.set_shader_parameter("use_vertex_color", use_vertex_color)
	# Размер вокселя — для послойного затемнения глубины (ряды Z 0/1/2).
	_cutaway_material.set_shader_parameter("voxel_size", VOXEL_SIZE)
	if not use_vertex_color:
		_cutaway_material.set_shader_parameter("albedo", Color(0.55, 0.53, 0.50))


# --- Публичный API для Этапа 2, тестов и зондов ---

## Адаптер воксельного backend'а — единственная точка доступа игровой логики к
## грунту (ТЗ-world-v2 §10, Этап 2). Создаётся в _ready() после VoxelTerrain;
## до готовности VoxelWorld (например, в _ready дочерних узлов) вернёт null.
func get_adapter() -> VoxelWorldAdapter:
	if _adapter == null and _terrain != null:
		_adapter = VoxelWorldAdapter.new(self)
	return _adapter


## Узел terrain (для тестов/зондов/отладки).
func get_terrain() -> VoxelTerrain:
	return _terrain


## Инструмент редактирования вокселей (копка — Этап 2; зонд risk-check — сейчас).
##
## ВАЖНО (проверено зондом и исходниками аддона): VoxelTerrain::get_voxel_tool()
## АВТОМАТИЧЕСКИ выбирает канал инструмента по маске каналов МЕШЕРА:
##   - BLOCKY (VoxelMesherBlocky)  => канал TYPE (ID материалов);
##   - SMOOTH (VoxelMesherTransvoxel, TEXTURES_NONE) => канал SDF.
## Поэтому в SMOOTH-режиме tool.get_voxel() читает SDF, а не ID материала
## (и может вернуть «мусор» — float-биты из fallback-генерации одиночного
## вокселя). Для чтения/записи ID материалов в любом режиме явно выставляйте:
##   tool.channel = VoxelBuffer.CHANNEL_TYPE
func get_voxel_tool() -> VoxelTool:
	if _terrain == null:
		return null
	return _terrain.get_voxel_tool()


## Cutaway-материал terrain (используется CutawayController для uniforms).
func get_cutaway_material() -> ShaderMaterial:
	return _cutaway_material


## Камера сцены (для CutawayController и отладки).
func get_game_camera() -> VoxelGameCamera:
	return _camera


## Переключить тип мешера в runtime (BLOCKY/SMOOTH). Вызывает remesh_all_blocks().
func set_mesher_mode(mode: MesherMode) -> void:
	mesher_mode = mode