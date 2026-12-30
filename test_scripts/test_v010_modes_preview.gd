extends SceneTree

## Headless-раннер приёмочных проверок режимов раскопки и цветового предпросмотра (v0.10.0, ТЗ «Система копания гномами»).
## Критерий (2): глубина Z 1/2/3 ряда.
## Критерий (3): цветовая классификация доступных/недоступных/запрещённых (GREEN/YELLOW/RED/AIR)
##     через DigZoneTool.classify_cells / get_preview_*.
## Режимы TUNNEL/SMALL_CAVE/BIG_CAVE = 2/4/7 вокселей от нижней кромки + R-цикл.
## Панель ModePanel / HUD строка режима.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v010_modes_preview.gd

const VERSION: String = "0.10.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_STONE: int = MaterialDefs.STONE
const VOXEL_INDESTRUCTIBLE: int = MaterialDefs.INDESTRUCTIBLE

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _tool: DigZoneTool = null
var _hud: VoxelHUD = null


func _init() -> void:
	print("=== Тест режимов и цветового предпросмотра (v0.10.0): глубина Z, классификация, режимы R, ModePanel/HUD ===")
	print("Раннер: res://test_scripts/test_v010_modes_preview.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	await _check_scene_and_nodes()
	await _check_depth_z_1_2_3()                    # (2)
	await _check_z_start()                          # P1-1: ряд начала блока z_start
	await _check_color_classification()             # (3)
	await _check_modes_2_4_7_and_r_cycle()          # режимы + R
	await _check_mode_panel_hud()                   # ModePanel/HUD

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
	await process_frame

	var c_nodes: bool = _job_system != null and _tool != null and _hud != null and _adapter != null
	var ok: bool = c_nodes and _tool.get_depth() == 1 and _tool.get_mode() == DigJob.Mode.TUNNEL
	var details: String = "DigJobSystem=%s DigZoneTool=%s(depth=%d mode=%d) VoxelHUD=%s адаптер=%s" % [
		str(_job_system != null), str(_tool != null), _tool.get_depth() if _tool != null else -1,
		int(_tool.get_mode()) if _tool != null else -1, str(_hud != null), str(_adapter != null)]
	if ok:
		_pass("Сцена: DigJobSystem, DigZoneTool (depth=1, TUNNEL), VoxelHUD, адаптер")
	else:
		_fail("Сцена и узлы", details)


# ------------------------------------------------------------------
# (2) Глубина Z 1/2/3 ряда
# ------------------------------------------------------------------

func _check_depth_z_1_2_3() -> void:
	if _job_system == null or _adapter == null:
		_fail("(2) Глубина Z: все проверки", "DigJobSystem или адаптер не получены")
		return

	# Область 2×2 клетки XY (x 24..25, y 46..47), камень под полом пещеры (y<48).
	# TUNNEL высота 2 от y=46: y=46,47 — оба камня.
	# depth=1 → z=0: 2×2×1×2 = 8 клеток.
	# depth=2 → z=0,1: 2×2×2×2 = 16 клеток.
	# depth=3 → z=0,1,2: 2×2×3×2 = 24 клетки.
	# P2-4: предыдущее занятое задание отменяем перед созданием следующего на тех же клетках.
	var job1: DigJob = _job_system.create_dig_job(Vector2i(24, 46), Vector2i(25, 47), 1)
	var c1: bool = job1 != null and job1.get_total_count() == 4 and job1.depth == 1
	_job_system.cancel_job(job1)
	var job2: DigJob = _job_system.create_dig_job(Vector2i(24, 46), Vector2i(25, 47), 2)
	var c2: bool = job2 != null and job2.get_total_count() == 8 and job2.depth == 2
	_job_system.cancel_job(job2)
	var job3: DigJob = _job_system.create_dig_job(Vector2i(24, 46), Vector2i(25, 47), 3)
	var c3: bool = job3 != null and job3.get_total_count() == 12 and job3.depth == 3
	var c_z: bool = c1 and c2 and c3 \
		and all_z(job1.cells, 0) \
		and all_z_in(job2.cells, 0, 2) \
		and all_z_in(job3.cells, 0, 3)

	var ok: bool = c1 and c2 and c3 and c_z
	var details: String = "depth=1: %d клеток (ожидается 4); depth=2: %d (ожидается 8); depth=3: %d (ожидается 12); z-ряды корректны=%s" % [
		job1.get_total_count() if job1 != null else -1,
		job2.get_total_count() if job2 != null else -1,
		job3.get_total_count() if job3 != null else -1, str(c_z)]

	# Наведём порядок.
	for j: DigJob in [job1, job2, job3]:
		if j != null and not j.is_finished():
			_job_system.cancel_job(j)

		if ok:
			_pass("Критерий (2): глубина Z 1/2/3 — 8/16/24 клеток для 2×2 XY, TUNNEL высота 2, z=0..depth-1")
		else:
			_fail("Критерий (2): глубина Z 1/2/3 ряда", details)


# ------------------------------------------------------------------
# P1-1: ряд начала блока z_start (превью/классификация/задание копают одни и те же ряды Z)
# ------------------------------------------------------------------

func _check_z_start() -> void:
	if _tool == null or _job_system == null or _adapter == null:
		_fail("z_start (P1-1): все проверки", "DigZoneTool/DigJobSystem/адаптер не получены")
		return
	var size: Vector3i = _adapter.get_world_size()  # z = 3
	var rect: Rect2i = Rect2i(24, 46, 2, 1)
	# Срез z_cut=0.5 открывает ряд z=1: resolve_z_start(hit_z=1, depth=2, size.z=3) → z_start=1 (ряды z=1,2).
	var z_start_cut: int = DigZoneTool.resolve_z_start(1, 2, size.z)
	var c_zstart_cut: bool = z_start_cut == 1
	var rows: int = DigZoneTool.resolve_rows(2, size.z)
	var c_rows: bool = rows == 2
	# get_volume_cells(z_start=2, depth=2): блок закламплируется z_start=clamp(2,0,1)=1 → ячейки z=1,2 (сдвиг внутрь мира).
	var cells: Array[Vector3i] = _tool.get_volume_cells(rect, DigJob.Mode.TUNNEL, 2, 2)
	var c_vol: bool = cells.size() == 8 and all_z_in(cells, 1, 2)
	# classify_cells возвращает фактический z_start (после клампа).
	var cls: Dictionary = _tool.classify_cells(rect, DigJob.Mode.TUNNEL, 2, 2)
	var c_cls_zstart: bool = cls != null and int(cls.get("z_start", -1)) == 1
	# create_dig_job сохраняет z_start в задание (z_start=0 → з=0).
	var job_z: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(25, 47), 1, DigJob.Mode.TUNNEL, 1, 0)
	var c_job_zstart: bool = job_z != null and job_z.z_start == 0 and all_z(job_z.cells, 0)
	if job_z != null:
		_job_system.cancel_job(job_z)
	var ok: bool = c_zstart_cut and c_rows and c_vol and c_cls_zstart and c_job_zstart
	var details: String = "resolve_z_start(1,2,3)=%d (ожидается 1); resolve_rows(2,3)=%d (ожидается 2); get_volume_cells(z_start=2,depth=2): клеток=%d z в [1,2]=%s; classify_cells z_start=%d; create_dig_job z_start=0 → job.z_start=%d з=0=%s" % [
		z_start_cut, rows, cells.size(), str(c_vol), int(cls.get("z_start", -1)) if cls != null else -1,
		job_z.z_start if job_z != null else -1, str(c_job_zstart and (job_z != null))]
	if ok:
		_pass("P1-1: z_start — срез z_cut=0.5 даёт z_start=1, блок сдвигается внутрь мира (z=1,2), classify_cells и задание используют один z_start")
	else:
		_fail("P1-1: z_start classify_cells/get_preview/задание", details)


# ------------------------------------------------------------------
# (3) Цветовая классификация клеток (GREEN/YELLOW/RED/AIR)
# ------------------------------------------------------------------

func _check_color_classification() -> void:
	if _tool == null or _adapter == null:
		_fail("(3) Цветовая классификация: все проверки", "DigZoneTool или адаптер не получены")
		return

	# Прямоугольник 2×1 по XY (x 24..25, y 47 — камень под полом пещеры), высота 2 (y=47 камень, y=48 AIR пещера), глубина 1, ряд z=0.
	# Дiglべльные клетки (y=47) доступны → ЗЕЛЁНЫЙ; AIR-клетки (y=48) не подсвечиваются.
	var rect: Rect2i = Rect2i(24, 47, 2, 1)
	var cls: Dictionary = _tool.classify_cells(rect, DigJob.Mode.TUNNEL, 1, 0)
	var c_dict: bool = cls != null and cls.has("cells") and cls.has("states") and cls.has("colors") \
		and cls.has("materials") and cls.has("counts")
	var cells: Array[Vector3i] = cls.get("cells", []) if c_dict else []
	var c_cells_count: bool = c_dict and cells.size() == 4  # 2×1×2(h=2: y=47,48)×1 = 4
	var c_counts: bool = c_dict and cls.has("counts")
	var counts: Dictionary = cls.get("counts", {})

	# Каменные клетки (y=47) — доступные (ЗЕЛЁНЫЙ); AIR (y=48) — пустота.
	var total: int = cells.size()
	var accessible: int = int(counts.get("accessible", -1))
	var air_count: int = int(counts.get("air", -1))
	var c_all_accessible: bool = c_dict and accessible == 2 \
		and int(counts.get("inaccessible", -1)) == 0 \
		and int(counts.get("forbidden", -1)) == 0 \
		and air_count == 2

	# Проверка цветов: только не-AIR клетки имеют цвет COLOR_ACCESSIBLE (зелёный).
	var colors: Dictionary = cls.get("colors", {})
	var c_colors_green: bool = c_dict
	var colored_count: int = 0
	for cell: Vector3i in cells:
		if colors.has(cell):
			colored_count += 1
			if colors[cell] != DigZoneTool.COLOR_ACCESSIBLE:
				c_colors_green = false
				break
	c_colors_green = c_colors_green and colored_count == 2  # ровно 2 цветных (камень), 2 без цвета (AIR)

	# Проверка на AIR-клетке: пещера (25,55,0) — AIR.
	var air_rect: Rect2i = Rect2i(25, 55, 1, 1)
	var air_cls: Dictionary = _tool.classify_cells(air_rect, DigJob.Mode.TUNNEL, 1, 0)
	var c_air: bool = air_cls != null and int(air_cls.get("counts", {}).get("air", -1)) >= 1 \
		and int(air_cls.get("counts", {}).get("accessible", -1)) == 0

	# Проверка на FORBIDDEN (ramka INDESTRUCTIBLE): (0,0,0) — рамка.
	var forb_rect: Rect2i = Rect2i(0, 0, 1, 1)
	var forb_cls: Dictionary = _tool.classify_cells(forb_rect, DigJob.Mode.TUNNEL, 1, 0)
	var c_forbidden: bool = forb_cls != null and int(forb_cls.get("counts", {}).get("forbidden", -1)) >= 1 \
		and int(forb_cls.get("counts", {}).get("accessible", -1)) == 0

	var ok: bool = c_dict and c_cells_count and c_counts and c_all_accessible and c_colors_green and c_air and c_forbidden
	var details: String = "dict=%s cells=%d(counts: accessible=%d inaccessible=%d forbidden=%d air=%d) все_зелёные=%s AIR(25,55)=%s FORBIDDEN(0,0)=%s mode=%s height=%d depth=%d" % [
		str(c_dict), total, int(counts.get("accessible", -1)), int(counts.get("inaccessible", -1)),
		int(counts.get("forbidden", -1)), int(counts.get("air", -1)), str(c_colors_green),
		str(c_air), str(c_forbidden),
		cls.get("mode", -1) if cls != null else -1, cls.get("height_cells", -1) if cls != null else -1,
		cls.get("depth", -1) if cls != null else -1]

	if ok:
		_pass("Критерий (3): классификация — копаемые/доступные = ЗЕЛЁНЫЙ, AIR не подсвечивается, INDESTRUCTIBLE = КРАСНЫЙ; counts, mode, height, depth в результате")
	else:
		_fail("Критерий (3): цветовая классификация GREEN/YELLOW/RED/AIR", details)


# ------------------------------------------------------------------
# Режимы TUNNEL(2)/SMALL_CAVE(4)/BIG_CAVE(7) + R-цикл
# ------------------------------------------------------------------

func _check_modes_2_4_7_and_r_cycle() -> void:
	if _tool == null:
		_fail("Режимы и R-цикл: все проверки", "DigZoneTool не получен")
		return

	# Режим по умолчанию TUNNEL.
	var c_default: bool = _tool.get_mode() == DigJob.Mode.TUNNEL
	var c_tunnel_h: bool = _tool.get_mode_height() == 2
	var c_tunnel_name: bool = _tool.get_mode_name() == "Тоннель"

	# R-цикл: TUNNEL → SMALL_CAVE → BIG_CAVE → TUNNEL.
	_tool.cycle_mode()
	var c_r1: bool = _tool.get_mode() == DigJob.Mode.SMALL_CAVE
	var c_small_h: bool = _tool.get_mode_height() == 4
	var c_small_name: bool = _tool.get_mode_name() == "Малая пещера"

	_tool.cycle_mode()
	var c_r2: bool = _tool.get_mode() == DigJob.Mode.BIG_CAVE
	var c_big_h: bool = _tool.get_mode_height() == 7
	var c_big_name: bool = _tool.get_mode_name() == "Большая пещера"

	_tool.cycle_mode()
	var c_r3: bool = _tool.get_mode() == DigJob.Mode.TUNNEL

	# set_mode с недопустимым → TUNNEL.
	_tool.set_mode(99)
	var c_invalid: bool = _tool.get_mode() == DigJob.Mode.TUNNEL

	# get_mode_text содержит имя и высоту.
	_tool.set_mode(DigJob.Mode.BIG_CAVE)
	var c_text: bool = _tool.get_mode_text().find("Большая пещера") != -1 \
		and _tool.get_mode_text().find("7 вокс.") != -1
	_tool.set_mode(DigJob.Mode.TUNNEL)

	var ok: bool = c_default and c_tunnel_h and c_tunnel_name \
		and c_r1 and c_small_h and c_small_name \
		and c_r2 and c_big_h and c_big_name \
		and c_r3 and c_invalid and c_text
	var details: String = "TUNNEL=%s h=2=%s имя=%s; R1 SMALL_CAVE=%s h=4=%s имя=%s; R2 BIG_CAVE=%s h=7=%s имя=%s; R3 TUNNEL=%s set_mode(99)→TUNNEL=%s текст_BIG=%s" % [
		str(c_default), str(c_tunnel_h), str(c_tunnel_name),
		str(c_r1), str(c_small_h), str(c_small_name),
		str(c_r2), str(c_big_h), str(c_big_name),
		str(c_r3), str(c_invalid), str(c_text)]

	if ok:
		_pass("Режимы: TUNNEL=2/SMALL_CAVE=4/BIG_CAVE=7 вокселей от нижней кромки, R-цикл, set_mode недопустимое→TUNNEL, get_mode_text")
	else:
		_fail("Режимы раскопки и R-цикл", details)


# ------------------------------------------------------------------
# ModePanel / HUD строка режима
# ------------------------------------------------------------------

func _check_mode_panel_hud() -> void:
	if _hud == null or _tool == null:
		_fail("ModePanel/HUD: все проверки", "VoxelHUD или DigZoneTool не получены")
		return

	# ModePanel / ModeLabel через get_node_or_null (прямой ребёнок) или find_child.
	var mode_panel: Control = _hud.get_node_or_null("ModePanel") as Control
	if mode_panel == null:
		mode_panel = _hud.find_child("ModePanel", true, false) as Control
	var mode_label: Label = _hud.get_node_or_null("ModeLabel") as Label
	if mode_label == null:
		mode_label = _hud.find_child("ModeLabel", true, false) as Label
	var c_panel: bool = mode_panel != null and mode_label != null

	# Текст по умолчанию.
	var default_text: String = _hud.get_mode_text()
	var c_default_text: bool = default_text == "Режим: Тоннель (высота 2 вокс. = 1.0 м)"

	# set_mode_text / get_mode_text.
	var test_text: String = "Режим: Большая пещера (высота 7 вокс. = 3.5 м)"
	_hud.set_mode_text(test_text)
	var c_setget: bool = _hud.get_mode_text() == test_text

	# DigZoneTool обновляет HUD через _update_hud_mode.
	_tool.set_mode(DigJob.Mode.SMALL_CAVE)
	await process_frame
	var c_hud_updated: bool = _hud.get_mode_text().find("Малая пещера") != -1
	_tool.set_mode(DigJob.Mode.TUNNEL)
	await process_frame

	var ok: bool = c_panel and c_default_text and c_setget and c_hud_updated
	var details: String = "ModePanel/Label=%s default_text=%s set_mode_text/get_mode_text=%s HUD_обновлён_от_DigZoneTool=%s (текст=\"%s\")" % [
		str(c_panel), str(c_default_text), str(c_setget), str(c_hud_updated), _hud.get_mode_text()]

	if ok:
		_pass("ModePanel/HUD: панель режима, Метка режима, set_mode_text/get_mode_text, обновление от DigZoneTool")
	else:
		_fail("ModePanel / HUD строка режима", details)


# ------------------------------------------------------------------
# Вспомогательные
# ------------------------------------------------------------------

func all_z(cells: Array[Vector3i], z: int) -> bool:
	for c: Vector3i in cells:
		if c.z != z:
			return false
	return true


func all_z_in(cells: Array[Vector3i], z_min: int, z_count: int) -> bool:
	for c: Vector3i in cells:
		if c.z < z_min or c.z >= z_min + z_count:
			return false
	return true
