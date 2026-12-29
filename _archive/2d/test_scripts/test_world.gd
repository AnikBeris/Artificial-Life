extends SceneTree

## Тестовый раннер подсистемы «Мир и TileMap» проекта «Artificial Life».
## Проверяет TileDefs, MapData, WorldGenerator, WorldMap и инстанцирование main.tscn.
## Запуск (пример):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <путь_к_проекту> --script res://test_scripts/test_world.gd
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
const PATH_WORLD_TSCN: String = "res://scenes/world/world.tscn"
const PATH_MAIN_TSCN: String = "res://scenes/ui/main.tscn"


func _init() -> void:
	# Точка входа раннера. Вызывается движком при инстанцировании скрипта через --script.
	print("=== Тест подсистемы «Мир и TileMap» проекта «Artificial Life» ===")
	print("Раннер: res://test_scripts/test_world.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")

	_check_tile_defs()
	_check_map_data()
	_check_map_data_serialization()
	_check_world_generator()
	_check_world_map()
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


# ------------------------------------------------------------------
# 1. TileDefs: свойства всех типов плиток
# ------------------------------------------------------------------
func _check_tile_defs() -> void:
	var tile_size_ok: bool = TileDefs.TILE_SIZE == 16
	var tile_count_ok: bool = TileDefs.TILE_COUNT == 8

	if tile_size_ok && tile_count_ok:
		_pass("TileDefs: TILE_SIZE = 16, TILE_COUNT = 8")
	else:
		_fail("TileDefs: TILE_SIZE = 16, TILE_COUNT = 8", "TILE_SIZE=%d, TILE_COUNT=%d" % [TileDefs.TILE_SIZE, TileDefs.TILE_COUNT])

	# (тип, ожидаемая проходимость, ожидаемая разрушаемость, ожидаемая прочность)
	# Примечание: вложенные типизированные коллекции (Array[Array[Variant]]) не поддерживаются GDScript 4.8,
	# поэтому массив объявлен без вложенной типизации.
	var expected: Array = [
		[TileDefs.TileType.EMPTY,       true,  false, 0],
		[TileDefs.TileType.FLOOR,       true,  false, 0],
		[TileDefs.TileType.WALL,        false, false, 0],
		[TileDefs.TileType.DIRT,        false, true,  2],
		[TileDefs.TileType.ORE_STONE,   false, true,  4],
		[TileDefs.TileType.DOOR,        true,  false, 0],
		[TileDefs.TileType.STAIR_DOWN,  true,  false, 0],
		[TileDefs.TileType.STAIR_UP,    true,  false, 0],
	]

	for entry in expected:
		var type: TileDefs.TileType = entry[0] as TileDefs.TileType
		var exp_passable: bool = entry[1] as bool
		var exp_destructible: bool = entry[2] as bool
		var exp_hardness: int = entry[3] as int

		var passable: bool = TileDefs.is_passable(type)
		var destructible: bool = TileDefs.is_destructible(type)
		var hardness: int = TileDefs.hardness(type)

		if passable == exp_passable && destructible == exp_destructible && hardness == exp_hardness:
			_pass("TileDefs: тип %s (проходимость=%s, разрушаемость=%s, hardness=%d)" % [str(type), str(passable), str(destructible), hardness])
		else:
			_fail("TileDefs: тип %s" % [str(type)], "ожидалось (passable=%s, destructible=%s, hardness=%d), получено (passable=%s, destructible=%s, hardness=%d)" % [str(exp_passable), str(exp_destructible), str(exp_hardness), str(passable), str(destructible), str(hardness)])


# ------------------------------------------------------------------
# 2. MapData: размер, границы, типы, прочность,破рушение клеток
# ------------------------------------------------------------------
func _check_map_data() -> void:
	var map: MapData = MapData.new(10, 10, TileDefs.TileType.WALL)

	# Размер карты и заполнение стенами по умолчанию.
	if map.width == 10 && map.height == 10:
		var all_wall: bool = true
		for y in range(10):
			for x in range(10):
				if map.get_type(Vector2i(x, y)) != TileDefs.TileType.WALL:
					all_wall = false
		if all_wall:
			_pass("MapData: карта 10x10 заполнена WALL по умолчанию")
		else:
			_fail("MapData: карта 10x10 заполнена WALL по умолчанию", "не все клетки имеют тип WALL")
	else:
		_fail("MapData: карта 10x10 заполнена WALL по умолчанию", "width=%d, height=%d (ожидается 10x10)" % [map.width, map.height])

	# is_inside на границах карты и за её пределами.
	var inside_ok: bool = true
	var border_cells: Array[Vector2i] = [Vector2i(0, 0), Vector2i(9, 9), Vector2i(0, 9), Vector2i(9, 0)]
	var outside_cells: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(0, -1), Vector2i(10, 5), Vector2i(5, 10), Vector2i(-1, -1), Vector2i(10, 10)]
	for cell in border_cells:
		if not map.is_inside(cell):
			inside_ok = false
	for cell in outside_cells:
		if map.is_inside(cell):
			inside_ok = false
	if inside_ok:
		_pass("MapData: is_inside() корректен на границах и за пределами карты")
	else:
		_fail("MapData: is_inside() корректен на границах и за пределами карты", "некорректная работа на граничных клетках")

	# get_cell() вне карты возвращает пустой словарь, get_type() — EMPTY.
	var out_cell: Dictionary = map.get_cell(Vector2i(100, 100))
	var out_type: TileDefs.TileType = map.get_type(Vector2i(100, 100))
	if out_cell == {} && out_type == TileDefs.TileType.EMPTY:
		_pass("MapData: get_cell()/get_type() вне карты возвращают пустой словарь и EMPTY")
	else:
		_fail("MapData: get_cell()/get_type() вне карты", "get_cell=%s, get_type=%s" % [str(out_cell), str(out_type)])

	# set_cell() меняет тип и сбрасывает прочность к hardness() типа.
	map.set_cell(Vector2i(5, 5), TileDefs.TileType.DIRT)
	if map.get_type(Vector2i(5, 5)) == TileDefs.TileType.DIRT && int(map.get_cell(Vector2i(5, 5))["hp"]) == TileDefs.hardness(TileDefs.TileType.DIRT):
		_pass("MapData: set_cell() меняет тип и сбрасывает hp к hardness() типа (DIRT → hp=2)")
	else:
		_fail("MapData: set_cell() меняет тип и сбрасывает hp к hardness() типа (DIRT → hp=2)", "type=%s, hp=%s" % [str(map.get_type(Vector2i(5, 5))), str(map.get_cell(Vector2i(5, 5))["hp"])])

	# get_cell() возвращает копию: изменение возвращённого словаря не влияет на карту.
	var cell_copy: Dictionary = map.get_cell(Vector2i(5, 5))
	cell_copy["type"] = TileDefs.TileType.FLOOR
	cell_copy["hp"] = 99
	if map.get_type(Vector2i(5, 5)) == TileDefs.TileType.DIRT && int(map.get_cell(Vector2i(5, 5))["hp"]) == 2:
		_pass("MapData: get_cell() возвращает копию (изменение копии не влияет на карту)")
	else:
		_fail("MapData: get_cell() возвращает копию", "тип клетки после мутации копии: %s, hp: %s" % [str(map.get_type(Vector2i(5, 5))), str(map.get_cell(Vector2i(5, 5))["hp"])])

	# break_cell на DIRT: 2 удара (false, затем true), клетка становится EMPTY.
	var dirt_cell: Vector2i = Vector2i(2, 2)
	map.set_cell(dirt_cell, TileDefs.TileType.DIRT)
	var r1: bool = map.break_cell(dirt_cell)
	var r2: bool = map.break_cell(dirt_cell)
	if r1 == false && r2 == true && map.get_type(dirt_cell) == TileDefs.TileType.EMPTY:
		_pass("MapData: break_cell на DIRT — 2 удара, затем клетка становится EMPTY")
	else:
		_fail("MapData: break_cell на DIRT — 2 удара, затем EMPTY", "1-й удар=%s, 2-й удар=%s, тип=%s" % [str(r1), str(r2), str(map.get_type(dirt_cell))])

	# break_cell на ORE_STONE: 4 удара (false x3, затем true), клетка становится EMPTY.
	var ore_cell: Vector2i = Vector2i(2, 3)
	map.set_cell(ore_cell, TileDefs.TileType.ORE_STONE)
	var results: Array[bool] = []
	for i in range(4):
		results.append(map.break_cell(ore_cell))
	if results == [false, false, false, true] && map.get_type(ore_cell) == TileDefs.TileType.EMPTY:
		_pass("MapData: break_cell на ORE_STONE — 4 удара, затем клетка становится EMPTY")
	else:
		_fail("MapData: break_cell на ORE_STONE — 4 удара, затем EMPTY", "результаты ударов: %s, тип=%s" % [str(results), str(map.get_type(ore_cell))])

	# break_cell на неразрушаемом типе (WALL) — false, тип не меняется.
	var wall_cell: Vector2i = Vector2i(2, 4)
	map.set_cell(wall_cell, TileDefs.TileType.WALL)
	var rb: bool = map.break_cell(wall_cell)
	if rb == false && map.get_type(wall_cell) == TileDefs.TileType.WALL:
		_pass("MapData: break_cell на неразрушимом WALL возвращает false и не ломает клетку")
	else:
		_fail("MapData: break_cell на неразрушимом WALL", "вернул %s, тип=%s" % [str(rb), str(map.get_type(wall_cell))])

	# break_cell вне карты — false.
	if map.break_cell(Vector2i(-5, -5)) == false:
		_pass("MapData: break_cell вне карты возвращает false")
	else:
		_fail("MapData: break_cell вне карты возвращает false", "вернул true")

	# resize() меняет размер карты и заполняет указанным типом.
	map.resize(4, 6, TileDefs.TileType.FLOOR)
	if map.width == 4 && map.height == 6:
		var all_floor: bool = true
		for y in range(6):
			for x in range(4):
				if map.get_type(Vector2i(x, y)) != TileDefs.TileType.FLOOR:
					all_floor = false
		if all_floor:
			_pass("MapData: resize(4, 6, FLOOR) — размер 4x6, все клетки FLOOR")
		else:
			_fail("MapData: resize(4, 6, FLOOR)", "не все клетки FLOOR после resize")
	else:
		_fail("MapData: resize(4, 6, FLOOR)", "width=%d, height=%d (ожидается 4x6)" % [map.width, map.height])


# ------------------------------------------------------------------
# 3. MapData: сериализация to_dict()/from_dict() и copy()
# ------------------------------------------------------------------
func _check_map_data_serialization() -> void:
	var map: MapData = MapData.new(6, 5, TileDefs.TileType.WALL)
	map.set_cell(Vector2i(1, 1), TileDefs.TileType.FLOOR)
	map.set_cell(Vector2i(2, 1), TileDefs.TileType.DIRT)
	map.set_cell(Vector2i(3, 1), TileDefs.TileType.ORE_STONE)
	map.set_cell(Vector2i(1, 2), TileDefs.TileType.STAIR_DOWN)
	map.break_cell(Vector2i(2, 1))  # DIRT: hp 2 → 1

	# Round-trip to_dict() → from_dict().
	var data: Dictionary = map.to_dict()
	var loaded: MapData = MapData.new()
	var load_ok: bool = loaded.from_dict(data)
	var roundtrip_ok: bool = load_ok && loaded.width == map.width && loaded.height == map.height
	if roundtrip_ok:
		for y in range(map.height):
			for x in range(map.width):
				var cell: Vector2i = Vector2i(x, y)
				if loaded.get_type(cell) != map.get_type(cell):
					roundtrip_ok = false
				if int(loaded.get_cell(cell)["hp"]) != int(map.get_cell(cell)["hp"]):
					roundtrip_ok = false
	if roundtrip_ok:
		_pass("MapData: to_dict() → from_dict() round-trip сохраняет типы и hp всех клеток")
	else:
		_fail("MapData: to_dict() → from_dict() round-trip", "карты не идентичны после десериализации (load_ok=%s)" % [str(load_ok)])

	# copy() — независимая идентичная копия.
	var copy: MapData = map.copy()
	var copy_ok: bool = copy.width == map.width && copy.height == map.height
	if copy_ok:
		for y in range(map.height):
			for x in range(map.width):
				var cell: Vector2i = Vector2i(x, y)
				if copy.get_type(cell) != map.get_type(cell) or int(copy.get_cell(cell)["hp"]) != int(map.get_cell(cell)["hp"]):
					copy_ok = false
	if copy_ok:
		# Изменение оригинала не должно влиять на копию.
		map.set_cell(Vector2i(1, 1), TileDefs.TileType.EMPTY)
		if copy.get_type(Vector2i(1, 1)) == TileDefs.TileType.FLOOR:
			_pass("MapData: copy() создаёт независимую идентичную копию карты")
		else:
			_fail("MapData: copy() создаёт независимую копию", "копия изменилась вместе с оригиналом")
	else:
		_fail("MapData: copy() создаёт независимую идентичную копию карты", "копия не совпадает с оригиналом")

	# from_dict() с некорректными данными возвращает false.
	var bad: Dictionary = {"width": 2, "height": 2}
	var load_fail: MapData = MapData.new()
	if load_fail.from_dict(bad) == false:
		_pass("MapData: from_dict() с некорректными данными возвращает false")
	else:
		_fail("MapData: from_dict() с некорректными данными возвращает false", "вернул true для неполного словаря")


# ------------------------------------------------------------------
# 4. WorldGenerator: детерминированность, разнообразие, наполнение
# ------------------------------------------------------------------
func _check_world_generator() -> void:
	var gen: WorldGenerator = WorldGenerator.new()
	var size: Vector2i = Vector2i(40, 30)
	var seed: int = 12345

	var map_a: MapData = gen.generate(seed, size)
	var map_b: MapData = gen.generate(seed, size)

	# Детерминированность: один seed → две идентичные карты.
	if map_a.to_dict() == map_b.to_dict():
		_pass("WorldGenerator: генерация с одинаковым seed даёт идентичные карты")
	else:
		_fail("WorldGenerator: генерация с одинаковым seed даёт идентичные карты", "to_dict() карт отличаются при одинаковом seed")

	# Разные seed → разные карты.
	var map_c: MapData = gen.generate(99999, size)
	if map_a.to_dict() != map_c.to_dict():
		_pass("WorldGenerator: разные seed дают разные карты")
	else:
		_fail("WorldGenerator: разные seed дают разные карты", "карты для seed=12345 и seed=99999 идентичны")

	# Карта не пустая: есть FLOOR и WALL.
	var has_floor: bool = false
	var has_wall: bool = false
	var stair_down_count: int = 0
	for y in range(map_a.height):
		for x in range(map_a.width):
			var t: TileDefs.TileType = map_a.get_type(Vector2i(x, y))
			if t == TileDefs.TileType.FLOOR:
				has_floor = true
			elif t == TileDefs.TileType.WALL:
				has_wall = true
			if t == TileDefs.TileType.STAIR_DOWN:
				stair_down_count += 1
	if has_floor && has_wall:
		_pass("WorldGenerator: карта содержит FLOOR и WALL")
	else:
		_fail("WorldGenerator: карта содержит FLOOR и WALL", "has_floor=%s, has_wall=%s" % [str(has_floor), str(has_wall)])

	# Ровно одна лестница вниз.
	if stair_down_count == 1:
		_pass("WorldGenerator: на карте ровно одна клетка STAIR_DOWN")
	else:
		_fail("WorldGenerator: на карте ровно одна клетка STAIR_DOWN", "найдено STAIR_DOWN: %d" % [stair_down_count])

	# Связность коридоров — опциональная проверка, пропускается (требует обхода волной).
	print("NOTE: WorldGenerator: связность коридоров не проверяется (опциональная проверка, пропускается).")


# ------------------------------------------------------------------
# 5. WorldMap: TileMapLayer заполняется, on_cell_broken обновляет тайл
# ------------------------------------------------------------------
func _check_world_map() -> void:
	# world_map доступен без статического типа: доступ к членам скрипта world_map.gd
	# (включая неэкспортируемые узлы) из другого GDScript возможен только динамически.
	var world_map = _load_world_map_scene()
	if world_map == null:
		_fail("WorldMap: сцена загружается и инстанцируется", "scene.instantiate() вернул null (см. ошибки компиляции скрипта сцены)")
		return

	var layer: TileMapLayer = null
	for child in world_map.get_children():
		if child is TileMapLayer:
			layer = child as TileMapLayer
			break

	# Тестовая карта через генератор.
	var gen: WorldGenerator = WorldGenerator.new()
	var test_map: MapData = gen.generate(777, Vector2i(20, 15))

	# build_from_map_data() заполняет TileMapLayer тайлами.
	world_map.build_from_map_data(test_map)

	if layer == null:
		for child in world_map.get_children():
			if child is TileMapLayer:
				layer = child as TileMapLayer
				break

	var layer_exists: bool = layer != null
	var used_cells_count: int = layer.get_used_cells().size() if layer != null else 0
	if layer_exists && used_cells_count > 0:
		_pass("WorldMap: build_from_map_data() создаёт TileMapLayer с тайлами (used cells = %d)" % [used_cells_count])
	else:
		_fail("WorldMap: build_from_map_data() создаёт TileMapLayer с тайлами", "layer_exists=%s, used_cells=%d" % [str(layer_exists), used_cells_count])

	# Найти первую клетку DIRT и проверить on_cell_broken(): данные → EMPTY, тайл обновляется, сигнал emits.
	var dirt_cell: Vector2i = Vector2i(-1, -1)
	for y in range(test_map.height):
		for x in range(test_map.width):
			var cell: Vector2i = Vector2i(x, y)
			if test_map.get_type(cell) == TileDefs.TileType.DIRT:
				dirt_cell = cell
				break
		if dirt_cell != Vector2i(-1, -1):
			break

	if dirt_cell != Vector2i(-1, -1) and layer != null:
		# Игровая логика ломает клетку в данных карты (DIRT требует 2 удара).
		var broke_1: bool = test_map.break_cell(dirt_cell)
		var broke_2: bool = test_map.break_cell(dirt_cell)
		var data_broken: bool = broke_1 == false && broke_2 == true && test_map.get_type(dirt_cell) == TileDefs.TileType.EMPTY

		# Мир обновляет визуал клетки в соответствии с данными и эмитит сигнал cell_broken.
		# Примечание: замыкания лямбд GDScript 4.8 захватывают простые переменные по значению,
		# поэтому флаг приёма сигнала храним внутри Dictionary (ссылочный тип).
		var signal_state: Dictionary = {"received": false, "emitted": Vector2i(-1, -1)}
		world_map.cell_broken.connect(func(_cell: Vector2i):
			signal_state["received"] = true
			signal_state["emitted"] = _cell
		)
		world_map.on_cell_broken(dirt_cell)

		var atlas: Vector2i = layer.get_cell_atlas_coords(dirt_cell)
		if data_broken \
				and test_map.get_type(dirt_cell) == TileDefs.TileType.EMPTY \
				and atlas.x == int(TileDefs.TileType.EMPTY) \
				and signal_state["received"] \
				and signal_state["emitted"] == dirt_cell:
			_pass("WorldMap: on_cell_broken() обновляет тайл карты на EMPTY согласно данным карты и эмитит signal cell_broken")
		else:
			_fail("WorldMap: on_cell_broken() обновляет тайл карты на EMPTY и эмитит сигнал", "broke_1=%s, broke_2=%s, type=%s, atlas.x=%d, signal_received=%s, signal_emitted=%s" % [str(broke_1), str(broke_2), str(test_map.get_type(dirt_cell)), atlas.x, str(signal_state["received"]), str(signal_state["emitted"])])
	else:
		_fail("WorldMap: on_cell_broken() обновляет тайл карты на EMPTY и эмитит сигнал", "не найдена клетка DIRT на тестовой карте или отсутствует TileMapLayer")

	world_map.free()


func _load_world_map_scene() -> Variant:
	var scene_resource: Resource = ResourceLoader.load(PATH_WORLD_TSCN, "PackedScene")
	if scene_resource == null:
		print("DEBUG: ResourceLoader.load(%s) вернул null" % [PATH_WORLD_TSCN])
		return null
	var scene: PackedScene = scene_resource as PackedScene
	if scene == null:
		print("DEBUG: ресурс %s не является PackedScene" % [PATH_WORLD_TSCN])
		return null
	var instance = scene.instantiate()
	return instance


# ------------------------------------------------------------------
# 6. Каркас: main.tscn инстанцируется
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
