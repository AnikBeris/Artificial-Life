class_name DigJob
extends RefCounted
## Задание на раскопку области (v0.10.0 «Система копания гномами»; level-spec
## §2, §3, §7; ТЗ-world-v2 §9 «Система заданий»).
##
## Задание — данные, а не узел сцены: DigJobSystem хранит реестр заданий,
## WorldDwarf берёт задание, идёт к рабочей позиции и копает клетки по одной.
## Новый класс (не путать с legacy Job из scripts/jobs/job.gd — старые сцены
## starter_map/terrain_demo не трогаются).
##
## v0.10.0:
##   - состояния жизненного цикла: PENDING / ASSIGNED / MOVING / DIGGING /
##     SUSPENDED / BLOCKED / DONE / CANCELLED (см. State);
##   - НЕСКОЛЬКО гномов могут работать над разными клетками одной большой
##     области: workers — назначенные гномы, worker_states — состояние каждого
##     (ASSIGNED/MOVING/DIGGING); состояние задания агрегируется
##     recompute_state(): есть копающий → DIGGING, иначе есть идущий → MOVING,
##     иначе ASSIGNED;
##   - резервирование клеток: cell_claims (Vector3i → dwarf_id) — одна клетка
##     не назначается двум гномам; claim_cell/release_cell/release_dwarf_cells,
##     get_unclaimed_cells/get_claimed_cells/is_cell_claimed/is_claimed_by;
##   - режим-кисть mode (v0.11.0: TUNNEL / SMALL_CAVE / MEDIUM_CAVE /
##     LARGE_CAVE) и высота выработки height_cells от нижней кромки
##     выделенного прямоугольника XY; размеры кистей (ширина × высота ×
##     глубина по Z) — статические константы и get_mode_* API:
##   - cells — оставшиеся целевые клетки (разрушенная клетка удаляется из cells
##     в mark_cell_done; total_count — снимок общего числа клеток на момент
##     создания, done_count — сколько разрушено; get_remaining_count() =
##     total_count - done_count).
##
## Строгая типизация; сеттеры/геттеры — явный API для отладки/проверок.

## Режим-кисть раскопки (v0.11.0 «Кисти, пещеры, лазание»): размеры кисти
## (ширина X × высота Y × глубина Z) задаются константами режима:
##   TUNNEL       — тоннель 3×3×2: 3×3 в плоскости X/Y, глубина 2 ряда (z=0..1);
##                  задний ряд z=2 остаётся задней стенкой;
##   SMALL_CAVE   — малая пещера: внутренность 5×4, глубина 4;
##   MEDIUM_CAVE  — средняя пещера: внутренность 7×6, глубина 6;
##   LARGE_CAVE   — большая пещера: внутренность 9×6, глубина 6.
## Глубина пещер 4/6/6 — параметр кисти «на будущее»: пока мир 3 ряда Z,
## фактические ряды задания = min(глубина кисти, world_z) (см. get_mode_rows).
enum Mode { TUNNEL, SMALL_CAVE, MEDIUM_CAVE, LARGE_CAVE }

## Ширина кистей в вокселях (по X).
const TUNNEL_WIDTH := 3
const SMALL_CAVE_WIDTH := 5
const MEDIUM_CAVE_WIDTH := 7
const LARGE_CAVE_WIDTH := 9
## Высота кистей в вокселях (по Y; 1 воксель = 0.5 м).
const TUNNEL_HEIGHT := 3
const SMALL_CAVE_HEIGHT := 4
const MEDIUM_CAVE_HEIGHT := 6
const LARGE_CAVE_HEIGHT := 6
## Глубина кистей в вокселях (по Z; параметр кисти, клампится по размеру мира).
const TUNNEL_DEPTH := 2
const SMALL_CAVE_DEPTH := 4
const MEDIUM_CAVE_DEPTH := 6
const LARGE_CAVE_DEPTH := 6

## Состояния задания (ТЗ v0.10.0):
enum State {
	PENDING,    ## создано, ожидает исполнителя.
	ASSIGNED,   ## назначено гному (гномы взяли задание, ещё не в пути).
	MOVING,     ## хотя бы один гном идёт к рабочей позиции.
	DIGGING,    ## хотя бы один гном копает.
	SUSPENDED,  ## оставшиеся клетки временно недоступны (нет подхода); при появлении доступа → PENDING.
	BLOCKED,    ## оставшиеся клетки в принципе некопаемые/запрещены.
	DONE,       ## выполнено (все клетки задания разрушены).
	CANCELLED,  ## отменено игроком.
}

## Нет исполнителя/резерва.
const NO_WORKER := -1

## Уникальный идентификатор задания (-1 — не задан).
var id: int = -1

## Оставшиеся целевые воксели задания (воксельные единицы мира; разрушенные
## клетки удаляются из списка в mark_cell_done).
var cells: Array[Vector3i] = []

## Текущее состояние задания.
var state: State = State.PENDING

## Идентификатор основного назначенного гнома (-1 — задание свободно);
## для нескольких работников — первый в списке workers.
var assigned_dwarf_id: int = -1

## Сколько клеток задания уже разрушено.
var done_count: int = 0

## Снимок общего числа клеток задания (cells.size() на момент создания).
## Сохраняется после удаления разрушенных клеток и drop_cells().
var total_count: int = 0

## Глубина раскопки по Z: 1..3 ряда от переднего.
var depth: int = 1

## Ряд Z начала блока раскопки (v0.10.0, P1-1): задание копает ряды
## z = z_start..z_start+depth-1 (z_start клампится так, чтобы блок depth рядов
## влез в мир; по умолчанию 0 — от переднего ряда).
var z_start: int = 0

## Прямоугольник выделения в плоскости X/Y (воксели, включительно): после
## создания задания — фактический объём выработки (x_min..x_max, y_bottom..y_top).
var area_min_xy: Vector2i = Vector2i.ZERO
var area_max_xy: Vector2i = Vector2i.ZERO

## Режим раскопки (высота выработки от нижней кромки выделения).
var mode: Mode = Mode.TUNNEL

## Высота выработки в вокселях (снимок высоты режима с учётом клампа по миру).
var height_cells: int = TUNNEL_HEIGHT

## Назначенные гномы (может быть несколько на одну область).
var workers: Array[int] = []

## Состояния назначенных гномов: dwarf_id → State (ASSIGNED/MOVING/DIGGING).
var worker_states: Dictionary = {}

## Резерв клеток: Vector3i (клетка) → int (dwarf_id). Одна клетка — не более
## чем одному гному; разные гномы работают над разными клетками задания.
var cell_claims: Dictionary = {}


# --- Статические помощники режимов ---

## Ширина режима-кисти в вокселях (TUNNEL 3, SMALL_CAVE 5, MEDIUM_CAVE 7,
## LARGE_CAVE 9).
static func get_mode_width(value: int) -> int:
	match value:
		Mode.SMALL_CAVE:
			return SMALL_CAVE_WIDTH
		Mode.MEDIUM_CAVE:
			return MEDIUM_CAVE_WIDTH
		Mode.LARGE_CAVE:
			return LARGE_CAVE_WIDTH
		_:
			return TUNNEL_WIDTH


## Высота режима-кисти в вокселях (TUNNEL 3, SMALL_CAVE 4, MEDIUM_CAVE 6,
## LARGE_CAVE 6).
static func get_mode_height(value: int) -> int:
	match value:
		Mode.SMALL_CAVE:
			return SMALL_CAVE_HEIGHT
		Mode.MEDIUM_CAVE:
			return MEDIUM_CAVE_HEIGHT
		Mode.LARGE_CAVE:
			return LARGE_CAVE_HEIGHT
		_:
			return TUNNEL_HEIGHT


## Глубина режима-кисти по Z в вокселях (TUNNEL 2, SMALL_CAVE 4, MEDIUM_CAVE 6,
## LARGE_CAVE 6) — параметр кисти; фактические ряды = min(depth, world_z).
static func get_mode_depth(value: int) -> int:
	match value:
		Mode.SMALL_CAVE:
			return SMALL_CAVE_DEPTH
		Mode.MEDIUM_CAVE:
			return MEDIUM_CAVE_DEPTH
		Mode.LARGE_CAVE:
			return LARGE_CAVE_DEPTH
		_:
			return TUNNEL_DEPTH


## Фактическое число рядов Z задания/штампа: min(глубина кисти, world_z)
## (мир 3 ряда → пещеры 4/6/6 занимают все 3 ряда z=0..2, тоннель — z=0..1).
static func get_mode_rows(value: int, world_z: int) -> int:
	var rows_z: int = maxi(1, world_z)
	return clampi(mini(get_mode_depth(value), rows_z), 1, rows_z)


## Русское имя режима-кисти (для HUD/превью/подсказок).
static func get_mode_name(value: int) -> String:
	match value:
		Mode.SMALL_CAVE:
			return "Малая пещера"
		Mode.MEDIUM_CAVE:
			return "Средняя пещера"
		Mode.LARGE_CAVE:
			return "Большая пещера"
		_:
			return "Тоннель"


## Строка размеров кисти «Ш×В×Г» в вокселях: «3×3×2», «5×4×4», «7×6×6», «9×6×6».
static func get_mode_size_text(value: int) -> String:
	return "%d×%d×%d" % [
		get_mode_width(value), get_mode_height(value), get_mode_depth(value)]


## Габарит штампа с оболочкой в плоскости XY (клетки): тоннель — внутренность
## 3×3; пещеры — внутренний прямоугольник + оболочка толщиной 1 воксель с
## каждой стороны: (width + 2)×(height + 2) (5×4 → 7×6, 7×6 → 9×8, 9×6 → 11×8).
## Используется для шага drag-штампов (P2-1), чтобы соседние пещеры не
## перекрывались оболочкой.
static func get_footprint_size(value: int) -> Vector2i:
	var w: int = get_mode_width(value)
	var h: int = get_mode_height(value)
	if is_cave(value):
		return Vector2i(w + 2, h + 2)
	return Vector2i(w, h)


## Пещерная ли это кисть (SMALL_CAVE / MEDIUM_CAVE / LARGE_CAVE): true для
## пещер (ставят оболочку/основание), false для TUNNEL.
static func is_cave(value: int) -> bool:
	return value == Mode.SMALL_CAVE or value == Mode.MEDIUM_CAVE \
		or value == Mode.LARGE_CAVE


## Левый-нижний угол внутреннего прямоугольника штампа (x_min, y_min) для
## клетки-якоря anchor (клетка под курсором):
##   TUNNEL     — 3×3 с центром в клетке курсора (anchor - 1 по X и Y);
##   пещеры     — нижняя кромка на уровне клетки курсора (y_min = anchor.y),
##                центр по X на курсоре (anchor.x - width/2; ширина нечётная).
static func get_stamp_origin(anchor: Vector2i, value: int) -> Vector2i:
	var w: int = get_mode_width(value)
	var h: int = get_mode_height(value)
	if is_cave(value):
		return Vector2i(anchor.x - w / 2, anchor.y)
	return Vector2i(anchor.x - w / 2, anchor.y - h / 2)


# --- id / cells / state ---

## Задать/получить уникальный идентификатор задания.
func set_id(value: int) -> void:
	id = value


func get_id() -> int:
	return id


## Задать/получить список целевых клеток (копия массива). Резерв клеток
## сбрасывается (новый список клеток).
func set_cells(value: Array[Vector3i]) -> void:
	cells = value.duplicate()
	total_count = cells.size()
	cell_claims.clear()


func get_cells() -> Array[Vector3i]:
	return cells


## Удалить клетку из активного списка (клетка разрушена) и учесть её в
## done_count; её резерв снимается. total_count (снимок) не меняется.
func mark_cell_done(cell: Vector3i) -> void:
	cell_claims.erase(cell)
	if not cells.has(cell):
		return
	cells.erase(cell)
	done_count += 1


## Задать/получить состояние задания.
func set_state(value: State) -> void:
	state = value


func get_state() -> State:
	return state


## Задать/получить id основного назначенного гнома (-1 — не назначено).
func set_assigned_dwarf_id(value: int) -> void:
	assigned_dwarf_id = value


func get_assigned_dwarf_id() -> int:
	return assigned_dwarf_id


## Задать/получить число разрушенных клеток задания.
func set_done_count(value: int) -> void:
	done_count = value


func get_done_count() -> int:
	return done_count


## Всего клеток в задании (снимок total_count).
func get_total_count() -> int:
	return maxi(total_count, cells.size() + done_count)


## Сколько клеток задания ещё не разрушено (по счётчику).
func get_remaining_count() -> int:
	return maxi(0, get_total_count() - done_count)


## Очистить тяжёлый массив cells и резерв у завершённого задания
## (DONE/CANCELLED): общее число клеток сохраняется в total_count, состояние и
## счётчики (get_total_count / get_done_count / get_remaining_count) остаются
## корректными.
func drop_cells() -> void:
	if total_count < cells.size() + done_count:
		total_count = cells.size() + done_count
	cells.clear()
	cell_claims.clear()


## Завершено ли задание (DONE или CANCELLED — исполнитель больше не нужен).
func is_finished() -> bool:
	return state == State.DONE or state == State.CANCELLED


## Назначено ли задание гному (ASSIGNED / MOVING / DIGGING или есть workers).
func is_assigned() -> bool:
	if not workers.is_empty():
		return true
	return state == State.ASSIGNED or state == State.MOVING or state == State.DIGGING


## Приостановлено ли задание (временно нет доступного подхода).
func is_suspended() -> bool:
	return state == State.SUSPENDED


## Заблокировано ли задание (оставшиеся клетки некопаемые/запрещены).
func is_blocked() -> bool:
	return state == State.BLOCKED


# --- Работники (несколько гномов на одно задание) ---

## Добавить гнома в список работников задания (состояние ASSIGNED).
func add_worker(dwarf_id: int) -> bool:
	if dwarf_id < 0 or workers.has(dwarf_id):
		return false
	workers.append(dwarf_id)
	worker_states[dwarf_id] = State.ASSIGNED
	if assigned_dwarf_id == NO_WORKER:
		assigned_dwarf_id = dwarf_id
	return true


## Убрать гнома из списка работников (его состояние сбрасывается).
func remove_worker(dwarf_id: int) -> bool:
	if not workers.has(dwarf_id):
		return false
	workers.erase(dwarf_id)
	worker_states.erase(dwarf_id)
	if assigned_dwarf_id == dwarf_id:
		assigned_dwarf_id = workers[0] if not workers.is_empty() else NO_WORKER
	return true


## Назначен ли гном на это задание.
func has_worker(dwarf_id: int) -> bool:
	return workers.has(dwarf_id)


## Задать состояние работника (ASSIGNED / MOVING / DIGGING).
func set_worker_state(dwarf_id: int, value: State) -> bool:
	if not worker_states.has(dwarf_id):
		return false
	worker_states[dwarf_id] = value
	return true


## Состояние работника (ASSIGNED, если не задано).
func get_worker_state(dwarf_id: int) -> State:
	if not worker_states.has(dwarf_id):
		return State.ASSIGNED
	return worker_states[dwarf_id] as State


## Пересчитать агрегированное состояние задания по работникам: есть копающий →
## DIGGING, иначе есть идущий → MOVING, иначе (есть работники) → ASSIGNED;
## без работников → PENDING. Терминальные/приостановленные/заблокированные
## состояния не меняются.
func recompute_state() -> State:
	if state == State.DONE or state == State.CANCELLED \
			or state == State.BLOCKED or state == State.SUSPENDED:
		return state
	if workers.is_empty():
		state = State.PENDING
		return state
	var has_digging: bool = false
	var has_moving: bool = false
	for dwarf_id: int in workers:
		var worker_state: State = get_worker_state(dwarf_id)
		if worker_state == State.DIGGING:
			has_digging = true
		elif worker_state == State.MOVING:
			has_moving = true
	if has_digging:
		state = State.DIGGING
	elif has_moving:
		state = State.MOVING
	else:
		state = State.ASSIGNED
	return state


# --- Резервирование клеток (claim) ---

## Зарезервировать клетку задания за гномом. Клетка должна быть в списке
## cells; клетка, уже занятая другим гномом, не резервируется (false);
## повторный резерв той же клетки тем же гномом — true (идемпотентно).
func claim_cell(cell: Vector3i, dwarf_id: int) -> bool:
	if dwarf_id < 0 or not cells.has(cell):
		return false
	if cell_claims.has(cell):
		return int(cell_claims[cell]) == dwarf_id
	cell_claims[cell] = dwarf_id
	return true


## Снять резерв с клетки (true — резерв был).
func release_cell(cell: Vector3i) -> bool:
	if not cell_claims.has(cell):
		return false
	cell_claims.erase(cell)
	return true


## Снять все резервы гнома (число снятых).
func release_dwarf_cells(dwarf_id: int) -> int:
	var released: int = 0
	for key: Vector3i in cell_claims.keys():
		if int(cell_claims[key]) == dwarf_id:
			cell_claims.erase(key)
			released += 1
	return released


## Занята ли клетка (любым гномом).
func is_cell_claimed(cell: Vector3i) -> bool:
	return cell_claims.has(cell)


## id гнома, зарезервировавшего клетку (-1 — не занята).
func get_cell_claim(cell: Vector3i) -> int:
	if not cell_claims.has(cell):
		return NO_WORKER
	return int(cell_claims[cell])


## Зарезервирована ли клетка именно этим гномом.
func is_claimed_by(cell: Vector3i, dwarf_id: int) -> bool:
	return cell_claims.has(cell) and int(cell_claims[cell]) == dwarf_id


## Незанятые клетки задания (без резерва; порядок cells).
func get_unclaimed_cells() -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	for cell: Vector3i in cells:
		if not cell_claims.has(cell):
			result.append(cell)
	return result


## Занятые клетки: dwarf_id >= 0 — только этим гномом; -1 — всеми гномами.
func get_claimed_cells(dwarf_id: int = NO_WORKER) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	for cell: Vector3i in cells:
		if not cell_claims.has(cell):
			continue
		if dwarf_id == NO_WORKER or int(cell_claims[cell]) == dwarf_id:
			result.append(cell)
	return result
