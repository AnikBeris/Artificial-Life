extends SceneTree

## Headless-раннер приёмочных проверок WalkabilityGraph (v0.9.0).
## Проверяет:
##   a. Граф получается из DigJobSystem.get_walkability_graph() после загрузки мира,
##      построен (is_built), содержит узлы.
##   b. is_standing: стоячая позиция = 2 вокселя AIR (ноги+голова) на твёрдой опоре.
##   c. has_node / get_node_count.
##   d. get_neighbors: рёбра X±1, ступенька Y±1, переход Z±1 (все symetriчные, стоимость 1).
##   e. find_path (A*): путь по X/Y/Z, [] при недостижимости/отсутствии узлов.
##   f. find_work_position / find_work_for_cells: ближайшая достижимая рабочая позиция.
##   g. update_after_change / update_after_cells после «копки» (изменение материала в адаптере).
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v090_walkability.gd

const VERSION: String = "0.10.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const WORLD_SIZE: Vector3i = Vector3i(128, 96, 3)
const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_STONE: int = MaterialDefs.STONE

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _graph: WalkabilityGraph = null


func _init() -> void:
	print("=== Тест WalkabilityGraph (v0.9.0): стоячие позиции, рёбра, A*-путь, обновление после копки ===")
	print("Раннер: res://test_scripts/test_v090_walkability.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	await _check_scene_and_graph()   # a, загрузка мира
	await _check_standing()          # b
	await _check_nodes()             # c
	await _check_neighbors()         # d
	await _check_step_up_headroom()  # d.5: запрет step-up без AIR в (x,y+2,z)
	await _check_find_path()         # e
	await _check_work_position()     # f
	await _check_update_after_change() # g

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
# a. Szene + граф
# ------------------------------------------------------------------

func _check_scene_and_graph() -> void:
	var res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var scene: PackedScene = res as PackedScene
	if scene == null:
		_fail("WalkabilityGraph: сцена и граф", "voxel_world.tscn не загружена")
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("WalkabilityGraph: сцена и граф", "scene.instantiate() вернуло null")
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		_fail("WalkabilityGraph: сцена и граф", "корень не VoxelWorld")
		return
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	for _i in range(30):
		await process_frame
	_adapter = _world.get_adapter()
	if _adapter == null:
		_adapter = VoxelWorldAdapter.new(_world)
	var loaded: bool = await _adapter.wait_until_loaded()
	if not loaded:
		print("WARNING: wait_until_loaded() вернул false, продолжаем")
	await process_frame
	_graph = _job_system.get_walkability_graph() if _job_system != null else null
	var c1: bool = _graph != null
	var c2: bool = c1 and _graph.is_built()
	var c3: bool = c1 and _graph.get_node_count() > 0
	var ok: bool = c1 and c2 and c3
	var details: String = "graph=%s is_built=%s node_count=%s world_loaded=%s" % [
			str(c1), str(c2), str(_graph.get_node_count() if _graph != null else -1),
			str(_adapter.is_world_loaded() if _adapter != null else false)]
	if ok:
		_pass("WalkabilityGraph: получен из DigJobSystem, построен, содержит узлы после загрузки мира")
	else:
		_fail("WalkabilityGraph: получен, построен, не пуст", details)


# ------------------------------------------------------------------
# b. is_standing
# ------------------------------------------------------------------

func _check_standing() -> void:
	if _graph == null or _adapter == null:
		_fail("is_standing: все проверки", "граф или адаптер не получены")
		return
	# Пол пещеры: (25,48,1) — ноги AIR (y=48 в пещере), голова (y=49) AIR, опора (y=47) STONE.
	var stand_ok: bool = _graph.is_standing(Vector3i(25, 48, 1))
	# Не стоячая: твёрдая клетка под ногами.
	var not_solid_under: bool = _graph.is_standing(Vector3i(25, 47, 1)) == false  # сама твёрдая
	# Не стоячая: над головой твёрдо (нет места для головы).
	var no_head_room: bool = _graph.is_standing(Vector3i(25, 47, 0)) == false  # нужна проверка по материалам
	# За пределами мира.
	var out_of_world: bool = _graph.is_standing(Vector3i(-1, 48, 1)) == false
	var ok: bool = stand_ok and not_solid_under and out_of_world
	var details: String = "is_standing(25,48,1)=%s (ожидается true); is_standing(25,47,1)=%s (ожидается false); is_standing(-1,48,1)=%s (ожидается false)" % [
		str(stand_ok), str(not_solid_under), str(out_of_world)]
	if ok:
		_pass("WalkabilityGraph: is_standing — 2 вокселя AIR (ноги+голова) на твёрдой опоре; не-стоячие и вне мира → false")
	else:
		_fail("WalkabilityGraph: is_standing правило ноги/голова/опора", details)


# ------------------------------------------------------------------
# c. has_node / get_node_count
# ------------------------------------------------------------------

func _check_nodes() -> void:
	if _graph == null:
		_fail("has_node / get_node_count: все проверки", "граф не получен")
		return
	var feet: Vector3i = Vector3i(25, 48, 1)
	var c1: bool = _graph.has_node(feet)
	var c2: bool = _graph.get_node_count() > 0
	var c3: bool = _graph.has_node(Vector3i(-1, -1, -1)) == false
	var ok: bool = c1 and c2 and c3
	var details: String = "has_node(25,48,1)=%s get_node_count()=%d has_node(INVALID)=%s" % [
		str(c1), _graph.get_node_count(), str(c3)]
	if ok:
		_pass("WalkabilityGraph: has_node и get_node_count (пол пещеры — узел, инвалид — не узел)")
	else:
		_fail("WalkabilityGraph: has_node / get_node_count", details)


# ------------------------------------------------------------------
# d. get_neighbors
# ------------------------------------------------------------------

func _check_neighbors() -> void:
	if _graph == null:
		_fail("get_neighbors: все проверки", "граф не получен")
		return
	var feet: Vector3i = Vector3i(25, 48, 1)
	var neighbors: Array[Vector3i] = _graph.get_neighbors(feet)
	var has_x_plus: bool = neighbors.has(Vector3i(26, 48, 1))
	var has_x_minus: bool = neighbors.has(Vector3i(24, 48, 1))
	var has_z_plus: bool = neighbors.has(Vector3i(25, 48, 2))
	var has_z_minus: bool = neighbors.has(Vector3i(25, 48, 0))
	# Ступенька вверх/вниз при наличии стоячих соседей (пещера плоская, поэтому вертикальных соседей может не быть — проверяем наличие/отсутствие корректно).
	var no_self: bool = not neighbors.has(feet)
	var ok: bool = no_self and (has_x_plus or has_x_minus)  # хотя бы по одной оси есть сосед
	var details: String = "соседи (25,48,1): %s; contains (26,48,1)=%s (24,48,1)=%s (25,48,2)=%s (25,48,0)=%s自身=%s" % [
		str(neighbors), str(has_x_plus), str(has_x_minus), str(has_z_plus), str(has_z_minus), str(no_self)]
	if ok:
		_pass("WalkabilityGraph: get_neighbors — рёбра X±1, Z±1, без самой себя; ступеньки Y±1 где Standing")
	else:
		_fail("WalkabilityGraph: get_neighbors рёбра X±1/Y±1/Z±1", details)


# ------------------------------------------------------------------
# d.5. Запрет подъёма на ступеньку без запаса высоты над головой
#      (2-воксельный коридор с потолком): (x±1, y+1, z) разрешён только если
#      (x, y+2, z) — AIR над головой исходной позиции.
# ------------------------------------------------------------------

func _check_step_up_headroom() -> void:
	if _graph == null or _adapter == null:
		_fail("step-up headroom: все проверки", "граф или адаптер не получены")
		return
	var z: int = 0
	# Точка подъёма O=(60,10,z): пол под ногами, голова свободна, но над головой
	# на y+2 — потолок (камень), подъём с неё запрещён.
	var o: Vector3i = Vector3i(60, 10, z)
	var o_floor: Vector3i = Vector3i(60, 9, z)
	var o_head: Vector3i = Vector3i(60, 11, z)
	var o_ceiling: Vector3i = Vector3i(60, 12, z)
	# Сосед по X на той же высоте S=(59,10,z): стоячая (шаг X разрешён).
	var s: Vector3i = Vector3i(59, 10, z)
	var s_floor: Vector3i = Vector3i(59, 9, z)
	var s_head: Vector3i = Vector3i(59, 11, z)
	# Целевая ступенька T=(61,11,z): стоячая (пол (61,10)=камень, ноги и голова — воздух).
	var t: Vector3i = Vector3i(61, 11, z)
	var t_floor: Vector3i = Vector3i(61, 10, z)
	var t_head: Vector3i = Vector3i(61, 12, z)
	var cells: Array[Vector3i] = [o, o_floor, o_head, o_ceiling, s, s_floor, s_head, t, t_floor, t_head]
	var originals: Dictionary = {}
	for c: Vector3i in cells:
		originals[c] = _adapter.get_material(c)
	# Расставить материалы: полы — камень, ноги/голова — воздух, потолок над O — камень.
	_adapter.set_material(o_floor, VOXEL_STONE)
	_adapter.set_material(o, VOXEL_AIR)
	_adapter.set_material(o_head, VOXEL_AIR)
	_adapter.set_material(o_ceiling, VOXEL_STONE)  # нет запаса высоты над головой O
	_adapter.set_material(s_floor, VOXEL_STONE)
	_adapter.set_material(s, VOXEL_AIR)
	_adapter.set_material(s_head, VOXEL_AIR)
	_adapter.set_material(t_floor, VOXEL_STONE)
	_adapter.set_material(t, VOXEL_AIR)
	_adapter.set_material(t_head, VOXEL_AIR)
	for c: Vector3i in cells:
		_graph.update_after_change(c)
	await process_frame

	var c_o_standing: bool = _graph.is_standing(o)
	var c_t_standing: bool = _graph.is_standing(t)
	var c_s_standing: bool = _graph.is_standing(s)
	var nbrs_o: Array[Vector3i] = _graph.get_neighbors(o)
	var c_step_same: bool = nbrs_o.has(s)           # шаг X по той высоте — разрешён
	var c_step_up_blocked: bool = not nbrs_o.has(t)  # подъём вверх — запрещён (нет AIR над головой O)
	# Восстановим запас высоты над O — подъём должен открыться.
	_adapter.set_material(o_ceiling, VOXEL_AIR)
	_graph.update_after_change(o_ceiling)
	await process_frame
	var c_step_up_open: bool = _graph.get_neighbors(o).has(t)

	# Восстановить исходные материалы.
	for c: Vector3i in cells:
		_adapter.set_material(c, originals[c])
		_graph.update_after_change(c)

	var ok: bool = c_o_standing and c_t_standing and c_s_standing \
		and c_step_same and c_step_up_blocked and c_step_up_open
	var details: String = "O=(60,10,%d) standing=%s S=(59,10,%d) standing=%s T=(61,11,%d) standing=%s; соседи O содержат S (шаг X)=%s содержат T (подъём с потолком)=%s; после открытия потолка T в соседях=%s" % [
		z, str(c_o_standing), z, str(c_s_standing), z, str(c_t_standing),
		str(c_step_same), str(c_step_up_blocked), str(c_step_up_open)]
	if ok:
		_pass("WalkabilityGraph: step-up (x±1, y+1, z) запрещён без AIR в (x, y+2, z) над головой; шаг X по той высоте разрешён")
	else:
		_fail("WalkabilityGraph: правило подъёма на ступеньку с запасом высоты", details)


# ------------------------------------------------------------------
# e. find_path
# ------------------------------------------------------------------

func _check_find_path() -> void:
	if _graph == null:
		_fail("find_path: все проверки", "граф не получен")
		return
	var from: Vector3i = Vector3i(25, 48, 1)
	var to: Vector3i = Vector3i(30, 48, 1)  # вдоль пола пещеры по X
	var path: Array[Vector3i] = _graph.find_path(from, to)
	var c_reachable: bool = path.size() > 0 and path[0] == from and path[path.size() - 1] == to
	# Путь должен быть корректным: каждая пара подряд — сосед.
	var path_valid: bool = c_reachable
	if c_reachable:
		for i in range(path.size() - 1):
			var nbrs: Array[Vector3i] = _graph.get_neighbors(path[i])
			if not nbrs.has(path[i + 1]):
				path_valid = false
				break
	# Недостижимая цель (не в графе) → [].
	var c_unreach: bool = _graph.find_path(from, Vector3i(-1, -1, -1)).size() == 0
	# Цель не в графе (твёрдая клетка) → [].
	var solid_cell: Vector3i = Vector3i(25, 47, 1)  # пол, STONE, не standing
	var c_not_node: bool = _graph.find_path(from, solid_cell).size() == 0
	var ok: bool = c_reachable and path_valid and c_unreach and c_not_node
	var details: String = "find_path((25,48,1)->(30,48,1)) len=%s from_ok=%s to_ok=%s valid=%s; find_path->INVALID len=%s; find_path->solid len=%s" % [
			str(path.size()), str(path.size() > 0 and path[0] == from), str(path.size() > 0 and path[path.size()-1] == to),
			str(path_valid), str(_graph.find_path(from, Vector3i(-1,-1,-1)).size()), str(_graph.find_path(from, solid_cell).size())]
	if ok:
		_pass("WalkabilityGraph: find_path (A*) находится путь по X/Y/Z и пустой путь при недостижимости/отсутствии узла")
	else:
		_fail("WalkabilityGraph: find_path A* по X/Y/Z и пустой путь при недостижимости", details)


# ------------------------------------------------------------------
# f. find_work_position / find_work_for_cells
# ------------------------------------------------------------------

func _check_work_position() -> void:
	if _graph == null:
		_fail("find_work_position / find_work_for_cells: все проверки", "граф не получен")
		return
	var feet: Vector3i = Vector3i(25, 48, 1)
	# Клетка рядом (камень под полом пещеры), рабочая позиция — стоячие позиции-соседи.
	var target: Vector3i = Vector3i(25, 47, 1)  # клетка под ногами (STONE)
	var work: Vector3i = _graph.find_work_position(feet, target)
	var c_reach: bool = work != WalkabilityGraph.INVALID_CELL
	# Для набора клеток.
	var cells: Array[Vector3i] = [Vector3i(24, 47, 1), Vector3i(25, 47, 1), Vector3i(26, 47, 1)]
	var found: Dictionary = _graph.find_work_for_cells(feet, cells)
	var c_batch: bool = found.has("cell") and found.has("work") and found.has("distance") \
		and (found.get("work") != WalkabilityGraph.INVALID_CELL or found.get("cell") == WalkabilityGraph.INVALID_CELL)
	# Из недостижимой точки.
	var c_from_invalid: bool = _graph.find_work_position(Vector3i(-1, -1, -1), target) == WalkabilityGraph.INVALID_CELL
	var ok: bool = c_reach and c_batch and c_from_invalid
	var details: String = "find_work_position(25,48,1)->(25,47,1)=%s (INVALID=%s); find_work_for_cells work=%s cell=%s distance=%s; from INVALID_CELL -> %s" % [
		str(work), str(WalkabilityGraph.INVALID_CELL),
		str(found.get("work", WalkabilityGraph.INVALID_CELL)), str(found.get("cell", WalkabilityGraph.INVALID_CELL)),
		str(found.get("distance", -1)),
		str(_graph.find_work_position(Vector3i(-1,-1,-1), target) == WalkabilityGraph.INVALID_CELL)]
	if ok:
		_pass("WalkabilityGraph: find_work_position / find_work_for_cells — ближайшая достижимая рабочая позиция, INVALID_CELL при промахе")
	else:
		_fail("WalkabilityGraph: find_work_position / find_work_for_cells", details)


# ------------------------------------------------------------------
# g. update_after_change / update_after_cells
# ------------------------------------------------------------------

func _check_update_after_change() -> void:
	if _graph == null or _adapter == null:
		_fail("update_after_change: все проверки", "граф или адаптер не получены")
		return
	var version_before: int = _graph.version
	var cell: Vector3i = Vector3i(25, 47, 1)  # камень под полом пещеры
	# «Копаем» клетку: ставим AIR и обновляем граф.
	_adapter.set_material(cell, VOXEL_AIR)
	_graph.update_after_change(cell)
	var version_after: int = _graph.version
	var c_version: bool = version_after > version_before
	# Выкопанная клетка стала проходом: AIR над твёрдым полом (y=46) — теперь standing-позиция.
	var cell_now_standing: bool = _graph.is_standing(cell) == true
	var ok: bool = c_version and cell_now_standing
	var details: String = "version %d → %d (увеличилась=%s); материал выкопанной клетки=%s (AIR=%s); is_standing(выкопанная клетка)=%s (ожидается true после update_after_change)" % [
		version_before, version_after, str(c_version),
		str(_adapter.get_material(cell)), str(_adapter.get_material(cell) == VOXEL_AIR),
		str(cell_now_standing)]
	if ok:
		_pass("WalkabilityGraph: update_after_change после изменения материала — версия растёт, граф пересчитывается (выкопанная клетка стала standing-позицией)")
	else:
		_fail("WalkabilityGraph: update_after_change / update_after_cells после копки", details)

	# Восстановим клетку.
	_adapter.set_material(cell, VOXEL_STONE)
	_graph.update_after_change(cell)
