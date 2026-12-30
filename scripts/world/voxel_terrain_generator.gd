class_name VoxelTerrainGenerator
extends VoxelGeneratorScript
## Детерминированный генератор мира «Artificial Life» (спецификация 2026-12-29).
##
## Воксельная сетка: X — горизонталь (128), Y — вертикаль вверх (96),
## Z — глубина от камеры внутрь экрана (3 ряда: 0 — передний/ближний к камере,
## 1 — средний, 2 — дальний). Воксель 0.5×0.5×0.5 м ⇒ мир 64×48×1.5 м.
## Все пустоты сквозные по Z (0..2), чтобы по глубине можно было ходить.
##
## Реализация: VoxelGeneratorScript (_generate_block + _get_used_channels_mask):
## каждый 16³-блок заполняется независимо аналитическими функциями мировых
## координат вокселя — без ГПСЧ, полностью детерминированно и воспроизводимо.
## Канал SDF заполняется приближённой знаковой дистанцией (бокс мира минус
## пустоты) — нужен для VoxelMesherTransvoxel (smooth-режим); blocky-мешер его
## игнорирует.
##
## Структура мира (полуоткрытые прямоугольники [min, max) в клетках XY):
##   - рамка INDESTRUCTIBLE по периметру XY толщиной BORDER_THICKNESS (2):
##     x ∈ [0,2) ∪ [126,128), y ∈ [0,2) ∪ [94,96), все z;
##   - слои по Y (v0.10.0): SOFT при y >= 82; NORMAL при 74 <= y < 82;
##     DENSE при 62 <= y < 74; STONE при y < 62;
##   - стартовая пещера (2 гнома): x 14..36, y 48..62 (23×15 клеток), AIR;
##   - комната под первую постройку: x 52..72, y 48..62 (21×15 клеток), AIR;
##   - заранее подготовленные пустоты: CAVE_2 (x 84..97, y 30..39),
##     CAVE_3 (x 24..39, y 66..75), AIR;
##   - каменный участок в слоях DENSE/NORMAL: x 86..115, y 64..75 → STONE;
##   - рудные жилы (3 эллипсоида в камне, y < 62): ORE.
##
## Примечание: _generate_block вызывается движком в рабочем потоке; функция
## выполняет только чистую арифметику и запись в VoxelBuffer (без обращения
## к дереву сцены) — это безопасно.

# --- ID вокселей (индексы моделей в VoxelBlockyLibrary, канал TYPE) ---
const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_SOFT: int = MaterialDefs.SOFT
const VOXEL_NORMAL: int = MaterialDefs.NORMAL
const VOXEL_DENSE: int = MaterialDefs.DENSE
const VOXEL_STONE: int = MaterialDefs.STONE
const VOXEL_INDESTRUCTIBLE: int = MaterialDefs.INDESTRUCTIBLE
const VOXEL_ORE: int = MaterialDefs.ORE

# --- Мир ---
const WORLD_SIZE := Vector3i(128, 96, 3)
## Толщина внешней неразрушаемой рамки по периметру XY (воксели).
const BORDER_THICKNESS := 2

# --- Слои по Y (нижние границы полуоткрытых диапазонов, v0.10.0) ---
## y >= SOFT_MIN_Y (82..93, выше — рамка) — мягкий грунт SOFT.
const SOFT_MIN_Y := 82
## NORMAL_MIN_Y (74) <= y < SOFT_MIN_Y (82) — обычная земля NORMAL.
const NORMAL_MIN_Y := 74
## DENSE_MIN_Y (62) <= y < NORMAL_MIN_Y (74) — плотный грунт DENSE.
const DENSE_MIN_Y := 62

# --- Пустоты (сквозные по Z: 0..2). Rect2i: position = (x_min, y_min), size = (w, h) ---
## Стартовая пещера для двух гномов: x 14..36, y 48..62 (23×15 клеток = 11.5×7.5 м).
const START_CAVE_RECT := Rect2i(14, 48, 23, 15)
## Помещение под первую постройку: x 52..72, y 48..62 (21×15 клеток = 10.5×7.5 м).
const BUILDING_ROOM_RECT := Rect2i(52, 48, 21, 15)
## Заготовка пещеры в камне (низ): x 84..97, y 30..39.
const CAVE_2_RECT := Rect2i(84, 30, 14, 10)
## Заготовка пещеры в плотном грунте: x 24..39, y 66..75.
const CAVE_3_RECT := Rect2i(24, 66, 16, 10)

# --- Каменный участок в слое DENSE: x 86..115, y 64..75 → STONE ---
const STONE_REGION_RECT := Rect2i(86, 64, 30, 12)

# --- Рудные жилы: эллипсоиды в плоскости XY (по Z — на все ряды), в камне (y < 62) ---
const ORE_BLOB_1_CENTER := Vector2(108.0, 36.0)
const ORE_BLOB_1_RADII := Vector2(7.0, 5.0)
const ORE_BLOB_2_CENTER := Vector2(56.0, 24.0)
const ORE_BLOB_2_RADII := Vector2(8.0, 6.0)
const ORE_BLOB_3_CENTER := Vector2(36.0, 20.0)
const ORE_BLOB_3_RADII := Vector2(6.0, 5.0)


func _generate_block(out_buffer: VoxelBuffer, origin_in_voxels: Vector3i, _lod: int) -> void:
	var size: Vector3i = out_buffer.get_size()
	for z in size.z:
		for x in size.x:
			for y in size.y:
				var world := Vector3i(
					origin_in_voxels.x + x,
					origin_in_voxels.y + y,
					origin_in_voxels.z + z)
				out_buffer.set_voxel(_material_at(world), x, y, z, VoxelBuffer.CHANNEL_TYPE)
				out_buffer.set_voxel_f(_sdf_at_cell(world), x, y, z, VoxelBuffer.CHANNEL_SDF)


func _get_used_channels_mask() -> int:
	return (1 << VoxelBuffer.CHANNEL_TYPE) | (1 << VoxelBuffer.CHANNEL_SDF)


## Материал в вокселе с мировыми координатами [world.x, world.y, world.z).
## Порядок проверок: границы Z → рамка → пустоты → слои Y (с каменным участком)
## → руда → камень.
func _material_at(world: Vector3i) -> int:
	# Блок Z в VoxelTerrain выравнивается по 16 (bounds по Z округляются до 16),
	# поэтому клетки глубже третьего ряда (z >= 3) принудительно пустые: мир
	# остаётся глубиной 1.5 м (3 ряда).
	if world.z < 0 or world.z >= WORLD_SIZE.z:
		return VOXEL_AIR
	# Внешняя неразрушаемая рамка по периметру XY (пустоты её не пересекают).
	if _is_border(world):
		return VOXEL_INDESTRUCTIBLE
	# Пустоты: стартовая пещера, комната под постройку, заготовки пещер.
	if _is_air(world):
		return VOXEL_AIR
	# Верхний слой — мягкий грунт.
	if world.y >= SOFT_MIN_Y:
		return VOXEL_SOFT
	# Слой обычной земли (с каменным участком).
	if world.y >= NORMAL_MIN_Y:
		if _in_rect_xy(world, STONE_REGION_RECT):
			return VOXEL_STONE
		return VOXEL_NORMAL
	# Слой плотной земли (с каменным участком).
	if world.y >= DENSE_MIN_Y:
		if _in_rect_xy(world, STONE_REGION_RECT):
			return VOXEL_STONE
		return VOXEL_DENSE
	# Нижний слой — камень с рудными жилами.
	if _in_ore_blob(world.x, world.y):
		return VOXEL_ORE
	return VOXEL_STONE


## Внешняя неразрушаемая рамка: полоса BORDER_THICKNESS по периметру XY (все z).
func _is_border(world: Vector3i) -> bool:
	return world.x < BORDER_THICKNESS or world.x >= WORLD_SIZE.x - BORDER_THICKNESS \
		or world.y < BORDER_THICKNESS or world.y >= WORLD_SIZE.y - BORDER_THICKNESS


## Пустая ли клетка (любая из сквозных по Z пустот).
func _is_air(world: Vector3i) -> bool:
	return _in_rect_xy(world, START_CAVE_RECT) \
		or _in_rect_xy(world, BUILDING_ROOM_RECT) \
		or _in_rect_xy(world, CAVE_2_RECT) \
		or _in_rect_xy(world, CAVE_3_RECT)


## Принадлежит ли клетка полуоткрытому прямоугольнику [min, max) в плоскости XY
## (по Z прямоугольник охватывает все ряды).
func _in_rect_xy(world: Vector3i, rect: Rect2i) -> bool:
	return world.x >= rect.position.x and world.x < rect.end.x \
		and world.y >= rect.position.y and world.y < rect.end.y


## Принадлежит ли центр клетки (x+0.5, y+0.5) эллипсу рудной жилы (по Z — все ряды).
func _in_ore_blob(cell_x: int, cell_y: int) -> bool:
	var p := Vector2(float(cell_x) + 0.5, float(cell_y) + 0.5)
	if _inside_ellipse_2d(p, ORE_BLOB_1_CENTER, ORE_BLOB_1_RADII):
		return true
	if _inside_ellipse_2d(p, ORE_BLOB_2_CENTER, ORE_BLOB_2_RADII):
		return true
	return _inside_ellipse_2d(p, ORE_BLOB_3_CENTER, ORE_BLOB_3_RADII)


func _inside_ellipse_2d(p: Vector2, center: Vector2, radii: Vector2) -> bool:
	var q: Vector2 = (p - center) / radii
	return q.length_squared() < 1.0


## Приближённая SDF solid-области в точке центра вокселя cell:
## бокс мира [0, WORLD_SIZE) МИНУС пустоты (пещеры/комната).
## Отрицательна внутри твёрдых материалов, положительна в пустотах.
## Различия материалов внутри solid на SDF не влияют (все solid).
func _sdf_at_cell(cell: Vector3i) -> float:
	var p := Vector3(float(cell.x) + 0.5, float(cell.y) + 0.5, float(cell.z) + 0.5)
	var world_size := Vector3(float(WORLD_SIZE.x), float(WORLD_SIZE.y), float(WORLD_SIZE.z))
	# Дистанция до бокса мира (отрицательна внутри).
	var d_box: float = _sd_box(p - world_size * 0.5, world_size)
	# Дистанция до ближайшей пустоты (отрицательна внутри пустоты).
	var d_air: float = minf(
		minf(_sd_air_rect(p, START_CAVE_RECT), _sd_air_rect(p, BUILDING_ROOM_RECT)),
		minf(_sd_air_rect(p, CAVE_2_RECT), _sd_air_rect(p, CAVE_3_RECT)))
	# Solid = box ∩ ¬air  =>  SDF = max(d_box, -d_air).
	return maxf(d_box, -d_air)


## Знаковая дистанция до прямоугольной пустоты rect (в XY, на все ряды Z);
## отрицательна внутри. Это 2D box-SDF в плоскости XY.
func _sd_air_rect(p: Vector3, rect: Rect2i) -> float:
	var center := Vector2(
		float(rect.position.x + rect.size.x) * 0.5,
		float(rect.position.y + rect.size.y) * 0.5)
	var half := Vector2(float(rect.size.x) * 0.5, float(rect.size.y) * 0.5)
	var q := Vector2(p.x, p.y) - center
	var d := Vector2(absf(q.x) - half.x, absf(q.y) - half.y)
	var outside := Vector2(maxf(d.x, 0.0), maxf(d.y, 0.0))
	return outside.length() + minf(maxf(d.x, d.y), 0.0)


## Знаковая дистанция до axis-aligned бокса с центром в (0,0,0) и размером size
## (отрицательна внутри). Стандартная box-SDF формула.
func _sd_box(p: Vector3, size: Vector3) -> float:
	var half: Vector3 = size * 0.5
	var q: Vector3 = p.abs() - half
	var outside := Vector3(maxf(q.x, 0.0), maxf(q.y, 0.0), maxf(q.z, 0.0))
	return outside.length() + minf(maxf(q.x, maxf(q.y, q.z)), 0.0)
