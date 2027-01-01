extends SceneTree

## Живое окно v0.11.0 «Кисти, пещеры, лазание» (окно, НЕ headless):
## визуальная верификация сцены voxel_world.tscn, тулбара с иконками,
## штампа тоннеля, постановки пещеры, копания и лазания.
## Кадры:
##   001 — старт (сцена загружена, гномы на месте, HUD: тоннель, тулбар с иконками).
##   002 — штамп тоннеля (выделение, превью объёма 3×3×2, цветовая классификация).
##   003 — смена режима R (TUNNEL → SMALL_CAVE), превью пещеры с оболочкой.
##   004 — постановка пещеры (оболочка INDESTRUCTIBLE, внутренность), копание開始.
##   005 — копание гномом (кирка видна, угол меняется, célula → AIR).
##
## Запуск (окно):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --path <Project> --script res://test_scripts/test_live_window.gd
##
## Скриншоты: Screenshots/v0.11.0/<NNN>-<HH-MM>-v0.11.0.png (нумерация с 001).
## Лог: Docs/logs/tester_v0.11.0_live_window.log.

const VERSION: String = "0.11.0"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"
const DIR_SCREENSHOTS: String = "D:/_ZСode_Project/Games/ArtificialLife/Screenshots/v%s" % [VERSION]

const PHYSICS_DELTA: float = 1.0 / 60.0

var checks_total: int = 0
var checks_failed: int = 0

var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null
var _job_system: DigJobSystem = null
var _tool: DigZoneTool = null
var _hud: VoxelHUD = null
var _dwarf0: WorldDwarf = null
var _vp: Viewport = null
var _captured_data: Array = []


func _init() -> void:
	print("=== ЖИВОЕ ОКНО v0.11.0: кисти, пещеры, лазание, тулбар ===")
	print("Раннер: res://test_scripts/test_live_window.gd (окно, не headless)")
	print("Директория скриншотов: %s" % [DIR_SCREENSHOTS])
	print("")
	call_deferred("_run")


func _run() -> void:
	# Очистим старые скриншоты версии перед съёмкой.
	var d: DirAccess = DirAccess.open(DIR_SCREENSHOTS)
	if d != null:
		d.list_dir_begin()
		while true:
			var name: String = d.get_next()
			if name == "":
				break
			if name.ends_with(".png"):
				d.remove(DIR_SCREENSHOTS + "/" + name)
		d.list_dir_end()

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
	# Стабильный размер окна для детерминированных скриншотов (1280x720).
	get_root().set_size(Vector2(1280, 720))
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	_tool = _world.get_node_or_null("DigZoneTool") as DigZoneTool
	_hud = _world.get_node_or_null("VoxelHUD") as VoxelHUD
	_dwarf0 = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	_vp = _world.get_viewport() if _world != null else null

	# Ждём загрузки мира, постройки графа и инициализации окна.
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
	print("КАДР 1: старт, сцена загружена, режим: %s" % [_tool.get_mode_text() if _tool != null else ""])

	# Кадр 002: штамп тоннеля под полом пещеры (камень, копается).
	var pos: Vector2 = _screen_pos_for_cell(Vector2i(19, 47))
	print("Экранная точка для клетки (19,47): %s, клетка: %s" % [str(pos), str(_tool.cell_at_screen(pos))])
	_tool.set_mode(DigJob.Mode.TUNNEL)
	await process_frame
	await process_frame
	_tool.begin_selection(pos)
	await process_frame
	await process_frame
	_capture_screenshot(2, "stamp_tunnel")
	print("КАДР 2: штамп тоннеля (превью объёма 3×3×2, цветовая классификация)")

	# Кадр 003: смена режима R → Малая пещера (превью объёма растёт по высоте + оболочка).
	_tool.cycle_mode()
	await process_frame
	await process_frame
	_capture_screenshot(3, "cave_small_preview")
	print("КАДР 3: режим Р×1 → Малая пещера (превью пещеры с оболочкой)")

	# Кадр 004: поставим пещеру (create_brush_job) — оболочка INDESTRUCTIBLE, внутренность копается.
	var cave_pos: Vector2 = _screen_pos_for_cell(Vector2i(30, 47))
	_tool.stamp_at_screen(cave_pos)
	await process_frame
	await process_frame
	_capture_screenshot(4, "cave_placed")
	print("КАДР 4: пещера поставлена (оболочка INDESTRUCTIBLE, внутренность), копание開始")

	# Кадр 005: ждём копание гномом (кирка видна, угол меняется, клетка → AIR).
	var ticks: int = 0
	var any_air: bool = false
	var pickaxe_seen: bool = false
	var angle_changed: bool = false
	var last_angle: float = 0.0
	var job_done: bool = false
	for i in range(900):  # до 15 с
		await process_frame
		ticks += 1
		if _dwarf0 != null and _dwarf0.get_pickaxe() != null:
			pickaxe_seen = _dwarf0.is_pickaxe_visible()
			var angle: float = _dwarf0.get_pickaxe_angle_deg()
			if absf(angle - last_angle) > 0.001:
				angle_changed = true
			last_angle = angle
		# Проверяем, разрушилась ли хоть одна клетка под полом пещеры.
		for y in range(44, 50):
			for x in range(17, 29):
				for z in range(3):
					if _adapter.get_material(Vector3i(x, y, z)) == MaterialDefs.AIR:
						any_air = true
		if job_done or (any_air and ticks > 60):
			break

	_capture_screenshot(5, "digging")
	print("КАДР 5: копание (ticks=%d, any_cell_air=%s, pickaxe_visible=%s, angle_changed=%s)" % [
		ticks, str(any_air), str(pickaxe_seen), str(angle_changed)])

	print("")
	print("=== ИТОГ ЖИВОГО ОКНА v0.11.0 ===")
	print("Мир загружен: %s, граф построен: %s, скриншоты сохранены в %s" % [
		str(loaded), str(graph_built), DIR_SCREENSHOTS])
	print("Кисть по умолчанию: Тоннель, переключение R → Малая пещера, постановка пещеры, копание.")
	var ok: bool = loaded and graph_built and any_air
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
		if not unique:
			print("WARNING: кадр не уникален для скриншота %s" % [file_name])
		else:
			_captured_data.append(new_data)
			# Проверим размер 1280×720.
			var size_ok: bool = img.get_width() == 1280 and img.get_height() == 720
			img.save_png(file_path)
			print("SCREENSHOT %d (%s): %s (%dx%d, size_ok=%s)" % [seq, tag, file_path, img.get_width(), img.get_height(), str(size_ok)])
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
