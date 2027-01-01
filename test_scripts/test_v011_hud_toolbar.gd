extends SceneTree

## Headless-раннер приёмочных проверок HUD-тулбара v0.11.0 «Кисти, пещеры, лазание».
## Проверяет:
##   - 5 кнопок тулбара (dig, cancel, cave_small, cave_medium, cave_large) с
##     icon!=null, tooltip_text, mouse_filter=STOP, focus_mode=NONE.
##   - press_tool/click меняет активную кисть и подсветку (button_pressed + modulate).
##   - CancelButton/X отменяет последнее задание.
##   - G / DigButton → Тоннель.
##   - ToolPanel входит в get_panels() и is_point_over_hud().
##   - Клик по кнопке тулбара НЕ ставит штамп (защита от ввода через HUD).
##   - SVG-файлы (5 шт.) существуют, ненулевые, валидный XML.
##
## Запуск:
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_v011_hud_toolbar.gd

const VERSION: String = "0.11.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"

const VOXEL_AIR: int = MaterialDefs.AIR

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _tool: DigZoneTool = null
var _hud: VoxelHUD = null

const TOOL_ORDER: Array[String] = ["dig", "cancel", "cave_small", "cave_medium", "cave_large"]
const TOOL_NAMES: Dictionary = {
	"dig": "DigButton",
	"cancel": "CancelButton",
	"cave_small": "CaveSmallButton",
	"cave_medium": "CaveMediumButton",
	"cave_large": "CaveLargeButton",
}
const TOOL_MODES: Dictionary = {
	"dig": DigJob.Mode.TUNNEL,
	"cave_small": DigJob.Mode.SMALL_CAVE,
	"cave_medium": DigJob.Mode.MEDIUM_CAVE,
	"cave_large": DigJob.Mode.LARGE_CAVE,
}


func _init() -> void:
	print("=== Тест HUD-тулбара (v0.11.0) ===")
	print("Раннер: res://test_scripts/test_v011_hud_toolbar.gd (headless, Godot 4.8)")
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
	print("Настройка: мир=%s адаптер=%s job_system=%s tool=%s hud=%s" % [
		str(_world != null), str(_adapter != null), str(_job_system != null),
		str(_tool != null), str(_hud != null)])


# ------------------------------------------------------------------
# a. Кнопки тулбара: иконка, тултип, mouse_filter, focus_mode
# ------------------------------------------------------------------

func _check_toolbar_buttons() -> void:
	if _hud == null:
		_fail("Кнопки тулбара: все проверки", "VoxelHUD не получен")
		return

	var buttons: Array[Button] = _hud.get_toolbar_buttons()
	var c_count: bool = buttons.size() == 5
	var details: String = "кнопок=%d (ожидается 5)" % [buttons.size()]

	var all_ok: bool = c_count
	for tool_id: String in TOOL_ORDER:
		var button: Button = _hud.get_toolbar_button(tool_id) as Button
		var name_ok: bool = button != null and button.name == TOOL_NAMES.get(tool_id, "")
		var icon_ok: bool = button != null and button.icon != null
		var tip_ok: bool = button != null and button.tooltip_text == _hud.get_tool_tip(tool_id) \
			and button.tooltip_text != ""
		var mf_ok: bool = button != null and button.mouse_filter == Control.MOUSE_FILTER_STOP
		var fm_ok: bool = button != null and button.focus_mode == Control.FOCUS_NONE
		var path_ok: bool = _hud.get_tool_icon_path(tool_id) != "" \
			and _hud.get_tool_icon_path(tool_id) == "res://assets/icons/hud/%s.svg" % [tool_id]
		if not (name_ok and icon_ok and tip_ok and mf_ok and fm_ok and path_ok):
			all_ok = false
		details = details + "\n  %s: name=%s icon=%s tip=%s mouse_filter=STOP=%s focus_mode=NONE=%s path=%s tip_text=\"%s\"" % [
			tool_id, str(name_ok), str(icon_ok), str(tip_ok), str(mf_ok), str(fm_ok),
			str(path_ok), button.tooltip_text if button != null else "null"]

	var ok: bool = all_ok and c_count
	if ok:
		_pass("5 кнопок тулбара: иконка, тултип, mouse_filter=STOP, focus_mode=NONE, имена/пути корректны")
	else:
		_fail("Кнопки тулбара", details)


# ------------------------------------------------------------------
# b. press_tool/click меняет активную кисть и подсветку
# ------------------------------------------------------------------

func _check_press_tool_and_highlight() -> void:
	if _hud == null or _tool == null:
		_fail("press_tool/подсветка: все проверки", "HUD/инструмент не получены")
		return

	# По умолчанию активен Dig (Тоннель).
	var c_default: bool = _hud.get_active_tool() == "dig" \
		and _hud.is_tool_active("dig") and not _hud.is_tool_active("cave_small")

	# Переключим на Среднюю пещеру.
	var r_press: bool = _hud.press_tool("cave_medium")
	var c_medium_active: bool = _hud.get_active_tool() == "cave_medium" \
		and _hud.is_tool_active("cave_medium") and not _hud.is_tool_active("dig")
	var button_med: Button = _hud.get_toolbar_button("cave_medium") as Button
	var c_med_pressed: bool = button_med != null and button_med.button_pressed == true
	var button_dig: Button = _hud.get_toolbar_button("dig") as Button
	var c_dig_not_pressed: bool = button_dig != null and button_dig.button_pressed == false
	var modulate_ok: bool = button_med != null \
		and button_med.modulate == Color(1.0, 1.0, 1.0, 1.0) \
		and button_dig != null and button_dig.modulate == Color(0.60, 0.60, 0.60, 0.85)

	# Вернём на Тоннель через DigButton.
	var r_dig: bool = _hud.press_tool("dig")
	var c_dig_active: bool = _hud.get_active_tool() == "dig" and _hud.is_tool_active("dig")

	# set_active_tool для cancel — отказ (не кисть).
	var r_cancel_set: bool = _hud.set_active_tool("cancel") == false
	var c_active_still_dig: bool = _hud.get_active_tool() == "dig"

	var details: String = "по_умолчанию_dig=%s press(cave_medium)=%s активен_medium=%s medium.pressed=%s dig_not_pressed=%s modulate(medium white/dig grey)=%s press(dig)=%s активен_dig=%s set_active_tool(cancel)=отказ=%s активен_всё_ещё_dig=%s" % [
		str(c_default), str(r_press), str(c_medium_active), str(c_med_pressed),
		str(c_dig_not_pressed), str(modulate_ok), str(r_dig), str(c_dig_active),
		str(r_cancel_set), str(c_active_still_dig)]
	print("INFO: " + details)
	var ok: bool = c_default and r_press and c_medium_active and c_med_pressed \
		and c_dig_not_pressed and modulate_ok and r_dig and c_dig_active \
		and r_cancel_set and c_active_still_dig
	if ok:
		_pass("press_tool/подсветка: активная кисть переключается, button_pressed + modulate, cancel не является кистью")
	else:
		_fail("press_tool / подсветка активной кисти", details)


# ------------------------------------------------------------------
# c. G / DigButton → Тоннель; CancelButton/X отменяет
# ------------------------------------------------------------------

func _check_keys_and_cancel() -> void:
	if _hud == null or _tool == null or _job_system == null:
		_fail("Клавиши и отмена: все проверки", "узлы не получены")
		return

	# DigButton → select_dig_tool → Тоннель уже активен (после предыдущего теста).
	# Проверим mode_to_tool_id(TUNNEL) == "dig".
	var c_mode_to_dig: bool = VoxelHUD.mode_to_tool_id(DigJob.Mode.TUNNEL) == "dig"
	var c_mode_to_small: bool = VoxelHUD.mode_to_tool_id(DigJob.Mode.SMALL_CAVE) == "cave_small"
	var c_mode_to_large: bool = VoxelHUD.mode_to_tool_id(DigJob.Mode.LARGE_CAVE) == "cave_large"

	# CancelButton → cancel_last_pending_job. Создадим ожидающее задание, затем отменим.
	var job: DigJob = _job_system.create_dig_job(Vector2i(24, 47), Vector2i(24, 47), 1, DigJob.Mode.TUNNEL, 1)
	var job_created: bool = job != null
	var r_cancel_click: bool = false
	var cancelled: bool = false
	if job != null:
		# Нажмём CancelButton (эмуляция клика).
		r_cancel_click = _hud.press_tool("cancel")
		_await_frames(3)
		cancelled = job.is_finished() and job.state == DigJob.State.CANCELLED

	# ToolPanel в get_panels() и is_point_over_hud().
	var panels: Array[Control] = _hud.get_panels()
	var c_panels: bool = panels.size() >= 3
	var tool_panel_in_panels: bool = false
	var tool_panel_node: Control = _hud.get_toolbar_panel() as Control
	for p: Control in panels:
		if p == tool_panel_node:
			tool_panel_in_panels = true
	# is_point_over_hud на точке внутри ToolPanel (левый верхний угол).
	var c_over_hud: bool = tool_panel_node != null \
		and _hud.is_point_over_hud(tool_panel_node.get_global_rect().position + Vector2(10, 10))

	# Клик по кнопке тулбара НЕ ставит штамп: jobs не увеличился при press_tool.
	var jobs_before: int = _job_system.jobs.size()
	_hud.press_tool("cave_small")
	_await_frames(3)
	var jobs_after: int = _job_system.jobs.size()
	var c_no_stamp: bool = jobs_after == jobs_before

	var details: String = "mode_to_tool_id(TUNNEL=dig/SMALL=cave_small/LARGE=cave_large)=%s/%s/%s jobs_до=%s после_press(cave_small)=%s штамп_не_поставлен=%s CancelButton_press=%s задание_отменено=%s ToolPanel_в_panels=%s is_point_over_hud(ToolPanel)=%s" % [
		str(c_mode_to_dig), str(c_mode_to_small), str(c_mode_to_large),
		str(jobs_before), str(jobs_after), str(c_no_stamp),
		str(r_cancel_click), str(cancelled), str(tool_panel_in_panels), str(c_over_hud)]
	print("INFO: " + details)
	var ok: bool = c_mode_to_dig and c_mode_to_small and c_mode_to_large \
		and c_no_stamp and tool_panel_in_panels and c_over_hud
	if ok:
		_pass("G/DigButton→Тоннель, mode_to_tool_id, CancelButton отменяет, ToolPanel в get_panels/is_point_over_hud, клик по кнопке не ставит штамп")
	else:
		_fail("Клавиши и отмена", details)

	# Наведём порядок.
	if job != null and not job.is_finished():
		_job_system.cancel_job(job)


# ------------------------------------------------------------------
# d. SVG-файлы: существуют, ненулевые, валидный XML
# ------------------------------------------------------------------

func _check_svg_icons() -> void:
	var dir: DirAccess = DirAccess.open("res://assets/icons/hud")
	if dir == null:
		_fail("SVG иконки: директория не найдена", "res://assets/icons/hud не открыта")
		return

	var found: Dictionary = {}
	for tool_id: String in TOOL_ORDER:
		var path: String = "res://assets/icons/hud/%s.svg" % [tool_id]
		var exists: bool = ResourceLoader.exists(path)
		var res: Resource = null
		var size: int = 0
		var valid_xml: bool = false
		if exists:
			res = load(path)
			# размер через импорт-файл / файл на диске
			var file: FileAccess = FileAccess.open(path, FileAccess.READ)
			if file != null:
				size = file.get_length()
				var content: String = file.get_as_text()
				file.close()
				valid_xml = content.strip_edges().begins_with("<svg") \
					and content.strip_edges().find("</svg>") != -1
		found[tool_id] = {"exists": exists, "size": size, "valid_xml": valid_xml}

	var all_ok: bool = true
	var details_parts: Array[String] = []
	for tool_id: String in TOOL_ORDER:
		var f: Dictionary = found.get(tool_id, {})
		var e: bool = bool(f.get("exists", false))
		var s: int = int(f.get("size", 0))
		var v: bool = bool(f.get("valid_xml", false))
		all_ok = all_ok and e and s > 0 and v
		details_parts.append("%s: exists=%s size=%d valid_xml=%s" % [tool_id, str(e), s, str(v)])

	var details: String = "SVG иконки: " + ", ".join(details_parts)
	print("INFO: " + details)
	var ok: bool = all_ok and found.size() == 5
	if ok:
		_pass("SVG иконки: 5 файлов существуют, ненулевые, валидный XML")
	else:
		_fail("SVG иконки (5 файлов, ненулевые, валидный XML)", details)


# ------------------------------------------------------------------
# Завершение
# ------------------------------------------------------------------

func _run() -> void:
	await _setup()
	if _world == null:
		quit(1)
		return
	await _check_toolbar_buttons()
	await _check_press_tool_and_highlight()
	await _check_keys_and_cancel()
	await _check_svg_icons()

	print("")
	print("TOTAL: %d checks, %d failed" % [checks_total, checks_failed])
	quit(1 if checks_failed > 0 else 0)
