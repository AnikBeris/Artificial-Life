class_name Job
extends RefCounted
## Задача (работа) для гнома — единица диспетчера JobSystem (ТЗ 5.5, этап 3).
##
## Задача — данные, а не узел сцены: JobSystem хранит реестр задач, гном
## выполняет их в _physics_process. Для Dig-задач:
##   - work_cells — перечень ячеек грунта, подлежащих постепенному разрушению;
##   - work_position — точка подхода гнома (центр AIR-клетки у поверхности
##     области), обновляется по мере копания;
##   - target_min/target_max — границы целевой области (ячейки, включительно).
##
## Строгая типизация; сеттеры/геттеры — для явного API при отладке/сохранениях.

## Типы работ MVP (ТЗ 5.5).
enum JobType {
	DIG,  ## раскопать объём/участок.
	HAUL, ## перенести предмет/строительный комплект (этап 6).
	BUILD, ## строительные работы (этап 5+).
	IDLE, ## ожидание (заглушка).
}

## Состояния задачи.
enum JobState {
	NEW,         ## создана, в очереди, не назначена.
	ASSIGNED,    ## назначена гному, гном ещё не приступил.
	IN_PROGRESS, ## гном выполняет (подход/копка).
	DONE,        ## выполнена (все work_cells разрушены).
	FAILED,      ## провалена (потеря цели/исполнителя, копать нечего).
	CANCELLED,   ## отменена (игрок снял пометку до назначения).
}

## Уникальный идентификатор (выдаётся счётчиком JobSystem).
var id: int = -1

## Тип работы.
var type: JobType = JobType.IDLE

## Минимальная граница целевой области (ячейки, включительно).
var target_min := Vector3i.ZERO

## Максимальная граница целевой области (ячейки, включительно).
var target_max := Vector3i.ZERO

## Точка подхода гнома (мировые координаты — центр AIR-клетки у области).
var work_position := Vector3.ZERO

## Есть ли доступная точка подхода (false — область недоступна, задача ждёт;
## см. ТЗ 5.6: «иначе job остаётся NEW с пометкой»).
var reachable := false

## Приоритет: больше — выше очередность выбора свободным гномом.
var priority: int = 0

## Текущее состояние.
var state: JobState = JobState.NEW

## Идентификатор назначенного гнома (-1 — задача не назначена).
var assigned_dwarf_id: int = -1

## Ячейки-цели (для Dig — грунт в области), заполняются при создании.
var work_cells: Array[Vector3i] = []


## Задать/получить уникальный идентификатор задачи.
func set_id(value: int) -> void:
	id = value


func get_id() -> int:
	return id


## Задать/получить тип работы.
func set_type(value: JobType) -> void:
	type = value


func get_type() -> JobType:
	return type


## Задать/получить минимальную границу целевой области.
func set_target_min(value: Vector3i) -> void:
	target_min = value


func get_target_min() -> Vector3i:
	return target_min


## Задать/получить максимальную границу целевой области.
func set_target_max(value: Vector3i) -> void:
	target_max = value


func get_target_max() -> Vector3i:
	return target_max


## Задать/получить точку подхода гнома.
func set_work_position(value: Vector3) -> void:
	work_position = value


func get_work_position() -> Vector3:
	return work_position


## Задать/получить признак доступности точки подхода.
func set_reachable(value: bool) -> void:
	reachable = value


func is_reachable() -> bool:
	return reachable


## Задать/получить приоритет.
func set_priority(value: int) -> void:
	priority = value


func get_priority() -> int:
	return priority


## Задать/получить состояние задачи.
func set_state(value: JobState) -> void:
	state = value


func get_state() -> JobState:
	return state


## Задать/получить идентификатор назначенного гнома (-1 — не назначена).
func set_assigned_dwarf_id(value: int) -> void:
	assigned_dwarf_id = value


func get_assigned_dwarf_id() -> int:
	return assigned_dwarf_id


## Задать/получить перечень ячеек-целей.
func set_work_cells(value: Array[Vector3i]) -> void:
	work_cells = value


func get_work_cells() -> Array[Vector3i]:
	return work_cells