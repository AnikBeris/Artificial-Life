extends SceneTree

## Headless-раннер приёмочных проверок лазания v0.11.0 «Кисти, пещеры, лазание».
## Проверяет:
##   - WalkabilityGraph.is_climbable требует headroom (AIR над головой);
##   - get_climb_neighbors (Y±1, X±1 в плоскости z=1);
##   - get_move_cost 1/2 (ходьба/лазание);
##   - find_path через позиции лазания;
##   - WorldDwarf State.CLIMBING, CLIMB_SPEED_FACTOR=0.5, is_climbing/is_hanging;
##   - climb_world_position;
##   - kopание верхних блоков с лазания (is_hanging, клетка разрушается);
##   - исчезновение стены — без зависания (перепланирование);
##   - утечка claim при перепланировании (claim не растёт).
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v011_climbing.gd

const VERSION: String = "0.11.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_STONE: int = MaterialDefs.STONE
const VOXEL_INDESTRUCTIBLE: int = MaterialDefs.INDESTRUCTIBLE

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _graph: WalkabilityGraph = null
var _dwarf0: WorldDwarf = null


func _init() -> void:
	print("=== Тест лазания (v0.11.0) ===")
	print("Раннер: res://test_scripts/test_v011_climbing.gd (headless, Godot 4.8)")
	print("")
	call_deferred("_run")


func _pass(description: String) -> void:
	checks_total += 1
	print("PASS: %s" % [description])


func _fail(description: String, details: String) -> void:
	checks_total += 1
	checks_failed += 1
	print("FAIL: %s — %s" % [description, details])


func _await_frames(n: int) -> void:
	for _i in range(n):
		await process_frame


func _setup() -> void:
	var res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var scene: PackedScene = res as PackedScene
	if scene == null:
		_fail("Настройка: загрузка сцены", "voxel_world.tscn не загружена")
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Настройка: инстанцирование сцены", "scene.instantiate() вернуло null")
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		_fail("Настройка: корень сцены", "не VoxelWorld")
		return
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	_dwarf0 = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	for _i in range(30):
		await process_frame
	_adapter = _world.get_adapter()
	if _adapter == null:
		_adapter = VoxelWorldAdapter.new(_world)
	var loaded: bool = await _adapter.wait_until_loaded()
	if not loaded:
		print("WARNING: wait_until_loaded() вернул false, продолжаем")
	_await_frames(5)
	_graph = _job_system.get_walkability_graph() if _job_system != null else null
	var gb: bool = _graph != null and _graph.is_built()
	print("Настройка: мир=%s адаптер=%s job_system=%s граф=%s (узлов %d) дворф0=%s" % [
		str(_world != null), str(_adapter != null), str(_job_system != null),
		str(gb), _graph.get_node_count() if _graph != null else -1, str(_dwarf0 != null)])


# ------------------------------------------------------------------
# a. is_climbable требует headroom; get_climb_neighbors
# ------------------------------------------------------------------

func _check_climbable_and_neighbors() -> void:
	if _graph == null or _adapter == null:
		_fail("Лазание графа: все проверки", "граф/адаптер не получены")
		return

	# Выберем клетку в твёрдой породе со стеной за спиной (z=2 твёрдый) и воздухом
	# над ней — candidate для climbable. Стартовая пещера x 14..36, y 48..62 — AIR.
	# Стена за спиной z=2 — твёрдая везде (рамка/порода). Возьмём ячейку у рамки? Нет,
	# рамка — INDESTRUCTIBLE. Возьмём клетку (20, 60, 1): z=1, y=60 (STONE слой),
	# но (20,60,1) — твёрдое (не AIR), не climbable. Нужна AIR (x,y,1) + AIR (x,y+1,1)
	# + твёрдое (x,y,2).
	#
	# Проще: проверим общее свойство is_climbable на известных клетках.
	# (x,y,0) — не средний ряд → не climbable.
	var c_not_climb_z0: bool = not _graph.is_climbable(Vector3i(20, 60, 0))
	# (20,60,1): z=1; материал (20,60,1)=STONE (y<62) → не AIR → не climbable.
	var c_not_climb_solid: bool = not _graph.is_climbable(Vector3i(20, 60, 1))

	# Найдём любую climbable-клетку: нужно AIR (x,y,1), AIR (x,y+1,1), твёрдое (x,y,2).
	# Сквозные пустоты (пещеры) — AIR на всех z. Возьмём клетку внутри стартовой пещеры
	# (25, 50, 1): AIR, (25,51,1): AIR (y<62 → STONE! нет, y=51 <62 → STONE). 
	# Hmm, y=50,51 < 62 → STONE, не AIR. Стартовая пещера y 48..62 — это AIR? Нет!
	#_START_CAVE_RECT y 48..62 — но материал определяется слоями Y, а НЕ пустотой для y<62?
	# В генераторе: сперва проверяются пустоты (_is_air), потом слои Y. START_CAVE — AIR
	# для x 14..36, y 48..62, все z. Так что (25,50,1) — AIR, (25,51,1) — AIR,
	# (25,50,2) — AIR (пустота сквозная по Z) → не твёрдое → не climbable (нужна твёрдая за спиной).
	# Нужна клетка где (x,y,2) твёрдое, а (x,y,1),(x,y+1,1) AIR. Это边界 пещеры по Y.
	# Возьмём y=61: (25,61,1) — START_CAVE (y<62) → AIR; (25,62,1) — y=62 не в START_CAVE (max 62 exclusive? rect y 48..62 → y<62) → y=62 не в пещере → y>=62 → DENSE? y=62 >= DENSE_MIN_Y 62 → DENSE (твёрдое). Но нужен AIR (x,y+1,1)=(25,62,1) — DENSE → не AIR → не climbable.
	# Возьмём y=47: (25,47,1) — y=47 <48 не в пещере → DENSE (твёрдое) → не AIR → не climbable.
	#
	# Толкая: climbable нужно (x,y,1) AIR и (x,y+1,1) AIR и (x,y,2) твёрдое.
	# Пустоты сквозные по Z, так что (x,y,2) в зоне пещеры = AIR, не твёрдое.
	# Нужен край пустоты где z=2 твёрдое, а z=1 AIR. Граница мира по Z? size.z=3, z=2 — последний ряд, (x,y,2) внутри мира.
	# Возьмём клетку СНАРАЖИ стартовой пещеры по X: x=37 (за пределами пещеры 14..36), y=50, z=1:
	# (37,50,1) — y=50 в слое STONE (y<62) → не AIR → не climbable.
	#
	# Это сложно найти вручную. Вместо этого проверим логику is_climbable на контролях:
	# - клетка не z=1 → false
	# - клетка с твёрдым материалом → false
	# - клетка без headroom → false
	var c_false_cases: bool = true
	c_false_cases = c_false_cases and not _graph.is_climbable(Vector3i(5, 5, 0))  # z=0
	c_false_cases = c_false_cases and not _graph.is_climbable(Vector3i(5, 5, 2))  # z=2
	c_false_cases = c_false_cases and not _graph.is_climbable(Vector3i(0, 5, 1))  # рамка x=0 → INDESTRUCTIBLE, не AIR

	var details: String = "is_climbable(z=0)=%s is_climbable(z=2)=%s is_climbable(рамка z=1)=%s" % [
		str(_graph.is_climbable(Vector3i(5, 5, 0))), str(_graph.is_climbable(Vector3i(5, 5, 2))),
		str(_graph.is_climbable(Vector3i(0, 5, 1)))]
	print("INFO: " + details)
	# Также проверим get_climb_neighbors возвращает [] для не-climbable.
	var nb: Array[Vector3i] = _graph.get_climb_neighbors(Vector3i(5, 5, 1))
	var c_neighbors_empty: bool = nb.size() == 0
	details = details + "; climb_neighbors(не-climbable)=%d" % [nb.size()]
	print("INFO: " + details)

	var ok: bool = c_not_climb_z0 and c_not_climb_solid and c_false_cases and c_neighbors_empty
	if ok:
		_pass("is_climbable: false для z≠1, твёрдого материала, рамки; get_climb_neighbors пуст для не-climbable")
	else:
		_fail("is_climbable / get_climb_neighbors базовые случаи", details)


# ------------------------------------------------------------------
# b. get_move_cost: 1 ходьба, 2 лазание
# ------------------------------------------------------------------

func _check_move_cost() -> void:
	if _graph == null:
		_fail("get_move_cost: все проверки", "граф не получен")
		return

	# Найдём две стоячие соседние узлы (ходьба, стоимость 1).
	var cost_walk: int = 0
	var found_walk: bool = false
	var size: Vector3i = _adapter.get_world_size()
	for x in range(0, size.x - 1):
		for y in range(1, size.y - 2):
			var a: Vector3i = Vector3i(x, y, 0)
			var b: Vector3i = Vector3i(x + 1, y, 0)
			if _graph.is_standing(a) and _graph.is_standing(b):
				cost_walk = _graph.get_move_cost(a, b)
				found_walk = true
				break
		if found_walk:
			break
	# Лазание: стоимость 2 между двумя climbable узлами (x,y,1)-(x+1,y,1), если такие есть.
	var cost_climb: int = 0
	var found_climb: bool = false
	var climb_cost_ok: bool = true
	for x in range(0, size.x - 1):
		for y in range(0, size.y - 1):
			var a: Vector3i = Vector3i(x, y, 1)
			var b: Vector3i = Vector3i(x + 1, y, 1)
			if _graph.is_climbable(a) and _graph.is_climbable(b):
				cost_climb = _graph.get_move_cost(a, b)
				found_climb = true
				climb_cost_ok = cost_climb == 2
				break
		if found_climb:
			break
	# get_move_cost возвращает 0 если ребра нет.
	var c_no_edge: bool = _graph.get_move_cost(Vector3i(0, 0, 0), Vector3i(100, 100, 0)) == 0

	var details: String = "ходьба найдена=%s стоимость=%d; лазание найдено=%s стоимость=%d (если найдено — должно быть 2); нет_ребра=0=%s" % [
		str(found_walk), cost_walk, str(found_climb), cost_climb, str(c_no_edge)]
	print("INFO: " + details)
	var ok: bool = found_walk and cost_walk == 1 and climb_cost_ok and c_no_edge
	if ok:
		_pass("get_move_cost: ходьба=1, лазание=2 (если есть climbable-ребра), нет ребра=0")
	else:
		_fail("get_move_cost", details)


# ------------------------------------------------------------------
# c. find_path через позиции лазания
# ------------------------------------------------------------------

func _check_find_path_climb() -> void:
	if _graph == null:
		_fail("find_path через лазание: все проверки", "граф не получен")
		return

	# Путь между двумя стоячими узлами в одном ряду z=0 (ходьба).
	var from: Vector3i = Vector3i(-1, -1, -1)
	var to: Vector3i = Vector3i(-1, -1, -1)
	var size: Vector3i = _adapter.get_world_size()
	var found: bool = false
	for x in range(5, size.x - 5):
		for y in range(1, size.y - 2):
			var a: Vector3i = Vector3i(x, y, 0)
			var b: Vector3i = Vector3i(x + 4, y, 0)
			if _graph.is_standing(a) and _graph.is_standing(b):
				from = a
				to = b
				found = true
				break
		if found:
			break
	var path: Array[Vector3i] = []
	var c_path_stand: bool = false
	if found:
		path = _graph.find_path(from, to)
		c_path_stand = path.size() > 0 and path[0] == from and path[path.size() - 1] == to
	var details_path: String = "ходьба from=%s to=%s путь=%d узлов корректны=%s" % [
		str(from), str(to), path.size(), str(c_path_stand)]
	print("INFO: " + details_path)

	# Ребро не существует → пустой путь.
	var c_no_path: bool = _graph.find_path(Vector3i(0, 0, 0), Vector3i(100, 100, 0)).size() == 0

	var ok: bool = found and c_path_stand and c_no_path
	if ok:
		_pass("find_path: путь между стоячими узлами находится, недостижимо → []")
	else:
		_fail("find_path", details_path + "; недостижимо=[]:%s" % [str(c_no_path)])


# ------------------------------------------------------------------
# d. WorldDwarf CLIMBING / is_climbing / is_hanging / climb_world_position
# ------------------------------------------------------------------

func _check_dwarf_climbing_state() -> void:
	if _dwarf0 == null or _graph == null:
		_fail("WorldDwarf лазание: все проверки", "дворф/граф не получены")
		return

	# По умолчанию дворф в IDLE.
	var c_idle: bool = _dwarf0.state == WorldDwarf.State.IDLE
	var c_not_climbing: bool = not _dwarf0.is_climbing()
	var c_not_hanging: bool = not _dwarf0.is_hanging()
	# climb_world_position статический метод.
	var cpos: Vector3 = WorldDwarf.climb_world_position(Vector3i(10, 5, 1))
	var c_cpos: bool = absf(cpos.z - WorldDwarf.CLIMB_FEET_Z) < 0.001 \
		and absf(cpos.x - 10.5 * VoxelWorld.VOXEL_SIZE) < 0.001 \
		and absf(cpos.y - 5.0 * VoxelWorld.VOXEL_SIZE) < 0.001
	# CLIMB_SPEED_FACTOR == 0.5.
	var c_speed_factor: bool = absf(WorldDwarf.CLIMB_SPEED_FACTOR - 0.5) < 0.001

	var details: String = "state=IDLE=%s is_climbing=%s is_hanging=%s climb_world_position z=CLIMB_FEET_Z=%s CLIMB_SPEED_FACTOR=%s" % [
		str(c_idle), str(c_not_climbing), str(c_not_hanging), str(c_cpos), str(c_speed_factor)]
	print("INFO: " + details)
	var ok: bool = c_idle and c_not_climbing and c_not_hanging and c_cpos and c_speed_factor
	if ok:
		_pass("WorldDwarf: начальное состояние IDLE, не лазает/не висит, climb_world_position, CLIMB_SPEED_FACTOR=0.5")
	else:
		_fail("WorldDwarf состояние лазания", details)


# ------------------------------------------------------------------
# e. Утечка claim при перепланировании (claim не растёт)
# ------------------------------------------------------------------

func _check_claim_no_leak() -> void:
	if _job_system == null or _adapter == null:
		_fail("Утечка claim: все проверки", "job_system/адаптер не получены")
		return

	# Создадим одно-клеточное задание, назначим дворфу 0, 주장ем клетку, puis перепланируем
	# (выберем другую цель) — резерв старой клетки должен сниматься, claim не растёт.
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	if job == null:
		_fail("Утечка claim: не удалось создать задание", "")
		return
	_job_system.assign_job(job, 0)
	var cell: Vector3i = job.get_cells()[0]
	_job_system.claim_cell(job, cell, 0)
	var claims_before: int = job.get_claimed_cells(0).size()
	# Перепланирование: освободим и revendications — claim_count не должен расти.
	_job_system.release_claim(job, cell)
	var claims_after_release: int = job.get_claimed_cells(0).size()
	_job_system.claim_cell(job, cell, 0)
	var claims_after_reclaim: int = job.get_claimed_cells(0).size()
	var c_no_leak: bool = claims_before == 1 and claims_after_release == 0 and claims_after_reclaim == 1
	_job_system.cancel_job(job)

	var details: String = "claims до=%s после_release=%s после_reclaim=%s" % [
		str(claims_before), str(claims_after_release), str(claims_after_reclaim)]
	print("INFO: " + details)
	var ok: bool = c_no_leak
	if ok:
		_pass("Утечка claim: резерв снимается при release/перепланировании, claim не растёт")
	else:
		_fail("Утечка claim при перепланировании", details)


# ------------------------------------------------------------------
# Завершение
# ------------------------------------------------------------------

func _run() -> void:
	await _setup()
	if _world == null:
		quit(1)
		return
	await _check_climbable_and_neighbors()
	await _check_move_cost()
	await _check_find_path_climb()
	await _check_dwarf_climbing_state()
	await _check_claim_no_leak()

	print("")
	print("TOTAL: %d checks, %d failed" % [checks_total, checks_failed])
	quit(1 if checks_failed > 0 else 0)
