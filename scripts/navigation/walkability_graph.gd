class_name WalkabilityGraph
extends RefCounted
## Собственный граф проходимости по воксельной сетке мира (v0.11.0 «Кисти,
## пещеры, лазание»; v0.9.0 ТЗ-world-v2 §6: не глобальный NavMesh — свой граф
## проходимых позиций + A*).
##
## Мир: 128×96×3 вокселя по 0.5 м; X — горизонталь, Y — вверх, Z — глубина
## (3 ряда: 0 — передний, 1 — средний, 2 — дальний). Воксельные координаты
## клеток (Vector3i) — как у VoxelWorldAdapter.get_material().
##
## Узел графа — СТОЯЧАЯ ПОЗИЦИЯ (feet-клетка персонажа 1×2×1 вокселя = 0.5×1.0×0.5 м):
##   - (x, y, z)     — AIR (клетка ног);
##   - (x, y+1, z)   — AIR (клетка головы);
##   - (x, y-1, z)   — НЕ AIR (опора/пол).
## is_standing(cell) проверяет это правило по текущим материалам адаптера
## (ground truth); узлы графа (_nodes) — те же позиции, закешированные при
## build()/update_after_change(). Мировая позиция ступней для узла (x,y,z):
##   X = (x + 0.5)·0.5, Y = y·0.5 (верх опорной клетки = пол), Z = (z + 0.5)·0.5.
##
## Узел ЛАЗАНИЯ (v0.11.0, лазание по задней стенке — плоскость z=2):
##   - позиция лазания — (x, y, z=1) (средний ряд) при AIR (x,y,1) (ноги),
##     AIR (x,y+1,1) (голова — запас высоты, голова не в породе) и твёрдой
##     породе за спиной (x,y,2) (любой материал, кроме AIR — копаемая или
##     неразрушимая);
##   - is_climbable(cell) проверяет правило по материалам адаптера;
##   - get_climb_neighbors(cell) — соседи-лазания (X±1 и Y±1 в плоскости z=1,
##     если они тоже climbable);
##   - связь с обычными стоячими позициями (z=1): сесть/спрыгнуть на пол
##     (стоячая позиция под собой/рядом на ступеньку ниже) и подойти к стене /
##     забраться с пола (стоячая позиция → клетка лазания на той же высоте;
##     на ступеньку выше — только при запасе высоты над головой стоячего).
## Узлы-координаты общие: клетка (x,y,1) может быть одновременно стоячей и
## позицией лазания — тогда у неё есть рёбра обоих типов.
## Досягаемость с позиции лазания (x, y, 1): тело занимает клетки y и y+1,
## поэтому висящий гном копает клетки в пределах dx ∈ [-1,1] и dy ∈ [-1,2]
## (в т.ч. верхние клетки над головой y+2 и клетки перед собой z=0 / за спиной
## z=2) — см. _work_candidates.
##
## Рёбра и веса:
##   - стоячие (стоимость 1, WALK_EDGE_COST):
##       шаг по X:      (x±1, y,   z), если стоячая (симметрично);
##       подъём на 1:   (x±1, y+1, z), если стоячая (ступенька 0.5 м) И над
##                      головой исходной позиции есть запас высоты: (x, y+2, z) —
##                      AIR (иначе в 2-воксельном коридоре с потолком сразу над
##                      головой подъём невозможен);
##       спуск на 1:    (x±1, y-1, z), если стоячая (гравитация);
##       шаг по Z:      (x,   y,   z±1), если стоячая (переход между рядами глубины);
##   - лазания (стоимость 2, CLIMB_EDGE_COST — скорость 0.5× от ходьбы):
##       вертикально:   (x, y±1, 1), если обе позиции climbable;
##       вдоль стены:   (x±1, y, 1), если обе позиции climbable;
##       стоячая ↔ лазание: см. связь выше.
## Стоимость ребра: get_move_cost(from, to) (0 — ребра нет; 1 — ходьба,
## 2 — лазание).
##
## Алгоритмы:
##   - find_path(from, to) — A* по графу с весами рёбер (своя бинарная куча,
##     эвристика — |dz| + max(|dx|, |dy|): допустима и консистентна для
##     рёбер стоимости ≥ 1); возвращает путь [from, ..., to] включительно или
##     [] (недостижимо / узла нет в графе); рёбра лазания используются;
##   - find_work_position(from, cell) — ближайшая достижимая рабочая позиция для
##     копания клетки cell: стоячие позиции — соседи cell по X/Y (Чебышёв ≤ 1 в
##     том же z-ряду, исключая саму cell) И позиции лазания (z=1) в пределах
##     досягаемости вокруг (dx, dy ≤ 1; клетки над головой/впереди/за спиной —
##     в т.ч. работа на весу с задней стенки), достижимые из from по взвешенному
##     графу (Dijkstra); INVALID_CELL если таких нет;
##   - find_work_for_cells(from, cells) — то же для набора клеток задания (один
##     Dijkstra на все клетки): ближайшая пара (целевая клетка, рабочая позиция).
##
## Построение и обновление:
##   - build(adapter) — полный перебор сетки (128×96×3 = 36 864 клетки; 1 чтение
##     материала для большинства клеток — сплошные отсеиваются сразу);
##   - update_after_change(cell) — ЛОКАЛЬНОЕ обновление после удаления/правки
##     клетки: пересчёт standing/climb membership в окрестности 3×3×3 вокруг
##     cell (27 кандидатов; membership узла (x,y,1) зависит от материалов
##     (x,y,1), (x,y,2), (x,y±1,1)) и пересчёт рёбер у всех узлов в окрестности
##     5×5×5 (125 кандидатов). Сложность O(1). ВАЖНО: вызывать для КАЖДОЙ
##     изменённой клетки (или update_after_cells / build после массовых правок
##     вроде постановки пещеры/оболочки).
##
## version увеличивается при каждом build/update_after_change — по нему
## DigJobSystem сбрасывает пропуски недостижимых заданий, а WorldDwarf замечает
## изменения геометрии.

## Нет узла/позиции (find_work_position).
const INVALID_CELL := Vector3i(-1, -1, -1)
## Шаг стоячей позиции вверх/вниз (клетка головы/опоры).
const UP := Vector3i(0, 1, 0)
const DOWN := Vector3i(0, -1, 0)
## Ряд Z позиций лазания (средний) и сдвиг к задней стенке (z=2, дальний ряд).
const CLIMB_Z := 1
const CLIMB_BACK_OFFSET := Vector3i(0, 0, 1)
## Стоимость рёбер: ходьба 1, шаг лазания 2 (скорость 0.5× от ходьбы).
const WALK_EDGE_COST := 1
const CLIMB_EDGE_COST := 2

## Адаптер мира (единственный источник материалов — VoxelWorldAdapter).
var _adapter: VoxelWorldAdapter
## Узлы графа (стоячие ∪ лазания): Vector3i → Array[Vector3i] (соседи).
var _nodes: Dictionary = {}
## Стоячие узлы (подмножество _nodes): Vector3i → true.
var _standing_nodes: Dictionary = {}
## Узлы лазания (подмножество _nodes): Vector3i → true.
var _climb_nodes: Dictionary = {}
var _built: bool = false
## Версия графа: растёт при каждом построении/локальном обновлении.
var version: int = 0


## Конструктор: adapter можно передать сразу — граф строится немедленно
## (мир должен быть загружен: до загрузки блоки отдают AIR).
func _init(adapter: VoxelWorldAdapter = null) -> void:
	if adapter != null:
		_adapter = adapter
		build()


## Задать адаптер без перестройки (далее вызвать build()).
func set_adapter(adapter: VoxelWorldAdapter) -> void:
	_adapter = adapter
	_built = false


## Построен ли граф (build()/update_after_change() выполнялись).
func is_built() -> bool:
	return _built


## Полное построение графа по текущим материалам адаптера (backup/после
## массовых правок). adapter != null — заодно сменить адаптер.
func build(adapter: VoxelWorldAdapter = null) -> void:
	if adapter != null:
		_adapter = adapter
	_nodes.clear()
	_standing_nodes.clear()
	_climb_nodes.clear()
	_built = false
	if _adapter == null:
		return
	var size: Vector3i = _adapter.get_world_size()
	# 1) Узлы: стоячие позиции (2 AIR на твёрдой опоре) и позиции лазания
	#    (AIR в среднем ряду при твёрдой породе в заднем ряду).
	for z in range(size.z):
		for x in range(size.x):
			for y in range(size.y):
				var cell := Vector3i(x, y, z)
				if _is_standing_material(cell, size):
					_standing_nodes[cell] = true
				if _is_climbable_material(cell, size):
					_climb_nodes[cell] = true
	for cell: Vector3i in _standing_nodes.keys():
		_nodes[cell] = true
	for cell: Vector3i in _climb_nodes.keys():
		_nodes[cell] = true
	# 2) Рёбра: для каждого узла — соседи по правилам (см. шапку).
	for cell: Vector3i in _nodes.keys():
		_nodes[cell] = _compute_neighbors(cell)
	_built = true
	version += 1


## Проверка стоячей позиции по ПРАВИЛУ и текущим материалам адаптера:
## (x,y,z) и (x,y+1,z) — AIR, (x,y-1,z) — не AIR; клетки в границах мира.
func is_standing(cell: Vector3i) -> bool:
	if _adapter == null:
		return false
	return _is_standing_material(cell, _adapter.get_world_size())


## Проверка позиции лазания по ПРАВИЛУ и текущим материалам адаптера (v0.11.0):
## клетка среднего ряда (x, y, z=1) — AIR, а за спиной (x, y, z=2) — твёрдая
## порода (не AIR; копаемая или неразрушимая — любая твёрдая).
func is_climbable(cell: Vector3i) -> bool:
	if _adapter == null:
		return false
	return _is_climbable_material(cell, _adapter.get_world_size())


## Есть ли узел (стоячий или лазания) в построенном графе.
func has_node(cell: Vector3i) -> bool:
	return _nodes.has(cell)


## Число узлов графа (стоячие + лазания).
func get_node_count() -> int:
	return _nodes.size()


## Соседи узла в графе (пустой массив, если узла нет).
func get_neighbors(cell: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if not _nodes.has(cell):
		return result
	var neighbors: Array[Vector3i] = _nodes[cell]
	for neighbor: Vector3i in neighbors:
		result.append(neighbor)
	return result


## Соседи-лазания узла (v0.11.0): (x±1, y, 1) и (x, y±1, 1), если они есть в
## графе как позиции лазания. Пустой массив, если cell не позиция лазания.
func get_climb_neighbors(cell: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if not _climb_nodes.has(cell):
		return result
	for dx: int in [-1, 1]:
		var lateral := Vector3i(cell.x + dx, cell.y, CLIMB_Z)
		if _climb_nodes.has(lateral):
			result.append(lateral)
	for dy: int in [-1, 1]:
		var vertical := Vector3i(cell.x, cell.y + dy, CLIMB_Z)
		if _climb_nodes.has(vertical):
			result.append(vertical)
	return result


## Стоимость ребра from → to: 0 — ребра нет; WALK_EDGE_COST (1) — ходьба
## (оба конца — стоячие позиции); CLIMB_EDGE_COST (2) — шаг лазания
## (участвует позиция лазания; скорость 0.5× от ходьбы).
func get_move_cost(from: Vector3i, to: Vector3i) -> int:
	if not _nodes.has(from) or not _nodes.has(to):
		return 0
	var neighbors: Array[Vector3i] = _nodes[from]
	if not neighbors.has(to):
		return 0
	return _edge_cost(from, to)


# --- Поиск пути и рабочих позиций ---

## A* по графу с весами рёбер: путь [from, ..., to] включительно. [] — from/to
## не в графе или путь недостижим. Эвристика — |dz| + max(|dx|, |dy|)
## (допустимая и консистентная: стоимости рёбер 1/2, шаг меняет координаты не
## более чем на 1), открытый список — бинарная куча по f = g + h. Рёбра лазания
## (стоимость 2) используются наравне с ходьбой (стоимость 1).
func find_path(from: Vector3i, to: Vector3i) -> Array[Vector3i]:
	var empty: Array[Vector3i] = []
	if _nodes.is_empty() or not _nodes.has(from) or not _nodes.has(to):
		return empty
	if from == to:
		var single: Array[Vector3i] = [from]
		return single
	var came_from: Dictionary = {}
	var g_score: Dictionary = {}
	g_score[from] = 0
	var closed: Dictionary = {}
	var heap_nodes: Array[Vector3i] = []
	var heap_priority: Array[int] = []
	_heap_push(heap_nodes, heap_priority, from, _heuristic(from, to))
	while not heap_nodes.is_empty():
		var current: Vector3i = _heap_pop(heap_nodes, heap_priority)
		if closed.has(current):
			continue
		if current == to:
			return _reconstruct_path(came_from, current)
		closed[current] = true
		var current_g: int = g_score[current]
		var neighbors: Array[Vector3i] = _nodes[current]
		for neighbor: Vector3i in neighbors:
			# Эвристика консистентна → закрытый узел уже имеет оптимальное g.
			if closed.has(neighbor):
				continue
			var tentative: int = current_g + _edge_cost(current, neighbor)
			if g_score.has(neighbor) and tentative >= int(g_score[neighbor]):
				continue
			came_from[neighbor] = current
			g_score[neighbor] = tentative
			_heap_push(heap_nodes, heap_priority, neighbor, tentative + _heuristic(neighbor, to))
	return empty


## Кандидаты рабочей позиции для копания клетки cell (v0.11.0 — публичный API
## для классификации превью и проверок доступности):
##   - стоячие узлы — соседи cell по X/Y (dx, dy ∈ {-1,0,1}, dz = 0, исключая
##     саму cell);
##   - позиции лазания (x, y, z=1) в пределах досягаемости вокруг cell
##     (dx, dy ∈ {-1,0,1}; по Z позиция лазания покрывает ряды 0..2 — клетки
##     на весу перед/над/за спиной висящего гнома).
## Пустой массив, если кандидатов нет.
func get_work_positions(cell: Vector3i) -> Array[Vector3i]:
	return _work_candidates(cell)


## Множество узлов графа, достижимых из from (Dijkstra по взвешенным рёбрам):
## Dictionary Vector3i → int (минимальная стоимость пути в единицах стоимости
## рёбер: ходьба 1, лазание 2). Пустой словарь, если from не в графе.
## Используется DigZoneTool (цвета превью) и DigJobSystem (SUSPENDED/PENDING
## при изменении графа).
func get_reachable_nodes(from: Vector3i) -> Dictionary:
	return _distances_from(from)


## Есть ли у клетки cell достижимая из from рабочая позиция (стоячая или
## лазания). false — from не в графе или подхода нет.
func is_cell_accessible(from: Vector3i, cell: Vector3i) -> bool:
	if not _nodes.has(from):
		return false
	var distances: Dictionary = _distances_from(from)
	for pos: Vector3i in _work_candidates(cell):
		if distances.has(pos):
			return true
	return false


## Ближайшая достижимая рабочая позиция для копания клетки cell из from:
## стоячие позиции-соседи по X/Y в том же z-ряду или позиции лазания в
## пределах досягаемости (см. get_work_positions), достижимые из from;
## выбирается с минимальной стоимостью пути. INVALID_CELL — from не в графе
## или достижимых рабочих позиций нет.
func find_work_position(from: Vector3i, cell: Vector3i) -> Vector3i:
	if not _nodes.has(from):
		return INVALID_CELL
	var candidates: Array[Vector3i] = _work_candidates(cell)
	if candidates.is_empty():
		return INVALID_CELL
	var distances: Dictionary = _distances_from(from)
	var best := INVALID_CELL
	var best_distance := -1
	for pos: Vector3i in candidates:
		if not distances.has(pos):
			continue
		var distance: int = distances[pos]
		if best == INVALID_CELL or distance < best_distance:
			best = pos
			best_distance = distance
	return best


## Ближайшая достижимая пара (целевая клетка задания, рабочая позиция) для
## набора клеток cells из from (один Dijkstra на все клетки). Возвращает
## Dictionary:
##   "cell": Vector3i (INVALID_CELL, если недостижимых нет),
##   "work": Vector3i (рабочая позиция — стоячая или лазания; INVALID_CELL
##           при промахе),
##   "distance": int (стоимость пути до work; -1 при промахе).
func find_work_for_cells(from: Vector3i, cells: Array[Vector3i]) -> Dictionary:
	var result: Dictionary = {"cell": INVALID_CELL, "work": INVALID_CELL, "distance": -1}
	if not _nodes.has(from) or cells.is_empty():
		return result
	var distances: Dictionary = _distances_from(from)
	var best_distance := -1
	for cell: Vector3i in cells:
		var candidates: Array[Vector3i] = _work_candidates(cell)
		for pos: Vector3i in candidates:
			if not distances.has(pos):
				continue
			var distance: int = distances[pos]
			if best_distance != -1 and distance >= best_distance:
				continue
			best_distance = distance
			result["cell"] = cell
			result["work"] = pos
			result["distance"] = distance
			if distance == 0:
				# Уже стоим на рабочей позиции — ближе не бывает.
				return result
	return result


# --- Локальное обновление после правки клетки ---

## Локальное обновление графа после изменения клетки cell (удаление породы /
## постановка материала, в т.ч. оболочки пещеры). Пересчитывает standing/climb
## membership в окрестности 3×3×3 и рёбра у узлов в окрестности 5×5×5 (см.
## шапку). Вызывать для каждой изменённой клетки; если граф ещё не построен —
## no-op.
func update_after_change(cell: Vector3i) -> void:
	if _adapter == null or not _built:
		return
	var size: Vector3i = _adapter.get_world_size()
	# 1) Membership узлов 3×3×3: стоячая позиция зависит от материалов cell,
	#    cell±(0,1,0); лазание (x,y,1) — от (x,y,1) и (x,y,2) → тоже в 3×3×3.
	for dz: int in [-1, 0, 1]:
		for dx: int in [-1, 0, 1]:
			for dy: int in [-1, 0, 1]:
				var node := Vector3i(cell.x + dx, cell.y + dy, cell.z + dz)
				var standing: bool = _is_standing_material(node, size)
				var climbing: bool = _is_climbable_material(node, size)
				if standing:
					_standing_nodes[node] = true
				elif _standing_nodes.has(node):
					_standing_nodes.erase(node)
				if climbing:
					_climb_nodes[node] = true
				elif _climb_nodes.has(node):
					_climb_nodes.erase(node)
				if standing or climbing:
					if not _nodes.has(node):
						_nodes[node] = _empty_neighbors()
				elif _nodes.has(node):
					_nodes.erase(node)
	# 2) Рёбра: узел m зависит от membership соседей m + (±1,0,0),
	#    m + (0,±1,0), m + (0,0,±1) — пересчёт для всех узлов 5×5×5
	#    покрывает изменённые узлы 3×3×3 и всех их соседей.
	for dz: int in [-2, -1, 0, 1, 2]:
		for dx: int in [-2, -1, 0, 1, 2]:
			for dy: int in [-2, -1, 0, 1, 2]:
				var node := Vector3i(cell.x + dx, cell.y + dy, cell.z + dz)
				if _nodes.has(node):
					_nodes[node] = _compute_neighbors(node)
	version += 1


## Локальное обновление для набора изменённых клеток (v0.11.0, P2-7b):
## пакетно — окрестности 3×3×3 (membership узлов) и 5×5×5 (рёбра) вокруг всех
## changed-клеток объединяются без дублей и пересчитываются один раз,
## version += 1. Для массовых правок (оболочка/основание/проёмы пещеры)
## дешевле, чем update_after_change() на каждую клетку.
func update_after_cells(cells: Array[Vector3i]) -> void:
	if _adapter == null or not _built or cells.is_empty():
		return
	var size: Vector3i = _adapter.get_world_size()
	var node_candidates: Dictionary = {}
	var edge_candidates: Dictionary = {}
	for cell: Vector3i in cells:
		for dz: int in [-2, -1, 0, 1, 2]:
			for dx: int in [-2, -1, 0, 1, 2]:
				for dy: int in [-2, -1, 0, 1, 2]:
					var node := Vector3i(cell.x + dx, cell.y + dy, cell.z + dz)
					edge_candidates[node] = true
					if dx >= -1 and dx <= 1 and dy >= -1 and dy <= 1 \
							and dz >= -1 and dz <= 1:
						node_candidates[node] = true
	# 1) Membership узлов (объединение 3×3×3).
	for key: Variant in node_candidates.keys():
		var node: Vector3i = key
		var standing: bool = _is_standing_material(node, size)
		var climbing: bool = _is_climbable_material(node, size)
		if standing:
			_standing_nodes[node] = true
		elif _standing_nodes.has(node):
			_standing_nodes.erase(node)
		if climbing:
			_climb_nodes[node] = true
		elif _climb_nodes.has(node):
			_climb_nodes.erase(node)
		if standing or climbing:
			if not _nodes.has(node):
				_nodes[node] = _empty_neighbors()
		elif _nodes.has(node):
			_nodes.erase(node)
	# 2) Рёбра узлов (объединение 5×5×5).
	for key: Variant in edge_candidates.keys():
		var node: Vector3i = key
		if _nodes.has(node):
			_nodes[node] = _compute_neighbors(node)
	version += 1


# --- Внутреннее ---

## Стоячая ли позиция по материалам адаптера (без кеша графа).
func _is_standing_material(cell: Vector3i, size: Vector3i) -> bool:
	if cell.x < 0 or cell.y < 1 or cell.z < 0:
		return false
	if cell.x >= size.x or cell.z >= size.z or cell.y + 1 >= size.y:
		return false
	if _adapter.get_material(cell) != MaterialDefs.AIR:
		return false
	if _adapter.get_material(cell + UP) != MaterialDefs.AIR:
		return false
	return _adapter.get_material(cell + DOWN) != MaterialDefs.AIR


## Позиция лазания по материалам адаптера (без кеша графа): клетка среднего
## ряда (x, y, z=1) — AIR (ноги), (x, y+1, z=1) — AIR (голова; иначе верхний
## ряд тоннеля давал бы climb-узел «головой в потолке»), за спиной (x, y, z=2)
## — твёрдая порода (не AIR). P2-3: headroom обязателен; membership узла
## (x,y,1) зависит от материалов (x,y,1), (x,y+1,1), (x,y,2) — при изменении
## клетки c пересчитываются узлы c, c-UP, c-(0,0,1), все в окрестности 3×3×3
## (update_after_change).
func _is_climbable_material(cell: Vector3i, size: Vector3i) -> bool:
	if cell.z != CLIMB_Z:
		return false
	if cell.x < 0 or cell.y < 0 or cell.x >= size.x or cell.y >= size.y \
			or cell.z >= size.z:
		return false
	if _adapter.get_material(cell) != MaterialDefs.AIR:
		return false
	var head: Vector3i = cell + UP
	if head.y >= size.y:
		return false
	if _adapter.get_material(head) != MaterialDefs.AIR:
		return false
	var back: Vector3i = cell + CLIMB_BACK_OFFSET
	if back.z >= size.z:
		return false
	var back_material: int = _adapter.get_material(back)
	return back_material != MaterialDefs.AIR and back_material != VoxelWorldAdapter.NO_MATERIAL


## Пустой типизированный список соседей (для новых узлов).
func _empty_neighbors() -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	return result


## Добавить соседа без дублей.
func _add_neighbor(result: Array[Vector3i], seen: Dictionary, neighbor: Vector3i) -> void:
	if seen.has(neighbor):
		return
	seen[neighbor] = true
	result.append(neighbor)


## Соседи узла по правилам рёбер (см. шапку): стоячие рёбра (X±1/Y±1/Z±1),
## рёбра лазания (X±1/Y±1 в плоскости z=1) и мостики стоячая ↔ лазание.
func _compute_neighbors(cell: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	var seen: Dictionary = {}
	var standing: bool = _standing_nodes.has(cell)
	var climbing: bool = _climb_nodes.has(cell)
	if standing:
		var headroom: bool = _has_step_up_headroom(cell)
		for dx: int in [-1, 1]:
			var same := Vector3i(cell.x + dx, cell.y, cell.z)
			if _standing_nodes.has(same):
				_add_neighbor(result, seen, same)
			var up := Vector3i(cell.x + dx, cell.y + 1, cell.z)
			if headroom and _standing_nodes.has(up):
				_add_neighbor(result, seen, up)
			var down := Vector3i(cell.x + dx, cell.y - 1, cell.z)
			if _standing_nodes.has(down):
				_add_neighbor(result, seen, down)
		for dz: int in [-1, 1]:
			var side := Vector3i(cell.x, cell.y, cell.z + dz)
			if _standing_nodes.has(side):
				_add_neighbor(result, seen, side)
		# Стоячая позиция среднего ряда → climb-only позиции лазания
		# (подойти к стене / забраться с пола). P2-4: стоячие соседи уже
		# обработаны правилами standing выше (со своим headroom) — их
		# пропускаем; для climb-only на ступеньку выше (dy=1) нужен запас
		# высоты над головой стоячего (x, y+2, z) — AIR.
		if cell.z == CLIMB_Z:
			for dx: int in [-1, 0, 1]:
				for dy: int in [0, 1]:
					var wall := Vector3i(cell.x + dx, cell.y + dy, CLIMB_Z)
					if wall == cell:
						continue
					if not _climb_nodes.has(wall):
						continue
					if _standing_nodes.has(wall):
						continue
					if dy == 1 and not headroom:
						continue
					_add_neighbor(result, seen, wall)
	if climbing:
		# Рёбра лазания вдоль задней стенки: вертикально Y±1 и вдоль стены X±1.
		for dy: int in [-1, 1]:
			var vertical := Vector3i(cell.x, cell.y + dy, CLIMB_Z)
			if _climb_nodes.has(vertical):
				_add_neighbor(result, seen, vertical)
		for dx: int in [-1, 1]:
			var lateral := Vector3i(cell.x + dx, cell.y, CLIMB_Z)
			if _climb_nodes.has(lateral):
				_add_neighbor(result, seen, lateral)
		# Связь со стоячими позициями: сесть/спрыгнуть на пол (под собой или
		# рядом на ступеньку ниже / той же высоты).
		for dx: int in [-1, 0, 1]:
			for dy: int in [-1, 0]:
				var stand := Vector3i(cell.x + dx, cell.y + dy, CLIMB_Z)
				if stand == cell:
					continue
				if _standing_nodes.has(stand):
					_add_neighbor(result, seen, stand)
	return result


## Запас высоты для подъёма на ступеньку из cell: клетка над головой исходной
## позиции (x, y+2, z) — AIR (вне мира get_material возвращает NO_MATERIAL —
## не AIR, подъёма нет).
func _has_step_up_headroom(cell: Vector3i) -> bool:
	if _adapter == null:
		return false
	return _adapter.get_material(Vector3i(cell.x, cell.y + 2, cell.z)) == MaterialDefs.AIR


## Кандидаты рабочей позиции для клетки cell:
##   - стоячие узлы — соседи по X/Y (Чебышёв ≤ 1 в том же z-ряду), исключая саму cell;
##   - узлы лазания (z=1) в пределах досягаемости висящего гнома: dx ∈ [-1,1],
##     dy ∈ [-1,2] (тело в клетках cy и cy+1: y-1 — под ногами, y..y+1 — вокруг
##     тела, y+2 — над головой), т.е. cy ∈ [cell.y-2 .. cell.y+1]; покрывает
##     клетки перед собой (z=0), вокруг (z=1) и за спиной/над стеной (z=2).
func _work_candidates(cell: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	var seen: Dictionary = {}
	for dy: int in [-1, 0, 1]:
		for dx: int in [-1, 0, 1]:
			if dx == 0 and dy == 0:
				continue
			var pos := Vector3i(cell.x + dx, cell.y + dy, cell.z)
			if _standing_nodes.has(pos):
				_add_neighbor(result, seen, pos)
	for row_above: int in [-1, 0, 1, 2]:
		var climb_y: int = cell.y - row_above
		for dx: int in [-1, 0, 1]:
			var climb := Vector3i(cell.x + dx, climb_y, CLIMB_Z)
			if climb == cell:
				continue
			if _climb_nodes.has(climb):
				_add_neighbor(result, seen, climb)
	return result


## Стоимость ребра между существующими соседями: 1 — ходьба (оба конца
## стоячие), 2 — лазание.
func _edge_cost(from: Vector3i, to: Vector3i) -> int:
	if _standing_nodes.has(from) and _standing_nodes.has(to):
		return WALK_EDGE_COST
	return CLIMB_EDGE_COST


## Минимальные стоимости путей (Dijkstra по взвешенным рёбрам) от узла from до
## всех достижимых узлов. Пустой словарь, если from не в графе.
func _distances_from(from: Vector3i) -> Dictionary:
	var distances: Dictionary = {}
	if not _nodes.has(from):
		return distances
	var heap_nodes: Array[Vector3i] = []
	var heap_priority: Array[int] = []
	distances[from] = 0
	_heap_push(heap_nodes, heap_priority, from, 0)
	var closed: Dictionary = {}
	while not heap_nodes.is_empty():
		var current: Vector3i = _heap_pop(heap_nodes, heap_priority)
		if closed.has(current):
			continue
		closed[current] = true
		var current_distance: int = distances[current]
		var neighbors: Array[Vector3i] = _nodes[current]
		for neighbor: Vector3i in neighbors:
			var tentative: int = current_distance + _edge_cost(current, neighbor)
			if distances.has(neighbor) and tentative >= int(distances[neighbor]):
				continue
			distances[neighbor] = tentative
			_heap_push(heap_nodes, heap_priority, neighbor, tentative)
	return distances


## Эвристика A*: |dz| + max(|dx|, |dy|). Допустима и консистентна для рёбер
## графа со стоимостью ≥ 1: X-шаг и Z-шаг меняют одну координату на ±1;
## ступенька (x±1, y±1) меняет X и Y на ±1 за стоимость 1 (диагональ по XY);
## шаг лазания (Y±1 или X±1, стоимость 2) меняет одну координату на ±1.
func _heuristic(a: Vector3i, b: Vector3i) -> int:
	var dx: int = absi(a.x - b.x)
	var dy: int = absi(a.y - b.y)
	var dz: int = absi(a.z - b.z)
	return dz + maxi(dx, dy)


## Восстановить путь по came_from: [from, ..., current].
func _reconstruct_path(came_from: Dictionary, current: Vector3i) -> Array[Vector3i]:
	var path: Array[Vector3i] = [current]
	while came_from.has(current):
		var previous: Vector3i = came_from[current]
		path.append(previous)
		current = previous
	path.reverse()
	return path


## Бинарная куча (min-heap по priority) на параллельных массивах: узлы и приоритеты.
func _heap_push(nodes: Array[Vector3i], priorities: Array[int], node: Vector3i, priority: int) -> void:
	nodes.append(node)
	priorities.append(priority)
	var index := nodes.size() - 1
	while index > 0:
		var parent := (index - 1) >> 1
		if priorities[parent] <= priorities[index]:
			break
		_heap_swap(nodes, priorities, parent, index)
		index = parent


## Извлечь узел с минимальным приоритетом.
func _heap_pop(nodes: Array[Vector3i], priorities: Array[int]) -> Vector3i:
	var top: Vector3i = nodes[0]
	var last_node: Vector3i = nodes[nodes.size() - 1]
	var last_priority: int = priorities[priorities.size() - 1]
	nodes.pop_back()
	priorities.pop_back()
	if nodes.is_empty():
		return top
	nodes[0] = last_node
	priorities[0] = last_priority
	var count := nodes.size()
	var index := 0
	while true:
		var left := index * 2 + 1
		var right := left + 1
		var smallest := index
		if left < count and priorities[left] < priorities[smallest]:
			smallest = left
		if right < count and priorities[right] < priorities[smallest]:
			smallest = right
		if smallest == index:
			break
		_heap_swap(nodes, priorities, index, smallest)
		index = smallest
	return top


func _heap_swap(nodes: Array[Vector3i], priorities: Array[int], a: int, b: int) -> void:
	var node_tmp: Vector3i = nodes[a]
	nodes[a] = nodes[b]
	nodes[b] = node_tmp
	var priority_tmp: int = priorities[a]
	priorities[a] = priorities[b]
	priorities[b] = priority_tmp
