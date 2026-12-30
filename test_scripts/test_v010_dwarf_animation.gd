extends SceneTree

## Headless-раннер приёмочных проверок анимации кирки гнома (v0.10.0, ТЗ «Система копания гномами», критерий (6)).
## Проверяет:
##   - Кирка есть (Pickaxe: Node3D + PickaxeHandle/PickaxeHead MeshInstance3D).
##   - В DIGGING угол кирки меняется в цикле (rest −20° → windup +55° → impact −85° → возврат).
##   - В MOVING кирка скрыта (visible = false).
##   - В IDLE кирка видна в покое (rest angle).
##   - get_pickaxe/get_pickaxe_angle_deg/is_pickaxe_visible работают.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v010_dwarf_animation.gd

const VERSION: String = "0.10.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const PHYSICS_DELTA: float = 1.0 / 60.0

const VOXEL_STONE: int = MaterialDefs.STONE
const VOXEL_AIR: int = MaterialDefs.AIR

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _job_system: DigJobSystem = null
var _dwarf0: WorldDwarf = null


func _init() -> void:
	print("=== Тест анимации кирки гнома (v0.10.0): критерий (6) ===")
	print("Раннер: res://test_scripts/test_v010_dwarf_animation.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	await _check_scene_and_nodes()
	await _check_pickaxe_exists()
	await _check_pickaxe_idle_rest()
	await _check_pickaxe_hidden_in_moving()
	await _check_pickaxe_animation_in_digging()
	await _check_pickaxe_angle_range()
	await _check_damage_on_impact()  # P2-5: урон только на ударе (impact)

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
# a. Szene + узлы
# ------------------------------------------------------------------

func _check_scene_and_nodes() -> void:
	var res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var scene: PackedScene = res as PackedScene
	if scene == null:
		_fail("Сцена и узлы: все проверки", "voxel_world.tscn не загружена")
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Сцена и узлы: все проверки", "scene.instantiate() вернуло null")
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		_fail("Сцена и узлы: все проверки", "корень не VoxelWorld")
		return
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	_dwarf0 = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	for _i in range(30):
		await process_frame

	var ok: bool = _job_system != null and _dwarf0 != null
	if ok:
		_pass("Сцена: WorldDwarf0, DigJobSystem доступны")
	else:
		_fail("Сцена и узлы", "WorldDwarf0=%s DigJobSystem=%s" % [str(_dwarf0 != null), str(_job_system != null)])


# ------------------------------------------------------------------
# (6) Кирка есть: Pickaxe + PickaxeHandle + PickaxeHead
# ------------------------------------------------------------------

func _check_pickaxe_exists() -> void:
	if _dwarf0 == null:
		_fail("Кирка существует: все проверки", "гном не получен")
		return
	var pickaxe: Node3D = _dwarf0.get_pickaxe()
	var c_pickaxe: bool = pickaxe != null and pickaxe.name == "Pickaxe"
	var handle: Node = pickaxe.get_node_or_null("PickaxeHandle") if pickaxe != null else null
	var head: Node = pickaxe.get_node_or_null("PickaxeHead") if pickaxe != null else null
	var c_handle: bool = handle != null and handle.name == "PickaxeHandle"
	var c_head: bool = head != null and head.name == "PickaxeHead"
	var c_mesh_instance: bool = handle is MeshInstance3D and head is MeshInstance3D
	var ok: bool = c_pickaxe and c_handle and c_head and c_mesh_instance
	var details: String = "Pickaxe=%s(name=%s) PickaxeHandle=%s MeshInstance3D=%s PickaxeHead=%s MeshInstance3D=%s" % [
		str(pickaxe != null), pickaxe.name if pickaxe != null else "",
		str(handle != null), str(handle is MeshInstance3D if handle != null else false),
		str(head != null), str(head is MeshInstance3D if head != null else false)]
	if ok:
		_pass("Критерий (6): кирка есть — Pickaxe (Node3D) + PickaxeHandle + PickaxeHead (MeshInstance3D)")
	else:
		_fail("Критерий (6): кирка существует", details)


# ------------------------------------------------------------------
# (6) В IDLE кирка видна в покое (угол rest = −20°)
# ------------------------------------------------------------------

func _check_pickaxe_idle_rest() -> void:
	if _dwarf0 == null:
		_fail("Кирка в IDLE: все проверки", "гном не получен")
		return
	# Дождаться _ready (визуал построен).
	await process_frame
	await process_frame

	var c_visible: bool = _dwarf0.is_pickaxe_visible()
	var angle: float = _dwarf0.get_pickaxe_angle_deg()
	var c_rest_angle: bool = absf(angle - (-20.0)) < 1.0  # rest = −20°

	var ok: bool = c_visible and c_rest_angle
	var details: String = "видима=%s угол=%.1f° (ожидается ≈−20°)" % [str(c_visible), angle]
	if ok:
		_pass("Критерий (6): в IDLE кирка видна, угол покоя ≈ −20°")
	else:
		_fail("Критерий (6): кирка в состоянии IDLE", details)


# ------------------------------------------------------------------
# (6) В MOVING кирка скрыта
# ------------------------------------------------------------------

func _check_pickaxe_hidden_in_moving() -> void:
	if _dwarf0 == null or _job_system == null:
		_fail("Кирка в MOVING: все проверки", "гном или DigJobSystem не получены")
		return

	# В MOVING кирка должна быть скрыта — достаточно перевести гнома в состояние MOVING.
	_dwarf0.state = WorldDwarf.State.MOVING
	# Прогнать анимацию (в MOVING кирка должна быть скрыта).
	_dwarf0._physics_process(PHYSICS_DELTA)
	_dwarf0._update_pickaxe_animation(0.1)

	var c_hidden: bool = not _dwarf0.is_pickaxe_visible()
	var c_state_moving: bool = _dwarf0.state == WorldDwarf.State.MOVING

	var ok: bool = c_hidden and c_state_moving
	var details: String = "состояние=MOVING=%s кирка_скрыта=%s" % [str(c_state_moving), str(c_hidden)]

	# Вернуть в IDLE.
	_dwarf0.state = WorldDwarf.State.IDLE

	if ok:
		_pass("Критерий (6): в MOVING кирка скрыта (visible = false)")
	else:
		_fail("Критерий (6): кирка в состоянии MOVING", details)


# ------------------------------------------------------------------
# (6) В DIGGING угол меняется в цикле: замах → удар → возврат
# ------------------------------------------------------------------

func _check_pickaxe_animation_in_digging() -> void:
	if _dwarf0 == null:
		_fail("Анимация kopaniya: все проверки", "гном не получен")
		return

	_dwarf0.state = WorldDwarf.State.DIGGING
	_dwarf0._swing_time = 0.0

	# Прогнать несколько циклов анимации и зафиксировать диапазон углов.
	var min_angle: float = 1000.0
	var max_angle: float = -1000.0
	var saw_windup: bool = false
	var saw_impact: bool = false
	var saw_rest: bool = false
	var cycle: float = 0.8  # hit_interval

	# Прогнать ~3 полных цикла.
	var ticks: int = int(3.0 * cycle / PHYSICS_DELTA) + 5
	for i in range(ticks):
		_dwarf0._physics_process(PHYSICS_DELTA)
		_dwarf0._update_pickaxe_animation(PHYSICS_DELTA)
		var angle: float = _dwarf0.get_pickaxe_angle_deg()
		if angle < min_angle: min_angle = angle
		if angle > max_angle: max_angle = angle
		if absf(angle - 55.0) < 5.0: saw_windup = true
		if absf(angle - (-85.0)) < 5.0: saw_impact = true
		if absf(angle - (-20.0)) < 5.0: saw_rest = true

	# Вернуть в IDLE.
	_dwarf0.state = WorldDwarf.State.IDLE

	var c_visible: bool = _dwarf0.is_pickaxe_visible()
	var cycled: bool = max_angle - min_angle > 100.0  # большой разброс углов
	var c_range: bool = min_angle <= -70.0 and max_angle >= 40.0  # охватывает impact и windup
	var c_phases: bool = saw_windup and saw_impact and saw_rest

	var ok: bool = c_visible and cycled and c_range and c_phases
	var details: String = "видима=%s min=%.1f° max=%.1f° разброс=%.1f° windup(≈55°)=%s impact(≈−85°)=%s rest(≈−20°)=%s" % [
		str(c_visible), min_angle, max_angle, max_angle - min_angle, str(saw_windup), str(saw_impact), str(saw_rest)]

	if ok:
		_pass("Критерий (6): в DIGGING угол кирки циклится (замах ≈+55°, удар ≈−85°, возврат к −20°)")
	else:
		_fail("Критерий (6): анимация кирки в DIGGING", details)


# ------------------------------------------------------------------
# (6) Диапазон углов: rest −20°, windup +55°, impact −85°
# ------------------------------------------------------------------

func _check_pickaxe_angle_range() -> void:
	if _dwarf0 == null:
		_fail("Диапазон углов: все проверки", "гном не получен")
		return

	# Прямая проверка констант через _swing_angle_deg (внутренний метод, доступен в том же объекте).
	# rest phase=0 → −20°, windup фаза → +55°, impact фаза → −85°.
	var angle_rest: float = _dwarf0._swing_angle_deg(0.0)
	var angle_windup: float = _dwarf0._swing_angle_deg(0.35)  # конец замаха
	var angle_impact: float = _dwarf0._swing_angle_deg(0.50)  # удар

	var c_rest: bool = absf(angle_rest - (-20.0)) < 0.01
	var c_windup: bool = absf(angle_windup - 55.0) < 0.01
	var c_impact: bool = absf(angle_impact - (-85.0)) < 0.01

	var ok: bool = c_rest and c_windup and c_impact
	var details: String = "rest(phase=0)=%.1f° (ожидается −20°) windup(phase=0.35)=%.1f° (ожидается +55°) impact(phase=0.50)=%.1f° (ожидается −85°)" % [
		angle_rest, angle_windup, angle_impact]

	if ok:
		_pass("Критерий (6): углы анимации — rest −20°, windup +55°, impact −85°")
	else:
		_fail("Критерий (6): диапазон углов кирки", details)


# ------------------------------------------------------------------
# P2-5: урон наносится только на фазе удара кирки (impact)
# ------------------------------------------------------------------

func _check_damage_on_impact() -> void:
	if _dwarf0 == null or _job_system == null or _world == null:
		_fail("Урон по ударам (P2-5): все проверки", "гном, DigJobSystem или мир не получены")
		return
	var adapter := _world.get_adapter()
	if adapter == null:
		adapter = VoxelWorldAdapter.new(_world)
	var loaded: bool = await adapter.wait_until_loaded()
	for _i in range(10):
		await process_frame
	# Найти копаемую клетку под полом пещеры.
	var cell: Vector3i = Vector3i(-1, -1, -1)
	var material: int = VOXEL_AIR
	var found: bool = false
	for z in range(0, 3):
		for y in range(44, 50):
			for x in range(22, 28):
				var c: Vector3i = Vector3i(x, y, z)
				var m: int = adapter.get_material(c)
				if MaterialDefs.is_diggable(m):
					cell = c
					material = m
					found = true
					break
			if found: break
		if found: break
	if not found:
		_fail("Урон по ударам (P2-5): все проверки", "не удалось найти копаемую клетку под полом пещеры")
		return
	var durability: float = MaterialDefs.get_dig_durability(material)
	var job: DigJob = _job_system.create_dig_job(Vector2i(cell.x, cell.y), Vector2i(cell.x, cell.y), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Урон по ударам (P2-5): все проверки", "не удалось создать задание")
		return
	# Подготовить гнома к копанию одной клетки.
	job.add_worker(0)
	job.set_worker_state(0, DigJob.State.DIGGING)
	job.assigned_dwarf_id = 0
	_job_system.claim_cell(job, cell, 0)
	_dwarf0.active_job = job
	_dwarf0.dig_target = cell
	_dwarf0.work_position = _dwarf0.get_feet_cell()
	_dwarf0.state = WorldDwarf.State.DIGGING
	_dwarf0._job_system = _job_system
	_dwarf0._swing_time = 0.0
	# Обыстить физику, чтобы is_on_floor() работал в _tick_digging.
	for i in range(5):
		_dwarf0._physics_process(PHYSICS_DELTA)
	var cycle: float = maxf(_dwarf0.hit_interval, 0.05)  # 0.8 с
	var power: float = _dwarf0.get_effective_power()  # 1.0
	var dmg_per_hit: float = cycle * power
	# HP до копания.
	var hp0: float = _job_system.get_cell_hp(cell, material)
	var c_hp_init: bool = hp0 == durability
	# Фаза 1: замах, удар не пересекает фазу удара → HP не меняется.
	_dwarf0._swing_time = 0.1
	_dwarf0._tick_digging(0.1)
	var hp_windup: float = _job_system.get_cell_hp(cell, material)
	var c_no_dmg_windup: bool = hp_windup == hp0
	# Фаза 2: удар пересекает SWING_IMPACT_END → HP -= hit_interval·сила.
	_dwarf0._swing_time = 0.3
	_dwarf0._tick_digging(0.2)
	var hp_impact: float = _job_system.get_cell_hp(cell, material)
	var c_dmg_impact: bool = hp_impact == hp0 - dmg_per_hit
	# Фаза 3: снова замах без удара → HP не меняется дальше.
	_dwarf0._swing_time = 0.1
	_dwarf0._tick_digging(0.1)
	var hp_windup2: float = _job_system.get_cell_hp(cell, material)
	var c_no_dmg_windup2: bool = hp_windup2 == hp_impact
	# Наведём порядок.
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)
	_dwarf0.active_job = null
	_dwarf0.dig_target = Vector3i(-1, -1, -1)
	_dwarf0.state = WorldDwarf.State.IDLE
	_dwarf0._swing_time = 0.0
	var ok: bool = c_hp_init and c_no_dmg_windup and c_dmg_impact and c_no_dmg_windup2
	var details: String = "прочность=%.1f урон_за_удар=%.1f HP_до=%.1f после_замаха=%.1f (без_изменения=%s) после_удара=%.1f (ожидалось=%.1f) после_замаха_2=%.1f (без_изменения=%s)" % [
		durability, dmg_per_hit, hp0, hp_windup, str(c_no_dmg_windup),
		hp_impact, hp0 - dmg_per_hit, hp_windup2, str(c_no_dmg_windup2)]
	if ok:
		_pass("P2-5: урон наносится только на ударе (impact) — HP не меняется в замахе/возврате, уменьшается на hit_interval·эффективная_сила при ударе")
	else:
		_fail("P2-5: урон только на фазе удара кирки", details)
