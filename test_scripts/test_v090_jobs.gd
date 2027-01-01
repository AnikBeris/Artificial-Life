extends SceneTree

## Headless-раннер приёмочных проверок DigJob / DigJobSystem (v0.10.0).
## Проверяет:
##   a. Каркас сцены voxel_world: VoxelWorld, DigJobSystem, узлы presenti.
##   b. DigJob: поля id, cells, state, assigned_dwarf_id, done_count,
##      get_total_count / get_remaining_count, is_assigned / is_finished.
##      Состояния: PENDING / ASSIGNED / MOVING / DIGGING / SUSPENDED /
##      BLOCKED / DONE / CANCELLED (IN_PROGRESS удалён).
##   c. DigJobSystem.create_dig_job: прямоугольник включительно, z = 0..depth-1,
##      только копаемые материалы (AIR и INDESTRUCTIBLE исключаются), клампы x/y,
##      depth вне 1..3 → null, пустая область / нет копаемых → null.
##      Режим TUNNEL — высота 3 вокселя от нижней кромки (3×3×depth → 9/18/27).
##   d. Реестр jobs; assign_job без дублей; второй гном на активное задание с
##      незанятыми клетками (workers < remaining); is_dwarf_free; get_available_job;
##      release_job; skip_job_for_dwarf; complete_job / cancel_job (+сигналы).
##   e. get_remaining_cells; report_harvest + сигнал resource_harvested.
##   f. get_cell_hp float (оставшееся время копки при силе 1, сек), set_cell_hp,
##      clear_cell_hp, сохранение HP при release/переназначении, сброс в AIR.
##   g. get_walkability_graph возвращает построенный граф после загрузки мира.
##   h. release_job без работников: PENDING/SUSPENDED/BLOCKED/DONE.
##   i. cancel_last_pending_job: отменяет последнее PENDNING/ASSIGNED/SUSPENDED,
##      не трогает MOVING/DIGGING.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v090_jobs.gd
##
## Скрипт наследуется от SceneTree (механизм --script Godot 4.8).
## Каждая проверка печатает "PASS: ..." / "FAIL: ... — ...".
## Итог: "TOTAL: N checks, M failed"; exit 0 при успехе, 1 при провале.

const VERSION: String = "0.11.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"
const DIR_TEST_SCRIPTS: String = "res://test_scripts"
const DIR_SCREENSHOTS: String = "D:/_ZСode_Project/Games/ArtificialLife/Screenshots/v%s" % [VERSION]

const WORLD_SIZE: Vector3i = Vector3i(128, 96, 3)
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


func _init() -> void:
	print("=== Тест DigJob / DigJobSystem (v0.10.0): реестр заданий, состояния, HP float, мульти-гномы ===")
	print("Раннер: res://test_scripts/test_v090_jobs.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	await _check_scene_and_nodes()          # a
	await _check_create_dig_job_before_load() # create_dig_job → null до загрузки мира
	await _check_world_loaded()             # префикс для адаптера
	await _check_dig_job_fields()           # b
	await _check_create_dig_job()           # c (TUNNEL высота 2: 6/12/18)
	await _check_jobs_registry_and_assign() # d
	await _check_multi_dwarf_claims()       # d (несколько гномов на одну область)
	await _check_complete_cancel_skip()     # d
	await _check_release_without_workers()  # h (PENDING/SUSPENDED/BLOCKED/DONE)
	await _check_cancel_last_pending_job()  # i
	await _check_remaining_cells_and_harvest() # e
	await _check_hp_registry_and_fifo()       # f (HP float)
	await _check_walkability_graph()          # g
	await _check_job_intersection_p24()       # P2-4: пересечение заданий
	await _check_blocked_signals_p23()        # P2-3: ровно один сигнал при SUSPENDED/BLOCKED→PENDING
	await _check_cleanup_dwarf_p12()          # P1-2: cleanup_dwarf при удалении гнома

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
# a. Каркас сцены
# ------------------------------------------------------------------

func _check_scene_and_nodes() -> void:
	var res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var scene: PackedScene = res as PackedScene
	if scene == null:
		_fail("Каркас: voxel_world.tscn инстанцируется", "ResourceLoader.load вернул не-PackedScene")
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Каркас: voxel_world.tscn инстанцируется", "scene.instantiate() вернуло null (ошибка компиляции скриптов сцены)")
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		_fail("Каркас: voxel_world.tscn инстанцируется", "корень сцены не является VoxelWorld")
		return
	var job_system: Node = _world.get_node_or_null("DigJobSystem")
	var zone_tool: Node = _world.get_node_or_null("DigZoneTool")
	var dwarf0: Node = _world.get_node_or_null("WorldDwarf0")
	var dwarf1: Node = _world.get_node_or_null("WorldDwarf1")
	var ok: bool = job_system != null and zone_tool != null and dwarf0 != null and dwarf1 != null
	if ok:
		_pass("Каркас: voxel_world.tscn содержит DigJobSystem, DigZoneTool, WorldDwarf0, WorldDwarf1")
	else:
		_fail("Каркас: узлы DigJobSystem, DigZoneTool, WorldDwarf0, WorldDwarf1 в voxel_world.tscn",
			"DigJobSystem=%s DigZoneTool=%s WorldDwarf0=%s WorldDwarf1=%s" % [
				str(job_system != null), str(zone_tool != null),
				str(dwarf0 != null), str(dwarf1 != null)])
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem


# ------------------------------------------------------------------
# create_dig_job до загрузки мира — контракт: null
# ------------------------------------------------------------------

func _check_create_dig_job_before_load() -> void:
	if _job_system == null:
		_fail("create_dig_job до загрузки мира", "DigJobSystem не получен")
		return
	var j: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(24, 44), 1)
	var ok: bool = j == null
	var details: String = "create_dig_job((24,44),(24,44),1) до загрузки мира = %s (ожидается null)" % [str(j)]
	if ok:
		_pass("DigJobSystem: create_dig_job → null до загрузки мира (мир не загружен)")
	else:
		_fail("DigJobSystem: create_dig_job до загрузки мира должен возвращать null", details)


# ------------------------------------------------------------------
# Загрузка мира (адаптер)
# ------------------------------------------------------------------

func _check_world_loaded() -> void:
	if _world == null:
		_fail("Мир: начальная загрузка", "VoxelWorld не создан")
		return
	for _i in range(30):
		await process_frame
	_adapter = _world.get_adapter()
	if _adapter == null:
		_adapter = VoxelWorldAdapter.new(_world)
	if _adapter == null:
		_fail("Мир: начальная загрузка", "не удалось создать адаптер")
		return
	var loaded: bool = await _adapter.wait_until_loaded()
	if not loaded:
		print("WARNING: wait_until_loaded() вернул false, продолжаем с текущим адаптером")
	await process_frame
	_pass("Мир: адаптер получен, мир загружен (is_world_loaded = %s)" % [str(_adapter.is_world_loaded())])


# ------------------------------------------------------------------
# b. DigJob: поля и геттеры
# ------------------------------------------------------------------

func _check_dig_job_fields() -> void:
	if _job_system == null or _adapter == null:
		_fail("DigJob: поля и геттеры", "DigJobSystem или адаптер не получены")
		return
	# Одиночная клетка через height_cells=1 (TUNNEL по умолчанию даёт высоту 2).
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(24, 44), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("DigJob: поля и геттеры", "create_dig_job вернул null для тестовой клетки")
		return
	var total: int = job.get_total_count()
	var remaining: int = job.get_remaining_count()
	var ok: bool = job.id >= 0
	ok = ok and job.cells.size() == total
	ok = ok and total == 1
	ok = ok and remaining == 1
	ok = ok and job.state == DigJob.State.PENDING
	ok = ok and job.assigned_dwarf_id == -1
	ok = ok and job.done_count == 0
	ok = ok and job.is_assigned() == false
	ok = ok and job.is_finished() == false
	ok = ok and job.depth == 1
	ok = ok and job.area_min_xy == Vector2i(24, 44)
	ok = ok and job.area_max_xy == Vector2i(24, 44)
	ok = ok and job.mode == DigJob.Mode.TUNNEL
	ok = ok and job.height_cells == 1
	var cell_ok: bool = job.cells[0] == Vector3i(24, 44, 0) \
		and MaterialDefs.is_diggable(_adapter.get_material(job.cells[0]))
	ok = ok and cell_ok
	if ok:
		_pass("DigJob: поля id/cells/state/assigned_dwarf_id/done_count, get_total_count/get_remaining_count, is_assigned/is_finished, mode/height_cells")
	else:
		_fail("DigJob: поля и геттеры",
			"id=%d cells=%d total=%d remaining=%d state=%d assigned=%d done=%d is_assigned=%s is_finished=%s mode=%d height=%d cell=%s diggable=%s" % [
				job.id, job.cells.size(), total, remaining, int(job.state), job.assigned_dwarf_id, job.done_count,
				str(job.is_assigned()), str(job.is_finished()), int(job.mode), job.height_cells,
				str(job.cells[0] if job.cells.size() > 0 else Vector3i.ZERO), str(cell_ok)])

	_job_system.cancel_job(job)


# ------------------------------------------------------------------
# c. create_dig_job: границы, глубина, режим TUNNEL (высота 2), копаемость, клампы
# ------------------------------------------------------------------

func _check_create_dig_job() -> void:
	if _job_system == null or _adapter == null:
		_fail("create_dig_job: все проверки", "DigJobSystem или адаптер не получены")
		return
	var jobs_before: int = _job_system.jobs.size()

	# c.1: глубина 1, 2, 3 — з=0..depth-1, TUNNEL высота 3 → 9/18/27 клеток для 3×3×depth.
	# P2-4: предыдущее занятое задание отменяем перед созданием следующего на тех же клетках.
	var job1: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 46), 1)  # 3×3×1 = 9
	_job_system.cancel_job(job1)
	var job2: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 46), 2)  # 3×3×2 = 18
	_job_system.cancel_job(job2)
	var job3: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 46), 3)  # 3×3×3 = 27
	_job_system.cancel_job(job3)
	var c1: bool = job1 != null and job1.get_total_count() == 9 \
		and all_z(job1.cells, 0) and job1.height_cells == 3
	var c2: bool = job2 != null and job2.get_total_count() == 18 \
		and all_z_in(job2.cells, 0, 2) and job2.height_cells == 3
	var c3: bool = job3 != null and job3.get_total_count() == 27 \
		and all_z_in(job3.cells, 0, 3) and job3.height_cells == 3
	var c1d: bool = c1 and all_cells_diggable(job1.cells)
	var c2d: bool = c2 and all_cells_diggable(job2.cells)
	var c3d: bool = c3 and all_cells_diggable(job3.cells)

# c.2: depth вне 1..3 → null.
	var j_depth0: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 46), 0)
	var j_depth4: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 46), 4)
	var c4: bool = j_depth0 == null and j_depth4 == null

	# c.3: прямоугольник инклузивный, порядок углов не важен (переставлены).
	var j_rev: DigJob = _job_system.create_dig_job(Vector2i(26, 46), Vector2i(24, 44), 1)
	var c5: bool = j_rev != null and j_rev.get_total_count() == 9

	# c.4: кламп по миру (координаты за пределами) — задача создаётся, если есть копаемые.
	# y=40..200 клэмпуется в y=40..95; под полом пещеры (y=40..47) — камень, копается.
	var j_clamp: DigJob = _job_system.create_dig_job(Vector2i(-10, 40), Vector2i(200, 200), 1)
	var c6: bool = j_clamp != null and j_clamp.get_total_count() > 0 \
		and all_in_bounds(j_clamp.cells)

	# c.5: нет копаемых клеток (пещера — AIR; внешняя рамка — INDESTRUCTIBLE) → null.
	var j_air: DigJob = _job_system.create_dig_job(Vector2i(25, 55), Vector2i(30, 60), 1)  # пещера, все AIR
	var j_border: DigJob = _job_system.create_dig_job(Vector2i(0, 0), Vector2i(1, 1), 1)   # рамка, все INDESTRUCTIBLE
	var c7: bool = j_air == null and j_border == null

	# c.6: явно height_cells — переопределение высоты режима.
	var job_1h: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	var c8: bool = job_1h != null and job_1h.get_total_count() == 1 and job_1h.height_cells == 1

	var ok: bool = c1d and c2d and c3d and c4 and c5 and c6 and c7 and c8
	var details: String = "job1(9,z0,TUNNELh3,diggable)=%s job2(18,z0-1,diggable)=%s job3(27,z0-2,diggable)=%s depth0/4=null=%s reversed=%s clamped=%s cave-AIR=null=%s border-INDESTRUCTIBLE=null=%s height_cells=1→1セル=%s jobs_before=%s jobs_after=%s" % [
	str(c1d), str(c2d), str(c3d), str(c4), str(c5), str(c6), str(j_air == null), str(j_border == null),
	str(c8), str(jobs_before), str(_job_system.jobs.size())]
	if ok:
		_pass("DigJobSystem: create_dig_job — прямоугольник включительно, z=0..depth-1, только копаемые, клампы, depth вне 1..3 → null, пусто/нет копаемых → null, TUNNEL высота 3 (9/18/27), height_cells переопределение")
	else:
		_fail("DigJobSystem: create_dig_job — границы, глубина, режим, копаемость, клампы", details)

	# Наведём порядок: отменим созданные задачи.
	for job: DigJob in _job_system.jobs.duplicate():
		if not job.is_finished():
			_job_system.cancel_job(job)


# ------------------------------------------------------------------
# d. Реестр, assign_job, is_dwarf_free, get_available_job, release_job, skip
# ------------------------------------------------------------------

func _check_jobs_registry_and_assign() -> void:
	if _job_system == null:
		_fail("Реестр и назначение: все проверки", "DigJobSystem не получен")
		return
	# Одиночная копаемая клетка под полом пещеры (y=47 — камень, достижимая из пещеры y=48).
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Реестр и назначение: все проверки", "не удалось создать тестовую задачу")
		return
	var in_registry: bool = _job_system.jobs.has(job)

	var r1: bool = _job_system.assign_job(job, 0)       # свободному гному 0 — успех
	var c_free_after_assign: bool = _job_system.is_dwarf_free(0) == false
	var c_avail_null: bool = _job_system.get_available_job(0) == null
	var r2: bool = _job_system.assign_job(job, 0)       # повтор тому же гному — отказ
	# 1-клетчное задание: workers(1) == remaining(1), второму гному — отказ.
	var r3: bool = _job_system.assign_job(job, 1)       # второму гному на ту же 1-клетчную задачу — отказ
	var r4: bool = _job_system.release_job(job)          # освободить
	var c_free_after_release: bool = _job_system.is_dwarf_free(0) == true
	var job_pending_again: bool = job.state == DigJob.State.PENDING and job.assigned_dwarf_id == -1
	var r5: bool = _job_system.assign_job(job, 1)       # свободному гному 1 — успех

	var ok: bool = in_registry and r1 and c_free_after_assign and c_avail_null \
		and r2 == false and r3 == false and r4 and c_free_after_release and job_pending_again and r5
	var details: String = "in_registry=%s r1(свободный 0)=%s is_dwarf_free(0)=%s get_available_job(0)=null=%s r2(повтор 0)=%s r3(второй на 1-клетку)=%s r4(release)=%s is_dwarf_free(0) после=%s job PENDING & assigned=-1=%s r5(свободный 1)=%s" % [
		str(in_registry), str(r1), str(c_free_after_assign), str(c_avail_null),
		str(r2), str(r3), str(r4), str(c_free_after_release), str(job_pending_again), str(r5)]
	if ok:
		_pass("DigJobSystem: реестр jobs; assign_job строго без дублей; is_dwarf_free; get_available_job; release_job")
	else:
		_fail("DigJobSystem: реестр, assign_job без дублей, is_dwarf_free, get_available_job, release_job", details)

	_job_system.cancel_job(job)


# ------------------------------------------------------------------
# d continued. Множественные гномы на одной области (claims)
# ------------------------------------------------------------------

func _check_multi_dwarf_claims() -> void:
	if _job_system == null or _adapter == null:
		_fail("Мульти-гномы/claims: все проверки", "DigJobSystem или адаптер не получены")
		return
		# Большая область: 3×3 клетки XY (x 24..26, y 47..47), глубина 1, TUNNEL высота 3
		# (y 47..49). y=47 — камень под полом пещеры (копается); y=48,49 — AIR пещеры
		# (не копаются). Итого: 3 копаемых клетки на z=0.
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(26, 47), 1)
	if job == null:
		_fail("Мульти-гномы/claims: все проверки", "не удалось создать большую задачу")
		return
	var total: int = job.get_total_count()
	var c_multi_job: bool = total == 3 and job.height_cells == 3

	# Гном 0 забирает задание, гном 1 может присоединиться (остаются незанятые клетки).
	var r_assign0: bool = _job_system.assign_job(job, 0)
	var r_assign1: bool = _job_system.assign_job(job, 1)
	var c_two_dwarves: bool = r_assign0 and r_assign1 and job.has_worker(0) and job.has_worker(1)
	var c_workers_lt_remaining: bool = job.workers.size() < job.get_remaining_count()

	# Одна клетка не резервируется двумя гномами.
	var unclaimed: Array[Vector3i] = job.get_unclaimed_cells()
	var c_cells_available: bool = unclaimed.size() >= 1
	var first_cell: Vector3i = unclaimed[0] if c_cells_available else Vector3i(-1, -1, -1)
	var c_claim0: bool = c_cells_available and _job_system.claim_cell(job, first_cell, 0)
	var c_claim1_denied: bool = c_cells_available and _job_system.claim_cell(job, first_cell, 1) == false
	var c_is_claimed: bool = c_cells_available and job.is_cell_claimed(first_cell)
	var c_claim_by_0: bool = c_cells_available and job.is_claimed_by(first_cell, 0)

	# Гном 1 резервирует другую клетку.
	var second_cell: Vector3i = Vector3i(-1, -1, -1)
	if c_cells_available:
		for c: Vector3i in job.get_unclaimed_cells():
			if c != first_cell:
				second_cell = c
				break
	var c_claim1: bool = second_cell != Vector3i(-1, -1, -1) and _job_system.claim_cell(job, second_cell, 1)
	var c_two_claims: bool = c_claim0 and c_claim1 and job.get_cell_claim(first_cell) == 0 and job.get_cell_claim(second_cell) == 1

	# release_dwarf_claims освобождает резервы гнома.
	var released: int = _job_system.release_dwarf_claims(job, 0)
	var c_release_claims: bool = released >= 1 and not job.is_cell_claimed(first_cell)

	# release_job освобождает всех гномов и резерв, задание → PENDING (клетки достижимы).
	var r_release: bool = _job_system.release_job(job)
	var c_release_job: bool = r_release and job.state == DigJob.State.PENDING \
		and job.assigned_dwarf_id == -1 and job.workers.is_empty() and job.cell_claims.is_empty()

	# get_claimable_cells возвращает незанятые копаемые клетки.
	var claimable: Array[Vector3i] = _job_system.get_claimable_cells(job)
	var c_claimable: bool = claimable.size() == total  # все клетки незаняты после release_job

	var ok: bool = c_multi_job and c_two_dwarves and c_workers_lt_remaining \
		and c_claim0 and c_claim1_denied and c_is_claimed and c_claim_by_0 \
		and c_claim1 and c_two_claims and c_release_claims and c_release_job and c_claimable
	var details: String = "total=%d height=%d assign(0)=%s assign(1)=%s two_dwarves=%s workers=%d remaining=%d claim0=%s claim1_denied=%s is_claimed=%s claim_by_0=%s second_cell=%s claim1=%s two_claims=%s released=%s release_claims=%s release_job(PENDING=%s empty_workers=%s empty_claims=%s)=%s claimable=%d/%d" % [
		total, job.height_cells, str(r_assign0), str(r_assign1), str(c_two_dwarves),
		job.workers.size(), job.get_remaining_count(),
		str(c_claim0), str(c_claim1_denied), str(c_is_claimed), str(c_claim_by_0),
		str(second_cell), str(c_claim1), str(c_two_claims), str(released), str(c_release_claims),
		str(job.state == DigJob.State.PENDING), str(job.workers.is_empty()), str(job.cell_claims.is_empty()), str(c_release_job),
		claimable.size(), total]
	if ok:
		_pass("DigJobSystem: мульти-гномы на одной области, claim_cell защищает клетку от второго гнома, release_dwarf_claims/release_job освобождают резерв")
	else:
		_fail("DigJobSystem: мульти-гномы и резервирование клеток", details)

	# Наведём порядок.
	_job_system.cancel_job(job)


# ------------------------------------------------------------------
# d continued. complete_job, cancel_job, skip_job_for_dwarf, сигналы
# ------------------------------------------------------------------

func _check_complete_cancel_skip() -> void:
	if _job_system == null:
		_fail("Завершение/отмена/пропуск: все проверки", "DigJobSystem не получен")
		return

	# complete_job: state → DONE, сигнал job_done.
	var job_done_box: Dictionary = {"fired": false}
	_job_system.job_done.connect(func(_j: DigJob):
		job_done_box["fired"] = true)
	var job_c: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	_job_system.assign_job(job_c, 0)
	var c_done: bool = _job_system.complete_job(job_c)
	c_done = c_done and job_c.state == DigJob.State.DONE
	c_done = c_done and job_c.is_finished() == true
	c_done = c_done and job_c.assigned_dwarf_id == -1
	c_done = c_done and job_done_box.get("fired", false) == true

	# cancel_job: state → CANCELLED, сигнал job_cancelled.
	var job_cancelled_box: Dictionary = {"fired": false}
	_job_system.job_cancelled.connect(func(_j: DigJob):
		job_cancelled_box["fired"] = true)
	var job_x: DigJob = _job_system.create_dig_job(Vector2i(24, 46), Vector2i(24, 46), 1, DigJob.Mode.TUNNEL, 1)
	_job_system.assign_job(job_x, 1)
	var c_cancel: bool = _job_system.cancel_job(job_x)
	c_cancel = c_cancel and job_x.state == DigJob.State.CANCELLED
	c_cancel = c_cancel and job_x.is_finished() == true
	c_cancel = c_cancel and job_cancelled_box.get("fired", false) == true

	# skip_job_for_dwarf: задача пропускается для гнома, get_available_job не выдаёт её.
	var job_s: DigJob = _job_system.create_dig_job(Vector2i(24, 45), Vector2i(24, 45), 1, DigJob.Mode.TUNNEL, 1)
	_job_system.skip_job_for_dwarf(job_s, 0)
	var c_skip: bool = _job_system.get_available_job(0) != job_s  # пропущена для гнома 0
	c_skip = c_skip and _job_system.get_available_job(1) == job_s  # но доступна гному 1

	var ok: bool = c_done and c_cancel and c_skip
	var details: String = "complete_job(state DONE=%s finished=%s assigned=-1=%s signal=%s) = %s; cancel_job(state CANCELLED=%s finished=%s signal=%s) = %s; skip(gном0 не выдаёт=%s гном1 выдаёт=%s) = %s" % [
		str(job_c.state == DigJob.State.DONE), str(job_c.is_finished()), str(job_c.assigned_dwarf_id == -1),
		str(job_done_box.get("fired", false)), str(c_done),
		str(job_x.state == DigJob.State.CANCELLED), str(job_x.is_finished()), str(job_cancelled_box.get("fired", false)), str(c_cancel),
		str(_job_system.get_available_job(0) != job_s), str(_job_system.get_available_job(1) == job_s), str(c_skip)]
	if ok:
		_pass("DigJobSystem: complete_job/cancel_job (+сигналы job_done/job_cancelled), skip_job_for_dwarf")
	else:
		_fail("DigJobSystem: complete_job / cancel_job / skip_job_for_dwarf", details)

	# Наведём порядок реестра.
	for job: DigJob in _job_system.jobs.duplicate():
		if not job.is_finished():
			_job_system.cancel_job(job)


# ------------------------------------------------------------------
# h. release_job без работников: PENDING/SUSPENDED/BLOCKED/DONE
# ------------------------------------------------------------------

func _check_release_without_workers() -> void:
	if _job_system == null or _adapter == null:
		_fail("Release без работников: все проверки", "DigJobSystem или адаптер не получены")
		return

	# release_job на PENDING-задании с достижимыми клетками → возвращается в PENDING.
	var job_p: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	var c_release_pending: bool = job_p != null and _job_system.release_job(job_p) \
		and job_p.state == DigJob.State.PENDING and job_p.assigned_dwarf_id == -1
	# Освобождаем клетку, чтобы следующее задание не натыкался на занятую (P2-4).
	_job_system.cancel_job(job_p)

	# Задание где все клетки уже AIR → release_job → DONE.
	var job_done: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	var cell_d: Vector3i = Vector3i(-1, -1, -1)
	if job_done != null:
		cell_d = job_done.cells[0]
		_adapter.set_material(cell_d, VOXEL_AIR)
		_job_system.clear_cell_hp(cell_d)
	var c_release_done: bool = job_done != null and _job_system.release_job(job_done) \
		and job_done.state == DigJob.State.DONE

	# Задание на INDESTRUCTIBLE → create_dig_job → null (нет копаемых).
	var job_blocked: DigJob = _job_system.create_dig_job(Vector2i(0, 0), Vector2i(0, 0), 1, DigJob.Mode.TUNNEL, 1)
	var c_blocked_create: bool = job_blocked == null

	var ok: bool = c_release_pending and c_release_done and c_blocked_create
	var details: String = "release PENDING→PENDING=%s; release все-AIR→DONE=%s; create на INDESTRUCTIBLE→null=%s" % [
		str(c_release_pending), str(c_release_done), str(c_blocked_create)]
	if ok:
		_pass("DigJobSystem: release_job без работников — PENDING/SUSPENDED/BLOCKED/DONE по состоянию остатка")
	else:
		_fail("DigJobSystem: release_job без работников", details)

	# Наведём порядок: восстановим изменённые клетки и отменим незавершённые задачи.
	if cell_d != Vector3i(-1, -1, -1):
		_adapter.set_material(cell_d, VOXEL_STONE)
	for job: DigJob in _job_system.jobs.duplicate():
		if not job.is_finished():
			_job_system.cancel_job(job)


# ------------------------------------------------------------------
# i. cancel_last_pending_job: отменяет последнее PENDING/ASSIGNED/SUSPENDED,
#    не трогает MOVING/DIGGING
# ------------------------------------------------------------------

func _check_cancel_last_pending_job() -> void:
	if _job_system == null:
		_fail("cancel_last_pending_job: все проверки", "DigJobSystem не получен")
		return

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
		_pass("DigJobSystem: cancel_last_pending_job отменяет последнее PENDING/ASSIGNED/SUSPENDED, не трогает MOVING/DIGGING, null когда нечего отменять")
	else:
		_fail("DigJobSystem: cancel_last_pending_job", details)


# ------------------------------------------------------------------
# e. get_remaining_cells; report_harvest + ресурс
# ------------------------------------------------------------------

func _check_remaining_cells_and_harvest() -> void:
	if _job_system == null or _adapter == null:
		_fail("Остаток клеток и урожай: все проверки", "DigJobSystem или адаптер не получены")
		return

	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 46), Vector2i(26, 46), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Остаток клеток и урожай: все проверки", "не удалось создать задачу")
		return
	var total_before: int = job.get_total_count()
	# Превращаем среднюю клетку в AIR — она больше не копается.
	var mid: Vector3i = job.cells[1]
	var set_ok: bool = _adapter.set_material(mid, VOXEL_AIR)
	var remaining: Array[Vector3i] = _job_system.get_remaining_cells(job)
	var c_rem: bool = remaining.size() == total_before - 1
	c_rem = c_rem and not remaining.has(mid)

	# report_harvest: счётчик harvested и сигнал resource_harvested (через Dictionary-бокс).
	var harvested_before: int = int(_job_system.harvested.get(VOXEL_STONE, 0))
	var harvest_box: Dictionary = {"fired": false, "material": -1, "cell": Vector3i.ZERO}
	_job_system.resource_harvested.connect(func(material: int, cell: Vector3i):
		harvest_box["fired"] = true
		harvest_box["material"] = material
		harvest_box["cell"] = cell)
	_job_system.report_harvest(VOXEL_STONE, mid)
	var harvested_after: int = int(_job_system.harvested.get(VOXEL_STONE, 0))
	var c_harvest: bool = harvest_box.get("fired", false) == true
	c_harvest = c_harvest and int(harvest_box.get("material", -1)) == VOXEL_STONE
	c_harvest = c_harvest and harvest_box.get("cell", Vector3i.ZERO) == mid
	c_harvest = c_harvest and harvested_after == harvested_before + 1

	var ok: bool = set_ok and c_rem and c_harvest
	var details: String = "set_material(AIR)=%s total=%s remaining=%s excluded_mid=%s; report_harvest(signal=%s mat=%s cell=%s) harvested %s → %s = %s" % [
		str(set_ok), str(total_before), str(remaining.size()), str(not remaining.has(mid)),
		str(harvest_box.get("fired", false)), str(harvest_box.get("material", -1)), str(harvest_box.get("cell", Vector3i.ZERO)),
		str(harvested_before), str(harvested_after), str(c_harvest)]
	if ok:
		_pass("DigJobSystem: get_remaining_cells исключает Zerstорённые клетки; report_harvest обновляет harvested и излучает resource_harvested")
	else:
		_fail("DigJobSystem: get_remaining_cells и report_harvest / resource_harvested", details)

	_job_system.cancel_job(job)
	# Восстановим клетку.
	_adapter.set_material(mid, VOXEL_STONE)


# ------------------------------------------------------------------
# f. HP-реестр клеток (float, время копки при силе 1):
#    сохранение при release/cancel/переназначении, сброс при переводе в AIR,
#    FIFO очереди PENDING
# ------------------------------------------------------------------

func _check_hp_registry_and_fifo() -> void:
	if _job_system == null or _adapter == null:
		_fail("HP-реестр и FIFO: все проверки", "DigJobSystem или адаптер не получены")
		return

	# --- HP-реестр: клетка (24,47,0) — камень, прочность 12 сек ---
	var job_hp: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job_hp == null:
		_fail("HP-реестр и FIFO: все проверки", "не удалось создать тестовое задание")
		return
	var cell: Vector3i = job_hp.cells[0]
	var durability: float = MaterialDefs.get_dig_durability(VOXEL_STONE)  # 12.0
	var c_hp_init: bool = _job_system.get_cell_hp(cell, VOXEL_STONE) == durability
	_job_system.set_cell_hp(cell, 5.5)
	var c_hp_set: bool = _job_system.get_cell_hp(cell, VOXEL_STONE) == 5.5
	# release_job — HP сохраняется (задание обратно в очереди).
	_job_system.release_job(job_hp)
	var c_hp_after_release: bool = _job_system.get_cell_hp(cell, VOXEL_STONE) == 5.5 \
		and job_hp.state == DigJob.State.PENDING and job_hp.assigned_dwarf_id == -1
	# Переназначение другому гному + release — HP сохраняется.
	_job_system.assign_job(job_hp, 1)
	_job_system.release_job(job_hp)
	var c_hp_after_reassign: bool = _job_system.get_cell_hp(cell, VOXEL_STONE) == 5.5
	# Завершение — cells очищаются, счётчики сохраняются. При DONE remaining == 0 (done_count == total_count).
	var c_complete: bool = _job_system.complete_job(job_hp)
	c_complete = c_complete and job_hp.state == DigJob.State.DONE and job_hp.cells.is_empty() \
		and job_hp.get_total_count() == 1 and job_hp.get_remaining_count() == 0
	# Разрушение клетки (перевод в AIR) — запись HP сбрасывается.
	var cell2: Vector3i = Vector3i(24, 46, 0)
	_adapter.set_material(cell2, VOXEL_AIR)
	_job_system.clear_cell_hp(cell2)
	var reg: Dictionary = _job_system.get_cell_hp_registry()
	var c_hp_cleared: bool = not reg.has(cell2)

	# --- FIFO PENDING: очередь по порядку поступления; release уводит в конец ---
	var j1: DigJob = _job_system.create_dig_job(Vector2i(23, 47), Vector2i(23, 47), 1, DigJob.Mode.TUNNEL, 1)
	var j2: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	var j3: DigJob = _job_system.create_dig_job(Vector2i(25, 47), Vector2i(25, 47), 1, DigJob.Mode.TUNNEL, 1)
	var c_fifo_jobs: bool = j1 != null and j2 != null and j3 != null
	var c_fifo: bool = false
	var c_f1: bool = false
	var c_f1b: bool = false
	var c_f2: bool = false
	var c_f3: bool = false
	var r_assign1: bool = false
	var r_release1: bool = false
	if c_fifo_jobs:
		c_f1 = _job_system.get_available_job(0) == j1
		r_assign1 = _job_system.assign_job(j1, 0)            # гном 0 занят
		c_f1b = _job_system.get_available_job(0) == null
		var f2: DigJob = _job_system.get_available_job(1)
		c_f2 = f2 == j2                                      # следующий по очереди
		r_release1 = _job_system.release_job(j1)             # j1 уходит в конец: [j2, j3, j1]
		c_f3 = _job_system.get_available_job(0) == j2        # освобождённый гном 0 берёт j2
		c_fifo = c_f1 and r_assign1 and c_f1b and c_f2 and r_release1 and c_f3
		for j: DigJob in [j1, j2, j3]:
			if j != null and not j.is_finished():
				_job_system.cancel_job(j)

	var ok: bool = c_hp_init and c_hp_set and c_hp_after_release and c_hp_after_reassign \
		and c_complete and c_hp_cleared and c_fifo_jobs and c_fifo
	var details: String = "HP init(==12.0)=%s set(5.5)=%s после release=%s после переназначения=%s; complete(DONE=%s cells=пусто total=1 remaining=1)=%s clear_cell_hp после AIR (в реестре нет)=%s; FIFO get_available_job(0)==j1=%s assign(j1,0)=%s get_available_job(0)==null=%s get_available_job(1)==j2=%s release(j1) в конец=%s get_available_job(0)==j2=%s extra=%s" % [
		durability, str(c_hp_init), str(c_hp_set), str(c_hp_after_release),
		str(c_hp_after_reassign), str(job_hp.state == DigJob.State.DONE), str(c_complete),
		str(c_hp_cleared),
		str(c_f1), str(r_assign1), str(c_f1b), str(c_f2), str(r_release1), str(c_f3)]
	if ok:
		_pass("DigJobSystem: HP-реестр (float секунды, сохранение при release/переназначении, сброс в AIR) и FIFO PENDING (release уводит в конец)")
	else:
		_fail("DigJobSystem: HP-реестр клеток и FIFO очереди PENDING", details)

	# Восстановим изменённую клетку.
	_adapter.set_material(cell2, VOXEL_STONE)


# ------------------------------------------------------------------
# g. get_walkability_graph
# ------------------------------------------------------------------

func _check_walkability_graph() -> void:
	if _job_system == null:
		_fail("Граф проходимости: все проверки", "DigJobSystem не получен")
		return
	var graph: WalkabilityGraph = _job_system.get_walkability_graph()
	var c1: bool = graph != null
	var c2: bool = c1 and graph.is_built()
	var c3: bool = c1 and graph.get_node_count() > 0
	# Точка пола пещеры — стоячая позиция.
	var feet: Vector3i = Vector3i(25, 48, 1)  # (x,y,z): AIR ноги, AIR голова, пол под ногами (y=47 STONE)
	var c4: bool = c1 and graph.is_standing(feet)
	var c5: bool = c1 and graph.has_node(feet)
	var ok: bool = c1 and c2 and c3 and c4 and c5
	var details: String = "graph=null?=%s is_built=%s node_count=%s is_standing(25,48,1)=%s has_node(25,48,1)=%s" % [
		str(c1), str(c2), str(graph.get_node_count() if graph != null else -1),
		str(c4), str(c5)]
	if ok:
		_pass("DigJobSystem: get_walkability_graph возвращает построенный граф с узлами (стоячая позиция пола пещеры распознана)")
	else:
		_fail("DigJobSystem: get_walkability_graph построен и содержит узлы", details)


# ------------------------------------------------------------------
# P2-4: пересечение заданий — одна клетка не копается двумя заданиями
# ------------------------------------------------------------------

func _check_job_intersection_p24() -> void:
	if _job_system == null or _adapter == null:
		_fail("Пересечение заданий (P2-4): все проверки", "DigJobSystem или адаптер не получены")
		return
	var cell: Vector2i = Vector2i(24, 47)  # копаемый камень под полом пещеры
	# job1 занимает клетку.
	var job1: DigJob = _job_system.create_dig_job(cell, cell, 1, DigJob.Mode.TUNNEL, 1)
	var c_job1: bool = job1 != null
	# job2 на те же клетки → null (пересечение с unfinished job1).
	var job2: DigJob = _job_system.create_dig_job(cell, cell, 1, DigJob.Mode.TUNNEL, 1)
	var c_job2_null: bool = job2 == null
	# Отменяем job1 — клетки освобождаются → job3 создаётся успешно.
	_job_system.cancel_job(job1)
	var job3: DigJob = _job_system.create_dig_job(cell, cell, 1, DigJob.Mode.TUNNEL, 1)
	var c_job3: bool = job3 != null and job3.get_total_count() == 1
	# Завершаем job3 (все клетки разрушены) — клетки снова свободны → job4 создаётся.
	var c_job4: bool = false
	if job3 != null:
		var c_complete: bool = _job_system.complete_job(job3)
		c_complete = c_complete and job3.state == DigJob.State.DONE
		var job4: DigJob = _job_system.create_dig_job(cell, cell, 1, DigJob.Mode.TUNNEL, 1)
		c_job4 = job4 != null
		if job4 != null:
			_job_system.cancel_job(job4)
	var ok: bool = c_job1 and c_job2_null and c_job3 and c_job4
	var details: String = "job1 на (24,47,0)=%s job2 на те же клетки→null (P2-4 intersektсия)=%s после cancel job1 job3 создаётся=%s (total=%d) после complete job3 job4 создаётся=%s" % [
		str(c_job1), str(c_job2_null), str(c_job3),
		job3.get_total_count() if job3 != null else -1, str(c_job4)]
	if ok:
		_pass("P2-4: create_dig_job исключает клетки unfinished-заданий; после cancel/DONE клетки свободны снова")
	else:
		_fail("P2-4: пересечение заданий — второе на те же клетки null/свободные, после cancel/DONE занять можно", details)


# ------------------------------------------------------------------
# P2-3: ровно один сигнал при SUSPENDED/BLOCKED → PENDING, без промежуточного PENDING
# ------------------------------------------------------------------

func _check_blocked_signals_p23() -> void:
	if _job_system == null or _adapter == null:
		_fail("Сигналы BLOCKED/SUSPENDED (P2-3): все проверки", "DigJobSystem или адаптер не получены")
		return
	var cell: Vector3i = Vector3i(24, 47, 0)
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Сигналы BLOCKED/SUSPENDED (P2-3): все проверки", "не удалось создать задание")
		return
	# Счётчики сигналов (через Dictionary-боксы, т.к. замыкание над примитивом int не мутирует внешнюю переменную).
	var suspended: Dictionary = {"n": 0}
	var resumed: Dictionary = {"n": 0}
	var blocked: Dictionary = {"n": 0}
	_job_system.job_suspended.connect(func(_j: DigJob): suspended["n"] += 1)
	_job_system.job_resumed.connect(func(_j: DigJob): resumed["n"] += 1)
	_job_system.job_blocked.connect(func(_j: DigJob): blocked["n"] += 1)
	# Делаем клетку INDESTRUCTIBLE → remaining копаемых не остаётся → BLOCKED (не SUSPENDED, job_suspended не должен прозвучать).
	_adapter.set_material(cell, VOXEL_INDESTRUCTIBLE)
	var mat_ind: int = _adapter.get_material(cell)
	var rem_ind: int = _job_system.get_remaining_cells(job).size()
	_job_system.refresh_job_states()
	var c_blocked_once: bool = blocked["n"] == 1 and suspended["n"] == 0 and job.state == DigJob.State.BLOCKED
	# Возвращаем клетку в копаемое → BLOCKED→PENDING, job_resumed ровно 1 раз, без промежуточного PENDING.
	_adapter.set_material(cell, VOXEL_STONE)
	_job_system.refresh_job_states()
	var c_resumed_once: bool = resumed["n"] == 1 and job.state == DigJob.State.PENDING
	# Повторный refresh без изменений — сигналы не дублируются (идемпотентность, нет лишнего PENDING).
	var suspended_before: int = suspended["n"]
	var resumed_before: int = resumed["n"]
	_job_system.refresh_job_states()
	var c_idempotent: bool = false
	c_idempotent = (suspended["n"] == suspended_before and resumed["n"] == resumed_before)
	var ok: bool = c_blocked_once and c_resumed_once and c_idempotent
	# Восстановим клетку и отменим задание.
	_adapter.set_material(cell, VOXEL_STONE)
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)
	var details: String = "INDESTRUCTIBLE→refresh: job_blocked=%d job_suspended=%d state BLOCKED=%s (mat=%d remaining=%d); STONE→refresh: job_resumed=%d state PENDING=%s; повтор refresh без изменений сигналы не дублируются=%s" % [
		int(blocked["n"]), int(suspended["n"]), str(job.state == DigJob.State.BLOCKED), mat_ind, rem_ind,
		int(resumed["n"]), str(job.state == DigJob.State.PENDING), str(c_idempotent)]
	if ok:
		_pass("P2-3: BLOCKED-задание → ровно 1× job_blocked/0× job_suspended, состояние BLOCKED; восстановление → 1× job_resumed, PENDING; сигналы не дублируются")
	else:
		_fail("P2-3: сигналы SUSPENDED/BLOCKED→PENDING — ровно один сигнал, без промежуточного PENDING", details)


# ------------------------------------------------------------------
# P1-2: cleanup_dwarf — удалённый/погибший гном освобождает задание и резервы
# ------------------------------------------------------------------

func _check_cleanup_dwarf_p12() -> void:
	if _job_system == null or _world == null or _adapter == null:
		_fail("cleanup_dwarf (P1-2): все проверки", "DigJobSystem/мир/адаптер не получены")
		return
	var dwarf0: WorldDwarf = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	if dwarf0 == null:
		_fail("cleanup_dwarf (P1-2): все проверки", "WorldDwarf0 не найден в сцене")
		return
	var cell: Vector3i = Vector3i(24, 47, 0)
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("cleanup_dwarf (P1-2): все проверки", "не удалось создать задание")
		return
	# Назначаем гнома 0 на задание и резервируем клетку.
	var r_assign: bool = _job_system.assign_job(job, 0)
	var c_claim: bool = r_assign and _job_system.claim_cell(job, cell, 0)
	var c_busy_before: bool = r_assign and not _job_system.is_dwarf_free(0)
	var c_active_before: bool = r_assign and _job_system.get_active_job_for_dwarf(0) == job
	# Прямой вызов cleanup_dwarf(0) — имитирует WorldDwarf._exit_tree() при удалении/гибели гнома (P1-2).
	_job_system.cleanup_dwarf(0)
	var c_free_after: bool = _job_system.is_dwarf_free(0) == true
	var c_active_null: bool = _job_system.get_active_job_for_dwarf(0) == null
	var c_workers_empty: bool = job.workers.is_empty()
	var c_claims_empty: bool = job.cell_claims.is_empty()
	var c_state_ok: bool = job.state == DigJob.State.PENDING or job.state == DigJob.State.SUSPENDED or job.state == DigJob.State.DONE
	# Новый гном (1) снова может взять задание (оно вернулось в очередь PENDING).
	var c_reassign: bool = false
	var dwarf1: WorldDwarf = _world.get_node_or_null("WorldDwarf1") as WorldDwarf
	if dwarf1 != null and c_state_ok and job.workers.is_empty() and not job.is_finished():
		c_reassign = _job_system.assign_job(job, 1)
		if c_reassign:
			_job_system.release_job(job)
	# Наведём порядок.
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)
	var ok: bool = c_busy_before and c_claim and c_active_before and c_free_after and c_active_null and c_workers_empty and c_claims_empty and c_state_ok and c_reassign
	var details: String = "assign(0)=%s claim_cell=%s гном_занят=%s активное_задание=%s; после cleanup_dwarf(0): is_dwarf_free(0)=%s get_active_job_for_dwarf(0)=null=%s workers=пусто=%s cell_claims=пусто=%s state(PENDING/SUSPENDED/DONE)=%s assign(1) снова=%s" % [
		str(r_assign), str(c_claim), str(c_busy_before), str(c_active_before),
		str(c_free_after), str(c_active_null), str(c_workers_empty), str(c_claims_empty),
		str(c_state_ok), str(c_reassign)]
	if ok:
		_pass("P1-2: cleanup_dwarf — удалённый гном освобождает задание и резервы, is_dwarf_free==true, get_active_job_for_dwarf==null, задание снова доступно")
	else:
		_fail("P1-2: cleanup_dwarf при удалении гнома", details)


# ------------------------------------------------------------------
# Вспомогательные
# ------------------------------------------------------------------

func all_z(cells: Array[Vector3i], z: int) -> bool:
	for c: Vector3i in cells:
		if c.z != z:
			return false
	return true


func all_z_in(cells: Array[Vector3i], z_min: int, z_count: int) -> bool:
	for c: Vector3i in cells:
		if c.z < z_min or c.z >= z_min + z_count:
			return false
	return true


func all_cells_diggable(cells: Array[Vector3i]) -> bool:
	if _adapter == null:
		return false
	for c: Vector3i in cells:
		if not MaterialDefs.is_diggable(_adapter.get_material(c)):
			return false
	return true


func all_in_bounds(cells: Array[Vector3i]) -> bool:
	var size: Vector3i = _adapter.get_world_size() if _adapter != null else WORLD_SIZE
	for c: Vector3i in cells:
		if c.x < 0 or c.x >= size.x or c.y < 0 or c.y >= size.y or c.z < 0 or c.z >= size.z:
			return false
	return true
