extends SceneTree

## Headless-раннер приёмочных проверок Этапа 2 (v0.5.0) проекта «Artificial Life».
## Проверяет:
##   a. Каркас: main.tscn и starter_map.tscn инстанцируются.
##   b. Стартовая карта (TerrainWorld, GenMode.STARTER, 24×16×24): размер voxel,
##      комната-воздух (x/z 8..15, y 2..5 — AIR, пол y=1 — грунт), тоннель-заход
##      (x 11..12, y 2..3, z 0..8 — AIR), число чанков = 18.
##   c. DEMO-регресс структуры (TerrainWorld по умолчанию): размер 32×16×32, чанков = 32.
##   d. Гномы: spawn_dwarves(2, позиции), select_dwarf/deselect_all/get_selected,
##      маркер выбора, сигнал selection_changed.
##   e. Физика движения (ручной цикл move_and_slide без шагания дерева):
##      гном в комнате останавливается у стены/остаётся в полости; гном без выбора
##      с нулевой velocity стоит на полу и не проваливается сквозь него.
##   f. Регресс набора тестов: test_terrain.gd присутствует;
##      test_skeleton/test_world/test_navigation отсутствуют (архивные).
##
## Запуск (пример):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_characters.gd
##
## Скрипт наследуется от SceneTree (механизм --script движка Godot 4.8).
## Сторонние плагины не требуются. Строгая типизация. Комментарии на русском.
##
## Каждая проверка печатает строку "PASS: <описание>" или "FAIL: <описание> — <детали>".
## В конце печатается итог "TOTAL: N checks, M failed".
## Процесс завершается кодом 0 (все проверки пройдены) или 1 (есть провалы).

const VERSION: String = "0.5.0"
const PATH_PROJECT: String = "res://project.godot"
const PATH_MAIN_TSCN: String = "res://scenes/ui/main.tscn"
const PATH_STARTER_TSCN: String = "res://scenes/world/starter_map.tscn"
const DIR_TEST_SCRIPTS: String = "res://test_scripts"

# Параметры стартовой карты (см. Project/scripts/terrain/terrain_world.gd).
const STARTER_WORLD_SIZE: Vector3i = Vector3i(24, 16, 24)
const STARTER_ROOM_MIN: Vector3i = Vector3i(8, 2, 8)
const STARTER_ROOM_MAX: Vector3i = Vector3i(15, 5, 15)
const STARTER_TUNNEL_MIN: Vector3i = Vector3i(11, 2, 0)
const STARTER_TUNNEL_MAX: Vector3i = Vector3i(12, 3, 8)
const STARTER_ROOM_CENTER: Vector3i = Vector3i(11, 3, 11)
const STARTER_FLOOR_CELL: Vector3i = Vector3i(11, 1, 11)
const STARTER_TUNNEL_CELL_A: Vector3i = Vector3i(11, 2, 4)
const STARTER_TUNNEL_CELL_B: Vector3i = Vector3i(12, 3, 1)
const STARTER_TUNNEL_CELL_C: Vector3i = Vector3i(11, 3, 8)
const CHUNK_SIZE: int = 8
const STARTER_CHUNKS_EXPECTED: int = (24 / 8) * (16 / 8) * (24 / 8)  # 18

# Параметры demo-мира (см. voxel_data.gd / terrain_world.gd).
const DEMO_WORLD_SIZE: Vector3i = Vector3i(32, 16, 32)
const DEMO_CHUNKS_EXPECTED: int = (32 / 8) * (16 / 8) * (32 / 8)  # 32

# Физика гнома (капсула radius 0.4, height 1.8; пол комнаты на высоте y = 2.0).
const DWARF_SPEED: float = 4.0
const PHYSICS_TICKS: int = 600
const PHYSICS_DELTA: float = 1.0 / 60.0
const GRAVITY: float = 9.8

var checks_total: int = 0
var checks_failed: int = 0


func _init() -> void:
	# Точка входа раннера. Вызывается движком при инстанцировании скрипта через --script.
	# Основная работа откладывается через call_deferred: к моменту старта дерево уже
	# запущено, поэтому узлы, добавленные в get_root(), считаются inside_tree, а
	# физика (move_and_slide) работает.
	print("=== Тест Этапа 2 (v0.5.0): сцены, стартовая карта, гномы, физика, регресс тестов ===")
	print("Раннер: res://test_scripts/test_characters.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	_check_main_scene_instantiates()
	_check_starter_scene_instantiates()
	_check_starter_voxel_size()
	_check_starter_room_air_and_floor()
	_check_starter_tunnel_air()
	_check_starter_chunk_count()
	_check_demo_voxel_size()
	_check_demo_chunk_count()
	_check_spawn_dwarves()
	_check_dwarf_selection()
	_check_physics_stops_at_wall()
	_check_physics_idle_dwarf_stays()
	_check_test_files_regress()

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
# a. Каркас: сцены
# ------------------------------------------------------------------
func _check_main_scene_instantiates() -> void:
	var resource: Resource = ResourceLoader.load(PATH_MAIN_TSCN, "PackedScene")
	if resource == null:
		_fail("Каркас: main.tscn инстанцируется", "ResourceLoader.load(%s) вернул null" % [PATH_MAIN_TSCN])
		return
	var scene: PackedScene = resource as PackedScene
	if scene == null:
		_fail("Каркас: main.tscn инстанцируется", "ресурс %s не является PackedScene" % [PATH_MAIN_TSCN])
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Каркас: main.tscn инстанцируется", "scene.instantiate() вернул null (ошибка компиляции скриптов сцены)")
		return
	instance.free()
	_pass("Каркас: main.tscn (%s) инстанцируется без ошибок" % [PATH_MAIN_TSCN])


func _check_starter_scene_instantiates() -> void:
	var resource: Resource = ResourceLoader.load(PATH_STARTER_TSCN, "PackedScene")
	if resource == null:
		_fail("Каркас: starter_map.tscn инстанцируется", "ResourceLoader.load(%s) вернул null" % [PATH_STARTER_TSCN])
		return
	var scene: PackedScene = resource as PackedScene
	if scene == null:
		_fail("Каркас: starter_map.tscn инстанцируется", "ресурс %s не является PackedScene" % [PATH_STARTER_TSCN])
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Каркас: starter_map.tscn инстанцируется", "scene.instantiate() вернул null (ошибка компиляции скриптов сцены)")
		return
	instance.free()
	_pass("Каркас: starter_map.tscn (%s) инстанцируется без ошибок" % [PATH_STARTER_TSCN])


# ------------------------------------------------------------------
# b. Стартовая карта (STARTER)
# ------------------------------------------------------------------
func _instantiate_starter_scene() -> Node:
	var resource: Resource = ResourceLoader.load(PATH_STARTER_TSCN, "PackedScene")
	if resource == null:
		return null
	var scene: PackedScene = resource as PackedScene
	if scene == null:
		return null
	var instance: Node = scene.instantiate()
	if instance == null:
		return null
	get_root().add_child(instance)
	return instance


func _check_starter_voxel_size() -> void:
	var instance: Node = _instantiate_starter_scene()
	if instance == null:
		_fail("Стартовая карта: сцена starter_map.tscn инстанцируется и добавляется в дерево", "scene.instantiate() вернул null")
		return
	var world: TerrainWorld = instance.get_node("TerrainWorld") as TerrainWorld
	if world == null:
		_fail("Стартовая карта: узел TerrainWorld найден в starter_map.tscn", "узел TerrainWorld не найден")
		instance.free()
		return
	var size: Vector3i = world.voxel.get_size()
	var ok: bool = size == STARTER_WORLD_SIZE
	ok = ok and world.gen_mode == TerrainWorld.GenMode.STARTER
	ok = ok and world.world_size == STARTER_WORLD_SIZE
	if ok:
		_pass("Стартовая карта: voxel-размер %s, gen_mode = STARTER, world_size = %s" % [size, size])
	else:
		_fail("Стартовая карта: voxel-размер %s (ожидается %s), gen_mode = STARTER, world_size = %s" % [size, STARTER_WORLD_SIZE, STARTER_WORLD_SIZE], "gen_mode = %d, world_size = %s" % [int(world.gen_mode), str(world.world_size)])
	instance.free()


func _check_starter_room_air_and_floor() -> void:
	var instance: Node = _instantiate_starter_scene()
	if instance == null:
		_fail("Стартовая карта: комната-воздух AIR, пол — грунт", "scene.instantiate() вернул null")
		return
	var world: TerrainWorld = instance.get_node("TerrainWorld") as TerrainWorld
	if world == null:
		_fail("Стартовая карта: комната-воздух AIR, пол — грунт", "узел TerrainWorld не найден")
		instance.free()
		return
	var voxel: VoxelData = world.voxel
	var center: int = voxel.get_cell(STARTER_ROOM_CENTER.x, STARTER_ROOM_CENTER.y, STARTER_ROOM_CENTER.z)
	var floor: int = voxel.get_cell(STARTER_FLOOR_CELL.x, STARTER_FLOOR_CELL.y, STARTER_FLOOR_CELL.z)
	var ok: bool = center == VoxelData.VoxMaterial.AIR
	ok = ok and floor == VoxelData.VoxMaterial.SOIL
	if ok:
		_pass("Стартовая карта: центр комнаты (%s) = AIR, пол под комнатой (%s) = SOIL" % [STARTER_ROOM_CENTER, STARTER_FLOOR_CELL])
	else:
		_fail("Стартовая карта: центр комнаты = AIR, пол под комнатой (y=1) = грунт", "центр (%s) = %d (ожидается %d = AIR), пол (%s) = %d (ожидается %d = SOIL)" % [STARTER_ROOM_CENTER, int(center), int(VoxelData.VoxMaterial.AIR), STARTER_FLOOR_CELL, int(floor), int(VoxelData.VoxMaterial.SOIL)])
	instance.free()


func _check_starter_tunnel_air() -> void:
	var instance: Node = _instantiate_starter_scene()
	if instance == null:
		_fail("Стартовая карта: тоннель-заход = AIR", "scene.instantiate() вернул null")
		return
	var world: TerrainWorld = instance.get_node("TerrainWorld") as TerrainWorld
	if world == null:
		_fail("Стартовая карта: тоннель-заход = AIR", "узел TerrainWorld не найден")
		instance.free()
		return
	var voxel: VoxelData = world.voxel
	var c1: int = voxel.get_cell(STARTER_TUNNEL_CELL_A.x, STARTER_TUNNEL_CELL_A.y, STARTER_TUNNEL_CELL_A.z)
	var c2: int = voxel.get_cell(STARTER_TUNNEL_CELL_B.x, STARTER_TUNNEL_CELL_B.y, STARTER_TUNNEL_CELL_B.z)
	var c3: int = voxel.get_cell(STARTER_TUNNEL_CELL_C.x, STARTER_TUNNEL_CELL_C.y, STARTER_TUNNEL_CELL_C.z)
	var ok: bool = c1 == VoxelData.VoxMaterial.AIR
	ok = ok and c2 == VoxelData.VoxMaterial.AIR
	ok = ok and c3 == VoxelData.VoxMaterial.AIR
	if ok:
		_pass("Стартовая карта: тоннель-заход (x 11..12, y 2..3, z 0..8) = AIR (выборочная проверка)")
	else:
		_fail("Стартовая карта: тоннель-заход (x 11..12, y 2..3, z 0..8) = AIR (выборочная проверка)", "ячейка (11,2,4) = %d, (12,3,1) = %d, (11,3,8) = %d (ожидается %d = AIR)" % [int(c1), int(c2), int(c3), int(VoxelData.VoxMaterial.AIR)])
	instance.free()


func _check_starter_chunk_count() -> void:
	var instance: Node = _instantiate_starter_scene()
	if instance == null:
		_fail("Стартовая карта: число чанков = 18", "scene.instantiate() вернул null")
		return
	var world: TerrainWorld = instance.get_node("TerrainWorld") as TerrainWorld
	if world == null:
		_fail("Стартовая карта: число чанков = 18", "узел TerrainWorld не найден")
		instance.free()
		return
	var chunks: Dictionary = world._chunks as Dictionary
	var count: int = chunks.size()
	if count == STARTER_CHUNKS_EXPECTED:
		_pass("Стартовая карта: чанков = %d (ожидается (24/8)*(16/8)*(24/8) = 18)" % [count])
	else:
		_fail("Стартовая карта: чанков = %d (ожидается 18)" % [count], "count = %d" % [count])
	instance.free()


# ------------------------------------------------------------------
# c. DEMO-регресс структуры
# ------------------------------------------------------------------
func _check_demo_voxel_size() -> void:
	var world: TerrainWorld = TerrainWorld.new()
	get_root().add_child(world)
	var size: Vector3i = world.voxel.get_size()
	var ok: bool = size == DEMO_WORLD_SIZE
	ok = ok and world.gen_mode == TerrainWorld.GenMode.DEMO
	ok = ok and world.world_size == DEMO_WORLD_SIZE
	if ok:
		_pass("DEMO-регресс: voxel-размер %s, gen_mode = DEMO (по умолчанию), world_size = %s" % [size, size])
	else:
		_fail("DEMO-регресс: voxel-размер %s (ожидается %s), gen_mode = DEMO" % [size, DEMO_WORLD_SIZE], "gen_mode = %d, world_size = %s" % [int(world.gen_mode), str(world.world_size)])
	world.free()


func _check_demo_chunk_count() -> void:
	var world: TerrainWorld = TerrainWorld.new()
	get_root().add_child(world)
	var chunks: Dictionary = world._chunks as Dictionary
	var count: int = chunks.size()
	if count == DEMO_CHUNKS_EXPECTED:
		_pass("DEMO-регресс: чанков = %d (ожидается (32/8)*(16/8)*(32/8) = 32)" % [count])
	else:
		_fail("DEMO-регресс: чанков = %d (ожидается 32)" % [count], "count = %d" % [count])
	world.free()


# ------------------------------------------------------------------
# d. Гномы: spawn_dwarves, выбор, сигнал, маркер
# ------------------------------------------------------------------
func _approx_pos(a: Vector3, b: Vector3, eps: float) -> bool:
	return abs(a.x - b.x) < eps and abs(a.y - b.y) < eps and abs(a.z - b.z) < eps


func _check_spawn_dwarves() -> void:
	var mgr: DwarfManager = DwarfManager.new()
	get_root().add_child(mgr)
	var positions: Array[Vector3] = [Vector3(10.5, 2.9, 12.0), Vector3(13.5, 2.9, 12.0)]
	var created: Array[Dwarf] = mgr.spawn_dwarves(2, positions)
	var ok: bool = created.size() == 2
	ok = ok and created[0].dwarf_id == 0 and created[1].dwarf_id == 1
	ok = ok and _approx_pos(created[0].global_position, positions[0], 0.001)
	ok = ok and _approx_pos(created[1].global_position, positions[1], 0.001)
	ok = ok and not created[0].is_selected and not created[1].is_selected
	if ok:
		_pass("Гномы: spawn_dwarves(2, ...) создал 2 Dwarf с dwarf_id 0 и 1 в заданных позициях")
	else:
		_fail("Гномы: spawn_dwarves(2, ...) создаёт 2 Dwarf с dwarf_id 0 и 1 в заданных позициях", "count = %d, ids = %d/%d, pos0 = %s (ожидается %s), pos1 = %s (ожидается %s), selected0 = %s, selected1 = %s" % [created.size(), created[0].dwarf_id, created[1].dwarf_id, str(created[0].global_position), str(positions[0]), str(created[1].global_position), str(positions[1]), str(created[0].is_selected), str(created[1].is_selected)])
	mgr.free()


func _check_dwarf_selection() -> void:
	var mgr: DwarfManager = DwarfManager.new()
	get_root().add_child(mgr)
	var positions: Array[Vector3] = [Vector3(10.5, 2.9, 12.0), Vector3(13.5, 2.9, 12.0)]
	var created: Array[Dwarf] = mgr.spawn_dwarves(2, positions)
	if created.size() < 2:
		_fail("Гномы: выбор (select_dwarf/deselect_all/get_selected/сигнал/маркер)", "не удалось создать двух гномов: created = %d" % [created.size()])
		mgr.free()
		return

	var signal_state: Dictionary = {"calls": 0, "arg": null}
	mgr.selection_changed.connect(func(dwarf: Dwarf):
		signal_state["calls"] = signal_state["calls"] + 1
		signal_state["arg"] = dwarf
	)

	var ok: bool = true

	# 1. Выбрать первого гнома.
	mgr.select_dwarf(created[0])
	ok = ok and created[0].is_selected
	ok = ok and created[0]._marker.visible
	ok = ok and mgr.get_selected() == created[0]
	ok = ok and signal_state["calls"] >= 1 and signal_state["arg"] == created[0]

	# 2. Переключить выбор на второго гнома — первый снимается.
	mgr.select_dwarf(created[1])
	ok = ok and created[1].is_selected
	ok = ok and created[1]._marker.visible
	ok = ok and not created[0].is_selected
	ok = ok and not created[0]._marker.visible
	ok = ok and mgr.get_selected() == created[1]
	ok = ok and signal_state["calls"] >= 2 and signal_state["arg"] == created[1]

	# 3. Снять выбор.
	mgr.deselect_all()
	ok = ok and mgr.get_selected() == null
	ok = ok and not created[0].is_selected and not created[1].is_selected
	ok = ok and not created[0]._marker.visible and not created[1]._marker.visible
	ok = ok and signal_state["calls"] >= 3 and signal_state["arg"] == null

	if ok:
		_pass("Гномы: select_dwarf/deselect_all/get_selected, сигнал selection_changed и маркер выбора работают корректно")
	else:
		_fail("Гномы: select_dwarf/deselect_all/get_selected, сигнал selection_changed и маркер выбора", "selected0 = %s, selected1 = %s, marker0 = %s, marker1 = %s, get_selected = %s, signal_calls = %d, signal_arg = %s" % [str(created[0].is_selected), str(created[1].is_selected), str(created[0]._marker.visible), str(created[1]._marker.visible), str(mgr.get_selected()), signal_state["calls"], str(signal_state["arg"])])
	mgr.free()


# ------------------------------------------------------------------
# e. Физика движения (ручной цикл move_and_slide без шагания дерева)
# ------------------------------------------------------------------
func _check_physics_stops_at_wall() -> void:
	var instance: Node = _instantiate_starter_scene()
	if instance == null:
		_fail("Физика: гном останавливается у стены, не пробивает грунт, остаётся в полости", "scene.instantiate() вернул null")
		return
	var dwarf: Dwarf = instance.get_node("Dwarf0") as Dwarf
	if dwarf == null:
		_fail("Физика: гном останавливается у стены, не пробивает грунт, остаётся в полости", "Dwarf0 не найден в starter_map.tscn")
		instance.free()
		return

	dwarf.velocity = Vector3(DWARF_SPEED, 0.0, 0.0)
	var start: Vector3 = dwarf.global_position
	for i in range(PHYSICS_TICKS):
		# Накопление гравитации со знаком МИНУС, как в production
		# scripts/characters/dwarf.gd (ось Y вверх → падение — отрицательная
		# velocity.y). Плюс-знак (minf(... + GRAVITY ..., 30.0)) повторил бы
		# старый дефект «всплытие к потолку» и заварил бы проверку e.1.
		dwarf.velocity.y = maxf(dwarf.velocity.y - GRAVITY * PHYSICS_DELTA, -30.0)
		dwarf.move_and_slide()
		if dwarf.is_on_floor():
			dwarf.velocity.y = 0.0
	var final: Vector3 = dwarf.global_position

	# Стена грунта — ячейка x=16 (поверхность в x=16), капсула radius 0.4
	# останавливается у x ≈ 15.6. Не должно быть прохождения сквозь грунт.
	var moved: bool = final.x > start.x + 0.5
	var not_through_wall: bool = final.x < 16.0 and final.x > start.x
	var in_cavity: bool = final.y >= 2.0 and final.y <= 6.0 and abs(final.z - start.z) < 0.5
	var ok: bool = moved and not_through_wall and in_cavity
	if ok:
		_pass("Физика: гном сдвинулся вдоль комнаты и остановился у стены, не пробив грунт — start = %s, final = %s (в полости)" % [str(start), str(final)])
	else:
		_fail("Физика: гном сдвинулся вдоль комнаты и остановился у стены, не пробив грунт (остаётся в полости)", "start = %s, final = %s, moved = %s, not_through_wall = %s, in_cavity = %s" % [str(start), str(final), str(moved), str(not_through_wall), str(in_cavity)])
	instance.free()


func _check_physics_idle_dwarf_stays() -> void:
	var instance: Node = _instantiate_starter_scene()
	if instance == null:
		_fail("Физика: гном без выбора с нулевой velocity стоит на месте, не проваливается сквозь пол", "scene.instantiate() вернул null")
		return
	var dwarf: Dwarf = instance.get_node("Dwarf1") as Dwarf
	if dwarf == null:
		_fail("Физика: гном без выбора с нулевой velocity стоит на месте, не проваливается сквозь пол", "Dwarf1 не найден в starter_map.tscn")
		instance.free()
		return

	# Гном не выбран: движение по WASD выключено, velocity = 0. Гравитация должна
	# держать его на полу (y ≈ 2.9, поверхность ячейки y=1 на высоте 2.0).
	dwarf.velocity = Vector3.ZERO
	var start: Vector3 = dwarf.global_position
	var on_floor_at_end: bool = false
	for i in range(PHYSICS_TICKS):
		# Накопление гравитации со знаком МИНУС, как в production
		# scripts/characters/dwarf.gd (ось Y вверх → падение — отрицательная
		# velocity.y). Плюс-знак (minf(... + GRAVITY ..., 30.0)) повторил бы
		# старый дефект «всплытие к потолку»: гном бы улетел к потолку вместо
		# удержания на полу (y ≈ 2.9, on_floor = true).
		dwarf.velocity.y = maxf(dwarf.velocity.y - GRAVITY * PHYSICS_DELTA, -30.0)
		dwarf.move_and_slide()
		if dwarf.is_on_floor():
			dwarf.velocity.y = 0.0
			on_floor_at_end = true
	var final: Vector3 = dwarf.global_position

	var stayed: bool = final.distance_to(start) < 0.1
	var on_floor: bool = on_floor_at_end
	var not_fell: bool = abs(final.y - start.y) < 0.05 and final.y >= 2.0
	var ok: bool = stayed and on_floor and not_fell
	if ok:
		_pass("Физика: гном без выбора с нулевой velocity стоит на месте, гравитация держит на полу — start = %s, final = %s" % [str(start), str(final)])
	else:
		_fail("Физика: гном без выбора с нулевой velocity стоит на месте, не проваливается сквозь пол", "start = %s, final = %s, stayed = %s, on_floor = %s, not_fell = %s" % [str(start), str(final), str(stayed), str(on_floor), str(not_fell)])
	instance.free()


# ------------------------------------------------------------------
# f. Регресс набора тестов (архивные тесты)
# ------------------------------------------------------------------
func _check_test_files_regress() -> void:
	var terrain_exists: bool = FileAccess.file_exists(DIR_TEST_SCRIPTS + "/test_terrain.gd")
	var skeleton_absent: bool = not FileAccess.file_exists(DIR_TEST_SCRIPTS + "/test_skeleton.gd")
	var world_absent: bool = not FileAccess.file_exists(DIR_TEST_SCRIPTS + "/test_world.gd")
	var navigation_absent: bool = not FileAccess.file_exists(DIR_TEST_SCRIPTS + "/test_navigation.gd")
	var ok: bool = terrain_exists and skeleton_absent and world_absent and navigation_absent
	if ok:
		_pass("Регресс набора тестов: test_terrain.gd присутствует; test_skeleton/test_world/test_navigation отсутствуют (архивные)")
	else:
		_fail("Регресс набора тестов: test_terrain.gd присутствует; test_skeleton/test_world/test_navigation отсутствуют (архивные)", "test_terrain.gd = %s, test_skeleton.gd отсутствует = %s, test_world.gd отсутствует = %s, test_navigation.gd отсутствует = %s" % [str(terrain_exists), str(skeleton_absent), str(world_absent), str(navigation_absent)])
