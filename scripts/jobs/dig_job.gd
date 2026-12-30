class_name DigJob
extends RefCounted
## Задание на раскопку области (вертикальный срез v0.9.0: level-spec §2, §3, §7;
## ТЗ-world-v2 §9 «Система заданий»).
##
## Задание — данные, а не узел сцены: DigJobSystem хранит реестр заданий,
## WorldDwarf берёт задание, идёт к рабочей позиции и копает клетки по одной.
## Новый класс (не путать с legacy Job из scripts/jobs/job.gd — старые сцены
## starter_map/terrain_demo не трогаются).
##
## Содержимое:
##   - id — уникальный номер (выдаёт DigJobSystem);
##   - cells — целевые воксели (x, y, z), уже отфильтрованные по копаемости
##     (только MaterialDefs.is_diggable; AIR и INDESTRUCTIBLE исключены);
##   - state — состояние жизненного цикла (см. State);
##   - assigned_dwarf_id — id назначенного гнома (-1 — не назначено);
##   - done_count — сколько клеток задания уже разрушено исполнителем;
##   - total_count — снимок общего числа клеток (cells.size() на момент
##     создания); сохраняется после очистки cells у завершённых заданий
##     (drop_cells — не хранить тяжёлый массив в истории DONE/CANCELLED);
##   - depth / area_min_xy / area_max_xy — параметры выделения игрока
##     (глубина по Z 1..3 ряда от переднего и прямоугольник XY включительно) —
##     для отладки, визуализации и будущего сохранения.
##
## Строгая типизация; сеттеры/геттеры — явный API для отладки/проверок.

## Состояния задания (ТЗ-world-v2 §9: pending / reserved / in_progress /
## completed / blocked / cancelled — в терминах проекта).
enum State {
	PENDING,     ## создано, ожидает исполнителя.
	ASSIGNED,    ## назначено гному, гном ещё не приступил.
	IN_PROGRESS, ## гном выполняет (идёт к рабочей позиции / копает).
	DONE,        ## выполнено (все клетки задания разрушены).
	BLOCKED,     ## работа невозможна (зарезервировано под будущую логику).
	CANCELLED,   ## отменено игроком.
}

## Уникальный идентификатор задания (-1 — не задан).
var id: int = -1

## Целевые воксели задания (воксельные единицы мира, порядок: z → x → y).
var cells: Array[Vector3i] = []

## Текущее состояние задания.
var state: State = State.PENDING

## Идентификатор назначенного гнома (-1 — задание свободно).
var assigned_dwarf_id: int = -1

## Сколько клеток задания уже разрушено (0..cells.size()).
var done_count: int = 0

## Снимок общего числа клеток задания (cells.size()). Сохраняется после
## drop_cells() у DONE/CANCELLED, чтобы get_total_count/get_remaining_count
## оставались корректными без хранения массива клеток.
var total_count: int = 0

## Глубина раскопки по Z: 1..3 ряда от переднего (z = 0..depth-1).
var depth: int = 1

## Прямоугольник выделения в плоскости X/Y (воксели, включительно).
var area_min_xy: Vector2i = Vector2i.ZERO
var area_max_xy: Vector2i = Vector2i.ZERO


## Задать/получить уникальный идентификатор задания.
func set_id(value: int) -> void:
	id = value


func get_id() -> int:
	return id


## Задать/получить список целевых клеток (копия массива).
func set_cells(value: Array[Vector3i]) -> void:
	cells = value.duplicate()
	total_count = cells.size()


func get_cells() -> Array[Vector3i]:
	return cells


## Задать/получить состояние задания.
func set_state(value: State) -> void:
	state = value


func get_state() -> State:
	return state


## Задать/получить id назначенного гнома (-1 — не назначено).
func set_assigned_dwarf_id(value: int) -> void:
	assigned_dwarf_id = value


func get_assigned_dwarf_id() -> int:
	return assigned_dwarf_id


## Задать/получить число разрушенных клеток задания.
func set_done_count(value: int) -> void:
	done_count = value


func get_done_count() -> int:
	return done_count


## Всего клеток в задании (с учётом снимка total_count после drop_cells).
func get_total_count() -> int:
	return maxi(total_count, cells.size())


## Сколько клеток задания ещё не разрушено (по счётчику).
func get_remaining_count() -> int:
	return maxi(0, get_total_count() - done_count)


## Очистить тяжёлый массив cells у завершённого задания (DONE/CANCELLED):
## общее число клеток сохраняется в total_count, состояние и счётчики
## (get_total_count / get_done_count / get_remaining_count) остаются корректными.
func drop_cells() -> void:
	if total_count < cells.size():
		total_count = cells.size()
	cells.clear()


## Завершено ли задание (DONE или CANCELLED — исполнитель больше не нужен).
func is_finished() -> bool:
	return state == State.DONE or state == State.CANCELLED


## Назначено ли задание гному (ASSIGNED или IN_PROGRESS).
func is_assigned() -> bool:
	return state == State.ASSIGNED or state == State.IN_PROGRESS
