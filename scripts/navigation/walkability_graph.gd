class_name WalkabilityGraph
extends RefCounted
## Собственный граф проходимости по воксельной сетке мира (v0.9.0; ТЗ-world-v2 §6:
## не глобальный NavMesh — свой граф проходимых позиций + A*).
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
## Рёбра (стоимость 1):
##   - шаг по X:      (x±1, y,   z), если стоячая (симметрично);
##   - подъём на 1:   (x±1, y+1, z), если стоячая (ступенька 0.5 м) И над
##                    головой исходной позиции есть запас высоты: (x, y+2, z) —
##                    AIR (иначе в 2-воксельном коридоре с потолком сразу над
##                    головой подъём невозможен);
##   - спуск на 1:    (x±1, y-1, z), если стоячая (гравитация; симметрично
##                    обратному подъёму, если тот разрешён запасом высоты);
##   - шаг по Z:      (x,   y,   z±1), если стоячая (переход между рядами глубины).
## Вертикальный подъём по Y без опоры не нужен (прыжков нет).
##
## Алгоритмы:
##   - find_path(from, to) — A* по графу (своя бинарная куча, эвристика —
##     |dz| + max(|dx|, |dy|): допустимая и консистентная для шагов X±1,
##     ступенек X±1/Y±1 (диагональ по XY за одну ступеньку) и шагов Z±1);
##     возвращает путь [from, ..., to] включительно или []
##     (недостижимо / узла нет в графе);
##   - find_work_position(from, cell) — ближайшая достижимая рабочая позиция для
##     копания клетки cell: стоячие позиции — соседи cell по X/Y (Чебышёв ≤ 1 в
##     том же z-ряду, исключая саму cell), достижимые из from; INVALID_CELL если
##     таких нет. Расстояние — по BFS от from (все рёбра единичного веса);
##   - find_work_for_cells(from, cells) — то же для набора клеток задания (одна
##     BFS на все клетки): ближайшая пара (целевая клетка, рабочая позиция).
##
## Построение и обновление:
##   - build(adapter) — полный перебор сетки (128×96×3 = 36 864 клетки; 1 чтение
##     материала для большинства клеток — сплошные отсеиваются сразу) ≈ 45 тыс.
##     вызовов get_material; используется при первом построении и как backup;
##   - update_after_change(cell) — ЛОКАЛЬНОЕ обновление после удаления/правки
##     клетки: пересчёт стоячих позиций в окрестности 3×3×3 вокруг cell (27
##     кандидатов: membership узла зависит от материалов cell, cell±(0,1,0)) и
##     пересчёт рёбер у всех стоячих узлов в окрестности 5×5×5 (125 кандидатов —
##     узлы 3×3×3 и их непосредственные соседи по X/Y/Z). Сложность O(1) —
##     ~125 проверок. ВАЖНО: вызывать для КАЖДОЙ изменённой клетки (или
##     update_after_cells / build после массовых правок вроде dig_box).
##
## version увеличивается при каждом build/update_after_change — по нему
## DigJobSystem сбрасывает пропуски недостижимых заданий, а WorldDwarf замечает
## изменения геометрии.

## Нет узла/позиции (find_work_position).
const INVALID_CELL := Vector3i(-1, -1, -1)
## Шаг стоячей позиции вверх/вниз (клетка головы/опоры).
const UP := Vector3i(0, 1, 0)
const DOWN := Vector3i(0, -1, 0)

## Адаптер мира (единственный источник материалов — VoxelWorldAdapter).
var _adapter: VoxelWorldAdapter
## Узлы графа: Vector3i (стоячая клетка) → Array[Vector3i] (соседи).
var _nodes: Dictionary = {}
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
	_built = false
	if _adapter == null:
		return
	var size: Vector3i = _adapter.get_world_size()
	# 1) Стоячие позиции: (x,y,z) и (x,y+1,z) — AIR, (x,y-1,z) — не AIR.
	for z in range(size.z):
		for x in range(size.x):
			for y in range(1, size.y - 1):
				var cell := Vector3i(x, y, z)
				if _is_standing_material(cell, size):
					_nodes[cell] = _empty_neighbors()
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


## Есть ли стоячая позиция в построенном графе.
func has_node(cell: Vector3i) -> bool:
	return _nodes.has(cell)


## Число узлов графа.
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


# --- Поиск пути и рабочих позиций ---

## A* по графу: путь [from, ..., to] включительно. [] — from/to не в графе
## или путь недостижим. Эвристика — |dz| + max(|dx|, |dy|) (допустимая и
## консистентная: ступенька меняет X и Y за одну единицу стоимости, Z — за
## отдельную), открытый список — бинарная куча по f = g + h. При консистентной
## эвристике закрытые узлы не переоткрываются: первый разбор узла даёт
## оптимальное g (дубли в куче отбрасываются по closed).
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
			var tentative: int = current_g + 1
			if g_score.has(neighbor) and tentative >= int(g_score[neighbor]):
				continue
			came_from[neighbor] = current
			g_score[neighbor] = tentative
			_heap_push(heap_nodes, heap_priority, neighbor, tentative + _heuristic(neighbor, to))
	return empty


## Кандидаты рабочей позиции для копания клетки cell (v0.10.0 — публичный API
## для классификации превью и проверок доступности): стоячие узлы — соседи cell
## по X/Y (dx, dy ∈ {-1,0,1}, dz = 0, исключая саму cell). Пустой массив, если
## стоячих кандидатов нет.
func get_work_positions(cell: Vector3i) -> Array[Vector3i]:
	return _work_candidates(cell)


## Множество узлов графа, достижимых из from (BFS по рёбрам единичного веса):
## Dictionary Vector3i → int (кратчайшее расстояние в рёбрах). Пустой словарь,
## если from не в графе. Используется DigZoneTool (цвета превью) и
## DigJobSystem (SUSPENDED/PENDING при изменении графа).
func get_reachable_nodes(from: Vector3i) -> Dictionary:
	return _distances_from(from)


## Есть ли у клетки cell достижимая из from рабочая позиция (сосед-стоячая
## позиция по X/Y в том же z-ряду). false — from не в графе или подхода нет.
func is_cell_accessible(from: Vector3i, cell: Vector3i) -> bool:
	if not _nodes.has(from):
		return false
	var distances: Dictionary = _distances_from(from)
	for pos: Vector3i in _work_candidates(cell):
		if distances.has(pos):
			return true
	return false


## Ближайшая достижимая рабочая позиция для копания клетки cell из from:
## стоячие позиции — соседи cell по X/Y (dx, dy ∈ {-1,0,1}, dz = 0, исключая
## саму cell), достижимые из from; выбирается с минимальным путём. INVALID_CELL
## — from не в графе или достижимых рабочих позиций нет.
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
## набора клеток cells из from (одна BFS на все клетки). Возвращает Dictionary:
##   "cell": Vector3i (INVALID_CELL, если недостижимых нет),
##   "work": Vector3i (рабочая стоячая позиция, INVALID_CELL при промахе),
##   "distance": int (длина пути до work; -1 при промахе).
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
## постановка материала). Пересчитывает стоячие позиции в окрестности 3×3×3 и
## рёбра у стоячих узлов в окрестности 5×5×5 (см. шапку). Вызывать для каждой
## изменённой клетки; если граф ещё не построен — no-op.
func update_after_change(cell: Vector3i) -> void:
	if _adapter == null or not _built:
		return
	var size: Vector3i = _adapter.get_world_size()
	# 1) Стоячие позиции 3×3×3: membership узла зависит от материалов cell,
	#    cell±(0,1,0) — эти узлы лежат в 3×3×3 вокруг изменённой клетки.
	for dz: int in [-1, 0, 1]:
		for dx: int in [-1, 0, 1]:
			for dy: int in [-1, 0, 1]:
				var node := Vector3i(cell.x + dx, cell.y + dy, cell.z + dz)
				if _is_standing_material(node, size):
					if not _nodes.has(node):
						_nodes[node] = _empty_neighbors()
				elif _nodes.has(node):
					_nodes.erase(node)
	# 2) Рёбра: узел m зависит от standing-статуса соседей m + (±1,0,0),
	#    m + (0,±1,0), m + (0,0,±1) — пересчёт для всех стоячих узлов 5×5×5
	#    покрывает изменённые узлы 3×3×3 и всех их соседей.
	for dz: int in [-2, -1, 0, 1, 2]:
		for dx: int in [-2, -1, 0, 1, 2]:
			for dy: int in [-2, -1, 0, 1, 2]:
				var node := Vector3i(cell.x + dx, cell.y + dy, cell.z + dz)
				if _nodes.has(node):
					_nodes[node] = _compute_neighbors(node)
	version += 1


## Локальное обновление для набора изменённых клеток (по очереди).
func update_after_cells(cells: Array[Vector3i]) -> void:
	for cell: Vector3i in cells:
		update_after_change(cell)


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


## Пустой типизированный список соседей (для новых узлов).
func _empty_neighbors() -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	return result


## Соседи узла по правилам рёбер (см. шапку): шаг X (y-1/y/y+1, подъём —
## только при запасе высоты (x, y+2, z) — AIR), шаг Z (тот же y).
func _compute_neighbors(cell: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	var headroom: bool = _has_step_up_headroom(cell)
	for dx: int in [-1, 1]:
		var same := Vector3i(cell.x + dx, cell.y, cell.z)
		if _nodes.has(same):
			result.append(same)
		var up := Vector3i(cell.x + dx, cell.y + 1, cell.z)
		if headroom and _nodes.has(up):
			result.append(up)
		var down := Vector3i(cell.x + dx, cell.y - 1, cell.z)
		if _nodes.has(down):
			result.append(down)
	for dz: int in [-1, 1]:
		var side := Vector3i(cell.x, cell.y, cell.z + dz)
		if _nodes.has(side):
			result.append(side)
	return result


## Запас высоты для подъёма на ступеньку из cell: клетка над головой исходной
## позиции (x, y+2, z) — AIR (вне мира get_material возвращает NO_MATERIAL —
## не AIR, подъёма нет).
func _has_step_up_headroom(cell: Vector3i) -> bool:
	if _adapter == null:
		return false
	return _adapter.get_material(Vector3i(cell.x, cell.y + 2, cell.z)) == MaterialDefs.AIR


## Кандидаты рабочей позиции для клетки cell: стоячие узлы — соседи по X/Y
## (Чебышёв ≤ 1 в том же z-ряду), исключая саму cell.
func _work_candidates(cell: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	for dy: int in [-1, 0, 1]:
		for dx: int in [-1, 0, 1]:
			if dx == 0 and dy == 0:
				continue
			var pos := Vector3i(cell.x + dx, cell.y + dy, cell.z)
			if _nodes.has(pos):
				result.append(pos)
	return result


## Расстояния (в рёбрах) от узла from до всех достижимых узлов — BFS
## (все рёбра единичного веса). Пустой словарь, если from не в графе.
func _distances_from(from: Vector3i) -> Dictionary:
	var distances: Dictionary = {}
	if not _nodes.has(from):
		return distances
	var queue: Array[Vector3i] = [from]
	distances[from] = 0
	var head := 0
	while head < queue.size():
		var current: Vector3i = queue[head]
		head += 1
		var next_distance: int = int(distances[current]) + 1
		var neighbors: Array[Vector3i] = _nodes[current]
		for neighbor: Vector3i in neighbors:
			if distances.has(neighbor):
				continue
			distances[neighbor] = next_distance
			queue.append(neighbor)
	return distances


## Эвристика A*: |dz| + max(|dx|, |dy|). Допустима и консистентна для рёбер
## графа: X-шаг и Z-шаг меняют одну координату на ±1; ступенька (x±1, y±1)
## меняет X и Y на ±1 за стоимость 1 (диагональ по XY) — поэтому по XY берётся
## Чебышёв, а не манхэттен (манхэттен завышал бы оценку ступенек).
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


## Бинарная куча (min-heap по priority) на параллельных массивах: узлы и f-оценки.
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
