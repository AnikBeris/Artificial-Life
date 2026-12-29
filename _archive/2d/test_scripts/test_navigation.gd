extends SceneTree

## Тестовый раннер подсистемы «Навигация» проекта «Artificial Life».
## Проверяет NavigationGraph (AStarGrid2D): построение графа по карте,
## проходимость клеток (WALL solid / FLOOR не solid), поиск пути,
## недостижимые клетки, переходы через лестницы, точечное обновление
## графа при разрушении/постройке тайла, интеграцию с WorldMap и
## инстанцирование main.tscn.
## Запуск (пример):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <путь_к_проекту> --script res://test_scripts/test_navigation.gd
##
## Скрипт наследуется от SceneTree (механизм --script движка Godot 4.8).
## Сторонние плагины не требуются.
##
## Каждая проверка печатает строку "PASS: <описание>" или "FAIL: <описание> — <детали>".
## В конце печатается итог "TOTAL: N checks, M failed".
## Процесс завершается кодом 0 (все проверки пройдены) или 1 (есть провалы).

var checks_total: int = 0
var checks_failed: int = 0

# Пути к ресурсам проекта.
const PATH_MAIN_TSCN: String = "res://scenes/ui/main.tscn"
const PATH_WORLD_TSCN: String = "res://scenes/world/world.tscn"


func _init() -> void:
	# Точка входа раннера. Вызывается движком при инстанцировании скрипта через --script.
	print("=== Тест подсистемы «Навигация» проекта «Artificial Life» ===")
	print("Раннер: res://test_scripts/test_navigation.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")

	_check_graph_build()
	_check_route_between_floor_cells()
	_check_unreachable_goal()
	_check_stair_transitions()
	_check_tile_destruction_and_construction()
	_check_edge_cases()
	_check_world_map_integration()
	_check_main_scene_instantiates()

	print("")
	print("TOTAL: %d checks, %d failed" % [checks_total, checks_failed])

	# Завершить процесс кодом 0 при успехе и кодом 1 при любом провале.
	quit(1 if checks_failed > 0 else 0)


func _pass(description: String) -> void:
	checks_total += 1
	print("PASS: %s" % [description])


func _fail(description: String, details: String) -> void:
	checks_total += 1
	checks_failed += 1
	print("FAIL: %s — %s" % [description, details])


## Заполнить прямоугольную область карты одним типом тайла.
func _fill_rect(map: MapData, top_left: Vector2i, size: Vector2i, type: TileDefs.TileType) -> void:
	for y: int in range(size.y):
		for x: int in range(size.x):
			map.set_cell(Vector2i(top_left.x + x, top_left.y + y), type)


## Создать карту w x h, заполненную WALL, с одной комнатой FLOOR.
func _make_map_with_room(w: int, h: int, room: Rect2i) -> MapData:
	var map: MapData = MapData.new(w, h, TileDefs.TileType.WALL)
	_fill_rect(map, room.position, room.size, TileDefs.TileType.FLOOR)
	return map


# ------------------------------------------------------------------
# 1. Построение графа из сгенерированной карты: is_built, проходимость
# ------------------------------------------------------------------
func _check_graph_build() -> void:
	var gen: WorldGenerator = WorldGenerator.new()
	var size: Vector2i = Vector2i(64, 48)
	var seed: int = 42
	var map: MapData = gen.generate(seed, size)

	var graph: NavigationGraph = NavigationGraph.new()
	graph.rebuild(map)

	var built: bool = graph.is_built()
	if not built:
		_fail("Навигация: граф построен из сгенерированной карты 64x48 (seed=42), is_built() == true", "is_built() вернул false")
		return

	# Representative-клетки: первая WALL, у которой есть ортогональный сосед FLOOR
	# (границы комнат/коридоров), и первая FLOOR на сгенерированной карте.
	var wall_cell: Vector2i = Vector2i(-1, -1)
	var floor_cell: Vector2i = Vector2i(-1, -1)
	var wall_floor_neighbor: Vector2i = Vector2i(-1, -1)
	var dirs: Array = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for y: int in range(map.height):
		for x: int in range(map.width):
			var cell: Vector2i = Vector2i(x, y)
			var t: TileDefs.TileType = map.get_type(cell)
			if wall_cell == Vector2i(-1, -1) and t == TileDefs.TileType.WALL:
				for dir in dirs:
					var nb: Vector2i = cell + dir
					if map.is_inside(nb) and map.get_type(nb) == TileDefs.TileType.FLOOR:
						wall_cell = cell
						wall_floor_neighbor = nb
						break
			if floor_cell == Vector2i(-1, -1) and t == TileDefs.TileType.FLOOR:
				floor_cell = cell
			if wall_cell != Vector2i(-1, -1) and floor_cell != Vector2i(-1, -1):
				break
		if wall_cell != Vector2i(-1, -1) and floor_cell != Vector2i(-1, -1):
			break

	var wall_ok: bool = wall_cell != Vector2i(-1, -1) and floor_cell != Vector2i(-1, -1) and wall_floor_neighbor != Vector2i(-1, -1)

	# Пара соседних FLOOR-клеток — для проверки, что FLOOR не solid.
	var floor_neighbor_pair_ok: bool = false
	var floor_a: Vector2i = Vector2i(-1, -1)
	var floor_b: Vector2i = Vector2i(-1, -1)
	if floor_cell != Vector2i(-1, -1):
		for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nb: Vector2i = floor_cell + dir
			if map.is_inside(nb) and map.get_type(nb) == TileDefs.TileType.FLOOR:
				floor_a = floor_cell
				floor_b = nb
				floor_neighbor_pair_ok = true
				break

	# WALL — solid: путь из соседней FLOOR-клетки в WALL и обратно не существует
	# (целевая/исходная клетка непроходима).
	var path_to_wall: Array[Vector2i] = []
	var path_from_wall: Array[Vector2i] = []
	var wall_solid: bool = false
	if wall_ok and wall_floor_neighbor != Vector2i(-1, -1):
		path_to_wall = graph.find_path(wall_floor_neighbor, wall_cell)
		path_from_wall = graph.find_path(wall_cell, wall_floor_neighbor)
		wall_solid = path_to_wall.size() == 0 and path_from_wall.size() == 0
	if wall_solid:
		_pass("Навигация: клетка WALL (%s) помечена solid (путь к ней и из неё не существует)" % [str(wall_cell)])
	else:
		_fail("Навигация: клетка WALL помечена solid", "wall=%s, floor_neighbour=%s, path_to_wall_size=%d, path_from_wall_size=%d" % [str(wall_cell), str(wall_floor_neighbor), path_to_wall.size(), path_from_wall.size()])

	# FLOOR — не solid: путь между соседними FLOOR-клетками существует и равен [a, b].
	var path_ab: Array[Vector2i] = []
	var floor_passable: bool = false
	if floor_neighbor_pair_ok:
		path_ab = graph.find_path(floor_a, floor_b)
		floor_passable = path_ab.size() == 2 and path_ab[0] == floor_a and path_ab[1] == floor_b
	if floor_passable:
		_pass("Навигация: клетка FLOOR (%s) не помечена solid (путь к соседней FLOOR %s существует)" % [str(floor_a), str(floor_b)])
	else:
		_fail("Навигация: клетка FLOOR не помечена solid", "floor_a=%s, floor_b=%s, path_size=%d" % [str(floor_a), str(floor_b), path_ab.size()])


# ------------------------------------------------------------------
# 2. Маршрут между двумя FLOOR-клетками: свойства пути
# ------------------------------------------------------------------
func _check_route_between_floor_cells() -> void:
	var gen: WorldGenerator = WorldGenerator.new()
	var map: MapData = gen.generate(42, Vector2i(64, 48))
	var graph: NavigationGraph = NavigationGraph.new()
	graph.rebuild(map)

	# Собрать все FLOOR-клетки карты.
	var floor_cells: Array[Vector2i] = []
	for y: int in range(map.height):
		for x: int in range(map.width):
			var cell: Vector2i = Vector2i(x, y)
			if map.get_type(cell) == TileDefs.TileType.FLOOR:
				floor_cells.append(cell)

	var from_cell: Vector2i = Vector2i(-1, -1)
	var to_cell: Vector2i = Vector2i(-1, -1)
	var path: Array[Vector2i] = []
	if floor_cells.size() >= 2:
		from_cell = floor_cells[0]
		for candidate in floor_cells:
			if candidate == from_cell:
				continue
			var trial: Array[Vector2i] = graph.find_path(from_cell, candidate)
			if trial.size() > 0:
				to_cell = candidate
				path = trial
				break

	var route_ok: bool = from_cell != Vector2i(-1, -1) and to_cell != Vector2i(-1, -1) and path.size() > 0
	if route_ok:
		# Первая и последняя клетки маршрута.
		var ends_ok: bool = path[0] == from_cell and path[path.size() - 1] == to_cell
		# Все клетки маршрута внутри карты и проходимы по данным MapData.
		var cells_ok: bool = true
		for cell in path:
			if not map.is_inside(cell) or not TileDefs.is_passable(map.get_type(cell)):
				cells_ok = false
				break
		# Смежность шагов: ортогональ (манхаттен = 1) или диагональ (sqrt2) —
		# диагональ допустима при DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES.
		var steps_ok: bool = true
		for i: int in range(1, path.size()):
			var prev: Vector2i = path[i - 1]
			var cur: Vector2i = path[i]
			var dx: int = abs(cur.x - prev.x)
			var dy: int = abs(cur.y - prev.y)
			if dx > 1 or dy > 1 or (dx == 0 and dy == 0):
				steps_ok = false
				break
		if ends_ok and cells_ok and steps_ok:
			_pass("Навигация: маршрут между FLOOR-клетками (%s → %s) валиден: длина=%d, концы совпали, все клетки проходимы и внутри карта, шаги смежны" % [str(from_cell), str(to_cell), path.size()])
		else:
			_fail("Навигация: маршрут между FLOOR-клетками валиден", "from=%s, to=%s, ends_ok=%s, cells_ok=%s, steps_ok=%s" % [str(from_cell), str(to_cell), str(ends_ok), str(cells_ok), str(steps_ok)])
	else:
		_fail("Навигация: маршрут между FLOOR-клетками существует", "не найдена достижимая пара FLOOR-клеток (from=%s, to=%s, path_size=%d)" % [str(from_cell), str(to_cell), path.size()])


# ------------------------------------------------------------------
# 3. Недостижимая цель: комната, отгороженная стеной без прохода
# ------------------------------------------------------------------
func _check_unreachable_goal() -> void:
	# Две комнаты (x=1..2 и x=4..5), разделённые сплощ. стеной в столбце x=3.
	var map: MapData = _make_map_with_room(7, 7, Rect2i(1, 1, 2, 5))
	_fill_rect(map, Vector2i(4, 1), Vector2i(2, 5), TileDefs.TileType.FLOOR)

	var graph: NavigationGraph = NavigationGraph.new()
	graph.rebuild(map)

	var from_cell: Vector2i = Vector2i(1, 1)
	var to_cell: Vector2i = Vector2i(4, 1)
	var wall_cell: Vector2i = Vector2i(3, 1)

	var path: Array[Vector2i] = graph.find_path(from_cell, to_cell)
	var reachable: bool = graph.is_reachable(from_cell, to_cell)
	var to_wall: Array[Vector2i] = graph.find_path(from_cell, wall_cell)
	var from_wall: Array[Vector2i] = graph.find_path(wall_cell, from_cell)

	if path.size() == 0 and reachable == false and to_wall.size() == 0 and from_wall.size() == 0:
		_pass("Навигация: цель за сплошной стеной недостижима — find_path пуст, is_reachable == false, WALL-клетка не является ни источником, ни целью пути")
	else:
		_fail("Навигация: цель за сплошной стеной недостижима", "path_size=%d, is_reachable=%s, path_to_wall_size=%d, path_from_wall_size=%d" % [path.size(), str(reachable), to_wall.size(), from_wall.size()])


# ------------------------------------------------------------------
# 4. Лестницы: get_transition для STAIR_DOWN и для FLOOR
# ------------------------------------------------------------------
func _check_stair_transitions() -> void:
	var gen: WorldGenerator = WorldGenerator.new()
	var map: MapData = gen.generate(42, Vector2i(64, 48))
	var graph: NavigationGraph = NavigationGraph.new()
	graph.rebuild(map)

	var stair_cell: Vector2i = Vector2i(-1, -1)
	var floor_cell: Vector2i = Vector2i(-1, -1)
	for y: int in range(map.height):
		for x: int in range(map.width):
			var cell: Vector2i = Vector2i(x, y)
			var t: TileDefs.TileType = map.get_type(cell)
			if stair_cell == Vector2i(-1, -1) and t == TileDefs.TileType.STAIR_DOWN:
				stair_cell = cell
			if floor_cell == Vector2i(-1, -1) and t == TileDefs.TileType.FLOOR:
				floor_cell = cell
			if stair_cell != Vector2i(-1, -1) and floor_cell != Vector2i(-1, -1):
				break
		if stair_cell != Vector2i(-1, -1) and floor_cell != Vector2i(-1, -1):
			break

	var stair_ok: bool = false
	var stair_transition: Dictionary = {}
	if stair_cell != Vector2i(-1, -1):
		stair_transition = graph.get_transition(stair_cell)
		stair_ok = stair_transition.has("level") \
			and int(stair_transition["level"]) == 0 \
			and stair_transition.has("cell") \
			and stair_transition["cell"] == stair_cell \
			and stair_transition.has("next") \
			and stair_transition["next"] == {}
	if stair_ok:
		_pass("Навигация: STAIR_DOWN-клетка (%s) — get_transition() вернул непустой словарь с level=0, cell=%s, next={}" % [str(stair_cell), str(stair_cell)])
	else:
		_fail("Навигация: STAIR_DOWN-клетка — get_transition() непустой, level=0", "stair_cell=%s, transition=%s" % [str(stair_cell), str(stair_transition)])

	var floor_ok: bool = false
	var floor_transition: Dictionary = {}
	if floor_cell != Vector2i(-1, -1):
		floor_transition = graph.get_transition(floor_cell)
		floor_ok = floor_transition == {}
	if floor_ok:
		_pass("Навигация: FLOOR-клетка (%s) — get_transition() вернул пустой словарь" % [str(floor_cell)])
	else:
		_fail("Навигация: FLOOR-клетка — get_transition() пустой", "floor_cell=%s, transition=%s" % [str(floor_cell), str(floor_transition)])


# ------------------------------------------------------------------
# 5. Разрушение и постройка тайла: set_cell + update_cell графа
# ------------------------------------------------------------------
func _check_tile_destruction_and_construction() -> void:
	# Карта 7x3: одна строка FLOOR (x=1..5, y=1), проходная клетка (3,1),
	# сверху и снизу стены — обойти проход невозможно.
	var map: MapData = MapData.new(7, 3, TileDefs.TileType.WALL)
	_fill_rect(map, Vector2i(1, 1), Vector2i(5, 1), TileDefs.TileType.FLOOR)

	var passage: Vector2i = Vector2i(3, 1)
	var from_cell: Vector2i = Vector2i(1, 1)
	var to_cell: Vector2i = Vector2i(5, 1)

	var graph: NavigationGraph = NavigationGraph.new()
	graph.rebuild(map)

	# Изначально проход открыт — путь существует.
	var path_open: Array[Vector2i] = graph.find_path(from_cell, to_cell)
	var open_ok: bool = path_open.size() > 0 and path_open[0] == from_cell and path_open[path_open.size() - 1] == to_cell

	# Разрушение/забивка прохода: WALL в данных + update_cell графа -> путь исчезает.
	map.set_cell(passage, TileDefs.TileType.WALL)
	graph.update_cell(passage, int(TileDefs.TileType.WALL))
	var path_blocked: Array[Vector2i] = graph.find_path(from_cell, to_cell)
	var blocked_ok: bool = path_blocked.size() == 0 and graph.is_reachable(from_cell, to_cell) == false

	# Постройка: FLOOR в данных + update_cell графа -> путь восстановлен.
	map.set_cell(passage, TileDefs.TileType.FLOOR)
	graph.update_cell(passage, int(TileDefs.TileType.FLOOR))
	var path_restored: Array[Vector2i] = graph.find_path(from_cell, to_cell)
	var restored_ok: bool = path_restored.size() > 0 and path_restored[0] == from_cell and path_restored[path_restored.size() - 1] == to_cell

	if open_ok and blocked_ok and restored_ok:
		_pass("Навигация: обновление клетки графа корректно моделирует разрушение/постройку — проход открыт → путь есть, WALL → путь исчез, FLOOR → путь восстановлен")
	else:
		_fail("Навигация: обновление клетки графа корректно отражает разрушение/постройку прохода", "open=%s (size=%d), blocked=%s (size=%d), restored=%s (size=%d)" % [str(open_ok), path_open.size(), str(blocked_ok), path_blocked.size(), str(restored_ok), path_restored.size()])


# ------------------------------------------------------------------
# 6. Граничные случаи: start == end и клетки вне карты
# ------------------------------------------------------------------
func _check_edge_cases() -> void:
	var gen: WorldGenerator = WorldGenerator.new()
	var map: MapData = gen.generate(42, Vector2i(64, 48))
	var graph: NavigationGraph = NavigationGraph.new()
	graph.rebuild(map)

	# Найти любую FLOOR-клетку.
	var floor_cell: Vector2i = Vector2i(-1, -1)
	for y: int in range(map.height):
		for x: int in range(map.width):
			if map.get_type(Vector2i(x, y)) == TileDefs.TileType.FLOOR:
				floor_cell = Vector2i(x, y)
				break
		if floor_cell != Vector2i(-1, -1):
			break

	# start == end -> [start].
	var same: Array[Vector2i] = graph.find_path(floor_cell, floor_cell)
	var same_ok: bool = same.size() == 1 and same[0] == floor_cell

	# Клетка вне карты -> пустой массив.
	var out_a: Array[Vector2i] = graph.find_path(floor_cell, Vector2i(-1, 5))
	var out_b: Array[Vector2i] = graph.find_path(Vector2i(1000, 1000), floor_cell)
	var out_c: Array[Vector2i] = graph.find_path(Vector2i(-1, -1), Vector2i(-1, -1))
	var out_ok: bool = out_a.size() == 0 and out_b.size() == 0 and out_c.size() == 0

	# Граф не построен: find_path / is_reachable не падают, возвращают пустой результат.
	var empty_graph: NavigationGraph = NavigationGraph.new()
	var empty_path: Array[Vector2i] = empty_graph.find_path(Vector2i(0, 0), Vector2i(1, 1))
	var empty_reachable: bool = empty_graph.is_reachable(Vector2i(0, 0), Vector2i(1, 1))
	var empty_ok: bool = empty_path.size() == 0 and empty_reachable == false

	if same_ok and out_ok and empty_ok:
		_pass("Навигация: граничные случаи — start==end -> [start], клетки вне карты -> [], непостроенный граф -> [] без падений")
	else:
		_fail("Навигация: граничные случаи", "same_ok=%s (size=%d), out_a=%s, out_b=%s, out_c=%s, empty_graph path=%s reachable=%s" % [str(same_ok), same.size(), str(out_a.size() == 0), str(out_b.size() == 0), str(out_c.size() == 0), str(empty_path.size() == 0), str(empty_reachable == false)])


# ------------------------------------------------------------------
# 7. Интеграция с WorldMap: build_from_map_data + on_cell_broken
# ------------------------------------------------------------------
func _check_world_map_integration() -> void:
	var scene_resource: Resource = ResourceLoader.load(PATH_WORLD_TSCN, "PackedScene")
	if scene_resource == null:
		_fail("Интеграция WorldMap: сцена world.tscn загружается и инстанцируется", "ResourceLoader.load(%s) вернул null" % [PATH_WORLD_TSCN])
		return
	var scene: PackedScene = scene_resource as PackedScene
	if scene == null:
		_fail("Интеграция WorldMap: сцена world.tscn загружается и инстанцируется", "загруженный ресурс не является PackedScene")
		return
	# Доступ к членам скрипта WorldMap (graph, build_from_map_data, cell_broken) —
	# динамически, без статического типа (как в test_world.gd).
	var world_map = scene.instantiate()
	if world_map == null:
		_fail("Интеграция WorldMap: сцена world.tscn загружается и инстанцируется", "scene.instantiate() вернул null (см. ошибки компиляции скрипта сцены)")
		return
	# Не добавляем в дерево SceneTree (у SceneTree нет add_child); build_from_map_data
	# сам создаёт TileMapLayer, как в тесте test_world.gd.

	# Граф создаётся в build_from_map_data.
	var test_map: MapData = WorldGenerator.new().generate(777, Vector2i(20, 15))
	world_map.build_from_map_data(test_map)

	var graph_ok: bool = world_map.graph != null and world_map.graph.is_built()
	if not graph_ok:
		_fail("Интеграция WorldMap: build_from_map_data создаёт graph, graph.is_built() == true", "graph==null=%s, is_built=%s" % [str(world_map.graph == null), str(world_map.graph != null and world_map.graph.is_built())])
		world_map.free()
		return

	# Карта 7x3 с узким проходом DIRT: сверху и снизу стены, обойти нельзя.
	var block_map: MapData = MapData.new(7, 3, TileDefs.TileType.WALL)
	_fill_rect(block_map, Vector2i(1, 1), Vector2i(5, 1), TileDefs.TileType.FLOOR)
	var dirt_passage: Vector2i = Vector2i(3, 1)
	block_map.set_cell(dirt_passage, TileDefs.TileType.DIRT)
	world_map.build_from_map_data(block_map)

	var before_reachable: bool = world_map.graph.is_reachable(Vector2i(1, 1), Vector2i(5, 1))

	# Разрушаем DIRT (hardness=2 → два удара), затем оповещаем мир.
	var signal_state: Dictionary = {"received": false, "cell": Vector2i(-1, -1)}
	world_map.cell_broken.connect(func(_cell: Vector2i):
		signal_state["received"] = true
		signal_state["cell"] = _cell
	)
	var broke_1: bool = block_map.break_cell(dirt_passage)
	var broke_2: bool = block_map.break_cell(dirt_passage)
	world_map.on_cell_broken(dirt_passage)  # не должно падать

	var after_reachable: bool = world_map.graph.is_reachable(Vector2i(1, 1), Vector2i(5, 1))
	var data_updated: bool = broke_1 == false and broke_2 == true and block_map.get_type(dirt_passage) == TileDefs.TileType.EMPTY
	var signal_ok: bool = signal_state["received"] == true and signal_state["cell"] == dirt_passage
	var still_built: bool = world_map.graph != null and world_map.graph.is_built()

	if graph_ok and still_built and before_reachable == false and data_updated and after_reachable == true and signal_ok:
		_pass("Интеграция WorldMap: graf создан и построен; on_cell_broken() после разрушения DIRT не падает, сигнал cell_broken пришёл, граф обновлён (проход стал достижим)")
	else:
		_fail("Интеграция WorldMap: graf создан и построен; on_cell_broken() обновляет граф при разрушении тайла", "graph_ok=%s, still_built=%s, before_reachable=%s, broke_1=%s, broke_2=%s, type_after=%s, after_reachable=%s, signal_ok=%s" % [str(graph_ok), str(still_built), str(before_reachable), str(broke_1), str(broke_2), str(block_map.get_type(dirt_passage)), str(after_reachable), str(signal_ok)])

	world_map.free()


# ------------------------------------------------------------------
# 8. Регресс: main.tscn инстанцируется
# ------------------------------------------------------------------
func _check_main_scene_instantiates() -> void:
	var scene_resource: Resource = ResourceLoader.load(PATH_MAIN_TSCN, "PackedScene")
	if scene_resource == null:
		_fail("Каркас: main.tscn инстанцируется", "ResourceLoader.load(res://scenes/ui/main.tscn) вернул null (ошибка загрузки ресурса)")
		return

	var scene: PackedScene = scene_resource as PackedScene
	if scene == null:
		_fail("Каркас: main.tscn инстанцируется", "загруженный ресурс не является PackedScene")
		return

	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Каркас: main.tscn инстанцируется", "scene.instantiate() вернул null (см. ошибки компиляции скрипта сцены)")
		return

	instance.free()
	_pass("Каркас: main.tscn инстанцируется без ошибок")
