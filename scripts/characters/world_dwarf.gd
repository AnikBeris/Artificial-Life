class_name WorldDwarf
extends CharacterBody3D
## Гном нового воксельного мира (v0.10.0 «Система копания гномами»; level-spec
## §2, §3, §7; ТЗ-world-v2 §5.2, §6). Новый класс (legacy Dwarf из
## scripts/characters/dwarf.gd обслуживает старую сцену starter_map и не трогается).
##
## Визуал (как DummyMannequin): капсула-тело + сфера-голова, рост 1.0 м, ширина
## 0.5 м; контрастный unshaded-цвет (оранжевый/голубой); Label3D с именем над
## головой; кирка (Pickaxe: древко PickaxeHandle + головка PickaxeHead,
## MeshInstance3D) на плече со стороны камеры. Начало координат узла — СТУПНИ.
##
## Инструмент и навык (v0.10.0):
##   - tool_power — сила кирки (1.0);
##   - dig_skill — навык 0..100 (старт 0), растёт +1 за каждую разрушенную
##     клетку (кламп 0..100);
##   - эффективная сила get_effective_power() = tool_power * (1 + dig_skill/100);
##   - время копки клетки = прочность / эффективная сила; прочность (сек при
##     силе 1) — MaterialDefs.get_dig_durability: SOFT 2, NORMAL 4, DENSE 7,
##     STONE 12, ORE 12.
##
## Состояния (state): IDLE → MOVING ↔ CLIMBING → DIGGING (v0.11.0: добавлено
## лазание по задней стенке z=2).
##   IDLE    — стоит; если мир загружен и граф построен — берёт доступное
##             задание у DigJobSystem (get_available_job → assign_job);
##   MOVING  — идёт по пути из WalkabilityGraph к рабочей позиции у цели;
##             кирка убрана (visible = false);
##   CLIMBING — лазание по задней стенке (v0.11.0): путь идёт через узлы
##             лазания (x, y, z=1) — гном висит на стене (z ближе к z=2,
##             коллизия/гравитация отключены, кирка убрана), движется
##             кинематически со скоростью speed · CLIMB_SPEED_FACTOR (0.5× от
##             ходьбы); при достижении стоячей позиции выходит в MOVING/DIGGING
##             (опора/пол); при исчезновении узла (стену выкопали) — перепланирует;
##   DIGGING — стоит на рабочей позиции (или висит на позиции лазания — работа
##             на весу с задней стенки), копит прогресс копки по времени с
##             эффективной силой (HP клетки — float-время в общем реестре
##             DigJobSystem, свойство мира); кирка анимируется циклом
##             hit_interval (0.8 с: замах ~75° → удар → возврат). Урон
##             наносится ПО УДАРАМ (P2-5): в момент удара (фаза
##             SWING_IMPACT_END) клетка теряет hit_interval · эффективная_сила
##             HP; между ударами HP не меняется. Время разрушения ≈ прочность /
##             сила (± один интервал удара). По достижении HP <= 0 клетка
##             разрушается (adapter.set_material(AIR)): HP сбрасывается,
##             graph.update_after_change, report_harvest, on_cell_destroyed
##             (резерв снят, done_count++, клетка убрана из задания; все клетки
##             разрушены → DONE), dig_skill++, визуальный выброс обломков; затем
##             следующая незанятая клетка задания (дешёвый соседний поиск, иначе
##             полное перепланирование).
##
## Резервирование клеток (нескольких гномов на одну область): гном берёт
## (claim) одну незанятую копаемую клетку задания, к которой есть достижимая
## рабочая позиция (graph.find_work_for_cells по незанятым клеткам); разные
## гномы работают над разными клетками одного задания; одна клетка — одному
## гному. При release/отмене/завершении резерв освобождается.
##
## Выбор цели с лазанием (v0.11.0): сначала добираются клетки переднего и
## среднего рядов (z < 2 — фронт/тыл выработки); пока есть хоть одна копаемая
## клетка z < 2, задняя стенка (z=2) не трогается. Затем клетки задней стенки
## копаются строго сверху вниз: и дешёвый поиск соседней цели
## (_find_adjacent_target), и планирование (_plan_next_target) разрешают
## только ГЛОБАЛЬНО максимальную оставшуюся строку y — пока верхние клетки
## стены не выкопаны, нижележащая стенка держит цепочку лазания от пола до
## нужной высоты, поэтому задание пещеры реально дорабатывается и гномы не
## застревают. Висящий гном (climb-only рабочая позиция) никогда не выкапывает
## стену на своём XY (своя опора) — _pick_back_target/_find_adjacent_target
## пропускают такую пару (клетка, позиция), поэтому падений висящего нет.
## Копаемые клетки задней стенки из-за спины/над головой висящего гнома входят
## в get_work_positions (позиции лазания в пределах досягаемости).
##
## Если копаемых клеток не осталось — задание DONE/BLOCKED (finish_or_block_job).
## Если незанятые клетки есть, но недостижимы — skip_job_for_dwarf + release_dwarf
## (задание без работников и без подхода → SUSPENDED; при появлении доступа
## DigJobSystem.refresh_job_states возвращает PENDING) → IDLE. После раскопки
## клетки вызывается refresh_job_states (SUSPENDED → PENDING при появлении
## доступа). Гном не копает сквозь породу: цель только через
## graph.find_work_for_cells (стоячая позиция-сосед клетки, достижимая по A*).
##
## Застревание в MOVING: skip_job_for_dwarf + release_dwarf → гном IDLE.
## Удаление/гибель гнома (P1-2): _exit_tree вызывает DigJobSystem.cleanup_dwarf
## (задание освобождается, резервы снимаются, гном свободен) и чистит локальное
## состояние — удалённый гном не оставляет задание занятым навсегда.
## Публичное поле cell_hp — тот же общий реестр DigJobSystem (ссылка), fallback —
## локальный словарь, если DigJobSystem в сцене отсутствует.
##
## Гравитация — physics/3d/default_gravity по -Y. Пока мир не загружен
## (adapter.is_world_loaded() == false), гном заморожен (velocity = 0).
##
## Связи — ленивые, из сцены/родителя: VoxelWorld вверх по родителям, адаптер
## world.get_adapter(), DigJobSystem — sibling-узел "DigJobSystem" мира,
## WalkabilityGraph — общий граф сцены у DigJobSystem.get_walkability_graph().

enum State { IDLE, MOVING, DIGGING, CLIMBING }

## Результат планирования следующей цели (внутреннее).
enum PlanResult {
	OK,          ## цель выбрана, маршрут построен / уже на рабочей позиции.
	DONE,        ## копаемых клеток в задании не осталось.
	UNREACHABLE, ## клетки остались, но недостижимы из текущей позиции.
	NOT_READY,   ## мир/граф не готовы или гном не на узле графа — повторить позже.
	NO_WORK,     ## все оставшиеся клетки задания уже заняты другими гномами.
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

## Предел навыка копания.
const MAX_DIG_SKILL := 100
## Минимальный остаток HP при неудачной записи клетки (чтобы прогресс не потерялся).
const HP_RETRY_EPS := 0.001

## Кирка (визуал копания): точка крепления на плече со стороны камеры (z < 0),
## углы поворота вокруг Z (плоскость экрана X/Y — читается с ортокамеры).
const PICKAXE_PIVOT_POS := Vector3(0.17, 0.62, -0.17)
const PICKAXE_REST_ANGLE_DEG := -20.0
const PICKAXE_WINDUP_ANGLE_DEG := 55.0
const PICKAXE_IMPACT_ANGLE_DEG := -85.0
const PICKAXE_HANDLE_LENGTH := 0.42
const PICKAXE_HANDLE_RADIUS := 0.022
const PICKAXE_HEAD_SIZE := Vector3(0.26, 0.055, 0.055)
const PICKAXE_HANDLE_COLOR := Color(0.45, 0.30, 0.16)
const PICKAXE_HEAD_COLOR := Color(0.78, 0.80, 0.84)
## Фазы цикла замаха (доли hit_interval): замах → удар → удержание → возврат.
const SWING_WINDUP_END := 0.35
const SWING_IMPACT_END := 0.50
const SWING_RETURN_START := 0.65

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

## Лазание по задней стенке (v0.11.0): доля скорости ходьбы (0.5× — медленнее).
const CLIMB_SPEED_FACTOR := 0.5
## Мировая Z ступней на стене, метры: клетка z=1 занимает Z [0.5, 1.0], задняя
## стенка (грань ряда z=2) — на Z = 1.0; 0.80 — «на стене», ближе к z=2
## (центр клетки z=1 — 0.75, капсула радиуса 0.2 касается стены).
const CLIMB_FEET_Z := 0.80
## Допуск прибытия в узел лазания (3D-расстояние до мировой позиции узла), м.
const ARRIVE_CLIMB_EPS := 0.06

## Уникальный идентификатор гнома (0, 1, ...).
@export var dwarf_id: int = 0
## Имя гнома (Label3D над головой): «Гном 0», «Гном 1».
@export var dwarf_name: String = "Гном 0"
## Основной цвет визуала-заглушки (контрастный: оранжевый/голубой).
@export var body_color: Color = Color(1.0, 0.42, 0.08)
## Скорость перемещения по маршруту, м/с (1.5–2 м/с).
@export var speed: float = 1.8
## Длительность цикла замаха кирки (замах → удар → возврат), с (0.7–0.9 с).
@export var hit_interval: float = 0.8
## Вертикальная скорость подъёма на ступеньку 0.5 м, м/с.
@export var step_up_speed: float = 2.4
## Сила инструмента (кирка): множитель скорости копки (1.0).
@export var tool_power: float = 1.0
## Навык копания 0..100 (старт 0): эффективная сила = tool_power · (1 + dig_skill/100).
@export var dig_skill: int = 0:
	set(value):
		dig_skill = clampi(value, 0, MAX_DIG_SKILL)

## Текущее состояние.
var state: State = State.IDLE
## Активное задание (null — гном свободен).
var active_job: DigJob
## Текущая цель копания (клетка задания; INVALID_CELL — цель не выбрана).
var dig_target: Vector3i = INVALID_CELL
## Рабочая стоячая позиция для dig_target (INVALID_CELL — не выбрана).
var work_position: Vector3i = INVALID_CELL
## HP клеток: Vector3i → float (оставшееся время копки при силе 1, сек).
## Ссылка на общий реестр DigJobSystem (HP — свойство мира, не экземпляра
## гнома); если DigJobSystem недоступен — локальный fallback.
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
## Фаза цикла анимации кирки (0..hit_interval), с.
var _swing_time: float = 0.0
var _idle_cooldown: float = 0.0
var _stuck_timer: float = 0.0
var _last_position: Vector3 = Vector3.ZERO
var _gravity: float = 9.8
var _world: VoxelWorld
var _job_system: DigJobSystem
var _graph: WalkabilityGraph
var _pickaxe: Node3D
## Гном висит/лезет по стене (v0.11.0): гравитация и коллизии с грунтом
## отключены, движение кинематическое (см. _enter_climb_mode/_exit_climb_mode).
var _hanging_body: bool = false


func _ready() -> void:
	collision_layer = COLLISION_LAYER
	collision_mask = COLLISION_MASK
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	_last_position = global_position
	_build_visual()
	_build_collision()


## Гном удалён/погиб (узел покинул дерево): P1-2 — освободить его задание,
## резервы клеток и занятость в DigJobSystem (cleanup_dwarf: задание
## возвращается в PENDING/SUSPENDED/DONE, клетки не зарезервированы,
## is_dwarf_free → true), затем вычистить локальное состояние. Без этого
## удалённый гном навсегда оставлял задание занятым, а резервы захваченными.
func _exit_tree() -> void:
	var job_system := _find_job_system()
	if job_system != null and is_instance_valid(job_system) and job_system.is_inside_tree():
		job_system.cleanup_dwarf(dwarf_id)
	active_job = null
	state = State.IDLE
	dig_target = INVALID_CELL
	work_position = INVALID_CELL
	path.clear()
	_path_index = 0
	_swing_time = 0.0
	_stuck_timer = 0.0
	_idle_cooldown = 0.0
	_hanging_body = false
	collision_mask = COLLISION_MASK
	_local_cell_hp.clear()


func _physics_process(delta: float) -> void:
	# Мир ещё грузится: не двигаемся и не падаем сквозь незагруженные блоки.
	var adapter := _get_adapter()
	if adapter == null or not adapter.is_world_loaded():
		velocity = Vector3.ZERO
		_update_pickaxe_animation(delta)
		return
	if not _hanging_body:
		_apply_gravity(delta)
	match state:
		State.IDLE:
			_tick_idle(delta)
		State.MOVING:
			_tick_moving(delta)
		State.CLIMBING:
			_tick_climbing(delta)
		State.DIGGING:
			_tick_digging(delta)
	_update_pickaxe_animation(delta)
	move_and_slide()


## Мировая позиция ступней для стоячей клетки (центр по X/Z, низ по Y).
static func feet_world_position(cell: Vector3i) -> Vector3:
	return Vector3(
		(float(cell.x) + 0.5) * VoxelWorld.VOXEL_SIZE,
		float(cell.y) * VoxelWorld.VOXEL_SIZE,
		(float(cell.z) + 0.5) * VoxelWorld.VOXEL_SIZE)


## Мировая позиция ступней для узла лазания (x, y, z=1): центр по X, низ по Y,
## Z = CLIMB_FEET_Z (на задней стенке, ближе к ряду z=2).
static func climb_world_position(cell: Vector3i) -> Vector3:
	return Vector3(
		(float(cell.x) + 0.5) * VoxelWorld.VOXEL_SIZE,
		float(cell.y) * VoxelWorld.VOXEL_SIZE,
		CLIMB_FEET_Z)


## Состояние лазания (движение по стене).
func is_climbing() -> bool:
	return state == State.CLIMBING


## Гном сейчас висит на стене (лазает или копает с позиции лазания).
func is_hanging() -> bool:
	if state == State.CLIMBING:
		return true
	if state == State.DIGGING and work_position != INVALID_CELL:
		return _is_climb_only(work_position)
	return false


## Клетки-опоры на стене (позиции лазания z=1), которые гном сейчас занимает/
## держит (P2-2): клетка ступней, рабочая позиция и текущий/следующий узлы
## маршрута лазания. Другие гномы не выкапывают стену z=2 под этими клетками,
## пока гном на них висит (иначе он теряет climb-узел и падает).
func get_hanging_support_cells() -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if not _hanging_body:
		return result
	var graph := _get_graph()
	if graph == null:
		return result
	var feet := _feet_cell()
	if graph.is_climbable(feet):
		result.append(feet)
	if work_position != INVALID_CELL and graph.is_climbable(work_position) \
			and not result.has(work_position):
		result.append(work_position)
	if not path.is_empty():
		# Текущий и следующий узлы маршрута лазания (в т.ч. пока гном ещё в
		# MOVING после планирования) — тоже его опоры.
		for idx: int in [_path_index, _path_index + 1]:
			if idx < 0 or idx >= path.size():
				continue
			var node: Vector3i = path[idx]
			if graph.is_climbable(node) and not result.has(node):
				result.append(node)
	return result


## Клетки-опоры (z=1) ВСЕХ других висящих гномов сцены: Vector3i → true.
func _other_hanging_support_cells() -> Dictionary:
	var supports: Dictionary = {}
	var world := _get_world()
	if world == null:
		return supports
	_collect_other_hanging_supports(world, supports)
	return supports


func _collect_other_hanging_supports(node: Node, supports: Dictionary) -> void:
	for child in node.get_children():
		if child is WorldDwarf:
			var other := child as WorldDwarf
			if other == self or not is_instance_valid(other) or not other.is_inside_tree():
				continue
			for cell: Vector3i in other.get_hanging_support_cells():
				supports[cell] = true
		else:
			_collect_other_hanging_supports(child, supports)


## Стоячая клетка под ступнями гнома (по текущей мировой позиции).
func get_feet_cell() -> Vector3i:
	return _feet_cell()


## Эффективная сила копания: tool_power · (1 + dig_skill/100).
func get_effective_power() -> float:
	return tool_power * (1.0 + float(dig_skill) / 100.0)


## Узел кирки (визуал; null до _ready).
func get_pickaxe() -> Node3D:
	return _pickaxe


## Текущий угол наклона кирки (градусы вокруг Z) — для проверок анимации.
func get_pickaxe_angle_deg() -> float:
	if _pickaxe == null:
		return 0.0
	return rad_to_deg(_pickaxe.rotation.z)


## Видима ли кирка (в MOVING убрана).
func is_pickaxe_visible() -> bool:
	return _pickaxe != null and _pickaxe.visible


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
	if _hanging_body:
		# Свободный гном не висит на стене — отпускаем стену, гравитация
		# опустит его на пол.
		_exit_climb_mode()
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
	if active_job == null or active_job.is_finished() or not active_job.has_worker(dwarf_id):
		_reset_to_idle()
		return
	if path.is_empty() or _path_index >= path.size() - 1:
		# Конечная позиция стоячая, но после спуска со стены пол ещё не
		# зарегистрирован физикой — ждём касания пола (гравитация тикает).
		if not _is_climb_only(work_position) and not is_on_floor():
			return
		_arrive_at_work()
		return
	var next_cell: Vector3i = path[_path_index + 1]
	# Узел маршрута мог исчезнуть (клетку выкопали/перекрыли) — перепланировать
	# сразу, не дожидаясь STUCK_TIMEOUT.
	var move_graph := _get_graph()
	if move_graph != null and not move_graph.has_node(next_cell):
		_handle_plan_result(_plan_next_target())
		return
	# Следующий узел — позиция лазания (или гном ещё висит на стене): переходим
	# в состояние CLIMBING и движемся по стене кинематически.
	if _hanging_body or _is_climb_only(next_cell):
		_enter_climb_mode()
		state = State.CLIMBING
		_tick_climbing(delta)
		return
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


## CLIMBING: движение по узлам лазания вдоль задней стенки (v0.11.0).
## Гном висит на стене (коллизия/гравитация отключены), движется к следующему
## узлу пути кинематически со скоростью speed · CLIMB_SPEED_FACTOR (0.5× от
## ходьбы). Узел пути — позиция лазания (x, y, 1) или стоячая позиция (пол):
## при прибытии на стоячую позицию гном слезает со стены (MOVING/DIGGING);
## если узел исчез из графа (стену выкопали) — маршрут перепланируется.
func _tick_climbing(delta: float) -> void:
	velocity = Vector3.ZERO
	if active_job == null or active_job.is_finished() or not active_job.has_worker(dwarf_id):
		_reset_to_idle()
		return
	if path.is_empty() or _path_index >= path.size() - 1:
		_finish_climb_path()
		return
	var graph := _get_graph()
	var current_cell: Vector3i = path[_path_index]
	var next_cell: Vector3i = path[_path_index + 1]
	if graph == null or not graph.has_node(current_cell) \
			or not graph.has_node(next_cell):
		# Стена/узел исчезли (выкопали) — сойти со стены, снять резерв и
		# перепланировать (claim не утекает).
		_exit_climb_mode()
		_release_current_claim()
		_handle_plan_result(_plan_next_target())
		return
	var next_is_climb_only: bool = _is_climb_only(next_cell)
	var target: Vector3 = climb_world_position(next_cell) if next_is_climb_only \
		else feet_world_position(next_cell)
	var to_target: Vector3 = target - global_position
	var distance: float = to_target.length()
	if distance <= ARRIVE_CLIMB_EPS:
		# Точная фиксация в узле: иначе гном «не доезжает» до границы клетки и
		# _feet_cell() не совпадает с work_position (копание на весу срывалось).
		global_position = target
		_path_index += 1
		if _path_index >= path.size() - 1:
			_finish_climb_path()
		elif not next_is_climb_only:
			# Прибыли на стоячую позицию — слезаем со стены, дальше MOVING.
			_exit_climb_mode()
			state = State.MOVING
			_stuck_timer = 0.0
			_last_position = global_position
		return
	var climb_speed: float = speed * CLIMB_SPEED_FACTOR
	velocity = to_target / distance * climb_speed
	# Защита от застревания на стене (устаревший граф / неожиданное препятствие).
	if global_position.distance_to(_last_position) < STUCK_MOVE_EPS:
		_stuck_timer += delta
	else:
		_stuck_timer = 0.0
	_last_position = global_position
	if _stuck_timer >= STUCK_TIMEOUT:
		_stuck_timer = 0.0
		_abandon_stuck_job()


## Путь по стене закончен: если конечный узел — позиция лазания, остаёмся
## висеть (DIGGING на весу); если стоячая — слезаем со стены (дальше MOVING
## ждёт касания пола и переходит к DIGGING в _tick_moving/_arrive_at_work).
func _finish_climb_path() -> void:
	if work_position != INVALID_CELL and _is_climb_only(work_position):
		_arrive_at_work()
		return
	_exit_climb_mode()
	state = State.MOVING
	_stuck_timer = 0.0
	_last_position = global_position


## Включить режим «вишу на стене»: гравитация и коллизии с грунтом отключены,
## движение кинематическое (см. _tick_climbing).
func _enter_climb_mode() -> void:
	if _hanging_body:
		return
	_hanging_body = true
	collision_mask = 0
	velocity = Vector3.ZERO


## Выключить режим «вишу на стене»: коллизии/гравитация возвращаются.
func _exit_climb_mode() -> void:
	if not _hanging_body:
		return
	_hanging_body = false
	collision_mask = COLLISION_MASK


## Узел графа — только позиция лазания (не стоячая): гном висит на стене.
func _is_climb_only(cell: Vector3i) -> bool:
	if cell == INVALID_CELL:
		return false
	var graph := _get_graph()
	if graph == null:
		return false
	return graph.is_climbable(cell) and not graph.is_standing(cell)


## DIGGING: разрушение цели ПО УДАРАМ кирки (P2-5). Кирка анимируется в
## _update_pickaxe_animation циклом hit_interval (замах → удар → возврат); в
## момент удара (фаза SWING_IMPACT_END) клетка теряет hit_interval ·
## эффективная_сила HP — между ударами HP не меняется. Суммарное время
## разрушения ≈ прочность / сила (± один интервал удара). При HP <= 0 клетка
## разрушается и выбирается следующая цель.
func _tick_digging(delta: float) -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	if active_job == null or active_job.is_finished() or not active_job.has_worker(dwarf_id):
		_reset_to_idle()
		return
	var adapter := _get_adapter()
	if adapter == null:
		_reset_to_idle()
		return
	var hanging: bool = _is_climb_only(work_position)
	if hanging:
		# Работа на весу с задней стенки (v0.11.0): позиция лазания должна быть
		# ещё жива (стена за спиной не выкопана), гном висит именно на ней.
		var climb_graph := _get_graph()
		if climb_graph == null or not climb_graph.is_climbable(work_position) \
				or not climb_graph.has_node(work_position) \
				or _feet_cell() != work_position:
			_exit_climb_mode()
			_release_current_claim()
			_handle_plan_result(_plan_next_target())
			return
		_enter_climb_mode()
		velocity = Vector3.ZERO
	else:
		# Гном должен стоять на своей рабочей позиции; если сбился (например,
		# выпал из проходимой зоны / подкопал пол) — перепланировать.
		if _hanging_body:
			_exit_climb_mode()
		if not is_on_floor() or _feet_cell() != work_position:
			_release_current_claim()
			_handle_plan_result(_plan_next_target())
			return
	var job_system := _get_job_system()
	var material: int = MaterialDefs.AIR
	if dig_target != INVALID_CELL:
		material = adapter.get_material(dig_target)
	# Цель могла стать некопаемой или резерв снят — перевыбрать.
	if dig_target == INVALID_CELL or not MaterialDefs.is_diggable(material) \
			or (job_system != null and not active_job.is_claimed_by(dig_target, dwarf_id)):
		if dig_target != INVALID_CELL:
			_clear_cell_hp(dig_target)
		_release_current_claim()
		_handle_plan_result(_plan_next_target())
		return
	# Урон только в момент удара: сколько ударов кирки приходится на этот кадр
	# (фаза цикла пересекает SWING_IMPACT_END). В замахе/возврате — 0.
	var hits: int = _count_swing_impacts(delta)
	if hits <= 0:
		return
	# Порция урона за удар: hit_interval · эффективная_сила (HP — секунды при
	# силе 1), т.е. один удар снимает «один интервал удара» прогресса.
	var cycle: float = maxf(hit_interval, 0.05)
	var damage: float = cycle * get_effective_power() * float(hits)
	var remaining: float = _get_cell_hp(dig_target, material) - damage
	if remaining > 0.0:
		_set_cell_hp(dig_target, remaining)
		return
	_destroy_target_cell(adapter, material)


## Разрушить целевую клетку (время копки истекло): перевод в AIR через адаптер,
## обновление графа, добыча, резерв, прогресс задания, навык, визуальный
## выброс обломков, следующая цель.
func _destroy_target_cell(adapter: VoxelWorldAdapter, material: int) -> void:
	var dug_cell: Vector3i = dig_target
	# Прочность исчерпана — клетка превращается в пустоту (только через адаптер).
	if not adapter.set_material(dug_cell, MaterialDefs.AIR):
		# Запись не удалась (блок не редактируется) — оставить клетку «на
		# последнем ударе», чтобы прогресс не потерялся до следующей попытки.
		_set_cell_hp(dug_cell, HP_RETRY_EPS)
		return
	var job_system := _get_job_system()
	# Граф проходимости: локальное обновление в окрестности выкопанной клетки.
	var graph := _get_graph()
	if graph != null and graph.is_built():
		graph.update_after_change(dug_cell)
	# Клетка разрушена → запись HP сбрасывается (HP — свойство мира).
	_clear_cell_hp(dug_cell)
	var job_closed: bool = false
	if job_system != null:
		# Добыча: счётчик harvested и сигнал resource_harvested.
		job_system.report_harvest(material, dug_cell)
		# Задание: резерв снят, done_count++, клетка убрана; все клетки
		# разрушены → DONE (или BLOCKED, если остались некопаемые).
		job_closed = job_system.on_cell_destroyed(active_job, dug_cell)
	# Навык растёт от выполненной работы: +1 за каждую разрушенную клетку.
	dig_skill = clampi(dig_skill + 1, 0, MAX_DIG_SKILL)
	_spawn_dig_debris(dug_cell, material)
	dig_target = INVALID_CELL
	if active_job == null or active_job.is_finished() or job_closed:
		_reset_to_idle()
		return
	if job_system != null:
		# Пересчёт доступности остальных заданий: SUSPENDED → PENDING при
		# появлении доступа (граф изменился).
		job_system.refresh_job_states()
	# Следующая цель: сначала дешёвый поиск соседней незанятой клетки задания
	# у текущей рабочей позиции (без BFS по всему графу), иначе — планирование.
	var next_cell: Vector3i = _find_adjacent_target(work_position, adapter)
	if next_cell != INVALID_CELL and job_system != null \
			and job_system.claim_cell(active_job, next_cell, dwarf_id):
		dig_target = next_cell
		_get_cell_hp(next_cell, adapter.get_material(next_cell))
		_swing_time = 0.0
		job_system.mark_digging(active_job, dwarf_id)
		return
	_handle_plan_result(_plan_next_target())


## Ближайшая (дешёвая, без BFS) следующая цель копания: оставшаяся незанятая
## копаемая клетка задания, достижимая с текущей рабочей позиции work
## (graph.get_work_positions(cell) содержит work — стоячий сосед по X/Y или
## позиция лазания в пределах досягаемости). Приоритет (v0.11.0): пока есть
## копаемые клетки переднего/среднего рядов (z < 2) — только они; из задней
## стенки (z=2) разрешены ТОЛЬКО клетки глобально максимальной оставшейся
## строки y (top-down, как в _plan_next_target), чтобы стена держала цепочку
## лазания; висящий гном (climb-only work) не берёт клетку на своём XY (своя
## опора). INVALID_CELL — такой клетки нет (нужно полное перепланирование).
func _find_adjacent_target(work: Vector3i, adapter: VoxelWorldAdapter) -> Vector3i:
	if active_job == null or work == INVALID_CELL:
		return INVALID_CELL
	var graph := _get_graph()
	if graph == null:
		return INVALID_CELL
	var back_z: int = _back_row_z()
	var front_exists: bool = false
	var back_max_y: int = -1
	for cell: Vector3i in active_job.cells:
		if not MaterialDefs.is_diggable(adapter.get_material(cell)):
			continue
		if cell.z < back_z:
			front_exists = true
		elif cell.y > back_max_y:
			back_max_y = cell.y
	var work_is_climb_only: bool = _is_climb_only(work)
	# P2-2: опоры других висящих гномов (клетки лазания z=1) — стену z=2 под
	# ними не выкапываем, иначе сосед теряет climb-узел и падает.
	var other_supports: Dictionary = _other_hanging_support_cells()
	var best_back := INVALID_CELL
	for cell: Vector3i in active_job.cells:
		if active_job.is_cell_claimed(cell) and not active_job.is_claimed_by(cell, dwarf_id):
			continue
		if not MaterialDefs.is_diggable(adapter.get_material(cell)):
			continue
		if cell.z < back_z:
			if front_exists and graph.get_work_positions(cell).has(work):
				return cell
			continue
		if front_exists or cell.y != back_max_y:
			continue
		# Висящий гном не выкапывает стену на своём XY (своя опора).
		if work_is_climb_only and cell.x == work.x and cell.y == work.y:
			continue
		# Стена под другим висящим гномом (P2-2) — запрещена.
		if other_supports.has(Vector3i(cell.x, cell.y, 1)):
			continue
		if best_back == INVALID_CELL and graph.get_work_positions(cell).has(work):
			best_back = cell
	return best_back


## Подбор (клетка, рабочая позиция, стоимость) для набора клеток задней стенки
## z=2: один Dijkstra от feet; позиция лазания на том же XY, что и клетка
## (стена за спиной висящего гнома), пропускается — гном не выкапывает опору
## под собой; стоячая позиция на том же XY допустима (гном стоит на полу).
func _pick_back_target(graph: WalkabilityGraph, feet: Vector3i,
		cells: Array[Vector3i]) -> Dictionary:
	var result: Dictionary = {"cell": INVALID_CELL, "work": INVALID_CELL, "distance": -1}
	if graph == null or cells.is_empty():
		return result
	var distances: Dictionary = graph.get_reachable_nodes(feet)
	if distances.is_empty():
		return result
	# P2-2: не выбираем клетку z=2 под другим висящим гномом (его опора z=1).
	var other_supports: Dictionary = _other_hanging_support_cells()
	var back_z: int = _back_row_z()
	var best_cost: int = -1
	for cell: Vector3i in cells:
		if other_supports.has(Vector3i(cell.x, cell.y, 1)):
			continue
		var positions: Array[Vector3i] = graph.get_work_positions(cell)
		for pos: Vector3i in positions:
			if not distances.has(pos):
				continue
			var pos_is_climb_only: bool = graph.is_climbable(pos) \
				and not graph.is_standing(pos)
			if pos_is_climb_only and pos.x == cell.x and pos.y == cell.y:
				# Своя стена (climb-only на том же XY) — не рушим опору.
				continue
			if pos_is_climb_only:
				# Не висим перед стеной, уже зарезервированной другим гномом
				# (его цель z=2): иначе она рухнет под нами.
				var wall := Vector3i(pos.x, pos.y, back_z)
				if active_job != null and active_job.is_cell_claimed(wall) \
						and not active_job.is_claimed_by(wall, dwarf_id):
					continue
			var cost: int = int(distances[pos])
			if best_cost != -1 and cost >= best_cost:
				continue
			best_cost = cost
			result["cell"] = cell
			result["work"] = pos
			result["distance"] = cost
	return result


## Z заднего ряда мира (задняя стенка): size.z - 1 (для мира 3 ряда → 2).
func _back_row_z() -> int:
	var adapter := _get_adapter()
	var size: Vector3i = VoxelWorld.WORLD_SIZE_VOXELS
	if adapter != null:
		size = adapter.get_world_size()
	return maxi(0, size.z - 1)


# --- Планирование цели и маршрута ---

## Выбрать следующую цель копания из активного задания (ближайшая достижимая
## НЕЗАНЯТАЯ клетка по графу), зарезервировать её (claim) и построить маршрут
## к рабочей позиции.
func _plan_next_target() -> PlanResult:
	if active_job == null or active_job.is_finished():
		return PlanResult.DONE
	if not active_job.has_worker(dwarf_id):
		# Задание снято с гнома (suspend/block/cancel извне) — просто освободиться.
		return PlanResult.NO_WORK
	# Прежняя цель (если была) сбрасывается — резерв снимается, новая цель
	# выбирается заново (claim не утекает при перепланировании).
	_release_current_claim()
	dig_target = INVALID_CELL
	work_position = INVALID_CELL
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
	var job_system := _get_job_system()
	var all_remaining: Array[Vector3i] = []
	var back_z: int = _back_row_z()
	var front_exists: bool = false
	var back_max_y: int = -1
	var front_candidates: Array[Vector3i] = []
	var back_candidates: Array[Vector3i] = []
	for cell: Vector3i in active_job.cells:
		if not MaterialDefs.is_diggable(adapter.get_material(cell)):
			continue
		all_remaining.append(cell)
		var unclaimed: bool = not active_job.is_cell_claimed(cell) \
			or active_job.is_claimed_by(cell, dwarf_id)
		if cell.z < back_z:
			front_exists = true
			if unclaimed:
				front_candidates.append(cell)
		else:
			if cell.y > back_max_y:
				back_max_y = cell.y
			if unclaimed:
				back_candidates.append(cell)
	if all_remaining.is_empty():
		return PlanResult.DONE
	# Выбор цели (v0.11.0): пока есть копаемые клетки переднего/среднего рядов
	# (z < 2) — копаем только их (задняя стенка z=2 остаётся целой и держит
	# цепочку лазания); когда фронт выкопан — задняя стенка строго сверху вниз
	# (только глобально максимальная оставшаяся строка y).
	var found: Dictionary = {"cell": INVALID_CELL, "work": INVALID_CELL, "distance": -1}
	var found_cell: Vector3i = INVALID_CELL
	if front_exists:
		if front_candidates.is_empty():
			# Все оставшиеся клетки фронта заняты другими гномами.
			return PlanResult.NO_WORK
		found = graph.find_work_for_cells(feet, front_candidates)
		found_cell = found.get("cell", INVALID_CELL)
		if found_cell == INVALID_CELL:
			return PlanResult.UNREACHABLE
	else:
		if back_candidates.is_empty():
			return PlanResult.NO_WORK
		var group: Array[Vector3i] = []
		for cell: Vector3i in back_candidates:
			if cell.y == back_max_y:
				group.append(cell)
		if group.is_empty():
			# Все клетки верхней строки задней стенки заняты другими гномами.
			return PlanResult.NO_WORK
		found = _pick_back_target(graph, feet, group)
		found_cell = found.get("cell", INVALID_CELL)
		if found_cell == INVALID_CELL:
			return PlanResult.UNREACHABLE
	var target: Vector3i = found_cell
	if target == INVALID_CELL:
		return PlanResult.UNREACHABLE
	var work: Vector3i = found.get("work", INVALID_CELL)
	if work == INVALID_CELL:
		return PlanResult.UNREACHABLE
	if job_system == null or not job_system.claim_cell(active_job, target, dwarf_id):
		return PlanResult.NOT_READY
	# HP цели — из общего реестра (инициализируется прочностью материала,
	# сохраняется при повторном выборе/release/cancel/передаче задания).
	dig_target = target
	work_position = work
	_get_cell_hp(target, adapter.get_material(target))
	_swing_time = 0.0
	if work == feet:
		# Уже на рабочей позиции (стоим или висим на стене) — копаем с места.
		path.clear()
		_path_index = 0
		velocity = Vector3.ZERO
		if _is_climb_only(work):
			_enter_climb_mode()
		else:
			_exit_climb_mode()
		state = State.DIGGING
		if job_system != null:
			job_system.mark_digging(active_job, dwarf_id)
		return PlanResult.OK
	var route: Array[Vector3i] = graph.find_path(feet, work)
	if route.is_empty():
		if job_system != null:
			job_system.release_claim(active_job, target)
		dig_target = INVALID_CELL
		work_position = INVALID_CELL
		return PlanResult.UNREACHABLE
	path = route
	_path_index = 0
	_stuck_timer = 0.0
	_last_position = global_position
	state = State.MOVING
	if job_system != null:
		job_system.mark_moving(active_job, dwarf_id)
	return PlanResult.OK


## Обработать результат планирования: OK — состояние уже выставлено; DONE —
## завершить/заблокировать; UNREACHABLE — освободить гнома и пропустить
## задание для него; NO_WORK — освободить гнома (клетки заняты другими);
## NOT_READY — освободить и повторить позже.
func _handle_plan_result(result: PlanResult) -> void:
	var job_system := _get_job_system()
	match result:
		PlanResult.OK:
			pass
		PlanResult.DONE:
			if active_job != null and active_job.has_worker(dwarf_id):
				_complete_active_job()
			else:
				_reset_to_idle()
		PlanResult.UNREACHABLE:
			if job_system != null and active_job != null:
				job_system.skip_job_for_dwarf(active_job, dwarf_id)
				job_system.release_dwarf(active_job, dwarf_id)
			_reset_to_idle()
		PlanResult.NO_WORK:
			if job_system != null and active_job != null:
				job_system.release_dwarf(active_job, dwarf_id)
			_reset_to_idle()
		PlanResult.NOT_READY:
			if job_system != null and active_job != null:
				job_system.release_dwarf(active_job, dwarf_id)
			_reset_to_idle()


## Прибыли на рабочую позицию: перейти к копанию цели.
func _arrive_at_work() -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	if dig_target == INVALID_CELL:
		_handle_plan_result(_plan_next_target())
		return
	var adapter := _get_adapter()
	var job_system := _get_job_system()
	if adapter == null or not MaterialDefs.is_diggable(adapter.get_material(dig_target)) \
			or (job_system != null and active_job != null \
				and not active_job.is_claimed_by(dig_target, dwarf_id)):
		_release_current_claim()
		_handle_plan_result(_plan_next_target())
		return
	velocity = Vector3.ZERO
	if _is_climb_only(work_position):
		_enter_climb_mode()
	else:
		_exit_climb_mode()
	state = State.DIGGING
	_swing_time = 0.0
	if job_system != null and active_job != null:
		job_system.mark_digging(active_job, dwarf_id)


## Застревание в MOVING: задание помечается пропущенным для этого гнома,
## гном освобождается (release_dwarf — резерв его клеток снимается), гном
## возвращается в IDLE и берёт другое задание.
func _abandon_stuck_job() -> void:
	var job_system := _get_job_system()
	if job_system != null and active_job != null:
		job_system.skip_job_for_dwarf(active_job, dwarf_id)
		job_system.release_dwarf(active_job, dwarf_id)
	_reset_to_idle()


## Задание выполнено/заблокировано (копаемых клеток не осталось) → DONE/BLOCKED,
## гном свободен.
func _complete_active_job() -> void:
	var job_system := _get_job_system()
	if job_system != null and active_job != null and not active_job.is_finished():
		job_system.finish_or_block_job(active_job)
	active_job = null
	state = State.IDLE
	_exit_climb_mode()
	_clear_dig_state()
	_idle_cooldown = 0.0


## Сбросить активное задание и вернуться в IDLE с паузой (без повторного
## назначения в том же кадре).
func _reset_to_idle() -> void:
	_release_current_claim()
	active_job = null
	state = State.IDLE
	_exit_climb_mode()
	_clear_dig_state()
	_idle_cooldown = IDLE_COOLDOWN


## Снять резерв текущей цели (только если клетка зарезервирована именно этим
## гномом и задание не завершено — чужой резерв не трогаем).
func _release_current_claim() -> void:
	if active_job == null or dig_target == INVALID_CELL or active_job.is_finished():
		return
	if not active_job.is_claimed_by(dig_target, dwarf_id):
		return
	var job_system := _get_job_system()
	if job_system != null:
		job_system.release_claim(active_job, dig_target)


func _clear_dig_state() -> void:
	dig_target = INVALID_CELL
	work_position = INVALID_CELL
	path.clear()
	_path_index = 0
	_swing_time = 0.0
	_stuck_timer = 0.0


# --- Анимация кирки ---

## Процедурная анимация кирки: в DIGGING — цикл замах → удар → возврат
## (поворот вокруг Z в плоскости экрана), в IDLE — покой, в MOVING — кирка
## убрана (visible = false).
func _update_pickaxe_animation(delta: float) -> void:
	if _pickaxe == null:
		return
	if state == State.DIGGING:
		_pickaxe.visible = true
		var cycle: float = maxf(hit_interval, 0.05)
		_swing_time = fmod(_swing_time + delta, cycle)
		_pickaxe.rotation.z = deg_to_rad(_swing_angle_deg(_swing_time / cycle))
	else:
		_pickaxe.visible = state != State.MOVING and state != State.CLIMBING
		_pickaxe.rotation.z = deg_to_rad(PICKAXE_REST_ANGLE_DEG)


## Угол кирки (градусы) для фазы цикла 0..1: замах (rest → windup ~75°),
## быстрый удар (windup → impact), удержание, возврат в покой.
func _swing_angle_deg(phase: float) -> float:
	if phase < SWING_WINDUP_END:
		var t: float = phase / SWING_WINDUP_END
		return lerpf(PICKAXE_REST_ANGLE_DEG, PICKAXE_WINDUP_ANGLE_DEG, smoothstep(0.0, 1.0, t))
	if phase < SWING_IMPACT_END:
		var t: float = (phase - SWING_WINDUP_END) / (SWING_IMPACT_END - SWING_WINDUP_END)
		return lerpf(PICKAXE_WINDUP_ANGLE_DEG, PICKAXE_IMPACT_ANGLE_DEG, smoothstep(0.0, 1.0, t))
	if phase < SWING_RETURN_START:
		return PICKAXE_IMPACT_ANGLE_DEG
	var t: float = (phase - SWING_RETURN_START) / (1.0 - SWING_RETURN_START)
	return lerpf(PICKAXE_IMPACT_ANGLE_DEG, PICKAXE_REST_ANGLE_DEG, smoothstep(0.0, 1.0, t))


## Число ударов кирки (моментов фазы SWING_IMPACT_END — кирка в крайней точке
## удара), приходящихся на интервал (текущая фаза _swing_time, +delta]. Урон
## клетке наносится только в эти моменты (P2-5): в замахе/удержании/возврате
## — 0 ударов. Учитывает переход через границу цикла и большие delta.
func _count_swing_impacts(delta: float) -> int:
	if delta <= 0.0:
		return 0
	var cycle: float = maxf(hit_interval, 0.05)
	var impact_time: float = SWING_IMPACT_END * cycle
	var start: float = fposmod(_swing_time, cycle)
	var end: float = start + delta
	if end < impact_time:
		return 0
	# Первый удар строго после start: impact_time (если start до него) или
	# impact_time + cycle (если момент удара уже пройден в этом цикле).
	var first: float = impact_time if start < impact_time else impact_time + cycle
	if first > end:
		return 0
	return 1 + int(floor((end - first) / cycle))


# --- HP клеток (общий реестр мира в DigJobSystem, float-время копки) ---

## Оставшееся время копки клетки при силе 1: из общего реестра DigJobSystem
## (HP — свойство мира), fallback — локальный словарь, если DigJobSystem в сцене нет.
func _get_cell_hp(cell: Vector3i, material: int) -> float:
	var job_system := _get_job_system()
	if job_system != null:
		return job_system.get_cell_hp(cell, material)
	var hp: float = float(_local_cell_hp.get(cell, 0.0))
	if hp <= 0.0:
		hp = MaterialDefs.get_dig_durability(material)
		if hp <= 0.0:
			hp = 1.0
		_local_cell_hp[cell] = hp
	return hp


## Сохранить HP клетки в общий реестр (hp <= 0 — запись сбрасывается).
func _set_cell_hp(cell: Vector3i, hp: float) -> void:
	var job_system := _get_job_system()
	if job_system != null:
		job_system.set_cell_hp(cell, hp)
	elif hp <= 0.0:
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


## DigJobSystem для _exit_tree: в _exit_tree родительская цепочка уже может быть
## недоступна, поэтому сначала кеш _job_system, затем кешированный _world, и
## только потом обход родителей (на случай, если цепочка ещё валидна).
func _find_job_system() -> DigJobSystem:
	if _job_system != null and is_instance_valid(_job_system):
		return _job_system
	var world := _world
	if world == null or not is_instance_valid(world):
		var node: Node = get_parent()
		while node != null:
			if node is VoxelWorld:
				world = node as VoxelWorld
				break
			node = node.get_parent()
	if world == null or not is_instance_valid(world):
		return null
	var found := world.get_node_or_null("DigJobSystem") as DigJobSystem
	if found != null:
		return found
	return world.find_child("DigJobSystem", true, false) as DigJobSystem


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

	_build_pickaxe()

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


## Кирка гнома (v0.10.0): узел-пивот Pickaxe (на плече, со стороны камеры z < 0)
## с древком PickaxeHandle и головкой PickaxeHead (MeshInstance3D). Вращение
## вокруг Z (плоскость экрана) — анимация замаха читается с ортокамеры.
func _build_pickaxe() -> void:
	_pickaxe = Node3D.new()
	_pickaxe.name = "Pickaxe"
	_pickaxe.position = PICKAXE_PIVOT_POS
	_pickaxe.rotation.z = deg_to_rad(PICKAXE_REST_ANGLE_DEG)
	add_child(_pickaxe)

	var handle := MeshInstance3D.new()
	handle.name = "PickaxeHandle"
	var handle_mesh := BoxMesh.new()
	handle_mesh.size = Vector3(
		PICKAXE_HANDLE_RADIUS * 2.0, PICKAXE_HANDLE_LENGTH, PICKAXE_HANDLE_RADIUS * 2.0)
	handle.mesh = handle_mesh
	handle.position = Vector3(0.0, PICKAXE_HANDLE_LENGTH * 0.5, 0.0)
	handle.material_override = _make_material(PICKAXE_HANDLE_COLOR)
	_pickaxe.add_child(handle)

	var head := MeshInstance3D.new()
	head.name = "PickaxeHead"
	var head_mesh := BoxMesh.new()
	head_mesh.size = PICKAXE_HEAD_SIZE
	head.mesh = head_mesh
	head.position = Vector3(0.0, PICKAXE_HANDLE_LENGTH, 0.0)
	head.material_override = _make_material(PICKAXE_HEAD_COLOR)
	_pickaxe.add_child(head)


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


# --- Визуальный эффект разрушения клетки ---

## Короткий выброс обломков цвета материала в центре разрушенной клетки
## (одноразовые частицы; узел DigDebris сам удаляется через 0.6 с).
func _spawn_dig_debris(cell: Vector3i, material: int) -> void:
	if not is_inside_tree():
		return
	var world := _get_world()
	var tree := get_tree()
	if world == null or tree == null:
		return
	var particles := CPUParticles3D.new()
	particles.name = "DigDebris"
	particles.one_shot = true
	particles.emitting = true
	particles.amount = 8
	particles.lifetime = 0.35
	particles.explosiveness = 0.95
	particles.direction = Vector3(0.0, 1.0, 0.0)
	particles.spread = 75.0
	particles.initial_velocity_min = 0.6
	particles.initial_velocity_max = 1.6
	particles.gravity = Vector3(0.0, -4.0, 0.0)
	particles.scale_amount_min = 0.6
	particles.scale_amount_max = 1.0
	var debris_mesh := BoxMesh.new()
	debris_mesh.size = Vector3(0.06, 0.06, 0.06)
	debris_mesh.material = _make_material(_debris_color(material))
	particles.mesh = debris_mesh
	world.add_child(particles)
	particles.global_position = Vector3(
		(float(cell.x) + 0.5) * VoxelWorld.VOXEL_SIZE,
		(float(cell.y) + 0.5) * VoxelWorld.VOXEL_SIZE,
		(float(cell.z) + 0.5) * VoxelWorld.VOXEL_SIZE)
	tree.create_timer(0.6).timeout.connect(func() -> void:
		if is_instance_valid(particles):
			particles.queue_free())


## Цвет обломков материала (совпадает с цветами blocky-библиотеки VoxelWorld).
func _debris_color(material: int) -> Color:
	match material:
		MaterialDefs.SOFT:
			return Color(0.62, 0.45, 0.26)
		MaterialDefs.NORMAL:
			return Color(0.50, 0.34, 0.20)
		MaterialDefs.DENSE:
			return Color(0.36, 0.24, 0.14)
		MaterialDefs.STONE:
			return Color(0.56, 0.57, 0.60)
		MaterialDefs.ORE:
			return Color(0.95, 0.76, 0.16)
		_:
			return Color(0.6, 0.6, 0.6)
