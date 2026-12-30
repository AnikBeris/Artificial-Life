class_name DigZoneTool
extends Node
## Инструмент игрока «Раскопки» (v0.10.0 «Система копания гномами»; level-spec
## §7, §2, §3): выделение области в плоскости X/Y + глубина Z 1/2/3 ряда +
## режим раскопки (высота выработки от нижней кромки выделения). Заменяет в
## сцене voxel_world временный VoxelDigTool (сам VoxelDigTool остаётся в
## проекте для legacy-теста test_destruct и старых сцен не трогает).
##
## Выделение (ЛКМ нажать → вести → отпустить):
##   1. Экранная точка → луч камеры (project_ray_origin/project_ray_normal) →
##      VoxelWorldAdapter.raycast_surface(from, direction, RAY_MAX_DISTANCE):
##      берётся клетка РЕАЛЬНОЙ видимой поверхности грунта (с учётом наклона
##      ортокамеры и cutaway). Fallback (луч не попал в поверхность) — проекция
##      на плоскость z = 0. Из клетки поверхности берутся X/Y с клампом по миру.
##   2. Режимы раскопки (клавиша R — цикл, текущий режим в HUD и превью):
##        TUNNEL     — тоннель, высота 2 вокселя (1.0 м);
##        SMALL_CAVE — малая пещера, высота 4 вокселя (2.0 м);
##        BIG_CAVE   — большая пещера, высота 7 вокселей (3.5 м).
##      Ширина — из прямоугольника drag по X; высота отсчитывается от НИЖНЕЙ
##      кромки прямоугольника (min Y) вверх; глубина по Z — клавиши 1/2/3
##      (depth рядов Z от ряда клетки поверхности: z_start..z_start+depth-1,
##      где z_start = resolve_z_start(hit_z, depth, size.z) — блок depth рядов
##      сдвигается внутрь мира так, чтобы влезть в 0..size.z-1); всё клампится
##      по миру.
##   3. Превью контура раскопки (перед отпусканием мыши) — по клеткам объёма
##      цветовая классификация (TileState):
##        ЗЕЛЁНЫЙ  — копаемый материал и есть доступный подход (достижимая
##                   рабочая позиция по WalkabilityGraph от текущих позиций гномов);
##        ЖЁЛТЫЙ   — клетка копаемая, но сейчас недоступна (подхода нет; станет
##                   доступна после прокладки прохода);
##        КРАСНЫЙ  — раскопка запрещена (INDESTRUCTIBLE/рамка, граница уровня,
##                   вне мира);
##        AIR      — пустота (копать нечего, не подсвечивается).
##      API классификации: classify_cells(rect, mode, depth, z_start) -> Dictionary,
##      get_volume_cells(...), get_preview_classification(), get_preview_colors(),
##      get_preview_materials(), get_preview_states().
##      Единый расчёт объёма (P1-1): _resolve_volume(rect, mode, depth, hit_z) —
##      его используют превью, классификация, get_volume_cells и
##      finish_selection; z_start всегда клампится так, чтобы блок depth рядов
##      влез в мир (resolve_z_start), поэтому превью, классификация и созданное
##      задание копают ОДНИ И ТЕ ЖЕ ряды Z.
##   4. ЛКМ release (finish_selection) — создание задания:
##      DigJobSystem.create_dig_job(min_xy, max_xy, depth, mode, 0, z_start)
##      (z_start — ряд из того же расчёта объёма; null — копаемых клеток нет,
##      ничего не создаётся).
##   5. ПКМ или Esc — отмена выделения/превью (задание не создаётся).
##   6. X или Delete — отменить последнее невыполненное задание игрока
##      (PENDING/ASSIGNED/SUSPENDED; MOVING/DIGGING работающего гнома не трогаем):
##      DigJobSystem.cancel_last_pending_job() / cancel_last_pending_job().
##   7. Курсор над панелью VoxelHUD (HintPanel или ModePanel — все панели HUD,
##      VoxelHUD.is_point_over_hud()) — выделение не начинается.
##
## Превью-объём (строится в плоскости ряда Z клетки поверхности, чтобы не
## «плыть» при наклоне камеры и cutaway):
##   - ZonePreview — полупрозрачный BoxMesh габаритов (ширина X × высота режима
##     × depth·0.5) от нижней кромки выделения, с клампом по миру;
##   - ZonePreviewGrid — каркас ImmediateMesh: сетка клеток на передней грани,
##     контур каждого ряда Z и 4 ребра вдоль Z;
##   - ZonePreviewCells — ImmediateMesh цветных квадов по клеткам объёма
##     (зелёный/жёлтый/красный), по одному кваду на переднюю грань клетки.
##
## Ввод не конфликтует с камерой (колесо — зум, СКМ — панорама, [ ] /
## PageUp/PageDown — наклон) и CutawayController (C, +/−): инструмент
## обрабатывает ЛКМ/ПКМ/Esc/1/2/3/R/X/Delete в _unhandled_input.
##
## Программный API (для зондов/отладки): cell_at_screen(), begin_selection(),
## update_selection(), finish_selection(), cancel_selection(), set_depth(),
## get_depth(), set_mode(), get_mode(), cycle_mode(), get_mode_height(),
## get_mode_name(), get_mode_text(), classify_cells(), get_volume_cells(),
## resolve_rows(), resolve_z_start(), get_preview_classification(),
## get_preview_colors(), get_preview_materials(), get_preview_states(),
## cancel_last_pending_job(), is_selecting(), get_selection_rect(),
## get_last_job(), get_preview(), get_preview_cells_node().

## Допустимая глубина раскопки по Z (ряды от переднего).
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

## Классификация клетки объёма раскопки для превью (ТЗ v0.10.0).
enum CellState {
	AIR,          ## пустота — копать нечего (в превью не подсвечивается).
	ACCESSIBLE,   ## копаемый материал + есть доступный подход (ЗЕЛЁНЫЙ).
	INACCESSIBLE, ## копаемый материал, но подхода сейчас нет (ЖЁЛТЫЙ).
	FORBIDDEN,    ## раскопка запрещена: INDESTRUCTIBLE/рамка/вне мира (КРАСНЫЙ).
}

## Цвета превью клеток: зелёный — доступно, жёлтый — недоступно сейчас,
## красный — запрещено.
const COLOR_ACCESSIBLE := Color(0.20, 0.90, 0.25, 0.85)
const COLOR_INACCESSIBLE := Color(1.00, 0.85, 0.10, 0.85)
const COLOR_FORBIDDEN := Color(0.95, 0.15, 0.12, 0.85)

## Текущая глубина раскопки по Z: 1..3 ряда от переднего (клавиши 1/2/3).
@export var depth: int = 1
## Текущий режим раскопки (клавиша R — цикл): TUNNEL/SMALL_CAVE/BIG_CAVE.
@export var mode: DigJob.Mode = DigJob.Mode.TUNNEL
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
## Последняя классификация клеток превью (результат classify_cells).
var _classification: Dictionary = {}

var _preview: MeshInstance3D
var _preview_grid: MeshInstance3D
var _preview_cells: MeshInstance3D
var _preview_material: StandardMaterial3D
var _grid_material: StandardMaterial3D
var _cells_material: StandardMaterial3D
var _box_mesh: BoxMesh
var _grid_mesh: ImmediateMesh
var _cells_mesh: ImmediateMesh
## Последний показанный прямоугольник/глубина/ряд/режим/версия графа/ступни
## гномов — чтобы не перестраивать меш каждый кадр, когда ничего не изменилось.
## Ступни гномов в ключе кеша (P2-1): цвета классификации зависят от
## достижимости от текущих позиций гномов (_get_reachable_sets).
var _shown_rect: Rect2i = Rect2i()
var _shown_rows: int = -1
var _shown_z_start: int = -1
var _shown_mode: int = -1
var _shown_height: int = -1
var _shown_graph_version: int = -2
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
	# превью всё равно обновляется — цвета зависят от текущих позиций гномов
	# (P2-1: при сдвиге гномов classification/цвета пересобираются).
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
			KEY_1, KEY_KP_1:
				set_depth(1)
			KEY_2, KEY_KP_2:
				set_depth(2)
			KEY_3, KEY_KP_3:
				set_depth(3)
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


# --- Программный API ---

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
## через DigJobSystem.create_dig_job(min_xy, max_xy, depth, mode, 0, z_start),
## где z_start — ряд из того же расчёта объёма (P1-1), что и превью/классификация:
## блок depth рядов сдвигается внутрь мира (resolve_z_start), задание копает
## z = z_start..z_start+depth-1. Возвращает созданное задание или null
## (выделения нет / нет копаемых клеток).
func finish_selection() -> DigJob:
	if not _selecting:
		return null
	_selecting = false
	var rect := _selection_rect()
	# Ряд клетки поверхности, от которого считалось превью, — до сброса состояния.
	var hit_z: int = _start_z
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
	var volume: Dictionary = _resolve_volume(rect, int(mode), depth, hit_z, false)
	var z_start: int = int(volume.get("z_start", 0))
	var job: DigJob = job_system.create_dig_job(
		rect.position, rect.end - Vector2i.ONE, depth, mode, 0, z_start)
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


## Установить режим раскопки (TUNNEL/SMALL_CAVE/BIG_CAVE; недопустимое → TUNNEL),
## обновить превью и HUD.
func set_mode(value: int) -> void:
	var next_mode: DigJob.Mode = _normalize_mode(value)
	if mode == next_mode:
		return
	mode = next_mode
	_refresh_preview()
	_update_hud_mode()


## Текущий режим раскопки.
func get_mode() -> DigJob.Mode:
	return mode


## Переключить режим по кругу: TUNNEL → SMALL_CAVE → BIG_CAVE → TUNNEL.
func cycle_mode() -> void:
	match mode:
		DigJob.Mode.TUNNEL:
			set_mode(DigJob.Mode.SMALL_CAVE)
		DigJob.Mode.SMALL_CAVE:
			set_mode(DigJob.Mode.BIG_CAVE)
		_:
			set_mode(DigJob.Mode.TUNNEL)


## Высота текущего режима в вокселях (2/4/7).
func get_mode_height() -> int:
	return DigJob.get_mode_height(int(mode))


## Русское имя текущего режима («Тоннель»/«Малая пещера»/«Большая пещера»).
func get_mode_name() -> String:
	return DigJob.get_mode_name(int(mode))


## Строка режима для HUD/превью: «Режим: Тоннель (высота 2 вокс. = 1.0 м)».
func get_mode_text() -> String:
	var height_cells: int = get_mode_height()
	return "Режим: %s (высота %d вокс. = %.1f м)" % [
		get_mode_name(), height_cells, float(height_cells) * VOXEL_SIZE]


## Отменить последнее невыполненное задание игрока (X/Delete): делегирует
## DigJobSystem.cancel_last_pending_job() (PENDING/ASSIGNED/SUSPENDED;
## работающий гном в MOVING/DIGGING не трогается). Возвращает отменённое
## задание или null.
func cancel_last_pending_job() -> DigJob:
	var job_system := _get_job_system()
	if job_system == null:
		return null
	return job_system.cancel_last_pending_job()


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


## Узел цветного оверлея клеток превью (ZonePreviewCells).
func get_preview_cells_node() -> MeshInstance3D:
	return _preview_cells


# --- Классификация клеток и объём раскопки ---

## Число рядов Z для глубины depth_rows в мире высотой size_z: min(depth, size.z)
## (глубина клампится в 1..3, блок рядов обязан влезть в мир).
static func resolve_rows(depth_rows: int, size_z: int) -> int:
	var world_z: int = maxi(1, size_z)
	return clampi(clampi(depth_rows, DEPTH_MIN, DEPTH_MAX), 1, world_z)


## Ряд Z начала блока раскопки (P1-1): блок из depth_rows рядов, начинающийся
## у ряда hit_z (ряд клетки видимой поверхности / выделения), сдвигается внутрь
## мира так, чтобы влезть целиком: z_start ∈ [0, max(0, size_z - resolve_rows)].
## Один и тот же расчёт используют превью, классификация, get_volume_cells,
## finish_selection и DigJobSystem.create_dig_job.
static func resolve_z_start(hit_z: int, depth_rows: int, size_z: int) -> int:
	var rows: int = resolve_rows(depth_rows, size_z)
	return clampi(hit_z, 0, maxi(0, maxi(1, size_z) - rows))


## Единый расчёт объёма раскопки (P1-1): прямоугольник rect (XY, клетки),
## режим p_mode (высота от НИЖНЕЙ кромки rect.position.y), глубина p_depth
## рядов Z, ряд-ориентир hit_z (клетка поверхности/выделения). Возвращает
## Dictionary:
##   "valid": bool — размер rect и depth корректны;
##   "x_min"/"x_max"/"bottom"/"top" — клампы по миру (top — нижняя кромка +
##        высота режима, без клампа по Y);
##   "height": int — высота режима (воксели);
##   "visible_height": int — высота с клампом по миру (размер превью-объёма);
##   "z_start": int — ряд начала блока (resolve_z_start: блок depth рядов
##        сдвигается внутрь мира, z_start + rows <= size.z);
##   "rows": int — число рядов Z (resolve_rows);
##   "cells": Array[Vector3i] — клетки объёма (только при include_cells).
## X и нижняя кромка клампятся по миру; клетки выше мира остаются в списке
## клеток (классификация — FORBIDDEN, граница уровня).
func _resolve_volume(rect: Rect2i, p_mode: int, p_depth: int, hit_z: int = 0,
		include_cells: bool = true) -> Dictionary:
	var size: Vector3i = _world_size()
	var mode_height: int = DigJob.get_mode_height(p_mode)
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


## Клетки объёма из результата _resolve_volume (typed-копия, пусто при invalid).
func _cells_of_volume(volume: Dictionary) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if not bool(volume.get("valid", false)):
		return result
	var raw: Variant = volume.get("cells", [])
	if raw is Array:
		for item: Variant in (raw as Array):
			if item is Vector3i:
				result.append(item as Vector3i)
	return result


## Клетки объёма раскопки: прямоугольник XY rect (position = min XY, size =
## ширина/высота в клетках), высота = высота режима p_mode от НИЖНЕЙ кромки
## (rect.position.y) вверх, глубина p_depth рядов Z от ряда-ориентира z_start.
## Блок рядов сдвигается внутрь мира: z_start = resolve_z_start(z_start,
## p_depth, size.z) (P1-1: z_start..z_start+rows-1, а не обрезка по size.z).
## X и нижняя кромка клампятся по миру; клетки выше мира остаются в списке
## (классификация — FORBIDDEN, граница уровня). Пустой массив при неверных
## depth/размере.
func get_volume_cells(rect: Rect2i, p_mode: int, p_depth: int, z_start: int = 0) -> Array[Vector3i]:
	return _cells_of_volume(_resolve_volume(rect, p_mode, p_depth, z_start, true))


## Классифицировать клетки объёма раскопки (rect, режим p_mode, глубина p_depth,
## ряд-ориентир z_start; -1 — текущие mode/depth инструмента). Возвращает
## Dictionary:
##   "cells": Array[Vector3i] — все клетки объёма;
##   "states": Dictionary (Vector3i → CellState),
##   "colors": Dictionary (Vector3i → Color; только у не-AIR клеток),
##   "materials": Dictionary (Vector3i → int ID материала / NO_MATERIAL вне мира),
##   "accessible_cells" / "inaccessible_cells" / "forbidden_cells" / "air_cells",
##   "counts": {"accessible", "inaccessible", "forbidden", "air"},
##   "mode", "mode_name", "height_cells", "depth", "z_start" (фактический ряд
##   начала блока после клампа), "rows", "rect".
## Доступность (GREEN/YELLOW) — по WalkabilityGraph от текущих позиций гномов:
## у клетки есть рабочая стоячая позиция, достижимая хотя бы от одного гнома.
func classify_cells(rect: Rect2i, p_mode: int = -1, p_depth: int = -1,
		z_start: int = 0) -> Dictionary:
	var use_mode: int = int(mode) if p_mode < 0 else _normalize_mode(p_mode)
	var use_depth: int = depth if p_depth < DEPTH_MIN else clampi(p_depth, DEPTH_MIN, DEPTH_MAX)
	var volume: Dictionary = _resolve_volume(rect, use_mode, use_depth, z_start, true)
	var cells: Array[Vector3i] = _cells_of_volume(volume)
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
		if adapter != null and _is_inside_world(cell):
			if material == MaterialDefs.AIR:
				cell_state = CellState.AIR
			elif material == MaterialDefs.INDESTRUCTIBLE:
				cell_state = CellState.FORBIDDEN
			elif MaterialDefs.is_diggable(material):
				if _is_cell_accessible(graph, reach_sets, cell):
					cell_state = CellState.ACCESSIBLE
				else:
					cell_state = CellState.INACCESSIBLE
			else:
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
	return {
		"rect": rect,
		"mode": use_mode,
		"mode_name": DigJob.get_mode_name(use_mode),
		"height_cells": DigJob.get_mode_height(use_mode),
		"depth": use_depth,
		"z_start": int(volume.get("z_start", 0)),
		"rows": int(volume.get("rows", 0)),
		"cells": cells,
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
## поверхности (старта выделения / под курсором), высота — режим раскопки.
func _refresh_preview() -> void:
	if _preview == null:
		return
	if _selecting:
		_show_preview(_selection_rect(), depth, _start_z)
	elif _has_hover:
		_show_preview(Rect2i(_hover_cell, Vector2i.ONE), depth, _hover_z)
	else:
		_hide_preview()


## Скрыть превью и сбросить классификацию.
func _hide_preview() -> void:
	_preview.visible = false
	_preview_grid.visible = false
	_preview_cells.visible = false
	_classification = {}
	_shown_rect = Rect2i()
	_shown_rows = -1
	_shown_z_start = -1
	_shown_mode = -1
	_shown_height = -1
	_shown_graph_version = -2
	_shown_feet.clear()


## Показать объём rect (клетки XY) × depth_rows (ряды Z) в плоскости ряда
## hit_z. Высота объёма — высота текущего режима от нижней кромки rect
## (кламп по миру). Блок рядов сдвигается внутрь мира так, чтобы не выходить
## за z ∈ [0, size.z) — тот же расчёт _resolve_volume/resolve_z_start, что у
## классификации и finish_selection (P1-1).
## Ключ кеша превью включает ступни гномов (P2-1): при сдвиге гномов
## достижимость клеток меняется — classification/цвета пересобираются.
func _show_preview(rect: Rect2i, depth_rows: int, hit_z: int) -> void:
	if rect.size.x <= 0 or rect.size.y <= 0:
		_hide_preview()
		return
	var volume: Dictionary = _resolve_volume(rect, int(mode), depth_rows, hit_z, false)
	if not bool(volume.get("valid", false)):
		_hide_preview()
		return
	var rows: int = int(volume.get("rows", 1))
	var z_start: int = int(volume.get("z_start", 0))
	var mode_height: int = int(volume.get("height", DigJob.get_mode_height(int(mode))))
	var bottom: int = int(volume.get("bottom", 0))
	var visible_height: int = int(volume.get("visible_height", 1))
	var graph := _get_graph()
	var graph_version: int = graph.version if graph != null else -1
	# Текущие ступни гномов (в том же виде, в каком их использует
	# _get_reachable_sets): смена позиций гномов → пересборка превью.
	var feet: Array[Vector3i] = _reach_feet_cells(graph)
	# Превью уже показано для этих же параметров — не перестраиваем.
	if _preview.visible and _preview_grid.visible and _preview_cells.visible \
			and _shown_rect == rect and _shown_rows == rows and _shown_z_start == z_start \
			and _shown_mode == int(mode) and _shown_height == mode_height \
			and _shown_graph_version == graph_version and _shown_feet == feet:
		return
	_shown_rect = rect
	_shown_rows = rows
	_shown_z_start = z_start
	_shown_mode = int(mode)
	_shown_height = mode_height
	_shown_graph_version = graph_version
	_shown_feet = feet
	# Классификация клеток объёма: зелёный/жёлтый/красный.
	var classification: Dictionary = classify_cells(rect, int(mode), rows, z_start)
	_classification = classification
	var width_m: float = float(rect.size.x) * VOXEL_SIZE
	var height_m: float = float(visible_height) * VOXEL_SIZE
	var depth_m: float = float(rows) * VOXEL_SIZE
	# Полупрозрачный объём: BoxMesh единичного размера, масштаб = габариты,
	# центр — середина объёма (Z от z_start·0.5 до z_start·0.5 + depth·0.5).
	_preview.scale = Vector3(width_m, height_m, depth_m)
	_preview.global_position = Vector3(
		(float(rect.position.x) + float(rect.size.x) * 0.5) * VOXEL_SIZE,
		(float(bottom) + float(visible_height) * 0.5) * VOXEL_SIZE,
		(float(z_start) + float(rows) * 0.5) * VOXEL_SIZE)
	_preview.visible = true
	_rebuild_grid(rect, rows, z_start, bottom, visible_height)
	_preview_grid.visible = true
	_rebuild_cells_overlay(classification)
	_preview_cells.visible = true


## Каркас превью: сетка клеток на передней грани z = z_start, контур каждого
## ряда Z и 4 ребра вдоль Z (глубина читается как стопка рядов 0.5 м).
func _rebuild_grid(rect: Rect2i, rows: int, z_start: int, bottom: int, height_cells: int) -> void:
	_grid_mesh.clear_surfaces()
	_grid_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _grid_material)
	var x0: float = float(rect.position.x) * VOXEL_SIZE
	var y0: float = float(bottom) * VOXEL_SIZE
	var x1: float = x0 + float(rect.size.x) * VOXEL_SIZE
	var y1: float = y0 + float(height_cells) * VOXEL_SIZE
	var z0: float = float(z_start) * VOXEL_SIZE
	var z1: float = z0 + float(rows) * VOXEL_SIZE
	# Сетка клеток на передней грани (z = z_start): вертикали и горизонтали.
	for ix in range(rect.size.x + 1):
		var x: float = x0 + float(ix) * VOXEL_SIZE
		_grid_line(Vector3(x, y0, z0), Vector3(x, y1, z0))
	for iy in range(height_cells + 1):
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


## Цветной оверлей клеток объёма: по кваду на переднюю грань каждой клетки
## (зелёный — доступно, жёлтый — недоступно, красный — запрещено; AIR не
## рисуется). Квад чуть смещён к камере (z < 0), чтобы не сливаться с грунтом.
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
## достижимости, и как часть ключа кеша превью (P2-1).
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


## Достижимые множества узлов от стоячих позиций гномов (с кешем по версии
## графа и клеткам ступней). Пустой массив — граф не построен / гномов нет.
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


## Доступна ли клетка для копания: есть рабочая стоячая позиция-сосед по X/Y
## в том же z-ряду, достижимая от текущей позиции хотя бы одного гнома.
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


## Нормализовать режим раскопки (недопустимое значение → TUNNEL).
func _normalize_mode(value: int) -> DigJob.Mode:
	match value:
		DigJob.Mode.SMALL_CAVE:
			return DigJob.Mode.SMALL_CAVE
		DigJob.Mode.BIG_CAVE:
			return DigJob.Mode.BIG_CAVE
		_:
			return DigJob.Mode.TUNNEL


## Обновить строку текущего режима в VoxelHUD (если HUD есть в сцене).
func _update_hud_mode() -> void:
	if _world == null:
		return
	var hud := _world.get_node_or_null("VoxelHUD") as VoxelHUD
	if hud == null:
		return
	hud.set_mode_text(get_mode_text())


# --- Внутреннее: сцена ---

## Курсор над панелью VoxelHUD: прямоугольники ВСЕХ панелей HUD (HintPanel,
## ModePanel — VoxelHUD.is_point_over_hud(); панели имеют mouse_filter=IGNORE и
## hovered-контролом не являются; прямоугольник работает и для синтетических
## событий, и в headless) или любой hovered Control. P2-2: проверяются все
## панели, а не только HintPanel.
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
	for panel_name: String in ["HintPanel", "ModePanel"]:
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
