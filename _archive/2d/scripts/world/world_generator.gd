class_name WorldGenerator
extends RefCounted
## Детерминированный генератор тестового подземного уровня.
## Алгоритм: несколько связанных коридорами комнат, залежи DIRT/ORE_STONE,
## одна лестница STAIR_DOWN. Вся случайность идёт через один RandomNumberGenerator,
## заданный seed, поэтому одинаковый seed всегда даёт одинаковую карту.


const MIN_ROOM_SIZE: int = 4
const MAX_ROOM_SIZE: int = 9
const ROOM_MARGIN: int = 2          ## минимальный отступ комнат от края карты
const ROOM_GAP: int = 1             ## минимальный зазор между комнатами (стены)
const MAX_ROOM_ATTEMPTS: int = 40   ## максимум попыток расстановки на одну комнату

const DIRT_BLOB_CHANCE: float = 0.7 ## вероятность, что залежь будет землёй, а не рудой


var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
## Клетки коридоров: их нельзя перекрывать залежами, чтобы уровень оставался проходимым.
var _corridor_cells: Dictionary = {}


## Сгенерировать карту по seed и размеру.
func generate(map_seed: int, size: Vector2i) -> MapData:
	_rng.seed = map_seed
	_corridor_cells.clear()

	var map: MapData = MapData.new(size.x, size.y)
	var rooms: Array[Rect2i] = _place_rooms(size)
	_carve_rooms(map, rooms)
	_connect_rooms(map, rooms)
	var stair_cell: Vector2i = _place_stair_down(map, rooms)
	_seed_deposits(map, stair_cell)
	return map


## Расставить непересекающиеся комнаты с зазором ROOM_GAP внутри карты.
func _place_rooms(size: Vector2i) -> Array[Rect2i]:
	var rooms: Array[Rect2i] = []
	var target_count: int = clampi(int(float(size.x * size.y) / 300.0) + 3, 4, 8)
	var attempts: int = 0
	while rooms.size() < target_count and attempts < target_count * MAX_ROOM_ATTEMPTS:
		attempts += 1
		var room_w: int = _rng.randi_range(MIN_ROOM_SIZE, MAX_ROOM_SIZE)
		var room_h: int = _rng.randi_range(MIN_ROOM_SIZE, MAX_ROOM_SIZE)
		var max_x: int = size.x - ROOM_MARGIN - room_w
		var max_y: int = size.y - ROOM_MARGIN - room_h
		if max_x < ROOM_MARGIN or max_y < ROOM_MARGIN:
			continue
		var room: Rect2i = Rect2i(
			_rng.randi_range(ROOM_MARGIN, max_x),
			_rng.randi_range(ROOM_MARGIN, max_y),
			room_w, room_h)
		var overlaps: bool = false
		for existing: Rect2i in rooms:
			if room.grow(ROOM_GAP).intersects(existing):
				overlaps = true
				break
		if not overlaps:
			rooms.append(room)
	return rooms


## Выкопать пол всех комнат (стены по периметру остаются WALL автоматически).
func _carve_rooms(map: MapData, rooms: Array[Rect2i]) -> void:
	for room: Rect2i in rooms:
		for y: int in range(room.position.y, room.position.y + room.size.y):
			for x: int in range(room.position.x, room.position.x + room.size.x):
				map.set_cell(Vector2i(x, y), TileDefs.TileType.FLOOR)


## Соединить комнаты последовательными Г-образными коридорами (центр в центр).
func _connect_rooms(map: MapData, rooms: Array[Rect2i]) -> void:
	for i: int in range(1, rooms.size()):
		_carve_corridor(map, _center_of(rooms[i - 1]), _center_of(rooms[i]))


func _center_of(room: Rect2i) -> Vector2i:
	return room.position + room.size / 2


func _carve_corridor(map: MapData, from: Vector2i, to: Vector2i) -> void:
	var pos: Vector2i = from
	while pos.x != to.x:
		pos.x += 1 if to.x > pos.x else -1
		_carve_single_cell(map, pos)
	while pos.y != to.y:
		pos.y += 1 if to.y > pos.y else -1
		_carve_single_cell(map, pos)


## Выкопать одну клетку коридора и отметить её как коридорную.
func _carve_single_cell(map: MapData, cell: Vector2i) -> void:
	if not map.is_inside(cell):
		return
	_corridor_cells[cell] = true
	if map.get_type(cell) == TileDefs.TileType.WALL:
		map.set_cell(cell, TileDefs.TileType.FLOOR)


## Поставить единственную лестницу вниз в случайной клетке случайной комнаты.
## Возвращает клетку лестницы или Vector2i(-1, -1), если комнат нет.
func _place_stair_down(map: MapData, rooms: Array[Rect2i]) -> Vector2i:
	if rooms.is_empty():
		return Vector2i(-1, -1)
	var room: Rect2i = rooms[_rng.randi_range(0, rooms.size() - 1)]
	var stair_cell: Vector2i = Vector2i(
		room.position.x + _rng.randi_range(0, room.size.x - 1),
		room.position.y + _rng.randi_range(0, room.size.y - 1))
	map.set_cell(stair_cell, TileDefs.TileType.STAIR_DOWN)
	return stair_cell


## Разбросать залежи DIRT/ORE_STONE по полам комнат, не трогая коридоры и лестницу.
func _seed_deposits(map: MapData, stair_cell: Vector2i) -> void:
	var candidates: Array[Vector2i] = _collect_room_floor_cells(map, stair_cell)
	if candidates.is_empty():
		return
	var blob_count: int = clampi(int(float(candidates.size()) / 8.0), 4, 24)
	for i: int in blob_count:
		var start: Vector2i = candidates[_rng.randi_range(0, candidates.size() - 1)]
		var deposit_type: TileDefs.TileType = TileDefs.TileType.DIRT \
			if _rng.randf() < DIRT_BLOB_CHANCE else TileDefs.TileType.ORE_STONE
		_grow_blob(map, start, deposit_type)


## Собрать клетки пола комнат (без коридоров и лестницы) как кандидаты для залежей.
func _collect_room_floor_cells(map: MapData, stair_cell: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y: int in map.height:
		for x: int in map.width:
			var cell: Vector2i = Vector2i(x, y)
			if map.get_type(cell) != TileDefs.TileType.FLOOR:
				continue
			if _corridor_cells.has(cell) or cell == stair_cell:
				continue
			result.append(cell)
	return result


## Вырастить залежь случайным блужданием от start: каждая пройденная клетка пола
## (не коридор) превращается в залежь заданного типа.
func _grow_blob(map: MapData, start: Vector2i, deposit_type: TileDefs.TileType) -> void:
	var current: Vector2i = start
	var steps: int = _rng.randi_range(6, 14)
	for i: int in steps:
		if map.get_type(current) == TileDefs.TileType.FLOOR and not _corridor_cells.has(current):
			map.set_cell(current, deposit_type)
		# Ортогональный случайный шаг к одному из четырёх соседей.
		var step: Vector2i = Vector2i(_rng.randi_range(-1, 1), _rng.randi_range(-1, 1))
		if step.x != 0 and step.y != 0:
			if _rng.randf() < 0.5:
				step.y = 0
			else:
				step.x = 0
		current += step