class_name JobSystem
extends Node
## Диспетчер работ (ТЗ 5.5, этап 3): реестр задач, создание Dig-задач,
## назначение свободным гномам без двойного назначения, освобождение/отмена.
##
## Ключевые правила ТЗ:
##   - одна эксклюзивная задача НЕ назначается двум гномам одновременно;
##   - при потере доступа/цели/исполнителя задача освобождается (NEW/FAILED);
##   - выбор задачи свободным гномом — по приоритету, затем по id.
##
## Гном «свободен» = нет задачи в состояниях ASSIGNED/IN_PROGRESS с этим
## dwarf_id (см. is_dwarf_free).
##
## Связь со сценой (StarterGame): job_assigned → dwarf.assign_job;
## dwarf.job_complete → complete_job (DONE + освобождение гнома).

## Издаётся при создании задачи (DigMarker / другой источник приказа).
signal job_created(job: Job)
## Издаётся при успешном назначении задачи гному.
signal job_assigned(job: Job, dwarf_id: int)
## Издаётся при завершении задачи (гном выкопал все work_cells).
signal job_done(job: Job)
## Издаётся при провале задачи (освобождение без работы / потеря цели).
signal job_failed(job: Job)
## Издаётся при отмене задачи (игрок снял пометку до назначения гному).
signal job_cancelled(job: Job)

## Мир (voxel-данные, границы, поиск точек подхода). Задаётся сценой (StarterGame)
## или в редакторе; без него create_dig_job вернёт null.
@export var terrain: TerrainWorld

## Реестр задач (активные и ожидающие; DONE/CANCELLED удаляются из реестра).
var jobs: Array[Job] = []

## Счётчик уникальных идентификаторов задач (id выдаётся отсюда).
var _next_job_id: int = 0


## Создать Dig-задачу на область [area_min, area_max] (ячейки, включительно).
## Валидация: область в границах мира и содержит грунт (не-AIR ячейки).
## Заполняет work_cells ячейками грунта в области; work_position — первая
## достижимая клетка у поверхности области (эвристика TerrainWorld); если
## точки подхода нет — reachable=false, задача остаётся NEW с пометкой.
## Возвращает Job или null (область вне границ / без грунта / нет terrain).
func create_dig_job(area_min: Vector3i, area_max: Vector3i, priority: int = 0) -> Job:
	if terrain == null or terrain.voxel == null:
		push_warning("JobSystem: terrain не задан — Dig-задача не создана.")
		return null
	var size: Vector3i = terrain.voxel.get_size()
	# Валидация области: границы упорядочены и внутри мира.
	if area_min.x > area_max.x or area_min.y > area_max.y or area_min.z > area_max.z:
		return null
	if area_min.x < 0 or area_min.y < 0 or area_min.z < 0:
		return null
	if area_max.x >= size.x or area_max.y >= size.y or area_max.z >= size.z:
		return null
	# Сбор ячеек грунта (не-AIR) в области — work_cells.
	var cells: Array[Vector3i] = []
	for y in range(area_min.y, area_max.y + 1):
		for z in range(area_min.z, area_max.z + 1):
			for x in range(area_min.x, area_max.x + 1):
				if terrain.voxel.is_solid(x, y, z):
					cells.append(Vector3i(x, y, z))
	# Область должна содержать грунт.
	if cells.is_empty():
		return null
	var job := Job.new()
	job.id = _next_job_id
	_next_job_id += 1
	job.type = Job.JobType.DIG
	job.target_min = area_min
	job.target_max = area_max
	job.priority = priority
	job.state = Job.JobState.NEW
	job.assigned_dwarf_id = -1
	job.work_cells = cells
	# Точка подхода: первая достижимая AIR-клетка у поверхности области.
	var access: Vector3i = terrain.find_access_cell_near(cells)
	if access == TerrainWorld.NO_ACCESS_CELL:
		job.reachable = false
		job.work_position = Vector3.ZERO
	else:
		job.reachable = true
		job.work_position = terrain.cell_center(access)
	jobs.append(job)
	job_created.emit(job)
	return job


## Свободен ли гном: нет задачи в состояниях ASSIGNED/IN_PROGRESS с этим id.
func is_dwarf_free(dwarf_id: int) -> bool:
	for job: Job in jobs:
		if job.assigned_dwarf_id == dwarf_id \
				and (job.state == Job.JobState.ASSIGNED or job.state == Job.JobState.IN_PROGRESS):
			return false
	return true


## Лучшая доступная задача для свободного гнома: по приоритету (больше — выше),
## затем по id (меньше — раньше). Занятому гному — null. Задачи без точки
## подхода (reachable=false) не выдаются (остаются NEW с пометкой).
func get_available_job(dwarf_id: int) -> Job:
	if not is_dwarf_free(dwarf_id):
		return null
	var best: Job = null
	for job: Job in jobs:
		if job.state != Job.JobState.NEW or job.assigned_dwarf_id != -1:
			continue
		if not job.reachable:
			continue
		if best == null or job.priority > best.priority \
				or (job.priority == best.priority and job.id < best.id):
			best = job
	return best


## Назначить задачу гному. СТРОГО без двойного назначения: задача должна быть
## NEW и неназначенной (assigned_dwarf_id == -1), гном — свободным.
## Возвращает true при успехе (state → ASSIGNED, сигнал job_assigned).
func assign_job(dwarf_id: int, job: Job) -> bool:
	if job == null:
		return false
	if job.state != Job.JobState.NEW or job.assigned_dwarf_id != -1:
		return false
	if not is_dwarf_free(dwarf_id):
		return false
	job.state = Job.JobState.ASSIGNED
	job.assigned_dwarf_id = dwarf_id
	job_assigned.emit(job, dwarf_id)
	return true


## Освободить задачу: снять исполнителя; вернуть в очередь (NEW), либо перевести
## в FAILED, если копать уже нечего (все work_cells разрушены). Возвращает true,
## если задача была освобождена (не в DONE/FAILED/CANCELLED).
func release_job(job: Job) -> bool:
	if job == null:
		return false
	if job.state == Job.JobState.DONE or job.state == Job.JobState.FAILED \
			or job.state == Job.JobState.CANCELLED:
		return false
	job.assigned_dwarf_id = -1
	if terrain != null and terrain.voxel != null and _remaining_solid_cells(job).is_empty():
		# Работы не осталось — задача провалена (копать нечего).
		job.state = Job.JobState.FAILED
		job_failed.emit(job)
	else:
		job.state = Job.JobState.NEW
	return true


## Отменить задачу (игрок снял пометку до назначения): освободить исполнителя,
## удалить из реестра, состояние CANCELLED. Возвращает true, если отменена.
func cancel_job(job: Job) -> bool:
	if job == null:
		return false
	if job.state == Job.JobState.DONE or job.state == Job.JobState.FAILED \
			or job.state == Job.JobState.CANCELLED:
		return false
	job.assigned_dwarf_id = -1
	job.state = Job.JobState.CANCELLED
	jobs.erase(job)
	job_cancelled.emit(job)
	return true


## Завершить задачу (гном выкопал все work_cells): state → DONE, исполнитель
## освобождён, задача удалена из реестра активных. Возвращает true при успехе.
func complete_job(job: Job) -> bool:
	if job == null:
		return false
	if job.state == Job.JobState.DONE:
		return false
	job.state = Job.JobState.DONE
	job.assigned_dwarf_id = -1
	jobs.erase(job)
	job_done.emit(job)
	return true


## Неразрушенные (не-AIR) ячейки задачи с учётом текущих данных мира.
func _remaining_solid_cells(job: Job) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if terrain == null or terrain.voxel == null:
		return result
	for c: Vector3i in job.work_cells:
		if terrain.voxel.is_solid(c.x, c.y, c.z):
			result.append(c)
	return result