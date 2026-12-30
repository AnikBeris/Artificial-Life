class_name DigJobSystem
extends Node
## Диспетчер заданий на раскопку (вертикальный срез v0.9.0: level-spec §2, §3,
## §7; ТЗ-world-v2 §5.1, §5.2, §9).
##
## Назначение:
##   - create_dig_job(min_xy, max_xy, depth) — превращает выделение игрока
##     (прямоугольник в плоскости X/Y + глубина по Z 1..3 ряда от ПЕРЕДНЕГО)
##     в список целевых вокселей (x, y, z): прямоугольник включительно,
##     x/y клэмпятся по миру, z = 0..depth-1; в cells попадают только копаемые
##     материалы (MaterialDefs.is_diggable — AIR и INDESTRUCTIBLE исключаются).
##     Нет копаемых клеток (или depth вне 1..3, или адаптер не готов/мир ещё
##     не загружен is_world_loaded() == false) → null (никаких частичных
##     заданий из AIR-заглушек незагруженного мира);
##   - реестр заданий jobs (все созданные; DONE/CANCELLED остаются в
##     списке как история — исполнитель и пробы видят их состояние; у
##     завершённых заданий тяжёлый массив cells очищается (DigJob.drop_cells),
##     get_total_count/done_count/get_remaining_count остаются корректными);
##   - выдача и назначение: get_available_job(dwarf_id) / assign_job(job, dwarf_id)
##     СТРОГО без двойного назначения (задание PENDING с assigned = -1, гном
##     свободен — нет его задания в ASSIGNED/IN_PROGRESS); mark_in_progress,
##     complete_job, release_job, cancel_job (и псевдонимы complete/cancel).
##     Внутри — очередь PENDING (_pending_jobs) и карта занятых гномов
##     (_busy_dwarves), чтобы get_available_job не сканировал всю историю jobs;
##   - release_job(job) — если мир ещё не загружен (adapter == null или
##     !is_world_loaded()), задание просто возвращается в очередь (PENDING),
##     без трактовки get_remaining_cells()==[] как «всё выкопано» и без
##     ложного complete_job;
##   - реестр повреждений клеток (HP — свойство мира, а не экземпляра гнома):
##     get_cell_hp/set_cell_hp/clear_cell_hp/get_cell_hp_registry. WorldDwarf
##     берёт и сохраняет HP клетки в этом общем реестре; при разрушении клетки
##     (перевод в AIR) запись сбрасывается; при release/cancel/передаче задания
##     другому гному HP сохраняется;
##   - skip_job_for_dwarf(job, dwarf_id) — временно исключить задание для гнома,
##     который не нашёл достижимой рабочей позиции; пропуски сбрасываются при
##     изменении графа проходимости (version — после новых раскопок задание
##     снова пробуется);
##   - ресурсы (минимальный прототип level-spec §7.10): report_harvest() вызывается
##     исполнителем при разрушении клетки → счётчик harvested (ID материала →
##     количество) и сигнал resource_harvested(material, cell). Предметы/кучи и
##     переноска — следующий этап;
##   - общий граф проходимости сцены get_walkability_graph() (создаётся лениво
##     по адаптеру VoxelWorld.get_adapter() после загрузки мира).
##
## Связь с миром — ленивая, как у VoxelDigTool: узел живёт в сцене voxel_world
## (дочерний к VoxelWorld), адаптер берётся через VoxelWorld.get_adapter().
## Игровая логика работает с грунтом ТОЛЬКО через VoxelWorldAdapter.

## Издаётся при создании задания (create_dig_job).
signal job_created(job: DigJob)
## Издаётся при успешном назначении задания гному (assign_job).
signal job_assigned(job: DigJob, dwarf_id: int)
## Издаётся при завершении задания (complete_job: все клетки разрушены).
signal job_done(job: DigJob)
## Издаётся при отмене задания игроком (cancel_job).
signal job_cancelled(job: DigJob)
## Издаётся при разрушении клетки исполнителем (report_harvest): материал
## (ID MaterialDefs) и клетка (воксельные единицы).
signal resource_harvested(material: int, cell: Vector3i)

## Допустимая глубина раскопки по Z (ряды от переднего: 1 → z=0; 2 → z=0,1; 3 → z=0,1,2).
const DEPTH_MIN := 1
const DEPTH_MAX := 3

## Реестр заданий (все созданные; DONE/CANCELLED остаются как история).
var jobs: Array[DigJob] = []

## Счётчик добычи: ID материала (MaterialDefs) → количество разрушенных клеток.
var harvested: Dictionary = {}

## Граф проходимости сцены (RefCounted; создаётся лениво в get_walkability_graph).
var _walkability: WalkabilityGraph

## Пропуски заданий по гномам: ключ "dwarf_id:job_id" → true (см. skip_job_for_dwarf).
var _skipped: Dictionary = {}
## Версия графа, для которой актуальны пропуски _skipped.
var _skip_graph_version: int = -1

## Очередь заданий в состоянии PENDING (порядок поступления) — get_available_job
## идёт по ней, не сканируя всю историю jobs (DONE/CANCELLED).
var _pending_jobs: Array[DigJob] = []
## Занятые гномы: dwarf_id → DigJob в ASSIGNED/IN_PROGRESS (для is_dwarf_free).
var _busy_dwarves: Dictionary = {}
## Общий реестр повреждений клеток: Vector3i (клетка) → int (оставшееся HP).
## HP — свойство мира: сохраняется при release/cancel/передаче задания, общий
## для всех гномов; сбрасывается при разрушении клетки (перевод в AIR).
var _cell_hp: Dictionary = {}

var _next_job_id: int = 0
var _world: VoxelWorld
var _adapter: VoxelWorldAdapter


# --- Создание заданий ---

## Создать задание раскопки прямоугольника [area_min_xy, area_max_xy] (воксели
## XY, включительно; порядок углов не важен) на глубину depth рядов Z от
## переднего (1..3). В cells попадают только копаемые клетки
## (MaterialDefs.is_diggable), z = 0..depth-1. Возвращает DigJob или null:
## depth вне 1..3, адаптер не готов / мир ещё не загружен (is_world_loaded),
## нет ни одной копаемой клетки.
func create_dig_job(area_min_xy: Vector2i, area_max_xy: Vector2i, depth: int) -> DigJob:
	if depth < DEPTH_MIN or depth > DEPTH_MAX:
		return null
	var adapter := _get_adapter()
	if adapter == null or not adapter.is_world_loaded():
		return null
	var size: Vector3i = adapter.get_world_size()
	if size.x <= 0 or size.y <= 0 or size.z <= 0:
		return null
	# Упорядочить углы и клэмпнуть по миру: x [0..size.x-1], y [0..size.y-1].
	var x_min: int = clampi(mini(area_min_xy.x, area_max_xy.x), 0, size.x - 1)
	var x_max: int = clampi(maxi(area_min_xy.x, area_max_xy.x), 0, size.x - 1)
	var y_min: int = clampi(mini(area_min_xy.y, area_max_xy.y), 0, size.y - 1)
	var y_max: int = clampi(maxi(area_min_xy.y, area_max_xy.y), 0, size.y - 1)
	var z_count: int = mini(depth, size.z)
	var cells: Array[Vector3i] = []
	for z in range(z_count):
		for x in range(x_min, x_max + 1):
			for y in range(y_min, y_max + 1):
				var cell := Vector3i(x, y, z)
				if MaterialDefs.is_diggable(adapter.get_material(cell)):
					cells.append(cell)
	if cells.is_empty():
		return null
	var job := DigJob.new()
	job.id = _next_job_id
	_next_job_id += 1
	job.cells = cells
	job.total_count = cells.size()
	job.state = DigJob.State.PENDING
	job.assigned_dwarf_id = -1
	job.done_count = 0
	job.depth = depth
	job.area_min_xy = Vector2i(x_min, y_min)
	job.area_max_xy = Vector2i(x_max, y_max)
	jobs.append(job)
	_pending_jobs.append(job)
	job_created.emit(job)
	return job


# --- Назначение и жизненный цикл ---

## Свободен ли гном: нет задания в ASSIGNED/IN_PROGRESS с этим dwarf_id.
func is_dwarf_free(dwarf_id: int) -> bool:
	if _busy_dwarves.has(dwarf_id):
		var job: DigJob = _busy_dwarves[dwarf_id]
		if job != null and job.is_assigned() and job.assigned_dwarf_id == dwarf_id:
			return false
		_busy_dwarves.erase(dwarf_id)
	return true


## Доступное задание для свободного гнома: первое (по порядку очереди PENDING)
## в состоянии PENDING с assigned_dwarf_id == -1, не пропущенное этим гномом
## (skip_job_for_dwarf). Занятому гному — null. Само задание НЕ назначается
## (назначение — assign_job).
func get_available_job(dwarf_id: int) -> DigJob:
	if not is_dwarf_free(dwarf_id):
		return null
	_prune_skipped()
	var index := 0
	while index < _pending_jobs.size():
		var job: DigJob = _pending_jobs[index]
		if job == null or job.state != DigJob.State.PENDING or job.assigned_dwarf_id != -1:
			# Устаревшая запись очереди (уже назначено/завершено/отменено).
			_pending_jobs.remove_at(index)
			continue
		if _skipped.has(_skip_key(dwarf_id, job.id)):
			index += 1
			continue
		return job
	return null


## Назначить задание гному. СТРОГО без двойного назначения: задание должно
## быть PENDING и неназначенным (assigned_dwarf_id == -1), гном — свободным.
## Возвращает true при успехе (state → ASSIGNED, сигнал job_assigned).
func assign_job(job: DigJob, dwarf_id: int) -> bool:
	if job == null or dwarf_id < 0:
		return false
	if job.state != DigJob.State.PENDING or job.assigned_dwarf_id != -1:
		return false
	if not jobs.has(job):
		return false
	if not is_dwarf_free(dwarf_id):
		return false
	job.state = DigJob.State.ASSIGNED
	job.assigned_dwarf_id = dwarf_id
	_pending_jobs.erase(job)
	_busy_dwarves[dwarf_id] = job
	job_assigned.emit(job, dwarf_id)
	return true


## Отметить, что гном приступил к выполнению (ASSIGNED → IN_PROGRESS).
func mark_in_progress(job: DigJob) -> bool:
	if job == null or job.state != DigJob.State.ASSIGNED:
		return false
	job.state = DigJob.State.IN_PROGRESS
	return true


## Освободить задание (гном не смог приступить / потерял доступ): исполнитель
## снимается, задание возвращается в очередь (PENDING). Если мир загружен и
## копаемых клеток в задании не осталось — задание завершается (DONE).
## Пока мир не загружен (adapter == null или !is_world_loaded()), остаток
## клеток не оценивается: задание просто возвращается в очередь без
## ложного complete_job.
func release_job(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	job.assigned_dwarf_id = -1
	_release_busy_job(job)
	var adapter := _get_adapter()
	# Без готового/загруженного мира нельзя судить об остатке клеток (блоки
	# отдают AIR-заглушки) — просто в очередь, без complete.
	if adapter == null or not adapter.is_world_loaded():
		_set_pending(job)
		return true
	if get_remaining_cells(job).is_empty():
		job.state = DigJob.State.PENDING
		return complete_job(job)
	_set_pending(job)
	return true


## Завершить задание (все клетки разрушены): state → DONE, исполнитель снят,
## сигнал job_done. Задание остаётся в реестре jobs (история), тяжёлый массив
## cells очищается (total_count/done_count сохраняются).
func complete_job(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	job.state = DigJob.State.DONE
	job.assigned_dwarf_id = -1
	_pending_jobs.erase(job)
	_release_busy_job(job)
	job_done.emit(job)
	job.drop_cells()
	return true


## Псевдоним complete_job (короткая форма из контракта v0.9.0).
func complete(job: DigJob) -> bool:
	return complete_job(job)


## Отменить задание (игрок снял выделение/задание): state → CANCELLED,
## исполнитель снят, сигнал job_cancelled. Задание остаётся в реестре jobs
## (история), тяжёлый массив cells очищается (total_count/done_count сохраняются).
func cancel_job(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	job.assigned_dwarf_id = -1
	job.state = DigJob.State.CANCELLED
	_pending_jobs.erase(job)
	_release_busy_job(job)
	job_cancelled.emit(job)
	job.drop_cells()
	return true


## Псевдоним cancel_job (короткая форма из контракта v0.9.0).
func cancel(job: DigJob) -> bool:
	return cancel_job(job)


## Копаемые клетки задания по текущим данным мира (ещё не разрушенные и
## пригодные для копки). Используется исполнителем и release_job.
func get_remaining_cells(job: DigJob) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if job == null:
		return result
	var adapter := _get_adapter()
	if adapter == null:
		return result
	for cell: Vector3i in job.cells:
		if MaterialDefs.is_diggable(adapter.get_material(cell)):
			result.append(cell)
	return result


# --- Добыча (минимальный прототип ресурсов) ---

## Учёт добычи: клетка разрушена (вызывается исполнителем после успешного
## adapter.set_material(cell, AIR)). Увеличивает harvested[material] и эмитит
## resource_harvested(material, cell).
func report_harvest(material: int, cell: Vector3i) -> void:
	harvested[material] = int(harvested.get(material, 0)) + 1
	resource_harvested.emit(material, cell)


# --- Реестр повреждений клеток (HP — свойство мира) ---

## Оставшееся HP клетки из общего реестра. Если клетка ещё не повреждена
## (записи нет или hp <= 0) — инициализируется прочностью материала
## (MaterialDefs.get_hardness, минимум 1) и сохраняется. Отрицательное/
## недопустимое значение не возвращается.
func get_cell_hp(cell: Vector3i, material: int) -> int:
	var hp: int = int(_cell_hp.get(cell, 0))
	if hp <= 0:
		hp = maxi(1, MaterialDefs.get_hardness(material))
		_cell_hp[cell] = hp
	return hp


## Записать оставшееся HP клетки (hp <= 0 — запись сбрасывается).
func set_cell_hp(cell: Vector3i, hp: int) -> void:
	if hp <= 0:
		_cell_hp.erase(cell)
	else:
		_cell_hp[cell] = hp


## Сбросить запись HP клетки (клетка разрушена / переведена в AIR / стала
## некопаемой). HP клетки — свойство мира, поэтому сброс только при
## разрушении; release/cancel/передача задания HP сохраняют.
func clear_cell_hp(cell: Vector3i) -> void:
	_cell_hp.erase(cell)


## Общий словарь реестра HP (Vector3i → int) — для совместимости с публичным
## полем WorldDwarf.cell_hp (ссылка без копирования).
func get_cell_hp_registry() -> Dictionary:
	return _cell_hp


# --- Пропуски заданий гномами ---

## Временно пометить задание недоступным для конкретного гнома (гном не нашёл
## достижимой рабочей позиции). Пропуск действует до изменения графа
## проходимости (version) — после новых раскопок задание снова пробуется.
func skip_job_for_dwarf(job: DigJob, dwarf_id: int) -> void:
	if job == null:
		return
	_prune_skipped()
	_skipped[_skip_key(dwarf_id, job.id)] = true


# --- Граф проходимости сцены ---

## Общий граф проходимости сцены (RefCounted). Создаётся лениво; строится по
## адаптеру, как только мир загружен (до загрузки блоки отдают AIR — строить
## граф раньше нельзя). null — адаптер ещё не готов.
func get_walkability_graph() -> WalkabilityGraph:
	var adapter := _get_adapter()
	if adapter == null:
		return null
	if _walkability == null:
		_walkability = WalkabilityGraph.new()
	if not _walkability.is_built() and adapter.is_world_loaded():
		_walkability.build(adapter)
	return _walkability


# --- Внутреннее ---

## Вернуть задание в очередь PENDING (без дублей в очереди).
func _set_pending(job: DigJob) -> void:
	job.state = DigJob.State.PENDING
	if not _pending_jobs.has(job):
		_pending_jobs.append(job)


## Снять задание с занятого гнома (карта _busy_dwarves).
func _release_busy_job(job: DigJob) -> void:
	if job == null or _busy_dwarves.is_empty():
		return
	var to_erase: Array[int] = []
	for dwarf_id: int in _busy_dwarves.keys():
		if _busy_dwarves[dwarf_id] == job:
			to_erase.append(dwarf_id)
	for dwarf_id: int in to_erase:
		_busy_dwarves.erase(dwarf_id)


func _skip_key(dwarf_id: int, job_id: int) -> String:
	return "%d:%d" % [dwarf_id, job_id]


## Сбросить пропуски, если граф проходимости изменился (новые раскопки).
func _prune_skipped() -> void:
	var version := _current_graph_version()
	if version != _skip_graph_version:
		_skipped.clear()
		_skip_graph_version = version


func _current_graph_version() -> int:
	if _walkability != null:
		return _walkability.version
	return -1


## VoxelWorld — владелец мира: ищем вверх по родителям (узел может жить и в
## под-узле сцены).
func _get_world() -> VoxelWorld:
	if _world != null and is_instance_valid(_world):
		return _world
	var node: Node = get_parent()
	while node != null:
		if node is VoxelWorld:
			_world = node as VoxelWorld
			return _world
		node = node.get_parent()
	return null


## Адаптер мира (лениво, через VoxelWorld.get_adapter(); до готовности VoxelWorld — null).
func _get_adapter() -> VoxelWorldAdapter:
	if _adapter != null and is_instance_valid(_adapter):
		return _adapter
	var world := _get_world()
	if world == null:
		return null
	_adapter = world.get_adapter()
	return _adapter
