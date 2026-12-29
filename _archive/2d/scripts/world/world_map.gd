class_name WorldMap
extends Node2D
## Узел мира: владеет данными карты (MapData) и отображает их через TileMapLayer.
## TileSet строится из кода: заглушки — цветные текстуры 16x16 (Image.create +
## ImageTexture.create_from_image), внешних изображениями нет.
## Camera2D берётся из сцены (узел "Camera2D") или создаётся в коде;
## позиция камеры — центр карты (точка interest, пока фиксированная).


## Сигнал об успешном разрушении клетки (для будущих систем: задачи, звуки, UI).
signal cell_broken(cell: Vector2i)

## Имя узла камеры в сцене мира.
const CAMERA_NODE_NAME: String = "Camera2D"

## Цвета-заглушки для каждого типа тайла (ключ — значение TileDefs.TileType).
const TILE_COLORS: Dictionary = {
	TileDefs.TileType.EMPTY: Color(0.05, 0.05, 0.07),      # пустота — почти чёрный
	TileDefs.TileType.FLOOR: Color(0.28, 0.28, 0.32),      # пол — тёмно-серый
	TileDefs.TileType.WALL: Color(0.45, 0.30, 0.18),       # стена — коричневый
	TileDefs.TileType.DIRT: Color(0.42, 0.47, 0.58),       # земля — землисто-голубой
	TileDefs.TileType.ORE_STONE: Color(0.92, 0.52, 0.12),  # руда — оранжевый
	TileDefs.TileType.DOOR: Color(0.62, 0.45, 0.24),       # дверь — светло-коричневый
	TileDefs.TileType.STAIR_DOWN: Color(0.95, 0.85, 0.20), # лестница вниз — жёлтый
	TileDefs.TileType.STAIR_UP: Color(0.98, 0.95, 0.55),   # лестница вверх — бледно-жёлтый
}

## Данные карты; заполняется методом build_from_map_data().
var map: MapData

## Граф навигации (Группа 3); перестраивается при build_from_map_data()
## и точечно обновляется при разрушении клетки.
var graph: NavigationGraph

var _tilemap_layer: TileMapLayer
var _camera: Camera2D


func _ready() -> void:
	# Слой мог уже быть создан в build_from_map_data() до входа в дерево.
	if _tilemap_layer == null:
		_tilemap_layer = TileMapLayer.new()
		_tilemap_layer.tile_set = _build_tileset()
		add_child(_tilemap_layer)

	# Камера: используем узел из сцены, иначе создаём сами.
	_camera = get_node_or_null(CAMERA_NODE_NAME) as Camera2D
	if _camera == null:
		_camera = Camera2D.new()
		_camera.name = CAMERA_NODE_NAME
		add_child(_camera)
	_camera.make_current()


## Загрузить данные карты и полностью перестроить отображение тайлов.
func build_from_map_data(new_map: MapData) -> void:
	map = new_map
	# Навигация: перестроить граф под новую карту.
	if graph == null:
		graph = NavigationGraph.new()
	graph.rebuild(map)
	if _tilemap_layer == null:
		# Вызов до _ready (например, из конструктора сцены) — строим слой немедленно.
		_tilemap_layer = TileMapLayer.new()
		_tilemap_layer.tile_set = _build_tileset()
		add_child(_tilemap_layer)
	_tilemap_layer.clear()
	for y: int in map.height:
		for x: int in map.width:
			_set_tile_visual(Vector2i(x, y))
	# Точка interest пока фиксирована: центр карты в пикселях.
	if _camera != null:
		_camera.position = get_interest_point()
		_camera.make_current()


## Обработчик разрушения клетки: обновить один тайл, граф навигации и разослать сигнал.
func on_cell_broken(cell: Vector2i) -> void:
	if map == null or not map.is_inside(cell):
		return
	_set_tile_visual(cell)
	# Навигация: точечное обновление клетки графа (новый тип уже в данных карты).
	if graph != null:
		graph.update_cell(cell, int(map.get_type(cell)))
	cell_broken.emit(cell)


## Точка, за которой следит камера (пока — центр карты).
func get_interest_point() -> Vector2:
	if map == null:
		return Vector2.ZERO
	return Vector2(map.width * TileDefs.TILE_SIZE, map.height * TileDefs.TILE_SIZE) * 0.5


## Позиция клетки в локальных координатах мира (верхний левый угол клетки).
func cell_to_local(cell: Vector2i) -> Vector2:
	return Vector2(cell) * float(TileDefs.TILE_SIZE)


## Перерисовать один тайл в соответствии с данными карты.
func _set_tile_visual(cell: Vector2i) -> void:
	if _tilemap_layer == null or map == null:
		return
	var type: TileDefs.TileType = map.get_type(cell)
	# Atlas-координата тайла: номер типа по горизонтали, единственный ряд.
	_tilemap_layer.set_cell(cell, 0, Vector2i(type, 0))


## Собрать TileSet из кода: одна горизонтальная полоса текстур 16x16,
## по одному тайлу на каждый тип (порядок совпадает со значениями TileDefs.TileType).
func _build_tileset() -> TileSet:
	var tileset: TileSet = TileSet.new()
	tileset.tile_size = Vector2i(TileDefs.TILE_SIZE, TileDefs.TILE_SIZE)

	var atlas_source: TileSetAtlasSource = TileSetAtlasSource.new()
	atlas_source.texture = _build_tile_strip_texture()
	atlas_source.texture_region_size = Vector2i(TileDefs.TILE_SIZE, TileDefs.TILE_SIZE)
	for i: int in TileDefs.TILE_COUNT:
		atlas_source.create_tile(Vector2i(i, 0))
	tileset.add_source(atlas_source, 0)
	return tileset


## Сгенерировать полоску текстур 16x16 (по одной цветной клетке на тип тайла).
func _build_tile_strip_texture() -> ImageTexture:
	var size: int = TileDefs.TILE_SIZE
	var image: Image = Image.create(size * TileDefs.TILE_COUNT, size, false, Image.FORMAT_RGBA8)
	for i: int in TileDefs.TILE_COUNT:
		var color: Color = TILE_COLORS[i]
		image.fill_rect(Rect2i(i * size, 0, size, size), color)
	return ImageTexture.create_from_image(image)