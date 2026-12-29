class_name TerrainWorld
extends Node3D
## Владелец voxel-данных грунта и чанков видимой геометрии/коллизий.
##
## Мир разбивается на чанки CHUNK_SIZE × CHUNK_SIZE × CHUNK_SIZE ячеек.
## Для каждого чанка создаётся StaticBody3D с MeshInstance3D (видимая геометрия
## от ChunkMeshBuilder) и CollisionShape3D (тримеш-коллизия от ChunkMeshBuilder).
## При раскопке (dig_box) перестраиваются ТОЛЬКО затронутые чанки.

## Размер чанка в ячейках (1 ячейка = 1 м).
const CHUNK_SIZE := Vector3i(8, 8, 8)

## Маркер «нет подходящей клетки» (результат поиска точки подхода).
const NO_ACCESS_CELL := Vector3i(-1, -1, -1)

## Режимы генерации мира.
enum GenMode {
	DEMO,    ## Прежнее поведение: сплошной грунт 32×16×32 с вкраплениями камня.
	STARTER, ## Маленькая стартовая карта: выкопанная комната и тоннель-заход.
}

## Параметры стартовой карты (STARTER). Мир должен быть кратен CHUNK_SIZE.
const STARTER_WORLD_SIZE := Vector3i(24, 16, 24)
## Комната 8×4×8 в центре-снизу (ячейки x/z 8..15, y 2..5 — воздух).
const STARTER_ROOM_MIN := Vector3i(8, 2, 8)
const STARTER_ROOM_MAX := Vector3i(15, 5, 15)
## Тоннель-заход 2×2 от комнаты к краю карты (-Z): ячейки x 11..12, y 2..3, z 0..8.
const STARTER_TUNNEL_MIN := Vector3i(11, 2, 0)
const STARTER_TUNNEL_MAX := Vector3i(12, 3, 8)
## Пол стартовой комнаты (верх ячейки y=1) в мировых координатах, метры.
const STARTER_FLOOR_Y := 2.0

## Вызывается после изменения грунта: перечень удалённых ячеек.
signal terrain_changed(removed_cells: Array[Vector3i])

## Издаётся при постепенном разрушении одной ячейки (dig_cell): координаты
## ячейки и её материал (до удаления). Минимальный прототип учёта ресурсов
## (сигнал + счётчик harvested); предметы в мире — этап 6 ТЗ.
signal cell_removed(cell: Vector3i, material: int)

## Режим генерации мира (DEMO — прежнее поведение по умолчанию).
@export var gen_mode: GenMode = GenMode.DEMO

## Размер мира в ячейках (по осям должен быть кратен CHUNK_SIZE).
@export var world_size: Vector3i = VoxelData.WORLD_SIZE

## объёмные данные грунта (создаётся в _ready по world_size).
var voxel: VoxelData

## Количество выполненных перестроек чанков (для диагностики/отладки).
var rebuild_count := 0

## Счётчик добытых материалов (минимальный прототип ресурсов): ключ —
## VoxelData.VoxMaterial (int), значение — число разрушенных ячеек.
## Предметы в мире — этап 6 ТЗ; здесь только сигнал cell_removed + счётчик.
var harvested: Dictionary = {}

# Чанки: ключ — координаты чанка в чанковых координатах,
# значение — словарь { "body": StaticBody3D, "shape": CollisionShape3D, "mesh": MeshInstance3D }.
var _chunks: Dictionary = {}

# Корневой узел для чанков (удобно скрывать/отключать весь грунт).
var _chunks_root := Node3D.new()


func _ready() -> void:
	add_child(_chunks_root)
	voxel = VoxelData.new(world_size)
	match gen_mode:
		GenMode.DEMO:
			_generate_demo_terrain()
		GenMode.STARTER:
			_generate_starter_terrain()
	_build_all_chunks()


## Детерминированный узор вкраплений камня (единый для обоих режимов;
## «seed» зафиксирован константами-множителями в формуле, RNG не используется).
func _fill_stone_inclusions() -> void:
	var size := voxel.get_size()
	for y in range(size.y):
		for z in range(size.z):
			for x in range(size.x):
				# Детерминированный псевдослучайный узор вкраплений камня.
				var h := (x * 73856093) ^ (y * 19349663) ^ (z * 83492791)
				if absi(h) % 9 == 0:
					voxel.set_cell(x, y, z, VoxelData.VoxMaterial.STONE)


## Начальное заполнение demo-грунта: весь объём — SOIL с детерминированными
## вкраплениями STONE. (Генерация шума — задача будущих этапов.)
func _generate_demo_terrain() -> void:
	voxel.fill_box(Vector3i.ZERO, voxel.get_size() - Vector3i.ONE, VoxelData.VoxMaterial.SOIL)
	_fill_stone_inclusions()


## Стартовая карта (STARTER): детерминированная (seed-fixed) маленькая карта
## со стартовой выкопанной комнатой 8×4×8 в центре-снизу и тоннелем-заходом
## 2×2 к краю карты — гномам есть где ходить с первого кадра.
func _generate_starter_terrain() -> void:
	voxel.fill_box(Vector3i.ZERO, voxel.get_size() - Vector3i.ONE, VoxelData.VoxMaterial.SOIL)
	_fill_stone_inclusions()
	# Выкопать комнату и тоннель-заход (детерминированно, без RNG).
	voxel.fill_box(STARTER_ROOM_MIN, STARTER_ROOM_MAX, VoxelData.VoxMaterial.AIR)
	voxel.fill_box(STARTER_TUNNEL_MIN, STARTER_TUNNEL_MAX, VoxelData.VoxMaterial.AIR)


## Координаты чанка, содержащего ячейку (для ячеек внутри сетки).
func _chunk_coords_of(cell: Vector3i) -> Vector3i:
	return Vector3i(cell.x / CHUNK_SIZE.x, cell.y / CHUNK_SIZE.y, cell.z / CHUNK_SIZE.z)


## Множество координат чанков, затронутых списком ячеек.
func _chunks_touching(cells: Array[Vector3i]) -> Dictionary:
	var result: Dictionary = {}
	for cell in cells:
		result[_chunk_coords_of(cell)] = true
	return result


## Собрать (или пересобрать) один чанк по данным voxel.
func _rebuild_chunk(coords: Vector3i) -> void:
	var chunk_min := Vector3i(coords.x * CHUNK_SIZE.x, coords.y * CHUNK_SIZE.y, coords.z * CHUNK_SIZE.z)
	var mesh: ArrayMesh = ChunkMeshBuilder.build_mesh(voxel, chunk_min, CHUNK_SIZE)
	var collision: ConcavePolygonShape3D = ChunkMeshBuilder.build_collision(voxel, chunk_min, CHUNK_SIZE)

	var entry: Dictionary = _chunks.get(coords, {})
	var body: StaticBody3D = entry.get("body")
	if body == null:
		body = StaticBody3D.new()
		body.name = "Chunk_%d_%d_%d" % [coords.x, coords.y, coords.z]
		_chunks_root.add_child(body)
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.name = "ChunkMesh"
		body.add_child(mesh_instance)
		var collision_shape := CollisionShape3D.new()
		collision_shape.name = "ChunkCollision"
		body.add_child(collision_shape)
		entry = {
			"body": body,
			"mesh": mesh_instance,
			"shape": collision_shape,
		}
		_chunks[coords] = entry

	var mesh_instance: MeshInstance3D = entry["mesh"]
	var collision_shape: CollisionShape3D = entry["shape"]
	mesh_instance.mesh = mesh
	# Коллизия пересоздаётся полностью; для пустого чанка shape отключается.
	# Пустой чанк = у меша нет ни одной поверхности (те же данные, что у коллизии).
	if mesh.get_surface_count() > 0:
		collision_shape.shape = collision
	else:
		# shape = null отключает коллизию чанка (у CollisionShape3D нет enabled).
		collision_shape.shape = null
	rebuild_count += 1


## Перестроить все чанки сетки (начальное построение геометрии).
func _build_all_chunks() -> void:
	var size := voxel.get_size()
	var count_x: int = size.x / CHUNK_SIZE.x
	var count_y: int = size.y / CHUNK_SIZE.y
	var count_z: int = size.z / CHUNK_SIZE.z
	for y in count_y:
		for z in count_z:
			for x in count_x:
				_rebuild_chunk(Vector3i(x, y, z))


## Перестроить ТОЛЬКО затронутые чанки (по списку ячеек).
func rebuild_chunks(cells: Array[Vector3i]) -> void:
	for key in _chunks_touching(cells).keys():
		var coords: Vector3i = key
		_rebuild_chunk(coords)


## Удалить объём грунта [cell_min, cell_max] (включая границы) из данных,
## перестроить затронутые чанки, обновить коллизии и издать сигнал.
## Возвращает перечень реально удалённых ячеек.
##
## Сохранён как «мгновенное» удаление объёма для совместимости с тестами
## (test_terrain.gd): удаляет всё сразу, одним terrain_changed, одной
## перестройкой затронутых чанков. Постепенная копка по ударам — dig_cell.
func dig_box(cell_min: Vector3i, cell_max: Vector3i) -> Array[Vector3i]:
	var removed := voxel.remove_box(cell_min, cell_max)
	if removed.is_empty():
		return removed
	rebuild_chunks(removed)
	terrain_changed.emit(removed)
	return removed


## Постепенно разрушить ОДНУ ячейку (удар гнома): снизить hp на 1.
## Возвращает true, если ячейка разрушена этим ударом. При разрушении:
##   - перестроить ТОЛЬКО затронутый чанк (меш + коллизии);
##   - увеличить счётчик добытого материала (harvested);
##   - издать сигнал cell_removed(cell, material).
## По AIR-ячейке или вне сетки — false (грунт не удаляется мгновенно по клику;
## разрушение идёт по ударам со скоростью, зависящей от твёрдости материала).
func dig_cell(cell: Vector3i) -> bool:
	if voxel == null:
		return false
	var material: int = voxel.get_cell(cell.x, cell.y, cell.z)
	if material == VoxelData.VoxMaterial.AIR:
		return false
	var destroyed: bool = voxel.damage_cell(cell, 1)
	if not destroyed:
		return false
	# Учёт ресурса (минимальный прототип: сигнал + счётчик).
	harvested[material] = int(harvested.get(material, 0)) + 1
	# Перестройка только затронутых чанков (переиспользуется rebuild_chunks).
	rebuild_chunks([cell])
	cell_removed.emit(cell, material)
	return true


## Центр ячейки в мировых координатах (ячейка = 1 м, occupies [cell, cell+1)).
func cell_center(cell: Vector3i) -> Vector3:
	return Vector3(cell) + Vector3(0.5, 0.5, 0.5)


## Подобрать лучшую AIR-клетку рядом с заданными клетками — точку, к которой
## подходит гном, чтобы копать. Эвристика прототипа (полноценный 3D-поиск пути
## — этап 4 ТЗ): клетка, соседняя (6-смежность) с любой из заданных клеток и
## являющаяся AIR; приоритет — «стоячие» (твёрдый пол снизу) и более нижние,
## затем ближайшие к центру заданных клеток.
## Возвращает NO_ACCESS_CELL, если подходящих клеток нет.
func find_access_cell_near(cells: Array[Vector3i]) -> Vector3i:
	if voxel == null or cells.is_empty():
		return NO_ACCESS_CELL
	# Центр заданных клеток (для эвристики «ближайше»).
	var center := Vector3.ZERO
	for c: Vector3i in cells:
		center += Vector3(c)
	center /= float(cells.size())
	var best := NO_ACCESS_CELL
	var best_score := -1.0e9
	var dirs: Array[Vector3i] = [
		Vector3i(0, -1, 0), Vector3i(0, 1, 0),
		Vector3i(-1, 0, 0), Vector3i(1, 0, 0),
		Vector3i(0, 0, -1), Vector3i(0, 0, 1),
	]
	for c: Vector3i in cells:
		for d: Vector3i in dirs:
			var n: Vector3i = c + d
			if not voxel.in_bounds(n.x, n.y, n.z):
				continue
			if voxel.is_solid(n.x, n.y, n.z):
				continue # Точка подхода должна быть AIR (иначе гном не встанет).
			# «Стоячая» клетка: твёрдый пол снизу (иначе гном упадёт).
			var standable: bool = voxel.is_solid(n.x, n.y - 1, n.z)
			var score: float = 0.0
			if standable:
				score += 100.0
			score += float(voxel.get_size().y - n.y) # ниже — выше приоритет.
			score -= Vector3(n).distance_to(center)  # ближе к центру — выше.
			if score > best_score:
				best_score = score
				best = n
	return best
