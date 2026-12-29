extends SceneTree

## Временная утилита создания скриншота сцены мира (сборка T_v0.2.0).
## Загружает res://scenes/world/world.tscn, генерирует MapData через
## WorldGenerator.generate(42, Vector2i(64, 48)), строит мир, ждёт 2 кадра,
## сохраняет get_viewport().get_texture().get_image() в PNG и завершается.
##
## Запуск (оконный, БЕЗ --headless, окно открывается на desktop):
##   "D:/__Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --path <путь_к_сборке> --script res://test_scripts/make_world_screenshot.gd

var _frames_to_wait: int = 2
var _frames: int = 0
var _world: Node = null

func _init() -> void:
	print("=== Скриншот сцены мира (сборка T_v0.2.0) ===")
	print("Скрипт: res://test_scripts/make_world_screenshot.gd")

	var scene_res: Resource = ResourceLoader.load("res://scenes/world/world.tscn", "PackedScene")
	if scene_res == null:
		print("ERROR: ResourceLoader.load(res://scenes/world/world.tscn) вернул null")
		quit(1)
		return
	var scene: PackedScene = scene_res as PackedScene
	if scene == null:
		print("ERROR: ресурс world.tscn не является PackedScene")
		quit(1)
		return

	_world = scene.instantiate()
	if _world == null:
		print("ERROR: scene.instantiate() вернул null (см. ошибки компиляции скрипта сцены)")
		quit(1)
		return

	var root: Viewport = get_root()
	root.add_child(_world)

	var gen: WorldGenerator = WorldGenerator.new()
	var map: MapData = gen.generate(42, Vector2i(64, 48))
	_world.build_from_map_data(map)

	print("Мир построен: WorldGenerator.generate(42, Vector2i(64, 48)); жду %d кадра(а)..." % [_frames_to_wait])

func _process(delta: float) -> bool:
	_frames += 1
	if _frames >= _frames_to_wait:
		_capture()
	return false

func _capture() -> void:
	var viewport_texture: Texture2D = get_root().get_texture()
	if viewport_texture == null:
		print("ERROR: не удалось получить текстуру корневого Viewport")
		quit(1)
		return

	var img: Image = viewport_texture.get_image()

	var dir: String = "D:/_ZСode_Project/Games/ArtificialLife/Screenshots/v0.2.0"
	var time: Dictionary = Time.get_datetime_dict_from_system()
	var hh: String = str(time["hour"]).pad_zeros(2)
	var mm: String = str(time["minute"]).pad_zeros(2)
	var filename: String = "001-%s-%s-v0.2.0.png" % [hh, mm]
	var path: String = dir + "/" + filename

	var save_err: Error = img.save_png(path)
	if save_err != OK:
		print("ERROR: Image.save_png(%s) вернул %s" % [path, str(save_err)])
		quit(1)
		return

	print("Скриншот сохранён: %s" % [path])
	print("Размер изображения: %dx%d" % [img.get_width(), img.get_height()])
	quit(0)
