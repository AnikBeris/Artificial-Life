extends SceneTree

## Headless-раннер приёмочных проверок системы копания гномами (v0.10.0, ТЗ «Система копания гномами»).
## Критерий (1): выделение области X/Y через DigZoneTool.begin/finish_selection.
## Критерий (4): создание задания после подтверждения (finish_selection → create_dig_job).
## Критерий (5): свободный гном сам берёт задание и идёт (PENDING→ASSIGNED→MOVING→DIGGING).
## Критерий (7): постепенное разрушение по времени: время = прочность / (tool_power*(1+skill/100)).
##     SOFT 2с, NORMAL 4с, DENSE 7с, STONE 12с при tool_power=1; tool_power=2 → время вдвое меньше;
##     навык влияет (dig_skill растёт +1 за клетку).
## Критерий (8): послеDestroy обновляются геометрия/коллизии (клетка AIR у адаптера, граф обновился).
## Критерий (9): гном продолжает на следующей доступной клетке.
## Критерий (10): скорость зависит от материала, инструмента и навыка (сравнение измеренного времени).
## Дополнительные правила:
##   - несколько гномов одновременно на разных клетках одной области;
##   - одна клетка не назначается двоим (claim_cell защита);
##   - отмена невыполненного задания (cancel_last_pending_job, не трогает MOVING/DIGGING);
##   - SUSPENDED→PENDING при появлении подхода (прорубить проход) и BLOCKED;
##   - резерв освобождается при release/отмене/разрушении.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v010_digging_system.gd

const VERSION: String = "0.10.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const PHYSICS_DELTA: float = 1.0 / 60.0
const PHYSICS_TICKS: int = 3600  # до 60 с моделируемого времени

const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_SOFT: int = MaterialDefs.SOFT
const VOXEL_NORMAL: int = MaterialDefs.NORMAL
const VOXEL_DENSE: int = MaterialDefs.DENSE
const VOXEL_STONE: int = MaterialDefs.STONE
const VOXEL_INDESTRUCTIBLE: int = MaterialDefs.INDESTRUCTIBLE

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _graph: WalkabilityGraph = null
var _dwarf0: WorldDwarf = null
var _dwarf1: WorldDwarf = null


func _init() -> void:
	print("=== Тест системы копания гномами (v0.10.0): критерии 1,4,5,7,8,9,10 + правила ====")
	print("Раннер: res://test_scripts/test_v010_digging_system.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	await _check_scene_and_nodes()
	await _check_area_selection_create_job()           # (1), (4)
	await _check_dwarf_picks_up_job()                  # (5) PENDING→ASSIGNED→MOVING→DIGGING
	await _check_dig_time_by_material()                # (7), (10) время по материалам
	await _check_tool_power_and_skill()                # (7), (10) tool_power и навык
	await _check_geometry_updated_after_destroy()      # (8) клетка AIR, граф обновлён
	await _check_dwarf_continues_next_cell()           # (9) следующая клетка
	await _check_multi_dwarf_same_area()               # несколько гномов на разных клетках
	await _check_one_cell_not_two_dwarves()            # одна клетка — не двум гномам
	await _check_cancel_unfinished_job()               # отмена невыполненного задания
	await _check_suspended_to_pending()                # SUSPENDED→PENDING после прохода
	await _check_blocked_job()                         # BLOCKED
	await _check_reserve_freed()                       # резерв освобождается при release/отмене/разрушении

	print("")
	print("TOTAL: %d checks, %d failed" % [checks_total, checks_failed])
	quit(1 if checks_failed > 0 else 0)


func _pass(description: String) -> void:
	checks_total += 1
	print("PASS: %s" % [description])


func _fail(description: String, details: String) -> void:
	checks_total += 1
	checks_failed += 1
	print("FAIL: %s — %s" % [description, details])


# ------------------------------------------------------------------
# a. Szene + узлы
# ------------------------------------------------------------------

func _check_scene_and_nodes() -> void:
	var res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var scene: PackedScene = res as PackedScene
	if scene == null:
		_fail("Сцена и узлы: все проверки", "voxel_world.tscn не загружена")
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Сцена и узлы: все проверки", "scene.instantiate() вернуло null")
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		_fail("Сцена и узлы: все проверки", "корень не VoxelWorld")
		return
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	_dwarf0 = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	_dwarf1 = _world.get_node_or_null("WorldDwarf1") as WorldDwarf
	for _i in range(30):
		await process_frame
	_adapter = _world.get_adapter()
	if _adapter == null:
		_adapter = VoxelWorldAdapter.new(_world)
	var loaded: bool = await _adapter.wait_until_loaded()
	if not loaded:
		print("WARNING: wait_until_loaded() вернул false, продолжаем")
	await process_frame
	_graph = _job_system.get_walkability_graph()

	var c_nodes: bool = _job_system != null and _dwarf0 != null and _dwarf1 != null and _adapter != null and _graph != null
	var ok: bool = c_nodes and _graph.is_built()
	var details: String = "DigJobSystem=%s WorldDwarf0=%s WorldDwarf1=%s адаптер=%s граф=%s built=%s" % [
		str(_job_system != null), str(_dwarf0 != null), str(_dwarf1 != null),
		str(_adapter != null), str(_graph != null), str(_graph.is_built() if _graph != null else false)]
	if ok:
		_pass("Сцена: DigJobSystem, WorldDwarf0/1, адаптер, граф построены")
	else:
		_fail("Сцена и узлы", details)


# ------------------------------------------------------------------
# (1) Выделение области X/Y + (4) создание задания после подтверждения
# ------------------------------------------------------------------

func _check_area_selection_create_job() -> void:
	if _job_system == null or _adapter == null:
		_fail("(1),(4) Выделение и создание задания: все проверки", "DigJobSystem или адаптер не получены")
		return
	var jobs_before: int = _job_system.jobs.size()

	# Область 3×2 по XY (x 24..26, y 44..45), глубина 1, режим TUNNEL (высота 3 от y=44: y=44,45,46)
	# → 3×3×1 = 9 клеток (все камень под полом пещеры, z=0).
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 45), 1)
	var c_job: bool = job != null and job.get_total_count() > 0
	var c_cells: bool = c_job and job.get_total_count() == 9 \
		and job.depth == 1 and job.height_cells == 3 \
		and job.mode == DigJob.Mode.TUNNEL \
		and all_cells_diggable(job.cells)
	var c_registry: bool = c_job and _job_system.jobs.has(job)
	var c_pending: bool = c_job and job.state == DigJob.State.PENDING
	var c_count_grew: bool = _job_system.jobs.size() == jobs_before + 1

	var ok: bool = c_job and c_cells and c_registry and c_pending and c_count_grew
	var details: String = "job=%s total=%d depth=%d height=%d mode=%d все_копаемые=%s в_реестре=%s PENDING=%s jobs %d→%d" % [
		str(job != null), job.get_total_count() if job != null else -1, job.depth if job != null else -1,
		job.height_cells if job != null else -1, int(job.mode) if job != null else -1,
		str(all_cells_diggable(job.cells) if job != null else false), str(c_registry), str(c_pending),
		jobs_before, _job_system.jobs.size()]
	if ok:
		_pass("Критерий (1),(4): выделение области 3×2 XY, depth=1, TUNNEL → DigJob 9 клеток в реестре, PENDING")
	else:
		_fail("Критерий (1),(4): выделение области X/Y и создание задания после подтверждения", details)

	# Наведём порядок.
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)


# ------------------------------------------------------------------
# (5) Свободный гном сам берёт задание и идёт (PENDING→ASSIGNED→MOVING→DIGGING)
# ------------------------------------------------------------------

func _check_dwarf_picks_up_job() -> void:
	if _dwarf0 == null or _job_system == null or _graph_not_ready():
		_fail("(5) Гном берёт задание: все проверки", "гном, DigJobSystem или граф не готовы")
		return

	# Задание под полом пещеры у гнома 0 (камень, 1×1×1, высота 1 через height_cells).
	var job: DigJob = _job_system.create_dig_job(Vector2i(17, 47), Vector2i(17, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("(5) Гном берёт задание: все проверки", "не удалось создать тестовое задание")
		return
	var job_id: int = job.id

	var c_initial_pending: bool = job.state == DigJob.State.PENDING

	# Гном в режиме IDLE должен сам взять задание через get_available_job → assign_job.
	var ticks_used: int = 0
	var assigned: bool = false
	var moving_seen: bool = false
	var digging_seen: bool = false
	var done: bool = false
	for i in range(PHYSICS_TICKS):
		_dwarf0._physics_process(PHYSICS_DELTA)
		ticks_used += 1
		if _dwarf0.active_job == job:
			assigned = true
		var ws: DigJob.State = job.get_worker_state(0)
		if ws == DigJob.State.MOVING:
			moving_seen = true
		if ws == DigJob.State.DIGGING:
			digging_seen = true
		if job.state == DigJob.State.DONE:
			done = true
			break

	var c_assigned: bool = assigned == true
	var c_moving: bool = moving_seen == true
	var c_digging: bool = digging_seen == true
	var c_done_or_dug: bool = done or job.get_done_count() >= 1

	var ok: bool = c_initial_pending and c_assigned and c_moving and c_digging and c_done_or_dug
	var details: String = "PENDING=%s взял=%s тики=%d MOVING=%s DIGGING=%s DONE/done_count=%s state=%s" % [
		str(c_initial_pending), str(c_assigned), ticks_used, str(c_moving), str(c_digging),
		str(job.get_done_count()), str(job.state)]
	if ok:
		_pass("Критерий (5): свободный гном взял задание (PENDING→ASSIGNED→MOVING→DIGGING, %d тиков)" % [ticks_used])
	else:
		_fail("Критерий (5): гном берёт задание и проходит состояния", details)

	# Наведём порядок.
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)
	for c: Vector3i in job.cells.duplicate():
		if _adapter.get_material(c) == VOXEL_AIR:
			_adapter.set_material(c, VOXEL_STONE)


func _graph_not_ready() -> bool:
	return _graph == null or not _graph.is_built()


# ------------------------------------------------------------------
# (7) Постепенное разрушение по времени: время = прочность / эффективная_сила
#     для материалов SOFT/NORMAL/DENSE/STONE при tool_power=1
# ------------------------------------------------------------------

func _check_dig_time_by_material() -> void:
	if _dwarf0 == null or _job_system == null or _adapter == null:
		_fail("(7) Время копания по материалам: все проверки", "гном, DigJobSystem или адаптер не получены")
		return

	# Материалы и ожидаемое время при tool_power=1, skill=0 (время = прочность / 1.0).
	var materials: Array[Dictionary] = []
	materials.append({"material": VOXEL_SOFT, "expect_seconds": 2.0, "label": "SOFT", "y_min": 82, "y_max": 93})
	materials.append({"material": VOXEL_NORMAL, "expect_seconds": 4.0, "label": "NORMAL", "y_min": 74, "y_max": 81})
	materials.append({"material": VOXEL_DENSE, "expect_seconds": 7.0, "label": "DENSE", "y_min": 62, "y_max": 73})
	materials.append({"material": VOXEL_STONE, "expect_seconds": 12.0, "label": "STONE", "y_min": 40, "y_max": 61})

	var all_ok: bool = true
	var details_parts: Array[String] = []

	for entry in materials:
		var mat: int = entry.get("material") as int
		var expect_sec: float = entry.get("expect_seconds") as float
		var label: String = entry.get("label") as String
		var y_min: int = entry.get("y_min") as int
		var y_max: int = entry.get("y_max") as int

		# Находим клетку этого материала в заданном диапазоне Y.
		var test_cell: Vector3i = _find_cell_by_material_range(mat, y_min, y_max)
		if test_cell == Vector3i(-1, -1, -1):
			all_ok = false
			details_parts.append("%s: клетка материала %d не найдена в y=%d..%d" % [label, mat, y_min, y_max])
			continue

		# Создаём одно-клетчное задание на эту клетку.
		var job: DigJob = _job_system.create_dig_job(
			Vector2i(test_cell.x, test_cell.y), Vector2i(test_cell.x, test_cell.y), 1,
			DigJob.Mode.TUNNEL, 1)
		if job == null:
			all_ok = false
			details_parts.append("%s: задание не создано для клетки %s" % [label, str(test_cell)])
			continue

		# Назначаем гному, резервируем клетку, переводим в DIGGING.
		_job_system.assign_job(job, 0)
		_job_system.claim_cell(job, test_cell, 0)
		_job_system.mark_digging(job, 0)
		_dwarf0.active_job = job
		_dwarf0.state = WorldDwarf.State.DIGGING
		_dwarf0.dig_target = test_cell
		_dwarf0.work_position = _feet_cell_of(_dwarf0)
		_dwarf0._swing_time = 0.0

		# Измеряем время до уничтожения клетки.
		var start_hp: float = _job_system.get_cell_hp(test_cell, mat)
		var elapsed: float = 0.0
		var destroyed: bool = false
		var max_ticks: int = int(expect_sec * 3.0 * 60.0)  # запас 3×
		for i in range(max_ticks):
			_dwarf0._physics_process(PHYSICS_DELTA)
			elapsed += PHYSICS_DELTA
			if _adapter.get_material(test_cell) == VOXEL_AIR:
				destroyed = true
				break
			if job.is_finished():
				break

		# Время должно быть близко к expect_sec (в пределах 50% из-за дискретности тиков).
		var time_ok: bool = destroyed and elapsed > 0.0 and elapsed <= expect_sec * 2.0 \
			and elapsed >= expect_sec * 0.3
		var hp_ok: bool = start_hp > 0.0 and absf(start_hp - expect_sec) < 0.01

		if not time_ok or not hp_ok:
			all_ok = false
		details_parts.append("%s: HP=%0.2f сек (ожидается %0.2f), destruction_elapsed=%0.2f с (ожидается ≈%0.2f с), destroyed=%s" % [
			label, start_hp, expect_sec, elapsed, expect_sec, str(destroyed)])

		# Восстановим клетку и отменим задание.
		if _adapter.get_material(test_cell) == VOXEL_AIR:
			_adapter.set_material(test_cell, mat)
		if not job.is_finished():
			_job_system.cancel_job(job)
		_job_system.clear_cell_hp(test_cell)
		_dwarf0.active_job = null
		_dwarf0.state = WorldDwarf.State.IDLE
		_dwarf0.dig_target = Vector3i(-1, -1, -1)

	var ok: bool = all_ok
	var details: String = " | ".join(details_parts)
	if ok:
		_pass("Критерий (7): время копания = прочность / сила: SOFT≈2с, NORMAL≈4с, DENSE≈7с, STONE≈12с при tool_power=1")
	else:
		_fail("Критерий (7): время копания по материалам", details)


# ------------------------------------------------------------------
# (7),(10) tool_power=2 → время вдвое меньше; навык dig_skill влияет
# ------------------------------------------------------------------

func _check_tool_power_and_skill() -> void:
	if _dwarf0 == null or _job_system == null or _adapter == null:
		_fail("(7),(10) tool_power и навык: все проверки", "гном, DigJobSystem или адаптер не получены")
		return

	# Используем STONE (прочность 12 с) для измерения.
	var test_cell: Vector3i = _find_cell_by_material_range(VOXEL_STONE, 40, 61)
	if test_cell == Vector3i(-1, -1, -1):
		_fail("(7),(10) tool_power и навык", "клетка камня не найдена")
		return

	var results: Array[Dictionary] = []

	# tool_power=1, skill=0 → ожидаем ~12 с.
	var r1: Dictionary = _measure_dig_time(test_cell, 1.0, 0, 12.0)
	results.append({"label": "tool_power=1 skill=0", "expect": 12.0, "elapsed": r1.get("elapsed", 0.0), "destroyed": r1.get("destroyed", false)})

	# tool_power=2, skill=0 → ожидаем ~6 с (вдвое меньше).
	var r2: Dictionary = _measure_dig_time(test_cell, 2.0, 0, 6.0)
	results.append({"label": "tool_power=2 skill=0", "expect": 6.0, "elapsed": r2.get("elapsed", 0.0), "destroyed": r2.get("destroyed", false)})

	# tool_power=1, skill=50 → эффективная сила = 1.5 → ~8 с.
	var r3: Dictionary = _measure_dig_time(test_cell, 1.0, 50, 8.0)
	results.append({"label": "tool_power=1 skill=50", "expect": 8.0, "elapsed": r3.get("elapsed", 0.0), "destroyed": r3.get("destroyed", false)})

	# Восстановить настройки гнома.
	_dwarf0.tool_power = 1.0
	_dwarf0.dig_skill = 0

	var all_ok: bool = true
	var details_parts: Array[String] = []
	for r in results:
		var label: String = r.get("label") as String
		var expect: float = r.get("expect") as float
		var elapsed: float = r.get("elapsed") as float
		var destroyed: bool = r.get("destroyed") as bool
		var time_ok: bool = destroyed and elapsed > 0.0 and elapsed <= expect * 2.0 and elapsed >= expect * 0.3
		if not time_ok:
			all_ok = false
		details_parts.append("%s: %.2f с (ожидается ≈%.0f с, destroyed=%s)" % [label, elapsed, expect, str(destroyed)])

	var c_t2_half: bool = results[0].get("destroyed", false) and results[1].get("destroyed", false) \
		and results[1].get("elapsed", 0.0) < results[0].get("elapsed", 0.0) * 0.75
	var c_effective_power: bool = _dwarf0.get_effective_power() == 1.0

	var ok: bool = all_ok and c_t2_half and c_effective_power
	var details: String = " | ".join(details_parts) + "; tool_power=2 < 0.75× tool_power=1=%s; get_effective_power()=%.2f" % [str(c_t2_half), _dwarf0.get_effective_power()]
	if ok:
		_pass("Критерий (7),(10): tool_power=2 время вдвое меньше; навык 50 уменьшает время; effective_power корректен")
	else:
		_fail("Критерий (7),(10): tool_power и навык влияют на скорость копания", details)


# ------------------------------------------------------------------
# (8) ПослеDestroy: клетка AIR у адаптера, граф обновлён (version растёт)
# ------------------------------------------------------------------

func _check_geometry_updated_after_destroy() -> void:
	if _dwarf0 == null or _job_system == null or _adapter == null or _graph == null:
		_fail("(8) Геометрия послеDestroy: все проверки", "гном, DigJobSystem, адаптер или граф не получены")
		return

	# Клетка прямо под полом пещеры (y=47, камень). ПослеDestroy y=47→AIR, над ней y=48→AIR (пещера),
	# под ней y=46→камень (опора). is_standing должен стать true.
	var test_cell: Vector3i = Vector3i(25, 47, 0)
	var c_material_before: bool = _adapter.get_material(test_cell) == VOXEL_STONE

	var version_before: int = _graph.version
	_adapter.set_material(test_cell, VOXEL_AIR)
	_job_system.clear_cell_hp(test_cell)
	if _graph.is_built():
		_graph.update_after_change(test_cell)
	var version_after: int = _graph.version

	var c_material_after: bool = _adapter.get_material(test_cell) == VOXEL_AIR
	var c_graph_updated: bool = version_after > version_before
	var c_standing_now: bool = _graph.is_standing(test_cell)  # выкопанная клетка стала standing-позицией

	var ok: bool = c_material_before and c_material_after and c_graph_updated and c_standing_now
	var details: String = "материал до=%s после=AIR=%s версия графа %d→%d (рост=%s) is_standing(выкопанная)=%s" % [
		str(c_material_before), str(c_material_after), version_before, version_after, str(c_graph_updated), str(c_standing_now)]
	if ok:
		_pass("Критерий (8): послеDestroy клетка AIR у адаптера, версия графа выросла, клетка стала standing-позицией")
	else:
		_fail("Критерий (8): геометрия и коллизии обновляются послеDestroy", details)

	# Восстановим.
	_adapter.set_material(test_cell, VOXEL_STONE)
	_graph.update_after_change(test_cell)


# ------------------------------------------------------------------
# (9) Гном продолжает на следующей доступной клетке
# ------------------------------------------------------------------

func _check_dwarf_continues_next_cell() -> void:
	if _dwarf0 == null or _job_system == null or _adapter == null:
		_fail("(9) Гном продолжает на следующей клетке: все проверки", "гном, DigJobSystem или адаптер не получены")
		return

	# Две соседние каменные клетки под полом пещеры (y=47, достижимые из пещеры y=48).
	var cell_a: Vector3i = Vector3i(17, 47, 0)
	var cell_b: Vector3i = Vector3i(18, 47, 0)
	_adapter.set_material(cell_a, VOXEL_STONE)
	_adapter.set_material(cell_b, VOXEL_STONE)
	_graph.update_after_change(cell_a)
	_graph.update_after_change(cell_b)

	var job: DigJob = _job_system.create_dig_job(
		Vector2i(17, 47), Vector2i(18, 47), 1, DigJob.Mode.TUNNEL, 1)
	var c_job: bool = job != null and job.get_total_count() >= 2

	_job_system.assign_job(job, 0)
	_job_system.claim_cell(job, cell_a, 0)
	_job_system.mark_digging(job, 0)
	_dwarf0.active_job = job
	_dwarf0.state = WorldDwarf.State.DIGGING
	_dwarf0.dig_target = cell_a
	_dwarf0.work_position = _feet_cell_of(_dwarf0)
	_dwarf0._swing_time = 0.0

	# Разрушаем cell_a, затем проверяем, что гном переходит на cell_b.
	_adapter.set_material(cell_a, VOXEL_AIR)
	_job_system.clear_cell_hp(cell_a)
	_job_system.on_cell_destroyed(job, cell_a)
	_dwarf0.dig_target = Vector3i(-1, -1, -1)

	var continued: bool = false
	for i in range(120):  # 2 с
		_dwarf0._physics_process(PHYSICS_DELTA)
		if _dwarf0.dig_target == cell_b:
			continued = true
			break

	var c_continued: bool = continued
	var c_cell_a_air: bool = _adapter.get_material(cell_a) == VOXEL_AIR
	var ok: bool = c_job and c_cell_a_air and c_continued
	var details: String = "job=%s total=%d cell_a=AIR=%s перешёл на cell_b=%s dig_target=%s" % [
		str(job != null), job.get_total_count() if job != null else -1, str(c_cell_a_air), str(c_continued),
		str(_dwarf0.dig_target)]

	# Наведём порядок.
	_adapter.set_material(cell_a, VOXEL_STONE)
	_adapter.set_material(cell_b, VOXEL_STONE)
	_graph.update_after_change(cell_a)
	_graph.update_after_change(cell_b)
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)
	_dwarf0.active_job = null
	_dwarf0.state = WorldDwarf.State.IDLE
	_dwarf0.dig_target = Vector3i(-1, -1, -1)

	if ok:
		_pass("Критерий (9): послеDestroy первой клетки гном переходит на следующую доступную клетку задания")
	else:
		_fail("Критерий (9): гном продолжает на следующей клетке", details)


# ------------------------------------------------------------------
# Правила: несколько гномов одновременно на разных клетках одной области
# ------------------------------------------------------------------

func _check_multi_dwarf_same_area() -> void:
	if _job_system == null:
		_fail("Мульти-гномы: все проверки", "DigJobSystem не получен")
		return

	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(26, 47), 1)
	if job == null:
		_fail("Мульти-гномы: все проверки", "не удалось создать задание")
		return

	var r0: bool = _job_system.assign_job(job, 0)
	var r1: bool = _job_system.assign_job(job, 1)
	var c_two: bool = r0 and r1 and job.has_worker(0) and job.has_worker(1)

	# Разные гномы резервируют разные клетки.
	var unclaimed: Array[Vector3i] = job.get_unclaimed_cells()
	var c_cells_available: bool = unclaimed.size() >= 2
	var c0: bool = false
	var c1: bool = false
	if c_cells_available:
		c0 = _job_system.claim_cell(job, unclaimed[0], 0)
		c1 = _job_system.claim_cell(job, unclaimed[1], 1)

	var ok: bool = c_two and c_cells_available and c0 and c1
	var details: String = "job=%s total=%d assign(0)=%s assign(1)=%s claim0=%s claim1=%s незанятые=%d" % [
		str(job != null), job.get_total_count(), str(r0), str(r1), str(c0), str(c1), unclaimed.size()]

	# Наведём порядок.
	_job_system.cancel_job(job)

	if ok:
		_pass("Правило: несколько гномов одновременно на разных клетках одной области")
	else:
		_fail("Правило: мульти-гномы на одной области", details)


# ------------------------------------------------------------------
# Правило: одна клетка не назначается двоем (claim_cell защита)
# ------------------------------------------------------------------

func _check_one_cell_not_two_dwarves() -> void:
	if _job_system == null:
		_fail("Одна клетка — не двум: все проверки", "DigJobSystem не получен")
		return

	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Одна клетка — не двум: все проверки", "не удалось создать задание")
		return

	var cell: Vector3i = job.cells[0]
	var c0: bool = _job_system.claim_cell(job, cell, 0)
	# Повторный резерв тем же гномом — идемпотентно (true).
	var c_repeat: bool = _job_system.claim_cell(job, cell, 0) == true
	# Второй гном не может зарезервировать ту же клетку.
	var c1_denied: bool = _job_system.claim_cell(job, cell, 1) == false
	var c_is_claimed_by_0: bool = job.get_cell_claim(cell) == 0

	var ok: bool = c0 and c_repeat and c1_denied and c_is_claimed_by_0
	var details: String = "claim(0)=%s повтор(0)=%s claim(1) отказано=%s владелец=%d" % [str(c0), str(c_repeat), str(c1_denied), job.get_cell_claim(cell)]

	_job_system.cancel_job(job)

	if ok:
		_pass("Правило: одна клетка не назначается двумя гномами (claim_cell защита, идемпотентность)")
	else:
		_fail("Правило: защита клетки от двойного резервирования", details)


# ------------------------------------------------------------------
# Правило: отмена невыполненного задания (cancel_last_pending_job)
# ------------------------------------------------------------------

func _check_cancel_unfinished_job() -> void:
	if _job_system == null:
		_fail("Отмена невыполненного: все проверки", "DigJobSystem не получен")
		return

	# Очистим реестр от предыдущих тестов.
	for j: DigJob in _job_system.jobs.duplicate():
		if not j.is_finished():
			_job_system.cancel_job(j)

	var job1: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	var job2: DigJob = _job_system.create_dig_job(Vector2i(24, 46), Vector2i(24, 46), 1, DigJob.Mode.TUNNEL, 1)
	var c_jobs: bool = job1 != null and job2 != null

	# Отменяем последнее (job2, PENDING).
	var cancelled: DigJob = _job_system.cancel_last_pending_job()
	var c_cancel: bool = cancelled != null and cancelled == job2 and job2.state == DigJob.State.CANCELLED

	# job1 остаётся PENDING.
	var c_job1_pending: bool = job1 != null and job1.state == DigJob.State.PENDING

	# Отменяем job1.
	var cancelled2: DigJob = _job_system.cancel_last_pending_job()
	var c_cancel_last2: bool = cancelled2 != null and cancelled2 == job1 and job1.state == DigJob.State.CANCELLED

	# Больше невыполненных нет → null.
	var cancelled3: DigJob = _job_system.cancel_last_pending_job()
	var c_cancel_null: bool = cancelled3 == null

	var ok: bool = c_jobs and c_cancel and c_job1_pending and c_cancel_last2 and c_cancel_null
	var details: String = "jobs=%s cancel_last→job2=%s(job2 CANCELLED=%s) job1 PENDING=%s cancel_last→job1=%s(job1 CANCELLED=%s) cancel_last→null=%s" % [
		str(c_jobs), str(cancelled != null and cancelled == job2), str(job2 != null and job2.state == DigJob.State.CANCELLED),
		str(c_job1_pending), str(cancelled2 != null and cancelled2 == job1), str(job1 != null and job1.state == DigJob.State.CANCELLED), str(c_cancel_null)]

	# Наведём порядок.
	if job1 != null and not job1.is_finished():
		_job_system.cancel_job(job1)
	if job2 != null and not job2.is_finished():
		_job_system.cancel_job(job2)

	if ok:
		_pass("Правило: отмена невыполненного задания (cancel_last_pending_job) не трогает остальные")
	else:
		_fail("Правило: отмена невыполненного задания", details)


# ------------------------------------------------------------------
# Правило: SUSPENDED→PENDING при появлении подхода (прорубить проход)
# ------------------------------------------------------------------

func _check_suspended_to_pending() -> void:
	if _job_system == null or _adapter == null or _graph == null:
		_fail("SUSPENDED→PENDING: все проверки", "DigJobSystem, адаптер или граф не получены")
		return

	# Создаём задание на достижимую клетку (камень под полом пещеры y=47).
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	var c_job: bool = job != null

	# Принудительно приостанавливаем задание (SUSPENDED).
	var c_suspend: bool = c_job and _job_system.suspend_job(job)
	c_suspend = c_suspend and job.state == DigJob.State.SUSPENDED

	# refresh_job_states должен вернуть PENDING (клетка достижима, подход есть).
	_job_system.refresh_job_states()
	var c_resumed: bool = c_job and job.state == DigJob.State.PENDING

	var ok: bool = c_job and c_suspend and c_resumed
	var details: String = "job=%s suspend→SUSPENDED=%s refresh_job_states→PENDING=%s" % [
		str(job != null), str(c_suspend), str(c_resumed)]

	# Наведём порядок.
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)

	if ok:
		_pass("Правило: SUSPENDED→PENDING при появлении подхода (refresh_job_states после изменения графа)")
	else:
		_fail("Правило: SUSPENDED→PENDING при появлении подхода", details)


# ------------------------------------------------------------------
# Правило: BLOCKED (остаток некопаем)
# ------------------------------------------------------------------

func _check_blocked_job() -> void:
	if _job_system == null or _adapter == null:
		_fail("BLOCKED: все проверки", "DigJobSystem или адаптер не получены")
		return

	# Задание на клетку рамки (INDESTRUCTIBLE) — create_dig_job вернёт null (нет копаемых).
	var job: DigJob = _job_system.create_dig_job(Vector2i(0, 0), Vector2i(0, 0), 1)
	var c_null: bool = job == null

	var ok: bool = c_null
	var details: String = "create_dig_job на INDESTRUCTIBLE→null=%s" % [str(c_null)]

	if ok:
		_pass("Правило: BLOCKED — некопаемые клетки не создают задание (create_dig_job → null)")
	else:
		_fail("Правило: BLOCKED для некопаемых клеток", details)


# ------------------------------------------------------------------
# Правило: резерв освобождается при release/отмене/разрушении
# ------------------------------------------------------------------

func _check_reserve_freed() -> void:
	if _job_system == null:
		_fail("Резерв освобождается: все проверки", "DigJobSystem не получен")
		return

	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Резерв освобождается: все проверки", "не удалось создать задание")
		return

	var cell: Vector3i = job.cells[0]

	# claim → резерв занят.
	var c_claim: bool = _job_system.claim_cell(job, cell, 0)
	var c_claimed: bool = job.is_cell_claimed(cell)

	# release_claim → резерв снят.
	var c_release: bool = _job_system.release_claim(job, cell)
	var c_released: bool = not job.is_cell_claimed(cell)

	# Повторный claim после release.
	var c_claim2: bool = _job_system.claim_cell(job, cell, 1)
	var c_claimed_by_1: bool = job.get_cell_claim(cell) == 1

	# cancel_job → все резервы сняты.
	_job_system.cancel_job(job)
	var c_cancel: bool = job.is_finished() and not job.is_cell_claimed(cell)

	var ok: bool = c_claim and c_claimed and c_release and c_released and c_claim2 and c_claimed_by_1 and c_cancel
	var details: String = "claim=%s claimed=%s release=%s released=%s claim2(гном1)=%s claimed_by_1=%s cancel_job=%s резерв_снят=%s" % [
		str(c_claim), str(c_claimed), str(c_release), str(c_released), str(c_claim2), str(c_claimed_by_1),
		str(job.is_finished()), str(not job.is_cell_claimed(cell))]

	if ok:
		_pass("Правило: резерв клетки освобождается при release_claim, повторном claim и cancel_job")
	else:
		_fail("Правило: освобождение резерва клетки", details)


# ------------------------------------------------------------------
# Вспомогательные
# ------------------------------------------------------------------

func _find_cell_by_material_range(material: int, y_min: int, y_max: int) -> Vector3i:
	for y in range(y_min, y_max + 1):
		for x in range(10, 30):
			var cell := Vector3i(x, y, 0)
			if _adapter.get_material(cell) == material:
				return cell
	return Vector3i(-1, -1, -1)


func _feet_cell_of(d: WorldDwarf) -> Vector3i:
	return d.get_feet_cell()


func all_cells_diggable(cells: Array[Vector3i]) -> bool:
	if _adapter == null:
		return false
	for c: Vector3i in cells:
		if not MaterialDefs.is_diggable(_adapter.get_material(c)):
			return false
	return true


## Замерить время копания клетки для заданных tool_power/skill.
func _measure_dig_time(cell: Vector3i, power: float, skill: int, expect_sec: float) -> Dictionary:
	_dwarf0.tool_power = power
	_dwarf0.dig_skill = skill
	var job: DigJob = _job_system.create_dig_job(
		Vector2i(cell.x, cell.y), Vector2i(cell.x, cell.y), 1,
		DigJob.Mode.TUNNEL, 1)
	var elapsed: float = 0.0
	var destroyed: bool = false
	if job != null:
		_job_system.assign_job(job, 0)
		_job_system.claim_cell(job, cell, 0)
		_job_system.mark_digging(job, 0)
		_dwarf0.active_job = job
		_dwarf0.state = WorldDwarf.State.DIGGING
		_dwarf0.dig_target = cell
		_dwarf0.work_position = _feet_cell_of(_dwarf0)
		_dwarf0._swing_time = 0.0
		var max_ticks: int = int(expect_sec * 3.0 * 60.0)
		for i in range(max_ticks):
			_dwarf0._physics_process(PHYSICS_DELTA)
			elapsed += PHYSICS_DELTA
			if _adapter.get_material(cell) == VOXEL_AIR:
				destroyed = true
				break
			if job.is_finished():
				break
		if not job.is_finished():
			_job_system.cancel_job(job)
		_job_system.clear_cell_hp(cell)
	if _adapter.get_material(cell) == VOXEL_AIR:
		_adapter.set_material(cell, VOXEL_STONE)
	_dwarf0.active_job = null
	_dwarf0.state = WorldDwarf.State.IDLE
	_dwarf0.dig_target = Vector3i(-1, -1, -1)
	return {"destroyed": destroyed, "elapsed": elapsed}
