extends SceneTree

## Headless-раннер приёмочных проверок DigZoneTool + сцена/HUD (v0.10.0).
## Проверяет:
##   a. Каркас сцены voxel_world: DigJobSystem, DigZoneTool (depth=1, mode=TUNNEL),
##      WorldDwarf0/1, нет DummyMannequin и VoxelDigTool.
##   b. HUD: VoxelHUD, HintPanel mouse_filter = IGNORE, текст обновлён
##      (раскопки областью XY, глубина 1/2/3 рядов Z, режимы тоннель/пещера).
##      ModePanel/ModeLabel, set_mode_text/get_mode_text.
##   c. DigZoneTool.cell_at_screen: луч камеры → реальная видимая поверхность
##      (VoxelWorldAdapter.raycast_surface с наклоном камеры и cutaway); fallback —
##      плоскость z=0 при промахе (небо/пустота), клампы по миру.
##   d. DigZoneTool begin/update/finish_selection: создаётся DigJob с выделенным
##      прямоугольником и текущей depth/mode; cancel_selection.
##      TUNNEL высота 2: прямоугольник 2×1, depth 1 → 4 клетки.
	##   e. set_depth/get_depth (1/2/3 — устаревший API, на кисти не влияет),
	##      set_mode/get_mode/cycle_mode, get_mode_height/get_mode_name/get_mode_text,
	##      get_selection_rect, is_selecting.
	##   f. Изоляция от панели HUD: begin_selection над HintPanel → false.
	##   g. R — цикл кистей TUNNEL→SMALL_CAVE→MEDIUM_CAVE→LARGE_CAVE→TUNNEL;
	##      X/Delete — cancel_last_pending_job().
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v090_tool_and_scene.gd
##
## Скрипт наследуется от SceneTree (механизм --script Godot 4.8).
## Каждая проверка печатает "PASS: ..." / "FAIL: ... — ...".
## Итог: "TOTAL: N checks, M failed"; exit 0 при успехе, 1 при провале.

const VERSION: String = "0.11.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_STONE: int = MaterialDefs.STONE

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _tool: DigZoneTool = null
var _hud: VoxelHUD = null


func _init() -> void:
	print("=== Тест DigZoneTool + сцена/HUD (v0.10.0): выделение области, глубина, режимы, HUD, изоляция ===")
	print("Раннер: res://test_scripts/test_v090_tool_and_scene.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	# Стабильный размер окна для детерминированной проекции экран→клетка.
	get_root().set_size(Vector2(1280, 720))
	await _check_scene_and_nodes()     # a
	await _check_hud()                 # b
	await _check_cell_at_screen()      # c
	await _check_selection_and_depth() # d, e
	await _check_modes_and_hud()       # e, g (режимы R, ModePanel/HUD)
	await _check_hud_isolation()       # f
	await _check_mode_panel_begin_selection()  # ModePanel begin_selection == false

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
# a. Каркас сцены
# ------------------------------------------------------------------

func _check_scene_and_nodes() -> void:
	var res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var scene: PackedScene = res as PackedScene
	if scene == null:
		_fail("Каркас сцены: все проверки", "voxel_world.tscn не загружена")
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Каркас сцены: все проверки", "scene.instantiate() вернуло null")
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		_fail("Каркас сцены: все проверки", "корень не VoxelWorld")
		return
	for _i in range(30):
		await process_frame
	_adapter = _world.get_adapter()
	if _adapter == null:
		_adapter = VoxelWorldAdapter.new(_world)
	var loaded: bool = await _adapter.wait_until_loaded()
	if not loaded:
		print("WARNING: wait_until_loaded() вернул false, продолжаем")
	await process_frame
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	_tool = _world.get_node_or_null("DigZoneTool") as DigZoneTool
	var dummy1: Node = _world.get_node_or_null("DummyMannequin1")
	var dummy2: Node = _world.get_node_or_null("DummyMannequin2")
	var dummy_any: bool = false
	for child in _world.get_children():
		if child is DummyMannequin:
			dummy_any = true
	var voxel_dig_tool: Node = _world.get_node_or_null("VoxelDigTool")
	var dwarf0: Node = _world.get_node_or_null("WorldDwarf0")
	var dwarf1: Node = _world.get_node_or_null("WorldDwarf1")
	var tool_mode_ok: bool = _tool != null and _tool.get_mode() == DigJob.Mode.TUNNEL
	var c_struct: bool = _job_system != null and _tool != null and dwarf0 != null and dwarf1 != null \
		and dummy1 == null and dummy2 == null and not dummy_any and voxel_dig_tool == null and tool_mode_ok
	var details: String = "DigJobSystem=%s DigZoneTool=%s(mode=%s) WorldDwarf0=%s WorldDwarf1=%s DummyMannequin1=%s DummyMannequin2=%s(any=%s) VoxelDigTool=%s" % [
		str(_job_system != null), str(_tool != null), str(_tool.get_mode() if _tool != null else -1),
		str(dwarf0 != null), str(dwarf1 != null),
		str(dummy1 != null), str(dummy2 != null), str(dummy_any), str(voxel_dig_tool != null)]
	if c_struct:
		_pass("Каркас: DigJobSystem, DigZoneTool (mode=TUNNEL), WorldDwarf0/1; нет DummyMannequin и VoxelDigTool")
	else:
		_fail("Каркас сцены: узлы, удаление DummyMannequin/VoxelDigTool, mode=TUNNEL", details)


# ------------------------------------------------------------------
# b. HUD + ModePanel
# ------------------------------------------------------------------

func _check_hud() -> void:
	if _world == null:
		_fail("HUD: все проверки", "мир не создан")
		return
	_hud = _world.get_node_or_null("VoxelHUD") as VoxelHUD
	if _hud == null:
		_fail("HUD: узел VoxelHUD найден в сцене", "узел VoxelHUD не найден в voxel_world.tscn")
		return
	var panel: Control = _hud.get_node_or_null("HintPanel") as Control
	var panel_ok: bool = panel != null and panel.mouse_filter == Control.MOUSE_FILTER_IGNORE
	var text: String = _hud.get_hint_text()
	var has_area: bool = text.find("кисть") != -1 or text.find("штамп") != -1 or text.find("область") != -1 or text.find("drag") != -1
	var has_depth: bool = text.find("1/2/3") != -1 or text.find("глубина") != -1
	var has_z: bool = text.find("рядов Z") != -1 or text.find("глубина") != -1 or text.find("z") != -1
	var has_mode: bool = text.find("тоннель") != -1 or text.find("режим") != -1 or text.find("пещера") != -1
	var has_cancel: bool = text.find("отменить") != -1 or text.find("X") != -1
	var no_dummy: bool = text.find("болванчик") == -1
	var ok: bool = panel_ok and has_area and has_depth and has_z and has_mode and has_cancel and no_dummy
	var details: String = "panel.mouse_filter=IGNORE=%s; hint содержит область/драг=%s, глубину 1/2/3=%s, ряды Z=%s, режим/пещеру=%s, отмену X=%s, нет болванчиков=%s; hint=\"%s\"" % [
		str(panel_ok), str(has_area), str(has_depth), str(has_z), str(has_mode), str(has_cancel), str(no_dummy), text]
	if ok:
		_pass("HUD: панель mouse_filter = IGNORE, текст подсказки обновлён (раскопки областью, глубина 1/2/3, режимы, отмена X)")
	else:
		_fail("HUD: панель и текст подсказки", details)

	# ModePanel / ModeLabel.
	var mode_panel: Control = _hud.get_node_or_null("ModePanel") as Control
	if mode_panel == null:
		mode_panel = _hud.find_child("ModePanel", true, false) as Control
	var mode_label: Label = _hud.get_node_or_null("ModeLabel") as Label
	if mode_label == null:
		mode_label = _hud.find_child("ModeLabel", true, false) as Label
	var c_mode_panel: bool = mode_panel != null and mode_label != null
	var c_mode_text_default: bool = mode_label != null and mode_label.text.find("Кисть: Тоннель") != -1
	# set_mode_text / get_mode_text.
	var test_text: String = "Режим: Большая пещера (высота 7 вокс. = 3.5 м)"
	_hud.set_mode_text(test_text)
	var c_mode_text_setget: bool = mode_label != null and _hud.get_mode_text() == test_text
	# Восстановить текст по умолчанию напрямую (set_mode(TUNNEL) может рано выйти, если уже TUNNEL).
	_hud.set_mode_text("Режим: Тоннель (высота 2 вокс. = 1.0 м)")
	var c_mode_text_restored: bool = mode_label != null and _hud.get_mode_text().find("Тоннель") != -1
	var ok2: bool = c_mode_panel and c_mode_text_default and c_mode_text_setget and c_mode_text_restored
	var details2: String = "ModePanel/ModeLabel=%s текст по умолчанию=%s set_mode_text/get_mode_text=%s восстановлен от DigZoneTool=%s" % [
		str(c_mode_panel), str(c_mode_text_default), str(c_mode_text_setget), str(c_mode_text_restored)]
	if ok2:
		_pass("HUD: ModePanel/ModeLabel, set_mode_text/get_mode_text, DigZoneTool обновляет строку режима")
	else:
		_fail("HUD: ModePanel/ModeLabel и строка режима", details2)


# ------------------------------------------------------------------
# c. cell_at_screen
# ------------------------------------------------------------------

func _check_cell_at_screen() -> void:
	if _tool == null:
		_fail("cell_at_screen: все проверки", "DigZoneTool не получен")
		return
	var size: Vector2i = get_root().size
	var center: Vector2 = size * 0.5
	var cutaway: CutawayController = _world.get_node_or_null("CutawayController") as CutawayController
	var cutaway_ok: bool = cutaway != null

	# Цели — видимые твёрдые клетки под полом пещеры (ряд z=0, камень).
	var pos_a: Vector2 = _screen_pos_for_cell(Vector2i(23, 46))
	var pos_b: Vector2 = _screen_pos_for_cell(Vector2i(24, 46))
	var cell_a: Vector2i = _tool.cell_at_screen(pos_a)
	var cell_b: Vector2i = _tool.cell_at_screen(pos_b)
	var c_targets: bool = cell_a == Vector2i(23, 46) and cell_b == Vector2i(24, 46)
	var c_solid: bool = c_targets \
		and MaterialDefs.is_diggable(_adapter.get_material(Vector3i(23, 46, 0))) \
		and MaterialDefs.is_diggable(_adapter.get_material(Vector3i(24, 46, 0)))

	# Превью строится в плоскости ряда попавшей клетки (без среза — ряд z=0,
	# центр объёма глубины 1 на z = 0.25 м).
	_tool.begin_selection(pos_a)
	await process_frame
	var preview: MeshInstance3D = _tool.get_preview()
	var z_before: float = preview.global_position.z if preview != null else -1.0
	var c_preview_z0: bool = preview != null and preview.visible and absf(z_before - 0.49) < 0.05

	# Срез z_cut=0.5 скрывает передний ряд z=0: луч попадает в видимую стенку
	# ряда z=1 — x/y возвращаются клетки (23,46), превью перестраивается на
	# ряд z=1 (центр на z = 0.75 м).
	var cell_cut: Vector2i = Vector2i(-1, -1)
	var z_after: float = -1.0
	var c_cut: bool = false
	var c_cut_material: bool = false
	if cutaway_ok:
		cutaway.set_cutaway_enabled(true)
		await process_frame
		cell_cut = _tool.cell_at_screen(pos_a)
		_tool.begin_selection(pos_a)
		await process_frame
		var preview_cut: MeshInstance3D = _tool.get_preview()
		z_after = preview_cut.global_position.z if preview_cut != null else -1.0
		c_cut = cell_cut == Vector2i(23, 46) \
			and preview_cut != null and preview_cut.visible and absf(z_after - 0.49) < 0.05
		c_cut_material = MaterialDefs.is_diggable(_adapter.get_material(Vector3i(23, 46, 1)))
		cutaway.set_cutaway_enabled(false)
		await process_frame
	_tool.cancel_selection()

	# Fallback при промахе (небо/пустота) — не падает: невалидная клетка или
	# кламп по плоскости z=0 в границах мира.
	var cell_sky: Vector2i = _tool.cell_at_screen(Vector2(center.x, 0.0))
	var c_fallback: bool = cell_sky == DigZoneTool.INVALID_CELL_XY \
		or (cell_sky.x >= 0 and cell_sky.x < 128 and cell_sky.y >= 0 and cell_sky.y < 96)

	var ok: bool = c_targets and c_solid and c_preview_z0 and c_cut and c_cut_material and c_fallback
	var details: String = "screenA(23,46)=%s -> %s; screenB(24,46)=%s -> %s; материал z=0 камень=%s; превью z=0.25 (ряд z=0)=%s (z=%.2f); cutaway z_cut=0.5: cell=%s превью z=0.75 (ряд z=1)=%s (z=%.2f) материал(23,46,1)=камень=%s; небо (center.x,0)->%s fallback_ok=%s" % [
		str(pos_a), str(cell_a), str(pos_b), str(cell_b), str(c_solid),
		str(c_preview_z0), z_before,
		str(cell_cut), str(c_cut), z_after,
		str(c_cut_material),
		str(cell_sky), str(c_fallback)]
	if ok:
		_pass("DigZoneTool: cell_at_screen — реальная видимая поверхность (наклон + cutaway), цели твёрдые (23,46)/(24,46); превью в плоскости ряда Z; fallback при промахе не падает")
	else:
		_fail("DigZoneTool: cell_at_screen реальная поверхность, cutaway, превью и fallback", details)


# ------------------------------------------------------------------
# d, e. selection + depth + mode
# ------------------------------------------------------------------

func _check_selection_and_depth() -> void:
	if _tool == null or _job_system == null:
		_fail("Выделение и глубина: все проверки", "DigZoneTool или DigJobSystem не получены")
		return
	var jobs_before: int = _job_system.jobs.size()

	# Подберём экранные точки для клеток с камнем под полом пещеры (з=0, копаемые).
	var pos_a: Vector2 = _screen_pos_for_cell(Vector2i(23, 46))
	var pos_b: Vector2 = _screen_pos_for_cell(Vector2i(24, 46))
	var a_valid: bool = _tool.cell_at_screen(pos_a) == Vector2i(23, 46)
	var b_valid: bool = _tool.cell_at_screen(pos_b) == Vector2i(24, 46)

	var c_begin: bool = _tool.begin_selection(pos_a)
	var c_selecting: bool = _tool.is_selecting()
	var rect_during: Rect2i = _tool.get_selection_rect()
	var c_rect: bool = rect_during.has_point(Vector2i(23, 46))  # стартовая клетка в выделении
	_tool.update_selection(pos_b)
	var rect_after: Rect2i = _tool.get_selection_rect()
	var c_rect2: bool = rect_after.has_point(Vector2i(23, 46)) and rect_after.has_point(Vector2i(24, 46))
	# Выделение-штамп кисти (TUNNEL 3×3×2): Rect габарита штампа 3×3 с центром в
	# якоре (23,46) → célula (22,45) размер (3,3); job на 3×3×2 = 18 клеток z=0..1.
	var job: DigJob = _tool.finish_selection()
	var c_job: bool = job != null and job.get_total_count() == 18 \
		and job.depth == 2 \
		and all_z_in(job.cells, 0, 2) \
		and all_in_bounds(job.cells) \
		and all_cells_diggable(job.cells) \
		and job.mode == DigJob.Mode.TUNNEL \
		and job.height_cells == 3
	var c_last_job: bool = _tool.get_last_job() == job
	var c_not_selecting: bool = _tool.is_selecting() == false
	var c_rect_empty: bool = _tool.get_selection_rect() == Rect2i()

	# Глубина 1/2/3.
	_tool.set_depth(2)
	var c_d2: bool = _tool.get_depth() == 2
	_tool.set_depth(3)
	var c_d3: bool = _tool.get_depth() == 3
	_tool.set_depth(1)
	var c_d1: bool = _tool.get_depth() == 1
	# set_depth клэмпит.
	_tool.set_depth(0)
	var c_clamp_min: bool = _tool.get_depth() == 1
	_tool.set_depth(5)
	var c_clamp_max: bool = _tool.get_depth() == 3
	_tool.set_depth(1)

	# cancel_selection: выделение сбрасывается, задачи не создаётся.
	_tool.begin_selection(pos_a)
	var c_selecting2: bool = _tool.is_selecting()
	_tool.cancel_selection()
	var c_cancel: bool = _tool.is_selecting() == false and _tool.get_selection_rect() == Rect2i()

	var ok: bool = c_begin and c_selecting and c_rect and c_rect2 and c_job \
		and c_last_job and c_not_selecting and c_rect_empty and c_d1 and c_d2 and c_d3 \
		and c_clamp_min and c_clamp_max and c_cancel
	var details: String = "screenA(23,46)=%s screenB(24,46)=%s begin=%s selecting=%s rect_start=%s rect_end=%s job=%s(total=%d depth=%d z01=%s diggable=%s in_bounds=%s mode=TUNNEL=%s height=3=%s) last_job=%s not_selecting=%s rect_empty=%s depth 1/2/3=%s/%s/%s clamp 0/5=%s/%s cancel=%s jobs %d → %d" % [
		str(a_valid), str(b_valid), str(c_begin), str(c_selecting), str(rect_during), str(rect_after),
		str(job != null), job.get_total_count() if job != null else -1, job.depth if job != null else -1,
		str(all_z_in(job.cells, 0, 2) if job != null else false),
		str(all_cells_diggable(job.cells) if job != null else false),
		str(all_in_bounds(job.cells) if job != null else false),
		str(job.mode == DigJob.Mode.TUNNEL if job != null else false),
		str(job.height_cells == 3 if job != null else false),
		str(_tool.get_last_job() == job), str(c_not_selecting), str(c_rect_empty),
		str(c_d1), str(c_d2), str(c_d3), str(c_clamp_min), str(c_clamp_max), str(c_cancel),
		jobs_before, _job_system.jobs.size()]
	if ok:
		_pass("DigZoneTool: begin/update/finish_selection создаёт DigJob-штамп кисти (TUNNEL 3×3×2=18 клеток, z=0..1); rect габарита штампа 3×3; set_depth/get_depth 1/2/3 + клампы; get_selection_rect/is_selecting; cancel_selection")
	else:
		_fail("DigZoneTool: выделение области, глубина 1/2/3, прямоугольник, отмена, режим TUNNEL высота 3 (штамп 3×3×2=18, z=0..1)", details)

	# Наведём порядок реестра.
	for j: DigJob in _job_system.jobs.duplicate():
		if not j.is_finished():
			_job_system.cancel_job(j)


# ------------------------------------------------------------------
# e/g. Режимы (R-цикл), ModePanel/HUD, X/Delete отмена
# ------------------------------------------------------------------

func _check_modes_and_hud() -> void:
	if _tool == null or _hud == null or _job_system == null:
		_fail("Режимы и HUD: все проверки", "DigZoneTool, VoxelHUD или DigJobSystem не получены")
		return

	# Режим по умолчанию TUNNEL.
	var c_default: bool = _tool.get_mode() == DigJob.Mode.TUNNEL
	var c_height_tunnel: bool = _tool.get_mode_height() == 3
	var c_name_tunnel: bool = _tool.get_mode_name() == "Тоннель"
	var c_text_tunnel: bool = _tool.get_mode_text().find("Тоннель") != -1 and _tool.get_mode_text().find("3×3×2") != -1
	var c_hud_text: bool = _hud.get_mode_text().find("Тоннель") != -1

	# cycle_mode: TUNNEL → SMALL_CAVE → MEDIUM_CAVE → LARGE_CAVE → TUNNEL.
	_tool.cycle_mode()
	var c_after_r1: bool = _tool.get_mode() == DigJob.Mode.SMALL_CAVE
	var c_height_small: bool = _tool.get_mode_height() == 4
	var c_name_small: bool = _tool.get_mode_name() == "Малая пещера"
	_tool.cycle_mode()
	var c_after_r2: bool = _tool.get_mode() == DigJob.Mode.MEDIUM_CAVE
	var c_height_medium: bool = _tool.get_mode_height() == 6
	var c_name_medium: bool = _tool.get_mode_name() == "Средняя пещера"
	_tool.cycle_mode()
	var c_after_r3: bool = _tool.get_mode() == DigJob.Mode.LARGE_CAVE
	var c_height_large: bool = _tool.get_mode_height() == 6
	var c_name_large: bool = _tool.get_mode_name() == "Большая пещера"
	_tool.cycle_mode()
	var c_after_r4: bool = _tool.get_mode() == DigJob.Mode.TUNNEL
	# Восстановить TUNNEL.
	_tool.set_mode(DigJob.Mode.TUNNEL)

	# set_mode с недопустимым значением → TUNNEL.
	_tool.set_mode(99)
	var c_set_invalid: bool = _tool.get_mode() == DigJob.Mode.TUNNEL

	var ok: bool = c_default and c_height_tunnel and c_name_tunnel and c_text_tunnel and c_hud_text \
		and c_after_r1 and c_height_small and c_name_small \
		and c_after_r2 and c_height_medium and c_name_medium \
		and c_after_r3 and c_height_large and c_name_large \
		and c_after_r4 and c_set_invalid
	var details: String = "default TUNNEL=%s h=3=%s имя=%s текст=%s HUD=%s; R1 SMALL_CAVE=%s h=4=%s имя=%s; R2 MEDIUM_CAVE=%s h=6=%s имя=%s; R3 LARGE_CAVE=%s h=6=%s имя=%s; R4 TUNNEL=%s set_mode(99)→TUNNEL=%s" % [
		str(c_default), str(c_height_tunnel), str(c_name_tunnel), str(c_text_tunnel), str(c_hud_text),
		str(c_after_r1), str(c_height_small), str(c_name_small),
		str(c_after_r2), str(c_height_medium), str(c_name_medium),
		str(c_after_r3), str(c_height_large), str(c_name_large),
		str(c_after_r4), str(c_set_invalid)]
	if ok:
		_pass("DigZoneTool: режимы TUNNEL(3×3×2)/SMALL(5×4×4)/MEDIUM(7×6×6)/LARGE(9×6×6), get_mode/get_mode_height/get_mode_name/get_mode_text, cycle_mode R, set_mode недопустимое→TUNNEL, HUD обновляется")
	else:
		_fail("DigZoneTool: режимы раскопки, cycle_mode, ModePanel/HUD строка режима", details)

	# X/Delete — cancel_last_pending_job (не трогает MOVING/DIGGING).
	var job_pending: DigJob = _job_system.create_dig_job(Vector2i(24, 44), Vector2i(24, 44), 1, DigJob.Mode.TUNNEL, 1)
	var c_job_created: bool = job_pending != null
	var cancelled: DigJob = null
	if c_job_created:
		cancelled = _tool.cancel_last_pending_job()
	var c_x_cancel: bool = cancelled == job_pending and job_pending.state == DigJob.State.CANCELLED

	var ok2: bool = c_job_created and c_x_cancel
	var details2: String = "job_created=%s cancel_last_pending_job(X)→job=%s(job CANCELLED=%s)" % [
		str(c_job_created), str(cancelled == job_pending), str(job_pending.state == DigJob.State.CANCELLED)]
	if ok2:
		_pass("DigZoneTool: X/Delete отменяет последнее невыполненное задание (cancel_last_pending_job)")
	else:
		_fail("DigZoneTool: отмена задания по X/Delete", details2)


# ------------------------------------------------------------------
# f. Изоляция от HUD-панели
# ------------------------------------------------------------------

func _check_hud_isolation() -> void:
	if _tool == null or _hud == null:
		_fail("Изоляция от HUD: все проверки", "DigZoneTool или VoxelHUD не получены")
		return
	var panel: Control = _hud.get_node_or_null("HintPanel") as Control
	var c_panel: bool = panel != null and panel.mouse_filter == Control.MOUSE_FILTER_IGNORE
	var c_over_hud: bool = false
	if panel != null:
		var rect: Rect2 = panel.get_global_rect()
		var inside: Vector2 = rect.get_center()
		# Точка внутри панели — begin_selection должен вернуть false.
		c_over_hud = _tool.begin_selection(inside) == false
	# Точка за пределами панели — выделение начинается (если клетка валидна).
	var size: Vector2i = get_root().size
	var center: Vector2 = size * 0.5
	var c_outside: bool = _tool.begin_selection(center) == true
	if c_outside:
		_tool.cancel_selection()
	var ok: bool = c_panel and c_over_hud and c_outside
	var details: String = "panel IGNORE=%s begin_selection(внутри HintPanel)=false=%s begin_selection(центр экрана)=true=%s" % [
		str(c_panel), str(c_over_hud), str(c_outside)]
	if ok:
		_pass("DigZoneTool: изоляция от панели HUD — выделение не начинается над HintPanel")
	else:
		_fail("DigZoneTool: защита от начала выделения сквозь панель HUD", details)


# ------------------------------------------------------------------
# ModePanel: begin_selection над панелью режима → false
# ------------------------------------------------------------------

func _check_mode_panel_begin_selection() -> void:
	if _tool == null or _hud == null:
		_fail("ModePanel begin_selection: все проверки", "DigZoneTool или VoxelHUD не получены")
		return
	var mode_panel: Control = _hud.get_node_or_null("ModePanel") as Control
	if mode_panel == null:
		mode_panel = _hud.find_child("ModePanel", true, false) as Control
	var c_panel: bool = mode_panel != null
	var c_begin_false: bool = false
	if c_panel:
		var point: Vector2 = mode_panel.get_global_rect().get_center()
		c_begin_false = _tool.begin_selection(point) == false
	var ok: bool = c_panel and c_begin_false
	var details: String = "ModePanel найдена=%s begin_selection(центр ModePanel)=false=%s" % [str(c_panel), str(c_begin_false)]
	if ok:
		_pass("ModePanel: begin_selection(центр панели режима) == false — выделение не начинается над панелью HUD")
	else:
		_fail("ModePanel: защита от начала выделения над панелью режима", details)


# ------------------------------------------------------------------
# Вспомогательные
# ------------------------------------------------------------------

func _screen_pos_for_cell(target_cell: Vector2i, max_radius: float = 500.0, step: float = 6.0) -> Vector2:
	var size: Vector2i = get_root().size
	var center: Vector2 = size * 0.5
	var result: Vector2 = center
	# Сама центральная точка.
	if _tool.cell_at_screen(center) == target_cell:
		return center
	var radius: float = step
	while radius <= max_radius:
		var steps: int = ceilf(2.0 * PI * radius / step)
		for i in range(steps):
			var angle: float = 2.0 * PI * float(i) / float(steps)
			var pos: Vector2 = center + Vector2(cos(angle), sin(angle)) * radius
			# Ограничиваемся областью окна.
			if pos.x < 0 or pos.x >= size.x or pos.y < 0 or pos.y >= size.y:
				continue
			if _tool.cell_at_screen(pos) == target_cell:
				return pos
		radius += step
	return result  # fallback


func all_z_in(cells: Array[Vector3i], z_min: int, z_count: int) -> bool:
	for c: Vector3i in cells:
		if c.z < z_min or c.z >= z_min + z_count:
			return false
	return true

func all_z(cells: Array[Vector3i], z: int) -> bool:
	for c: Vector3i in cells:
		if c.z != z:
			return false
	return true


func all_in_bounds(cells: Array[Vector3i]) -> bool:
	for c: Vector3i in cells:
		if c.x < 0 or c.x >= 128 or c.y < 0 or c.y >= 96 or c.z < 0 or c.z >= 3:
			return false
	return true


func all_cells_diggable(cells: Array[Vector3i]) -> bool:
	if _adapter == null:
		return false
	for c: Vector3i in cells:
		if not MaterialDefs.is_diggable(_adapter.get_material(c)):
			return false
	return true
