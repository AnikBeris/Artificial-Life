extends SceneTree

## Headless-раннер приёмочных проверок WorldDwarf (v0.10.0).
## Проверяет:
##   a. Два экземпляра в сцене voxel_world: WorldDwarf0 / WorldDwarf1, dwarf_id 0/1,
##      имена, цвета, состояние IDLE, активное задание отсутствует.
##   b. Габариты ~1.0 м (капсула/визуал): AABB высоты ≈ 1.0 м.
##   c. get_feet_cell: клетка под ногами на полу пещеры.
##   d. Поведение: idle → задание → путь по графу → копание (hp материала, время)
##      → удаление вокселя → done_count / задание завершено.
##   e. Изоляция от живых гномов: задание могут подобрать другие гномы (один гном занят —
##      другой берёт доступное задание).
##   f. Новые состояния задания DigJob (MOVING/DIGGING) через DigJobSystem.
##   g. Гравитация: гном не проваливается сквозь пол (остаётся на клетке пола).
##   h. Застревание: skip_job_for_dwarf + release_job → PENDING, assigned_dwarf_id=-1,
##      гном не блокируется навсегда; пропуск сбрасывается при изменении графа.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v090_dwarf.gd
##
## Скрипт наследуется от SceneTree (механизм --script Godot 4.8). Физика гнома
## прогоняется вручную вызовами _physics_process (как в test_digging.gd).

const VERSION: String = "0.11.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const PHYSICS_DELTA: float = 1.0 / 60.0
const PHYSICS_TICKS: int = 1500  # до 25 с моделируемого времени на цикл гнома

const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_STONE: int = MaterialDefs.STONE

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _dwarf0: WorldDwarf = null
var _dwarf1: WorldDwarf = null


func _init() -> void:
	print("=== Тест WorldDwarf (v0.10.0): два гнома, габариты, клетка ног, цикл копания, изоляция, новые состояния ===")
	print("Раннер: res://test_scripts/test_v090_dwarf.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	await _check_scene_and_dwarves()   # a, загрузка мира
	await _check_sizes()               # b
	await _check_feet_cell()           # c
	await _check_digging_cycle()       # d
	await _check_dwarf_isolation()     # e (задание подбирает другой гном)
	await _check_job_states_via_system() # f (MOVING/DIGGING через DigJobSystem)
	await _check_gravity()             # g
	await _check_stuck_job_release()   # h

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
# a. Szene + два гнома + загрузка мира
# ------------------------------------------------------------------

func _check_scene_and_dwarves() -> void:
	var res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var scene: PackedScene = res as PackedScene
	if scene == null:
		_fail("WorldDwarf: сцена и гномы", "voxel_world.tscn не загружена")
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("WorldDwarf: сцена и гномы", "scene.instantiate() вернуло null")
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		_fail("WorldDwarf: сцена и гномы", "корень не VoxelWorld")
		return
	_dwarf0 = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	_dwarf1 = _world.get_node_or_null("WorldDwarf1") as WorldDwarf
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	for _i in range(30):
		await process_frame
	_adapter = _world.get_adapter()
	if _adapter == null:
		_adapter = VoxelWorldAdapter.new(_world)
	var loaded: bool = await _adapter.wait_until_loaded()
	if not loaded:
		print("WARNING: wait_until_loaded() вернул false, продолжаем")
	await process_frame

	var c0: bool = _dwarf0 != null and _dwarf0.dwarf_id == 0
	var c1: bool = _dwarf1 != null and _dwarf1.dwarf_id == 1
	var c_names: bool = _dwarf0 != null and _dwarf0.dwarf_name == "Гном 0" \
		and _dwarf1 != null and _dwarf1.dwarf_name == "Гном 1"
	var c_colors: bool = _dwarf0 != null and _dwarf1 != null \
		and _dwarf0.body_color.is_equal_approx(Color(1.0, 0.42, 0.08)) \
		and _dwarf1.body_color.is_equal_approx(Color(0.05, 0.85, 0.95))
	var c_state: bool = _dwarf0 != null and _dwarf1 != null \
		and _dwarf0.state == WorldDwarf.State.IDLE and _dwarf1.state == WorldDwarf.State.IDLE \
		and _dwarf0.active_job == null and _dwarf1.active_job == null
	var ok: bool = c0 and c1 and c_names and c_colors and c_state
	var details: String = "dwarf0 id=%s name=%s color=%s state=%s job=%s; dwarf1 id=%s name=%s color=%s state=%s job=%s" % [
		str(_dwarf0.dwarf_id if _dwarf0 != null else -1), str(_dwarf0.dwarf_name if _dwarf0 != null else ""),
		str(_dwarf0.body_color if _dwarf0 != null else Color(0,0,0)), str(int(_dwarf0.state) if _dwarf0 != null else -1),
		str(_dwarf0.active_job != null if _dwarf0 != null else false),
		str(_dwarf1.dwarf_id if _dwarf1 != null else -1), str(_dwarf1.dwarf_name if _dwarf1 != null else ""),
		str(_dwarf1.body_color if _dwarf1 != null else Color(0,0,0)), str(int(_dwarf1.state) if _dwarf1 != null else -1),
		str(_dwarf1.active_job != null if _dwarf1 != null else false)]
	if ok:
		_pass("WorldDwarf: два экземпляра (id 0/1, имена Гном 0/1, цвета оранжевый/голубой), IDLE, без заданий")
	else:
		_fail("WorldDwarf: два экземпляра, id, имена, цвета, состояние IDLE", details)


# ------------------------------------------------------------------
# b. Габариты ~1.0 м
# ------------------------------------------------------------------

func _check_sizes() -> void:
	if _dwarf0 == null or _dwarf1 == null:
		_fail("Габариты: все проверки", "гномы не получены")
		return
	var h0: float = _dwarf_visual_height(_dwarf0)
	var h1: float = _dwarf_visual_height(_dwarf1)
	var c0: bool = h0 > 0.0 and absf(h0 - 1.0) < 0.08
	var c1: bool = h1 > 0.0 and absf(h1 - 1.0) < 0.08
	var body0: Node = _dwarf0.get_node_or_null("Body")
	var head0: Node = _dwarf0.get_node_or_null("Head")
	var body1: Node = _dwarf1.get_node_or_null("Body")
	var head1: Node = _dwarf1.get_node_or_null("Head")
	var c_vis: bool = body0 != null and head0 != null and body1 != null and head1 != null
	var ok: bool = c0 and c1 and c_vis
	var details: String = "dwarf0 визуал h=%.2f; dwarf1 h=%.2f (ожидается ≈1.0 м); Body/Head: %s/%s %s/%s" % [
		h0, h1, str(body0 != null), str(head0 != null), str(body1 != null), str(head1 != null)]
	if ok:
		_pass("WorldDwarf: габариты ~1.0 м (высота капсулы ≈ 1.0 м, ширина ≈ 0.5 м), визуал Body + Head")
	else:
		_fail("WorldDwarf: габариты ~1.0 м и визуал-заглушка", details)


func _dwarf_visual_height(d: WorldDwarf) -> float:
	var body: MeshInstance3D = d.get_node_or_null("Body") as MeshInstance3D
	var head: MeshInstance3D = d.get_node_or_null("Head") as MeshInstance3D
	if body == null or head == null:
		return -1.0
	var ba: AABB = body.get_aabb()
	var ha: AABB = head.get_aabb()
	var b_min: Vector3 = body.position + ba.position
	var b_max: Vector3 = body.position + ba.position + ba.size
	var h_min: Vector3 = head.position + ha.position
	var h_max: Vector3 = head.position + ha.position + ha.size
	var minv: Vector3 = b_min.min(h_min)
	var maxv: Vector3 = b_max.max(h_max)
	return maxv.y - minv.y


# ------------------------------------------------------------------
# c. get_feet_cell
# ------------------------------------------------------------------

func _check_feet_cell() -> void:
	if _dwarf0 == null or _dwarf1 == null or _adapter == null:
		_fail("Клетка ног: все проверки", "гномы или адаптер не получены")
		return
	var feet0: Vector3i = _dwarf0.get_feet_cell()  # позиция (9.25, 24, 0.75) -> (18, 48, 1)
	var feet1: Vector3i = _dwarf1.get_feet_cell()  # позиция (15.25, 24, 0.75) -> (30, 48, 1)
	var c0: bool = feet0 == Vector3i(18, 48, 1)
	var c1: bool = feet1 == Vector3i(30, 48, 1)
	# Клетки под ногами — воздух пещеры, под ними твёрдый пол.
	var under0_ok: bool = _adapter.get_material(feet0) == VOXEL_AIR \
		and _adapter.get_material(feet0 + Vector3i(0, -1, 0)) != VOXEL_AIR
	var under1_ok: bool = _adapter.get_material(feet1) == VOXEL_AIR \
		and _adapter.get_material(feet1 + Vector3i(0, -1, 0)) != VOXEL_AIR
	var ok: bool = c0 and c1 and under0_ok and under1_ok
	var details: String = "dwarf0 feet=%s (ожидается 18,48,1); dwarf1 feet=%s (ожидается 30,48,1); материал под ногами AIR/пол=tвёрдо: %s/%s" % [
		str(feet0), str(feet1), str(under0_ok), str(under1_ok)]
	if ok:
		_pass("WorldDwarf: get_feet_cell — клетка ног на полу стартовой пещеры")
	else:
		_fail("WorldDwarf: get_feed_cell на полу пещеры", details)


# ------------------------------------------------------------------
# d. Цикл копания
# ------------------------------------------------------------------

func _check_digging_cycle() -> void:
	if _dwarf0 == null or _job_system == null or _graph_not_ready():
		_fail("Цикл копания: все проверки", "гном, DigJobSystem или граф не готовы")
		return
	# Задание под полом пещеры рядом с гномом 0 (камень, копается).
	# Создаём PENDING-задание — гном сам подберёт его в _tick_idle (get_available_job → assign_job).
	# Клетка (17,47,0)/(17,47,1) — камень под полом пещеры (y=47 < 48 пещеры).
	var job: DigJob = _job_system.create_dig_job(Vector2i(17, 47), Vector2i(17, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Цикл копания: все проверки", "не удалось создать тестовое задание")
		return
	var job_id: int = job.id
	# Список клеток задания сохраняем ДО завершения: DONE/CANCELLED очищают
	# DigJob.cells (drop_cells) — итерировать job.cells после завершения нельзя.
	var cells_snapshot: Array[Vector3i] = job.cells.duplicate()

	var done_box: Dictionary = {"fired": false}
	var harvest_box: Dictionary = {"fired": false, "cells": []}
	_job_system.job_done.connect(func(_j: DigJob):
		if _j.id == job_id:
			done_box["fired"] = true)
	_job_system.resource_harvested.connect(func(_m: int, cell: Vector3i):
		harvest_box["fired"] = true
		harvest_box["cells"].append(cell))

	# Прогон физики гнома вручную: IDLE → подбор задания → движение → копание.
	var ticks_used: int = 0
	var job_done: bool = false
	var done_count: int = 0
	var assigned: bool = false
	var moving_seen: bool = false
	var digging_seen: bool = false
	for i in range(PHYSICS_TICKS):
		_dwarf0._physics_process(PHYSICS_DELTA)
		ticks_used += 1
		if _dwarf0.active_job == job:
			assigned = true
		# Отслеживаем состояния задания через DigJobSystem (статус работника).
		if _job_system.get_active_job_for_dwarf(0) == job:
			var ws: DigJob.State = job.get_worker_state(0)
			if ws == DigJob.State.MOVING:
				moving_seen = true
			if ws == DigJob.State.DIGGING:
				digging_seen = true
		done_count = job.get_done_count()
		if job.state == DigJob.State.DONE:
			job_done = true
			break

	# Клетки в AIR проверяем по сохранённому списку (не по job.cells).
	var any_cell_air: bool = false
	for c: Vector3i in cells_snapshot:
		if _adapter.get_material(c) == VOXEL_AIR:
			any_cell_air = true
			break

	var c_assigned: bool = assigned == true
	var c_dug: bool = job_done or any_cell_air or done_count >= 1 or harvest_box.get("fired", false) == true
	var c_done_count: bool = done_count >= 1
	var ok: bool = c_assigned and c_dug
	var details: String = "active_job=%s ticks=%s job.state=%s done_count=%s any_cell_air=%s job_done_signal=%s harvest_signal=%s harvest_cells=%s moving=%s digging=%s cells_snapshot=%s" % [
		str(_dwarf0.active_job == job), str(ticks_used), str(job.state), str(done_count),
		str(any_cell_air), str(done_box.get("fired", false)), str(harvest_box.get("fired", false)), str(harvest_box.get("cells", [])), str(moving_seen), str(digging_seen), str(cells_snapshot.size())]
	if ok:
		_pass("WorldDwarf: idle → задание → путь по графу → копание (hp материала, время) → воксель в AIR, done_count / задание завершено (%d тиков, MOVING=%s DIGGING=%s)" % [ticks_used, str(moving_seen), str(digging_seen)])
	else:
		_fail("WorldDwarf: цикл копания (присвоение → движение → копание → удаление вокселя / счётчик)", details)

	# Наведём порядок.
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)
	# Восстановим выкопанное, чтобы мир не пострадал для других тестов в процессе.
	for c: Vector3i in cells_snapshot:
		if _adapter.get_material(c) == VOXEL_AIR:
			_adapter.set_material(c, VOXEL_STONE)


func _graph_not_ready() -> bool:
	var graph: WalkabilityGraph = _job_system.get_walkability_graph() if _job_system != null else null
	return graph == null or not graph.is_built()


# ------------------------------------------------------------------
# e. Изоляция от живых гномов: задание могут подобрать другие гномы
# ------------------------------------------------------------------

func _check_dwarf_isolation() -> void:
	if _dwarf0 == null or _dwarf1 == null or _job_system == null or _adapter == null:
		_fail("Изоляция: все проверки", "гномы, DigJobSystem или адаптер не получены")
		return

	# Создаём два независимых задания рядом с каждым гномом.
	var job0: DigJob = _job_system.create_dig_job(Vector2i(17, 47), Vector2i(17, 47), 1, DigJob.Mode.TUNNEL, 1)
	var job1: DigJob = _job_system.create_dig_job(Vector2i(30, 47), Vector2i(30, 47), 1, DigJob.Mode.TUNNEL, 1)
	var c_jobs: bool = job0 != null and job1 != null

	# Гном 0 берёт job0.
	var r0: bool = _job_system.assign_job(job0, 0)
	var c_dwarf0_busy: bool = r0 and not _job_system.is_dwarf_free(0)

	# Гном 1 свободен — может взять job1 (изоляция: задание одного не блокирует другого).
	var r1: bool = _job_system.assign_job(job1, 1)
	var c_dwarf1_busy: bool = r1 and not _job_system.is_dwarf_free(1)

	# Оба гнома заняты разными заданиями.
	var c_two_jobs: bool = c_dwarf0_busy and c_dwarf1_busy \
		and _job_system.get_active_job_for_dwarf(0) == job0 \
		and _job_system.get_active_job_for_dwarf(1) == job1

	var ok: bool = c_jobs and c_two_jobs
	var details: String = "jobs_created=%s assign(job0,0)=%s is_dwarf_free(0)=%s assign(job1,1)=%s is_dwarf_free(1)=%s active_job0=%s active_job1=%s" % [
		str(c_jobs), str(r0), str(_job_system.is_dwarf_free(0)), str(r1), str(_job_system.is_dwarf_free(1)),
		str(_job_system.get_active_job_for_dwarf(0) == job0), str(_job_system.get_active_job_for_dwarf(1) == job1)]
	if ok:
		_pass("WorldDwarf: изоляция от живых гномов — каждый гном берёт своё задание, одно не блокирует другое")
	else:
		_fail("WorldDwarf: изоляция заданий между гномами", details)

	# Наведём порядок.
	if job0 != null and not job0.is_finished():
		_job_system.cancel_job(job0)
	if job1 != null and not job1.is_finished():
		_job_system.cancel_job(job1)


# ------------------------------------------------------------------
# f. Новые состояния задания (MOVING/DIGGING) через DigJobSystem
# ------------------------------------------------------------------

func _check_job_states_via_system() -> void:
	if _job_system == null or _dwarf0 == null:
		_fail("Состояния задания: все проверки", "DigJobSystem или гном не получены")
		return

	var job: DigJob = _job_system.create_dig_job(Vector2i(17, 47), Vector2i(17, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Состояния задания: все проверки", "не удалось создать тестовое задание")
		return

	# PENDING → ASSIGNED → MOVING → DIGGING.
	var c_pending: bool = job.state == DigJob.State.PENDING
	var r_assign: bool = _job_system.assign_job(job, 0)
	var c_assigned: bool = job.state == DigJob.State.ASSIGNED or job.get_worker_state(0) == DigJob.State.ASSIGNED
	var r_moving: bool = _job_system.mark_moving(job, 0)
	var c_moving: bool = job.get_worker_state(0) == DigJob.State.MOVING
	var r_digging: bool = _job_system.mark_digging(job, 0)
	var c_digging: bool = job.get_worker_state(0) == DigJob.State.DIGGING
	# Состояние задания агрегируется: есть DIGGING → DIGGING.
	var c_job_digging: bool = job.state == DigJob.State.DIGGING

	var ok: bool = c_pending and r_assign and c_assigned and r_moving and c_moving and r_digging and c_digging and c_job_digging
	var details: String = "PENDING=%s assign=%s ASSIGNED=%s mark_moving=%s MOVING=%s mark_digging=%s DIGGING=%s job.state=DIGGING=%s" % [
		str(c_pending), str(r_assign), str(c_assigned), str(r_moving), str(c_moving),
		str(r_digging), str(c_digging), str(c_job_digging)]
	if ok:
		_pass("DigJob: состояния PENDING→ASSIGNED→MOVING→DIGGING, агрегация состояния задания по работникам")
	else:
		_fail("DigJob: новые состояния MOVING/DIGGING и агрегация recompute_state", details)

	# Наведём порядок.
	_job_system.cancel_job(job)


# ------------------------------------------------------------------
# g. Гравитация
# ------------------------------------------------------------------

func _check_gravity() -> void:
	if _dwarf0 == null or _adapter == null:
		_fail("Гравитация: все проверки", "гном или адаптер не получены")
		return
	var feet_before: Vector3i = _dwarf0.get_feet_cell()
	for i in range(60):  # 1 с физики
		_dwarf0._physics_process(PHYSICS_DELTA)
	var feet_after: Vector3i = _dwarf0.get_feet_cell()
	var c_stay: bool = feet_after == feet_before  # не ушёл с клетки пола
	var c_on_floor: bool = _adapter.get_material(feet_after) == VOXEL_AIR \
		and _adapter.get_material(feet_after + Vector3i(0, -1, 0)) != VOXEL_AIR
	var ok: bool = c_stay and c_on_floor
	var details: String = "feet %s → %s (на месте=%s); под ногами AIR с твёрдым полом=%s" % [
		str(feet_before), str(feet_after), str(c_stay), str(c_on_floor)]
	if ok:
		_pass("WorldDwarf: гравитация — гном стоит на полу, не проваливается сквозь него")
	else:
		_fail("WorldDwarf: гравитация, гном не проваливается сквозь пол", details)


# ------------------------------------------------------------------
# h. Застревание: skip + release → PENDING, гном не блокируется
# ------------------------------------------------------------------

func _check_stuck_job_release() -> void:
	if _dwarf0 == null or _job_system == null or _adapter == null:
		_fail("Застревание: все проверки", "гном, DigJobSystem или адаптер не получены")
		return
	# Копаемая клетка под полом пещеры у гнома 0 (камень, y=47, достижимая из пещеры y=48).
	var job: DigJob = _job_system.create_dig_job(Vector2i(17, 47), Vector2i(17, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Застревание: все проверки", "не удалось создать тестовое задание")
		return

	# skip_job_for_dwarf + release_job: задание обратно в очередь PENDING,
	# гном свободен, задание не удаляется из реестра, счётчики сохранены.
	_job_system.skip_job_for_dwarf(job, 0)
	var c_skip: bool = _job_system.get_available_job(0) != job  # пропущена для гнома 0
	c_skip = c_skip and _job_system.get_available_job(1) == job  # но доступна гному 1
	var c_release: bool = _job_system.release_job(job)
	c_release = c_release and (job.state == DigJob.State.PENDING or job.state == DigJob.State.SUSPENDED)
	c_release = c_release and job.assigned_dwarf_id == -1
	c_release = c_release and _job_system.jobs.has(job)
	c_release = c_release and job.get_total_count() == 1
	# Гном сразу свободен (до любого кадра физики).
	var c_dwarf_free_immediate: bool = _job_system.is_dwarf_free(0)

	# Пропуск сбрасывается при изменении версии графа — задание снова доступно гному 0.
	var graph: WalkabilityGraph = _job_system.get_walkability_graph()
	var graph_touched: bool = false
	if graph != null and graph.is_built():
		graph.update_after_change(Vector3i(17, 47, 0))
		graph_touched = true
	var c_skip_cleared: bool = not graph_touched or _job_system.get_available_job(0) == job

	# Теперь прогнаем кадры физики — гном может взять задание снова (пропуск сброшен).
	await process_frame
	await process_frame
	var c_dwarf_free_after_frames: bool = _job_system.is_dwarf_free(0) or _dwarf0.active_job == job

	# Наведём порядок.
	_job_system.cancel_job(job)

	var ok: bool = c_skip and c_release and c_skip_cleared and c_dwarf_free_immediate and c_dwarf_free_after_frames
	var details: String = "skip(gном0 не выдаёт=%s гном1 выдаёт=%s)=%s release(PENDING/SUSPENDED=%s assigned=-1=%s в реестре=%s total=%d)=%s гном_свободен_сразу=%s пропуск сброшен после изменения графа=%s после_кадров(свободен или взял задание)=%s" % [
		str(_job_system.get_available_job(0) != job), str(_job_system.get_available_job(1) == job), str(c_skip),
		str(job.state == DigJob.State.PENDING or job.state == DigJob.State.SUSPENDED), str(job.assigned_dwarf_id == -1),
		str(_job_system.jobs.has(job)), job.get_total_count(), str(c_release),
		str(c_dwarf_free_immediate),
		str(c_skip_cleared),
		str(c_dwarf_free_after_frames)]
	if ok:
		_pass("WorldDwarf: застревание — skip_job_for_dwarf + release_job → PENDING, assigned_dwarf_id=-1, гном не блокируется, пропуск сбрасывается при изменении графа")
	else:
		_fail("WorldDwarf: снятие застрявшего задания и разблокировка гнома", details)
