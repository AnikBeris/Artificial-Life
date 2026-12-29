class_name VoxelData
extends RefCounted
## объёмные данные грунта (voxel-сетка) для 3D-мира.
##
## Мир — это прямоугольная сетка ячеек размером CELL_SIZE метров.
## Данные ячеек (материал) хранятся отдельно от геометрии:
## видимую геометрию и коллизии генерирует ChunkMeshBuilder по данным этой сетки.
##
## Ось Y — вверх. Ячейка (x, y, z) занимает в мировом пространстве куб
## [Vector3(x, y, z), Vector3(x + 1, y + 1, z + 1)] (размер ячейки = CELL_SIZE = 1 м).

## Размер сетки demo-мира в ячейках: 32 (X) × 16 (Y) × 32 (Z).
## Константы сохранены для совместимости; фактический размер экземпляра
## задаётся в _init и по умолчанию равен WORLD_SIZE.
const SIZE_X := 32
const SIZE_Y := 16
const SIZE_Z := 32
## Полный размер demo-сетки в метрах (ячейка = 1 м).
const WORLD_SIZE := Vector3i(SIZE_X, SIZE_Y, SIZE_Z)
## Размер одной ячейки в метрах.
const CELL_SIZE := 1.0

## Материал ячейки грунта.
enum VoxMaterial {
	AIR,   ## пустота (воздух)
	SOIL,  ## грунт / земля
	STONE, ## камень
	WOOD,  ## дерево (задел на постройки)
}

## Твёрдость материалов — число ударов (очков прочности) на разрушение ячейки.
## Используется системой постепенной копки (Этап 3 ТЗ, dig_cell/damage_cell):
## удар снижает hp ячейки на damage; при hp <= 0 ячейка становится AIR.
const HARDNESS: Dictionary = {
	VoxMaterial.SOIL: 1,
	VoxMaterial.STONE: 3,
}

# Материалы ячеек: индекс = x + z * _size.x + y * _size.x * _size.z.
var _cells := PackedInt32Array()

# Очки прочности ячеек (постепенное разрушение по ударам). Параллельный
# PackedInt32Array с _cells — тот же индекс. При установке материала hp
# инициализируется твёрдостью материала (минимум 1 для любого непустого);
# AIR — 0. Выбран простой типизированный вариант (параллельный массив),
# а не Dictionary, ради скорости и единой индексации с _cells.
var _hp := PackedInt32Array()

# Фактический размер сетки этого экземпляра (по умолчанию — demo-размер).
var _size := WORLD_SIZE


## Создать сетку заданного размера (по умолчанию — WORLD_SIZE, прежнее
## поведение полностью сохранено). Все оси должны быть положительными.
func _init(size: Vector3i = WORLD_SIZE) -> void:
	_size = size
	_cells.resize(_size.x * _size.y * _size.z)
	_cells.fill(VoxMaterial.AIR)
	_hp.resize(_size.x * _size.y * _size.z)
	_hp.fill(0)


## Количество ячеек по осям (X, Y, Z) этого экземпляра.
func get_size() -> Vector3i:
	return _size


## Является ли ячейка допустимой (внутри сетки).
func in_bounds(x: int, y: int, z: int) -> bool:
	return x >= 0 and y >= 0 and z >= 0 and x < _size.x and y < _size.y and z < _size.z


## Индекс ячейки во внутреннем массиве; -1 если ячейка вне сетки.
func _index(x: int, y: int, z: int) -> int:
	if not in_bounds(x, y, z):
		return -1
	return x + z * _size.x + y * _size.x * _size.z


## Материал ячейки. Вне сетки считается AIR.
func get_cell(x: int, y: int, z: int) -> VoxMaterial:
	var i := _index(x, y, z)
	if i < 0:
		return VoxMaterial.AIR
	# Возвращаем int: enum-тип VoxMaterial совместим с int.
	return _cells[i]


## Установить материал ячейки. Вне сетки — игнорируется.
## Очки прочности инициализируются твёрдостью материала (AIR — 0; для любого
## непустого материала минимум 1, чтобы ячейка не разрушалась «сама собой»).
func set_cell(x: int, y: int, z: int, material: VoxMaterial) -> void:
	var i := _index(x, y, z)
	if i >= 0:
		_cells[i] = material
		_hp[i] = 0 if material == VoxMaterial.AIR else maxi(HARDNESS.get(material, 0), 1)


## Очки прочности ячейки (0 — AIR или вне сетки).
func get_hp(cell: Vector3i) -> int:
	var i := _index(cell.x, cell.y, cell.z)
	if i < 0:
		return 0
	return _hp[i]


## Нанести урон ячейке (удар гнома): уменьшить hp на damage.
## Возвращает true, если ячейка разрушена этим ударом (hp <= 0 → становится
## AIR). По AIR-ячейке или вне сетки — false (нанесение урона пустоте).
func damage_cell(cell: Vector3i, damage: int) -> bool:
	var i := _index(cell.x, cell.y, cell.z)
	if i < 0:
		return false
	if _cells[i] == VoxMaterial.AIR:
		return false
	_hp[i] -= damage
	if _hp[i] <= 0:
		_cells[i] = VoxMaterial.AIR
		_hp[i] = 0
		return true
	return false


## Ячейка заполнена (не AIR). Вне сетки — false.
func is_solid(x: int, y: int, z: int) -> bool:
	return get_cell(x, y, z) != VoxMaterial.AIR


## Твёрдость материала ячейки (0 для AIR).
## Используется для постепенной раскопки в будущих этапах.
func get_hardness(x: int, y: int, z: int) -> int:
	var m := get_cell(x, y, z)
	return HARDNESS.get(m, 0)


## Заполнить прямоугольный блок (включая границы) указанным материалом.
func fill_box(cell_min: Vector3i, cell_max: Vector3i, material: VoxMaterial) -> void:
	for y in range(cell_min.y, cell_max.y + 1):
		for z in range(cell_min.z, cell_max.z + 1):
			for x in range(cell_min.x, cell_max.x + 1):
				set_cell(x, y, z, material)


## Удалить весь непустой объём в границах [cell_min, cell_max] (включая границы).
## Возвращает перечень реально удалённых ячеек (до удаления — не AIR).
func remove_box(cell_min: Vector3i, cell_max: Vector3i) -> Array[Vector3i]:
	var removed: Array[Vector3i] = []
	for y in range(cell_min.y, cell_max.y + 1):
		for z in range(cell_min.z, cell_max.z + 1):
			for x in range(cell_min.x, cell_max.x + 1):
				if not in_bounds(x, y, z):
					continue
				if is_solid(x, y, z):
					removed.append(Vector3i(x, y, z))
					set_cell(x, y, z, VoxMaterial.AIR)
	return removed
