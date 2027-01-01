class_name DigZoneTool
extends Node
## Инструмент игрока «Раскопки / кисти» (v0.11.0 «Кисти, пещеры, лазание»;
## level-spec §7, §2, §3). Заменяет в сцене voxel_world временный VoxelDigTool
## (сам VoxelDigTool остаётся в проекте для legacy-теста test_destruct и
## старых сцен не трогает).
##
## Кисти-штампы (режим R — цикл, показывается в ModePanel и тулбаре VoxelHUD):
##   TUNNEL       «Тоннель»         — 3×3 в плоскости X/Y, глубина 2 ряда Z
##                                    (z=0..1; задний ряд z=2 — задняя стенка);
##   SMALL_CAVE   «Малая пещера»    — внутренность 5×4, глубина 4 (в мире
##                                    min(4, 3) = 3 ряда z=0..2);
##   MEDIUM_CAVE  «Средняя пещера»  — внутренность 7×6, глубина 6 (3 ряда);
##   LARGE_CAVE   «Большая пещера»  — внутренность 9×6, глубина 6 (3 ряда).
## Размеры кистей — константы DigJob (get_mode_width/height/depth), фактические
## ряды — min(глубина, world_z) (DigJob.get_mode_rows). Глубина Z клавишами
## 1/2/3 больше НЕ выбирается (depth/set_depth/get_depth оставлены как
## устаревший API для совместимости и на кисти не влияют).
##
## Якорь штампа (клетка под курсором):
##   - тоннель — 3×3 с центром в клетке курсора (anchor - 1 по X/Y);
##   - пещеры  — внутренний прямоугольник: нижняя кромка на уровне клетки
##     курсора (пол пещеры на линии курсора), центр по X — на курсоре;
##   - штамп не заходит на рамку INDESTRUCTIBLE/вне мира/оболочку чужой пещеры
##     (иначе красный/запрет, задание не создаётся).
##
## Управление:
##   - ЛКМ — поставить кисть (штамп) в точку под курсором: клик = один штамп;
##     drag ЛКМ — штампы с шагом, равным размеру кисти, без дублей;
##   - ПКМ / Esc — отменить выделение (задание не создаётся);
##   - R — цикл кистей; G — инструмент «Копание» (кисть Тоннель 3×3×2);
##   - X / Delete — cancel_last_pending_job (последнее невыполненное задание);
##   - клики/клавиши над панелями VoxelHUD (HintPanel, ModePanel, ToolPanel —
##     VoxelHUD.is_point_over_hud()) выделение не начинают.
##
## Превью штампа (под курсором / во время выделения):
##   - ZonePreview — полупрозрачный BoxMesh габаритов штампа (пещера — вместе с
##     оболочкой): ЗЕЛЁНЫЙ, если штамп можно поставить, КРАСНЫЙ — если запрещён;
##   - ZonePreviewGrid — каркас ImmediateMesh: сетка клеток на передней грани
##     z=0, контур каждого ряда Z и 4 ребра вдоль Z (зелёный/красный);
##   - ZonePreviewCells — ImmediateMesh цветных квадов по клеткам штампа:
##     зелёный — клетки, которые будут выкопаны и доступны; жёлтый — копаемые,
##     но сейчас недоступные (станут доступны после подхода); красный —
##     неразрушимая порода/рамка/вне мира/уже выкопанный тоннель/пересечение с
##     оболочкой пещеры/оболочка пещеры; AIR — без подсветки.
##   Основной акцент — зелёная зона раскопки; объём и квады видны с
##   ортографической камеры под наклоном 30° (квады чуть впереди передней грани
##   клеток, BoxMesh сдвинут на 1 см к камере).
##
## Классификация/API (v0.11.0):
##   classify_cells(anchor, mode) -> Dictionary (см. описание метода);
##   get_stamp_cells(anchor, mode), get_preview_classification(),
##   get_preview_states(), get_preview_colors(), get_preview_materials();
##   постановка: begin_selection/update_selection/finish_selection (ЛКМ),
##   stamp_at(cell), stamp_at_screen(screen_pos);
##   режимы: set_mode/get_mode/cycle_mode/select_dig_tool, get_mode_width/
##   height/depth/rows/name/size_text/text/tool_id;
##   устаревшее: set_depth/get_depth, resolve_rows/resolve_z_start,
##   get_volume_cells(rect, mode, depth, z_start).
##
## Ввод не конфликтует с камерой (колесо — зум, СКМ — панорама, [ ] /
## PageUp/PageDown — наклон) и CutawayController (C, +/−): инструмент
## обрабатывает ЛКМ/ПКМ/Esc/G/R/X/Delete в _unhandled_input.

## Допустимая глубина раскопки по Z (устаревший API, ряды от переднего).
const DEPTH_MIN := 1
const DEPTH_MAX := 3
## Нет клетки (промах луча / нет камеры).
const INVALID_CELL_XY := Vector2i(-1, -1)
## Нет клетки поверхности (Vector3i-вариант INVALID_CELL_XY).
const INVALID_CELL := Vector3i(-1, -1, -1)
## Луч параллелен плоскости z = 0 (|d.z| < eps) — промах fallback-проекции.
const RAY_PARALLEL_EPS := 0.0001
## Максимальная дистанция луча по поверхности, метры.
const RAY_MAX_DISTANCE := 500.0
## Размер вокселя (дублирует VoxelWorld.VOXEL_SIZE для читаемости формул).
const VOXEL_SIZE: float = VoxelWorld.VOXEL_SIZE

## Классификация клетки штампа для превью (v0.10.0/v0.11.0).
enum CellState {
	AIR,          ## пустота — копать нечего (в превью не подсвечивается).
	ACCESSIBLE,   ## копаемый материал + есть доступный подход (ЗЕЛЁНЫЙ).
	INACCESSIBLE, ## копаемый материал, но подхода сейчас нет (ЖЁЛТЫЙ).
	FORBIDDEN,    ## раскопка запрещена: INDESTRUCTIBLE/рамка/вне мира/запрет (КРАСНЫЙ).
}

## Цвета превью клеток: зелёный — доступно и будет выкопано, жёлтый — недоступно
## сейчас, красный — запрещено/неразрушимая оболочка.
const COLOR_ACCESSIBLE := Color(0.18, 0.92, 0.28, 0.88)
const COLOR_INACCESSIBLE := Color(1.00, 0.85, 0.10, 0.88)
const COLOR_FORBIDDEN := Color(0.95, 0.15, 0.12, 0.88)

## Устаревшая глубина раскопки по Z (клавиши 1/2/3 больше не меняют; на кисти
## не влияет — оставлено для совместимости API).
@export var depth: int = 1
## Текущая кисть-режим (клавиша R — цикл): TUNNEL/SMALL_CAVE/MEDIUM_CAVE/LARGE_CAVE.
@export var mode: DigJob.Mode = DigJob.Mode.TUNNEL
## Цвет полупрозрачного объёма превью (яркий зелёный — основной акцент).
@export var preview_color: Color = Color(0.15, 0.85, 0.30, 0.30)
## Цвет объёма превью, когда штамп поставить нельзя (красный).
@export var preview_forbidden_color: Color = Color(0.95, 0.15, 0.12, 0.26)
## Цвет каркасной сетки превью (зелёный).
@export var grid_color: Color = Color(0.35, 1.0, 0.45, 0.95)
## Цвет каркасной сетки запрещённого штампа (красный).
@export var grid_forbidden_color: Color = Color(1.0, 0.30, 0.25, 0.95)

## Изменён режим-кисть (R / G / клик по иконке тулбара / set_mode).
signal mode_changed(mode: int)

var _world: VoxelWorld
var _job_system: DigJobSystem
## Идёт ли выделение (ЛКМ зажата от press до release).
var _selecting: bool = false
## Клетка-якорь в начале жеста (press) и текущая клетка-якорь под курсором.
var _start_cell: Vector2i = INVALID_CELL_XY
var _current_anchor: Vector2i = INVALID_CELL_XY
## Клетка под курсором (hover-превью штампа).
var _hover_cell: Vector2i = INVALID_CELL_XY
var _has_hover: bool = false
## Последнее созданное задание (для отладки/зондов; null — не создавалось).
var _last_job: DigJob
## Последняя классификация клеток превью (результат classify_cells).
var _classification: Dictionary = {}
## Штампы, поставленные в текущем жесте drag: anchor → true и anchor → DigJob
## (без дублей: один и тот же якорь не штампуется дважды).
var _stamped_anchors: Dictionary = {}
var _stamped_jobs: Dictionary = {}
var _last_stamp_anchor: Vector2i = INVALID_CELL_XY

var _preview: MeshInstance3D
var _preview_grid: MeshInstance3D
var _preview_cells: MeshInstance3D
var _preview_material: StandardMaterial3D
var _grid_material: StandardMaterial3D
var _cells_material: StandardMaterial3D
var _box_mesh: BoxMesh
var _grid_mesh: ImmediateMesh
var _cells_mesh: ImmediateMesh
## Последний показанный штамп (якорь/режим/ряды/valid/версия графа/ступни
## гномов) — чтобы не перестраивать меш каждый кадр, когда ничего не изменилось.
var _shown_anchor: Vector2i = INVALID_CELL_XY
var _shown_mode: int = -1
var _shown_rows: int = -1
var _shown_valid: bool = false
var _shown_graph_version: int = -2
var _shown_occupancy_sig: int = 0
var _shown_feet: Array[Vector3i] = []
## Кеш достижимых множеств графа от позиций гномов (ключ — версия графа и
## клетки ступней гномов).
var _reach_cache_version: int = -2
var _reach_cache_feet: Array[Vector3i] = []
var _reach_cache_sets: Array[Dictionary] = []


func _ready() -> void:
	_world = get_parent() as VoxelWorld
	if _world == null:
		push_warning("DigZoneTool: родитель должен быть VoxelWorld — инструмент отключён")
		set_process(false)
		return
	depth = clampi(depth, DEPTH_MIN, DEPTH_MAX)
	mode = _normalize_mode(int(mode))
	_build_preview()
	call_deferred("_update_hud_mode")


func _process(_delta: float) -> void:
	if _preview == null:
		return
	# Во время выделения hover-клетка не пересчитывается (выделение важнее), но
	# превью всё равно обновляется — цвета зависят от текущих позиций гномов.
	if not _selecting:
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
		# physical_keycode — чтобы клавиши работали независимо от раскладки.
		var code: int = key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
		match code:
			KEY_G:
				select_dig_tool()
				get_viewport().set_input_as_handled()
			KEY_R:
				cycle_mode()
				get_viewport().set_input_as_handled()
			KEY_X, KEY_DELETE:
				cancel_last_pending_job()
				get_viewport().set_input_as_handled()
			KEY_ESCAPE:
				if _selecting:
					cancel_selection()
					get_viewport().set_input_as_handled()


# --- Программный API: выделение/штампы ---

## Клетка XY (воксели [0..127]×[0..95]) под экранной точкой: луч камеры
## попадает в реальную видимую поверхность грунта (VoxelWorldAdapter.
## raycast_surface — учитывает наклон камеры и cutaway), из клетки поверхности
## берутся X/Y и клэмпятся по миру. Fallback при промахе луча по поверхности —
## проекция на плоскость z = 0 с клампом. INVALID_CELL_XY — нет камеры / нет
## пересечения с плоскостью z = 0 (луч параллелен / позади).
func cell_at_screen(screen_pos: Vector2) -> Vector2i:
	var cell := _surface_cell_at_screen(screen_pos)
	if cell == INVALID_CELL:
		return INVALID_CELL_XY
	var size: Vector3i = _world_size()
	return Vector2i(
		clampi(cell.x, 0, size.x - 1),
		clampi(cell.y, 0, size.y - 1))


## Начать выделение-штамп в экранной точке (ЛКМ press / программно). false —
## курсор над панелью VoxelHUD или точка не проецируется ни на поверхность,
## ни на плоскость z = 0. Запоминает клетку-якорь; штамп ставится в
## finish_selection (клик) или по шагу кисти при drag (update_selection).
func begin_selection(screen_pos: Vector2) -> bool:
	if _is_over_hud(screen_pos):
		return false
	var hit := _surface_cell_at_screen(screen_pos)
	if hit == INVALID_CELL:
		return false
	var anchor := _clamped_xy(hit)
	_selecting = true
	_start_cell = anchor
	_current_anchor = anchor
	_stamped_anchors.clear()
	_stamped_jobs.clear()
	_last_stamp_anchor = INVALID_CELL_XY
	_has_hover = false
	_refresh_preview()
	return true


## Обновить конец выделения (движение мыши при зажатой ЛКМ / программно).
## При drag ЛКМ штампы ставятся с шагом, равным размеру кисти (без дублей).
func update_selection(screen_pos: Vector2) -> void:
	if not _selecting:
		return
	var hit := _surface_cell_at_screen(screen_pos)
	if hit == INVALID_CELL:
		return
	_current_anchor = _clamped_xy(hit)
	_maybe_stamp_during_drag(_current_anchor)
	_refresh_preview()


## Завершить выделение (ЛКМ release / программно): клик без движения ставит
## один штамп в якорь; при drag штамп в точке отпускания ставится, если он ещё
## не ставился. Возвращает созданное задание (null — штамп запрещён/пуст).
func finish_selection() -> DigJob:
	if not _selecting:
		return null
	_selecting = false
	var anchor: Vector2i = _current_anchor
	var job: DigJob = null
	if anchor != INVALID_CELL_XY:
		job = _stamp_drag_anchor(anchor)
	_start_cell = INVALID_CELL_XY
	_current_anchor = INVALID_CELL_XY
	_stamped_anchors.clear()
	_stamped_jobs.clear()
	_last_stamp_anchor = INVALID_CELL_XY
	_refresh_preview()
	return job


## Отменить выделение (ПКМ/Esc / программно): задание не создаётся.
func cancel_selection() -> void:
	_selecting = false
	_start_cell = INVALID_CELL_XY
	_current_anchor = INVALID_CELL_XY
	_stamped_anchors.clear()
	_stamped_jobs.clear()
	_last_stamp_anchor = INVALID_CELL_XY
	_has_hover = false
	_refresh_preview()


## Поставить кисть (штамп) в клетку XY (клэмп по миру): создаёт задание
## (тоннель — остаток копаемых клеток 3×3×2; пещера — оболочка/основание +
## задание на внутренний объём) через DigJobSystem.create_brush_job().
## Возвращает Job или null (штамп запрещён/нечего копать).
func stamp_at(cell: Vector2i) -> DigJob:
	if _world == null:
		return null
	var job_system := _get_job_system()
	if job_system == null:
		return null
	var anchor := _clamp_xy(cell)
	var job: DigJob = job_system.create_brush_job(anchor, int(mode))
	_last_job = job
	return job


## Поставить кисть в точку экрана (луч → клетка → stamp_at).
func stamp_at_screen(screen_pos: Vector2) -> DigJob:
	if _is_over_hud(screen_pos):
		return null
	var cell := cell_at_screen(screen_pos)
	if cell == INVALID_CELL_XY:
		return null
	return stamp_at(cell)


## Устаревший API: установить глубину (кламп 1..3). На кисти не влияет —
## глубина задаётся кистью (TUNNEL 2, пещеры 4/6/6 → min с world_z).
func set_depth(value: int) -> void:
	depth = clampi(value, DEPTH_MIN, DEPTH_MAX)
	_refresh_preview()


## Устаревший API: текущая глубина (1..3).
func get_depth() -> int:
	return depth


## Установить кисть-режим (TUNNEL/SMALL_CAVE/MEDIUM_CAVE/LARGE_CAVE;
## недопустимое → TUNNEL), обновить превью и HUD (ModePanel + тулбар).
func set_mode(value: int) -> void:
	var next_mode: DigJob.Mode = _normalize_mode(value)
	var changed: bool = mode != next_mode
	if changed:
		mode = next_mode
		_refresh_preview()
		mode_changed.emit(int(mode))
	_update_hud_mode()


## Текущий режим-кисть.
func get_mode() -> DigJob.Mode:
	return mode


## Переключить кисть по кругу:
## TUNNEL → SMALL_CAVE → MEDIUM_CAVE → LARGE_CAVE → TUNNEL.
func cycle_mode() -> void:
	match mode:
		DigJob.Mode.TUNNEL:
			set_mode(DigJob.Mode.SMALL_CAVE)
		DigJob.Mode.SMALL_CAVE:
			set_mode(DigJob.Mode.MEDIUM_CAVE)
		DigJob.Mode.MEDIUM_CAVE:
			set_mode(DigJob.Mode.LARGE_CAVE)
		_:
			set_mode(DigJob.Mode.TUNNEL)


## Инструмент «Копание» (горячая клавиша G / кнопка DigButton): кисть Тоннель
## 3×3×2; синхронизирует HUD (подсветка активной кнопки, ModePanel).
func select_dig_tool() -> void:
	set_mode(DigJob.Mode.TUNNEL)


## Ширина текущей кисти в вокселях (3/5/7/9).
func get_mode_width() -> int:
	return DigJob.get_mode_width(int(mode))


## Высота текущей кисти в вокселях (3/4/6/6).
func get_mode_height() -> int:
	return DigJob.get_mode_height(int(mode))


## Глубина текущей кисти по Z (параметр кисти: 2/4/6/6).
func get_mode_depth() -> int:
	return DigJob.get_mode_depth(int(mode))


## Фактические ряды Z текущей кисти: min(глубина кисти, world_z).
func get_mode_rows() -> int:
	var size: Vector3i = _world_size()
	return DigJob.get_mode_rows(int(mode), size.z)


## Русское имя текущей кисти («Тоннель»/«Малая пещера»/...).
func get_mode_name() -> String:
	return DigJob.get_mode_name(int(mode))


## Размеры текущей кисти «Ш×В×Г» вокселей: «3×3×2», «5×4×4», «7×6×6», «9×6×6».
func get_mode_size_text() -> String:
	return DigJob.get_mode_size_text(int(mode))


## Строка кисти для HUD/ModePanel: «Кисть: Тоннель (3×3×2 вокс.)».
func get_mode_text() -> String:
	return "Кисть: %s (%s вокс.)" % [get_mode_name(), get_mode_size_text()]


## Идентификатор кнопки тулбара VoxelHUD для текущей кисти.
func get_mode_tool_id() -> String:
	return VoxelHUD.mode_to_tool_id(int(mode))


## Отменить последнее невыполненное задание игрока (X/Delete / кнопка
## CancelButton): делегирует DigJobSystem.cancel_last_pending_job()
## (PENDING/ASSIGNED/SUSPENDED; работающий гном в MOVING/DIGGING не трогается).
## Возвращает отменённое задание или null.
func cancel_last_pending_job() -> DigJob:
	var job_system := _get_job_system()
	if job_system == null:
		return null
	return job_system.cancel_last_pending_job()


## Идёт ли сейчас выделение (ЛКМ зажата).
func is_selecting() -> bool:
	return _selecting


## Прямоугольник внутреннего объёма текущего штампа (клетки XY; пустой Rect2i,
## если выделения нет).
func get_selection_rect() -> Rect2i:
	if not _selecting or _current_anchor == INVALID_CELL_XY:
		return Rect2i()
	var origin: Vector2i = DigJob.get_stamp_origin(_current_anchor, int(mode))
	return Rect2i(origin, Vector2i(get_mode_width(), get_mode_height()))


## Последнее созданное задание (null — ещё не создавалось).
func get_last_job() -> DigJob:
	return _last_job


## Узел превью-объёма (для отладки/зондов).
func get_preview() -> MeshInstance3D:
	return _preview


## Узел каркаса превью (ZonePreviewGrid).
func get_preview_grid_node() -> MeshInstance3D:
	return _preview_grid


## Узел цветного оверлея клеток превью (ZonePreviewCells).
func get_preview_cells_node() -> MeshInstance3D:
	return _preview_cells


# --- Классификация клеток штампа и объём ---

## Число рядов Z для глубины depth_rows в мире высотой size_z: min(depth, size.z)
## (устаревший API; глубина клампится в 1..3, блок рядов обязан влезть в мир).
static func resolve_rows(depth_rows: int, size_z: int) -> int:
	var world_z: int = maxi(1, size_z)
	return clampi(clampi(depth_rows, DEPTH_MIN, DEPTH_MAX), 1, world_z)


## Ряд Z начала блока раскопки (устаревший API P1-1): блок из depth_rows рядов,
## начинающийся у ряда hit_z, сдвигается внутрь мира так, чтобы влезть целиком:
## z_start ∈ [0, max(0, size_z - resolve_rows)].
static func resolve_z_start(hit_z: int, depth_rows: int, size_z: int) -> int:
	var rows: int = resolve_rows(depth_rows, size_z)
	return clampi(hit_z, 0, maxi(0, maxi(1, size_z) - rows))


## Устаревший расчёт объёма раскопки (прямоугольник XY × высота режима ×
## depth рядов Z от hit_z). Используется get_volume_cells (совместимость API).
func _resolve_volume(rect: Rect2i, p_mode: int, p_depth: int, hit_z: int = 0,
		include_cells: bool = true) -> Dictionary:
	var size: Vector3i = _world_size()
	var mode_height: int = DigJob.get_mode_height(_normalize_mode(p_mode))
	var volume: Dictionary = {
		"valid": false,
		"rect": rect,
		"x_min": 0,
		"x_max": 0,
		"bottom": 0,
		"top": 0,
		"height": mode_height,
		"visible_height": 0,
		"z_start": 0,
		"rows": 0,
		"cells": [],
	}
	if rect.size.x <= 0 or rect.size.y <= 0:
		return volume
	if p_depth < DEPTH_MIN or p_depth > DEPTH_MAX:
		return volume
	if size.x <= 0 or size.y <= 0 or size.z <= 0:
		return volume
	var x_min: int = clampi(rect.position.x, 0, size.x - 1)
	var x_max: int = clampi(rect.position.x + rect.size.x - 1, 0, size.x - 1)
	var bottom: int = clampi(rect.position.y, 0, size.y - 1)
	var rows: int = resolve_rows(p_depth, size.z)
	var z_start: int = resolve_z_start(hit_z, p_depth, size.z)
	volume["valid"] = true
	volume["x_min"] = x_min
	volume["x_max"] = x_max
	volume["bottom"] = bottom
	volume["top"] = bottom + mode_height - 1
	volume["visible_height"] = clampi(mode_height, 1, size.y - bottom)
	volume["z_start"] = z_start
	volume["rows"] = rows
	if not include_cells:
		return volume
	var cells: Array[Vector3i] = []
	for z in range(z_start, z_start + rows):
		for x in range(x_min, x_max + 1):
			for y in range(bottom, bottom + mode_height):
				cells.append(Vector3i(x, y, z))
	volume["cells"] = cells
	return volume


## Устаревший API: клетки объёма раскопки (прямоугольник XY × высота режима ×
## p_depth рядов Z). Для кистей используйте classify_cells(anchor, mode) /
## get_stamp_cells(anchor, mode).
func get_volume_cells(rect: Rect2i, p_mode: int, p_depth: int, z_start: int = 0) -> Array[Vector3i]:
	return _typed_cells(_resolve_volume(rect, p_mode, p_depth, z_start, true).get("cells", []))


## Клетки внутреннего объёма штампа кисти (цель раскопки, без оболочки):
## TUNNEL — 3×3×rows; пещеры — внутренний прямоугольник W×H × rows.
func get_stamp_cells(anchor: Vector2i, p_mode: int = -1) -> Array[Vector3i]:
	var use_mode: int = int(mode) if p_mode < 0 else int(_normalize_mode(p_mode))
	var info: Dictionary = _analyze_stamp(anchor, use_mode)
	return _typed_cells(info.get("interior_cells", []))


## Классифицировать клетки штампа кисти с якорем anchor (клетка XY под
## курсором) и режимом p_mode (-1 — текущий mode). Возвращает Dictionary:
##   "anchor", "mode", "mode_name", "is_cave",
##   "valid": bool — штамп можно поставить; "reason": "" | "not_ready" |
##        "out_of_world" | "indestructible" | "already_dug" | "occupied" |
##        "no_opening" | "no_cells",
##   "width_cells"/"height_cells"/"brush_depth" — размеры кисти,
##   "rows" — фактические ряды Z, "depth" = rows, "z_start" = 0,
##   "x_min"/"x_max"/"y_min"/"y_max" — внутренний прямоугольник,
##   "footprint_min"/"footprint_max" — габарит штампа с оболочкой,
##   "rect" — Rect2i внутреннего прямоугольника,
##   "cells" — все клетки штампа (внутренность + оболочка пещеры),
##   "interior_cells", "shell_cells", "opening_cells", "write_shell_cells",
##   "base_cells", "job_cells" — списки клеток,
##   "states": Dictionary (Vector3i → CellState) по всем cells,
##   "colors": Dictionary (Vector3i → Color; только у не-AIR клеток),
##   "materials": Dictionary (Vector3i → int ID материала / NO_MATERIAL),
##   "accessible_cells"/"inaccessible_cells"/"forbidden_cells"/"air_cells",
##   "counts": {"accessible","inaccessible","forbidden","air"}.
## Правила цветов: штамп нельзя поставить (valid=false) → все клетки красные;
## оболочка/основание пещеры (кроме проёмов) — красные; проёмы — AIR (без
## подсветки); копаемые клетки задания (job_cells): доступные — зелёные,
## недоступные — жёлтые; AIR — без подсветки; копаемые клетки, занятые
## незавершённым заданием (тоннель) — красные.
func classify_cells(anchor: Vector2i, p_mode: int = -1) -> Dictionary:
	var use_mode: int = int(mode) if p_mode < 0 else int(_normalize_mode(p_mode))
	var info: Dictionary = _analyze_stamp(anchor, use_mode)
	var cells: Array[Vector3i] = _typed_cells(info.get("cells", []))
	var interior: Array[Vector3i] = _typed_cells(info.get("interior_cells", []))
	var shell: Array[Vector3i] = _typed_cells(info.get("shell_cells", []))
	var openings: Array[Vector3i] = _typed_cells(info.get("opening_cells", []))
	var write_shell: Array[Vector3i] = _typed_cells(info.get("write_shell_cells", []))
	var base_cells: Array[Vector3i] = _typed_cells(info.get("base_cells", []))
	var job_cells: Array[Vector3i] = _typed_cells(info.get("job_cells", []))
	var valid: bool = bool(info.get("valid", false))
	var opening_set: Dictionary = {}
	for cell: Vector3i in openings:
		opening_set[cell] = true
	var job_set: Dictionary = {}
	for cell: Vector3i in job_cells:
		job_set[cell] = true
	var shell_set: Dictionary = {}
	for cell: Vector3i in shell:
		shell_set[cell] = true
	var adapter := _get_adapter()
	var graph := _get_graph()
	var reach_sets: Array[Dictionary] = _get_reachable_sets(graph)
	var states: Dictionary = {}
	var colors: Dictionary = {}
	var materials: Dictionary = {}
	var accessible_cells: Array[Vector3i] = []
	var inaccessible_cells: Array[Vector3i] = []
	var forbidden_cells: Array[Vector3i] = []
	var air_cells: Array[Vector3i] = []
	for cell: Vector3i in cells:
		var material: int = VoxelWorldAdapter.NO_MATERIAL
		if adapter != null and _is_inside_world(cell):
			material = adapter.get_material(cell)
		materials[cell] = material
		var cell_state: CellState = CellState.FORBIDDEN
		if not valid:
			cell_state = CellState.FORBIDDEN
		elif shell_set.has(cell) and not opening_set.has(cell):
			# Оболочка/основание пещеры — неразрушимая порода.
			cell_state = CellState.FORBIDDEN
		elif opening_set.has(cell):
			# Проём пещеры — остаётся AIR, без подсветки.
			cell_state = CellState.AIR
		elif job_set.has(cell):
			if _is_cell_accessible(graph, reach_sets, cell):
				cell_state = CellState.ACCESSIBLE
			else:
				cell_state = CellState.INACCESSIBLE
		elif material == MaterialDefs.AIR:
			cell_state = CellState.AIR
		else:
			# Копаемая клетка, но не в job (занята незавершённым заданием) или
			# некопаемый материал — запрещено.
			cell_state = CellState.FORBIDDEN
		states[cell] = cell_state
		match cell_state:
			CellState.AIR:
				air_cells.append(cell)
			CellState.ACCESSIBLE:
				accessible_cells.append(cell)
				colors[cell] = COLOR_ACCESSIBLE
			CellState.INACCESSIBLE:
				inaccessible_cells.append(cell)
				colors[cell] = COLOR_INACCESSIBLE
			_:
				forbidden_cells.append(cell)
				colors[cell] = COLOR_FORBIDDEN
	var counts: Dictionary = {
		"accessible": accessible_cells.size(),
		"inaccessible": inaccessible_cells.size(),
		"forbidden": forbidden_cells.size(),
		"air": air_cells.size(),
	}
	var w: int = int(info.get("width_cells", 0))
	var h: int = int(info.get("height_cells", 0))
	var x_min: int = int(info.get("x_min", 0))
	var y_min: int = int(info.get("y_min", 0))
	return {
		"anchor": anchor,
		"valid": valid,
		"reason": String(info.get("reason", "")),
		"mode": use_mode,
		"mode_name": DigJob.get_mode_name(use_mode),
		"is_cave": bool(info.get("is_cave", false)),
		"width_cells": w,
		"height_cells": h,
		"brush_depth": int(info.get("brush_depth", 0)),
		"depth": int(info.get("depth", 0)),
		"rows": int(info.get("rows", 0)),
		"z_start": int(info.get("z_start", 0)),
		"x_min": x_min,
		"x_max": int(info.get("x_max", 0)),
		"y_min": y_min,
		"y_max": int(info.get("y_max", 0)),
		"footprint_min": info.get("footprint_min", Vector2i(x_min, y_min)),
		"footprint_max": info.get("footprint_max", Vector2i(x_min + w - 1, y_min + h - 1)),
		"rect": Rect2i(x_min, y_min, w, h),
		"cells": cells,
		"interior_cells": interior,
		"shell_cells": shell,
		"opening_cells": openings,
		"write_shell_cells": write_shell,
		"base_cells": base_cells,
		"job_cells": job_cells,
		"states": states,
		"colors": colors,
		"materials": materials,
		"accessible_cells": accessible_cells,
		"inaccessible_cells": inaccessible_cells,
		"forbidden_cells": forbidden_cells,
		"air_cells": air_cells,
		"counts": counts,
	}


## Полная классификация последнего показанного превью (пустой словарь, если
## превью скрыто).
func get_preview_classification() -> Dictionary:
	return _classification


## Классификация клеток последнего превью: Vector3i → CellState.
func get_preview_states() -> Dictionary:
	var states: Dictionary = _classification.get("states", {})
	return states


## Цвета клеток последнего превью: Vector3i → Color (зелёный/жёлтый/красный).
func get_preview_colors() -> Dictionary:
	var colors: Dictionary = _classification.get("colors", {})
	return colors


## Материалы клеток последнего превью: Vector3i → int (ID материала).
func get_preview_materials() -> Dictionary:
	var materials: Dictionary = _classification.get("materials", {})
	return materials


# --- Внутреннее: выделение и превью ---

## Анализ штампа через DigJobSystem (при отсутствии узла — временный экземпляр
## без адаптера: вернёт геометрию и reason = not_ready).
func _analyze_stamp(anchor: Vector2i, mode_value: int) -> Dictionary:
	var job_system := _get_job_system()
	if job_system != null:
		return job_system.analyze_stamp(anchor, mode_value)
	var temp := DigJobSystem.new()
	var info: Dictionary = temp.analyze_stamp(anchor, mode_value)
	temp.free()
	return info


## Типизированная копия списка клеток из Dictionary.
func _typed_cells(raw: Variant) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if raw is Array:
		for item: Variant in (raw as Array):
			if item is Vector3i:
				result.append(item as Vector3i)
	return result


## Поставить штампы при drag ЛКМ: первый штамп — в стартовый якорь (когда
## курсор сместился на шаг штампа), далее — каждый раз, когда якорь отошёл от
## последнего УСПЕШНОГО штампа на шаг; один якорь — один штамп (без дублей).
## P2-1: шаг считается по габариту штампа с оболочкой (для пещер
## (w+2)×(h+2)), иначе соседние пещеры перекрываются оболочкой и отклоняются.
## _last_stamp_anchor сдвигается только при успешном штампе (job != null).
func _maybe_stamp_during_drag(anchor: Vector2i) -> void:
	var reference: Vector2i = _last_stamp_anchor
	if reference == INVALID_CELL_XY:
		reference = _start_cell
	if anchor == reference or not _drag_step_reached(reference, anchor):
		return
	if _last_stamp_anchor == INVALID_CELL_XY and not _stamped_anchors.has(_start_cell):
		# Первый шаг драга: сначала штамп в стартовом якоре.
		var start_job: DigJob = _stamp_drag_anchor(_start_cell)
		if start_job != null:
			return
	_stamp_drag_anchor(anchor)


## Курсор при drag сместился от from к to не меньше чем на шаг штампа: для
## тоннеля — 3×3 (внутренность), для пещер — footprint с оболочкой
## (DigJob.get_footprint_size: (w+2)×(h+2)).
func _drag_step_reached(from: Vector2i, to: Vector2i) -> bool:
	var footprint: Vector2i = DigJob.get_footprint_size(int(mode))
	var step_x: int = maxi(1, footprint.x)
	var step_y: int = maxi(1, footprint.y)
	return absi(to.x - from.x) >= step_x or absi(to.y - from.y) >= step_y


## Поставить штамп в якорь в рамках текущего drag (без дублей). Возвращает
## созданное задание (null — штамп запрещён/пуст); _last_stamp_anchor сдвигается
## только при успешном штампе (P2-1).
func _stamp_drag_anchor(anchor: Vector2i) -> DigJob:
	if _stamped_jobs.has(anchor):
		return _stamped_jobs[anchor] as DigJob
	_stamped_anchors[anchor] = true
	var job: DigJob = stamp_at(anchor)
	_stamped_jobs[anchor] = job
	if job != null:
		_last_stamp_anchor = anchor
	return job


## Клетка реальной поверхности под экранной точкой (Vector3i: x, y, z-ряд).
## Луч камеры → VoxelWorldAdapter.raycast_surface (наклон камеры + cutaway).
## Если луч не попал в поверхность (небо/пустота/мир не загружен) — fallback:
## проекция на плоскость z = 0 (t = -o.z / d.z, кламп по миру).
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


func _clamp_xy(cell: Vector2i) -> Vector2i:
	var size: Vector3i = _world_size()
	return Vector2i(
		clampi(cell.x, 0, size.x - 1),
		clampi(cell.y, 0, size.y - 1))


func _is_inside_world(cell: Vector3i) -> bool:
	var size: Vector3i = _world_size()
	return cell.x >= 0 and cell.y >= 0 and cell.z >= 0 \
		and cell.x < size.x and cell.y < size.y and cell.z < size.z


func _update_hover(mouse_pos: Vector2) -> void:
	if _is_over_hud(mouse_pos):
		_has_hover = false
		return
	var hit := _surface_cell_at_screen(mouse_pos)
	if hit == INVALID_CELL:
		_has_hover = false
		return
	_hover_cell = _clamped_xy(hit)
	_has_hover = true


## Перестроить превью по текущему состоянию: выделение → штамп в текущем якоре;
## иначе якорь под курсором; иначе скрыть.
func _refresh_preview() -> void:
	if _preview == null:
		return
	if _selecting and _current_anchor != INVALID_CELL_XY:
		_show_stamp_preview(_current_anchor)
	elif _has_hover:
		_show_stamp_preview(_hover_cell)
	else:
		_hide_preview()


## Скрыть превью и сбросить классификацию.
func _hide_preview() -> void:
	_preview.visible = false
	_preview_grid.visible = false
	_preview_cells.visible = false
	_classification = {}
	_shown_anchor = INVALID_CELL_XY
	_shown_mode = -1
	_shown_rows = -1
	_shown_valid = false
	_shown_graph_version = -2
	_shown_occupancy_sig = 0
	_shown_feet.clear()


## Подпись занятости клеток незавершёнными заданиями (P2-6/P2-7a): меняется
## при создании/отмене/завершении задания, разрушении клеток, резервах.
## Входит в ключ кеша превью, чтобы отмена задания (X) без движения мыши
## перестроила превью (красная сетка → зелёная и наоборот).
func _occupancy_signature() -> int:
	var job_system := _get_job_system()
	if job_system == null:
		return 0
	var sig: int = 0
	for job: DigJob in job_system.jobs:
		if job == null or job.is_finished():
			continue
		sig = (sig * 31 + job.id * 7 + int(job.state) * 13 \
			+ job.cells.size() * 17 + job.done_count * 19 \
			+ job.cell_claims.size() * 23) & 0x7fffffff
	return sig


## Показать превью штампа кисти с якорем anchor: BoxMesh габаритов штампа
## (зелёный/красный), каркас и цветные квады клеток. P2-6/P2-7a: ключ кеша
## проверяется ДО classify_cells/analyze_stamp — (якорь, режим, версия графа,
## подпись занятости клеток заданиями, ступни гномов). При попадании в кеш
## классификация не пересчитывается (reason/valid/states выводятся из ключа).
func _show_stamp_preview(anchor: Vector2i) -> void:
	if _preview == null:
		return
	var graph := _get_graph()
	var graph_version: int = graph.version if graph != null else -1
	var feet: Array[Vector3i] = _reach_feet_cells(graph)
	var occupancy_sig: int = _occupancy_signature()
	if _preview.visible and _preview_grid.visible and _preview_cells.visible \
			and _shown_anchor == anchor and _shown_mode == int(mode) \
			and _shown_graph_version == graph_version \
			and _shown_occupancy_sig == occupancy_sig \
			and _shown_feet == feet and not _classification.is_empty():
		return
	var classification: Dictionary = classify_cells(anchor, int(mode))
	var reason: String = String(classification.get("reason", ""))
	if reason == "not_ready":
		_hide_preview()
		return
	var valid: bool = bool(classification.get("valid", false))
	var rows: int = int(classification.get("rows", 1))
	_shown_anchor = anchor
	_shown_mode = int(mode)
	_shown_rows = rows
	_shown_valid = valid
	_shown_graph_version = graph_version
	_shown_occupancy_sig = occupancy_sig
	_shown_feet = feet
	_classification = classification
	var fp_min: Vector2i = classification.get("footprint_min", Vector2i.ZERO)
	var fp_max: Vector2i = classification.get("footprint_max", Vector2i.ZERO)
	var width_cells: int = fp_max.x - fp_min.x + 1
	var height_cells: int = fp_max.y - fp_min.y + 1
	var width_m: float = float(width_cells) * VOXEL_SIZE
	var height_m: float = float(height_cells) * VOXEL_SIZE
	var depth_m: float = float(rows) * VOXEL_SIZE
	# Полупрозрачный объём: BoxMesh единичного размера, масштаб = габариты
	# штампа, центр — середина объёма; сдвиг на 1 см к камере, чтобы объём был
	# хорошо виден на фоне грунта с ортокамеры (наклон 30°).
	_preview.scale = Vector3(width_m, height_m, depth_m)
	_preview.global_position = Vector3(
		(float(fp_min.x) + float(width_cells) * 0.5) * VOXEL_SIZE,
		(float(fp_min.y) + float(height_cells) * 0.5) * VOXEL_SIZE,
		float(rows) * 0.5 * VOXEL_SIZE - 0.01)
	_preview_material.albedo_color = preview_color if valid else preview_forbidden_color
	_grid_material.albedo_color = grid_color if valid else grid_forbidden_color
	_preview.visible = true
	_rebuild_grid(fp_min.x, fp_min.y, width_cells, height_cells, rows)
	_preview_grid.visible = true
	_rebuild_cells_overlay(classification)
	_preview_cells.visible = true


## Каркас превью штампа: сетка клеток на передней грани z = 0, контур каждого
## ряда Z и 4 ребра вдоль Z.
func _rebuild_grid(x0_cell: int, y0_cell: int, width_cells: int, height_cells: int,
		rows: int) -> void:
	_grid_mesh.clear_surfaces()
	_grid_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _grid_material)
	var x0: float = float(x0_cell) * VOXEL_SIZE
	var y0: float = float(y0_cell) * VOXEL_SIZE
	var x1: float = x0 + float(width_cells) * VOXEL_SIZE
	var y1: float = y0 + float(height_cells) * VOXEL_SIZE
	var z0: float = 0.0
	var z1: float = float(rows) * VOXEL_SIZE
	# Сетка клеток на передней грани (z = 0): вертикали и горизонтали.
	for ix in range(width_cells + 1):
		var x: float = x0 + float(ix) * VOXEL_SIZE
		_grid_line(Vector3(x, y0, z0), Vector3(x, y1, z0))
	for iy in range(height_cells + 1):
		var y: float = y0 + float(iy) * VOXEL_SIZE
		_grid_line(Vector3(x0, y, z0), Vector3(x1, y, z0))
	# Контур каждого ряда Z: стопка прямоугольников показывает глубину.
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


## Цветной оверлей клеток штампа: по кваду на переднюю грань каждой клетки
## (зелёный — доступно и будет выкопано, жёлтый — недоступно, красный —
## запрещено/оболочка; AIR не рисуется). Квад чуть смещён к камере (z < 0),
## чтобы не сливаться с грунтом.
func _rebuild_cells_overlay(classification: Dictionary) -> void:
	_cells_mesh.clear_surfaces()
	var colors: Dictionary = classification.get("colors", {})
	if colors.is_empty():
		return
	var raw_cells: Variant = classification.get("cells", [])
	if not (raw_cells is Array):
		return
	_cells_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _cells_material)
	for item: Variant in (raw_cells as Array):
		if not (item is Vector3i):
			continue
		var cell: Vector3i = item as Vector3i
		if not colors.has(cell):
			continue
		var color: Color = colors[cell]
		var x0: float = float(cell.x) * VOXEL_SIZE
		var y0: float = float(cell.y) * VOXEL_SIZE
		var x1: float = x0 + VOXEL_SIZE
		var y1: float = y0 + VOXEL_SIZE
		var zq: float = float(cell.z) * VOXEL_SIZE - 0.004
		_cell_quad(
			Vector3(x0, y0, zq), Vector3(x1, y0, zq),
			Vector3(x1, y1, zq), Vector3(x0, y1, zq), color)
	_cells_mesh.surface_end()


## Два треугольника (квад) цвета color в ImmediateMesh.
func _cell_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	_cells_mesh.surface_set_color(color)
	_cells_mesh.surface_add_vertex(a)
	_cells_mesh.surface_set_color(color)
	_cells_mesh.surface_add_vertex(b)
	_cells_mesh.surface_set_color(color)
	_cells_mesh.surface_add_vertex(c)
	_cells_mesh.surface_set_color(color)
	_cells_mesh.surface_add_vertex(a)
	_cells_mesh.surface_set_color(color)
	_cells_mesh.surface_add_vertex(c)
	_cells_mesh.surface_set_color(color)
	_cells_mesh.surface_add_vertex(d)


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

	_cells_mesh = ImmediateMesh.new()
	_cells_material = StandardMaterial3D.new()
	_cells_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_cells_material.vertex_color_use_as_albedo = true
	_cells_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_cells_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_cells_material.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	_preview_cells = MeshInstance3D.new()
	_preview_cells.name = "ZonePreviewCells"
	_preview_cells.mesh = _cells_mesh
	_preview_cells.material_override = _cells_material
	_preview_cells.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_preview_cells.top_level = true
	_preview_cells.visible = false
	add_child(_preview_cells)


# --- Внутреннее: доступность клеток и граф ---

## Клетки ступней гномов, стоящих на узлах графа (порядок обхода сцены).
## Пусто — граф не построен / гномов нет. Используется и как ключ кеша
## достижимости, и как часть ключа кеша превью.
func _reach_feet_cells(graph: WalkabilityGraph) -> Array[Vector3i]:
	var feet_cells: Array[Vector3i] = []
	if graph == null or not graph.is_built():
		return feet_cells
	for dwarf: WorldDwarf in _get_dwarves():
		if not is_instance_valid(dwarf) or not dwarf.is_inside_tree():
			continue
		var feet: Vector3i = dwarf.get_feet_cell()
		if graph.has_node(feet):
			feet_cells.append(feet)
	return feet_cells


## Достижимые множества узлов от позиций гномов (с кешем по версии графа и
## клеткам ступней). Пустой массив — граф не построен / гномов нет.
func _get_reachable_sets(graph: WalkabilityGraph) -> Array[Dictionary]:
	var empty: Array[Dictionary] = []
	if graph == null or not graph.is_built():
		return empty
	var feet_cells: Array[Vector3i] = _reach_feet_cells(graph)
	if _reach_cache_version == graph.version and _reach_cache_feet == feet_cells:
		return _reach_cache_sets
	_reach_cache_version = graph.version
	_reach_cache_feet = feet_cells
	_reach_cache_sets = []
	for feet: Vector3i in feet_cells:
		_reach_cache_sets.append(graph.get_reachable_nodes(feet))
	return _reach_cache_sets


## Доступна ли клетка для копания: есть рабочая позиция (стоячая или лазания)
## из graph.get_work_positions(cell), достижимая от текущей позиции хотя бы
## одного гнома.
func _is_cell_accessible(graph: WalkabilityGraph, reach_sets: Array[Dictionary],
		cell: Vector3i) -> bool:
	if graph == null or not graph.is_built() or reach_sets.is_empty():
		return false
	for pos: Vector3i in graph.get_work_positions(cell):
		for reachable: Dictionary in reach_sets:
			if reachable.has(pos):
				return true
	return false


## Гномы сцены (WorldDwarf — прямые или вложенные узлы мира).
func _get_dwarves() -> Array[WorldDwarf]:
	var result: Array[WorldDwarf] = []
	if _world == null:
		return result
	_collect_dwarves(_world, result)
	return result


func _collect_dwarves(node: Node, result: Array[WorldDwarf]) -> void:
	for child in node.get_children():
		if child is WorldDwarf:
			result.append(child as WorldDwarf)
		else:
			_collect_dwarves(child, result)


func _get_graph() -> WalkabilityGraph:
	var job_system := _get_job_system()
	if job_system == null:
		return null
	return job_system.get_walkability_graph()


## Нормализовать режим-кисть (недопустимое значение → TUNNEL).
func _normalize_mode(value: int) -> DigJob.Mode:
	match value:
		DigJob.Mode.SMALL_CAVE:
			return DigJob.Mode.SMALL_CAVE
		DigJob.Mode.MEDIUM_CAVE:
			return DigJob.Mode.MEDIUM_CAVE
		DigJob.Mode.LARGE_CAVE:
			return DigJob.Mode.LARGE_CAVE
		_:
			return DigJob.Mode.TUNNEL


## Обновить строку текущей кисти и подсветку тулбара в VoxelHUD (если HUD есть).
func _update_hud_mode() -> void:
	if _world == null:
		return
	var hud := _world.get_node_or_null("VoxelHUD") as VoxelHUD
	if hud == null:
		return
	hud.set_mode_text(get_mode_text())
	hud.set_active_tool(get_mode_tool_id())


# --- Внутреннее: сцена ---

## Курсор над панелью VoxelHUD: прямоугольники ВСЕХ панелей HUD (HintPanel,
## ModePanel, ToolPanel — VoxelHUD.is_point_over_hud(); панели имеют
## mouse_filter=IGNORE и hovered-контролом не являются; прямоугольник работает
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
	var voxel_hud := hud as VoxelHUD
	if voxel_hud != null:
		return voxel_hud.is_point_over_hud(mouse_pos)
	# Fallback для HUD без скрипта VoxelHUD: прямоугольники известных панелей.
	for panel_name: String in ["HintPanel", "ModePanel", "ToolPanel"]:
		var panel := hud.get_node_or_null(panel_name) as Control
		if panel != null and panel.is_visible_in_tree() \
				and panel.get_global_rect().has_point(mouse_pos):
			return true
	return false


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
