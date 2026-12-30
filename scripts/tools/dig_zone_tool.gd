class_name DigZoneTool
extends Node
## Инструмент игрока «Раскопки» (v0.9.0; level-spec §7, §2, §3): выделение
## области в плоскости X/Y + глубина Z 1/2/3 ряда. Заменяет в сцене voxel_world
## временный VoxelDigTool (сам VoxelDigTool остаётся в проекте для legacy-теста
## test_destruct и старых сцен не трогает).
##
## Выделение (ЛКМ нажать → вести → отпустить):
##   1. Экранная точка → луч камеры (project_ray_origin/project_ray_normal) →
##      VoxelWorldAdapter.raycast_surface(from, direction, RAY_MAX_DISTANCE):
##      берётся клетка РЕАЛЬНОЙ видимой поверхности грунта — с учётом наклона
##      ортокамеры (pitch 30°) и cutaway (при срезе скрытые передние ряды
##      z < z_cut пропускаются, луч попадает в видимую стенку глубже). Из
##      клетки поверхности используются X/Y (кламп [0..127]×[0..95] по размеру
##      мира из адаптера / VoxelWorld.WORLD_SIZE_VOXELS).
##      Fallback (луч не попал в поверхность: небо/пустота/мир не загружен) —
##      прежняя проекция на плоскость z = 0: t = -o.z / d.z, p = o + d·t,
##      воксели (floor(p.x / 0.5), floor(p.y / 0.5)) с клампом по миру; t < 0 /
##      луч параллелен плоскости — промах (INVALID_CELL_XY).
##   2. ЛКМ press — старт (start_cell), движение мыши — прямоугольник
##      (start..end, включительно), ЛКМ release — создание задания:
##      DigJobSystem.create_dig_job(min_xy, max_xy, depth) (null — копаемых
##      клеток нет, ничего не создаётся). Задание, как и раньше, копает depth
##      рядов от переднего: z = 0..depth-1 (level-spec).
##   3. ПКМ или Esc — отмена выделения/превью (задание не создаётся).
##   4. Курсор над панелью VoxelHUD (HintPanel) — выделение не начинается
##      (как в VoxelDigTool._is_over_hud; панель mouse_filter=IGNORE, ввод не
##      перехватывает, поэтому защита — по прямоугольнику панели).
##   5. Клавиши 1/2/3 — глубина раскопки по Z (рядов от переднего): 1 → z=0;
##      2 → z=0,1; 3 → z=0,1,2. По умолчанию 1.
##
## Превью-объём (строится в той же плоскости/месте, куда реально попадает
## выделение — на ряду Z клетки поверхности, чтобы не «плыть» относительно
## видимой поверхности при наклоне камеры и cutaway):
##   - ZonePreview — полупрозрачный BoxMesh яркого цвета: габариты
##     (ширина X × высота Y × depth·0.5) по Z от ряда z_start, центр — середина
##     объёма; z_start = ряд клетки поверхности, сдвинутый внутрь мира так,
##     чтобы блок из depth рядов не выходил за z ∈ [0, size.z);
##   - ZonePreviewGrid — каркас ImmediateMesh: сетка клеток на передней грани
##     z = z_start·0.5 + контур каждого ряда Z (z = k·0.5) + 4 ребра вдоль Z.
##   При выделении показывается прямоугольник start..end × depth (плоскость —
##   ряд Z стартовой клетки выделения); без выделения — одиночная клетка под
##   курсором × depth (видно текущую глубину).
##
## Ввод не конфликтует с камерой (колесо — зум, СКМ — панорама, [ ] /
## PageUp/PageDown — наклон) и CutawayController (C, +/−): инструмент
## обрабатывает только ЛКМ/ПКМ/Esc/1/2/3 в _unhandled_input.
##
## Программный API (для зондов/отладки): cell_at_screen(), begin_selection(),
## update_selection(), finish_selection(), cancel_selection(), set_depth(),
## get_depth(), is_selecting(), get_selection_rect(), get_last_job(),
## get_preview().

## Допустимая глубина раскопки по Z (ряды от переднего).
const DEPTH_MIN := 1
const DEPTH_MAX := 3
## Нет клетки (промах луча / нет камеры).
const INVALID_CELL_XY := Vector2i(-1, -1)
## Нет клетки поверхности (Vector3i-вариант INVALID_CELL_XY).
const INVALID_CELL := Vector3i(-1, -1, -1)
## Луч параллелен плоскости z = 0 (|d.z| < eps) — промах fallback-проекции.
const RAY_PARALLEL_EPS := 0.0001
## Максимальная дистанция луча по поверхности, метры. Камера стоит на distance
## 60 м от pivot, мир 64×48×1.5 м — 500 м с большим запасом.
const RAY_MAX_DISTANCE := 500.0
## Размер вокселя (дублирует VoxelWorld.VOXEL_SIZE для читаемости формул).
const VOXEL_SIZE: float = VoxelWorld.VOXEL_SIZE

## Текущая глубина раскопки по Z: 1..3 ряда от переднего (клавиши 1/2/3).
@export var depth: int = 1
## Цвет полупрозрачного объёма превью (яркий).
@export var preview_color: Color = Color(1.0, 0.78, 0.15, 0.32)
## Цвет каркасной сетки превью.
@export var grid_color: Color = Color(1.0, 0.95, 0.55, 0.95)

var _world: VoxelWorld
var _job_system: DigJobSystem
## Идёт ли выделение (ЛКМ зажата от press до release).
var _selecting: bool = false
var _start_cell: Vector2i = INVALID_CELL_XY
var _end_cell: Vector2i = INVALID_CELL_XY
## Ряд Z клеток поверхности: старта/конца выделения и клетки под курсором
## (определяет плоскость превью — там, куда реально попал луч).
var _start_z: int = 0
var _end_z: int = 0
var _hover_z: int = 0
## Клетка под курсором (hover-превью одиночной клетки × depth).
var _hover_cell: Vector2i = INVALID_CELL_XY
var _has_hover: bool = false
## Последнее созданное задание (для отладки/зондов; null — не создавалось).
var _last_job: DigJob

var _preview: MeshInstance3D
var _preview_grid: MeshInstance3D
var _preview_material: StandardMaterial3D
var _grid_material: StandardMaterial3D
var _box_mesh: BoxMesh
var _grid_mesh: ImmediateMesh
## Последний показанный прямоугольник/глубина/ряд превью — чтобы не перестраивать
## меш каждый кадр, когда под курсором та же клетка и глубина не изменилась.
var _shown_rect: Rect2i = Rect2i()
var _shown_rows: int = -1
var _shown_z_start: int = -1


func _ready() -> void:
	_world = get_parent() as VoxelWorld
	if _world == null:
		push_warning("DigZoneTool: родитель должен быть VoxelWorld — инструмент отключён")
		set_process(false)
		return
	depth = clampi(depth, DEPTH_MIN, DEPTH_MAX)
	_build_preview()


func _process(_delta: float) -> void:
	if _preview == null or _selecting:
		return
	_update_hover(get_viewport().get_mouse_position())
	_refresh_preview()


func _unhandled_input(event: InputEvent) -> void:
	if _world == null:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_LEFT:
				if mb.pressed:
					# Координаты клика — из события (работает и для синтетических
					# событий Input.parse_input_event / push_input).
					if begin_selection(mb.position):
						get_viewport().set_input_as_handled()
				elif _selecting:
					update_selection(mb.position)
					finish_selection()
					get_viewport().set_input_as_handled()
			MOUSE_BUTTON_RIGHT:
				if mb.pressed and _selecting:
					cancel_selection()
					get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		if _selecting:
			update_selection((event as InputEventMouseMotion).position)
	elif event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		# physical_keycode — чтобы цифры работали независимо от раскладки.
		var code: int = key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
		match code:
			KEY_1, KEY_KP_1:
				set_depth(1)
			KEY_2, KEY_KP_2:
				set_depth(2)
			KEY_3, KEY_KP_3:
				set_depth(3)
			KEY_ESCAPE:
				if _selecting:
					cancel_selection()
					get_viewport().set_input_as_handled()


# --- Программный API ---

## Клетка XY (воксели [0..127]×[0..95]) под экранной точкой: луч камеры
## попадает в реальную видимую поверхность грунта (VoxelWorldAdapter.
## raycast_surface — учитывает наклон камеры и cutaway), из клетки поверхности
## берутся X/Y и клэмпятся по миру. Fallback при промахе луча по поверхности —
## прежняя проекция на плоскость z = 0 с клампом. INVALID_CELL_XY — нет
## камеры / нет пересечения с плоскостью z = 0 (луч параллелен / позади).
func cell_at_screen(screen_pos: Vector2) -> Vector2i:
	var cell := _surface_cell_at_screen(screen_pos)
	if cell == INVALID_CELL:
		return INVALID_CELL_XY
	var size: Vector3i = _world_size()
	return Vector2i(
		clampi(cell.x, 0, size.x - 1),
		clampi(cell.y, 0, size.y - 1))


## Начать выделение в экранной точке (ЛКМ press / программно). false — курсор
## над панелью VoxelHUD или точка не проецируется ни на поверхность, ни на
## плоскость z = 0.
func begin_selection(screen_pos: Vector2) -> bool:
	if _is_over_hud(screen_pos):
		return false
	var hit := _surface_cell_at_screen(screen_pos)
	if hit == INVALID_CELL:
		return false
	var cell := _clamped_xy(hit)
	_selecting = true
	_start_cell = cell
	_end_cell = cell
	_start_z = hit.z
	_end_z = hit.z
	_has_hover = false
	_refresh_preview()
	return true


## Обновить конец выделения (движение мыши при зажатой ЛКМ / программно).
func update_selection(screen_pos: Vector2) -> void:
	if not _selecting:
		return
	var hit := _surface_cell_at_screen(screen_pos)
	if hit == INVALID_CELL:
		return
	_end_cell = _clamped_xy(hit)
	_end_z = hit.z
	_refresh_preview()


## Завершить выделение (ЛКМ release / программно) и создать задание раскопки
## через DigJobSystem.create_dig_job(min_xy, max_xy, depth). Возвращает
## созданное задание или null (выделения нет / нет копаемых клеток / задание
## не создано).
func finish_selection() -> DigJob:
	if not _selecting:
		return null
	_selecting = false
	var rect := _selection_rect()
	_start_cell = INVALID_CELL_XY
	_end_cell = INVALID_CELL_XY
	_start_z = 0
	_end_z = 0
	_refresh_preview()
	if rect.size.x <= 0 or rect.size.y <= 0:
		return null
	var job_system := _get_job_system()
	if job_system == null:
		return null
	var job: DigJob = job_system.create_dig_job(
		rect.position, rect.end - Vector2i.ONE, depth)
	_last_job = job
	return job


## Отменить выделение (ПКМ/Esc / программно): задание не создаётся.
func cancel_selection() -> void:
	_selecting = false
	_start_cell = INVALID_CELL_XY
	_end_cell = INVALID_CELL_XY
	_start_z = 0
	_end_z = 0
	_has_hover = false
	_refresh_preview()


## Установить глубину раскопки (кламп 1..3) и обновить превью.
func set_depth(value: int) -> void:
	depth = clampi(value, DEPTH_MIN, DEPTH_MAX)
	_refresh_preview()


## Текущая глубина раскопки (1..3).
func get_depth() -> int:
	return depth


## Идёт ли сейчас выделение.
func is_selecting() -> bool:
	return _selecting


## Текущий прямоугольник выделения (клетки XY, включительно; пустой Rect2i,
## если выделения нет).
func get_selection_rect() -> Rect2i:
	if not _selecting:
		return Rect2i()
	return _selection_rect()


## Последнее созданное задание (null — ещё не создавалось).
func get_last_job() -> DigJob:
	return _last_job


## Узел превью-объёма (для отладки/зондов).
func get_preview() -> MeshInstance3D:
	return _preview


# --- Внутреннее: выделение и превью ---

## Клетка реальной поверхности под экранной точкой (Vector3i: x, y, z-ряд).
## Луч камеры → VoxelWorldAdapter.raycast_surface (наклон камеры + cutaway).
## Если луч не попал в поверхность (небо/пустота/мир не загружен) — fallback:
## прежняя проекция на плоскость z = 0 (t = -o.z / d.z, кламп по миру).
## INVALID_CELL — нет камеры / промах и в плоскости z = 0.
func _surface_cell_at_screen(screen_pos: Vector2) -> Vector3i:
	var camera := _get_camera()
	if camera == null:
		return INVALID_CELL
	var origin := camera.project_ray_origin(screen_pos)
	var direction := camera.project_ray_normal(screen_pos)
	var adapter := _get_adapter()
	if adapter != null:
		var hit: Dictionary = adapter.raycast_surface(origin, direction, RAY_MAX_DISTANCE)
		if bool(hit.get("hit", false)):
			var cell: Vector3i = hit.get("cell", VoxelWorldAdapter.INVALID_CELL)
			if cell != VoxelWorldAdapter.INVALID_CELL and _is_inside_world(cell):
				return cell
	return _plane_z0_cell(origin, direction)


## Fallback-проекция луча на плоскость z = 0 (передняя грань мира) с клампом
## по миру. INVALID_CELL — луч параллелен плоскости или пересечение позади.
func _plane_z0_cell(origin: Vector3, direction: Vector3) -> Vector3i:
	if absf(direction.z) < RAY_PARALLEL_EPS:
		return INVALID_CELL
	var t: float = -origin.z / direction.z
	if t < 0.0:
		return INVALID_CELL
	var point: Vector3 = origin + direction * t
	var size: Vector3i = _world_size()
	return Vector3i(
		clampi(floori(point.x / VOXEL_SIZE), 0, size.x - 1),
		clampi(floori(point.y / VOXEL_SIZE), 0, size.y - 1),
		0)


func _clamped_xy(cell: Vector3i) -> Vector2i:
	var size: Vector3i = _world_size()
	return Vector2i(
		clampi(cell.x, 0, size.x - 1),
		clampi(cell.y, 0, size.y - 1))


func _is_inside_world(cell: Vector3i) -> bool:
	var size: Vector3i = _world_size()
	return cell.x >= 0 and cell.y >= 0 and cell.z >= 0 \
		and cell.x < size.x and cell.y < size.y and cell.z < size.z


## Нормализованный прямоугольник выделения [min, max] включительно → Rect2i
## (position = min, size = max - min + 1). Пустой, если выделения нет.
func _selection_rect() -> Rect2i:
	if _start_cell == INVALID_CELL_XY or _end_cell == INVALID_CELL_XY:
		return Rect2i()
	var lo := Vector2i(mini(_start_cell.x, _end_cell.x), mini(_start_cell.y, _end_cell.y))
	var hi := Vector2i(maxi(_start_cell.x, _end_cell.x), maxi(_start_cell.y, _end_cell.y))
	return Rect2i(lo, hi - lo + Vector2i.ONE)


func _update_hover(mouse_pos: Vector2) -> void:
	if _is_over_hud(mouse_pos):
		_has_hover = false
		return
	var hit := _surface_cell_at_screen(mouse_pos)
	if hit == INVALID_CELL:
		_has_hover = false
		return
	_hover_cell = _clamped_xy(hit)
	_hover_z = hit.z
	_has_hover = true


## Перестроить превью по текущему состоянию: выделение → прямоугольник × depth;
## иначе клетка под курсором × depth; иначе скрыть. Плоскость Z — ряд клетки
## поверхности (старта выделения / под курсором).
func _refresh_preview() -> void:
	if _preview == null:
		return
	if _selecting:
		_show_preview(_selection_rect(), depth, _start_z)
	elif _has_hover:
		_show_preview(Rect2i(_hover_cell, Vector2i.ONE), depth, _hover_z)
	else:
		_preview.visible = false
		_preview_grid.visible = false


## Показать объём rect (клетки XY) × depth_rows (ряды Z) в плоскости ряда
## hit_z (ряд клетки поверхности, куда попало выделение). Блок из depth_rows
## рядов сдвигается внутрь мира так, чтобы не выходить за z ∈ [0, size.z).
func _show_preview(rect: Rect2i, depth_rows: int, hit_z: int) -> void:
	if rect.size.x <= 0 or rect.size.y <= 0:
		_preview.visible = false
		_preview_grid.visible = false
		return
	var rows: int = clampi(depth_rows, DEPTH_MIN, DEPTH_MAX)
	var world_z: int = maxi(1, _world_size().z)
	rows = clampi(rows, 1, world_z)
	var z_start: int = clampi(hit_z, 0, maxi(0, world_z - rows))
	# Превью уже показано для этого же прямоугольника/глубины/ряда — не перестраиваем.
	if _preview.visible and _preview_grid.visible and _shown_rect == rect \
			and _shown_rows == rows and _shown_z_start == z_start:
		return
	_shown_rect = rect
	_shown_rows = rows
	_shown_z_start = z_start
	var width_m: float = float(rect.size.x) * VOXEL_SIZE
	var height_m: float = float(rect.size.y) * VOXEL_SIZE
	var depth_m: float = float(rows) * VOXEL_SIZE
	# Полупрозрачный объём: BoxMesh единичного размера, масштаб = габариты,
	# центр — середина объёма (Z от z_start·0.5 до z_start·0.5 + depth·0.5).
	_preview.scale = Vector3(width_m, height_m, depth_m)
	_preview.global_position = Vector3(
		(float(rect.position.x) + float(rect.size.x) * 0.5) * VOXEL_SIZE,
		(float(rect.position.y) + float(rect.size.y) * 0.5) * VOXEL_SIZE,
		(float(z_start) + float(rows) * 0.5) * VOXEL_SIZE)
	_preview.visible = true
	_rebuild_grid(rect, rows, z_start)
	_preview_grid.visible = true


## Каркас превью: сетка клеток на передней грани z = z_start, контур каждого
## ряда Z и 4 ребра вдоль Z (глубина читается как стопка рядов 0.5 м).
func _rebuild_grid(rect: Rect2i, rows: int, z_start: int) -> void:
	_grid_mesh.clear_surfaces()
	_grid_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _grid_material)
	var x0: float = float(rect.position.x) * VOXEL_SIZE
	var y0: float = float(rect.position.y) * VOXEL_SIZE
	var x1: float = x0 + float(rect.size.x) * VOXEL_SIZE
	var y1: float = y0 + float(rect.size.y) * VOXEL_SIZE
	var z0: float = float(z_start) * VOXEL_SIZE
	var z1: float = z0 + float(rows) * VOXEL_SIZE
	# Сетка клеток на передней грани (z = z_start): вертикали и горизонтали.
	for ix in range(rect.size.x + 1):
		var x: float = x0 + float(ix) * VOXEL_SIZE
		_grid_line(Vector3(x, y0, z0), Vector3(x, y1, z0))
	for iy in range(rect.size.y + 1):
		var y: float = y0 + float(iy) * VOXEL_SIZE
		_grid_line(Vector3(x0, y, z0), Vector3(x1, y, z0))
	# Контур каждого ряда Z (z = (z_start + k)·0.5): стопка прямоугольников
	# показывает глубину.
	for k in range(rows + 1):
		var z: float = z0 + float(k) * VOXEL_SIZE
		_grid_line(Vector3(x0, y0, z), Vector3(x1, y0, z))
		_grid_line(Vector3(x1, y0, z), Vector3(x1, y1, z))
		_grid_line(Vector3(x1, y1, z), Vector3(x0, y1, z))
		_grid_line(Vector3(x0, y1, z), Vector3(x0, y0, z))
	# 4 ребра вдоль Z по углам объёма.
	_grid_line(Vector3(x0, y0, z0), Vector3(x0, y0, z1))
	_grid_line(Vector3(x1, y0, z0), Vector3(x1, y0, z1))
	_grid_line(Vector3(x1, y1, z0), Vector3(x1, y1, z1))
	_grid_line(Vector3(x0, y1, z0), Vector3(x0, y1, z1))
	_grid_mesh.surface_end()


func _grid_line(from: Vector3, to: Vector3) -> void:
	_grid_mesh.surface_add_vertex(from)
	_grid_mesh.surface_add_vertex(to)


func _build_preview() -> void:
	_box_mesh = BoxMesh.new()
	_box_mesh.size = Vector3.ONE
	_preview_material = StandardMaterial3D.new()
	_preview_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_preview_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_preview_material.albedo_color = preview_color
	_preview_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_preview = MeshInstance3D.new()
	_preview.name = "ZonePreview"
	_preview.mesh = _box_mesh
	_preview.material_override = _preview_material
	_preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Превью живёт в мировых координатах и не наследует трансформ родителя.
	_preview.top_level = true
	_preview.visible = false
	add_child(_preview)

	_grid_mesh = ImmediateMesh.new()
	_grid_material = StandardMaterial3D.new()
	_grid_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_grid_material.albedo_color = grid_color
	_grid_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_preview_grid = MeshInstance3D.new()
	_preview_grid.name = "ZonePreviewGrid"
	_preview_grid.mesh = _grid_mesh
	_preview_grid.material_override = _grid_material
	_preview_grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_preview_grid.top_level = true
	_preview_grid.visible = false
	add_child(_preview_grid)


# --- Внутреннее: сцена ---

## Курсор над панелью VoxelHUD: прямоугольник HintPanel (панель имеет
## mouse_filter=IGNORE и hovered-контролом не является; прямоугольник работает
## и для синтетических событий, и в headless) или любой hovered Control.
func _is_over_hud(mouse_pos: Vector2) -> bool:
	var viewport := get_viewport()
	if viewport == null:
		return false
	if viewport.gui_get_hovered_control() != null:
		return true
	if _world == null:
		return false
	var hud := _world.get_node_or_null("VoxelHUD")
	if hud == null:
		return false
	var panel := hud.get_node_or_null("HintPanel") as Control
	if panel == null or not panel.is_visible_in_tree():
		return false
	return panel.get_global_rect().has_point(mouse_pos)


func _world_size() -> Vector3i:
	if _world != null:
		var adapter := _world.get_adapter()
		if adapter != null:
			return adapter.get_world_size()
	return VoxelWorld.WORLD_SIZE_VOXELS


func _get_adapter() -> VoxelWorldAdapter:
	if _world == null:
		return null
	return _world.get_adapter()


func _get_job_system() -> DigJobSystem:
	if _job_system != null and is_instance_valid(_job_system):
		return _job_system
	if _world == null:
		return null
	_job_system = _world.get_node_or_null("DigJobSystem") as DigJobSystem
	if _job_system == null:
		_job_system = _world.find_child("DigJobSystem", true, false) as DigJobSystem
	return _job_system


func _get_camera() -> Camera3D:
	if _world != null:
		var cam := _world.get_game_camera()
		if cam != null:
			return cam
	if is_inside_tree():
		return get_viewport().get_camera_3d()
	return null
