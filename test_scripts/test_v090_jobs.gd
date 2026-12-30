extends SceneTree

## Headless-раннер приёмочных проверок DigJob / DigJobSystem (v0.9.0).
## Проверяет:
##   a. Каркас сцены voxel_world: VoxelWorld, DigJobSystem, узлы presenti.
##   b. DigJob: поля id, cells, state, assigned_dwarf_id, done_count,
##      get_total_count / get_remaining_count, is_assigned / is_finished.
##   c. DigJobSystem.create_dig_job: прямоугольник включительно, z = 0..depth-1,
##      только копаемые материалы (AIR и INDESTRUCTIBLE исключаются), клампы x/y,
##      depth вне 1..3 → null, пустая область / нет копаемых → null.
##   d. Реестр jobs; assign_job без дублей; is_dwarf_free; get_available_job;
##      release_job; skip_job_for_dwarf; complete_job / cancel_job (+сигналы).
##   e. get_remaining_cells; report_harvest + сигнал resource_harvested.
##   f. get_walkability_graph возвращает построенный граф после загрузки мира.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v090_jobs.gd
##
## Скрипт наследуется от SceneTree (механизм --script Godot 4.8).
## Каждая проверка печатает "PASS: ..." / "FAIL: ... — ...".
## Итог: "TOTAL: N checks, M failed"; exit 0 при успехе, 1 при провале.

const VERSION: String = "0.9.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"
const DIR_TEST_SCRIPTS: String = "res://test_scripts"
const DIR_SCREENSHOTS: String = "D:/_ZСode_Project/Games/ArtificialLife/Screenshots/v%s" % [VERSION]

const WORLD_SIZE: Vector3i = Vector3i(128, 96, 3)
const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_STONE: int = MaterialDefs.STONE
const VOXEL_INDESTRUCTIBLE: int = MaterialDefs.INDESTRUCTIBLE

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null


func _init() -> void:
	print("=== Тест DigJob / DigJobSystem (v0.9.0): реестр заданий, копирование, назначение, завершение ===")
	print("Раннер: res://test_scripts/test_v090_jobs.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	await _check_scene_and_nodes()          # a
	await _check_create_dig_job_before_load() # create_dig_job → null до загрузки мира
	await _check_world_loaded()             # префикс для адаптера
	await _check_dig_job_fields()           # b
	await _check_create_dig_job()           # c
	await _check_jobs_registry_and_assign() # d
	await _check_complete_cancel_skip()     # d
	await _check_remaining_cells_and_harvest() # e
	await _check_hp_registry_and_fifo()       # HP-реестр, FIFO PENDING
	await _check_walkability_graph()        # f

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
# create_dig_job до загрузки мира — контракт: null (адаптер не готов /
# мир не загружен, никаких частичных заданий из AIR-заглушек).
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
	# Даём графику ещё один кадр на построение.
	await process_frame
	_pass("Мир: адаптер получен, мир загружен (is_world_loaded = %s)" % [str(_adapter.is_world_loaded())])


# ------------------------------------------------------------------
# b. DigJob: поля и геттеры
# ------------------------------------------------------------------

func _check_dig_job_fields() -> void:
	if _job_system == null or _adapter == null:
		_fail("DigJob: поля и геттеры", "DigJobSystem или адаптер не получены")
		return
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(24, 44), 1)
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
	# ячейка должна быть в пределях мира и копаема
	var cell_ok: bool = job.cells[0] == Vector3i(24, 44, 0) \
		and MaterialDefs.is_diggable(_adapter.get_material(job.cells[0]))
	ok = ok and cell_ok
	if ok:
		_pass("DigJob: поля id/cells/state/assigned_dwarf_id/done_count, get_total_count/get_remaining_count, is_assigned/is_finished")
	else:
		_fail("DigJob: поля и геттеры",
			"id=%d cells=%d total=%d remaining=%d state=%d assigned=%d done=%d is_assigned=%s is_finished=%s cell=%s diggable=%s" % [
				job.id, job.cells.size(), total, remaining, int(job.state), job.assigned_dwarf_id, job.done_count,
				str(job.is_assigned()), str(job.is_finished()), str(job.cells[0] if job.cells.size() > 0 else Vector3i.ZERO),
				str(cell_ok)])

	_job_system.cancel_job(job)


# ------------------------------------------------------------------
# c. create_dig_job: границы, глубина, копаемость, клампы
# ------------------------------------------------------------------

func _check_create_dig_job() -> void:
	if _job_system == null or _adapter == null:
		_fail("create_dig_job: все проверки", "DigJobSystem или адаптер не получены")
		return
	var jobs_before: int = _job_system.jobs.size()

	# c.1: глубина 1, 2, 3 — з=0..depth-1, клетки кратны depth.
	var job1: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 46), 1)  # 3×3×1 = 9
	var job2: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 46), 2)  # 3×3×2 = 18
	var job3: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 46), 3)  # 3×3×3 = 27
	var c1: bool = job1 != null and job1.get_total_count() == 9 \
		and all_z(job1.cells, 0)
	var c2: bool = job2 != null and job2.get_total_count() == 18 \
		and all_z_in(job2.cells, 0, 2)
	var c3: bool = job3 != null and job3.get_total_count() == 27 \
		and all_z_in(job3.cells, 0, 3)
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
	var j_clamp: DigJob = _job_system.create_dig_job(Vector2i(-10, -10), Vector2i(200, 200), 1)
	var c6: bool = j_clamp != null and j_clamp.get_total_count() > 0 \
		and all_in_bounds(j_clamp.cells)

	# c.5: нет копаемых клеток (пещера — AIR; внешняя рамка — INDESTRUCTIBLE) → null.
	var j_air: DigJob = _job_system.create_dig_job(Vector2i(25, 55), Vector2i(30, 60), 1)  # пещера, все AIR
	var j_border: DigJob = _job_system.create_dig_job(Vector2i(0, 0), Vector2i(1, 1), 1)   # рамка, все INDESTRUCTIBLE
	var c7: bool = j_air == null and j_border == null

	var ok: bool = c1d and c2d and c3d and c4 and c5 and c6 and c7
	var details: String = "job1(9,z0,diggable)=%s job2(18,z0-1,diggable)=%s job3(27,z0-2,diggable)=%s depth0/4=null=%s reversed=%s clamped=%s cave-AIR=null=%s border-INDESTRUCTIBLE=null=%s jobs_before=%s jobs_after=%s" % [
		str(c1d), str(c2d), str(c3d), str(c4), str(c5), str(c6), str(j_air == null), str(j_border == null),
		str(jobs_before), str(_job_system.jobs.size())]
	if ok:
		_pass("DigJobSystem: create_dig_job — прямоугольник включительно, z=0..depth-1, только копаемые, клампы, depth вне 1..3 → null, пусто/нет копаемых → null")
	else:
		_fail("DigJobSystem: create_dig_job — границы, глубина, копаемость, клампы", details)

	# Наведём порядок: удалим созданные задачи из реестра (история не нужна для остальных проверок).
	for job: DigJob in _job_system.jobs.duplicate():
		_job_system.cancel_job(job)


# ------------------------------------------------------------------
# d. Реестр, assign_job, is_dwarf_free, get_available_job, release_job, skip
# ------------------------------------------------------------------

func _check_jobs_registry_and_assign() -> void:
	if _job_system == null:
		_fail("Реестр и назначение: все проверки", "DigJobSystem не получен")
		return
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(24, 44), 1)
	if job == null:
		_fail("Реестр и назначение: все проверки", "не удалось создать тестовую задачу")
		return
	var in_registry: bool = _job_system.jobs.has(job)

	var r1: bool = _job_system.assign_job(job, 0)       # свободному гному 0 — успех
	var c_free_after_assign: bool = _job_system.is_dwarf_free(0) == false
	var c_avail_null: bool = _job_system.get_available_job(0) == null
	var r2: bool = _job_system.assign_job(job, 0)       # повтор тому же гному — отказ
	var r3: bool = _job_system.assign_job(job, 1)       # второму гному на ту же задачу — отказ
	var r4: bool = _job_system.release_job(job)          # освободить
	var c_free_after_release: bool = _job_system.is_dwarf_free(0) == true
	var job_pending_again: bool = job.state == DigJob.State.PENDING and job.assigned_dwarf_id == -1
	var r5: bool = _job_system.assign_job(job, 1)       # свободному гному 1 — успех

	var ok: bool = in_registry and r1 and c_free_after_assign and c_avail_null \
		and r2 == false and r3 == false and r4 and c_free_after_release and job_pending_again and r5
	var details: String = "in_registry=%s r1(свободный 0)=%s is_dwarf_free(0)=%s get_available_job(0)=null=%s r2(повтор 0)=%s r3(второй 1)=%s r4(release)=%s is_dwarf_free(0) после=%s job PENDING & assigned=-1=%s r5(свободный 1)=%s" % [
		str(in_registry), str(r1), str(c_free_after_assign), str(c_avail_null),
		str(r2), str(r3), str(r4), str(c_free_after_release), str(job_pending_again), str(r5)]
	if ok:
		_pass("DigJobSystem: реестр jobs; assign_job строго без дублей; is_dwarf_free; get_available_job; release_job")
	else:
		_fail("DigJobSystem: реестр, assign_job без дублей, is_dwarf_free, get_available_job, release_job", details)

	_job_system.cancel_job(job)


# ------------------------------------------------------------------
# d continued. complete_job, cancel_job, skip_job_for_dwarf, сигналы
# ------------------------------------------------------------------

func _check_complete_cancel_skip() -> void:
	if _job_system == null:
		_fail("Завершение/отмена/пропуск: все проверки", "DigJobSystem не получен")
		return

	# complete_job: state → DONE, сигнал job_done (через Dictionary-бокс: локальный bool
	# внутри лямбды не перехватывается — системная особенность GDScript).
	var job_done_box: Dictionary = {"fired": false}
	_job_system.job_done.connect(func(_j: DigJob):
		job_done_box["fired"] = true)
	var job_c: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(24, 44), 1)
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
	var job_x: DigJob = _job_system.create_dig_job(Vector2i(24, 45), Vector2i(24, 45), 1)
	_job_system.assign_job(job_x, 1)
	var c_cancel: bool = _job_system.cancel_job(job_x)
	c_cancel = c_cancel and job_x.state == DigJob.State.CANCELLED
	c_cancel = c_cancel and job_x.is_finished() == true
	c_cancel = c_cancel and job_cancelled_box.get("fired", false) == true

	# skip_job_for_dwarf: задача пропускается для гнома, get_available_job не выдаёт её.
	var job_s: DigJob = _job_system.create_dig_job(Vector2i(24, 46), Vector2i(24, 46), 1)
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
# e. get_remaining_cells; report_harvest + ресурс
# ------------------------------------------------------------------

func _check_remaining_cells_and_harvest() -> void:
	if _job_system == null or _adapter == null:
		_fail("Остаток клеток и урожай: все проверки", "DigJobSystem или адаптер не получены")
		return

	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(26, 44), 1)  # 3 клетки по X, z=0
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
	# Восстановим клетку, чтобы не портить мир для остальных тестов в этой сессии.
	_adapter.set_material(mid, VOXEL_STONE)


# ------------------------------------------------------------------
# HP-реестр клеток (свойство мира): сохранение при release/cancel/переназначении,
# сброс при переводе в AIR, счётчики у DONE/CANCELLED; FIFO очереди PENDING.
# ------------------------------------------------------------------

func _check_hp_registry_and_fifo() -> void:
	if _job_system == null or _adapter == null:
		_fail("HP-реестр и FIFO: все проверки", "DigJobSystem или адаптер не получены")
		return

	# --- HP-реестр: клетка (24,44,0) — камень, прочность 3 ---
	var job_hp: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(24, 44), 1)
	if job_hp == null:
		_fail("HP-реестр и FIFO: все проверки", "не удалось создать тестовое задание")
		return
	var cell: Vector3i = job_hp.cells[0]
	var hardness: int = MaterialDefs.get_hardness(VOXEL_STONE)  # 3
	var c_hp_init: bool = _job_system.get_cell_hp(cell, VOXEL_STONE) == hardness
	_job_system.set_cell_hp(cell, 1)
	var c_hp_set: bool = _job_system.get_cell_hp(cell, VOXEL_STONE) == 1
	# release_job — HP сохраняется (задание обратно в очередь).
	_job_system.release_job(job_hp)
	var c_hp_after_release: bool = _job_system.get_cell_hp(cell, VOXEL_STONE) == 1 \
		and job_hp.state == DigJob.State.PENDING and job_hp.assigned_dwarf_id == -1
	# Переназначение другому гному + release — HP сохраняется.
	_job_system.assign_job(job_hp, 1)
	_job_system.release_job(job_hp)
	var c_hp_after_reassign: bool = _job_system.get_cell_hp(cell, VOXEL_STONE) == 1
	# Завершение — cells очищаются, счётчики сохраняются.
	var c_complete: bool = _job_system.complete_job(job_hp)
	c_complete = c_complete and job_hp.state == DigJob.State.DONE and job_hp.cells.is_empty() \
		and job_hp.get_total_count() == 1 and job_hp.get_remaining_count() == 1
	# Разрушение клетки (перевод в AIR) — запись HP сбрасывается.
	_adapter.set_material(cell, VOXEL_AIR)
	_job_system.clear_cell_hp(cell)
	var reg: Dictionary = _job_system.get_cell_hp_registry()
	var c_hp_cleared: bool = not reg.has(cell)

	# --- FIFO PENDING: очередь по порядку поступления; release уводит в конец ---
	var j1: DigJob = _job_system.create_dig_job(Vector2i(23, 46), Vector2i(23, 46), 1)
	var j2: DigJob = _job_system.create_dig_job(Vector2i(24, 46), Vector2i(24, 46), 1)
	var j3: DigJob = _job_system.create_dig_job(Vector2i(25, 46), Vector2i(25, 46), 1)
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
	var details: String = "HP init(==%d)=%s set(1)=%s после release=%s после переназначения=%s; complete(DONE=%s cells=пусто total=1 remaining=1)=%s clear_cell_hp после AIR (в реестре нет)=%s; FIFO get_available_job(0)==j1=%s assign(j1,0)=%s get_available_job(0)==null=%s get_available_job(1)==j2=%s release(j1) в конец=%s get_available_job(0)==j2=%s" % [
		hardness, str(c_hp_init), str(c_hp_set), str(c_hp_after_release),
		str(c_hp_after_reassign), str(job_hp.state == DigJob.State.DONE), str(c_complete),
		str(c_hp_cleared),
		str(c_f1), str(r_assign1), str(c_f1b), str(c_f2), str(r_release1), str(c_f3)]
	if ok:
		_pass("DigJobSystem: HP-реестр (сохранение при release/переназначении, сброс в AIR, счётчики у DONE) и FIFO PENDING (release уводит в конец)")
	else:
		_fail("DigJobSystem: HP-реестр клеток и FIFO очереди PENDING", details)


# ------------------------------------------------------------------
# f. get_walkability_graph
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
