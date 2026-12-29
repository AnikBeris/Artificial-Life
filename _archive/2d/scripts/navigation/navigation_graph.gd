class_name NavigationGraph
extends RefCounted
## Граф навигации поверх данных карты (MapData).
## Строит AStarGrid2D по правилам проходимости TileDefs: непроходимы WALL,
## DIRT, ORE_STONE; лестницы STAIR_UP/STAIR_DOWN проходимы (is_passable их
## не блокирует). Координаты клеток графа совпадают с координатами карты.
## Поддерживает точечное обновление клетки после разрушения/постановки тайла
## без полного перестроения графа.
##
## Задел под multi-level: get_transition() возвращает описание перехода через
## лестницу. Сейчас карта одна (уровень 0), поле "next" пустое — API готов
## к подключению нескольких уровней без изменения вызывающего кода.


## Номер текущего уровня карты (пока единственный — 0).
const CURRENT_LEVEL: int = 0

## Ссылка на карту-источник; граф строится по её данным.
var _map: MapData

## Построенный граф; null, пока карта не задана или карта пуста.
var _graph: AStarGrid2D


## Перестроить граф под новую карту.
## При null/пустой карте граф сбрасывается в null.
func rebuild(map: MapData) -> void:
	_map = map
	if map == null or map.width <= 0 or map.height <= 0:
		_graph = null
		return

	var graph: AStarGrid2D = AStarGrid2D.new()
	graph.region = Rect2i(Vector2i.ZERO, Vector2i(map.width, map.height))
	graph.cell_size = Vector2(TileDefs.TILE_SIZE, TileDefs.TILE_SIZE)
	# Диагонали разрешены только если обе ортогональные соседние клетки проходимы
	# (DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES). Выбор обоснован так:
	#  - NEVER запретил бы диагональные ходы вообще, что выглядело бы неестественно
	#    для гнома, обходящего залежь;
	#  - ALWAYS разрешило бы "срезать углы" через стены/залежи — физически
	#    недостижимый для персонажа путь;
	#  - ONLY_IF_NO_OBSTACLES — компромисс: диагональ допустима, когда свободны
	#    обе прилегающие клетки, то есть среза углов через препятствия нет.
	graph.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	# Первый update() инициализирует внутреннюю сетку под region/cell_size.
	graph.update()

	# Заполнение solid-точек: непроходимо всё, что не проходимое по правилам TileDefs.
	for y: int in map.height:
		for x: int in map.width:
			var cell: Vector2i = Vector2i(x, y)
			var cell_type: TileDefs.TileType = map.get_type(cell)
			graph.set_point_solid(cell, not TileDefs.is_passable(cell_type))
	# Второй update() пересчитывает диагональные связи после установки solid-точек.
	graph.update()

	_graph = graph


## Точечное обновление клетки после изменения её типа (разрушение/постановка тайла)
## без полного перестроения графа. new_type — значение TileDefs.TileType (int).
## При некорректных входных данных или рассогласовании состояния выполняется
## фолбэк на полный rebuild(map).
func update_cell(cell: Vector2i, new_type: int) -> void:
	if _map == null or _graph == null:
		push_warning("NavigationGraph.update_cell: граф не построен")
		if _map != null:
			rebuild(_map)
		return
	if not _map.is_inside(cell) or new_type < 0 or new_type >= TileDefs.TILE_COUNT:
		push_warning("NavigationGraph.update_cell: недопустимая клетка %s или тип %d" % [str(cell), new_type])
		return

	# int → enum допустимо: TileType базируется на int, проверка диапазона выше.
	var cell_type: TileDefs.TileType = new_type
	var should_be_solid: bool = not TileDefs.is_passable(cell_type)
	_graph.set_point_solid(cell, should_be_solid)
	_graph.update()

	# Фолбэк: если состояние клетки в графе не совпало с ожидаемым —
	# перестроить граф целиком, чтобы не оставить его в рассогласованном виде.
	if _graph.is_point_solid(cell) != should_be_solid:
		push_warning("NavigationGraph.update_cell: рассогласование графа, выполняю rebuild")
		rebuild(_map)


## Маршрут из from_cell в to_cell как список клеток (включая обе конечные).
## Пустой массив, если граф не построен, клетки вне карты, одна из клеток
## непроходима или маршрут не существует. start == end -> [start].
func find_path(from_cell: Vector2i, to_cell: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if _map == null or _graph == null:
		return result
	if not _map.is_inside(from_cell) or not _map.is_inside(to_cell):
		return result
	if from_cell == to_cell:
		result.append(from_cell)
		return result
	# Непроходимая конечная клетка маршрута недостижима в принципе.
	if _graph.is_point_solid(from_cell) or _graph.is_point_solid(to_cell):
		return result

	# Возвращаемый тип — упакованный массив клеток (PackedVector2iArray);
	# отдельного имени типа в GDScript нет, поэтому используется вывод типа.
	var path := _graph.get_id_path(from_cell, to_cell)
	for cell: Vector2i in path:
		result.append(cell)
	return result


## Достижима ли to_cell из from_cell (тот же контракт, что у find_path).
func is_reachable(from_cell: Vector2i, to_cell: Vector2i) -> bool:
	return find_path(from_cell, to_cell).size() > 0


## Описание перехода через лестницу в клетке.
## Для STAIR_DOWN/STAIR_UP возвращает {"level": int, "cell": Vector2i, "next": Dictionary};
## иначе — пустой Dictionary. Пока уровень один (CURRENT_LEVEL = 0), "next" пуст:
## реальные переходы между уровнями будут добавлены при появлении multi-level карт.
func get_transition(cell: Vector2i) -> Dictionary:
	var result: Dictionary = {}
	if _map == null or not _map.is_inside(cell):
		return result
	var cell_type: TileDefs.TileType = _map.get_type(cell)
	if cell_type == TileDefs.TileType.STAIR_DOWN or cell_type == TileDefs.TileType.STAIR_UP:
		result = {"level": CURRENT_LEVEL, "cell": cell, "next": {}}
	return result


## Есть ли построенный граф (карта задана и не пуста).
func is_built() -> bool:
	return _graph != null and _map != null