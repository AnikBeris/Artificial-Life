class_name WorldDwarf
extends CharacterBody3D
## Гном нового воксельного мира (вертикальный срез v0.9.0: level-spec §2, §3,
## §7; ТЗ-world-v2 §5.2, §6). Новый класс (legacy Dwarf из scripts/characters/
## dwarf.gd обслуживает старую сцену starter_map и не трогается).
##
## Визуал-заглушка (как DummyMannequin): капсула-тело + сфера-голова, рост
## 1.0 м, ширина 0.5 м; контрастный unshaded-цвет (оранжевый/голубой); Label3D
## с именем («Гном 0», «Гном 1») над головой. Начало координат узла — СТУПНИ
## (низ капсулы), поэтому position.y = 24.0 — пол стартовой пещеры, центр
## капсулы 24.48.
##
## Коллизия (CapsuleShape3D r=0.2, h=0.96, центр на +0.48 — верх 0.96 м, в
## коридоре 2 вокселя = 1.0 м остаётся запас 0.04 м; ширина 0.4 м в проходе
## 0.5 м):
##   - collision_layer = 4 (слой 3, бит 2): СВОЙ слой гномов. НЕ слой 2:
##     terrain.collision_layer = 3 (слои 1 и 2), слой 2 — выделенный слой лучей
##     по грунту (VoxelWorldAdapter.raycast_surface использует маску 2), гном
##     на слое 2 перехватывал бы лучи по грунту. Проверено зондом: луч с маской
##     2 сквозь гнома попадает в грунт, луч с маской 4 — в гнома;
##   - collision_mask = 1 (PHYSICS_LAYER_GENERAL — слой terrain): гном
##     сталкивается с грунтом (слой 1 terrain) и не сталкивается с другими
##     гномами (слой 3) — как в legacy-прототипе; сквозь невыкопанную породу
##     не проходит (move_and_slide + коллизии terrain). Статический terrain
##     своей маской (1) слой 3 не проверяет — для статики это не важно.
##
## Состояния (state):
##   IDLE    — стоит; если мир загружен и граф построен — берёт доступное
##             задание у DigJobSystem (get_available_job → assign_job);
##   MOVING  — идёт по пути из WalkabilityGraph (массив стоячих позиций) к
##             рабочей позиции у цели; скорость speed (м/с); подъём на ступеньку
##             (след. узел y+1) — вертикальная составляющая step_up_speed, пока
##             корпус ниже целевой высоты (move_and_slide скользит по стенке
##             ступеньки); спуск — гравитация;
##   DIGGING — стоит на рабочей позиции, бьёт по целевой клетке каждые
##             hit_interval с (первый удар — через hit_interval после прихода);
##             HP клетки — свойство мира: хранится в общем реестре DigJobSystem
##             (get_cell_hp/set_cell_hp, инициализируется из
##             MaterialDefs.get_hardness), общий для всех гномов и заданий;
##             каждый удар hp -= 1; hp <= 0 → adapter.set_material(cell, AIR) →
##             реестр HP клетки сбрасывается (clear_cell_hp) →
##             graph.update_after_change(cell) →
##             DigJobSystem.report_harvest(material, cell) (harvested++ и сигнал
##             resource_harvested) → job.done_count++ → следующая клетка задания.
##             Следующая цель после разрушения выбирается ДЕШЕВО (без полного
##             перебора/BFS): соседняя оставшаяся клетка задания у текущей
##             рабочей позиции; полное перепланирование — только если такой нет.
##             Если копаемых клеток не осталось — job DONE → IDLE. Если клетки
##             остались, но недостижимы по графу (стена/другой компонент) —
##             задание освобождается и помечается пропущенным для этого гнома
##             (skip_job_for_dwarf) → IDLE: гном НЕ копает сквозь стену.
##
## Застревание в MOVING (движение меньше STUCK_MOVE_EPS за STUCK_TIMEOUT с):
## задание помечается пропущенным для этого гнома (skip_job_for_dwarf) и
## освобождается (release_job → PENDING: его может взять другой гном/игрок) —
## гном возвращается в IDLE и берёт другое задание; бесконечного цикла
## «MOVING с тем же путём» и вечной блокировки задания нет.
## Публичное поле cell_hp — тот же общий реестр DigJobSystem (ссылка), fallback —
## локальный словарь, если DigJobSystem в сцене отсутствует.
##
## Гравитация — physics/3d/default_gravity по -Y. Пока мир не загружен
## (adapter.is_world_loaded() == false), гном заморожен (velocity = 0): иначе
## падал бы сквозь ещё не загруженные блоки terrain.
##
## Связи — ленивые, из сцены/родителя (как у прежних компонентов):
##   - VoxelWorld — вверх по родителям; адаптер — world.get_adapter();
##   - DigJobSystem — sibling-узел "DigJobSystem" мира (get_node_or_null);
##   - WalkabilityGraph — общий граф сцены у DigJobSystem.get_walkability_graph()
##     (fallback — собственный граф по адаптеру).
## Гном не копает клетки вне зоны доступа: цель выбирается только через
## graph.find_work_for_cells (стоячая позиция-сосед клетки, достижимая по A*),
## маршрут — graph.find_path, движение — только по узлам графа.

enum State { IDLE, MOVING, DIGGING }

## Результат планирования следующей цели (внутреннее).
enum PlanResult {
	OK,          ## цель выбрана, маршрут построен / уже на рабочей позиции.
	DONE,        ## копаемых клеток в задании не осталось.
	UNREACHABLE, ## клетки остались, но недостижимы из текущей позиции.
	NOT_READY,   ## мир/граф не готовы или гном не на узле графа — повторить позже.
}

## Нет клетки (нет цели / рабочей позиции).
const INVALID_CELL := Vector3i(-1, -1, -1)

## Слой коллизии гнома: слой 3 (бит 2 → 4). НЕ слой 2 (маска лучей по грунту).
const COLLISION_LAYER := 4
## Маска коллизий: слой 1 — общий физический слой terrain (пол/стены).
const COLLISION_MASK: int = VoxelWorld.PHYSICS_LAYER_GENERAL

## Габариты визуала (как у DummyMannequin): рост 1.0 м, ширина/глубина 0.5 м.
const HEIGHT_M := 1.0
const WIDTH_M := 0.5
const DEPTH_M := 0.5
## Доля меньшей из ширины/глубины, приходящаяся на радиус головы (0.28·0.5 = 0.14 м).
const HEAD_RADIUS_RATIO := 0.28
## Просвет между макушкой и подписью, метры.
const LABEL_GAP_M := 0.08
## Размер шрифта подписи (пиксели) и размер пикселя (метры).
const LABEL_FONT_SIZE := 40
const LABEL_PIXEL_SIZE := 0.005
const LABEL_OUTLINE_SIZE := 8

## Капсула коллизии: радиус 0.2 м, высота 0.96 м (верх 0.96 < 1.0 м — запас
## под потолком коридора 2 вокселя), центр на половине высоты над ступнями.
const CAPSULE_RADIUS := 0.2
const CAPSULE_HEIGHT := 0.96

## Допуск клетки ступней: погрешность физики на границе ряда (24.0 ± 1e-4)
## не должна сдвигать клетку на ряд вниз.
const FEET_EPS := 0.03
## Горизонтальный допуск прибытия в центр узла, метры.
const ARRIVE_FLAT_EPS := 0.04
## Допуск «корпус ниже целевой высоты» для подъёма на ступеньку, метры.
const ARRIVE_VERTICAL_EPS := 0.03
## Допуск высоты при фиксации прибытия на узел, метры.
const ARRIVE_FLOOR_EPS := 0.08
## Застревание в MOVING: движение меньше STUCK_MOVE_EPS за STUCK_TIMEOUT с.
const STUCK_TIMEOUT := 1.5
const STUCK_MOVE_EPS := 0.01
## Пауза IDLE после неудачного планирования (освобождение задания), с.
const IDLE_COOLDOWN := 0.3

## Уникальный идентификатор гнома (0, 1, ...).
@export var dwarf_id: int = 0
## Имя гнома (Label3D над головой): «Гном 0», «Гном 1».
@export var dwarf_name: String = "Гном 0"
## Основной цвет визуала-заглушки (контрастный: оранжевый/голубой).
@export var body_color: Color = Color(1.0, 0.42, 0.08)
## Скорость перемещения по маршруту, м/с (1.5–2 м/с).
@export var speed: float = 1.8
## Интервал удара по целевой клетке в DIGGING, с.
@export var hit_interval: float = 0.8
## Вертикальная скорость подъёма на ступеньку 0.5 м, м/с.
@export var step_up_speed: float = 2.4

## Текущее состояние.
var state: State = State.IDLE
## Активное задание (null — гном свободен).
var active_job: DigJob
## Текущая цель копания (клетка задания; INVALID_CELL — цель не выбрана).
var dig_target: Vector3i = INVALID_CELL
## Рабочая стоячая позиция для dig_target (INVALID_CELL — не выбрана).
var work_position: Vector3i = INVALID_CELL
## HP клеток: Vector3i → int. Ссылка на общий реестр DigJobSystem (HP — свойство
## мира, не экземпляра гнома); если DigJobSystem недоступен — локальный fallback.
var cell_hp: Dictionary:
	get:
		var job_system := _get_job_system()
		if job_system != null:
			return job_system.get_cell_hp_registry()
		return _local_cell_hp
	set(value):
		var job_system := _get_job_system()
		if job_system == null:
			_local_cell_hp = value
			return
		var registry: Dictionary = job_system.get_cell_hp_registry()
		if is_same(value, registry):
			return
		registry.clear()
		registry.merge(value, true)
## Текущий маршрут по стоячим позициям графа: [текущий узел, ..., рабочая позиция].
var path: Array[Vector3i] = []

var _local_cell_hp: Dictionary = {}
var _path_index: int = 0
var _hit_timer: float = 0.0
var _idle_cooldown: float = 0.0
var _stuck_timer: float = 0.0
var _last_position: Vector3 = Vector3.ZERO
var _gravity: float = 9.8
var _world: VoxelWorld
var _job_system: DigJobSystem
var _graph: WalkabilityGraph


func _ready() -> void:
	collision_layer = COLLISION_LAYER
	collision_mask = COLLISION_MASK
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	_last_position = global_position
	_build_visual()
	_build_collision()


func _physics_process(delta: float) -> void:
	# Мир ещё грузится: не двигаемся и не падаем сквозь незагруженные блоки.
	var adapter := _get_adapter()
	if adapter == null or not adapter.is_world_loaded():
		velocity = Vector3.ZERO
		return
	_apply_gravity(delta)
	match state:
		State.IDLE:
			_tick_idle(delta)
		State.MOVING:
			_tick_moving(delta)
		State.DIGGING:
			_tick_digging(delta)
	move_and_slide()


## Мировая позиция ступней для стоячей клетки (центр по X/Z, низ по Y).
static func feet_world_position(cell: Vector3i) -> Vector3:
	return Vector3(
		(float(cell.x) + 0.5) * VoxelWorld.VOXEL_SIZE,
		float(cell.y) * VoxelWorld.VOXEL_SIZE,
		(float(cell.z) + 0.5) * VoxelWorld.VOXEL_SIZE)


## Стоячая клетка под ступнями гнома (по текущей мировой позиции).
func get_feet_cell() -> Vector3i:
	return _feet_cell()


## Гравитация по -Y; на полу отрицательная вертикальная скорость гасится.
func _apply_gravity(delta: float) -> void:
	if is_on_floor():
		if velocity.y < 0.0:
			velocity.y = 0.0
	else:
		velocity.y -= _gravity * delta


# --- Состояния ---

## IDLE: взять доступное задание и начать его планирование.
func _tick_idle(delta: float) -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	if _idle_cooldown > 0.0:
		_idle_cooldown -= delta
		return
	var job_system := _get_job_system()
	if job_system == null:
		return
	# Ленивая постройка общего графа проходимости (после загрузки мира).
	var graph := job_system.get_walkability_graph()
	if graph == null or not graph.is_built():
		return
	var job: DigJob = job_system.get_available_job(dwarf_id)
	if job == null:
		return
	if not job_system.assign_job(job, dwarf_id):
		return
	active_job = job
	_clear_dig_state()
	_handle_plan_result(_plan_next_target())


## MOVING: движение по узлам маршрута к рабочей позиции.
func _tick_moving(delta: float) -> void:
	if active_job == null or active_job.is_finished():
		_reset_to_idle()
		return
	if path.is_empty() or _path_index >= path.size() - 1:
		_arrive_at_work()
		return
	var next_cell: Vector3i = path[_path_index + 1]
	var target: Vector3 = feet_world_position(next_cell)
	var to_target: Vector3 = target - global_position
	var flat := Vector2(to_target.x, to_target.z)
	var flat_distance: float = flat.length()
	# Горизонтальное движение к центру следующего узла.
	if flat_distance > ARRIVE_FLAT_EPS:
		var direction: Vector2 = flat / flat_distance
		velocity.x = direction.x * speed
		velocity.z = direction.y * speed
	else:
		velocity.x = 0.0
		velocity.z = 0.0
	# Подъём на ступеньку (следующий узел выше): пока корпус ниже целевой
	# высоты — толкаем вверх; move_and_slide скользит по стенке ступеньки, пока
	# низ капсулы не поднимется над её верхом. Спуск — обычная гравитация.
	if target.y - global_position.y > ARRIVE_VERTICAL_EPS:
		velocity.y = step_up_speed
	# Прибыли в следующий узел: по горизонтали в центре клетки, на полу, на
	# высоте целевой клетки.
	if flat_distance <= ARRIVE_FLAT_EPS and is_on_floor() \
			and absf(global_position.y - target.y) <= ARRIVE_FLOOR_EPS:
		_path_index += 1
		if _path_index >= path.size() - 1:
			_arrive_at_work()
			return
	# Защита от застревания (устаревший граф / неожиданное препятствие).
	if global_position.distance_to(_last_position) < STUCK_MOVE_EPS:
		_stuck_timer += delta
	else:
		_stuck_timer = 0.0
	_last_position = global_position
	if _stuck_timer >= STUCK_TIMEOUT:
		_stuck_timer = 0.0
		_abandon_stuck_job()


## DIGGING: удары по цели с интервалом hit_interval, разрушение клетки.
func _tick_digging(delta: float) -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	if active_job == null or active_job.is_finished():
		_reset_to_idle()
		return
	var adapter := _get_adapter()
	if adapter == null:
		_reset_to_idle()
		return
	# Гном должен стоять на своей рабочей позиции; если сбился (например,
	# выпал из проходимой зоны) — перепланировать.
	if not is_on_floor() or _feet_cell() != work_position:
		_handle_plan_result(_plan_next_target())
		return
	# Цель могла стать некопаемой (её уже выкопали) — перевыбрать.
	if dig_target == INVALID_CELL or not MaterialDefs.is_diggable(adapter.get_material(dig_target)):
		if dig_target != INVALID_CELL:
			_clear_cell_hp(dig_target)
		_handle_plan_result(_plan_next_target())
		return
	_hit_timer += delta
	if _hit_timer < hit_interval:
		return
	_hit_timer -= hit_interval
	_perform_hit()


## Прибыли на рабочую позицию: перейти к копанию цели.
func _arrive_at_work() -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	if dig_target == INVALID_CELL:
		_handle_plan_result(_plan_next_target())
		return
	state = State.DIGGING
	_hit_timer = 0.0


## Один удар по целевой клетке: hp--, при hp <= 0 — клетка в AIR, сброс записи
## HP, обновление графа, учёт добычи, прогресс задания и выбор следующей цели.
func _perform_hit() -> void:
	var adapter := _get_adapter()
	if adapter == null or dig_target == INVALID_CELL:
		return
	var material: int = adapter.get_material(dig_target)
	if not MaterialDefs.is_diggable(material):
		_clear_cell_hp(dig_target)
		_handle_plan_result(_plan_next_target())
		return
	var hp: int = _get_cell_hp(dig_target, material) - 1
	if hp > 0:
		_set_cell_hp(dig_target, hp)
		return
	# Прочность исчерпана — клетка превращается в пустоту (только через адаптер).
	if not adapter.set_material(dig_target, MaterialDefs.AIR):
		# Запись не удалась (блок не редактируется) — оставить клетку «на
		# последнем ударе», чтобы прогресс не потерялся до следующей попытки.
		_set_cell_hp(dig_target, 1)
		return
	var dug_cell: Vector3i = dig_target
	# Клетка разрушена → запись HP сбрасывается (HP — свойство мира).
	_clear_cell_hp(dug_cell)
	# Граф проходимости: локальное обновление в окрестности выкопанной клетки.
	var graph := _get_graph()
	if graph != null and graph.is_built():
		graph.update_after_change(dug_cell)
	# Добыча: счётчик harvested и сигнал resource_harvested.
	var job_system := _get_job_system()
	if job_system != null:
		job_system.report_harvest(material, dug_cell)
	if active_job != null:
		active_job.set_done_count(active_job.get_done_count() + 1)
	# Следующая цель: сначала дешёвый поиск соседней оставшейся клетки задания
	# у текущей рабочей позиции (без BFS по всему графу), иначе — планирование.
	var next_cell: Vector3i = INVALID_CELL
	if active_job != null:
		next_cell = _find_adjacent_target(work_position, adapter)
	if next_cell != INVALID_CELL:
		dig_target = next_cell
		_hit_timer = 0.0
		return
	_handle_plan_result(_plan_next_target())


## Ближайшая (дешёвая, без BFS) следующая цель копания: оставшаяся копаемая
## клетка задания — сосед текущей рабочей позиции work по X/Y в том же z-ряду
## (Чебышёв ≤ 1, не сама work). INVALID_CELL — такой клетки нет (тогда нужно
## полное перепланирование).
func _find_adjacent_target(work: Vector3i, adapter: VoxelWorldAdapter) -> Vector3i:
	if active_job == null or work == INVALID_CELL:
		return INVALID_CELL
	for cell: Vector3i in active_job.cells:
		if cell.z != work.z:
			continue
		var dx: int = absi(cell.x - work.x)
		var dy: int = absi(cell.y - work.y)
		if dx > 1 or dy > 1 or (dx == 0 and dy == 0):
			continue
		if MaterialDefs.is_diggable(adapter.get_material(cell)):
			return cell
	return INVALID_CELL


# --- Планирование цели и маршрута ---

## Выбрать следующую цель копания из активного задания (ближайшая достижимая
## клетка по графу) и построить маршрут к рабочей позиции.
func _plan_next_target() -> PlanResult:
	if active_job == null:
		return PlanResult.DONE
	var adapter := _get_adapter()
	var graph := _get_graph()
	if adapter == null or graph == null:
		return PlanResult.NOT_READY
	if not graph.is_built():
		if not adapter.is_world_loaded():
			return PlanResult.NOT_READY
		graph.build()
	var feet := _feet_cell()
	if not graph.has_node(feet):
		# Гном не на узле графа (ещё падает после подкопа опоры) — повторить позже.
		return PlanResult.NOT_READY
	var remaining: Array[Vector3i] = []
	for cell: Vector3i in active_job.cells:
		if MaterialDefs.is_diggable(adapter.get_material(cell)):
			remaining.append(cell)
	if remaining.is_empty():
		return PlanResult.DONE
	var found: Dictionary = graph.find_work_for_cells(feet, remaining)
	var target: Vector3i = found.get("cell", INVALID_CELL)
	if target == INVALID_CELL:
		return PlanResult.UNREACHABLE
	var work: Vector3i = found.get("work", INVALID_CELL)
	# HP цели — из общего реестра (инициализируется прочностью материала,
	# сохраняется при повторном выборе/release/cancel/передаче задания).
	_get_cell_hp(target, adapter.get_material(target))
	dig_target = target
	work_position = work
	_hit_timer = 0.0
	if work == feet:
		# Уже стоим на рабочей позиции — копаем с места.
		path.clear()
		_path_index = 0
		velocity.x = 0.0
		velocity.z = 0.0
		state = State.DIGGING
		return PlanResult.OK
	var route: Array[Vector3i] = graph.find_path(feet, work)
	if route.is_empty():
		return PlanResult.UNREACHABLE
	path = route
	_path_index = 0
	_stuck_timer = 0.0
	_last_position = global_position
	state = State.MOVING
	return PlanResult.OK


## Обработать результат планирования: OK — задание в IN_PROGRESS; DONE —
## завершить; UNREACHABLE — освободить и пропустить задание; NOT_READY —
## освободить и повторить позже.
func _handle_plan_result(result: PlanResult) -> void:
	var job_system := _get_job_system()
	match result:
		PlanResult.OK:
			if job_system != null and active_job != null:
				job_system.mark_in_progress(active_job)
		PlanResult.DONE:
			_complete_active_job()
		PlanResult.UNREACHABLE:
			if job_system != null and active_job != null:
				job_system.skip_job_for_dwarf(active_job, dwarf_id)
				job_system.release_job(active_job)
			_reset_to_idle()
		PlanResult.NOT_READY:
			if job_system != null and active_job != null:
				job_system.release_job(active_job)
			_reset_to_idle()


## Застревание в MOVING: задание помечается пропущенным для этого гнома и
## освобождается (PENDING — его сможет взять другой гном/игрок), гном
## возвращается в IDLE и берёт другое задание. Бесконечного цикла «тот же
## путь» и вечной блокировки задания нет.
func _abandon_stuck_job() -> void:
	var job_system := _get_job_system()
	if job_system != null and active_job != null:
		job_system.skip_job_for_dwarf(active_job, dwarf_id)
		job_system.release_job(active_job)
	_reset_to_idle()


## Задание выполнено (все клетки разрушены) → DONE, гном свободен.
func _complete_active_job() -> void:
	var job_system := _get_job_system()
	if job_system != null and active_job != null:
		job_system.complete_job(active_job)
	active_job = null
	state = State.IDLE
	_clear_dig_state()
	_idle_cooldown = 0.0


## Сбросить активное задание и вернуться в IDLE с паузой (без повторного
## назначения в том же кадре).
func _reset_to_idle() -> void:
	active_job = null
	state = State.IDLE
	_clear_dig_state()
	_idle_cooldown = IDLE_COOLDOWN


func _clear_dig_state() -> void:
	dig_target = INVALID_CELL
	work_position = INVALID_CELL
	path.clear()
	_path_index = 0
	_hit_timer = 0.0
	_stuck_timer = 0.0


# --- HP клеток (общий реестр мира в DigJobSystem) ---

## Оставшееся HP клетки: из общего реестра DigJobSystem (HP — свойство мира),
## fallback — локальный словарь, если DigJobSystem в сцене нет.
func _get_cell_hp(cell: Vector3i, material: int) -> int:
	var job_system := _get_job_system()
	if job_system != null:
		return job_system.get_cell_hp(cell, material)
	var hp: int = int(_local_cell_hp.get(cell, 0))
	if hp <= 0:
		hp = maxi(1, MaterialDefs.get_hardness(material))
		_local_cell_hp[cell] = hp
	return hp


## Сохранить HP клетки в общий реестр (hp <= 0 — запись сбрасывается).
func _set_cell_hp(cell: Vector3i, hp: int) -> void:
	var job_system := _get_job_system()
	if job_system != null:
		job_system.set_cell_hp(cell, hp)
	elif hp <= 0:
		_local_cell_hp.erase(cell)
	else:
		_local_cell_hp[cell] = hp


## Сбросить запись HP клетки (клетка разрушена / стала некопаемой).
func _clear_cell_hp(cell: Vector3i) -> void:
	_local_cell_hp.erase(cell)
	var job_system := _get_job_system()
	if job_system != null:
		job_system.clear_cell_hp(cell)


# --- Ссылки сцены (ленивые) ---

func _feet_cell() -> Vector3i:
	return Vector3i(
		floori(global_position.x / VoxelWorld.VOXEL_SIZE),
		floori((global_position.y + FEET_EPS) / VoxelWorld.VOXEL_SIZE),
		floori(global_position.z / VoxelWorld.VOXEL_SIZE))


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


func _get_adapter() -> VoxelWorldAdapter:
	var world := _get_world()
	if world == null:
		return null
	return world.get_adapter()


func _get_job_system() -> DigJobSystem:
	if _job_system != null and is_instance_valid(_job_system):
		return _job_system
	var world := _get_world()
	if world == null:
		return null
	_job_system = world.get_node_or_null("DigJobSystem") as DigJobSystem
	if _job_system == null:
		_job_system = world.find_child("DigJobSystem", true, false) as DigJobSystem
	return _job_system


func _get_graph() -> WalkabilityGraph:
	if _graph != null:
		return _graph
	var job_system := _get_job_system()
	if job_system != null:
		_graph = job_system.get_walkability_graph()
	if _graph == null:
		var adapter := _get_adapter()
		if adapter != null:
			_graph = WalkabilityGraph.new(adapter)
	return _graph


# --- Визуал и коллизия ---

func _build_visual() -> void:
	# Как у DummyMannequin: капсула-тело + сфера-голова, итог [0, HEIGHT_M].
	var capsule_diameter: float = minf(WIDTH_M, DEPTH_M)
	var head_radius: float = minf(capsule_diameter * HEAD_RADIUS_RATIO, HEIGHT_M * 0.5)
	var head_diameter: float = head_radius * 2.0
	var body_height: float = HEIGHT_M - head_diameter
	var body_radius: float = minf(capsule_diameter, body_height) * 0.5

	if body_height > 0.0 and body_radius > 0.0:
		var body := MeshInstance3D.new()
		body.name = "Body"
		var capsule := CapsuleMesh.new()
		capsule.radius = body_radius
		capsule.height = body_height
		capsule.radial_segments = 16
		capsule.rings = 6
		body.mesh = capsule
		body.position = Vector3(0.0, body_height * 0.5, 0.0)
		body.material_override = _make_material(body_color)
		add_child(body)

	if head_radius > 0.0:
		var head := MeshInstance3D.new()
		head.name = "Head"
		var sphere := SphereMesh.new()
		sphere.radius = head_radius
		sphere.height = head_diameter
		sphere.radial_segments = 16
		sphere.rings = 8
		head.mesh = sphere
		head.position = Vector3(0.0, body_height + head_radius, 0.0)
		head.material_override = _make_material(body_color.lightened(0.35))
		add_child(head)

	var label := Label3D.new()
	label.name = "NameLabel"
	label.text = dwarf_name
	label.font_size = LABEL_FONT_SIZE
	label.pixel_size = LABEL_PIXEL_SIZE
	label.outline_size = LABEL_OUTLINE_SIZE
	label.modulate = Color(1.0, 1.0, 1.0)
	label.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = Vector3(
		0.0, HEIGHT_M + LABEL_GAP_M + LABEL_FONT_SIZE * LABEL_PIXEL_SIZE, 0.0)
	add_child(label)


func _build_collision() -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = CAPSULE_RADIUS
	shape.height = CAPSULE_HEIGHT
	var collider := CollisionShape3D.new()
	collider.name = "BodyCollision"
	collider.shape = shape
	# Начало координат узла — ступни: капсула поднята на половину высоты, её низ
	# совпадает с y = 0 (пол пещеры y = 24.0 → центр капсулы 24.48).
	collider.position = Vector3(0.0, CAPSULE_HEIGHT * 0.5, 0.0)
	add_child(collider)


## Материал без освещения: гном ярко виден в любой части пещеры/среза.
func _make_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material
