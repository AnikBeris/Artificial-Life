extends SceneTree

## Headless-раннер приёмочных проверок системы копания (Этап 3, v0.6.0) проекта «Artificial Life».
## Проверяет:
##   a. JobSystem.create_dig_job на участке грунта (SOIL): work_cells заполнены, reachable.
##   b. JobSystem.assign_job строго одному гному (повтор — отказ; второй гном на ту же задачу — отказ;
##      свободному гному — успех).
##   c. JobSystem.get_available_job по приоритету (и пропуск недостижимых задач).
##   d. Разрушение: VoxelData.damage_cell (SOIL — 1 удар, STONE — 3 удара, hp через get_hp);
##      TerrainWorld.dig_cell при разрушении → ячейка AIR + перестройка чанка + сигнал cell_removed.
##   e. Полный цикл гнома: assign_job → ручной прогон _physics_process (без шагания дерева)
##      → APPROACH+DIG → все work_cells AIR → job DONE → гном свободен; harvested увеличен.
##   f. DigMarker.mark_cell создаёт пометку/задачу через API (без реального клика).
##   g. Регресс: файлы test_characters.gd и test_terrain.gd на месте.
##
## Запуск (пример):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <путь_к_Project> --script res://test_scripts/test_digging.gd
##
## Скрипт наследуется от SceneTree (механизм --script движка Godot 4.8).
## Сторонние плагины не требуются. Строгая типизация. Комментарии на русском.
##
## Каждая проверка печатает строку "PASS: <описание>" или "FAIL: <описание> — <детали>".
## В конце печатается итог "TOTAL: N checks, M failed".
## Процесс завершается кодом 0 (все проверки пройдены) или 1 (есть провалы).

const VERSION: String = "0.6.0"
const PATH_STARTER_TSCN: String = "res://scenes/world/starter_map.tscn"
const DIR_TEST_SCRIPTS: String = "res://test_scripts"
const DIR_SCREENSHOTS: String = "D:/_ZСode_Project/Games/ArtificialLife/Screenshots/v%s" % [VERSION]

# Физика и такт моделирования.
const PHYSICS_DELTA: float = 1.0 / 60.0
const PHYSICS_TICKS_MAX: int = 1200  # до 20 с моделируемого времени на цикл гнома
const CHUNK_SIZE: int = 8

var checks_total: int = 0
var checks_failed: int = 0
var _screenshot_seq: int = 0


func _init() -> void:
	# Точка входа раннера. Вызывается движком при инстанцировании скрипта через --script.
	# Основная работа откладывается через call_deferred: к моменту старта дерево уже
	# запущено, поэтому узлы, добавленные в get_root(), считаются inside_tree, а
	# физика (move_and_slide) работает.
	print("=== Тест системы копания (v0.6.0): JobSystem, VoxelData, TerrainWorld, DigMarker, цикл гнома ===")
	print("Раннер: res://test_scripts/test_digging.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	_check_create_dig_job()
	_check_assign_job_exclusive()
	_check_get_available_job_priority()
	_check_damage_and_dig_cell()
	_check_dwarf_full_cycle()
	_check_dig_mark_cell()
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
# Вспомогательные конструкторы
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


## Очистить весь мир до AIR (демо-мир по умолчанию — сплошной грунт).
func _clear_world(world: TerrainWorld) -> void:
	var voxel: VoxelData = world.voxel
	voxel.fill_box(Vector3i.ZERO, voxel.get_size() - Vector3i.ONE, VoxelData.VoxMaterial.AIR)


## Найти ячейку грунта (SOIL) у периметра стартовой комнаты, у которой есть
## соседняя AIR-ячейка (точка подхода для гнома). Возвращает NO_ACCESS_CELL,
## если подходящей не найдено.
func _find_soil_dig_cell(world: TerrainWorld) -> Vector3i:
	var voxel: VoxelData = world.voxel
	# Стены комнаты на уровне пола комнаты (y=2) по периметру x/z 6..17.
	for x in range(6, 18):
		for z in [7, 16]:
			var c: Vector3i = Vector3i(x, 2, z)
			if voxel.in_bounds(c.x, c.y, c.z) \
					and voxel.get_cell(c.x, c.y, c.z) == VoxelData.VoxMaterial.SOIL \
					and _cell_has_air_neighbor(voxel, c):
				return c
	for z in range(7, 17):
		for x in [6, 17]:
			var c: Vector3i = Vector3i(x, 2, z)
			if voxel.in_bounds(c.x, c.y, c.z) \
					and voxel.get_cell(c.x, c.y, c.z) == VoxelData.VoxMaterial.SOIL \
					and _cell_has_air_neighbor(voxel, c):
				return c
	return TerrainWorld.NO_ACCESS_CELL


## Есть ли у ячейки хотя бы одна соседняя (6-смежность) AIR — точка подхода для гнома.
func _cell_has_air_neighbor(voxel: VoxelData, cell: Vector3i) -> bool:
	var dirs: Array[Vector3i] = [
		Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
		Vector3i(0, 1, 0), Vector3i(0, -1, 0),
		Vector3i(0, 0, 1), Vector3i(0, 0, -1),
	]
	for d: Vector3i in dirs:
		var n: Vector3i = cell + d
		if voxel.in_bounds(n.x, n.y, n.z) and voxel.get_cell(n.x, n.y, n.z) == VoxelData.VoxMaterial.AIR:
			return true
	return false


# ------------------------------------------------------------------
# a. JobSystem.create_dig_job на участке SOIL
# ------------------------------------------------------------------
func _check_create_dig_job() -> void:
	var world: TerrainWorld = TerrainWorld.new()
	get_root().add_child(world)
	var job_system: JobSystem = JobSystem.new()
	job_system.terrain = world
	get_root().add_child(job_system)

	var area_min: Vector3i = Vector3i(10, 2, 10)
	var area_max: Vector3i = Vector3i(11, 2, 11)  # остров 2×1×2 = 4 ячейки
	_clear_world(world)
	world.voxel.fill_box(area_min, area_max, VoxelData.VoxMaterial.SOIL)

	var job: Job = job_system.create_dig_job(area_min, area_max)
	var cells_count: int = job.work_cells.size() if job != null else -1
	var reachable: bool = job.reachable if job != null else false
	var ok: bool = job != null
	ok = ok and cells_count == 4
	ok = ok and reachable == true
	if ok:
		_pass("JobSystem: create_dig_job на участке SOIL — work_cells заполнены (%d ячеек), reachable = true" % [cells_count])
	else:
		_fail("JobSystem: create_dig_job на участке SOIL — work_cells заполнены, reachable = true",
			"job = %s, work_cells = %d, reachable = %s" % [str(job != null), cells_count, str(reachable)])

	job_system.free()
	world.free()


# ------------------------------------------------------------------
# b. JobSystem.assign_job строго одному гному
# ------------------------------------------------------------------
func _check_assign_job_exclusive() -> void:
	var world: TerrainWorld = TerrainWorld.new()
	get_root().add_child(world)
	var job_system: JobSystem = JobSystem.new()
	job_system.terrain = world
	get_root().add_child(job_system)

	var cell: Vector3i = Vector3i(5, 2, 5)
	_clear_world(world)
	world.voxel.fill_box(cell, cell, VoxelData.VoxMaterial.SOIL)
	var job: Job = job_system.create_dig_job(cell, cell)
	if job == null:
		_fail("JobSystem: assign_job строго одному гному (повтор — отказ; второй гном — отказ; свободному — успех)",
			"не удалось создать задачу: create_dig_job вернул null")
		job_system.free()
		world.free()
		return

	var r1: bool = job_system.assign_job(0, job)   # свободному гному 0 — успех
	var r2: bool = job_system.assign_job(0, job)   # повтор тому же гному — отказ
	var r3: bool = job_system.assign_job(1, job)   # второму гному на ту же задачу — отказ
	job_system.release_job(job)                    # освободить задачу обратно в NEW
	var r4: bool = job_system.assign_job(1, job)   # свободному гному 1 — успех

	var ok: bool = r1 == true and r2 == false and r3 == false and r4 == true
	if ok:
		_pass("JobSystem: assign_job строго одному гному — успех/отказ/отказ/успех работают корректно")
	else:
		_fail("JobSystem: assign_job строго одному гному (повтор — отказ; второй гном на ту же задачу — отказ; свободному гному — успех)",
			"r1(свободный 0) = %s, r2(повтор 0) = %s, r3(второй 1) = %s, r4(после освобождения 1) = %s" % [str(r1), str(r2), str(r3), str(r4)])

	job_system.free()
	world.free()


# ------------------------------------------------------------------
# c. JobSystem.get_available_job по приоритету
# ------------------------------------------------------------------
func _check_get_available_job_priority() -> void:
	var world: TerrainWorld = TerrainWorld.new()
	get_root().add_child(world)
	var job_system: JobSystem = JobSystem.new()
	job_system.terrain = world
	get_root().add_child(job_system)

	_clear_world(world)
	var cell_a: Vector3i = Vector3i(5, 2, 5)
	var cell_b: Vector3i = Vector3i(20, 2, 20)
	world.voxel.fill_box(cell_a, cell_a, VoxelData.VoxMaterial.SOIL)
	world.voxel.fill_box(cell_b, cell_b, VoxelData.VoxMaterial.SOIL)
	var job_a: Job = job_system.create_dig_job(cell_a, cell_a, 10)  # высокий приоритет
	var job_b: Job = job_system.create_dig_job(cell_b, cell_b, 1)   # низкий приоритет

	# c.1: свободному гному выдаётся задача с более высоким приоритетом.
	var best: Job = job_system.get_available_job(0)
	var c1: bool = best == job_a

	# c.2: после назначения гному 0 он занят → get_available_job для него — null.
	var assigned: bool = job_system.assign_job(0, job_a)
	var c2: bool = assigned == true and job_system.get_available_job(0) == null

	# c.3: недостижимая задача (сплошной грунт, нет точки подхода) не выдаётся.
	var solid_world: TerrainWorld = TerrainWorld.new()
	get_root().add_child(solid_world)
	var js_solid: JobSystem = JobSystem.new()
	js_solid.terrain = solid_world
	get_root().add_child(js_solid)
	var job_unreach: Job = js_solid.create_dig_job(Vector3i(10, 2, 10), Vector3i(10, 2, 10))
	var c3: bool = job_unreach != null and job_unreach.reachable == false and js_solid.get_available_job(0) == null

	var ok: bool = c1 and c2 and c3
	if ok:
		_pass("JobSystem: get_available_job — по приоритету (выше первый), зантому гному null, недостижимая пропускается")
	else:
		_fail("JobSystem: get_available_job — по приоритету, зантому гному null, недостижимая пропускается",
			"c1(best == job_a) = %s, c2(assigned) = %s, get_available_job(0) после назначения = %s, c3(unreach reachable=false) = %s, get_available_job(0) на сплошном грунте = %s" % [
				str(c1), str(assigned),
				str(job_system.get_available_job(0) == null),
				str(job_unreach != null and job_unreach.reachable == false),
				str(js_solid.get_available_job(0) == null)])

	job_system.free()
	world.free()
	js_solid.free()
	solid_world.free()


# ------------------------------------------------------------------
# d. Разрушение: damage_cell + TerrainWorld.dig_cell
# ------------------------------------------------------------------
func _check_damage_and_dig_cell() -> void:
	# d.1: SOIL — 1 удар (hp == 1).
	var soil: VoxelData = VoxelData.new()
	soil.set_cell(1, 1, 1, VoxelData.VoxMaterial.SOIL)
	var soil_hp: int = soil.get_hp(Vector3i(1, 1, 1))
	var soil_destroyed: bool = soil.damage_cell(Vector3i(1, 1, 1), 1)
	var d1: bool = soil_hp == 1
	d1 = d1 and soil_destroyed == true
	d1 = d1 and soil.get_cell(1, 1, 1) == VoxelData.VoxMaterial.AIR

	# d.2: STONE — 3 удара (hp == 3), разрушается на третьем.
	var stone: VoxelData = VoxelData.new()
	stone.set_cell(2, 2, 2, VoxelData.VoxMaterial.STONE)
	var stone_hp: int = stone.get_hp(Vector3i(2, 2, 2))
	# 1-й и 2-й удары не уничтожают ячейку (возвращают false), 3-й — уничтожает (true).
	var s1: bool = stone.damage_cell(Vector3i(2, 2, 2), 1) == false  # hp 2, не разрушена
	var s2: bool = stone.damage_cell(Vector3i(2, 2, 2), 1) == false  # hp 1, не разрушена
	var s3: bool = stone.damage_cell(Vector3i(2, 2, 2), 1) == true   # hp 0 → разрушена
	var d2: bool = stone_hp == 3
	d2 = d2 and s1 and s2 and s3
	d2 = d2 and stone.get_cell(2, 2, 2) == VoxelData.VoxMaterial.AIR

	# d.3: TerrainWorld.dig_cell при разрушении → ячейка AIR + перестройка чанка + сигнал cell_removed.
	var world: TerrainWorld = TerrainWorld.new()
	get_root().add_child(world)
	var rebuild_before: int = world.rebuild_count
	var signal_state: Dictionary = {"received": false, "cell": Vector3i.ZERO, "material": -1}
	world.cell_removed.connect(func(cell: Vector3i, material: int):
		signal_state["received"] = true
		signal_state["cell"] = cell
		signal_state["material"] = material
	)
	var dig_cell: Vector3i = Vector3i(10, 2, 10)
	world.voxel.set_cell(dig_cell.x, dig_cell.y, dig_cell.z, VoxelData.VoxMaterial.SOIL)  # гарантируем SOIL
	var ok_dig: bool = world.dig_cell(dig_cell)
	var d3: bool = ok_dig == true
	d3 = d3 and world.voxel.get_cell(dig_cell.x, dig_cell.y, dig_cell.z) == VoxelData.VoxMaterial.AIR
	d3 = d3 and world.rebuild_count == rebuild_before + 1
	d3 = d3 and signal_state["received"] == true
	d3 = d3 and signal_state["cell"] == dig_cell
	d3 = d3 and signal_state["material"] == VoxelData.VoxMaterial.SOIL

	# d.4: dig_cell по AIR-ячейке — false (руина не Zerstörer пустоты).
	var d4: bool = world.dig_cell(dig_cell) == false

	var ok: bool = d1 and d2 and d3 and d4
	if ok:
		_pass("TerrainWorld/VoxelData: разрушение — SOIL 1 удар, STONE 3 удара (hp через get_hp); dig_cell → AIR + rebuild + cell_removed")
	else:
		_fail("TerrainWorld/VoxelData: разрушение — SOIL 1 удар, STONE 3 удара (hp через get_hp); dig_cell → AIR + rebuild + cell_removed",
			"d1(soil hp=%d, destroyed=%s, cell=AIR=%s) = %s; d2(stone hp=%d, s1=%s, s2=%s, s3=%s, cell=AIR=%s) = %s; d3(dig ok=%s, cell=AIR=%s, rebuild +1=%s, signal=%s/cell=%s/mat=%s) = %s; d4(dig AIR=false=%s) = %s" % [
				soil_hp, str(soil_destroyed), str(soil.get_cell(1,1,1) == VoxelData.VoxMaterial.AIR), str(d1),
				stone_hp, str(s1), str(s2), str(s3), str(stone.get_cell(2,2,2) == VoxelData.VoxMaterial.AIR), str(d2),
				str(ok_dig), str(world.voxel.get_cell(dig_cell.x, dig_cell.y, dig_cell.z) == VoxelData.VoxMaterial.AIR),
				str(world.rebuild_count == rebuild_before + 1), str(signal_state["received"]), str(signal_state["cell"]),
				str(signal_state["material"]), str(d3),
				str(world.dig_cell(dig_cell) == false), str(d4)])

	world.free()


# ------------------------------------------------------------------
# e. Полный цикл гнома: назначение → APPROACH+DIG → DONE → гном свободен
# ------------------------------------------------------------------
func _check_dwarf_full_cycle() -> void:
	var instance: Node = _instantiate_starter_scene()
	if instance == null:
		_fail("Гном: полный цикл копания (назначение → APPROACH+DIG → DONE → свободен)",
			"starter_map.tscn не инстанцировалась")
		return
	var world: TerrainWorld = instance.get_node("TerrainWorld") as TerrainWorld
	var job_system: JobSystem = instance.get_node("JobSystem") as JobSystem
	var dwarf: Dwarf = instance.get_node("Dwarf0") as Dwarf
	if world == null or job_system == null or dwarf == null:
		_fail("Гном: полный цикл копания", "узлы TerrainWorld/JobSystem/Dwarf0 не найдены в starter_map.tscn")
		instance.free()
		return

	var dig_cell: Vector3i = _find_soil_dig_cell(world)
	if dig_cell == TerrainWorld.NO_ACCESS_CELL:
		_fail("Гном: полный цикл копания", "не найдена ячейка грунта у периметра комнаты с точкой подхода")
		instance.free()
		return

	var harvested_before: int = int(world.harvested.get(VoxelData.VoxMaterial.SOIL, 0))
	var job: Job = job_system.create_dig_job(dig_cell, dig_cell)
	var job_assigned: bool = job != null and job.state != Job.JobState.NEW and job.assigned_dwarf_id == dwarf.dwarf_id

	var signal_box: Dictionary = {"fired": false}
	dwarf.job_complete.connect(func(_j: Job):
		signal_box["fired"] = true
	)

	var job_done: bool = false
	var ticks_used: int = 0
	for i in range(PHYSICS_TICKS_MAX):
		dwarf._physics_process(PHYSICS_DELTA)
		ticks_used += 1
		if job.state == Job.JobState.DONE:
			job_done = true
			break

	var all_cells_air: bool = world.voxel.get_cell(dig_cell.x, dig_cell.y, dig_cell.z) == VoxelData.VoxMaterial.AIR
	var harvested_after: int = int(world.harvested.get(VoxelData.VoxMaterial.SOIL, 0))
	var dwarf_free: bool = dwarf.active_job == null
	var job_complete_signal: bool = signal_box["fired"] as bool
	var ok: bool = job_assigned and job_done and all_cells_air and dwarf_free \
		and harvested_after > harvested_before and job_complete_signal

	if ok:
		_pass("Гном: полный цикл копания — назначение, APPROACH+DIG, все work_cells AIR, job DONE, гном свободен, harvested +1 (%d тиков)" % [ticks_used])
	else:
		_fail("Гном: полный цикл копания (назначение → APPROACH+DIG → DONE → гном свободен; harvested увеличен)",
			"dig_cell = %s, job_assigned = %s, job_done = %s, all_cells_air = %s, dwarf_free = %s, harvested %d → %d, job_complete_signal = %s, ticks = %d, dwarf.action = %d" % [
				str(dig_cell), str(job_assigned), str(job_done), str(all_cells_air), str(dwarf_free),
				harvested_before, harvested_after, str(job_complete_signal), ticks_used, int(dwarf.current_action)])

	instance.free()


# ------------------------------------------------------------------
# f. DigMarker.mark_cell через API (без клика)
# ------------------------------------------------------------------
func _check_dig_mark_cell() -> void:
	var instance: Node = _instantiate_starter_scene()
	if instance == null:
		_fail("DigMarker: mark_cell создаёт пометку и задачу (через API)", "starter_map.tscn не инстанцировалась")
		return
	var marker: DigMarker = instance.get_node("DigMarker") as DigMarker
	var world: TerrainWorld = instance.get_node("TerrainWorld") as TerrainWorld
	if marker == null or world == null:
		_fail("DigMarker: mark_cell создаёт пометку и задачу (через API)", "DigMarker или TerrainWorld не найдены")
		instance.free()
		return

	var dig_cell: Vector3i = _find_soil_dig_cell(world)
	if dig_cell == TerrainWorld.NO_ACCESS_CELL:
		_fail("DigMarker: mark_cell создаёт пометку и задачу (через API)", "не найдена ячейка грунта у периметра комнаты")
		instance.free()
		return

	var signal_state: Dictionary = {"received": false}
	marker.mark_placed.connect(func(_amin: Vector3i, _amax: Vector3i):
		signal_state["received"] = true
	)
	var ok: bool = marker.mark_cell(dig_cell)
	ok = ok and marker._marked == true
	ok = ok and marker._job != null
	ok = ok and signal_state["received"] == true

	if ok:
		_pass("DigMarker: mark_cell(%s) через API — пометка поставлена, задача Dig создана, сигнал mark_placed издан" % [str(dig_cell)])
	else:
		_fail("DigMarker: mark_cell создаёт пометку и задачу (через API, без клика)",
			"mark_cell = %s, _marked = %s, _job = %s, mark_placed signal = %s" % [str(ok), str(marker._marked), str(marker._job != null), str(signal_state["received"])])

	instance.free()


# ------------------------------------------------------------------
# g. Регресс набора тестов
# ------------------------------------------------------------------
func _check_test_files_regress() -> void:
	var terrain_exists: bool = FileAccess.file_exists(DIR_TEST_SCRIPTS + "/test_terrain.gd")
	var characters_exists: bool = FileAccess.file_exists(DIR_TEST_SCRIPTS + "/test_characters.gd")
	var ok: bool = terrain_exists and characters_exists
	if ok:
		_pass("Регресс набора тестов: test_characters.gd и test_terrain.gd на месте в test_scripts/")
	else:
		_fail("Регресс набора тестов: test_characters.gd и test_terrain.gd на месте в test_scripts/",
			"test_terrain.gd = %s, test_characters.gd = %s" % [str(terrain_exists), str(characters_exists)])
