extends SceneTree

## Headless-раннер приёмочных проверок кистей и пещер v0.11.0 «Кисти, пещеры, лазание».
## Проверяет:
##   a. Размеры кистей DigJob: get_mode_width/height/depth/rows/name/size_text,
##      get_stamp_origin; TUNNEL 3×3×2 (z=0..1, z=2 не тронется).
##   b. analyze_stamp / create_brush_job:
##      полностью выкопанный тоннель → already_dug; частично выкопанный → остаток;
##      пещеры SMALL 5×4 / MEDIUM 7×6 / LARGE 9×6, фактические ряды 3;
##      оболочка+основание → INDESTRUCTIBLE, основание НЕ проём;
##      проёмы AIR там, где тоннель примыкает; пещера без проёма (18,63) → no_opening,
##      мир не меняется; задание на внутренность, оболочка не в задании.
##   c. Цветовая классификация: доступные → COLOR_ACCESSIBLE (зелёный),
##      недоступные → жёлтый, оболочка/запрет → красный, проёмы/AIR — без подсветки;
##      узлы превью ZonePreview/ZonePreviewGrid/ZonePreviewCells присутствуют.
##   d. Сценарий: тоннель → пещера → гномы копают (ускорение, лимит кадров),
##      тоннель DONE, внутренность AIR, оболочка INDESTRUCTIBLE цела, нет SUSPENDED/BLOCKED.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v011_brushes_caves.gd

const VERSION: String = "0.11.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_STONE: int = MaterialDefs.STONE
const VOXEL_DENSE: int = MaterialDefs.DENSE
const VOXEL_INDESTRUCTIBLE: int = MaterialDefs.INDESTRUCTIBLE

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _tool: DigZoneTool = null
var _graph: WalkabilityGraph = null
var _hud: VoxelHUD = null


func _init() -> void:
	print("=== Тест кистей и пещер (v0.11.0) ===")
	print("Раннер: res://test_scripts/test_v011_brushes_caves.gd (headless, Godot 4.8)")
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


func _restore_cells(cells: Array[Vector3i], material: int) -> void:
	for c: Vector3i in cells:
		_adapter.set_material(c, material)
		_job_system.clear_cell_hp(c)
	var graph: WalkabilityGraph = _job_system.get_walkability_graph()
	if graph != null and graph.is_built():
		graph.update_after_cells(cells)
	_await_frames(3)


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
	_tool = _world.get_node_or_null("DigZoneTool") as DigZoneTool
	_hud = _world.get_node_or_null("VoxelHUD") as VoxelHUD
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
	print("Настройка: мир=%s адаптер=%s job_system=%s tool=%s hud=%s граф=%s (узлов %d)" % [
		str(_world != null), str(_adapter != null), str(_job_system != null),
		str(_tool != null), str(_hud != null), str(gb),
		_graph.get_node_count() if _graph != null else -1])


# ------------------------------------------------------------------
# a. Размеры кистей и штампов
# ------------------------------------------------------------------

func _check_brush_dimensions() -> void:
	if _job_system == null:
		_fail("Размеры кистей: все проверки", "DigJobSystem не получен")
		return

	var details: Array[String] = []
	var ok: bool = true

	ok = ok and DigJob.get_mode_width(DigJob.Mode.TUNNEL) == 3
	ok = ok and DigJob.get_mode_width(DigJob.Mode.SMALL_CAVE) == 5
	ok = ok and DigJob.get_mode_width(DigJob.Mode.MEDIUM_CAVE) == 7
	ok = ok and DigJob.get_mode_width(DigJob.Mode.LARGE_CAVE) == 9
	details.append("width TUNNEL=%d SMALL=%d MEDIUM=%d LARGE=%d" % [
		DigJob.get_mode_width(DigJob.Mode.TUNNEL), DigJob.get_mode_width(DigJob.Mode.SMALL_CAVE),
		DigJob.get_mode_width(DigJob.Mode.MEDIUM_CAVE), DigJob.get_mode_width(DigJob.Mode.LARGE_CAVE)])

	ok = ok and DigJob.get_mode_height(DigJob.Mode.TUNNEL) == 3
	ok = ok and DigJob.get_mode_height(DigJob.Mode.SMALL_CAVE) == 4
	ok = ok and DigJob.get_mode_height(DigJob.Mode.MEDIUM_CAVE) == 6
	ok = ok and DigJob.get_mode_height(DigJob.Mode.LARGE_CAVE) == 6
	details.append("height TUNNEL=%d SMALL=%d MEDIUM=%d LARGE=%d" % [
		DigJob.get_mode_height(DigJob.Mode.TUNNEL), DigJob.get_mode_height(DigJob.Mode.SMALL_CAVE),
		DigJob.get_mode_height(DigJob.Mode.MEDIUM_CAVE), DigJob.get_mode_height(DigJob.Mode.LARGE_CAVE)])

	ok = ok and DigJob.get_mode_depth(DigJob.Mode.TUNNEL) == 2
	ok = ok and DigJob.get_mode_depth(DigJob.Mode.SMALL_CAVE) == 4
	ok = ok and DigJob.get_mode_depth(DigJob.Mode.MEDIUM_CAVE) == 6
	ok = ok and DigJob.get_mode_depth(DigJob.Mode.LARGE_CAVE) == 6
	details.append("depth TUNNEL=%d SMALL=%d MEDIUM=%d LARGE=%d" % [
		DigJob.get_mode_depth(DigJob.Mode.TUNNEL), DigJob.get_mode_depth(DigJob.Mode.SMALL_CAVE),
		DigJob.get_mode_depth(DigJob.Mode.MEDIUM_CAVE), DigJob.get_mode_depth(DigJob.Mode.LARGE_CAVE)])

	ok = ok and DigJob.get_mode_rows(DigJob.Mode.TUNNEL, 3) == 2
	ok = ok and DigJob.get_mode_rows(DigJob.Mode.SMALL_CAVE, 3) == 3
	ok = ok and DigJob.get_mode_rows(DigJob.Mode.MEDIUM_CAVE, 3) == 3
	ok = ok and DigJob.get_mode_rows(DigJob.Mode.LARGE_CAVE, 3) == 3
	details.append("rows(3) TUNNEL=%d SMALL=%d MEDIUM=%d LARGE=%d" % [
		DigJob.get_mode_rows(DigJob.Mode.TUNNEL, 3), DigJob.get_mode_rows(DigJob.Mode.SMALL_CAVE, 3),
		DigJob.get_mode_rows(DigJob.Mode.MEDIUM_CAVE, 3), DigJob.get_mode_rows(DigJob.Mode.LARGE_CAVE, 3)])

	ok = ok and DigJob.get_mode_name(DigJob.Mode.TUNNEL) == "Тоннель"
	ok = ok and DigJob.get_mode_name(DigJob.Mode.SMALL_CAVE) == "Малая пещера"
	ok = ok and DigJob.get_mode_name(DigJob.Mode.MEDIUM_CAVE) == "Средняя пещера"
	ok = ok and DigJob.get_mode_name(DigJob.Mode.LARGE_CAVE) == "Большая пещера"
	ok = ok and DigJob.get_mode_size_text(DigJob.Mode.TUNNEL) == "3×3×2"
	ok = ok and DigJob.get_mode_size_text(DigJob.Mode.SMALL_CAVE) == "5×4×4"
	ok = ok and DigJob.get_mode_size_text(DigJob.Mode.MEDIUM_CAVE) == "7×6×6"
	ok = ok and DigJob.get_mode_size_text(DigJob.Mode.LARGE_CAVE) == "9×6×6"
	details.append("names=%s/%s/%s/%s size=%s/%s/%s/%s" % [
		DigJob.get_mode_name(DigJob.Mode.TUNNEL), DigJob.get_mode_name(DigJob.Mode.SMALL_CAVE),
		DigJob.get_mode_name(DigJob.Mode.MEDIUM_CAVE), DigJob.get_mode_name(DigJob.Mode.LARGE_CAVE),
		DigJob.get_mode_size_text(DigJob.Mode.TUNNEL), DigJob.get_mode_size_text(DigJob.Mode.SMALL_CAVE),
		DigJob.get_mode_size_text(DigJob.Mode.MEDIUM_CAVE), DigJob.get_mode_size_text(DigJob.Mode.LARGE_CAVE)])

	var ot: Vector2i = DigJob.get_stamp_origin(Vector2i(25, 46), DigJob.Mode.TUNNEL)
	var oc: Vector2i = DigJob.get_stamp_origin(Vector2i(25, 46), DigJob.Mode.SMALL_CAVE)
	ok = ok and ot == Vector2i(24, 45)
	ok = ok and oc == Vector2i(23, 46)
	details.append("stamp_origin TUNNEL(25,46)=%s (ожидается 24,45); SMALL_CAVE(25,46)=%s (ожидается 23,46)" % [str(ot), str(oc)])

	# get_footprint_size — габарит штампа с оболочкой = шаг drag-штампов (P2-1):
	# TUNNEL — внутренность 3×3; пещеры — (w+2)×(h+2): 7×6, 9×8, 11×8.
	var fp_tunnel: Vector2i = DigJob.get_footprint_size(DigJob.Mode.TUNNEL)
	var fp_small: Vector2i = DigJob.get_footprint_size(DigJob.Mode.SMALL_CAVE)
	var fp_medium: Vector2i = DigJob.get_footprint_size(DigJob.Mode.MEDIUM_CAVE)
	var fp_large: Vector2i = DigJob.get_footprint_size(DigJob.Mode.LARGE_CAVE)
	ok = ok and fp_tunnel == Vector2i(3, 3)
	ok = ok and fp_small == Vector2i(7, 6)
	ok = ok and fp_medium == Vector2i(9, 8)
	ok = ok and fp_large == Vector2i(11, 8)
	details.append("footprint TUNNEL=%s SMALL=%s MEDIUM=%s LARGE=%s (шаг drag-штампов)" % [
		str(fp_tunnel), str(fp_small), str(fp_medium), str(fp_large)])

	if ok:
		_pass("Размеры кистей: W/H/D/rows/имя/размер-текста, get_stamp_origin, get_footprint_size (шаг drag)")
	else:
		_fail("Размеры кистей: get_mode_* / get_stamp_origin / get_footprint_size", ", ".join(details))

	# TUNNEL штамп: внутренность 3×3×2 = 18 клеток, z только 0..1, z=2 не тронется.
	if _tool != null and _adapter != null:
		var tunnel_cells: Array[Vector3i] = _tool.get_stamp_cells(Vector2i(25, 46), DigJob.Mode.TUNNEL)
		var z2: bool = false
		var all_z01: bool = true
		for c: Vector3i in tunnel_cells:
			if c.z == 2:
				z2 = true
			if c.z < 0 or c.z > 1:
				all_z01 = false
		var info: Dictionary = _job_system.analyze_stamp(Vector2i(25, 46), DigJob.Mode.TUNNEL)
		var c_tunnel: bool = tunnel_cells.size() == 18 and not z2 and all_z01
		var c_analyze: bool = info != null and bool(info.get("valid", false)) \
			and int(info.get("rows", -1)) == 2 and int(info.get("depth", -1)) == 2
		var c_job18: bool = c_analyze and info.get("job_cells", []).size() == 18
		var details2: String = "get_stamp_cells TUNNEL=%d клеток (ожидается 18), z=2=%s, все z в 0..1=%s; analyze_stamp valid=%s rows=%d job_cells=%d" % [
			tunnel_cells.size(), str(z2), str(all_z01),
			str(info != null and bool(info.get("valid", false))),
			int(info.get("rows", -1)) if info != null else -1,
			info.get("job_cells", []).size() if info != null else -1]
		if c_tunnel and c_analyze and c_job18:
			_pass("TUNNEL штамп: внутренность 3×3×2 = 18 клеток, z=0..1, z=2 не затрагивается, job_cells=18")
		else:
			_fail("TUNNEL штамп: 18 клеток / z=0..1 / analyze_stamp", details2)


# ------------------------------------------------------------------
# b. Повторный тоннель (already_dug) и остаток частично выкопанного
# ------------------------------------------------------------------

func _check_tunnel_repeat_and_remainder() -> void:
	if _job_system == null or _adapter == null:
		_fail("Повторный тоннель / остаток: все проверки", "узлы не получены")
		return

	# Якорь А: полностью выкопанный тоннель → повторный анализ → already_dug.
	var anchor_a: Vector2i = Vector2i(30, 46)
	var info_a: Dictionary = _job_system.analyze_stamp(anchor_a, DigJob.Mode.TUNNEL)
	var job_a: DigJob = _job_system.create_brush_job(anchor_a, DigJob.Mode.TUNNEL) \
		if bool(info_a.get("valid", false)) else null
	var cells_a: Array[Vector3i] = job_a.get_cells().duplicate() if job_a != null else []
	var c_a_job: bool = job_a != null and job_a.get_total_count() > 0
	for c: Vector3i in cells_a:
		_adapter.set_material(c, VOXEL_AIR)
		_job_system.clear_cell_hp(c)
	var graph_a: WalkabilityGraph = _job_system.get_walkability_graph()
	if graph_a != null and graph_a.is_built():
		graph_a.update_after_cells(cells_a)
	var info_a2: Dictionary = _job_system.analyze_stamp(anchor_a, DigJob.Mode.TUNNEL)
	var c_a_already_dug: bool = info_a2 != null and not bool(info_a2.get("valid", false)) \
		and String(info_a2.get("reason", "")) == "already_dug"
	print("INFO: якорь А (полностью выкопан): job=%s повтор already_dug=%s reason=%s" % [
		str(c_a_job), str(c_a_already_dug), String(info_a2.get("reason", "")) if info_a2 != null else "null"])
	if job_a != null and not job_a.is_finished():
		_job_system.cancel_job(job_a)

	# Якорь Б: частично выкопанный тоннель → штамп подхватит остаток (<18 клеток).
	var anchor_b: Vector2i = Vector2i(33, 46)
	var info_b: Dictionary = _job_system.analyze_stamp(anchor_b, DigJob.Mode.TUNNEL)
	var job_b: DigJob = _job_system.create_brush_job(anchor_b, DigJob.Mode.TUNNEL) \
		if bool(info_b.get("valid", false)) else null
	var cells_b: Array[Vector3i] = job_b.get_cells().duplicate() if job_b != null else []
	var c_b_job: bool = job_b != null and job_b.get_total_count() > 0
	if job_b != null and not job_b.is_finished():
		_job_system.cancel_job(job_b)
	var half: int = cells_b.size() / 2
	for i in range(half):
		_adapter.set_material(cells_b[i], VOXEL_AIR)
		_job_system.clear_cell_hp(cells_b[i])
	var graph_b: WalkabilityGraph = _job_system.get_walkability_graph()
	if graph_b != null and graph_b.is_built():
		graph_b.update_after_cells(cells_b.slice(0, half))
	var info_b2: Dictionary = _job_system.analyze_stamp(anchor_b, DigJob.Mode.TUNNEL)
	var remainder_job: DigJob = _job_system.create_brush_job(anchor_b, DigJob.Mode.TUNNEL)
	var c_b_rem: bool = false
	if job_b != null:
		c_b_rem = remainder_job != null and remainder_job.get_total_count() > 0 \
			and remainder_job.get_total_count() < job_b.get_total_count()
	print("INFO: якорь Б (частично выкопан): job=%s остаток=%s клеток=%d (было %d)" % [
		str(c_b_job), str(remainder_job != null),
		remainder_job.get_total_count() if remainder_job != null else -1,
		job_b.get_total_count() if job_b != null else -1])

	# Восстановим ВСЕ клетки в камень (чистый мир для следующих тестов).
	_restore_cells(cells_a, VOXEL_STONE)
	_restore_cells(cells_b, VOXEL_STONE)
	for j: DigJob in [remainder_job]:
		if j != null and not j.is_finished():
			_job_system.cancel_job(j)

	var ok: bool = c_a_job and c_a_already_dug and c_b_job and c_b_rem
	var details: String = "полностью_выкопан_job=%s уже_выкопан_already_dug=%s частично_job=%s остаток_меньше=%s" % [
		str(c_a_job), str(c_a_already_dug), str(c_b_job), str(c_b_rem)]
	if ok:
		_pass("Тоннель: первый штамп создаёт задание; полностью выкопанный → already_dug; частично выкопанный → остаток (<18 клеток)")
	else:
		_fail("Тоннель: повторный штамп и остаток", details)


# ------------------------------------------------------------------
# c. Пещеры: оболочка, основание, проёмы, no_opening (18,63)
# ------------------------------------------------------------------

func _check_cave_shell_base_openings() -> void:
	if _job_system == null or _tool == null or _adapter == null:
		_fail("Пещеры: все проверки", "узлы не получены")
		return

	# Якорь (25,63) — над стартовой пещерой, задевает CAVE_3 → боковой проём (валидная пещера).
	var anchor_open: Vector2i = Vector2i(25, 63)
	var info_open: Dictionary = _job_system.analyze_stamp(anchor_open, DigJob.Mode.MEDIUM_CAVE)
	var c_open_valid: bool = info_open != null and bool(info_open.get("valid", false)) \
		and String(info_open.get("reason", "")) == ""
	var openings: Array[Vector3i] = info_open.get("opening_cells", []) if info_open != null else []
	var c_open_has_openings: bool = openings.size() >= 1
	var write_shell: Array[Vector3i] = info_open.get("write_shell_cells", []) if info_open != null else []
	var base_cells: Array[Vector3i] = info_open.get("base_cells", []) if info_open != null else []
	# Основание (y == y_min-1) не входит в проёмы.
	var base_set: Dictionary = {}
	for c: Vector3i in base_cells:
		base_set[c] = true
	var base_is_opening: bool = false
	for c: Vector3i in openings:
		if base_set.has(c):
			base_is_opening = true
	var c_base_not_opening: bool = not base_is_opening
	var shell_set: Dictionary = {}
	for c: Vector3i in (info_open.get("shell_cells", []) if info_open != null else []):
		shell_set[c] = true
	var c_write_shell_ok: bool = true
	for c: Vector3i in write_shell:
		if not shell_set.has(c):
			c_write_shell_ok = false

	var details_open: String = "MEDIUM_CAVE(25,63) valid=%s reason=%s проёмы=%d основание_в_проёмах=%s write_shell_ok=%s job_cells=%d" % [
		str(c_open_valid), String(info_open.get("reason", "")) if info_open != null else "null",
		openings.size(), str(base_is_opening), str(c_write_shell_ok),
		info_open.get("job_cells", []).size() if info_open != null else -1]
	print("INFO: " + details_open)

	# Поставим валидную пещеру: оболочка (write_shell) → INDESTRUCTIBLE, проёмы → AIR.
	var job_cave: DigJob = _job_system.create_brush_job(anchor_open, DigJob.Mode.MEDIUM_CAVE) if c_open_valid else null
	_await_frames(5)
	var c_job_cave: bool = job_cave != null
	var c_shell_ind: bool = true
	for c: Vector3i in write_shell:
		if _adapter.get_material(c) != VOXEL_INDESTRUCTIBLE:
			c_shell_ind = false
	var c_opening_air: bool = true
	for c: Vector3i in openings:
		if _adapter.get_material(c) != VOXEL_AIR:
			c_opening_air = false
	var c_base_ind: bool = true
	for c: Vector3i in base_cells:
		if _adapter.get_material(c) != VOXEL_INDESTRUCTIBLE:
			c_base_ind = false
	var c_job_params: bool = job_cave != null and job_cave.mode == DigJob.Mode.MEDIUM_CAVE \
		and job_cave.height_cells == 6 and job_cave.depth == 3
	var job_cells_set: Dictionary = {}
	for c: Vector3i in (job_cave.get_cells() if job_cave != null else []):
		job_cells_set[c] = true
	var c_shell_not_in_job: bool = true
	for c: Vector3i in write_shell:
		if job_cells_set.has(c):
			c_shell_not_in_job = false
	var details_cave: String = "пещеру_поставили=%s write_shell_INDESTRUCTIBLE=%s проёмы_AIR=%s основание_INDESTRUCTIBLE=%s job(mode=%s h=%d depth=%d) оболочка_не_в_задании=%s" % [
		str(c_job_cave), str(c_shell_ind), str(c_opening_air), str(c_base_ind),
		str(job_cave.mode) if job_cave != null else -1, job_cave.height_cells if job_cave != null else -1,
		job_cave.depth if job_cave != null else -1, str(c_shell_not_in_job)]
	print("INFO: " + details_cave)

	# Отменим пещеру и восстановим мир.
	if job_cave != null and not job_cave.is_finished():
		_job_system.cancel_job(job_cave)
	var restore_cells: Array[Vector3i] = write_shell.duplicate()
	restore_cells.append_array(openings)
	for c: Vector3i in write_shell:
		_adapter.set_material(c, VOXEL_DENSE)
	for c: Vector3i in openings:
		_adapter.set_material(c, VOXEL_STONE)
	var graph_restore: WalkabilityGraph = _job_system.get_walkability_graph()
	if graph_restore != null and graph_restore.is_built():
		graph_restore.update_after_cells(restore_cells)
	_await_frames(3)

	var ok: bool = c_open_valid and c_open_has_openings and c_base_not_opening and c_write_shell_ok \
		and c_job_cave and c_shell_ind and c_opening_air and c_base_ind and c_job_params and c_shell_not_in_job
	if ok:
		_pass("Пещера (25,63): валидна, боковой проём, оболочка+основание→INDESTRUCTIBLE, проёмы→AIR, задание на внутренность (h=6, depth=3), оболочка не в задании")
	else:
		_fail("Пещера: оболочка/основание/проёмы/задание", details_cave + " | " + details_open)


func _check_no_opening_cave_18_63() -> void:
	if _job_system == null or _tool == null or _adapter == null:
		_fail("no_opening (18,63): все проверки", "узлы не получены")
		return

	var anchor: Vector2i = Vector2i(18, 63)
	var info_before: Dictionary = _job_system.analyze_stamp(anchor, DigJob.Mode.MEDIUM_CAVE)
	var cells_before: Array[Vector3i] = info_before.get("cells", []) if info_before != null else []
	var footprint: Dictionary = {}
	for c: Vector3i in cells_before:
		footprint[c] = _adapter.get_material(c)

	var info: Dictionary = _job_system.analyze_stamp(anchor, DigJob.Mode.MEDIUM_CAVE)
	var c_no_opening: bool = info != null and not bool(info.get("valid", false)) \
		and String(info.get("reason", "")) == "no_opening"
	var c_no_job_cells: bool = info != null and info.get("job_cells", []).size() == 0
	var job: DigJob = _job_system.create_brush_job(anchor, DigJob.Mode.MEDIUM_CAVE)
	var c_job_null: bool = job == null
	var world_unchanged: bool = true
	for c: Vector3i in cells_before:
		if _adapter.get_material(c) != footprint.get(c, -2):
			world_unchanged = false
			break
	var details: String = "MEDIUM_CAVE(18,63) valid=%s reason=%s job_cells=%d brush_job=null=%s мир_не_изменён=%s" % [
		str(info != null and bool(info.get("valid", false))), String(info.get("reason", "")) if info != null else "null",
		info.get("job_cells", []).size() if info != null else -1, str(c_job_null), str(world_unchanged)]
	print("INFO: " + details)
	var ok: bool = c_no_opening and c_no_job_cells and c_job_null and world_unchanged
	if ok:
		_pass("Пещера без проёма (18,63): no_opening, мир не изменён, штамп не поставлен")
	else:
		_fail("Пещера без проёма (18,63)", details)


# ------------------------------------------------------------------
# d. Цветовая классификация + узлы превью
# ------------------------------------------------------------------

func _check_classification_colors() -> void:
	if _tool == null or _job_system == null or _adapter == null:
		_fail("Классификация цветов: все проверки", "узлы не получены")
		return

	# Тоннель на чистом камне (25,46): копаемые ячейки → зелёный/жёлтый, AIR — без цвета.
	var info: Dictionary = _tool.classify_cells(Vector2i(25, 46), DigJob.Mode.TUNNEL)
	var states: Dictionary = info.get("states", {}) if info != null else {}
	var colors: Dictionary = info.get("colors", {}) if info != null else {}
	var counts: Dictionary = info.get("counts", {}) if info != null else {}
	var accessible: int = int(counts.get("accessible", -1))
	var inaccessible: int = int(counts.get("inaccessible", -1))
	var forbidden: int = int(counts.get("forbidden", -1))
	var air_count: int = int(counts.get("air", -1))
	var cells: Array[Vector3i] = info.get("cells", []) if info != null else []
	var total: int = cells.size()
	var color_ok: bool = true
	for c: Vector3i in cells:
		var st: int = int(states.get(c, -1))
		var has_color: bool = colors.has(c)
		match st:
			DigZoneTool.CellState.ACCESSIBLE:
				if not has_color or colors[c] != DigZoneTool.COLOR_ACCESSIBLE:
					color_ok = false
			DigZoneTool.CellState.INACCESSIBLE:
				if not has_color or colors[c] != DigZoneTool.COLOR_INACCESSIBLE:
					color_ok = false
			DigZoneTool.CellState.FORBIDDEN:
				if not has_color or colors[c] != DigZoneTool.COLOR_FORBIDDEN:
					color_ok = false
			DigZoneTool.CellState.AIR:
				if has_color:
					color_ok = false
	var c_tunnel: bool = info != null and bool(info.get("valid", false)) \
		and accessible + inaccessible + forbidden + air_count == total and color_ok
	var details_tunnel: String = "Тоннель(25,46) valid=%s total=%d counts: accessible=%d inaccessible=%d forbidden=%d air=%d цвет_соответствует=%s" % [
		str(info != null and bool(info.get("valid", false))), total, accessible, inaccessible, forbidden, air_count, str(color_ok)]
	print("INFO: " + details_tunnel)

	# Рамка (0,0) — INDESTRUCTIBLE → все запрещено/красное.
	var forb_info: Dictionary = _tool.classify_cells(Vector2i(0, 0), DigJob.Mode.TUNNEL)
	var f_counts: Dictionary = forb_info.get("counts", {}) if forb_info != null else {}
	var c_forbidden: bool = forb_info != null and not bool(forb_info.get("valid", false)) \
		and int(f_counts.get("forbidden", -1)) >= 1

	# Узлы превью присутствуют в DigZoneTool.
	var preview: MeshInstance3D = _tool.get_preview() if _tool != null else null
	var grid: MeshInstance3D = _tool.get_preview_grid_node() if _tool != null else null
	var cells_node: MeshInstance3D = _tool.get_preview_cells_node() if _tool != null else null
	var c_preview_nodes: bool = preview != null and grid != null and cells_node != null \
		and preview.name == "ZonePreview" and grid.name == "ZonePreviewGrid" and cells_node.name == "ZonePreviewCells"

	var ok: bool = c_tunnel and c_forbidden and c_preview_nodes
	var details: String = details_tunnel + "; рамка_forbidden=%s превью-узлы ZonePreview/Grid/Cells=%s" % [
		str(c_forbidden), str(c_preview_nodes)]
	if ok:
		_pass("Классификация: доступные→зелёный/недоступные→жёлтый/запрет→красный, AIR без цвета, узлы превью присутствуют")
	else:
		_fail("Классификация цветов и узлы превью", details)


# ------------------------------------------------------------------
# e. Сценарий: тоннель → пещера → гномы копают → DONE, оболочка цела
# ------------------------------------------------------------------

func _check_scenario_tunnel_cave_dwarves() -> void:
	if _job_system == null or _tool == null or _adapter == null:
		_fail("Сценарий копания: все проверки", "узлы не получены")
		return

	var dwarf0: WorldDwarf = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	var dwarf1: WorldDwarf = _world.get_node_or_null("WorldDwarf1") as WorldDwarf
	if dwarf0 != null:
		dwarf0.tool_power = 100.0
		dwarf0.hit_interval = 0.05
	if dwarf1 != null:
		dwarf1.tool_power = 100.0
		dwarf1.hit_interval = 0.05

	# Тоннель под стартовой пещерой (камень под воздухом y=48), достижимый гномами.
	var tun_anchor: Vector2i = Vector2i(25, 46)
	var tun_info: Dictionary = _job_system.analyze_stamp(tun_anchor, DigJob.Mode.TUNNEL)
	var tun_job: DigJob = _job_system.create_brush_job(tun_anchor, DigJob.Mode.TUNNEL) \
		if bool(tun_info.get("valid", false)) else null
	var c_tun: bool = tun_job != null
	print("INFO: сценарий тоннель на (%d,%d): valid=%s job=%s клеток=%d" % [
		tun_anchor.x, tun_anchor.y, str(tun_info != null and bool(tun_info.get("valid", false))),
		str(tun_job != null), tun_job.get_total_count() if tun_job != null else -1])

	# Ждём, пока гномы завершат тоннель (все внутренние клетки → AIR), лимит кадров.
	var max_frames: int = 3600
	var frame: int = 0
	var tun_done: bool = false
	while frame < max_frames:
		await process_frame
		frame += 1
		if tun_job != null and not tun_done and tun_job.get_state() == DigJob.State.DONE:
			tun_done = true

	# Рядом пещера (SMALL_CAVE на (30,47) — примыкает к стартовой пещере, есть проёмы,
	# не перекрывает тоннель, внутренность копается гномами).
	var cave_anchor: Vector2i = Vector2i(30, 47)
	var cave_info: Dictionary = _job_system.analyze_stamp(cave_anchor, DigJob.Mode.SMALL_CAVE)
	var cave_job: DigJob = _job_system.create_brush_job(cave_anchor, DigJob.Mode.SMALL_CAVE) \
		if bool(cave_info.get("valid", false)) else null
	var c_cave_valid: bool = cave_info != null and bool(cave_info.get("valid", false))
	var c_cave_job: bool = cave_job != null
	print("INFO: сценарий пещера на (%d,%d): valid=%s job=%s клеток=%d" % [
		cave_anchor.x, cave_anchor.y, str(c_cave_valid), str(cave_job != null),
		cave_job.get_total_count() if cave_job != null else -1])

	# Продолжим симуляцию, пока пещера копается (внутренние клетки → AIR).
	var cave_done: bool = cave_job != null and cave_job.get_state() == DigJob.State.DONE
	while frame < max_frames and not cave_done and cave_job != null:
		await process_frame
		frame += 1
		cave_done = cave_job.get_state() == DigJob.State.DONE

	# Внутренность тоннеля — все AIR (копаемое достигнуто и destroyed).
	var tun_internal_air: bool = true
	if tun_job != null:
		for c: Vector3i in tun_job.get_cells():
			if _adapter.get_material(c) != VOXEL_AIR:
				tun_internal_air = false
				break
	# Оболочка пещеры (write_shell из cave_info) осталась INDESTRUCTIBLE.
	var c_shell_intact: bool = true
	if cave_info != null:
		var write_shell: Array[Vector3i] = cave_info.get("write_shell_cells", [])
		for c: Vector3i in write_shell:
			if _adapter.get_material(c) != VOXEL_INDESTRUCTIBLE:
				c_shell_intact = false
	# Задания не висят в SUSPENDED/BLOCKED (гномы не застряли).
	var st_tun_final: int = int(tun_job.get_state()) if tun_job != null else -1
	var st_cave_final: int = int(cave_job.get_state()) if cave_job != null else -1
	var c_no_suspended: bool = st_tun_final != int(DigJob.State.SUSPENDED) \
		and st_cave_final != int(DigJob.State.SUSPENDED)
	var c_no_blocked: bool = st_tun_final != int(DigJob.State.BLOCKED) \
		and st_cave_final != int(DigJob.State.BLOCKED)

	# Наведём порядок.
	for j: DigJob in [tun_job, cave_job]:
		if j != null and not j.is_finished():
			_job_system.cancel_job(j)

	var details_scenario: String = "кадры=%d тоннель DONE=%s (состояние=%d) тоннель_внутренность_AIR=%s пещера DONE=%s (состояние=%d) оболочка_цела=%s без_SUSPENDED=%s без_BLOCKED=%s" % [
		frame, str(tun_done), st_tun_final, str(tun_internal_air),
		str(cave_done), st_cave_final, str(c_shell_intact), str(c_no_suspended), str(c_no_blocked)]
	print("INFO: " + details_scenario)
	var ok_scenario: bool = c_tun and c_cave_valid and c_cave_job and tun_done and tun_internal_air \
		and c_shell_intact and c_no_suspended and c_no_blocked
	if ok_scenario:
		_pass("Сценарий: тоннель+пещера, гномы копают с ускорением → тоннель DONE, внутренность AIR, оболочка INDESTRUCTIBLE цела, нет SUSPENDED/BLOCKED")
	else:
		_fail("Сценарий: тоннель → пещера → копание гномами → DONE", details_scenario)


# ------------------------------------------------------------------
# Завершение
# ------------------------------------------------------------------

func _run() -> void:
	await _setup()
	if _world == null:
		quit(1)
		return
	await _check_brush_dimensions()
	await _check_tunnel_repeat_and_remainder()
	await _check_cave_shell_base_openings()
	await _check_no_opening_cave_18_63()
	await _check_classification_colors()
	await _check_scenario_tunnel_cave_dwarves()

	print("")
	print("TOTAL: %d checks, %d failed" % [checks_total, checks_failed])
	quit(1 if checks_failed > 0 else 0)
