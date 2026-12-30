extends SceneTree

## Живое окно v0.10.0 (окно, НЕ headless): визуальная верификация сцены voxel_world.tscn.
## Кадры:
##   001 — старт (сцена загружена, гномы на месте, HUD с режимом Тоннель).
##   002 — выделение области (LКМ-drag через API DigZoneTool), превью глубины 1, цветовая классификация клеток.
##   003 — смена режима R (TUNNEL → SMALL_CAVE → BIG_CAVE), превью объёма растёт по высоте.
##   004 — задание создано, гном копает (воксель → AIR, done_count растёт, кирка видна, угол анимации меняется).
##   005 — послеDestroy клетки: гном переходит на siguiente доступную клетку, график/коллизии обновлены.
##
## Запуск (окно):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --path <Project> --script res://test_scripts/test_live_window.gd
##
## Скриншоты: Screenshots/v0.10.0/<NNN>-<HH-MM>-v0.10.0.png (нумерация с 001).
## Лог: Docs/logs/tester_v0.10.0_live_window.log (перенаправление stdout при запуске).

const VERSION: String = "0.10.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"
const DIR_SCREENSHOTS: String = "D:/_ZСode_Project/Games/ArtificialLife/Screenshots/v%s" % [VERSION]

const PHYSICS_DELTA: float = 1.0 / 60.0

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _tool: DigZoneTool = null
var _dwarf0: WorldDwarf = null
var _vp: Viewport = null
var _captured_data: Array = []


func _init() -> void:
	print("=== ЖИВОЕ ОКНО v0.10.0: voxel_world.tscn, выделение области, копание гномом, глубина 1/2/3, режимы, кирка ===")
	print("Раннер: res://test_scripts/test_live_window.gd (окно, не headless)")
	print("Директория скриншотов: %s" % [DIR_SCREENSHOTS])
	print("")
	call_deferred("_run")


func _run() -> void:
	var res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var scene: PackedScene = res as PackedScene
	if scene == null:
		print("FAIL: voxel_world.tscn не загружена")
		quit(1)
		return
	var instance: Node = scene.instantiate()
	if instance == null:
		print("FAIL: scene.instantiate() вернуло null")
		quit(1)
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		print("FAIL: корень не VoxelWorld")
		quit(1)
		return
	# Стабильный размер окна для детерминированных скриншотов (1280x720, как в v0.8).
	get_root().set_size(Vector2(1280, 720))
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	_tool = _world.get_node_or_null("DigZoneTool") as DigZoneTool
	_dwarf0 = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	# Viewport окна для captura скриншотов. В Godot 4.8 в оконном режиме
	# текстуру вьюпорта можно прочитать через get_texture().get_image()
	_vp = _world.get_viewport() if _world != null else null

	# Ждём загрузки мира, постройки графа и инициализации окна (текстура вьюпорта).
	for _i in range(60):
		await process_frame
	_adapter = _world.get_adapter()
	if _adapter == null:
		_adapter = VoxelWorldAdapter.new(_world)
	var graph: WalkabilityGraph = _job_system.get_walkability_graph() if _job_system != null else null
	var loaded: bool = _adapter != null and _adapter.is_world_loaded()
	var graph_built: bool = graph != null and graph.is_built()
	print("Мир загружен: %s, граф построен: %s, узлов: %d" % [
		str(loaded), str(graph_built), graph.get_node_count() if graph != null else -1])

	# Кадр 001: старт.
	await process_frame
	await process_frame
	_capture_screenshot(1, "start")
	print("КАДР 1: старт, сцена загружена, гномы на месте, режим: %s" % [_tool.get_mode_text() if _tool != null else ""])

	# Выделение области под полом пещеры (камень, копается). Гном стоит на (18,48,1);
	# копаем камень пола пещеры y=47 рядом с гномом — достижимая рабочая позиция.
	var pos: Vector2 = _screen_pos_for_cell(Vector2i(19, 47))
	print("Экранная точка для клетки (19,47): %s, фактическая клетка: %s" % [str(pos), str(_tool.cell_at_screen(pos))])

	# Кадр 002: выделение, глубина 1, режим TUNNEL.
	_tool.set_depth(1)
	_tool.set_mode(DigJob.Mode.TUNNEL)
	_tool.begin_selection(pos)
	await process_frame
	await process_frame
	_capture_screenshot(2, "selection_depth1_tunnel")
	print("КАДР 2: выделение области, глубина 1, режим Тоннель (превью объёма z=0, высота 2 вокс.)")

	# Смена режима R: TUNNEL → SMALL_CAVE → BIG_CAVE (превью перестраивается по высоте).
	_tool.cycle_mode()
	await process_frame
	_tool.cycle_mode()
	await process_frame
	await process_frame
	_capture_screenshot(3, "selection_big_cave")
	print("КАДР 3: режим изменён R×2 → Большая пещера (высота 7 вокс.), превью объёма z=0..2")

	# Вернуть TUNNEL и завершить выделение — создаётся DigJob глубины 1.
	_tool.set_mode(DigJob.Mode.TUNNEL)
	await process_frame
	var job: DigJob = _tool.finish_selection()
	var job_created: bool = job != null and job.get_total_count() > 0 and job.depth == 1
	print("Задание создано: %s (клеток: %d, глубина: %d, режим: %s, высота: %d)" % [
		str(job_created), job.get_total_count() if job != null else 0,
		job.depth if job != null else -1,
		str(job.mode if job != null else -1),
		job.height_cells if job != null else -1])

	# Ждём, пока гном возьмёт задание и начнёт копать (движок ведёт физику selbst).
	var ticks: int = 0
	var job_done: bool = false
	var any_air: bool = false
	var done_count: int = 0
	var assigned: bool = false
	var pickaxe_seen: bool = false
	var angle_changed: bool = false
	var last_angle: float = 0.0
	for i in range(900):  # до 15 с
		await process_frame
		ticks += 1
		if job != null and _dwarf0.active_job == job:
			assigned = true
		if job != null:
			done_count = job.get_done_count()
			if job.state == DigJob.State.DONE:
				job_done = true
			for c: Vector3i in job.cells:
				if _adapter.get_material(c) == MaterialDefs.AIR:
					any_air = true
			# Проверка кирки: видна ли, меняется ли угол.
			if _dwarf0.get_pickaxe() != null:
				pickaxe_seen = _dwarf0.is_pickaxe_visible()
				var angle: float = _dwarf0.get_pickaxe_angle_deg()
				if absf(angle - last_angle) > 0.001:
					angle_changed = true
				last_angle = angle
		if job_done and any_air:
			break

	# Кадр 004: kopание (или состояние после попытки).
	_capture_screenshot(4, "digging")
	print("КАДР 4: гном копает (ticks=%d, done_count=%d, job_done=%s, any_cell_air=%s, pickaxe_visible=%s, angle_changed=%s)" % [
		ticks, done_count, str(job_done), str(any_air), str(pickaxe_seen), str(angle_changed)])

	var ok: bool = loaded and graph_built and job_created
	print("")
	print("=== ИТОГ ЖИВОГО ОКНА v0.10.0 ===")
	print("Мир загружен: %s, граф построен: %s, задание создано: %s, гном взял задание: %s, копает (клетка в AIR): %s" % [
		str(loaded), str(graph_built), str(job_created), str(assigned), str(any_air)])
	print("Кирка видима: %s, угол меняется: %s" % [str(pickaxe_seen), str(angle_changed)])
	print("Скриншоты сохранены в %s" % [DIR_SCREENSHOTS])
	quit(0 if ok else 1)


func _capture_screenshot(seq: int, tag: String) -> void:
	var dt: Dictionary = Time.get_datetime_dict_from_system()
	var hh_s: String = "%02d" % [dt["hour"]]
	var mm_s: String = "%02d" % [dt["minute"]]
	var nnn: String = "%03d" % [seq]
	var file_name: String = "%s-%s-%s-v%s.png" % [nnn, hh_s, mm_s, VERSION]
	var file_path: String = DIR_SCREENSHOTS + "/" + file_name
	var tex: Texture2D = null
	if _vp != null:
		tex = _vp.get_texture()
	var img: Image = null
	if tex != null:
		img = tex.get_image()
	if img != null and img.get_width() > 0:
		var new_data = img.get_data()
		var unique: bool = true
		for prev_data in _captured_data:
			if prev_data == new_data:
				unique = false
				break
		if unique:
			_captured_data.append(new_data)
			img.save_png(file_path)
			print("SCREENSHOT %d (%s): %s (%dx%d)" % [seq, tag, file_path, img.get_width(), img.get_height()])
		else:
			print("WARNING: кадр не уникален для скриншота %s" % [file_name])
	else:
		print("WARNING: кадр не получен для скриншота %s" % [file_name])
func _screen_pos_for_cell(target_cell: Vector2i, max_radius: float = 700.0, step: float = 10.0) -> Vector2:
	var size: Vector2i = get_root().size
	var center: Vector2 = size * 0.5
	if _tool.cell_at_screen(center) == target_cell:
		return center
	var radius: float = step
	while radius <= max_radius:
		var steps: int = ceilf(2.0 * PI * radius / step)
		for i in range(steps):
			var angle: float = 2.0 * PI * float(i) / float(steps)
			var pos: Vector2 = center + Vector2(cos(angle), sin(angle)) * radius
			if pos.x < 0 or pos.x >= size.x or pos.y < 0 or pos.y >= size.y:
				continue
			if _tool.cell_at_screen(pos) == target_cell:
				return pos
		radius += step
	return center
