extends SceneTree

## Headless smoke-раннер каркаса проекта "Artificial Life".
## Запуск (пример):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --headless --path <путь_к_проекту> --script res://test_scripts/test_skeleton.gd
##
## Скрипт наследуется от SceneTree (поддерживаемый механизм --script движка Godot 4.8).
## Сторонние плагины не требуются.
##
## Каждая проверка печатает строку "PASS: <описание>" или "FAIL: <описание> — <детали>".
## В конце печатается итог "TOTAL: N checks, M failed".
## Процесс завершается кодом 0 (все проверки пройдены) или 1 (есть провалы).

var checks_total: int = 0
var checks_failed: int = 0

func _init() -> void:
	# Точка входа раннера. Вызывается движком при инстанцировании скрипта через --script.
	print("=== Smoke-тест каркаса проекта \"Artificial Life\" ===")
	print("Раннер: res://test_scripts/test_skeleton.gd (без сторонних плагинов)")
	print("")

	_check_project_godot()
	_check_main_scene()
	_check_main_script()
	_check_directories()
	_check_display_settings()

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


func _check_project_godot() -> void:
	# 1. project.godot парсится и содержит config/name="Artificial Life", features включает "4.8".
	var config: ConfigFile = ConfigFile.new()
	var load_error: Error = config.load("res://project.godot")

	if load_error != OK:
		_fail("project.godot парсится", "ConfigFile.load() вернул ошибку: %s" % [str(load_error)])
		return

	var name: Variant = config.get_value("application", "config/name", "")
	var features: Variant = config.get_value("application", "config/features", [])

	var name_ok: bool = name == "Artificial Life"
	var features_ok: bool = features is PackedStringArray && (features as PackedStringArray).has("4.8")

	if name_ok && features_ok:
		_pass("project.godot парсится: config/name='Artificial Life', features включает '4.8'")
	else:
		_fail("project.godot парсится", "config/name=%s (ожидается 'Artificial Life'); config/features=%s (ожидается включение '4.8')" % [str(name), str(features)])


func _check_main_scene() -> void:
	# 2. Main scene res://scenes/ui/main.tscn существует на диске и инстанцируется без ошибок.
	var scene_path: String = "res://scenes/ui/main.tscn"

	if not ResourceLoader.exists(scene_path):
		_fail("Main scene res://scenes/ui/main.tscn существует на диске и инстанцируется", "ResourceLoader.exists() вернул false")
		return

	var scene_resource: Resource = ResourceLoader.load(scene_path, "PackedScene")
	if scene_resource == null:
		_fail("Main scene res://scenes/ui/main.tscn существует на диске и инстанцируется", "ResourceLoader.load() вернул null (см. ошибки загрузки ресурса выше)")
		return

	var scene: PackedScene = scene_resource as PackedScene
	if scene == null:
		_fail("Main scene res://scenes/ui/main.tscn существует на диске и инстанцируется", "Загруженный ресурс не является PackedScene")
		return

	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("Main scene res://scenes/ui/main.tscn существует на диске и инстанцируется", "scene.instantiate() вернул null (см. ошибки компиляции скрипта сцены выше)")
		return

	instance.free()
	_pass("Main scene res://scenes/ui/main.tscn существует на диске и инстанцируется без ошибок")


func _check_main_script() -> void:
	# 3. scripts/core/main.gd компилируется, class_name Main резолвится (проверка через загрузку сцены), extends Node2D.
	var script_path: String = "res://scripts/core/main.gd"
	var script_resource: Resource = ResourceLoader.load(script_path)

	if script_resource == null:
		_fail("scripts/core/main.gd компилируется, class_name Main резолвится (extends Node2D)", "ResourceLoader.load() вернул null (ошибка компиляции скрипта)")
		return

	# class_name Main резолвится через загрузку главной сцены, которая ссылается на этот скрипт (ExtResource).
	var scene_resource: Resource = ResourceLoader.load("res://scenes/ui/main.tscn", "PackedScene")
	if scene_resource == null:
		_fail("scripts/core/main.gd компилируется, class_name Main резолвится (extends Node2D)", "Не удалось загрузить главную сцену для проверки class_name")
		return

	var scene: PackedScene = scene_resource as PackedScene
	if scene == null:
		_fail("scripts/core/main.gd компилируется, class_name Main резолвится (extends Node2D)", "Ресурс главной сцены не является PackedScene")
		return

	var instance: Node = scene.instantiate()
	if instance == null:
		_fail("scripts/core/main.gd компилируется, class_name Main резолвится (extends Node2D)", "scene.instantiate() вернул null (см. ошибки компиляции скрипта сцены выше)")
		return

	var script_res: Resource = instance.get_script()
	var script_wired: bool = script_res != null && script_res == script_resource
	var extends_node2d: bool = instance is Node2D
	var script_is_null: bool = script_res == null
	instance.free()

	if script_wired && extends_node2d:
		_pass("scripts/core/main.gd компилируется; class_name 'Main' резолвится через загрузку сцены (ссылка на скрипт в main.tscn), extends Node2D")
	else:
		_fail("scripts/core/main.gd компилируется, class_name Main резолвится (extends Node2D)", "get_script()=%s (ожидается ресурс main.gd); is Node2D=%s" % [str(script_is_null), str(extends_node2d)])


func _check_directories() -> void:
	# 4. Все каталоги структуры проекта существуют (проверка DirAccess).
	var required_dirs: Array[String] = [
		"res://scenes/world",
		"res://scenes/dwarves",
		"res://scenes/buildings",
		"res://scenes/ui",
		"res://scripts/core",
		"res://scripts/world",
		"res://scripts/characters",
		"res://scripts/ai",
		"res://scripts/jobs",
		"res://scripts/navigation",
		"res://scripts/needs",
		"res://scripts/skills",
		"res://scripts/inventory",
		"res://scripts/construction",
		"res://scripts/production",
		"res://scripts/social",
		"res://scripts/save_system",
		"res://resources/items",
		"res://resources/buildings",
		"res://resources/recipes",
		"res://resources/characters",
		"res://assets",
		"res://shaders",
		"res://test_scripts",
	]
	var missing_dirs: Array[String] = []

	for dir_path in required_dirs:
		var dir: DirAccess = DirAccess.open(dir_path)
		if dir == null:
			missing_dirs.append(dir_path)

	if missing_dirs.size() == 0:
		_pass("Все каталоги структуры проекта существуют (проверено %d)" % [required_dirs.size()])
	else:
		_fail("Все каталоги структуры проекта существуют", "Отсутствуют каталоги: %s" % [", ".join(missing_dirs)])


func _check_display_settings() -> void:
	# 5. Настройки display: window_width_override=1280, window_height_override=720, stretch mode "2d".
	var width: Variant = ProjectSettings.get_setting("display/window/size/window_width_override")
	var height: Variant = ProjectSettings.get_setting("display/window/size/window_height_override")
	var stretch_mode: Variant = ProjectSettings.get_setting("display/window/stretch/mode")

	var width_ok: bool = width == 1280
	var height_ok: bool = height == 720
	var stretch_ok: bool = stretch_mode == "2d"

	if width_ok && height_ok && stretch_ok:
		_pass("Настройки display: window_width_override=1280, window_height_override=720, stretch mode='2d'")
	else:
		_fail("Настройки display: window_width_override=1280, window_height_override=720, stretch mode='2d'", "фактические значения: width=%s, height=%s, stretch=%s" % [str(width), str(height), str(stretch_mode)])
