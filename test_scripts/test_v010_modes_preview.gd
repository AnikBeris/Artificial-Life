extends SceneTree

## Headless-раннер приёмочных проверок режимов раскопки и цветового предпросмотра v0.11.0 «Кисти, пещеры, лазание».
## Проверяет:
##   a. Каркас сцены: VoxelWorld, DigJobSystem, DigZoneTool, WorldDwarf0/1, VoxelHUD.
##   b. Размеры кистей: TUNNEL 3×3×2 (get_mode_height=3, depth=2), SMALL 5×4×4,
##      MEDIUM 7×6×6, LARGE 9×6×6; фактические ряды min(глубина, world_z)=3 для пещер.
##   c. R-цикл кистей: TUNNEL → SMALL_CAVE → MEDIUM_CAVE → LARGE_CAVE → TUNNEL;
##      get_mode_text() = «Кисть: <имя> (<размер> вокс.)».
##   d. classify_cells(anchor, mode): цветовая классификация (доступные→зелёный,
##      недоступные→жёлтый, запрет→красный, AIR без подсветки), counts.
##   e. HUD-строка режима: DEFAULT_MODE_TEXT, обновление от DigZoneTool.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v010_modes_preview.gd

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
	print("=== Тест режимов и цветового предпросмотра (v0.11.0): размеры кистей, R-цикл, классификация, HUD ===")
	print("Раннер: res://test_scripts/test_v010_modes_preview.gd (headless, Godot 4.8)")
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
	var ok: bool = c_nodes and _tool.get_mode() == DigJob.Mode.TUNNEL
	var details: String = "DigJobSystem=%s DigZoneTool=%s(mode=%d height=%d) VoxelHUD=%s адаптер=%s" % [
		str(_job_system != null), str(_tool != null), int(_tool.get_mode()) if _tool != null else -1,
		_tool.get_mode_height() if _tool != null else -1, str(_hud != null), str(_adapter != null)]
	if ok:
		_pass("Сцена: DigJobSystem, DigZoneTool (mode=TUNNEL), VoxelHUD, адаптер")
	else:
		_fail("Сцена и узлы", details)


# ------------------------------------------------------------------
# b. Размеры кистей v0.11.0
# ------------------------------------------------------------------

func _check_brush_sizes() -> void:
	if _job_system == null or _tool == null:
		_fail("Размеры кистей: все проверки", "DigJobSystem/DigZoneTool не получены")
		return

	var ok: bool = true
	var details: Array[String] = []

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

	# Мир z=3 → фактические ряды: тоннель 2, пещеры 3.
	ok = ok and _tool.get_mode_rows() == 2  # TUNNEL по умолчанию
	ok = ok and DigJob.get_mode_rows(DigJob.Mode.SMALL_CAVE, 3) == 3
	ok = ok and DigJob.get_mode_rows(DigJob.Mode.MEDIUM_CAVE, 3) == 3
	ok = ok and DigJob.get_mode_rows(DigJob.Mode.LARGE_CAVE, 3) == 3
	details.append("rows мир_z=3: TUNNEL=%d SMALL=%d MEDIUM=%d LARGE=%d" % [
		_tool.get_mode_rows(), DigJob.get_mode_rows(DigJob.Mode.SMALL_CAVE, 3),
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

	if ok:
		_pass("Размеры кистей v0.11.0: TUNNEL 3×3×2 (h=3,d=2), SMALL 5×4×4, MEDIUM 7×6×6, LARGE 9×6×6, ряды min(глубина,3)")
	else:
		_fail("Размеры кистей: get_mode_width/height/depth/rows/name/size_text", ", ".join(details))


# ------------------------------------------------------------------
# c. R-цикл кистей + get_mode_text
# ------------------------------------------------------------------

func _check_mode_cycle_and_text() -> void:
	if _tool == null:
		_fail("R-цикл кистей: все проверки", "DigZoneTool не получен")
		return

	var ok: bool = true
	var details: Array[String] = []

	var c_default: bool = _tool.get_mode() == DigJob.Mode.TUNNEL
	var c_tunnel_name: bool = _tool.get_mode_name() == "Тоннель"
	details.append("по умолчанию TUNNEL=%s имя=Тоннель=%s" % [str(c_default), str(c_tunnel_name)])

	# R-цикл: TUNNEL → SMALL_CAVE → MEDIUM_CAVE → LARGE_CAVE → TUNNEL.
	_tool.cycle_mode()
	var c_r1: bool = _tool.get_mode() == DigJob.Mode.SMALL_CAVE
	details.append("R1 SMALL_CAVE=%s" % [str(c_r1)])
	_tool.cycle_mode()
	var c_r2: bool = _tool.get_mode() == DigJob.Mode.MEDIUM_CAVE
	details.append("R2 MEDIUM_CAVE=%s" % [str(c_r2)])
	_tool.cycle_mode()
	var c_r3: bool = _tool.get_mode() == DigJob.Mode.LARGE_CAVE
	details.append("R3 LARGE_CAVE=%s" % [str(c_r3)])
	_tool.cycle_mode()
	var c_r4: bool = _tool.get_mode() == DigJob.Mode.TUNNEL
	details.append("R4 TUNNEL=%s" % [str(c_r4)])

	# set_mode недопустимое → TUNNEL.
	_tool.set_mode(99)
	var c_invalid: bool = _tool.get_mode() == DigJob.Mode.TUNNEL
	details.append("set_mode(99)→TUNNEL=%s" % [str(c_invalid)])

	# get_mode_text() = «Кисть: <имя> (<размер> вокс.)».
	_tool.set_mode(DigJob.Mode.LARGE_CAVE)
	var c_text: bool = _tool.get_mode_text() == "Кисть: Большая пещера (9×6×6 вокс.)"
	details.append("get_mode_text(LARGE)=%s: \"%s\"" % [str(c_text), _tool.get_mode_text()])
	_tool.set_mode(DigJob.Mode.TUNNEL)
	var c_text_tunnel: bool = _tool.get_mode_text() == "Кисть: Тоннель (3×3×2 вокс.)"
	details.append("get_mode_text(TUNNEL)=%s: \"%s\"" % [str(c_text_tunnel), _tool.get_mode_text()])

	ok = c_default and c_tunnel_name and c_r1 and c_r2 and c_r3 and c_r4 \
		and c_invalid and c_text and c_text_tunnel
	if ok:
		_pass("R-цикл кистей: TUNNEL→SMALL→MEDIUM→LARGE→TUNNEL, set_mode недопустимое→TUNNEL, get_mode_text=«Кисть: <имя> (<размер> вокс.)»")
	else:
		_fail("R-цикл кистей и get_mode_text", ", ".join(details))


# ------------------------------------------------------------------
# d. classify_cells(anchor, mode): цветовая классификация
# ------------------------------------------------------------------

func _check_color_classification() -> void:
	if _tool == null or _adapter == null:
		_fail("Цветовая классификация: все проверки", "DigZoneTool/адаптер не получены")
		return

	# Тоннель на чистом камне (25,46): 18 копаемых ячеек z=0..1.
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

	# Рамка (0,0) — INDESTRUCTIBLE → всё запрещено/красное.
	var forb_info: Dictionary = _tool.classify_cells(Vector2i(0, 0), DigJob.Mode.TUNNEL)
	var f_counts: Dictionary = forb_info.get("counts", {}) if forb_info != null else {}
	var c_forbidden: bool = forb_info != null and not bool(forb_info.get("valid", false)) \
		and int(f_counts.get("forbidden", -1)) >= 1

	# Край стартовой пещеры (13,50): тоннель затрагивает x=12,13 (камень) и x=14 (AIR пещеры);
	# AIR-ячейки не подсвечиваются (в colors нет записи).
	var air_cls: Dictionary = _tool.classify_cells(Vector2i(13, 50), DigJob.Mode.TUNNEL)
	var a_states: Dictionary = air_cls.get("states", {}) if air_cls != null else {}
	var a_colors: Dictionary = air_cls.get("colors", {}) if air_cls != null else {}
	var a_counts: Dictionary = air_cls.get("counts", {}) if air_cls != null else {}
	var air_cells: Array[Vector3i] = air_cls.get("air_cells", []) if air_cls != null else []
	var c_air_nocolor: bool = true
	for c: Vector3i in air_cells:
		if a_colors.has(c):
			c_air_nocolor = false
	var c_air: bool = air_cls != null and int(a_counts.get("air", -1)) >= 1 and c_air_nocolor

	var ok: bool = c_tunnel and c_forbidden and c_air
	var details: String = details_tunnel + "; рамка_forbidden=%s край_пещеры(13,50) air=%d AIR_без_цвета=%s" % [
		str(c_forbidden), int(a_counts.get("air", -1)) if air_cls != null else -1, str(c_air_nocolor)]
	if ok:
		_pass("Классификация: доступные→зелёный/недоступные→жёлтый/запрет→красный, AIR без цвета, counts")
	else:
		_fail("Цветовая классификация GREEN/YELLOW/RED/AIR", details)


# ------------------------------------------------------------------
# e. HUD-строка режима
# ------------------------------------------------------------------

func _check_hud_mode_text() -> void:
	if _hud == null or _tool == null:
		_fail("HUD строка режима: все проверки", "VoxelHUD/DigZoneTool не получены")
		return

	var c_default_text: bool = _hud.get_mode_text() == "Кисть: Тоннель (3×3×2 вокс.)"

	# set_mode_text / get_mode_text.
	var test_text: String = "Кисть: Большая пещера (9×6×6 вокс.)"
	_hud.set_mode_text(test_text)
	var c_setget: bool = _hud.get_mode_text() == test_text

	# DigZoneTool обновляет HUD через _update_hud_mode.
	_tool.set_mode(DigJob.Mode.SMALL_CAVE)
	await process_frame
	var c_hud_updated: bool = _hud.get_mode_text().find("Малая пещера") != -1 \
		and _hud.get_mode_text().find("5×4×4") != -1
	_tool.set_mode(DigJob.Mode.TUNNEL)
	await process_frame

	var ok: bool = c_default_text and c_setget and c_hud_updated
	var details: String = "default_text=%s set_mode_text/get_mode_text=%s HUD_обновлён_от_DigZoneTool=%s (текст=\"%s\")" % [
		str(c_default_text), str(c_setget), str(c_hud_updated), _hud.get_mode_text()]
	if ok:
		_pass("HUD-строка режима: DEFAULT_MODE_TEXT, set_mode_text/get_mode_text, DigZoneTool обновляет строку")
	else:
		_fail("HUD строка режима", details)


# ------------------------------------------------------------------
# Завершение
# ------------------------------------------------------------------

func _run() -> void:
	await _setup()
	if _world == null:
		quit(1)
		return
	await _check_brush_sizes()
	await _check_mode_cycle_and_text()
	await _check_color_classification()
	await _check_hud_mode_text()

	print("")
	print("TOTAL: %d checks, %d failed" % [checks_total, checks_failed])
	quit(1 if checks_failed > 0 else 0)
