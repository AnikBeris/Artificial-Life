class_name StarterGame
extends Node3D
## Скрипт сцены starter_map: связывает гномов, JobSystem и DigMarker в игровой
## цикл прототипа копания (ТЗ 5.6, этап 3).
##
## Схема связи гном ↔ JobSystem (прототип, прямые вызовы через сигналы сцены):
##   1. DigMarker ставит пометку → JobSystem.create_dig_job → job_created;
##   2. StarterGame назначает свободным гномам лучшие доступные задачи
##      (get_available_job → assign_job → job_assigned);
##   3. job_assigned → dwarf.assign_job(job) — гном приступает (APPROACH → DIG);
##   4. гном выкапывает все work_cells → издаёт job_complete → StarterGame
##      вызывает JobSystem.complete_job (DONE + освобождение гнома) →
##      job_done → следующим свободным гномам назначаются оставшиеся задачи.
##
## Гном «свободен» = нет задачи ASSIGNED/IN_PROGRESS с его dwarf_id (JobSystem).

# Диспетчер работ сцены (создаётся при необходимости).
var _job_system: JobSystem

# Менеджер гномов сцены.
var _manager: DwarfManager

# Инструмент игрока сцены (создаётся при необходимости).
var _marker: DigMarker


func _ready() -> void:
	var terrain := get_node_or_null("TerrainWorld") as TerrainWorld
	_manager = get_node_or_null("DwarfManager") as DwarfManager
	_job_system = get_node_or_null("JobSystem") as JobSystem
	_marker = get_node_or_null("DigMarker") as DigMarker
	# Создать недостающие системы (сцена может быть собрана вручную без них).
	if _job_system == null:
		_job_system = JobSystem.new()
		_job_system.name = "JobSystem"
		add_child(_job_system)
	if _marker == null:
		_marker = DigMarker.new()
		_marker.name = "DigMarker"
		add_child(_marker)
	# Внедрить зависимости.
	if terrain != null:
		_job_system.terrain = terrain
		_marker.terrain = terrain
	_marker.job_system = _job_system
	# Гномы: ссылка на грунт (для dig_cell) и сигнал завершения задачи.
	if _manager != null:
		for dwarf: Dwarf in _manager.dwarves:
			dwarf.terrain = terrain
			dwarf.job_complete.connect(_on_dwarf_job_complete)
	# Связка диспетчера и гномов.
	_job_system.job_assigned.connect(_on_job_assigned)
	_job_system.job_created.connect(_on_job_event)
	_job_system.job_done.connect(_on_job_event)
	_job_system.job_failed.connect(_on_job_event)
	_job_system.job_cancelled.connect(_on_job_event)
	# Начальное назначение (на случай уже созданных задач при старте).
	_try_assign_pending()


## Задача назначена гному — гном приступает к выполнению (копает).
func _on_job_assigned(job: Job, dwarf_id: int) -> void:
	var dwarf := _find_dwarf(dwarf_id)
	if dwarf != null:
		dwarf.assign_job(job)


## Гном завершил задачу — диспетчер отмечает DONE и освобождает гнома.
func _on_dwarf_job_complete(job: Job) -> void:
	_job_system.complete_job(job)


## Задача создана/завершена/провалена/отменена — попытаться назначить
## оставшиеся задачи свободным гномам.
func _on_job_event(_job: Job) -> void:
	_try_assign_pending()


## Назначить каждому свободному гному лучшую доступную задачу (по приоритету,
## затем по id). Занятые гномы пропускаются.
func _try_assign_pending() -> void:
	if _manager == null or _job_system == null:
		return
	for dwarf: Dwarf in _manager.dwarves:
		if not _job_system.is_dwarf_free(dwarf.dwarf_id):
			continue
		var job := _job_system.get_available_job(dwarf.dwarf_id)
		if job != null:
			_job_system.assign_job(dwarf.dwarf_id, job)


## Найти гнома по dwarf_id (null — нет).
func _find_dwarf(dwarf_id: int) -> Dwarf:
	if _manager == null:
		return null
	for dwarf: Dwarf in _manager.dwarves:
		if dwarf.dwarf_id == dwarf_id:
			return dwarf
	return null