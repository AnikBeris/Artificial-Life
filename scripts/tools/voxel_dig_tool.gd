class_name VoxelDigTool
extends Node
## Инструмент тестового вырезания объёма грунта (ТЗ-world-v2 §12 Этап 2, §5.1).
##
## ЛКМ по видимой поверхности грунта: позиция мыши → луч из VoxelGameCamera
## (project_ray_origin/project_ray_normal) → adapter.raycast_surface() → hit.
## Промах (hit=false) — клик игнорируется. При попадании вырезается объём:
##   - DigShape.SPHERE (по умолчанию): adapter.dig_sphere(hit.position, dig_radius) —
##     шар с центром в точке попадания; выбран основным, т.к. даёт естественную
##     воронку/полость и совпадает с превью-сферой;
##   - DigShape.BOX (альтернатива): adapter.dig_box() кубом со стороной
##     2*dig_radius, выровненным по клеткам (удобно для ровных тоннелей/шахт).
## Превью объёма (ТЗ §5.1 «понятно, какой объём грунта будет удаляться»):
## полупрозрачный маркер MeshInstance3D (SphereMesh/BoxMesh, StandardMaterial3D
## с альфа-прозрачностью, без теней) в точке наведения; обновляется в _process,
## скрыт, когда наведения на грунт нет. Для BOX маркер центрируется по
## вырезаемому боксу клеток, КЛЭМПНУТОМУ по границам мира (тот же расчёт
## _box_bounds, что и в _dig_hit — иначе у границ превью показывало бы объём,
## который не будет вырезан); пустой бокс — превью скрыто.
## Наведение и превью не обновляются, пока курсор над панелью VoxelHUD
## (get_viewport().gui_get_hovered_control() != null или прямоугольник HintPanel).
##
## Ввод: камера — колесо/СКМ (фронтальная ортокамера, см. VoxelGameCamera),
## cutaway — C/+/-; ЛКМ — только здесь.
## Ортокамера: project_ray_origin() даёт точку на ближней плоскости в точке
## мыши, project_ray_normal() — направление (0, 0, 1); луч идёт вдоль +Z.
## Клик обрабатывается в _unhandled_input (не _input). Панель VoxelHUD не
## интерактивная (mouse_filter=IGNORE) и ввод не перехватывает, поэтому копку
## «сквозь» подсказку отсекает _is_over_hud() по прямоугольнику HintPanel.
## Координаты клика берутся из события (InputEventMouseButton.position), а не из
## get_mouse_position(): так работают и синтетические клики через
## Input.parse_input_event, и клик совпадает с моментом события.
## Все операции с грунтом — ТОЛЬКО через VoxelWorldAdapter (ТЗ §10), без VoxelTool.

enum DigShape { SPHERE, BOX }

## Радиус вырезаемого шара (м); для BOX — половина стороны куба.
@export var dig_radius: float = 2.0
## Форма вырезаемого объёма: шар (основной) или куб.
@export var dig_shape: DigShape = DigShape.SPHERE
## Максимальная дальность луча от камеры до поверхности, м.
@export var max_ray_distance: float = 200.0
## Цвет полупрозрачного маркера превью.
@export var preview_color: Color = Color(1.0, 0.85, 0.25, 0.35)

var _world: VoxelWorld
var _preview: MeshInstance3D
var _preview_material: StandardMaterial3D
var _sphere_mesh: SphereMesh
var _box_mesh: BoxMesh
## Результат последнего наведения (raycast_surface) или {} при промахе.
var _hover_hit: Dictionary = {}


func _ready() -> void:
	_world = get_parent() as VoxelWorld
	if _world == null:
		push_warning("VoxelDigTool: родитель должен быть VoxelWorld — инструмент отключён")
		set_process(false)
		return
	_build_preview()


func _process(_delta: float) -> void:
	_refresh_hover()


func _unhandled_input(event: InputEvent) -> void:
	if _world == null:
		return
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if mb.button_index != MOUSE_BUTTON_LEFT or not mb.pressed:
		return
	# Координаты клика — из события (координаты viewport), не get_mouse_position():
	# синтетические клики через Input.parse_input_event несут позицию в mb.position,
	# а get_mouse_position() в headless/без движения мыши её не отражает.
	var mouse_pos: Vector2 = mb.position
	# Свежий луч в момент клика (мышь могла сдвинуться между кадрами _process).
	_refresh_hover_at(mouse_pos)
	if _hover_hit.is_empty():
		return
	_dig_hit(_hover_hit)
	get_viewport().set_input_as_handled()
	# Превью — под обновлённую поверхность (коллизии перестроятся асинхронно,
	# следующие кадры _process подхватят новую геометрию).
	_refresh_hover_at(mouse_pos)


## Собрать маркер превью: один MeshInstance3D, меш и масштаб — по форме/радиусу.
func _build_preview() -> void:
	_sphere_mesh = SphereMesh.new()
	_sphere_mesh.radius = 1.0
	_sphere_mesh.height = 2.0
	_sphere_mesh.radial_segments = 24
	_sphere_mesh.rings = 12
	_box_mesh = BoxMesh.new()
	_box_mesh.size = Vector3.ONE
	_preview_material = StandardMaterial3D.new()
	_preview_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_preview_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_preview_material.albedo_color = preview_color
	_preview_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_preview = MeshInstance3D.new()
	_preview.name = "DigPreview"
	_preview.mesh = _sphere_mesh
	_preview.material_override = _preview_material
	_preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_preview.visible = false
	# Маркер живёт в мировых координатах и не наследует трансформ родителя.
	_preview.top_level = true
	add_child(_preview)


## Пересчитать наведение мыши: луч из камеры → adapter.raycast_surface → превью.
## Координаты мыши берутся из viewport (для hover; клик использует mb.position).
func _refresh_hover() -> void:
	_refresh_hover_at(get_viewport().get_mouse_position())


## Пересчитать наведение в заданной точке viewport. Курсор над панелью VoxelHUD —
## наведения нет, превью скрыто (под панелью грунт не вырезается и не подсвечивается).
func _refresh_hover_at(mouse_pos: Vector2) -> void:
	if _preview == null:
		return
	if _is_over_hud(mouse_pos):
		_hover_hit = {}
		_preview.visible = false
		return
	var hit := _raycast_from_mouse(mouse_pos)
	_hover_hit = hit
	if hit.is_empty():
		_preview.visible = false
		return
	_update_preview(hit)


## Луч из камеры через позицию мыши (координаты viewport). {} — нет попадания в грунт.
func _raycast_from_mouse(mouse_pos: Vector2) -> Dictionary:
	var adapter := _get_adapter()
	var camera := _get_camera()
	if adapter == null or camera == null:
		return {}
	var origin := camera.project_ray_origin(mouse_pos)
	var direction := camera.project_ray_normal(mouse_pos)
	var hit := adapter.raycast_surface(origin, direction, max_ray_distance)
	if not bool(hit.get("hit", false)):
		return {}
	return hit


## Курсор над панелью VoxelHUD: прямоугольник панели HintPanel (основная
## проверка — панель имеет mouse_filter=IGNORE и hovered-контролом не является;
## прямоугольник работает и для синтетических событий, и когда GUI ещё не знает
## о наведении) или любой hovered Control (если появятся интерактивные панели).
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


## Показать/обновить маркер превью в точке попадания. Позиция и dig_radius —
## мировые метры; бокс клеток переводится в метры умножением на VOXEL_SIZE.
func _update_preview(hit: Dictionary) -> void:
	var position: Vector3 = hit.get("position", Vector3.ZERO)
	match dig_shape:
		DigShape.BOX:
			var bounds := _box_bounds(position)
			var lo: Vector3i = bounds[0]
			var hi: Vector3i = bounds[1]
			if hi.x <= lo.x or hi.y <= lo.y or hi.z <= lo.z:
				_preview.visible = false
				return
			var extents := Vector3(hi - lo) * VoxelWorld.VOXEL_SIZE
			_preview.mesh = _box_mesh
			_preview.scale = extents
			_preview.global_position = (Vector3(lo) + Vector3(hi)) * 0.5 * VoxelWorld.VOXEL_SIZE
		DigShape.SPHERE:
			if dig_radius <= 0.0:
				_preview.visible = false
				return
			_preview.mesh = _sphere_mesh
			_preview.scale = Vector3(dig_radius, dig_radius, dig_radius)
			_preview.global_position = position
	_preview.visible = true


## Вырезать объём по попаданию (только через адаптер). Возвращает число удалённых клеток.
## Адаптер работает в воксельных единицах: метры → воксели делением на VOXEL_SIZE.
func _dig_hit(hit: Dictionary) -> int:
	var adapter := _get_adapter()
	if adapter == null:
		return 0
	var position: Vector3 = hit.get("position", Vector3.ZERO)
	match dig_shape:
		DigShape.BOX:
			var bounds := _box_bounds(position)
			var lo: Vector3i = bounds[0]
			var hi: Vector3i = bounds[1]
			if hi.x <= lo.x or hi.y <= lo.y or hi.z <= lo.z:
				return 0
			return adapter.dig_box(lo, hi)
		DigShape.SPHERE:
			if dig_radius <= 0.0:
				return 0
			var center_voxels: Vector3 = position / VoxelWorld.VOXEL_SIZE
			var radius_voxels: float = dig_radius / VoxelWorld.VOXEL_SIZE
			return adapter.dig_sphere(center_voxels, radius_voxels)
	return 0


## Сторона куба BOX в клетках (2*dig_radius м в вокселях, целое ≥ 0).
func _box_side() -> int:
	if dig_radius <= 0.0:
		return 0
	return roundi(dig_radius * 2.0 / VoxelWorld.VOXEL_SIZE)


## Клэмпнутый по границам мира бокс BOX [lo, hi) в воксельных единицах: тот же
## расчёт для превью и копки (адаптер клэмпит точно так же в dig_box). Пустой
## бокс (hi <= lo хотя бы по одной оси) означает, что вырезать нечего.
func _box_bounds(position: Vector3) -> Array[Vector3i]:
	var adapter := _get_adapter()
	var size: Vector3i = VoxelWorld.WORLD_SIZE_VOXELS if adapter == null else adapter.get_world_size()
	var side := _box_side()
	var raw_lo := _box_min(position)
	var raw_hi := raw_lo + Vector3i(side, side, side)
	var lo := Vector3i(
		clampi(raw_lo.x, 0, size.x), clampi(raw_lo.y, 0, size.y), clampi(raw_lo.z, 0, size.z))
	var hi := Vector3i(
		clampi(raw_hi.x, 0, size.x), clampi(raw_hi.y, 0, size.y), clampi(raw_hi.z, 0, size.z))
	var bounds: Array[Vector3i] = [lo, hi]
	return bounds


## Минимальная клетка куба BOX (воксельные единицы):
## [floor(pos/0.5 - r/0.5), floor(pos/0.5 - r/0.5) + side).
func _box_min(position: Vector3) -> Vector3i:
	var p: Vector3 = position / VoxelWorld.VOXEL_SIZE
	var r: float = dig_radius / VoxelWorld.VOXEL_SIZE
	return Vector3i(
		floori(p.x - r),
		floori(p.y - r),
		floori(p.z - r))


func _get_adapter() -> VoxelWorldAdapter:
	if _world == null:
		return null
	return _world.get_adapter()


func _get_camera() -> Camera3D:
	if _world != null:
		var cam := _world.get_game_camera()
		if cam != null:
			return cam
	return get_viewport().get_camera_3d()
