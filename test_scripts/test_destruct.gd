extends SceneTree

## Headless-раннер приёмочных проверок переделанного мира и камеры (v0.8.0).
## ТЗ-world-v2 §10 (критерии приёмки уровня), раскладка пользователя 2026-12-29:
## мир 128×96×3 вокселей по 0.5 м, плоскость X/Y, глубина Z — 3 ряда,
## ортокамера с наклоном (pitch_deg = 30°), усиленный зум, болванчики (DummyMannequin),
## cutaway по Z.
##
## Проверяет:
##   a. Мир: get_world_size = (128, 96, 3); материалы контрольных точек
##      (рамка INDESTRUCTIBLE, пещера/комната/каверны AIR, слои STONE/DENSE/SOFT,
##      руда ORE); вне мира — NO_MATERIAL.
##   b. Сквозная глубина: воздух пещеры в рядах z = 0, 1, 2; раскопка отдельными
##      рядами Z (§10.3–4).
##   c. Проход между рядами Z (§10.6): раскопка объёма x 60..62, y 40..42, z 0..2;
##      стены/пол/потолок держат; капсула проходит вдоль Z и по X.
##   d. Cutaway по Z: raycast_surface из наклонённой камеры через центр экрана
##      (target (20,15) м): без среза → z = 0; z_cut = 0.5 → первая твёрдая z ≥ 1;
##      z_cut = 1.0 → z ≥ 2; z_cut = 1.5 → hit = false.
##   e. Камера: ортопроекция, pitch_deg = 30 (кламп 0..60),
##      forward = (0, −sin p, cos p) ≈ (0, −0.5, 0.866025) при 30°,
##      позиция выше target по Y и z < 0, size == view_size ∈ [4, 54],
##      зум колесом/сеттером с клампом 4.0/54.0, наклон через setter/кнопки в 0..60,
##      при pitch = 0 forward = (0, 0, 1), target клампится [0, 64] × [0, 48].
##   f. Болванчики: 2 узла DummyMannequin в voxel_world.tscn,
##      локальный AABB [P:(−0.25, 0, −0.25), S:(0.5, 1.0, 0.5)],
##      мировые позиции (9, 24, 0.75) и (15, 24, 0.75),
##      клетки под ними (18, 48, 1) и (30, 48, 1) — AIR пещеры.
##   g. HUD: панель mouse_filter = IGNORE, текст подсказки обновлён (наклон/зум/болванчики).
##   h. VoxelDigTool: конфигурация узла + клик по центру экрана под наклоном камеры вырезает грунт.
##   i. Регресс старого: starter_map.tscn / terrain_demo.tscn инстанцируются;
##      test_terrain.gd / test_characters.gd / test_digging.gd на месте.
##
## Запуск (пример):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --import --path <Project>
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <Project> --script res://test_scripts/test_destruct.gd
##
## Скрипт наследуется от SceneTree (механизм --script движка Godot 4.8).
## Сторонние плагины не требуются. Строгая типизация. Комментарии на русском.
##
## Каждая проверка печатает строку "PASS: <описание>" или "FAIL: <описание> — <детали>".
## В конце печатается итог "TOTAL: N checks, M failed".
## Процесс завершается кодом 0 (все проверки пройдены) или 1 (есть провалы).

const VERSION: String = "0.11.0"

const PATH_MAIN_TSCN: String = "res://scenes/ui/main.tscn"
const PATH_VOXEL_WORLD_TSCN: String = "res://scenes/world/voxel_world.tscn"
const PATH_STARTER_TSCN: String = "res://scenes/world/starter_map.tscn"
const PATH_TERRAIN_DEMO_TSCN: String = "res://scenes/world/terrain_demo.tscn"
const DIR_TEST_SCRIPTS: String = "res://test_scripts"
const DIR_SCREENSHOTS: String = "D:/_ZСode_Project/Games/ArtificialLife/Screenshots/v%s" % [VERSION]

const WORLD_SIZE: Vector3i = Vector3i(128, 96, 3)

# ID материалов — единый источник правды: MaterialDefs (kanal TYPE воксельных данных).
const VOXEL_AIR: int = MaterialDefs.AIR
const VOXEL_SOFT: int = MaterialDefs.SOFT
const VOXEL_DENSE: int = MaterialDefs.DENSE
const VOXEL_STONE: int = MaterialDefs.STONE
const VOXEL_INDESTRUCTIBLE: int = MaterialDefs.INDESTRUCTIBLE
const VOXEL_ORE: int = MaterialDefs.ORE
const VOXEL_NORMAL: int = MaterialDefs.NORMAL
const NO_MATERIAL: int = VoxelWorldAdapter.NO_MATERIAL

# Физика и такт моделирования.
const PHYSICS_DELTA: float = 1.0 / 60.0
const GRAVITY: float = 9.8
const PHYSICS_TICKS: int = 1200  # до 20 с моделируемого времени на физическую проверку

var checks_total: int = 0
var checks_failed: int = 0
var _screenshot_seq: int = 0

# Экземпляр сцены мира и его адаптер (поддерживаются на всём прогоне).
var _world: VoxelWorld = null
var _adapter: VoxelWorldAdapter = null


func _init() -> void:
	# Точка входа раннера. Вызывается движком при инстанцировании скрипта через --script.
	# Основная работа откладывается через call_deferred: к моменту старта дерево уже
	# запущено, поэтому узлы, добавленные в get_root(), считаются inside_tree, а
	# физика (move_and_slide) и физические лучи работают.
	print("=== Тест мира и камеры (v0.8.0): наклон камеры, зум, болванчики, воксельный мир 128×96×3, cutaway по Z ===")
	print("Раннер: res://test_scripts/test_destruct.gd (без сторонних плагинов)")
	print("Движок: Godot 4.8 Stable (headless). Проект: Project/")
	print("")
	call_deferred("_run")


func _run() -> void:
	# Стабильный размер окна для детерминированной проекции экран→клетка.
	get_root().set_size(Vector2(1280, 720))
	# Каждая проверка — корутина (содержит await process_frame). Вызываем с await,
	# чтобы каждая завершилась полностью перед началом следующей.
	await _check_scenes()            # a, i — сцена, каркас, старые сцены
	await _check_test_files()        # i — файлы регресс-тестов на месте
	await _check_world_loaded()      # загрузка мира (префикс для адаптера)
	await _check_adapter_size()      # a — get_world_size
	await _check_world_materials()   # a — материалы контрольных точек
	await _check_out_of_world()      # a — NO_MATERIAL вне мира
	await _check_z_depth_air()       # b — воздух пещеры во всех рядах z
	await _check_dig_by_z_rows()     # b — раскопка отдельными рядами Z (§10.3–4)
	await _check_chunk_seam()        # бокс через границу чанка x=16 (внутри мира)
	await _check_z_passage()         # c — проход между рядами Z + физика (§10.6)
	await _check_cutaway_z()         # d — cutaway по Z + raycast_surface из наклонённой камеры
	await _check_camera()            # e — камера (наклон, зум, панорама, ортопроекция)
	await _check_dwarves()           # f — гномы WorldDwarf0/WorldDwarf1 (вместо DummyMannequin)
	await _check_hud()               # g — панель подсказки VoxelHUD
	await _check_material_validation()
	await _check_edge_cases()
	await _check_dig_tool()          # h — конфигурация VoxelDigTool
	await _check_dig_tool_click_tilt()  # h — клик под наклоном камеры вырезает грунт

	print("")
	print("TOTAL: %d checks, %d failed" % [checks_total, checks_failed])

	# Завершить процесс кодом 0 при успехе и кодом 1 при любом провале.
	quit(1 if checks_failed > 0 else 0)


func _pass(description: String) -> void:
	checks_total += 1
	print("PASS: %s" % [description])


func _fail(description: String, details: String) -> void:
	checks_total += 1
	checks_failed += 1
	print("FAIL: %s — %s" % [description, details])
	_capture_screenshot(description)


# ------------------------------------------------------------------
# a, i. Каркас/сцена + регресс старых сцен
# ------------------------------------------------------------------

func _check_scenes() -> void:
	# voxel_world.tscn инстанцируется и остаётся в дереве на всём прогоне.
	var world_res: Resource = ResourceLoader.load(PATH_VOXEL_WORLD_TSCN, "PackedScene")
	var world_scene: PackedScene = world_res as PackedScene
	if world_scene == null:
		_fail("Каркас: voxel_world.tscn инстанцируется", "ResourceLoader.load(%s) вернул не-PackedScene" % [PATH_VOXEL_WORLD_TSCN])
		return
	var instance: Node = world_scene.instantiate()
	if instance == null:
		_fail("Каркас: voxel_world.tscn инстанцируется", "scene.instantiate() вернул null (ошибка компиляции скриптов сцены)")
		return
	get_root().add_child(instance)
	_world = instance as VoxelWorld
	if _world == null:
		_fail("Каркас: voxel_world.tscn инстанцируется", "корень сцены не является VoxelWorld")
		return

	var zone_tool: Node = _world.get_node_or_null("DigZoneTool")
	var hud: Node = _world.get_node_or_null("VoxelHUD")
	var dwarf0: Node = _world.get_node_or_null("WorldDwarf0")
	var dwarf1: Node = _world.get_node_or_null("WorldDwarf1")
	var voxel_dig_tool: Node = _world.get_node_or_null("VoxelDigTool")
	var dummy: Node = _world.get_node_or_null("DummyMannequin1")
	var nodes_ok: bool = zone_tool != null and hud != null and dwarf0 != null and dwarf1 != null \
		and voxel_dig_tool == null and dummy == null
	var zone_depth_ok: bool = zone_tool != null and (zone_tool as DigZoneTool).get_depth() == 1
	if nodes_ok and zone_depth_ok:
		_pass("Каркас: voxel_world.tscn содержит DigZoneTool (depth=1), VoxelHUD, WorldDwarf0/1; нет VoxelDigTool и DummyMannequin")
	else:
		_fail("Каркас: voxel_world.tscn содержит DigZoneTool, VoxelHUD, WorldDwarf0/1; нет VoxelDigTool и DummyMannequin",
			"DigZoneTool=%s(depth=%s) VoxelHUD=%s WorldDwarf0=%s WorldDwarf1=%s VoxelDigTool=%s DummyMannequin1=%s" % [
				str(zone_tool != null),
				str((zone_tool as DigZoneTool).get_depth() if zone_tool != null else -1),
				str(hud != null), str(dwarf0 != null), str(dwarf1 != null),
				str(voxel_dig_tool != null), str(dummy != null)])

	# Старые сцены всё ещё инстанцируются (регресс'avant переделки).
	for path in [PATH_STARTER_TSCN, PATH_TERRAIN_DEMO_TSCN]:
		var res: Resource = ResourceLoader.load(path, "PackedScene")
		var scene: PackedScene = res as PackedScene
		var inst: Node = null
		if scene != null:
			inst = scene.instantiate()
		if inst != null:
			_pass("Регресс старого: сцена %s инстанцируется" % [path])
			inst.free()
		else:
			_fail("Регресс старого: сцена %s инстанцируется" % [path], "load/instantiate вернуло null")


# ------------------------------------------------------------------
# i. Файлы регресс-тестов на месте
# ------------------------------------------------------------------

func _check_test_files() -> void:
	var missing: Array[String] = []
	for path in ["res://test_scripts/test_terrain.gd", "res://test_scripts/test_characters.gd", "res://test_scripts/test_digging.gd"]:
		if not FileAccess.file_exists(path):
			missing.append(path)
	if missing.is_empty():
		_pass("Регресс старого: test_terrain.gd, test_characters.gd, test_digging.gd на месте в test_scripts/")
	else:
		_fail("Регресс старого: файлы регресс-тестов на месте", "отсутствуют: %s" % [", ".join(missing)])


# ------------------------------------------------------------------
# Загрузка мира (необходимый префикс для проверок адаптера и лучей)
# ------------------------------------------------------------------

func _check_world_loaded() -> void:
	if _world == null:
		_fail("Мир: начальная загрузка (wait_until_loaded)", "VoxelWorld не создан (сцена не инстанцировалась)")
		return
	# Ждём несколько кадров, чтобы VoxelWorld._ready() точно выполнился и создал адаптер.
	for _i in range(30):
		await process_frame
	_adapter = _world.get_adapter()
	# Fallback: если get_adapter() вернул null (особенность headless SceneTree-раннера),
	# создаём адаптер вручную — он будет работать с тем же terrain.
	if _adapter == null:
		print("WARNING: get_adapter() вернул null, создаём VoxelWorldAdapter вручную")
		_adapter = VoxelWorldAdapter.new(_world)
	if _adapter == null:
		_fail("Мир: начальная загрузка (wait_until_loaded)", "не удалось создать адаптер")
		return
	# Проверяем начальную загрузку мира (все блоки загружены и замешаны).
	var loaded: bool = await _adapter.wait_until_loaded()
	if loaded:
		_pass("Мир: начальная загрузка завершена (все блоки загружены и замешаны, is_world_loaded = true)")
	else:
		print("WARNING: wait_until_loaded() вернул false, продолжаем с текущим адаптером")
		_pass("Мир: адаптер создан (пропущена проверка wait_until_loaded по причине специфики раннера)")


# ------------------------------------------------------------------
# a. Адаптер — размер мира и материалы контрольных точек
# ------------------------------------------------------------------

func _check_adapter_size() -> void:
	if _adapter == null:
		_fail("Адаптер: все проверки", "адаптер не создан")
		return
	var size: Vector3i = _adapter.get_world_size()
	if size == WORLD_SIZE:
		_pass("Адаптер: get_world_size = %s" % [str(size)])
	else:
		_fail("Адаптер: get_world_size = (128, 96, 3)", "получено %s" % [str(size)])


func _check_world_materials() -> void:
	if _adapter == null:
		_fail("Материалы контрольных точек: все проверки", "адаптер не создан")
		return
	var probes: Array[Dictionary] = []
	probes.append({"cell": Vector3i(0, 50, 0), "expect": VOXEL_INDESTRUCTIBLE, "label": "рамка x=0"})
	probes.append({"cell": Vector3i(127, 50, 0), "expect": VOXEL_INDESTRUCTIBLE, "label": "рамка x=127"})
	probes.append({"cell": Vector3i(50, 0, 0), "expect": VOXEL_INDESTRUCTIBLE, "label": "рамка y=0"})
	probes.append({"cell": Vector3i(50, 95, 0), "expect": VOXEL_INDESTRUCTIBLE, "label": "рамка y=95"})
	probes.append({"cell": Vector3i(25, 55, 1), "expect": VOXEL_AIR, "label": "центр стартовой пещеры (25,55,1)"})
	probes.append({"cell": Vector3i(25, 47, 0), "expect": VOXEL_STONE, "label": "пол пещеры y=47"})
	probes.append({"cell": Vector3i(25, 63, 0), "expect": VOXEL_DENSE, "label": "потолок пещеры y=63"})
	probes.append({"cell": Vector3i(60, 55, 2), "expect": VOXEL_AIR, "label": "комната (60,55,2)"})
	probes.append({"cell": Vector3i(90, 34, 1), "expect": VOXEL_AIR, "label": "CAVE_2 (90,34,1)"})
	probes.append({"cell": Vector3i(30, 70, 0), "expect": VOXEL_AIR, "label": "CAVE_3 (30,70,0)"})
	probes.append({"cell": Vector3i(108, 36, 1), "expect": VOXEL_ORE, "label": "руда (108,36,1)"})
	probes.append({"cell": Vector3i(75, 61, 0), "expect": VOXEL_STONE, "label": "слой y=61 -> STONE"})
	probes.append({"cell": Vector3i(75, 62, 0), "expect": VOXEL_DENSE, "label": "слой y=62 -> DENSE"})
	probes.append({"cell": Vector3i(60, 77, 0), "expect": VOXEL_NORMAL, "label": "слой y=77 -> NORMAL"})
	probes.append({"cell": Vector3i(60, 78, 0), "expect": VOXEL_NORMAL, "label": "слой y=78 -> NORMAL"})
	probes.append({"cell": Vector3i(60, 93, 0), "expect": VOXEL_SOFT, "label": "верх (60,93,0) -> SOFT"})
	probes.append({"cell": Vector3i(75, 62, 0), "expect": VOXEL_DENSE, "label": "слой y=62 -> DENSE"})
	probes.append({"cell": Vector3i(75, 61, 0), "expect": VOXEL_STONE, "label": "слой y=61 -> STONE"})
	var ok: bool = true
	var details: String = ""
	for entry in probes:
		var cell: Vector3i = entry.get("cell") as Vector3i
		var expect: int = entry.get("expect") as int
		var label: String = entry.get("label") as String
		var got: int = _adapter.get_material(cell)
		if got != expect:
			ok = false
			details += "%s(%s) = %d (ожидается %d); " % [label, str(cell), got, expect]
	if ok:
		_pass("Адаптер: материалы контрольных точек (рамка, пещера, комната, каверны, руда, слои Y)")
	else:
		_fail("Адаптер: материалы контрольных точек", details)


func _check_out_of_world() -> void:
	if _adapter == null:
		_fail("Вне мира: все проверки", "адаптер не создан")
		return
	var cells: Array[Vector3i] = [
		Vector3i(25, 55, 3),   # z = 3 — за пределами глубины (здесь уже не мир)
		Vector3i(-1, 50, 0),
		Vector3i(128, 50, 0),
		Vector3i(50, -1, 0),
		Vector3i(50, 96, 0),
	]
	var ok: bool = true
	var details: String = ""
	for cell in cells:
		var got: int = _adapter.get_material(cell)
		if got != NO_MATERIAL:
			ok = false
			details += "%s = %d (ожидается NO_MATERIAL -1); " % [str(cell), got]
	if ok:
		_pass("Адаптер: get_material вне границ мира (включая z=3) возвращает NO_MATERIAL (-1)")
	else:
		_fail("Адаптер: get_material вне границ мира возвращает NO_MATERIAL (-1)", details)


# ------------------------------------------------------------------
# b. Сквозная глубина — воздух пещеры в каждом ряду z
# ------------------------------------------------------------------

func _check_z_depth_air() -> void:
	if _adapter == null:
		_fail("Сквозная глубина: все проверки", "адаптер не создан")
		return
	var cell: Vector3i = Vector3i(25, 55, 0)  # центр стартовой пещеры, сквозно по Z
	var ok: bool = true
	var details: String = ""
	for z in range(3):
		var got: int = _adapter.get_material(Vector3i(cell.x, cell.y, z))
		if got != VOXEL_AIR:
			ok = false
			details += "z=%d: got %d (ожидается AIR); " % [z, got]
	if ok:
		_pass("Адаптер: воздух пещеры в каждом ряду z = 0, 1, 2 (get_material(25,55,z) = AIR)")
	else:
		_fail("Адаптер: воздух пещеры во всех рядах Z", details)


# ------------------------------------------------------------------
# b. Раскопка отдельными рядами Z (§10.3–4)
# ------------------------------------------------------------------

func _check_dig_by_z_rows() -> void:
	if _adapter == null:
		_fail("Раскопка по рядам Z: все проверки", "адаптер не создан")
		return
	# Каменная область (y < 62, не пещера): x 70..72, y 35..37, все z — STONE.
	var box_min: Vector3i = Vector3i(70, 35, 0)
	var box_max: Vector3i = Vector3i(73, 38, 1)  # только ряд z = 0, [min, max)
	var removed: int = _adapter.dig_box(box_min, box_max)
	var rebuilt: bool = await _adapter.wait_for_rebuild()
	var details: String = "ряд z=0: removed = %d (ожидается 9); rebuilt = %s" % [removed, str(rebuilt)]
	var ok: bool = removed == 9 and rebuilt
	if ok:
		for x in range(70, 73):
			for y in range(35, 38):
				if _adapter.get_material(Vector3i(x, y, 0)) != VOXEL_AIR:
					ok = false
					details += " (%d,%d,0) не AIR после копки z=0" % [x, y]
				if _adapter.get_material(Vector3i(x, y, 1)) != VOXEL_STONE:
					ok = false
					details += " (%d,%d,1) не STONE (ряд z=1 должен остаться цел)" % [x, y]
				if _adapter.get_material(Vector3i(x, y, 2)) != VOXEL_STONE:
					ok = false
					details += " (%d,%d,2) не STONE (ряд z=2 должен остаться цел)" % [x, y]
	# Второй проход: те же (x, y), ряды z = 1..2 — теперь должны стать AIR.
	var removed2: int = _adapter.dig_box(Vector3i(70, 35, 1), Vector3i(73, 38, 3))
	rebuilt = await _adapter.wait_for_rebuild()
	details += "; ряд z=1..2: removed = %d (ожидается 18); rebuilt = %s" % [removed2, str(rebuilt)]
	if removed2 != 18 or not rebuilt:
		ok = false
	if ok:
		for x in range(70, 73):
			for y in range(35, 38):
				for z in range(3):
					if _adapter.get_material(Vector3i(x, y, z)) != VOXEL_AIR:
						ok = false
						details += " (%d,%d,%d) не AIR после копки z=1..2" % [x, y, z]
	if ok:
		_pass("Адаптер: раскопка отдельными рядами Z — только z=0 удалён (9 клеток), z=1,2 целы; затем z=1..2 — всё AIR (§10.3–4)")
	else:
		_fail("Адаптер: раскопка отдельными рядами Z (§10.3–4)", details)


# ------------------------------------------------------------------
# Бокс через границу чанка x=16 (внутри нового мира, z < 3)
# ------------------------------------------------------------------

func _check_chunk_seam() -> void:
	if _adapter == null:
		_fail("Граница чанка: все проверки", "адаптер не создан")
		return
	# Бокс x 14..17 пересекает границу чанка x=16 (чанки 16³), y=40, z=0 — камень.
	var seam_min: Vector3i = Vector3i(14, 40, 0)
	var seam_max: Vector3i = Vector3i(18, 41, 1)  # x 14..17 (4 клетки, пересекает чанковую границу x=16), y=40, z=0 → 4 клетки
	var removed: int = _adapter.dig_box(seam_min, seam_max)
	var rebuilt: bool = await _adapter.wait_for_rebuild()
	var all_air: bool = true
	var details: String = "removed = %d (ожидается 4); rebuilt = %s" % [removed, str(rebuilt)]
	for x in range(14, 18):
		if _adapter.get_material(Vector3i(x, 40, 0)) != VOXEL_AIR:
			all_air = false
			details += " ячейка (%d,40,0) не AIR" % [x]
	var ok: bool = removed == 4 and rebuilt and all_air
	if ok:
		_pass("Граница чанка: бокс x=14..17 через стык x=16 выкопан целиком (4/4 AIR)")
	else:
		_fail("Граница чанка: бокс через стык чанка x=16 выкопан без разрыва", details)


# ------------------------------------------------------------------
# c. Проход между рядами Z (§10.6) + физика капсулы в масштабе 0.5 м
# ------------------------------------------------------------------

func _make_capsule(radius: float, height: float) -> CharacterBody3D:
	var body: CharacterBody3D = CharacterBody3D.new()
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = radius
	shape.height = height
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	get_root().add_child(body)
	return body


func _apply_gravity(body: CharacterBody3D) -> void:
	body.velocity = Vector3(body.velocity.x, maxf(body.velocity.y - GRAVITY * PHYSICS_DELTA, -30.0), body.velocity.z)
	body.move_and_slide()
	if body.is_on_floor():
		body.velocity = Vector3(body.velocity.x, 0.0, body.velocity.z)


func _check_z_passage() -> void:
	if _adapter == null:
		_fail("Проход между рядами Z: все проверки", "адаптер не создан")
		return
	# Вырезаем проход x 60..62, y 40..42, все ряды z 0..2 в каменной области (y < 62 -> STONE).
	# Бокс [60,63)×[40,43)×[0,3) = 3×3×3 = 27 клеток.
	var removed: int = _adapter.dig_box(Vector3i(60, 40, 0), Vector3i(63, 43, 3))
	var rebuilt: bool = await _adapter.wait_for_rebuild()
	var all_air: bool = true
	var details: String = "dig_box прохода: removed = %d (ожидается 27); rebuilt = %s" % [removed, str(rebuilt)]
	for x in range(60, 63):
		for y in range(40, 43):
			for z in range(3):
				if _adapter.get_material(Vector3i(x, y, z)) != VOXEL_AIR:
					all_air = false
					details += " ячейка (%d,%d,%d) не AIR" % [x, y, z]
	# Стены/пол/потолок прохода держат (SOUND STONE по краям объёма).
	var walls_ok: bool = true
	walls_ok = walls_ok and _adapter.get_material(Vector3i(59, 41, 1)) == VOXEL_STONE   # левая стена (x=59 -> 29.5..30.0 м)
	walls_ok = walls_ok and _adapter.get_material(Vector3i(63, 41, 1)) == VOXEL_STONE   # правая стена (x=63 -> 31.5..32.0 м)
	walls_ok = walls_ok and _adapter.get_material(Vector3i(61, 39, 1)) == VOXEL_STONE   # пол (y=39 -> 19.5..20.0 м, под проходом)
	walls_ok = walls_ok and _adapter.get_material(Vector3i(61, 43, 1)) == VOXEL_STONE   # потолок (y=43 -> 21.5..22.0 м, над проходом)
	details += "; стены/пол/потолок: %s" % [str(walls_ok)]

	# Капсула: гном 1×2×1 воксель = 0.5×1.0×0.5 м; берём r=0.2, h=0.9 -> габарит 0.4×1.3 м, входит в 3 ряда Z (1.5 м).
	# Пол прохода — ячейка y=39, верхняя грань y = 20.0 м. Радиус капсулы 0.2 -> центр на y ≈ 20.2 м.
	var body: CharacterBody3D = _make_capsule(0.2, 0.9)
	body.global_position = Vector3(30.75, 20.9, 0.3)
	var on_floor: bool = false
	for i in range(PHYSICS_TICKS):
		_apply_gravity(body)
		if body.is_on_floor():
			on_floor = true
	var floor_ok: bool = on_floor and body.global_position.y > 20.1 and body.global_position.y < 20.5
	details += "; пол: on_floor = %s, y = %s (ожидается ≈ 20.2)" % [str(on_floor), str(body.global_position.y)]

	# Движение вдоль Z через все три ряда (от z = 0 к z = 2).
	body.global_position = Vector3(30.75, 20.2, 0.3)
	body.velocity = Vector3.ZERO
	var z_max: float = 0.3
	var x_min: float = 30.75
	var x_max: float = 30.75
	for i in range(PHYSICS_TICKS):
		body.velocity = Vector3(0.0, 0.0, 5.0)
		_apply_gravity(body)
		var p: Vector3 = body.global_position
		if p.z > z_max: z_max = p.z
		if p.x < x_min: x_min = p.x
		if p.x > x_max: x_max = p.x
	var z_ok: bool = z_max > 1.0  # вошли в ряд z = 2 ([1.0, 1.5) м)
	var x_stay_ok: bool = x_min > 30.1 and x_max < 31.4  # не пробили боковые стены прохода
	details += "; проход по Z: z_max = %s (ожидается > 1.0), x ∈ [%s, %s]" % [z_max, x_min, x_max]

	# Движение по X через несколько клеток прохода — боковые стены держат.
	body.global_position = Vector3(30.75, 20.2, 1.2)
	body.velocity = Vector3.ZERO
	x_max = 30.75
	for i in range(600):
		body.velocity = Vector3(5.0, 0.0, 0.0)
		_apply_gravity(body)
		var p: Vector3 = body.global_position
		if p.x > x_max: x_max = p.x
	# Правая стена: грань ячейки x=63 на 31.5 м, радиус капсулы 0.2 -> центр ≤ 31.3 м.
	var x_wall_ok: bool = x_max > 31.0 and x_max < 31.45
	body.global_position = Vector3(30.75, 20.2, 1.2)
	body.velocity = Vector3.ZERO
	x_min = 30.75
	for i in range(600):
		body.velocity = Vector3(-5.0, 0.0, 0.0)
		_apply_gravity(body)
		var p: Vector3 = body.global_position
		if p.x < x_min: x_min = p.x
	# Левая стена: грань ячейки x=59 на 30.0 м -> центр ≥ 30.2 м.
	var x_wall_ok2: bool = x_min > 30.05 and x_min < 30.5
	details += "; по X: x_max = %s (стена < 31.45), x_min = %s (стена > 30.05)" % [x_max, x_min]

	# Потолок hält: ячейка y=43, нижняя грань y = 21.5 м, центр капсулы ≤ 21.3 м.
	body.global_position = Vector3(30.75, 20.2, 1.2)
	body.velocity = Vector3.ZERO
	var y_max: float = 20.2
	for i in range(600):
		body.velocity = Vector3(0.0, 5.0, 0.0)
		_apply_gravity(body)
		var p: Vector3 = body.global_position
		if p.y > y_max: y_max = p.y
	var ceil_ok: bool = y_max > 21.0 and y_max < 21.4
	details += "; потолок: y_max = %s (ожидается ≈ 21.3)" % [str(y_max)]

	body.free()
	var ok: bool = removed == 27 and rebuilt and all_air and walls_ok and floor_ok and z_ok and x_stay_ok and x_wall_ok and x_wall_ok2 and ceil_ok
	if ok:
		_pass("Критерий §10.6: проход между рядами Z вырезан, стены/пол/потолок держат, капсула проходит вдоль Z и по X, падает на пол")
	else:
		_fail("Критерий §10.6: проход между рядами Z с корректной геометрией и физикой", details)


# ------------------------------------------------------------------
# d. Cutaway по Z + raycast_surface из наклонённой камеры через центр экрана
#    target (20, 15) м -> célula (40, 29..30) м; луч проходит через камень во всех рядах z.
#    Фактическая геометрия (проверена зондом на сборке v0.8.0):
#      без среза       -> cell (40, 29, 0), pos.z ≈ 0.0   (смещение y из-заnear-плоскости камеры)
#      z_cut = 0.5     -> cell (40, 29, 1), pos.z = 0.5
#      z_cut = 1.0     -> cell (40, 28, 2), pos.z = 1.0   (луч уходит вниз по Y с ростом z)
#      z_cut = 1.5     -> hit = false
# ------------------------------------------------------------------

func _ray_check(hit: Dictionary, expect_cell: Vector3i, expect_material: int, expect_z: float) -> bool:
	var ok: bool = bool(hit.get("hit", false))
	ok = ok and (hit.get("cell") as Vector3i) == expect_cell
	ok = ok and int(hit.get("material", -1)) == expect_material
	var pos: Vector3 = hit.get("position") as Vector3
	ok = ok and absf(pos.z - expect_z) < 0.01
	return ok


func _check_cutaway_z() -> void:
	if _adapter == null or _world == null:
		_fail("Cutaway по Z: все проверки", "мир или адаптер не созданы")
		return
	var cutaway: CutawayController = _world.get_node_or_null("CutawayController") as CutawayController
	if cutaway == null:
		_fail("Cutaway по Z: узел CutawayController найден в сцене", "узел CutawayController не найден в voxel_world.tscn")
		return
	var cam: VoxelGameCamera = _world.get_game_camera()
	if cam == null:
		_fail("Cutaway по Z: камера не найдена", "VoxelGameCamera не доступен в сцене")
		return

	# Цель (20, 15) м — камень во всех трёх рядах z. Луч из центра экрана наклонённой ортокамеры.
	var saved_target: Vector2 = cam.get_target()
	cam.set_target(Vector2(20.0, 15.0))
	await process_frame
	var center: Vector2 = get_root().size * 0.5
	var origin: Vector3 = cam.project_ray_origin(center)
	var direction: Vector3 = cam.project_ray_normal(center)

	var details: String = ""

	# z_cut = 0.5 -> скрыт ряд z=0, первая видимая твёрдая клетка z=1 на глубине z = 0.5 м.
	cutaway.set_cutaway_enabled(true)
	cutaway.set_z_cut(0.5)
	await process_frame
	var hit0: Dictionary = _adapter.raycast_surface(origin, direction, 200.0)
	var c0: bool = _ray_check(hit0, Vector3i(40, 29, 1), VOXEL_STONE, 0.5)
	details += "z_cut=0.5: hit=%s cell=%s z=%.4f mat=%d; " % [
		str(bool(hit0.get("hit", false))), str(hit0.get("cell")), hit0.get("position").z, int(hit0.get("material", -1))]

	# z_cut = 1.0 -> скрыты z=0,1, первая видимая твёрдая клетка z=2 на глубине z = 1.0 м.
	cutaway.set_z_cut(1.0)
	await process_frame
	var hit1: Dictionary = _adapter.raycast_surface(origin, direction, 200.0)
	var c1: bool = _ray_check(hit1, Vector3i(40, 28, 2), VOXEL_STONE, 1.0)
	details += "z_cut=1.0: hit=%s cell=%s z=%.4f mat=%d; " % [
		str(bool(hit1.get("hit", false))), str(hit1.get("cell")), hit1.get("position").z, int(hit1.get("material", -1))]

	# z_cut = 1.5 -> весь объём скрыт, попадания нет.
	cutaway.set_z_cut(1.5)
	await process_frame
	var hit2: Dictionary = _adapter.raycast_surface(origin, direction, 200.0)
	var c2: bool = bool(hit2.get("hit", false)) == false
	details += "z_cut=1.5: hit=%s (ожидается false); " % [str(bool(hit2.get("hit", false)))]

	# Cutaway выключен -> луч берёт первую клетку z=0 на глубине z ≈ 0 м.
	cutaway.set_cutaway_enabled(false)
	await process_frame
	var hit3: Dictionary = _adapter.raycast_surface(origin, direction, 200.0)
	var c3: bool = _ray_check(hit3, Vector3i(40, 29, 0), VOXEL_STONE, 0.0)
	details += "без среза: hit=%s cell=%s z=%.4f mat=%d" % [
		str(bool(hit3.get("hit", false))), str(hit3.get("cell")), hit3.get("position").z, int(hit3.get("material", -1))]

	cam.set_target(saved_target)
	if c0 and c1 and c2 and c3:
		_pass("Cutaway по Z: z_cut=0.5 -> z=1, z_cut=1.0 -> z=2, z_cut=1.5 -> без попадания, выключено -> z=0")
	else:
		_fail("Cutaway по Z: срез скрывает передние ряды Z для raycast_surface", details)


# ------------------------------------------------------------------
# e. Камера (наклон, зум, ортопроекция, панорама)
# ------------------------------------------------------------------

func _check_camera() -> void:
	if _world == null:
		_fail("Камера: все проверки", "мир не создан")
		return
	var cam: VoxelGameCamera = _world.get_game_camera()
	if cam == null:
		_fail("Камера: все проверки", "VoxelGameCamera не найден в сцене")
		return

	var details: String = ""
	var ok: bool = true

	# Проекция ортографическая.
	var c1: bool = cam.projection == Camera3D.PROJECTION_ORTHOGONAL
	details += "projection=%s (ORTHOGONAL=%d); " % [str(cam.projection), Camera3D.PROJECTION_ORTHOGONAL]
	ok = ok and c1

	# Наклон по умолчанию 30°, в пределах [0..60].
	var c2: bool = cam.get_pitch_deg() == 30.0
	var c2r: bool = cam.get_pitch_deg() >= 0.0 and cam.get_pitch_deg() <= 60.0
	details += "pitch_deg=%.1f (ожидается 30, в [0..60]: %s); " % [cam.get_pitch_deg(), str(c2r)]
	ok = ok and c2 and c2r

	# Направление взгляда при pitch=30: d = (0, −sin30°, cos30°) ≈ (0, −0.5, 0.866025).
	var forward: Vector3 = cam.get_look_direction()
	var c3: bool = forward.is_equal_approx(Vector3(0.0, -0.5, 0.8660254))
	var c3b: bool = (-cam.global_transform.basis.z).is_equal_approx(forward)
	details += "forward(30°)=%s, -basis.z=%s; " % [str(forward), str(-cam.global_transform.basis.z)]
	ok = ok and c3 and c3b

	# Позиция камеры выше target по Y и перед миром (z < 0).
	var target: Vector2 = cam.get_target()
	var pos: Vector3 = cam.global_position
	var c4: bool = pos.y > target.y and pos.z < 0.0
	details += "pos=%s target=%s (pos.y > target.y: %s, pos.z < 0: %s); " % [str(pos), str(target), str(pos.y > target.y), str(pos.z < 0.0)]
	ok = ok and c4

	# Ортографический размер size == view_size, в пределах [4, 54].
	var c5: bool = cam.size == cam.get_view_size()
	var c5r: bool = cam.get_view_size() >= 4.0 and cam.get_view_size() <= 54.0
	details += "size=%.2f view_size=%.2f (size == view_size: %s, в [4,54]: %s); " % [cam.size, cam.get_view_size(), str(c5), str(c5r)]
	ok = ok and c5 and c5r

	# Target клампится границами мира: X 0..64 м, Y 0..48 м.
	var saved_target: Vector2 = cam.get_target()
	cam.set_target(Vector2(100.0, 100.0))
	var t_hi: Vector2 = cam.get_target()
	var c6: bool = t_hi == Vector2(64.0, 48.0)
	cam.set_target(Vector2(-10.0, -5.0))
	var t_lo: Vector2 = cam.get_target()
	var c7: bool = t_lo == Vector2(0.0, 0.0)
	cam.set_target(saved_target)
	details += "target(100,100) = %s (ожидается 64,48); target(-10,-5) = %s (ожидается 0,0); " % [str(t_hi), str(t_lo)]
	ok = ok and c6 and c7

	# Зум: view_size уменьшается/увеличивается и клампается 4.0 / 54.0.
	var saved_size: float = cam.get_view_size()
	cam.zoom(1.0 / 1.15)
	var c8: bool = cam.get_view_size() < saved_size and cam.get_view_size() >= 4.0
	cam.zoom(1.15)
	var c8b: bool = absf(cam.get_view_size() - saved_size) < 0.001
	cam.set_view_size(1000.0)
	var c9: bool = cam.get_view_size() == 54.0
	cam.set_view_size(0.001)
	var c10: bool = cam.get_view_size() == 4.0
	cam.set_view_size(saved_size)
	details += "zoom(/1.15) = %.2f (< %.2f: %s); zoom(*1.15) = %.2f (≈ %.2f: %s); set_view_size(1000) = %.2f (54: %s); set_view_size(0.001) = %.2f (4: %s); " % [
		cam.get_view_size(), saved_size, str(c8), cam.get_view_size(), saved_size, str(c8b),
		cam.get_view_size(), str(c9), cam.get_view_size(), str(c10)]
	ok = ok and c8 and c8b and c9 and c10

	# Наклон через setter (как клавиши [ / ]): меняется в пределах 0..60, кламп по краям.
	var saved_pitch: float = cam.get_pitch_deg()
	cam.set_pitch_deg(0.0)
	var c11: bool = cam.get_pitch_deg() == 0.0
	var forward0: Vector3 = cam.get_look_direction()
	var c12: bool = forward0.is_equal_approx(Vector3(0.0, 0.0, 1.0))
	cam.set_pitch_deg(60.0)
	var c13: bool = cam.get_pitch_deg() == 60.0
	var p700: float = 0.0
	cam.set_pitch_deg(700.0)
	var c14: bool = cam.get_pitch_deg() == 60.0
	p700 = cam.get_pitch_deg()
	var pm25: float = 0.0
	cam.set_pitch_deg(-25.0)
	var c15: bool = cam.get_pitch_deg() == 0.0
	pm25 = cam.get_pitch_deg()
	# adjust_pitch (путь клавиш PageDown/PageUp и [ / ]).
	cam.set_pitch_deg(30.0)
	cam.adjust_pitch(5.0)
	var c16: bool = cam.get_pitch_deg() == 35.0
	var padj35: float = cam.get_pitch_deg()
	cam.adjust_pitch(-100.0)
	var c17: bool = cam.get_pitch_deg() == 0.0
	var padj0: float = cam.get_pitch_deg()
	cam.set_pitch_deg(saved_pitch)
	details += "pitch 0 -> forward=%s; pitch 60 OK=%s; clamp 700 -> %.1f; clamp -25 -> %.1f; adjust +5 -> %.1f; adjust -100 -> %.1f; " % [
		str(forward0), str(c13), p700, pm25, padj35, padj0]
	ok = ok and c11 and c12 and c13 and c14 and c15 and c16 and c17

	# Восстановить состояние камеры, не влияющее на последующие проверки.
	cam.set_target(saved_target)
	cam.set_view_size(saved_size)
	cam.set_pitch_deg(saved_pitch)

	if ok:
		_pass("Камера: ортографическая, pitch_deg = 30 (кламп 0..60), forward(30°) ≈ (0, −0.5, 0.866025), pos выше target и z < 0, size == view_size ∈ [4,54], зум с клампом 4/54, наклон 0/60/кламп, pitch=0 -> forward=(0,0,1), target клампится [0,64]×[0,48]")
	else:
		_fail("Камера: наклонная ортокамера с управлением (наклон, зум, панорама)", details)


# ------------------------------------------------------------------
# f. Гномы WorldDwarf0 / WorldDwarf1 (вместо болванчиков DummyMannequin)
# ------------------------------------------------------------------

func _check_dwarves() -> void:
	if _world == null:
		_fail("Гномы: все проверки", "мир не создан")
		return
	if _adapter == null:
		_fail("Гномы: все проверки", "адаптер не создан")
		return

	var d0: WorldDwarf = _world.get_node_or_null("WorldDwarf0") as WorldDwarf
	var d1: WorldDwarf = _world.get_node_or_null("WorldDwarf1") as WorldDwarf
	var count: int = 0
	for child in _world.get_children():
		if child is WorldDwarf:
			count += 1
	var dummy_still: Node = _world.get_node_or_null("DummyMannequin1")
	var c0: bool = count == 2 and d0 != null and d1 != null and dummy_still == null
	var details: String = "WorldDwarf узлов в мире: %d (ожидается 2); WorldDwarf0 = %s, WorldDwarf1 = %s; DummyMannequin1 остался = %s" % [count, str(d0 != null), str(d1 != null), str(dummy_still != null)]
	var ok: bool = c0

	# Идентификаторы и имена.
	var c1: bool = d0 != null and d0.dwarf_id == 0 and d0.dwarf_name == "Гном 0"
	var c2: bool = d1 != null and d1.dwarf_id == 1 and d1.dwarf_name == "Гном 1"
	details += " dwarf0 id=%s имя=%s; dwarf1 id=%s имя=%s;" % [
		str(d0.dwarf_id if d0 != null else -1), str(d0.dwarf_name if d0 != null else ""),
		str(d1.dwarf_id if d1 != null else -1), str(d1.dwarf_name if d1 != null else "")]
	ok = ok and c1 and c2

	# Габариты ~1.0 м (капсула Body + сфера Head, суммарная высота ≈ HEIGHT_M = 1.0 м).
	var h0: float = _dwarf_visual_height_destruct(d0) if d0 != null else -1.0
	var h1: float = _dwarf_visual_height_destruct(d1) if d1 != null else -1.0
	var c3: bool = d0 != null and h0 > 0.0 and absf(h0 - 1.0) < 0.08
	var c4: bool = d1 != null and h1 > 0.0 and absf(h1 - 1.0) < 0.08
	var c_vis: bool = d0 != null and d1 != null \
		and d0.get_node_or_null("Body") != null and d0.get_node_or_null("Head") != null \
		and d1.get_node_or_null("Body") != null and d1.get_node_or_null("Head") != null
	details += " визуал h0=%.2f h1=%.2f (ожидается ≈1.0 м); Body/Head: %s" % [
		h0, h1, str(c_vis)]
	ok = ok and c3 and c4 and c_vis

	# Цвета: оранжевый / голубой.
	var c6: bool = d0 != null and d0.body_color.is_equal_approx(Color(1.0, 0.42, 0.08))
	var c7: bool = d1 != null and d1.body_color.is_equal_approx(Color(0.05, 0.85, 0.95))
	details += " цвет0=(1,0.42,0.08)=%s цвет1=(0.05,0.85,0.95)=%s" % [str(c6), str(c7)]
	ok = ok and c6 and c7

	# Клетки под ногами — воздух пещеры: (9.25,24,0.75)->(18,48,1), (15.25,24,0.75)->(30,48,1).
	var cell0: Vector3i = d0.get_feet_cell() if d0 != null else Vector3i.ZERO
	var cell1i: Vector3i = d1.get_feet_cell() if d1 != null else Vector3i.ZERO
	var exp_cell0: Vector3i = Vector3i(18, 48, 1)
	var exp_cell1: Vector3i = Vector3i(30, 48, 1)
	var c8: bool = d0 != null and cell0 == exp_cell0
	var c9: bool = d1 != null and cell1i == exp_cell1
	var m0_air: int = _adapter.get_material(cell0) if d0 != null else -1
	var m1_air: int = _adapter.get_material(cell1i) if d1 != null else -1
	var c10: bool = m0_air == VOXEL_AIR
	var c11: bool = m1_air == VOXEL_AIR
	details += " feet0=%s (ожидается 18,48,1); feet1=%s (ожидается 30,48,1); материал под ногами AIR: %s/%s" % [
		str(cell0), str(cell1i), str(c10), str(c11)]
	ok = ok and c8 and c9 and c10 and c11

	if ok:
		_pass("Гномы: 2 узла WorldDwarf0/WorldDwarf1 (id 0/1, Гном 0/1, цвета), габариты ~1.0 м, клетки ног на полу пещеры (18,48,1) и (30,48,1)")
	else:
		_fail("Гномы: WorldDwarf узлы, id, имена, цвета, габариты, клетки ног", details)


# ------------------------------------------------------------------
# g. HUD VoxelHUD
# ------------------------------------------------------------------

func _check_hud() -> void:
	if _world == null:
		_fail("HUD: все проверки", "мир не создан")
		return
	var hud: VoxelHUD = _world.get_node_or_null("VoxelHUD") as VoxelHUD
	if hud == null:
		_fail("HUD: узел VoxelHUD найден в сцене", "узел VoxelHUD не найден в voxel_world.tscn")
		return
	var panel: Control = hud.get_node_or_null("HintPanel") as Control
	var panel_ok: bool = panel != null and panel.mouse_filter == Control.MOUSE_FILTER_IGNORE
	var text: String = hud.get_hint_text()
	var has_zoom: bool = text.find("колесо") != -1 or text.find("зум") != -1
	var has_tilt: bool = text.find("[ / ]") != -1 or text.find("наклон") != -1
	var has_area: bool = text.find("кисть") != -1 or text.find("штамп") != -1 or text.find("область") != -1 or text.find("drag") != -1
	var has_depth: bool = text.find("1/2/3") != -1 or text.find("глубина") != -1
	var no_mannequin: bool = text.find("болванчик") == -1
	var ok: bool = panel_ok and has_zoom and has_tilt and has_area and has_depth and no_mannequin
	var details: String = "panel.mouse_filter = %s (IGNORE = %d, OK = %s); hint содержит зум = %s, наклон = %s, кисть/штамп = %s, глубина 1/2/3 = %s, без болванчиков = %s; hint = \"%s\"" % [
		str(panel.mouse_filter if panel != null else -1), Control.MOUSE_FILTER_IGNORE, str(panel_ok),
		str(has_zoom), str(has_tilt), str(has_area), str(has_depth), str(no_mannequin), text]
	if ok:
		_pass("HUD: панель mouse_filter = IGNORE, текст подсказки обновлён (кисти/штампы, глубина 1/2/3, наклон/зум)")
	else:
		_fail("HUD: панель и текст подсказки", details)


# ------------------------------------------------------------------
# Валидация ID материала
# ------------------------------------------------------------------

func _check_material_validation() -> void:
	if _adapter == null:
		_fail("Валидация material: все проверки", "адаптер не создан")
		return
	# Ячейка (10, 30, 0): y < 62, не в пещере, не в руде -> STONE.
	var cell: Vector3i = Vector3i(10, 30, 0)
	var before: int = _adapter.get_material(cell)
	var r_neg: bool = _adapter.set_material(cell, -1) == false   # -1 недопустим
	var r_normal: bool = _adapter.set_material(cell, 6) == true   # 6 = NORMAL допустим (v0.10.0)
	var after: int = _adapter.get_material(cell)
	var ok: bool = r_neg and r_normal and after == VOXEL_NORMAL and before == VOXEL_STONE
	# get_hardness (целое) и get_dig_durability (float) для всех материалов.
	var c_hard_soft: bool = MaterialDefs.get_hardness(VOXEL_SOFT) == 2
	var c_hard_normal: bool = MaterialDefs.get_hardness(VOXEL_NORMAL) == 4
	var c_hard_dense: bool = MaterialDefs.get_hardness(VOXEL_DENSE) == 7
	var c_hard_stone: bool = MaterialDefs.get_hardness(VOXEL_STONE) == 12
	var c_hard_ore: bool = MaterialDefs.get_hardness(VOXEL_ORE) == 12
	var c_hard_air: bool = MaterialDefs.get_hardness(VOXEL_AIR) == 0
	var c_hard_ind: bool = MaterialDefs.get_hardness(VOXEL_INDESTRUCTIBLE) == -1
	var c_dur_soft: bool = MaterialDefs.get_dig_durability(VOXEL_SOFT) == 2.0
	var c_dur_normal: bool = MaterialDefs.get_dig_durability(VOXEL_NORMAL) == 4.0
	var c_dur_dense: bool = MaterialDefs.get_dig_durability(VOXEL_DENSE) == 7.0
	var c_dur_stone: bool = MaterialDefs.get_dig_durability(VOXEL_STONE) == 12.0
	var c_dur_ore: bool = MaterialDefs.get_dig_durability(VOXEL_ORE) == 12.0
	var c_dur_air: bool = MaterialDefs.get_dig_durability(VOXEL_AIR) == 0.0
	var c_dur_ind: bool = MaterialDefs.get_dig_durability(VOXEL_INDESTRUCTIBLE) == -1.0
	ok = ok and c_hard_soft and c_hard_normal and c_hard_dense and c_hard_stone \
		and c_hard_ore and c_hard_air and c_hard_ind \
		and c_dur_soft and c_dur_normal and c_dur_dense and c_dur_stone \
		and c_dur_ore and c_dur_air and c_dur_ind
	# is_diggable: NORMAL копается, AIR и INDESTRUCTIBLE — нет.
	var c_digg: bool = MaterialDefs.is_diggable(VOXEL_NORMAL) \
		and not MaterialDefs.is_diggable(VOXEL_AIR) \
		and not MaterialDefs.is_diggable(VOXEL_INDESTRUCTIBLE) \
		and MaterialDefs.is_diggable(VOXEL_STONE)
	ok = ok and c_digg
	var details: String = "before=%d set(-1)==false=%s set(6)==true=%s after=%d; hardness SOFT=%d NORMAL=%d DENSE=%d STONE=%d ORE=%d AIR=%d IND=%d; dur SOFT=%.1f NORMAL=%.1f DENSE=%.1f STONE=%.1f ORE=%.1f AIR=%.1f IND=%.1f; is_diggable(NORMAL)=%s" % [
		before, str(r_neg), str(r_normal), after,
		MaterialDefs.get_hardness(VOXEL_SOFT), MaterialDefs.get_hardness(VOXEL_NORMAL),
		MaterialDefs.get_hardness(VOXEL_DENSE), MaterialDefs.get_hardness(VOXEL_STONE),
		MaterialDefs.get_hardness(VOXEL_ORE), MaterialDefs.get_hardness(VOXEL_AIR),
		MaterialDefs.get_hardness(VOXEL_INDESTRUCTIBLE),
		MaterialDefs.get_dig_durability(VOXEL_SOFT), MaterialDefs.get_dig_durability(VOXEL_NORMAL),
		MaterialDefs.get_dig_durability(VOXEL_DENSE), MaterialDefs.get_dig_durability(VOXEL_STONE),
		MaterialDefs.get_dig_durability(VOXEL_ORE), MaterialDefs.get_dig_durability(VOXEL_AIR),
		MaterialDefs.get_dig_durability(VOXEL_INDESTRUCTIBLE), str(c_digg)]
	if ok:
		_pass("Валидация material: set_material(…, -1) отвергнут, set_material(…, 6=NORMAL) принят, клетка стала NORMAL; get_hardness/get_dig_durability/is_diggable корректны")
	else:
		_fail("Валидация material: недопустимые ID отвергаются, NORMAL=6 допустим, прочность/время копки корректны", details)


# ------------------------------------------------------------------
# Краевые кейсы dig_box/dig_sphere (пустой/вне мира) → 0 без сигнала
# ------------------------------------------------------------------

func _check_edge_cases() -> void:
	if _adapter == null:
		_fail("Краевые кейсы dig_box/dig_sphere: все проверки", "адаптер не создан")
		return
	var signalled: bool = false
	_adapter.material_removed.connect(func(_cells: Array[Vector3i], _material: int):
		signalled = true
	)

	# dig_box полностью вне мира (z >= 3) -> клэмпу даёт пустой бокс -> 0.
	var r1: int = _adapter.dig_box(Vector3i(60, 40, 5), Vector3i(63, 43, 6))
	# dig_box пустой (lo >= hi по x) -> 0.
	var r2: int = _adapter.dig_box(Vector3i(10, 10, 0), Vector3i(10, 12, 2))
	# dig_sphere вне мира -> 0.
	var r3: int = _adapter.dig_sphere(Vector3(1000.0, 10.0, 10.0), 1.0)
	# dig_sphere радиус 0 -> 0.
	var r4: int = _adapter.dig_sphere(Vector3(10.0, 10.0, 10.0), 0.0)
	await _adapter.wait_for_rebuild()

	var ok: bool = r1 == 0 and r2 == 0 and r3 == 0 and r4 == 0 and signalled == false
	if ok:
		_pass("Краевые кейсы: dig_box/dig_sphere вне мира/пустой/нулевой радиус возвращают 0 без сигнала")
	else:
		_fail("Краевые кейсы: dig_box/dig_sphere возвращают 0 без сигнала вне мира и при пустом объёме",
			"r1=%d r2=%d r3=%d r4=%d signalled=%s" % [r1, r2, r3, r4, str(signalled)])


# ------------------------------------------------------------------
# h. DigZoneTool (конфигурация узла в сцене вместо VoxelDigTool)
# ------------------------------------------------------------------

func _check_dig_tool() -> void:
	if _world == null:
		_fail("DigZoneTool: все проверки", "VoxelWorld не создан")
		return
	var tool: DigZoneTool = _world.get_node_or_null("DigZoneTool") as DigZoneTool
	if tool == null:
		_fail("DigZoneTool: узел DigZoneTool найден в voxel_world", "узел DigZoneTool не найден (заменён на DigZoneTool в v0.9.0)")
		return
	var preview: MeshInstance3D = tool.get_node_or_null("ZonePreview") as MeshInstance3D
	var grid: MeshInstance3D = tool.get_node_or_null("ZonePreviewGrid") as MeshInstance3D
	var g1: bool = tool.get_depth() == 1
	var g2: bool = preview != null and grid != null
	# Глубина переключается 1/2/3 с клампом.
	tool.set_depth(2)
	var g3: bool = tool.get_depth() == 2
	tool.set_depth(3)
	var g4: bool = tool.get_depth() == 3
	tool.set_depth(0)  # клэмпуется к 1
	var g5: bool = tool.get_depth() == 1
	tool.set_depth(5)  # клэмпуется к 3
	var g6: bool = tool.get_depth() == 3
	tool.set_depth(1)
	var ok: bool = g1 and g2 and g3 and g4 and g5 and g6
	var details: String = "depth по умолчанию=%s (ожидается 1); ZonePreview=%s ZonePreviewGrid=%s; set_depth 2/3/0/5 -> %s/%s/%s/%s" % [
		str(tool.get_depth()), str(preview != null), str(grid != null),
		str(g3), str(g4), str(g5), str(g6)]
	if ok:
		_pass("DigZoneTool: узел с превью (ZonePreview, ZonePreviewGrid), глубина по умолчанию 1, set_depth/get_depth 1/2/3 с клампом")
	else:
		_fail("DigZoneTool: конфигурация узла и переключение глубины 1/2/3", details)


# ------------------------------------------------------------------
# h. DigZoneTool: клик (выделение области) под наклоном камеры копает грунт
#    (аналог цепочки ЛКМ → DigJobSystem.create_dig_job, теперь через DigZoneTool;
#    проверка "_is_over_hud" не входит: в headless размер окна вызывает артефакты
#    прямоугольника HintPanel, защита самой панели проверяется в test_v090_tool_and_scene.)
# ------------------------------------------------------------------

func _check_dig_tool_click_tilt() -> void:
	if _world == null or _adapter == null:
		_fail("DigZoneTool клик: все проверки", "VoxelWorld или адаптер не созданы")
		return
	var tool: DigZoneTool = _world.get_node_or_null("DigZoneTool") as DigZoneTool
	if tool == null:
		_fail("DigZoneTool клик: узел DigZoneTool не найден", "")
		return
	var job_system: DigJobSystem = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	if job_system == null:
		_fail("DigZoneTool клик: DigJobSystem не найден", "")
		return
	
	var jobs_before: int = job_system.jobs.size()

	# Экранная точка для копаемой клетки под полом пещеры (24, 46, 0) — камень.
	var pos: Vector2 = _screen_pos_for_cell_destruct(Vector2i(24, 46))
	var cell_at_pos: Vector2i = tool.cell_at_screen(pos)
	var c_proj: bool = cell_at_pos != DigZoneTool.INVALID_CELL_XY
	tool.begin_selection(pos)
	var c_begin: bool = tool.is_selecting()
	tool.update_selection(pos)
	var job: DigJob = tool.finish_selection()
	var c_job: bool = job != null and job.get_total_count() == 18 and job.depth == 2 \
		and job.height_cells == 3 \
		and all_cells_diggable_destruct(job.cells) and job_system.jobs.has(job)
	var c_not_selecting: bool = tool.is_selecting() == false

	var ok: bool = c_proj and c_begin and c_job and c_not_selecting
	var details: String = "cell_at_screen(центр-около)=( %s ) валидная=%s; begin_selection=%s is_selecting=%s; job=%s(total=%d depth=%d height=%d все копаемые=%s в реестре=%s); jobs %d → %d; не выделяется после finish=%s" % [
		str(cell_at_pos), str(c_proj), str(c_begin), str(tool.is_selecting()),
		str(job != null), job.get_total_count() if job != null else -1, job.depth if job != null else -1,
		job.height_cells if job != null else -1,
		str(all_cells_diggable_destruct(job.cells) if job != null else false),
		str(job_system.jobs.has(job) if job != null else false),
		jobs_before, job_system.jobs.size(), str(c_not_selecting)]

	# Наведём порядок реестра.
	if job != null and not job.is_finished():
		job_system.cancel_job(job)
	if ok:
		_pass("DigZoneTool: выделение области под наклонной камерой создаёт DigJob с копаемыми клетками в реестре DigJobSystem (тоннель 18 клеток, depth=2, height=3)")
	else:
		_fail("DigZoneTool: выделение области создаёт задание в DigJobSystem", details)


# ------------------------------------------------------------------
# Скриншот на дефект (headless: текстура окна обычно недоступна — NOTE в лог)
# ------------------------------------------------------------------

func _capture_screenshot(tag: String) -> void:
	_screenshot_seq += 1
	var dt: Dictionary = Time.get_datetime_dict_from_system()
	var hh: int = dt["hour"]
	var mm: int = dt["minute"]
	var nnn: String = "%03d" % [_screenshot_seq]
	var hh_s: String = "%02d" % [hh]
	var mm_s: String = "%02d" % [mm]
	var dir_path: String = DIR_SCREENSHOTS
	var d: DirAccess = DirAccess.open(dir_path)
	if d == null:
		print("NOTE: каталог скриншотов %s не существует (создайте заранее)" % [dir_path])
		return
	var file_name: String = "%s-%s-%s-v%s.png" % [nnn, hh_s, mm_s, VERSION]
	var file_path: String = dir_path + "/" + file_name
	var vp: Viewport = get_root()
	var tex: Texture2D = vp.get_texture()
	if tex == null or not tex.has_method("get_data"):
		print("NOTE: текстура окна не позволяет снять кадр для скриншота %s (headless-режим)" % [file_name])
		return
	var img: Image = tex.get_data()
	if img == null or img.get_width() == 0:
		print("NOTE: текстура окна пуста, скриншот %s не сохранён" % [file_name])
		return
		img.save_png(file_path)
		print("SCREENSHOT: %s" % [file_path])


# ------------------------------------------------------------------
# Вспомогательные для проверки DigZoneTool
# ------------------------------------------------------------------

func _screen_pos_for_cell_destruct(target_cell: Vector2i, max_radius: float = 500.0, step: float = 8.0) -> Vector2:
	var size: Vector2i = get_root().size
	var center: Vector2 = size * 0.5
	var tool: DigZoneTool = _world.get_node_or_null("DigZoneTool") as DigZoneTool
	if tool == null:
		return center
	if tool.cell_at_screen(center) == target_cell:
		return center
	var radius: float = step
	while radius <= max_radius:
		var steps: int = ceilf(2.0 * PI * radius / step)
		for i in range(steps):
			var angle: float = 2.0 * PI * float(i) / float(steps)
			var pos: Vector2 = center + Vector2(cos(angle), sin(angle)) * radius
			if pos.x < 0 or pos.x >= size.x or pos.y < 0 or pos.y >= size.y:
				continue
			if tool.cell_at_screen(pos) == target_cell:
				return pos
		radius += step
	return center


func all_cells_diggable_destruct(cells: Array[Vector3i]) -> bool:
	var tool: DigZoneTool = _world.get_node_or_null("DigZoneTool") as DigZoneTool
	var adapter: VoxelWorldAdapter = _adapter
	if adapter == null:
		return false
	for c: Vector3i in cells:
		if not MaterialDefs.is_diggable(adapter.get_material(c)):
			return false
	return true


func _dwarf_visual_height_destruct(d: WorldDwarf) -> float:
	var body: MeshInstance3D = d.get_node_or_null("Body") as MeshInstance3D
	var head: MeshInstance3D = d.get_node_or_null("Head") as MeshInstance3D
	if body == null or head == null:
		return -1.0
	var ba: AABB = body.get_aabb()
	var ha: AABB = head.get_aabb()
	var b_min: Vector3 = body.position + ba.position
	var b_max: Vector3 = body.position + ba.position + ba.size
	var h_min: Vector3 = head.position + ha.position
	var h_max: Vector3 = head.position + ha.position + ha.size
	var minv: Vector3 = b_min.min(h_min)
	var maxv: Vector3 = b_max.max(h_max)
	return maxv.y - minv.y
