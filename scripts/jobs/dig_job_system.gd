class_name DigJobSystem
extends Node
## Диспетчер заданий на раскопку (v0.11.0 «Кисти, пещеры, лазание»;
## level-spec §2, §3, §7; ТЗ-world-v2 §5.1, §5.2, §9).
##
## Назначение:
##   - create_dig_job(min_xy, max_xy, depth, mode, height_cells, z_start) —
##     превращает выделение игрока (прямоугольник X/Y + глубина по Z 1..3 ряда
##     от ПЕРЕДНЕГО + режим-кисть TUNNEL/SMALL_CAVE/MEDIUM_CAVE/LARGE_CAVE) в
##     список целевых вокселей: ширина по X — из прямоугольника, высота — от
##     НИЖНЕЙ кромки прямоугольника (min Y): height_cells (по умолчанию высота
##     режима: 3/4/6/6 вокселя), всё клампится по миру; z = z_start..z_start+
##     depth-1 (z_start по умолчанию 0 — от переднего ряда; клампится так, чтобы
##     блок depth рядов влез в 0..size.z-1); в cells попадают только копаемые
##     материалы (MaterialDefs.is_diggable; AIR и INDESTRUCTIBLE исключаются)
##     и только клетки, не входящие в другие незавершённые задания (пересечение
##     заданий исключается: одна клетка не копается двумя заданиями).
##     Нет копаемых клеток (или depth вне 1..3, или адаптер не готов/мир ещё
##     не загружен) → null;
##   - кисти/штампы (v0.11.0): analyze_stamp(anchor, mode) — чистый расчёт
##     штампа под курсором (без побочных эффектов): внутренний объём, оболочка
##     и основание пещеры (кольцо толщиной 1 воксель вокруг внутреннего
##     прямоугольника × ряды Z), проёмы (клетки оболочки, соседние по X/Y
##     4-связностью с AIR-тоннелем снаружи), список клеток задания, valid/reason;
##     create_brush_job(anchor, mode) — постановка кисти: TUNNEL/частично
##     выкопанный тоннель → задание на оставшиеся копаемые клетки z=0..1 (без
##     z=2); пещера → оболочка/основание сразу пишутся в мир как INDESTRUCTIBLE
##     (проёмы остаются AIR) с обновлением графа, затем задание на внутренний
##     объём (копаемые клетки z=0..2) с mode = SMALL_CAVE/MEDIUM_CAVE/
##     LARGE_CAVE. Недопустимый штамп (рамка/INDESTRUCTIBLE, вне мира, нет
##     примыкания к тоннелю, тоннель уже прорыт, пересечение с оболочкой) →
##     null, мир не меняется;
##   - реестр заданий jobs (все созданные; DONE/CANCELLED остаются историей);
##   - НЕСКОЛЬКО гномов на одну большую область: клетки резервируются
##     (DigJob.cell_claims: клетка → dwarf_id), а не задания целиком. Гномы
##     могут присоединяться к активному заданию с незанятыми клетками
##     (get_available_job → assign_job), пока клеток хватает (workers <
##     remaining); одна клетка не выдаётся двум гномам;
##   - жизненный цикл: PENDING → ASSIGNED → MOVING/DIGGING → DONE; при
##     недоступности оставшихся клеток (нет достижимого подхода от текущих
##     позиций гномов по графу проходимости) — SUSPENDED (временное состояние;
##     при появлении доступа возвращается в PENDING); если оставшиеся клетки
##     в принципе некопаемые (переведены в INDESTRUCTIBLE/запрещены, но не AIR)
##     — BLOCKED; при разрушении всех клеток (любыми гномами, в т.ч. внешне) —
##     DONE; отмена игроком — CANCELLED (cancel_last_pending_job — последнее
##     невыполненное задание PENDING/ASSIGNED/SUSPENDED);
##   - назначение: get_available_job(dwarf_id) (сначала PENDING-очередь FIFO,
##     затем активные задания с незанятыми клетками), assign_job, release_job
##     (освободить задание целиком), release_dwarf (освободить одного гнома),
##     cleanup_dwarf (убрать удалённого/погибшего гнома из всех заданий и
##     резервов), mark_moving / mark_digging / mark_in_progress, complete_job,
##     cancel_job, skip_job_for_dwarf, claim_cell / release_claim /
##     release_dwarf_claims / get_claimable_cells;
##   - реестр повреждений клеток (HP — свойство мира, а не экземпляра гнома):
##     get_cell_hp/set_cell_hp/clear_cell_hp/get_cell_hp_registry. v0.10.0: HP —
##     оставшееся время копки при силе 1 (float, секунды; инициализируется из
##     MaterialDefs.get_dig_durability). Урон наносится по ударам кирки
##     (WorldDwarf._tick_digging: в момент удара HP -= hit_interval · сила).
##     Сохраняется при release/reassign/release_dwarf, сбрасывается при
##     разрушении клетки (перевод в AIR);
##   - ресурсы: report_harvest() → harvested (ID материала → количество) и сигнал
##     resource_harvested(material, cell);
##   - общий граф проходимости сцены get_walkability_graph() и refresh_job_states()
##     (пересчёт SUSPENDED/PENDING/BLOCKED/DONE при изменении графа/материалов).
##
## Связь с миром — ленивая, как у VoxelDigTool: узел живёт в сцене voxel_world
## (дочерний к VoxelWorld), адаптер берётся через VoxelWorld.get_adapter().
## Игровая логика работает с грунтом ТОЛЬКО через VoxelWorldAdapter.

## Издаётся при создании задания (create_dig_job).
signal job_created(job: DigJob)
## Издаётся при назначении гнома на задание (assign_job).
signal job_assigned(job: DigJob, dwarf_id: int)
## Издаётся при завершении задания (complete_job: все клетки разрушены).
signal job_done(job: DigJob)
## Издаётся при отмене задания игроком (cancel_job).
signal job_cancelled(job: DigJob)
## Издаётся при приостановке задания (нет доступного подхода к оставшимся клеткам).
signal job_suspended(job: DigJob)
## Издаётся при возврате задания в работу (SUSPENDED/BLOCKED → PENDING).
signal job_resumed(job: DigJob)
## Издаётся при блокировке задания (оставшиеся клетки некопаемые).
signal job_blocked(job: DigJob)
## Издаётся при резервировании клетки задания за гномом.
signal cell_claimed(job: DigJob, cell: Vector3i, dwarf_id: int)
## Издаётся при снятии резерва клетки задания.
signal cell_released(job: DigJob, cell: Vector3i, dwarf_id: int)
## Издаётся при разрушении клетки исполнителем (report_harvest): материал
## (ID MaterialDefs) и клетка (воксельные единицы).
signal resource_harvested(material: int, cell: Vector3i)

## Допустимая глубина раскопки по Z (ряды от переднего: 1 → z=0; 2 → z=0,1; 3 → z=0,1,2).
const DEPTH_MIN := 1
const DEPTH_MAX := 3

## Реестр заданий (все созданные; DONE/CANCELLED остаются как история).
var jobs: Array[DigJob] = []

## Счётчик добычи: ID материала (MaterialDefs) → количество разрушенных клеток.
var harvested: Dictionary = {}

## Граф проходимости сцены (RefCounted; создаётся лениво в get_walkability_graph).
var _walkability: WalkabilityGraph

## Пропуски заданий по гномам: ключ "dwarf_id:job_id" → true (см. skip_job_for_dwarf).
var _skipped: Dictionary = {}
## Версия графа, для которой актуальны пропуски _skipped.
var _skip_graph_version: int = -1

## Очередь заданий в состоянии PENDING (порядок поступления) — get_available_job
## идёт по ней, не сканируя всю историю jobs (DONE/CANCELLED).
var _pending_jobs: Array[DigJob] = []
## Занятые гномы: dwarf_id → DigJob, на который гном назначен (для is_dwarf_free).
var _busy_dwarves: Dictionary = {}
## Общий реестр повреждений клеток: Vector3i (клетка) → float (оставшееся время
## копки при силе 1, сек). HP — свойство мира: сохраняется при release/cancel/
## передаче задания, общий для всех гномов; сбрасывается при разрушении клетки.
var _cell_hp: Dictionary = {}

var _next_job_id: int = 0
var _world: VoxelWorld
var _adapter: VoxelWorldAdapter
## Версия графа, для которой выполнялся refresh_job_states().
var _graph_version_seen: int = -1
## Кеш достижимых множеств (P2-7c): ключ — версия графа + клетки ступней
## гномов; переиспользуется в refresh_job_states/_is_remaining_accessible,
## пока граф и позиции гномов не изменились.
var _reach_cache_version: int = -2
var _reach_cache_feet: Array[Vector3i] = []
var _reach_cache_sets: Array[Dictionary] = []


# --- Создание заданий ---

## Создать задание раскопки (v0.11.0): прямоугольник [area_min_xy, area_max_xy]
## (воксели XY, включительно; порядок углов не важен), глубина depth рядов Z
## (1..3), режим-кисть p_mode (TUNNEL/SMALL_CAVE/MEDIUM_CAVE/LARGE_CAVE —
## высота 3/4/6/6 вокселя от НИЖНЕЙ кромки прямоугольника, min Y).
## height_cells > 0 — явное
## переопределение высоты (воксели). z_start — ряд Z начала блока (P1-1,
## опциональный, по умолчанию 0 — поведение прежнее); клампится так, чтобы
## блок depth рядов влез в мир: z_start ∈ [0, size.z - min(depth, size.z)].
## Задание копает z = z_start..z_start+depth-1. Ширина — из прямоугольника по
## X; всё клампится по миру. В cells попадают только копаемые клетки
## (MaterialDefs.is_diggable), не входящие в другие незавершённые задания
## (P2-4: пересечение заданий исключается — одна клетка не копается двумя
## заданиями). Возвращает DigJob или null: depth вне 1..3, адаптер не готов /
## мир ещё не загружен (is_world_loaded), нет ни одной свободной копаемой
## клетки.
func create_dig_job(area_min_xy: Vector2i, area_max_xy: Vector2i, depth: int,
		p_mode: DigJob.Mode = DigJob.Mode.TUNNEL, height_cells: int = 0,
		z_start: int = 0) -> DigJob:
	if depth < DEPTH_MIN or depth > DEPTH_MAX:
		return null
	var adapter := _get_adapter()
	if adapter == null or not adapter.is_world_loaded():
		return null
	var size: Vector3i = adapter.get_world_size()
	if size.x <= 0 or size.y <= 0 or size.z <= 0:
		return null
	var job_mode: DigJob.Mode = _normalize_mode(p_mode)
	# Упорядочить углы и клэмпнуть по миру: x [0..size.x-1], нижняя кромка Y
	# [0..size.y-1]; высота — от нижней кромки вверх с клампом по миру.
	var x_min: int = clampi(mini(area_min_xy.x, area_max_xy.x), 0, size.x - 1)
	var x_max: int = clampi(maxi(area_min_xy.x, area_max_xy.x), 0, size.x - 1)
	var bottom_y: int = clampi(mini(area_min_xy.y, area_max_xy.y), 0, size.y - 1)
	var height: int = height_cells if height_cells > 0 else DigJob.get_mode_height(job_mode)
	height = clampi(height, 1, size.y - bottom_y)
	var top_y: int = bottom_y + height - 1
	# Блок из depth рядов Z сдвигается внутрь мира (как в DigZoneTool._resolve_volume):
	# z_start ∈ [0, size.z - z_count], z = z_start..z_start+depth-1.
	var z_count: int = mini(depth, size.z)
	var z0: int = clampi(z_start, 0, maxi(0, size.z - z_count))
	# Клетки других незавершённых заданий (PENDING/ASSIGNED/MOVING/DIGGING/
	# SUSPENDED/BLOCKED) уже заняты — новая раскопка их не дублирует.
	var occupied: Dictionary = _occupied_cells()
	var cells: Array[Vector3i] = []
	for z in range(z0, z0 + z_count):
		for x in range(x_min, x_max + 1):
			for y in range(bottom_y, top_y + 1):
				var cell := Vector3i(x, y, z)
				if occupied.has(cell):
					continue
				if MaterialDefs.is_diggable(adapter.get_material(cell)):
					cells.append(cell)
	if cells.is_empty():
		return null
	var job := DigJob.new()
	job.id = _next_job_id
	_next_job_id += 1
	job.cells = cells
	job.total_count = cells.size()
	job.state = DigJob.State.PENDING
	job.assigned_dwarf_id = -1
	job.done_count = 0
	job.depth = depth
	job.z_start = z0
	job.area_min_xy = Vector2i(x_min, bottom_y)
	job.area_max_xy = Vector2i(x_max, top_y)
	job.mode = job_mode
	job.height_cells = height
	jobs.append(job)
	_pending_jobs.append(job)
	job_created.emit(job)
	return job


# --- Кисти/штампы (v0.11.0): анализ штампа и постановка ---

## Анализ штампа кисти под курсором (anchor — клетка XY; p_mode — режим-кисть)
## БЕЗ побочных эффектов. Возвращает Dictionary:
##   "anchor", "mode", "mode_name", "is_cave",
##   "x_min"/"x_max"/"y_min"/"y_max" — внутренний прямоугольник (клетки XY),
##   "footprint_min"/"footprint_max" — габарит штампа с оболочкой (для пещеры
##        на 1 воксель шире/выше внутреннего прямоугольника со всех сторон),
##   "width_cells"/"height_cells"/"brush_depth" — размеры кисти (константы),
##   "rows" — фактические ряды Z (min(глубина кисти, size.z)), "depth" = rows,
##   "z_start" = 0,
##   "cells" — все клетки штампа (внутренность + оболочка для пещеры),
##   "interior_cells" — клетки внутреннего объёма (цель раскопки),
##   "shell_cells" — клетки оболочки/основания (кольцо 1 воксель × rows),
##   "base_cells" — нижний ряд кольца (основание под внутренним объёмом),
##   "opening_cells" — проёмы: клетки оболочки, соседние по X/Y (4-связность,
##        тот же z) с AIR снаружи штампа (остаются AIR, не закладываются),
##   "write_shell_cells" — клетки оболочки, которые станут INDESTRUCTIBLE
##        (shell_cells - opening_cells),
##   "job_cells" — клетки, которые войдут в задание (копаемые и не занятые),
##   "occupied_cells" — клетки штампа, занятые незавершёнными заданиями,
##   "valid": bool, "reason": String — "" | "not_ready" | "out_of_world" |
##        "indestructible" | "already_dug" | "occupied" | "no_opening" |
##        "no_cells".
## Правила:
##   - TUNNEL: внутренность = 3×3×rows (rows=min(2,size.z)); клетки z=2 не
##     затрагиваются (задняя стенка); частично выкопанный тоннель → job_cells
##     только оставшиеся копаемые/не занятые клетки; если таких нет (тоннель
##     уже прорыт/AIR или в незавершённом задании) → valid=false "already_dug";
##   - пещеры: оболочка/основание — кольцо 1 воксель вокруг внутреннего
##     прямоугольника по всем рядам Z; INDESTRUCTIBLE в footprint (рамка мира,
##     оболочка другой пещеры) → "indestructible"; пересечение с незавершёнными
##     заданиями → "occupied"; нет ни одной клетки-проёма → "no_opening";
##     нет копаемых клеток внутри → "no_cells"; внутренние AIR исключаются
##     из задания, INDESTRUCTIBLE внутри не ставится.
##     Проёмы считаются только по боковым/верхним клеткам оболочки (основание
##     y == y_min-1 — НИКОГДА не проём, всегда пишется INDESTRUCTIBLE) и только
##     по 4-связности X/Y в том же z: сосед вне footprint — AIR (выкопанный
##     тоннель снаружи) ИЛИ сосед — клетка внутренности, уже AIR (тоннель
##     проходит сквозь/внутрь). Передняя грань z<0/граница мира проёмом не
##     считается. Проёмов может быть несколько (вход и выход).
func analyze_stamp(anchor: Vector2i, p_mode: int = DigJob.Mode.TUNNEL) -> Dictionary:
	var mode_value: int = int(_normalize_mode(p_mode))
	var is_cave_mode: bool = DigJob.is_cave(mode_value)
	var w: int = DigJob.get_mode_width(mode_value)
	var h: int = DigJob.get_mode_height(mode_value)
	var brush_depth: int = DigJob.get_mode_depth(mode_value)
	var origin: Vector2i = DigJob.get_stamp_origin(anchor, mode_value)
	var x_min: int = origin.x
	var y_min: int = origin.y
	var x_max: int = origin.x + w - 1
	var y_max: int = origin.y + h - 1
	var footprint_min := Vector2i(x_min, y_min)
	var footprint_max := Vector2i(x_max, y_max)
	if is_cave_mode:
		footprint_min = Vector2i(x_min - 1, y_min - 1)
		footprint_max = Vector2i(x_max + 1, y_max + 1)
	var info: Dictionary = {
		"anchor": anchor,
		"mode": mode_value,
		"mode_name": DigJob.get_mode_name(mode_value),
		"is_cave": is_cave_mode,
		"valid": false,
		"reason": "not_ready",
		"x_min": x_min,
		"x_max": x_max,
		"y_min": y_min,
		"y_max": y_max,
		"footprint_min": footprint_min,
		"footprint_max": footprint_max,
		"width_cells": w,
		"height_cells": h,
		"brush_depth": brush_depth,
		"rows": 0,
		"depth": 0,
		"z_start": 0,
		"cells": [],
		"interior_cells": [],
		"shell_cells": [],
		"base_cells": [],
		"opening_cells": [],
		"write_shell_cells": [],
		"job_cells": [],
		"occupied_cells": [],
	}
	var adapter := _get_adapter()
	var world_size: Vector3i = VoxelWorld.WORLD_SIZE_VOXELS
	if adapter != null:
		world_size = adapter.get_world_size()
	if world_size.x <= 0 or world_size.y <= 0 or world_size.z <= 0:
		return info
	var rows: int = mini(brush_depth, world_size.z)
	if rows < 1:
		return info
	info["rows"] = rows
	info["depth"] = rows
	# Клетки внутреннего объёма (порядок: z, x, y — как в create_dig_job).
	var interior: Array[Vector3i] = []
	for z in range(rows):
		for x in range(x_min, x_max + 1):
			for y in range(y_min, y_max + 1):
				interior.append(Vector3i(x, y, z))
	# Клетки оболочки/основания (кольцо 1 воксель вокруг внутреннего
	# прямоугольника × rows) — только для пещер.
	var shell: Array[Vector3i] = []
	var base_cells: Array[Vector3i] = []
	if is_cave_mode:
		for z in range(rows):
			for x in range(footprint_min.x, footprint_max.x + 1):
				for y in range(footprint_min.y, footprint_max.y + 1):
					if x >= x_min and x <= x_max and y >= y_min and y <= y_max:
						continue
					var cell := Vector3i(x, y, z)
					shell.append(cell)
					if y == y_min - 1:
						base_cells.append(cell)
	info["interior_cells"] = interior
	info["shell_cells"] = shell
	info["base_cells"] = base_cells
	var all_cells: Array[Vector3i] = []
	all_cells.append_array(interior)
	all_cells.append_array(shell)
	info["cells"] = all_cells
	if adapter == null or not adapter.is_world_loaded():
		info["reason"] = "not_ready"
		return info
	# Границы мира: весь штамп (внутренность + оболочка) обязан влезть в мир.
	if footprint_min.x < 0 or footprint_min.y < 0 \
			or footprint_max.x >= world_size.x or footprint_max.y >= world_size.y:
		info["reason"] = "out_of_world"
		return info
	# INDESTRUCTIBLE в footprint (рамка мира, оболочка/основание уже стоящей
	# пещеры) — пересекать нельзя.
	for cell: Vector3i in all_cells:
		if adapter.get_material(cell) == MaterialDefs.INDESTRUCTIBLE:
			info["reason"] = "indestructible"
			return info
	var occupied: Dictionary = _occupied_cells()
	var occupied_cells: Array[Vector3i] = []
	for cell: Vector3i in all_cells:
		if occupied.has(cell):
			occupied_cells.append(cell)
	info["occupied_cells"] = occupied_cells
	if not is_cave_mode:
		# Тоннель: клетки z=0..1; AIR и занятые незавершёнными заданиями
		# пропускаются (частично выкопанный тоннель добирает остаток).
		var tunnel_job_cells: Array[Vector3i] = []
		for cell: Vector3i in interior:
			if occupied.has(cell):
				continue
			if MaterialDefs.is_diggable(adapter.get_material(cell)):
				tunnel_job_cells.append(cell)
		info["job_cells"] = tunnel_job_cells
		if tunnel_job_cells.is_empty():
			info["reason"] = "already_dug"
			return info
		info["valid"] = true
		info["reason"] = ""
		return info
	# Пещера: пересечение с незавершёнными заданиями запрещает постановку
	# (оболочка не должна перетирать чужие клетки задания).
	if not occupied_cells.is_empty():
		info["reason"] = "occupied"
		return info
	# Проёмы (P1-2, P2-9): только клетки оболочки, КРОМЕ основания (нижний ряд
	# y == y_min-1 — основание ВСЕГДА пишется INDESTRUCTIBLE и никогда не проём,
	# даже если под ним AIR). Клетка оболочки — проём, если 4-сосед по X/Y (тот
	# же z) вне footprint — AIR (уже выкопанный тоннель/пещера снаружи) ИЛИ
	# сосед — клетка внутренности, которая уже AIR (тоннель проходит
	# сквозь/внутрь пещеры). Открытая передняя грань z<0 и граница мира проёмом
	# не считаются (мир замкнут рамкой). Проёмов может быть несколько (тоннель с
	# двух противоположных сторон → вход и выход, с одной — один проём);
	# достаточно хотя бы одного, иначе reason = "no_opening" и мир не меняется.
	# Все не-проёмные клетки оболочки (включая основание) → INDESTRUCTIBLE.
	var footprint: Dictionary = {}
	for cell: Vector3i in all_cells:
		footprint[cell] = true
	var interior_set: Dictionary = {}
	for cell: Vector3i in interior:
		interior_set[cell] = true
	var openings: Array[Vector3i] = []
	var write_shell: Array[Vector3i] = []
	for cell: Vector3i in shell:
		if cell.y == y_min - 1:
			write_shell.append(cell)
			continue
		var is_opening: bool = false
		for offset: Vector3i in [Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
				Vector3i(0, 1, 0), Vector3i(0, -1, 0)]:
			var neighbor: Vector3i = cell + offset
			if neighbor.x < 0 or neighbor.y < 0 \
					or neighbor.x >= world_size.x or neighbor.y >= world_size.y:
				continue
			if footprint.has(neighbor) and not interior_set.has(neighbor):
				continue
			if adapter.get_material(neighbor) == MaterialDefs.AIR:
				is_opening = true
				break
		if is_opening:
			openings.append(cell)
		else:
			write_shell.append(cell)
	info["opening_cells"] = openings
	info["write_shell_cells"] = write_shell
	if openings.is_empty():
		info["reason"] = "no_opening"
		return info
	var cave_job_cells: Array[Vector3i] = []
	for cell: Vector3i in interior:
		if MaterialDefs.is_diggable(adapter.get_material(cell)):
			cave_job_cells.append(cell)
	info["job_cells"] = cave_job_cells
	if cave_job_cells.is_empty():
		info["reason"] = "no_cells"
		return info
	info["valid"] = true
	info["reason"] = ""
	return info


## Поставить кисть-штамп (anchor — клетка XY под курсором; p_mode — режим):
##   - штамп недопустим (analyze_stamp.valid == false) → null, мир не меняется;
##   - TUNNEL: создаётся задание на оставшиеся копаемые клетки 3×3×2
##     (z=0..1; задний ряд z=2 не трогается);
##   - пещера: клетки оболочки (write_shell_cells) сразу записываются в мир
##     INDESTRUCTIBLE, проёмы (opening_cells) остаются/становятся AIR, HP этих
##     клеток сбрасывается (clear_cell_hp), граф проходимости обновляется
##     пакетно (update_after_cells), затем создаётся задание на внутренний
##     объём (копаемые клетки z=0..2) с mode пещеры и габаритами внутреннего
##     прямоугольника (height_cells = H, depth = rows).
##   - P2-10: rows валидируется (DEPTH_MIN..DEPTH_MAX) ДО записи материалов;
##     если create_dig_job не удалось — материалы откатываются к исходным,
##     граф пересчитывается (атомарность).
## Возвращает созданное задание или null.
func create_brush_job(anchor: Vector2i, p_mode: int = DigJob.Mode.TUNNEL) -> DigJob:
	var info: Dictionary = analyze_stamp(anchor, p_mode)
	if not bool(info.get("valid", false)):
		return null
	var adapter := _get_adapter()
	if adapter == null or not adapter.is_world_loaded():
		return null
	var mode_value: int = int(info.get("mode", DigJob.Mode.TUNNEL))
	var rows: int = int(info.get("rows", 0))
	var rect_min := Vector2i(int(info.get("x_min", 0)), int(info.get("y_min", 0)))
	var rect_max := Vector2i(int(info.get("x_max", 0)), int(info.get("y_max", 0)))
	var height: int = int(info.get("height_cells", 0))
	# P2-10: валидация габаритов ДО любых записей в мир (атомарность).
	if rows < DEPTH_MIN or rows > DEPTH_MAX or height <= 0:
		return null
	var changed: Array[Vector3i] = []
	var originals: Array[Dictionary] = []
	if bool(info.get("is_cave", false)):
		var openings: Array[Vector3i] = _typed_stamp_cells(info.get("opening_cells", []))
		for cell: Vector3i in openings:
			clear_cell_hp(cell)
			var material: int = adapter.get_material(cell)
			if material != MaterialDefs.AIR:
				if adapter.set_material(cell, MaterialDefs.AIR):
					changed.append(cell)
					originals.append({"cell": cell, "material": material})
		var write_shell: Array[Vector3i] = _typed_stamp_cells(info.get("write_shell_cells", []))
		for cell: Vector3i in write_shell:
			clear_cell_hp(cell)
			var material: int = adapter.get_material(cell)
			if material != MaterialDefs.INDESTRUCTIBLE:
				if adapter.set_material(cell, MaterialDefs.INDESTRUCTIBLE):
					changed.append(cell)
					originals.append({"cell": cell, "material": material})
		if not changed.is_empty():
			var graph := get_walkability_graph()
			if graph != null and graph.is_built():
				graph.update_after_cells(changed)
	var job: DigJob = create_dig_job(rect_min, rect_max, rows, mode_value, height, 0)
	if job == null and not originals.is_empty():
		# P2-10: откат — вернуть исходные материалы и пересчитать граф.
		for entry: Dictionary in originals:
			var original_cell: Vector3i = entry.get("cell", Vector3i.ZERO)
			adapter.set_material(original_cell, int(entry.get("material", MaterialDefs.AIR)))
		var rollback_graph := get_walkability_graph()
		if rollback_graph != null and rollback_graph.is_built():
			rollback_graph.update_after_cells(changed)
	return job


## Типизированная копия списка клеток из Dictionary-результата analyze_stamp.
func _typed_stamp_cells(raw: Variant) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if raw is Array:
		for item: Variant in (raw as Array):
			if item is Vector3i:
				result.append(item as Vector3i)
	return result


# --- Назначение и жизненный цикл ---

## Свободен ли гном: нет задания, на которое он назначен (ASSIGNED/MOVING/DIGGING).
func is_dwarf_free(dwarf_id: int) -> bool:
	if dwarf_id < 0:
		return false
	if _busy_dwarves.has(dwarf_id):
		var job: DigJob = _busy_dwarves[dwarf_id]
		if job != null and not job.is_finished() and job.has_worker(dwarf_id):
			return false
		_busy_dwarves.erase(dwarf_id)
	return true


## Задание, на которое назначен гном (null — гном свободен).
func get_active_job_for_dwarf(dwarf_id: int) -> DigJob:
	if is_dwarf_free(dwarf_id):
		return null
	return _busy_dwarves.get(dwarf_id) as DigJob


## Доступное задание для свободного гнома:
##   1) первое по очереди PENDING-задание (FIFO), не пропущенное этим гномом
##      (skip_job_for_dwarf);
##   2) иначе — активное задание (ASSIGNED/MOVING/DIGGING) с незанятыми
##      клетками, на которое гном ещё может быть назначен (несколько гномов
##      на одну большую область).
## Занятому гному — null. Само задание НЕ назначается (назначение — assign_job).
func get_available_job(dwarf_id: int) -> DigJob:
	if not is_dwarf_free(dwarf_id):
		return null
	_prune_skipped()
	refresh_if_graph_changed()
	var index := 0
	while index < _pending_jobs.size():
		var job: DigJob = _pending_jobs[index]
		if job == null or job.state != DigJob.State.PENDING or not job.workers.is_empty():
			# Устаревшая запись очереди (уже назначено/завершено/отменено).
			_pending_jobs.remove_at(index)
			continue
		if _skipped.has(_skip_key(dwarf_id, job.id)):
			index += 1
			continue
		return job
	for job: DigJob in jobs:
		if job == null or job.is_finished():
			continue
		if job.state != DigJob.State.ASSIGNED and job.state != DigJob.State.MOVING \
				and job.state != DigJob.State.DIGGING:
			continue
		if _skipped.has(_skip_key(dwarf_id, job.id)):
			continue
		if not _can_join_job(job, dwarf_id):
			continue
		return job
	return null


## Назначить гнома на задание. СТРОГО без дублей: гном — свободен и ещё не
## назначен на это задание; задание не завершено/BLOCKED/SUSPENDED и имеет
## незанятые клетки (PENDING или активное с запасом клеток под работников:
## workers < remaining). Возвращает true при успехе (state → ASSIGNED/MOVING/
## DIGGING по работникам, сигнал job_assigned).
func assign_job(job: DigJob, dwarf_id: int) -> bool:
	if job == null or dwarf_id < 0:
		return false
	if not jobs.has(job):
		return false
	if job.is_finished() or job.state == DigJob.State.BLOCKED or job.state == DigJob.State.SUSPENDED:
		return false
	if not is_dwarf_free(dwarf_id):
		return false
	if not _can_join_job(job, dwarf_id):
		return false
	if not job.add_worker(dwarf_id):
		return false
	job.set_worker_state(dwarf_id, DigJob.State.ASSIGNED)
	_pending_jobs.erase(job)
	_busy_dwarves[dwarf_id] = job
	job.assigned_dwarf_id = job.workers[0]
	job.state = job.recompute_state()
	job_assigned.emit(job, dwarf_id)
	return true


## Отметить, что гном идёт к рабочей позиции (ASSIGNED → MOVING у работника).
func mark_moving(job: DigJob, dwarf_id: int) -> bool:
	return _set_worker_state(job, dwarf_id, DigJob.State.MOVING)


## Отметить, что гном копает (работник → DIGGING).
func mark_digging(job: DigJob, dwarf_id: int) -> bool:
	return _set_worker_state(job, dwarf_id, DigJob.State.DIGGING)


## Совместимость v0.9.0: гном приступил к выполнению (ASSIGNED → MOVING).
## Все работники в состоянии ASSIGNED переводятся в MOVING.
func mark_in_progress(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	if job.state != DigJob.State.ASSIGNED:
		return false
	for dwarf_id: int in job.workers:
		if job.get_worker_state(dwarf_id) == DigJob.State.ASSIGNED:
			job.set_worker_state(dwarf_id, DigJob.State.MOVING)
	job.state = job.recompute_state()
	return true


## Освободить одного гнома от задания (гном не смог приступить / потерял
## доступ / застрял): резерв его клеток снимается, гном освобождается. Если
## остались другие работники — задание продолжает выполняться ими; если
## работников не осталось — задание возвращается в PENDING или SUSPENDED
## (нет подхода), DONE/ BLOCKED (см. _settle_job_without_workers).
func release_dwarf(job: DigJob, dwarf_id: int) -> bool:
	if job == null or job.is_finished():
		return false
	if not job.has_worker(dwarf_id):
		return false
	job.remove_worker(dwarf_id)
	release_dwarf_claims(job, dwarf_id)
	if _busy_dwarves.has(dwarf_id) and _busy_dwarves[dwarf_id] == job:
		_busy_dwarves.erase(dwarf_id)
	job.assigned_dwarf_id = job.workers[0] if not job.workers.is_empty() else -1
	if not job.workers.is_empty():
		job.state = job.recompute_state()
		return true
	return _settle_job_without_workers(job)


## Убрать гнома dwarf_id из всех заданий и резервов (P1-2: гном удалён/погиб).
## Снимает его с заданий (release_dwarf — резерв клеток снимается, задание без
## работников возвращается в PENDING/SUSPENDED/BLOCKED/DONE), освобождает любые
## его резервы клеток в остальных заданиях, чистит _busy_dwarves. После вызова
## is_dwarf_free(dwarf_id) == true, клетки не зарезервированы. Вызывается из
## WorldDwarf._exit_tree и refresh_job_states (для мёртвых работников).
func cleanup_dwarf(dwarf_id: int) -> void:
	if dwarf_id < 0:
		return
	for job: DigJob in jobs.duplicate():
		if job == null or job.is_finished():
			continue
		if job.has_worker(dwarf_id):
			release_dwarf(job, dwarf_id)
		else:
			# Гном мог числиться только в резервах (без workers) — снять их.
			release_dwarf_claims(job, dwarf_id)
	_busy_dwarves.erase(dwarf_id)


## Освободить задание целиком (все гномы снимаются, весь резерв клеток
## снимается). Задание возвращается в очередь (PENDING), приостанавливается
## (SUSPENDED — нет доступного подхода), блокируется (BLOCKED) или завершается
## (DONE — копаемых клеток не осталось). Пока мир не загружен (adapter == null
## или !is_world_loaded()), остаток клеток не оценивается: задание просто
## возвращается в очередь без ложного complete_job.
func release_job(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	for dwarf_id: int in job.workers.duplicate():
		if _busy_dwarves.has(dwarf_id) and _busy_dwarves[dwarf_id] == job:
			_busy_dwarves.erase(dwarf_id)
	job.workers.clear()
	job.worker_states.clear()
	job.cell_claims.clear()
	job.assigned_dwarf_id = -1
	job.state = DigJob.State.PENDING
	_pending_jobs.erase(job)
	return _settle_job_without_workers(job)


## Завершить задание (все клетки разрушены): state → DONE, исполнители сняты,
## резерв очищен, сигнал job_done. Задание остаётся в реестре jobs (история),
## тяжёлый массив cells очищается (total_count/done_count сохраняются).
## P2-4: все клетки задания разрушены (в т.ч. внешне, без mark_cell_done) —
## done_count доводится до total_count, get_remaining_count() == 0.
func complete_job(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	job.state = DigJob.State.DONE
	job.assigned_dwarf_id = -1
	_pending_jobs.erase(job)
	_release_busy_job(job)
	job.workers.clear()
	job.worker_states.clear()
	job.cell_claims.clear()
	var total_completed: int = maxi(job.total_count, job.cells.size() + job.done_count)
	job.drop_cells()
	job.total_count = total_completed
	job.done_count = total_completed
	job_done.emit(job)
	return true


## Псевдоним complete_job (короткая форма из контракта v0.9.0).
func complete(job: DigJob) -> bool:
	return complete_job(job)


## Отменить задание (игрок снял выделение/задание): state → CANCELLED,
## исполнители сняты, резерв очищен, сигнал job_cancelled. Задание остаётся в
## реестре jobs (история), тяжёлый массив cells очищается.
func cancel_job(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	job.assigned_dwarf_id = -1
	job.state = DigJob.State.CANCELLED
	_pending_jobs.erase(job)
	_release_busy_job(job)
	job.workers.clear()
	job.worker_states.clear()
	job.cell_claims.clear()
	job_cancelled.emit(job)
	job.drop_cells()
	return true


## Псевдоним cancel_job (короткая форма из контракта v0.9.0).
func cancel(job: DigJob) -> bool:
	return cancel_job(job)


## Отменить последнее невыполненное задание игрока (клавиша X/Delete):
## с конца реестра jobs ищется последнее задание в состоянии PENDING / ASSIGNED
## / SUSPENDED (работающего гнома в MOVING/DIGGING и BLOCKED не трогаем).
## Возвращает отменённое задание или null, если отменять нечего.
## P1-2: перед выбором задания чистятся мёртвые работники — задание, за которым
## числился удалённый/погибший гном, сначала возвращается в PENDING/SUSPENDED.
func cancel_last_pending_job() -> DigJob:
	_purge_dead_dwarves()
	var index: int = jobs.size() - 1
	while index >= 0:
		var job: DigJob = jobs[index]
		index -= 1
		if job == null or job.is_finished():
			continue
		if job.state == DigJob.State.PENDING or job.state == DigJob.State.ASSIGNED \
				or job.state == DigJob.State.SUSPENDED:
			if cancel_job(job):
				return job
	return null


## Копаемые клетки задания по текущим данным мира (ещё не разрушенные и
## пригодные для копки). Используется исполнителем и release_job.
func get_remaining_cells(job: DigJob) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if job == null:
		return result
	var adapter := _get_adapter()
	if adapter == null:
		return result
	for cell: Vector3i in job.cells:
		if MaterialDefs.is_diggable(adapter.get_material(cell)):
			result.append(cell)
	return result


## Учесть разрушение клетки задания (вызывается исполнителем после успешного
## adapter.set_material(cell, AIR)): резерв клетки снимается, done_count++,
## клетка удаляется из активного списка. Если копаемых клеток не осталось —
## задание завершается (DONE, все клетки AIR) или блокируется (BLOCKED,
## остались некопаемые клетки). Возвращает true, если задание закрыто
## (DONE/BLOCKED — исполнителю больше нечего копать в этом задании).
func on_cell_destroyed(job: DigJob, cell: Vector3i) -> bool:
	if job == null or job.is_finished():
		return false
	release_claim(job, cell)
	job.mark_cell_done(cell)
	var adapter := _get_adapter()
	if adapter != null and adapter.is_world_loaded():
		var remaining := get_remaining_cells(job)
		if remaining.is_empty():
			if job.cells.is_empty() or _all_cells_air(job, adapter):
				complete_job(job)
			else:
				_set_blocked_state(job)
			return true
	job.state = job.recompute_state()
	return false


## Завершить или заблокировать задание, если копаемых клеток не осталось
## (вызывается исполнителем при планировании: остаток пуст). true — задание
## переведено в DONE/BLOCKED (или уже завершено).
func finish_or_block_job(job: DigJob) -> bool:
	if job == null:
		return false
	if job.is_finished():
		return true
	var adapter := _get_adapter()
	if adapter == null or not adapter.is_world_loaded():
		return false
	if not get_remaining_cells(job).is_empty():
		return false
	if job.cells.is_empty() or _all_cells_air(job, adapter):
		return complete_job(job)
	return _set_blocked_state(job)


# --- Резервирование клеток (обёртки над DigJob) ---

## Зарезервировать клетку задания за гномом (клетка не занята другим гномом).
func claim_cell(job: DigJob, cell: Vector3i, dwarf_id: int) -> bool:
	if job == null or job.is_finished() or dwarf_id < 0:
		return false
	if not job.claim_cell(cell, dwarf_id):
		return false
	cell_claimed.emit(job, cell, dwarf_id)
	return true


## Снять резерв клетки (true — резерв был).
func release_claim(job: DigJob, cell: Vector3i) -> bool:
	if job == null:
		return false
	var old_dwarf: int = job.get_cell_claim(cell)
	if not job.release_cell(cell):
		return false
	cell_released.emit(job, cell, old_dwarf)
	return true


## Снять все резервы гнома в задании (число снятых клеток).
func release_dwarf_claims(job: DigJob, dwarf_id: int) -> int:
	if job == null:
		return 0
	var released_cells: Array[Vector3i] = job.get_claimed_cells(dwarf_id)
	var count: int = job.release_dwarf_cells(dwarf_id)
	for cell: Vector3i in released_cells:
		cell_released.emit(job, cell, dwarf_id)
	return count


## Занята ли клетка задания (любым гномом).
func is_cell_claimed(job: DigJob, cell: Vector3i) -> bool:
	if job == null:
		return false
	return job.is_cell_claimed(cell)


## id гнома, зарезервировавшего клетку задания (-1 — не занята).
func get_cell_claim(job: DigJob, cell: Vector3i) -> int:
	if job == null:
		return DigJob.NO_WORKER
	return job.get_cell_claim(cell)


## Незанятые копаемые клетки задания (кандидаты для claim).
func get_claimable_cells(job: DigJob, _dwarf_id: int = -1) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if job == null or job.is_finished():
		return result
	var adapter := _get_adapter()
	for cell: Vector3i in job.get_unclaimed_cells():
		if adapter == null or MaterialDefs.is_diggable(adapter.get_material(cell)):
			result.append(cell)
	return result


# --- Доступность: SUSPENDED / BLOCKED / PENDING / DONE ---

## Пересчитать доступность заданий по текущим материалам мира и графу
## проходимости:
##   - работники, которых больше нет в сцене (удалён/погиб), снимаются с
##     заданий и резервов (P1-2: cleanup_dwarf);
##   - нет копаемых клеток: все клетки AIR → DONE (complete_job), иначе BLOCKED;
##   - есть копаемые клетки, но ни один гном не может подойти к работе (нет
##     достижимой рабочей позиции у оставшихся клеток) → SUSPENDED;
##   - доступ появился → SUSPENDED/BLOCKED → PENDING (сигнал job_resumed);
##   - доступ пропал у PENDING → SUSPENDED (сигнал job_suspended).
## Итоговое состояние выбирается ПОСЛЕ расчёта достижимости (P2-3): для
## недостижимого BLOCKED-задания не эмитится job_resumed и оно не попадает
## промежуточно в _pending_jobs — сразу SUSPENDED (+job_suspended).
## Активные задания (ASSIGNED/MOVING/DIGGING) не трогаются — их ведут гномы.
## Вызывается при изменении графа (WorldDwarf после раскопки) и лениво из
## get_available_job при смене версии графа.
func refresh_job_states() -> void:
	var adapter := _get_adapter()
	if adapter == null or not adapter.is_world_loaded():
		return
	var graph := get_walkability_graph()
	_graph_version_seen = graph.version if graph != null else -1
	_purge_dead_dwarves()
	var reach_sets: Array[Dictionary] = []
	var reach_ready: bool = false
	for job: DigJob in jobs:
		if job == null or job.is_finished():
			continue
		if job.state == DigJob.State.ASSIGNED or job.state == DigJob.State.MOVING \
				or job.state == DigJob.State.DIGGING:
			continue
		if job.cells.is_empty():
			continue
		var remaining := get_remaining_cells(job)
		if remaining.is_empty():
			if _all_cells_air(job, adapter):
				complete_job(job)
			elif job.state != DigJob.State.BLOCKED:
				_set_blocked_state(job)
			continue
		if not reach_ready:
			reach_sets = _collect_reachable_sets(graph)
			reach_ready = true
		var accessible: bool = _is_accessible_via_sets(graph, remaining, reach_sets)
		if accessible:
			if job.state == DigJob.State.SUSPENDED or job.state == DigJob.State.BLOCKED:
				_set_pending(job)
				job_resumed.emit(job)
			elif job.state == DigJob.State.PENDING and not _pending_jobs.has(job):
				_pending_jobs.append(job)
		else:
			if job.state == DigJob.State.PENDING or job.state == DigJob.State.BLOCKED:
				_set_suspended_state(job)
				job_suspended.emit(job)


## Ленивый пересчёт доступности, если граф проходимости изменился с прошлой
## проверки (version вырос после build/update_after_change).
func refresh_if_graph_changed() -> void:
	if _current_graph_version() != _graph_version_seen:
		refresh_job_states()


## Принудительно приостановить задание (SUSPENDED): снять работников и резерв.
func suspend_job(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	if job.state == DigJob.State.SUSPENDED:
		return true
	_set_suspended_state(job)
	job_suspended.emit(job)
	return true


## Принудительно заблокировать задание (BLOCKED): снять работников и резерв.
func block_job(job: DigJob) -> bool:
	return _set_blocked_state(job)


# --- Добыча (минимальный прототип ресурсов) ---

## Учёт добычи: клетка разрушена (вызывается исполнителем после успешного
## adapter.set_material(cell, AIR)). Увеличивает harvested[material] и эмитит
## resource_harvested(material, cell).
func report_harvest(material: int, cell: Vector3i) -> void:
	harvested[material] = int(harvested.get(material, 0)) + 1
	resource_harvested.emit(material, cell)


# --- Реестр повреждений клеток (HP — свойство мира) ---

## Оставшееся время копки клетки при силе 1 (сек) из общего реестра. Если
## клетка ещё не повреждена (записи нет или hp <= 0) — инициализируется
## MaterialDefs.get_dig_durability(material) (минимум 1.0 для некопаемых) и
## сохраняется. Время разрушения с силой P: hp / P.
func get_cell_hp(cell: Vector3i, material: int) -> float:
	var hp: float = float(_cell_hp.get(cell, 0.0))
	if hp <= 0.0:
		hp = MaterialDefs.get_dig_durability(material)
		if hp <= 0.0:
			hp = 1.0
		_cell_hp[cell] = hp
	return hp


## Записать оставшееся время копки клетки (hp <= 0 — запись сбрасывается).
func set_cell_hp(cell: Vector3i, hp: float) -> void:
	if hp <= 0.0:
		_cell_hp.erase(cell)
	else:
		_cell_hp[cell] = hp


## Сбросить запись HP клетки (клетка разрушена / переведена в AIR / стала
## некопаемой). HP клетки — свойство мира, поэтому сброс только при
## разрушении; release/cancel/передача задания HP сохраняют.
func clear_cell_hp(cell: Vector3i) -> void:
	_cell_hp.erase(cell)


## Общий словарь реестра HP (Vector3i → float) — для совместимости с публичным
## полем WorldDwarf.cell_hp (ссылка без копирования).
func get_cell_hp_registry() -> Dictionary:
	return _cell_hp


# --- Пропуски заданий гномами ---

## Временно пометить задание недоступным для конкретного гнома (гном не нашёл
## достижимой рабочей позиции). Пропуск действует до изменения графа
## проходимости (version) — после новых раскопок задание снова пробуется.
func skip_job_for_dwarf(job: DigJob, dwarf_id: int) -> void:
	if job == null:
		return
	_prune_skipped()
	_skipped[_skip_key(dwarf_id, job.id)] = true


# --- Граф проходимости сцены ---

## Общий граф проходимости сцены (RefCounted). Создаётся лениво; строится по
## адаптеру, как только мир загружен (до загрузки блоки отдают AIR — строить
## граф раньше нельзя). null — адаптер ещё не готов.
func get_walkability_graph() -> WalkabilityGraph:
	var adapter := _get_adapter()
	if adapter == null:
		return null
	if _walkability == null:
		_walkability = WalkabilityGraph.new()
	if not _walkability.is_built() and adapter.is_world_loaded():
		_walkability.build(adapter)
	return _walkability


# --- Внутреннее ---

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


## Может ли гном присоединиться к заданию: гном не назначен, задание активно/
## ожидает, есть незанятая копаемая клетка и работников меньше, чем клеток
## (на 1-клеточное задание второго гнома не назначаем).
func _can_join_job(job: DigJob, dwarf_id: int) -> bool:
	if job.has_worker(dwarf_id):
		return false
	var remaining := get_remaining_cells(job)
	if remaining.is_empty():
		# Мир не загружен — оценить остаток нельзя: доверяем списку cells.
		var adapter := _get_adapter()
		if adapter == null or not adapter.is_world_loaded():
			if job.cells.is_empty():
				return false
			return job.workers.size() < job.cells.size()
		return false
	var unclaimed: int = 0
	for cell: Vector3i in remaining:
		if not job.is_cell_claimed(cell):
			unclaimed += 1
	if unclaimed <= 0:
		return false
	return job.workers.size() < remaining.size()


## Выставить состояние работника и пересчитать состояние задания.
func _set_worker_state(job: DigJob, dwarf_id: int, worker_state: DigJob.State) -> bool:
	if job == null or job.is_finished():
		return false
	if not job.has_worker(dwarf_id):
		return false
	if not job.set_worker_state(dwarf_id, worker_state):
		return false
	job.state = job.recompute_state()
	return true


## Задание осталось без работников: решить PENDING / SUSPENDED / BLOCKED / DONE.
func _settle_job_without_workers(job: DigJob) -> bool:
	job.state = DigJob.State.PENDING
	var adapter := _get_adapter()
	# Без готового/загруженного мира нельзя судить об остатке клеток (блоки
	# отдают AIR-заглушки) — просто в очередь, без complete.
	if adapter == null or not adapter.is_world_loaded():
		_set_pending(job)
		return true
	if job.cells.is_empty():
		return complete_job(job)
	var remaining := get_remaining_cells(job)
	if remaining.is_empty():
		if _all_cells_air(job, adapter):
			return complete_job(job)
		return _set_blocked_state(job)
	if _is_remaining_accessible(remaining):
		_set_pending(job)
		return true
	_set_suspended_state(job)
	return true


## Вернуть задание в очередь PENDING (без дублей в очереди).
func _set_pending(job: DigJob) -> void:
	job.state = DigJob.State.PENDING
	job.assigned_dwarf_id = -1
	if not _pending_jobs.has(job):
		_pending_jobs.append(job)


## Приостановить задание (SUSPENDED): снять работников/резерв из очереди.
func _set_suspended_state(job: DigJob) -> void:
	job.state = DigJob.State.SUSPENDED
	_pending_jobs.erase(job)
	job.assigned_dwarf_id = -1
	_release_busy_job(job)
	job.workers.clear()
	job.worker_states.clear()
	job.cell_claims.clear()


## Заблокировать задание (BLOCKED): оставшиеся клетки некопаемые.
func _set_blocked_state(job: DigJob) -> bool:
	if job == null or job.is_finished():
		return false
	if job.state == DigJob.State.BLOCKED:
		return true
	job.state = DigJob.State.BLOCKED
	_pending_jobs.erase(job)
	job.assigned_dwarf_id = -1
	_release_busy_job(job)
	job.workers.clear()
	job.worker_states.clear()
	job.cell_claims.clear()
	job_blocked.emit(job)
	return true


## Все ли клетки задания сейчас AIR (разрушены).
func _all_cells_air(job: DigJob, adapter: VoxelWorldAdapter) -> bool:
	for cell: Vector3i in job.cells:
		if adapter.get_material(cell) != MaterialDefs.AIR:
			return false
	return true


## Есть ли доступный подход к оставшимся клеткам от текущих позиций гномов.
func _is_remaining_accessible(remaining: Array[Vector3i]) -> bool:
	var graph := get_walkability_graph()
	if graph == null or not graph.is_built():
		return true
	if _get_dwarves().is_empty():
		return true
	var reach_sets: Array[Dictionary] = _collect_reachable_sets(graph)
	if reach_sets.is_empty():
		return true
	return _is_accessible_via_sets(graph, remaining, reach_sets)


## Наборы достижимых узлов графа от текущих позиций (ступней) гномов.
## P2-7c: кеш по версии графа и клеткам ступней гномов — пока граф и позиции
## не менялись, Dijkstra повторно не выполняется (refresh_job_states вызывает
## этот метод многократно при неизменном графе).
func _collect_reachable_sets(graph: WalkabilityGraph) -> Array[Dictionary]:
	var empty: Array[Dictionary] = []
	if graph == null or not graph.is_built():
		return empty
	var feet_cells: Array[Vector3i] = []
	for dwarf: WorldDwarf in _get_dwarves():
		if not is_instance_valid(dwarf) or not dwarf.is_inside_tree():
			continue
		var feet: Vector3i = dwarf.get_feet_cell()
		if graph.has_node(feet):
			feet_cells.append(feet)
	if _reach_cache_version == graph.version and _reach_cache_feet == feet_cells:
		return _reach_cache_sets
	_reach_cache_version = graph.version
	_reach_cache_feet = feet_cells
	_reach_cache_sets = []
	for feet: Vector3i in feet_cells:
		_reach_cache_sets.append(graph.get_reachable_nodes(feet))
	return _reach_cache_sets


## Доступна ли хотя бы одна из клеток cells из наборов достижимости reach_sets.
func _is_accessible_via_sets(graph: WalkabilityGraph, cells: Array[Vector3i],
		reach_sets: Array[Dictionary]) -> bool:
	if graph == null or not graph.is_built():
		return true
	if reach_sets.is_empty():
		return true
	for cell: Vector3i in cells:
		for pos: Vector3i in graph.get_work_positions(cell):
			for reachable: Dictionary in reach_sets:
				if reachable.has(pos):
					return true
	return false


## Гномы сцены (WorldDwarf — прямые или вложенные узлы мира).
func _get_dwarves() -> Array[WorldDwarf]:
	var result: Array[WorldDwarf] = []
	var world := _get_world()
	if world == null:
		return result
	_collect_dwarves(world, result)
	return result


func _collect_dwarves(node: Node, result: Array[WorldDwarf]) -> void:
	for child in node.get_children():
		if child is WorldDwarf:
			result.append(child as WorldDwarf)
		else:
			_collect_dwarves(child, result)


## Клетки, уже входящие в незавершённые задания (все состояния, кроме DONE и
## CANCELLED): новая раскопка не пересекается с ними (P2-4: одна клетка не
## копается двумя заданиями). Словарь-множество Vector3i → true.
func _occupied_cells() -> Dictionary:
	var occupied: Dictionary = {}
	for job: DigJob in jobs:
		if job == null or job.is_finished():
			continue
		for cell: Vector3i in job.cells:
			occupied[cell] = true
	return occupied


## Живые гномы сцены: dwarf_id → true (WorldDwarf-узлы мира, находящиеся в
## дереве и не помеченные на удаление). Пусто, если мир не найден.
func _live_dwarf_ids() -> Dictionary:
	var live: Dictionary = {}
	for dwarf: WorldDwarf in _get_dwarves():
		if not is_instance_valid(dwarf):
			continue
		if not dwarf.is_inside_tree() or dwarf.is_queued_for_deletion():
			continue
		live[dwarf.dwarf_id] = true
	return live


## Почистить задания от мёртвых работников (P1-2): гном, которого больше нет в
## сцене (удалён/погиб), снимается со всех заданий и резервов (cleanup_dwarf).
## Если мир не найден, состав гномов неизвестен — ничего не трогаем.
func _purge_dead_dwarves() -> void:
	if _get_world() == null:
		return
	var live: Dictionary = _live_dwarf_ids()
	var dead: Array[int] = []
	for job: DigJob in jobs:
		if job == null or job.is_finished():
			continue
		for dwarf_id: int in job.workers:
			if not live.has(dwarf_id) and not dead.has(dwarf_id):
				dead.append(dwarf_id)
	for key: Variant in _busy_dwarves.keys():
		var dwarf_id: int = int(key)
		if not live.has(dwarf_id) and not dead.has(dwarf_id):
			dead.append(dwarf_id)
	for dwarf_id: int in dead:
		cleanup_dwarf(dwarf_id)


## Снять задание с занятых гномов (карта _busy_dwarves).
func _release_busy_job(job: DigJob) -> void:
	if job == null or _busy_dwarves.is_empty():
		return
	var to_erase: Array[int] = []
	for dwarf_id: int in _busy_dwarves.keys():
		if _busy_dwarves[dwarf_id] == job:
			to_erase.append(dwarf_id)
	for dwarf_id: int in to_erase:
		_busy_dwarves.erase(dwarf_id)


func _skip_key(dwarf_id: int, job_id: int) -> String:
	return "%d:%d" % [dwarf_id, job_id]


## Сбросить пропуски, если граф проходимости изменился (новые раскопки).
func _prune_skipped() -> void:
	var version := _current_graph_version()
	if version != _skip_graph_version:
		_skipped.clear()
		_skip_graph_version = version


func _current_graph_version() -> int:
	if _walkability != null:
		return _walkability.version
	return -1


## VoxelWorld — владелец мира: ищем вверх по родителям (узел может жить и в
## под-узле сцены).
func _get_world() -> VoxelWorld:
	if _world != null and is_instance_valid(_world):
		return _world
	var node: Node = get_parent()
	while node != null:
		if node is VoxelWorld:
			_world = node as VoxelWorld
			return _world
		node = node.get_parent()
	return null


## Адаптер мира (лениво, через VoxelWorld.get_adapter(); до готовности VoxelWorld — null).
func _get_adapter() -> VoxelWorldAdapter:
	if _adapter != null and is_instance_valid(_adapter):
		return _adapter
	var world := _get_world()
	if world == null:
		return null
	_adapter = world.get_adapter()
	return _adapter
