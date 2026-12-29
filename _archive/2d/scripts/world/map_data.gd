class_name MapData
extends RefCounted
## Модель разрушаемой клеточной карты мира.
## Хранит размер и массив клеток; каждая клетка — словарь {"type": TileType, "hp": int}.
## Данные сериализуются через to_dict()/from_dict() для будущей Save System.


## Клетки карты, индекс = y * width + x.
## Каждая клетка: {"type": TileDefs.TileType, "hp": int} (hp актуален только для разрушаемых типов).
var cells: Array[Dictionary] = []

var width: int = 0
var height: int = 0


## Создать пустую карту заданного размера; все клетки заполняются типом fill_type.
func _init(new_width: int = 0, new_height: int = 0, fill_type: TileDefs.TileType = TileDefs.TileType.WALL) -> void:
	resize(new_width, new_height, fill_type)


## Изменить размер карты, заполнив все клетки типом fill_type с его начальной прочностью.
func resize(new_width: int, new_height: int, fill_type: TileDefs.TileType = TileDefs.TileType.WALL) -> void:
	width = maxi(new_width, 0)
	height = maxi(new_height, 0)
	cells.clear()
	cells.resize(width * height)
	var initial_hp: int = TileDefs.hardness(fill_type)
	for index: int in cells.size():
		cells[index] = {"type": fill_type, "hp": initial_hp}


## Проверить, что клетка находится внутри карты.
func is_inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < width and cell.y < height


## Индекс клетки в массиве; бросает ошибку при выходе за границы (внутри использовать только после is_inside).
func _index_of(cell: Vector2i) -> int:
	return cell.y * width + cell.x


## Получить копию данных клетки. Для клетки вне карты возвращает пустой Dictionary.
func get_cell(cell: Vector2i) -> Dictionary:
	if not is_inside(cell):
		return {}
	return (cells[_index_of(cell)] as Dictionary).duplicate()


## Получить тип клетки; для клетки вне карты — EMPTY.
func get_type(cell: Vector2i) -> TileDefs.TileType:
	if not is_inside(cell):
		return TileDefs.TileType.EMPTY
	return cells[_index_of(cell)]["type"]


## Установить тип клетки. Прочность сбрасывается к значению по умолчанию для типа.
## Для клетки вне карты ничего не меняется.
func set_cell(cell: Vector2i, type: TileDefs.TileType) -> void:
	if not is_inside(cell):
		return
	var cell_data: Dictionary = cells[_index_of(cell)]
	cell_data["type"] = type
	cell_data["hp"] = TileDefs.hardness(type)
	cells[_index_of(cell)] = cell_data


## Ударить по клетке (копать). Уменьшает hp на 1; при hp <= 0 клетка становится EMPTY.
## Возвращает true, если клетка полностью разрушена этим ударом.
## Для неразрушаемых типов и клеток вне карты всегда false.
func break_cell(cell: Vector2i) -> bool:
	if not is_inside(cell):
		return false
	var type: TileDefs.TileType = get_type(cell)
	if not TileDefs.is_destructible(type):
		return false
	var cell_data: Dictionary = cells[_index_of(cell)]
	var new_hp: int = int(cell_data["hp"]) - 1
	if new_hp > 0:
		cell_data["hp"] = new_hp
		cells[_index_of(cell)] = cell_data
		return false
	# Клетка разрушена: остаётся пустота.
	set_cell(cell, TileDefs.TileType.EMPTY)
	return true


## Глубокая копия карты (независимый массив клеток).
func copy() -> MapData:
	var result: MapData = MapData.new()
	result.width = width
	result.height = height
	result.cells = cells.duplicate(true)
	return result


## Сериализовать карту в Dictionary (для Save System).
func to_dict() -> Dictionary:
	var cells_serialized: Array[Dictionary] = []
	for cell_data: Dictionary in cells:
		cells_serialized.append({
			"type": int(cell_data["type"]),
			"hp": int(cell_data["hp"]),
		})
	return {
		"width": width,
		"height": height,
		"cells": cells_serialized,
	}


## Загрузить карту из Dictionary, полученного to_dict().
## Возвращает true при успехе; при неверных данных карта остаётся нетронутой.
func from_dict(data: Dictionary) -> bool:
	if not data.has("width") or not data.has("height") or not data.has("cells"):
		push_error("MapData.from_dict: отсутствуют обязательные ключи")
		return false
	var new_width: int = int(data["width"])
	var new_height: int = int(data["height"])
	var raw_cells: Variant = data["cells"]
	if new_width <= 0 or new_height <= 0 or not (raw_cells is Array):
		push_error("MapData.from_dict: некорректные width/height/cells")
		return false
	var raw_array: Array = raw_cells as Array
	if raw_array.size() != new_width * new_height:
		push_error("MapData.from_dict: размер массива клеток не совпадает с width*height")
		return false
	# Валидация всех клеток до применения, чтобы не оставить карту в полуразобранном виде.
	var validated: Array[Dictionary] = []
	validated.resize(raw_array.size())
	for i: int in raw_array.size():
		var entry: Variant = raw_array[i]
		if not (entry is Dictionary):
			push_error("MapData.from_dict: клетка %d не является Dictionary" % i)
			return false
		var entry_dict: Dictionary = entry as Dictionary
		if not entry_dict.has("type") or not entry_dict.has("hp"):
			push_error("MapData.from_dict: в клетке %d нет type/hp" % i)
			return false
		var cell_type: int = int(entry_dict["type"])
		if cell_type < 0 or cell_type >= TileDefs.TILE_COUNT:
			push_error("MapData.from_dict: неизвестный тип клетки %d: %d" % [i, cell_type])
			return false
		validated[i] = {"type": cell_type, "hp": int(entry_dict["hp"])}
	width = new_width
	height = new_height
	cells = validated
	return true