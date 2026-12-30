class_name VoxelWorldAdapter
extends RefCounted
## Единая точка доступа игровой логики к воксельному backend'у (ТЗ-world-v2 §10, Этап 2).
##
## Игровая логика (VoxelDigTool и будущие системы) работает только с этим классом и
## не зависит от внутренних классов Voxel Tools (VoxelTerrain/VoxelTool/VoxelBuffer):
## публичный API оперирует игровыми типами — int (ID материала), Vector3i (клетка),
## Vector3, Dictionary, Array[Vector3i]. Владелец адаптера — VoxelWorld: адаптер
## создаётся в VoxelWorld._ready() после VoxelTerrain, доступ — VoxelWorld.get_adapter().
##
## Решения по реализации (сверено с фактическим API Voxel Tools v1.7.0 GDExtension):
##   - VoxelTool берётся у VoxelTerrain один раз и кэшируется; канал ВСЕГДА явно
##     выставляется в VoxelBuffer.CHANNEL_TYPE (автовыбор канала в get_voxel_tool()
##     зависит от мешера: в SMOOTH он даёт SDF вместо ID материалов);
##   - get_material() вне мира возвращает NO_MATERIAL (-1), set_material() — false;
##     для клетки внутри границ, но в незагруженном блоке backend отдаёт 0 (AIR) —
##     до загрузки мира используйте is_world_loaded()/wait_until_loaded();
##   - do_box(begin, end) в v1.7.0 ВКЛЮЧАЕТ обе границы (проверено зондом: бокс
##     (30,10,20)..(31,12,22) меняет 18 клеток, а не 8), поэтому dig_box с
##     полуоткрытым контрактом [box_min, box_max) передаёт в backend end = hi - 1;
##   - do_sphere(center, radius) в v1.7.0 (канал TYPE) проверяет
##     |Vector3(cell) - center|² < radius², т.е. КООРДИНАТЫ УГЛА вокселя, а не центра
##     клетки (проверено зондом). Чтобы вырезанный шар совпадал с превью-сферой
##     с центром center, в backend передаётся center - (0.5, 0.5, 0.5): тогда условие
##     становится |cell_center - center|² < radius² (проверено: 17/17 клеток);
##   - do_box/do_sphere/set_voxel* на незагруженном блоке в v1.7.0 печатают
##     «Area not editable» и молча ничего не делают (get_voxel отдаёт 0/AIR).
##     Поэтому ДО подсчёта removed/false проверяется tool.is_area_editable(aabb)
##     (метод есть в v1.7.0), при false — 0/false без сигнала и без warning'ов:
##       * dig_box — точный бокс [lo, hi) после клэмпа по миру (его же проверяет do_box);
##       * dig_sphere — бокс сферы, расширенный на 2 клетки: do_sphere проверяет
##         is_area_editable на боксе [floor((center - 0.5) - r) - 2, ...] (проверено
##         зондом на частично загруженном мире: порог принятия по center.y равен
##         floor(center.y - 0.5 - r) - 2 == 16); padded бокс клэмпится по миру;
##       * set_material — клетка (AABB 1³).
##     Адаптер сам клэмпит область по границам мира [0, WORLD_SIZE);
##   - СИНХРОНИЗАЦИЯ SDF (ТЗ §12 Этап 2: «Изменять voxel/SDF данные»): BLOCKY-мешер
##     строит геометрию по каналу TYPE, а SMOOTH (VoxelMesherTransvoxel) — по каналу
##     SDF. Если править только TYPE, после переключения mesher_mode в SMOOTH полость
##     не появляется (проверено зондом: коллизий в тоннеле нет, капсула пролетает).
##     Поэтому dig_box/dig_sphere/set_material ПОСЛЕ каждой правки TYPE пересчитывают
##     SDF по ЕДИНОЙ схеме от занятости TYPE (см. _sync_sdf_cells /
##     _is_air_in_negative_octant):
##       sdf(cell) = +1, если среди 8 клеток {cell - (dx, dy, dz), dx,dy,dz ∈ {0,1}}
##                   есть AIR; иначе -1.
##     Обоснование схемы:
##       * Transvoxel ставит SDF-сэмпл индекса i в мировую точку i (угол клетки, а не
##         центр [i, i+1); проверено зондом: пузырь +1 в 3³ даёт границы ±1.5 от
##         угла), поэтому «чистая» занятость (SDF[i]=+1 только у AIR) съезжает на
##         -0.5 и сужает полость — капсула в SMOOTH-тоннеле застревает (проверено
##         зондом: x_max=8.5 вместо ~22.9);
##       * положительная область, расширенная на +1 клетку по каждой оси (8-клеточный
##         «отрицательный октант»), центрирует изоповерхность по центрам клеток и
##         расширяет полость на 0.5 с каждой стороны; для dig_box это В ТОЧНОСТИ
##         прежняя проверенная схема (+1 на [lo, hi] включительно, -1 на ободке):
##         SMOOTH-тоннель и капсула ведут себя так же (зонд: x_max=22.958 против
##         22.957), но теперь поле — чистая функция TYPE и НЕ зависит от порядка
##         соседних копаний (прежний halo перезаписывал твёрдую клетку за боксом
##         то в +1, то в -1 — «стенка переезжала»);
##       * изменение TYPE клетки влияет ровно на 8 SDF-клеток {cell + (0,1)³} (их
##         октант содержит изменённую клетку), поэтому после правки пересчитываются
##         они (объединение по всем изменённым клеткам) + согласованный ободок в
##         1 клетку (26-окрестность), который тоже получает ±1 по той же схеме:
##         без ободка соседи с генерационным SDF (величина ~2–10) сдвигают переход
##         к +1-сэмплу (проверено зондом: полость set_material(AIR) давала ±0.7
##         вместо ±1.0); значения всех клеток — чистая функция TYPE, поэтому
##         порядок соседних копаний не важен; клетки в незагруженных блоках
##         пропускаются (без warning аддона).
##     SDF-операции самого VoxelTool (do_box/do_sphere с channel=SDF) для этого не
##     годятся: бокс do_box выровнен по целым координатам и на тоннеле в 1 клетку даёт
##     нулевой SDF на обеих стенках (вырожденная поверхность) — проверено зондом.
##   - raycast_surface() — cutaway-aware (спецификация 2026-12-29, срез по Z):
##       * при ВЫКЛЮЧЕННОМ cutaway — физический луч по коллизиям VoxelTerrain с
##         маской ТОЛЬКО выделенного слоя terrain (слой 2; terrain.collision_layer=3:
##         слой 1 остаётся для капсул, слой 2 — для лучей по грунту) — чужие тела
##         на слое 1 (будущие гномы/здания) луч не перехватывают. Физический луч
##         даёт точную мировую точку и нормаль грани, согласованные с реальной
##         геометрией коллизий. Клетка по попаданию — сдвиг на полвокселя против
##         нормали; в SMOOTH нормаль не ортогональна осям и на рёбрах может дать
##         AIR — тогда перебираются соседи вокруг точки и берётся ближайшая твёрдая
##         клетка (см. _resolve_hit_cell);
##       * при ВКЛЮЧЁННОМ cutaway — DDA-луч по вокселям через канонический TYPE-канал
##         с пропуском скрытых передних рядов Z: шейдер cutaway_clip.gdshader
##         отбрасывает фрагменты с world.z < cut_z, значит ряд клеток z скрыт
##         целиком при z < z_cut / VOXEL_SIZE (z_cut=0.5 ⇒ скрыт ряд z=0;
##         z_cut=1.0 ⇒ скрыты z=0,1). Физический луч тут не годится: коллизии
##         передних рядов остаются, и луч из камеры попадал бы в невидимый ряд
##         z=0 вместо видимой стенки глубже. DDA возвращает точку входа на грани,
##         нормаль грани (±X/±Y/±Z), клетку и материал первой твёрдой видимой
##         клетки; границы мира и max_distance учитываются (см.
##         _raycast_surface_cutaway);
##       * состояние cutaway толкает CutawayController через set_cutaway_state()
##         после каждого изменения среза (в т.ч. отложенный _apply из _ready);
##   - set_material валидирует material: допустимы только ID по MaterialDefs.is_valid
##     (0..6: AIR..NORMAL, v0.10.0), иначе false (без записи в TYPE/SDF);
##   - ссылки _world/_terrain/_tool проверяются is_instance_valid (сброс при
##     освобождённых узлах/объектах — см. _get_terrain/_get_tool);
##   - перестройка меша/коллизий после правки асинхронная (задачи мешера в пуле
##     потоков VoxelEngine). Публичного сигнала «меш обновлён» у VoxelTerrain нет,
##     а is_area_meshed() остаётся true и во время перестройки (проверено зондом:
##     блок помечен is_loaded после первой сборки и не сбрасывается). Поэтому:
##       * is_world_loaded()/wait_until_loaded() — начальная загрузка: все
##         data-блоки мира загружены (VoxelTerrain.has_data_block) и все mesh-блоки
##         построены (VoxelTerrain.is_area_meshed);
##       * wait_for_rebuild() — ожидание перестройки после dig_*/set_material:
##         ждёт, пока счётчики задач VoxelEngine.get_stats() (tasks.meshing,
##         tasks.main_thread, tasks.generation, tasks.streaming, thread_pools.general)
##         опустеют на 2 кадра подряд после кадра планирования. В headless зонд
##         показал задержку перестройки 4–21 мс (1–2 кадра).

## Материал вне мира (get_material) и «нет попадания» (raycast_surface).
const NO_MATERIAL := -1
## Клетка-заглушка для промаха raycast_surface.
const INVALID_CELL := Vector3i(-1, -1, -1)

## ID материалов — единый источник правды в MaterialDefs.
const VOXEL_AIR: int = MaterialDefs.AIR
## ID руды (историческое имя; допустимы все ID 0..COUNT-1 по MaterialDefs.is_valid).
const VOXEL_ORE: int = MaterialDefs.ORE
## ID обычной земли (v0.10.0, ID 6).
const VOXEL_NORMAL: int = MaterialDefs.NORMAL

## Маска луча по грунту: только выделенный слой terrain (слой 2, бит 1 → значение 2),
## чтобы чужие тела на слое 1 не перехватывали луч (terrain.collision_layer = 3:
## слои 1 и 2).
const TERRAIN_RAY_MASK: int = VoxelWorld.PHYSICS_LAYER_TERRAIN

## Значения SDF-канала (воксельные единицы), которые пишет адаптер при правках:
## воздух — снаружи (+), твёрдая клетка у стенки — внутри (-). Изоповерхность
## Transvoxel проходит на 0.5 за пределами положительных сэмплов (см. шапку).
const SDF_AIR := 1.0
const SDF_SOLID := -1.0

## Издан после dig_box()/dig_sphere(): по одному вызову на каждый удалённый материал;
## cells — клетки, в которых этот материал был до операции (в границах мира).
## Задел под систему ресурсов Этапа 5 (подсчёт добычи по материалам).
signal material_removed(cells: Array[Vector3i], material: int)

var _world: VoxelWorld
var _terrain: VoxelTerrain
var _tool: VoxelTool
## Состояние cutaway (толкает CutawayController): при включённом срезе
## raycast_surface пропускает скрытые передние ряды z < z_cut (скрытые шейдером).
var _cutaway_enabled := false
var _cutaway_z_cut := 0.0


func _init(world: VoxelWorld) -> void:
	_world = world


## Обновить состояние cutaway для raycast_surface: enabled + глубина среза z_cut
## (метры, мировой Z). Вызывается CutawayController._apply() при старте
## (отложенно из _ready) и после каждого изменения среза. До готовности
## VoxelWorld.get_adapter() возвращает null, и адаптер остаётся с дефолтным
## состоянием «cutaway выключен».
func set_cutaway_state(enabled: bool, z_cut: float) -> void:
	_cutaway_enabled = enabled
	_cutaway_z_cut = z_cut


# --- Публичный API (игровые типы, без Voxel*) ---

## Размер мира в вокселях (128×96×3: X — горизонталь, Y — вертикаль, Z — глубина).
func get_world_size() -> Vector3i:
	return VoxelWorld.WORLD_SIZE_VOXELS


## ID материала клетки (VOXEL_*). Вне мира — NO_MATERIAL (-1).
## Для клетки в незагруженном блоке backend возвращает 0 (AIR).
func get_material(cell: Vector3i) -> int:
	if not _is_inside_world(cell):
		return NO_MATERIAL
	var tool := _get_tool()
	if tool == null:
		return NO_MATERIAL
	tool.channel = VoxelBuffer.CHANNEL_TYPE
	return tool.get_voxel(cell)


## Установить материал клетки (канал TYPE + пересчёт SDF по единой схеме от TYPE).
## Допустимы только ID материалов 0..6 (MaterialDefs.is_valid: AIR..NORMAL).
## false — недопустимый материал, клетка вне мира, блок не загружен/не редактируется
## или backend не готов.
func set_material(cell: Vector3i, material: int) -> bool:
	if not MaterialDefs.is_valid(material):
		return false
	if not _is_inside_world(cell):
		return false
	var tool := _get_tool()
	if tool == null:
		return false
	# Незагруженный блок: set_voxel молча отклоняется аддоном («Area not editable»).
	if not tool.is_area_editable(AABB(Vector3(cell), Vector3.ONE)):
		return false
	tool.channel = VoxelBuffer.CHANNEL_TYPE
	tool.set_voxel(cell, material)
	# SDF-канал: SMOOTH-мешер (Transvoxel) строит поверхность по нему; пересчёт
	# затронутых клеток {cell + (0,1)³} по единой схеме (см. шапку).
	var changed: Array[Vector3i] = [cell]
	_sync_sdf_cells(tool, _expanded_sdf_cells(changed))
	return true


## Удалить объём [box_min, box_max) (полуоткрытый бокс, как в ТЗ).
## box_min/box_max — в ВОКСЕЛЬНЫХ единицах (как get_material/set_material).
## Границы клэмпятся по миру. Возвращает число удалённых НЕ-AIR клеток
## (посчитано ДО операции); по каждому материалу издан material_removed.
## На незагруженном/нередактируемом участке — 0 без подсчёта и сигнала.
func dig_box(box_min: Vector3i, box_max: Vector3i) -> int:
	var tool := _get_tool()
	if tool == null:
		return 0
	var size := get_world_size()
	var lo := Vector3i(
		clampi(box_min.x, 0, size.x), clampi(box_min.y, 0, size.y), clampi(box_min.z, 0, size.z))
	var hi := Vector3i(
		clampi(box_max.x, 0, size.x), clampi(box_max.y, 0, size.y), clampi(box_max.z, 0, size.z))
	if lo.x >= hi.x or lo.y >= hi.y or lo.z >= hi.z:
		return 0
	# Редактируемость ДО подсчёта: do_box в v1.7.0 молча отклоняет незагруженный
	# блок («Area not editable»); без проверки адаптер насчитал бы removed>0 по
	# частично загруженному боксу и эмитил ложный material_removed.
	if not tool.is_area_editable(AABB(Vector3(lo), Vector3(hi - lo))):
		return 0
	var groups: Dictionary = {}
	var removed := 0
	tool.channel = VoxelBuffer.CHANNEL_TYPE
	for z in range(lo.z, hi.z):
		for x in range(lo.x, hi.x):
			for y in range(lo.y, hi.y):
				var cell := Vector3i(x, y, z)
				var material: int = tool.get_voxel(cell)
				if material != VOXEL_AIR:
					removed += 1
					_collect(groups, material, cell)
	if removed == 0:
		return 0
	tool.channel = VoxelBuffer.CHANNEL_TYPE
	tool.mode = VoxelTool.MODE_ADD
	tool.value = VOXEL_AIR
	# do_box в v1.7.0 включает обе границы — передаём end = hi - 1.
	tool.do_box(lo, hi - Vector3i.ONE)
	# Единая схема SDF: изменённые клетки [lo, hi), их объединённый октант —
	# клетки [lo, hi] включительно (hi+1 — ободок на +стороне каждой оси).
	var sdf_cells: Array[Vector3i] = []
	for z in range(lo.z, mini(size.z, hi.z + 1)):
		for x in range(lo.x, mini(size.x, hi.x + 1)):
			for y in range(lo.y, mini(size.y, hi.y + 1)):
				sdf_cells.append(Vector3i(x, y, z))
	_sync_sdf_cells(tool, sdf_cells)
	_emit_material_removed(groups)
	return removed


## Удалить шар (center, radius): клетки, чей ЦЕНТР строго внутри сферы (как в
## VoxelTool.do_sphere после сдвига центра на -0.5). center/radius — в
## ВОКСЕЛЬНЫХ единицах (1 воксель = 0.5 м; метры → воксели делятся на
## VoxelWorld.VOXEL_SIZE). Границы мира учитываются.
## Возвращает число удалённых НЕ-AIR клеток; по каждому материалу издан material_removed.
## На незагруженном/нередактируемом участке — 0 без подсчёта и сигнала.
func dig_sphere(center: Vector3, radius: float) -> int:
	var tool := _get_tool()
	if tool == null or radius <= 0.0:
		return 0
	var size := get_world_size()
	var radius_sq := radius * radius
	var lo := Vector3i(
		maxi(0, floori(center.x - radius)),
		maxi(0, floori(center.y - radius)),
		maxi(0, floori(center.z - radius)))
	var hi := Vector3i(
		mini(size.x, ceili(center.x + radius)),
		mini(size.y, ceili(center.y + radius)),
		mini(size.z, ceili(center.z + radius)))
	if lo.x >= hi.x or lo.y >= hi.y or lo.z >= hi.z:
		return 0
	# Редактируемость ДО подсчёта. do_sphere в v1.7.0 проверяет is_area_editable
	# на боксе, расширенном на 2 клетки вокруг [floor((center - 0.5) - radius), ...]
	# (проверено зондом: порог принятия по center.y = floor(center.y - 0.5 - radius) - 2,
	# т.е. первая клетка бокса == 16 при загруженных блоках y >= 16); проверяем тот же
	# padded бокс, заклэмпленный по миру.
	var shifted := center - Vector3(0.5, 0.5, 0.5)
	var check_lo := Vector3i(
		clampi(floori(shifted.x - radius) - 2, 0, size.x),
		clampi(floori(shifted.y - radius) - 2, 0, size.y),
		clampi(floori(shifted.z - radius) - 2, 0, size.z))
	var check_hi := Vector3i(
		clampi(ceili(shifted.x + radius) + 2, 0, size.x),
		clampi(ceili(shifted.y + radius) + 2, 0, size.y),
		clampi(ceili(shifted.z + radius) + 2, 0, size.z))
	if check_lo.x >= check_hi.x or check_lo.y >= check_hi.y or check_lo.z >= check_hi.z:
		return 0
	if not tool.is_area_editable(AABB(Vector3(check_lo), Vector3(check_hi - check_lo))):
		return 0
	var groups: Dictionary = {}
	var dug_cells: Array[Vector3i] = []
	var removed := 0
	tool.channel = VoxelBuffer.CHANNEL_TYPE
	for z in range(lo.z, hi.z):
		for x in range(lo.x, hi.x):
			for y in range(lo.y, hi.y):
				var cell_center := Vector3(float(x) + 0.5, float(y) + 0.5, float(z) + 0.5)
				# Строгое < — граница сферы не входит (как в backend).
				if cell_center.distance_squared_to(center) >= radius_sq:
					continue
				var cell := Vector3i(x, y, z)
				dug_cells.append(cell)
				var material: int = tool.get_voxel(cell)
				if material != VOXEL_AIR:
					removed += 1
					_collect(groups, material, cell)
	if removed == 0:
		return 0
	tool.channel = VoxelBuffer.CHANNEL_TYPE
	tool.mode = VoxelTool.MODE_ADD
	tool.value = VOXEL_AIR
	# do_sphere в v1.7.0 проверяет |Vector3(cell) - center|² < radius² (координаты
	# УГЛА вокселя) — сдвиг центра на -0.5 даёт |cell_center - center|² < radius²
	# и совпадение с превью-сферой.
	tool.do_sphere(shifted, radius)
	# Единая схема SDF: пересчёт для всех клеток, чей октант содержит вырезанные.
	_sync_sdf_cells(tool, _expanded_sdf_cells(dug_cells))
	_emit_material_removed(groups)
	return removed


## Луч по поверхности грунта (cutaway-aware, см. шапку).
## Вход: from/direction/max_distance — МИРОВЫЕ координаты в метрах (как у
## Camera3D.project_ray_origin/normal); direction нормализуется.
## Возвращает Dictionary:
##   "hit": bool, "position": Vector3 (мировая точка входа на грань, метры),
##   "normal": Vector3 (нормаль грани ±X/±Y/±Z), "cell": Vector3i (клетка грунта,
##   ВОКСЕЛЬНЫЕ единицы [0..128)×[0..96)×[0..3)),
##   "material": int (ID материала клетки; NO_MATERIAL при промахе).
## При промахе: hit=false, position/normal = Vector3.ZERO, cell = INVALID_CELL,
## material = NO_MATERIAL. Попадания в другие тела (не terrain) игнорируются.
## При включённом cutaway скрытые передние ряды Z (z < z_cut / VOXEL_SIZE)
## невидимы и пропускаются (DDA по вокселям TYPE); при выключенном — физический
## луч по коллизиям terrain (маска только выделенного слоя terrain).
func raycast_surface(from: Vector3, direction: Vector3, max_distance: float) -> Dictionary:
	if max_distance <= 0.0 or direction.length_squared() <= 0.0:
		return _empty_raycast_result()
	var dir := direction.normalized()
	if _cutaway_enabled:
		return _raycast_surface_cutaway(from, dir, max_distance)
	return _raycast_surface_physics(from, dir, max_distance)


## Готовность мира к работе: все data-блоки мира загружены и все mesh-блоки
## построены (is_area_meshed). Отражает НАЧАЛЬНУЮ загрузку; завершение перестройки
## после правок проверяется wait_for_rebuild().
func is_world_loaded() -> bool:
	var terrain := _get_terrain()
	if terrain == null or not terrain.is_inside_tree():
		return false
	var size := get_world_size()
	var block_size: int = terrain.get_data_block_size()
	if block_size <= 0:
		return false
	var blocks := Vector3i(
		ceili(float(size.x) / float(block_size)),
		ceili(float(size.y) / float(block_size)),
		ceili(float(size.z) / float(block_size)))
	for bz in range(blocks.z):
		for by in range(blocks.y):
			for bx in range(blocks.x):
				if not terrain.has_data_block(Vector3i(bx, by, bz)):
					return false
	return terrain.is_area_meshed(AABB(Vector3.ZERO, Vector3(size)))


## Дождаться начальной загрузки мира (см. is_world_loaded). Возвращает true,
## если мир загружен за отведённые кадры. tree можно не передавать — берётся у terrain.
func wait_until_loaded(tree: SceneTree = null, max_frames: int = 1200) -> bool:
	var loop_tree := _resolve_tree(tree)
	if loop_tree == null:
		return false
	for _i in max_frames:
		if is_world_loaded():
			return true
		await loop_tree.process_frame
	return is_world_loaded()


## Дождаться завершения перестройки меша/коллизий после dig_*/set_material.
## Ждёт, пока задачи VoxelEngine опустеют на 2 кадра подряд после кадра планирования.
## Возвращает false при таймауте (max_frames кадров).
func wait_for_rebuild(tree: SceneTree = null, max_frames: int = 600) -> bool:
	var loop_tree := _resolve_tree(tree)
	if loop_tree == null:
		return false
	# VoxelTerrain планирует задачи перестройки в своём _process — пропускаем кадр,
	# чтобы задача попала в счётчики VoxelEngine.
	await loop_tree.process_frame
	var quiet_frames := 0
	for _i in max_frames:
		await loop_tree.process_frame
		if _count_pending_tasks() == 0:
			quiet_frames += 1
			if quiet_frames >= 2:
				return true
		else:
			quiet_frames = 0
	return false


# --- Внутреннее (Voxel* типы не выходят наружу) ---

func _get_terrain() -> VoxelTerrain:
	# Освобождённые ссылки (мир/terrain выгружены из дерева) сбрасываем, чтобы не
	# обращаться к невалидным объектам и пересоздать tool у нового terrain.
	if _world != null and not is_instance_valid(_world):
		_world = null
		_terrain = null
		_tool = null
	if _terrain != null and not is_instance_valid(_terrain):
		_terrain = null
		_tool = null
	if _terrain == null and _world != null:
		var terrain := _world.get_terrain()
		if terrain != null and is_instance_valid(terrain):
			_terrain = terrain
	return _terrain


func _get_tool() -> VoxelTool:
	if _tool != null and not is_instance_valid(_tool):
		_tool = null
	var terrain := _get_terrain()
	if terrain == null:
		return null
	if _tool == null:
		_tool = terrain.get_voxel_tool()
		if _tool == null:
			return null
		# ВАЖНО: явный канал TYPE — иначе в SMOOTH-режиме get_voxel_tool() выбирает SDF.
		_tool.channel = VoxelBuffer.CHANNEL_TYPE
		# Режим ADD: do_box/do_sphere записывают значение из value (см. dig_*).
		_tool.mode = VoxelTool.MODE_ADD
	return _tool


func _is_inside_world(cell: Vector3i) -> bool:
	var size := get_world_size()
	return cell.x >= 0 and cell.y >= 0 and cell.z >= 0 \
		and cell.x < size.x and cell.y < size.y and cell.z < size.z


func _is_terrain_collider(collider: Object) -> bool:
	if collider == null:
		return false
	var terrain := _get_terrain()
	if terrain == null:
		return false
	if collider == terrain:
		return true
	var node := collider as Node
	return node != null and terrain.is_ancestor_of(node)


func _resolve_tree(tree: SceneTree) -> SceneTree:
	if tree != null:
		return tree
	var terrain := _get_terrain()
	if terrain != null and terrain.is_inside_tree():
		return terrain.get_tree()
	return null


## Пустой результат raycast_surface (промах).
func _empty_raycast_result() -> Dictionary:
	return {
		"hit": false,
		"position": Vector3.ZERO,
		"normal": Vector3.ZERO,
		"cell": INVALID_CELL,
		"material": NO_MATERIAL,
	}


## Физический луч по коллизиям terrain (маска только выделенного слоя terrain —
## слой 2), cutaway выключен. Чужие тела на слое 1 луч не перехватывают.
func _raycast_surface_physics(from: Vector3, dir: Vector3, max_distance: float) -> Dictionary:
	var result := _empty_raycast_result()
	var terrain := _get_terrain()
	if terrain == null or not terrain.is_inside_tree():
		return result
	var world := terrain.get_world_3d()
	if world == null:
		return result
	var space := world.direct_space_state
	if space == null:
		return result
	var query := PhysicsRayQueryParameters3D.create(
		from, from + dir * max_distance, TERRAIN_RAY_MASK)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return result
	var collider := hit.get("collider") as Object
	if not _is_terrain_collider(collider):
		return result
	var position: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	var cell := _resolve_hit_cell(position, normal)
	result["hit"] = true
	result["position"] = position
	result["normal"] = normal
	result["cell"] = cell
	result["material"] = get_material(cell)
	return result


## Клетка грунта по физическому попаданию (position/normal — мировые метры):
## сдвиг на полвокселя ПРОТИВ нормали — внутрь твёрдой клетки (в воксельных
## единицах: верх y=32 → клетка y=31, бок x=32 normal -x → клетка x=32).
## В BLOCKY нормаль ортогональна осям — этого достаточно. В SMOOTH нормаль —
## нормаль гладкого меша (не ортогональна осям), а на рёбрах точка может уйти в
## соседнюю AIR-клетку: тогда перебираются клетки вокруг точки на полвокселя
## против нормали и берётся ближайшая твёрдая (fallback). Ограничение SMOOTH:
## изоповерхность не выровнена по граням вокселей, клетка приблизительна.
## ВНИМАНИЕ: world масштабирован VOXEL_SIZE (0.5 м/воксель) — позиция переводится
## из метров в воксели делением на VOXEL_SIZE.
func _resolve_hit_cell(position: Vector3, normal: Vector3) -> Vector3i:
	var vox := position / VoxelWorld.VOXEL_SIZE
	var primary := Vector3i(
		floori(vox.x - normal.x * 0.5),
		floori(vox.y - normal.y * 0.5),
		floori(vox.z - normal.z * 0.5))
	if _is_solid_cell(primary):
		return primary
	var probe := vox - normal * 0.5
	var base := Vector3i(floori(probe.x), floori(probe.y), floori(probe.z))
	var best := INVALID_CELL
	var best_dist := INF
	for dz in range(-1, 2):
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var cell := base + Vector3i(dx, dy, dz)
				if not _is_solid_cell(cell):
					continue
				var center := Vector3(
					float(cell.x) + 0.5, float(cell.y) + 0.5, float(cell.z) + 0.5)
				var dist := center.distance_squared_to(probe)
				if dist < best_dist:
					best_dist = dist
					best = cell
	if best == INVALID_CELL:
		return primary
	return best


## Твёрдая ли клетка (материал не AIR и клетка внутри мира).
func _is_solid_cell(cell: Vector3i) -> bool:
	var material := get_material(cell)
	return material != NO_MATERIAL and material != VOXEL_AIR


## DDA-луч по вокселям (канонический TYPE-канал) при активном cutaway: скрытые
## срезом клетки (_is_cell_visible == false, передние ряды z < z_cut/0.5)
## пропускаются, возвращается первая твёрдая видимая клетка — точная точка входа
## на грани, нормаль грани (±X/±Y/±Z), клетка и материал. Границы мира и
## max_distance учитываются. При фронтальной камере луч идёт вдоль +Z от фронта
## (z < 0) и пересекает ряды z = 0 → 1 → 2 глубины мира.
func _raycast_surface_cutaway(from: Vector3, dir: Vector3, max_distance: float) -> Dictionary:
	var result := _empty_raycast_result()
	var size := get_world_size()
	# DDA выполняется в ВОКСЕЛЬНЫХ единицах: from/max_distance приходят в мировых
	# метрах (world масштабирован VOXEL_SIZE), результат position переводится
	# обратно в метры.
	var from_v: Vector3 = from / VoxelWorld.VOXEL_SIZE
	var max_dist_v: float = max_distance / VoxelWorld.VOXEL_SIZE
	var cell := Vector3i(floori(from_v.x), floori(from_v.y), floori(from_v.z))
	var step := Vector3i(
		1 if dir.x > 0.0 else (-1 if dir.x < 0.0 else 0),
		1 if dir.y > 0.0 else (-1 if dir.y < 0.0 else 0),
		1 if dir.z > 0.0 else (-1 if dir.z < 0.0 else 0))
	var t_delta := Vector3(INF, INF, INF)
	var t_max := Vector3(INF, INF, INF)
	if dir.x != 0.0:
		t_delta.x = absf(1.0 / dir.x)
		var boundary_x := float(cell.x + (1 if dir.x > 0.0 else 0))
		t_max.x = (boundary_x - from_v.x) / dir.x
	if dir.y != 0.0:
		t_delta.y = absf(1.0 / dir.y)
		var boundary_y := float(cell.y + (1 if dir.y > 0.0 else 0))
		t_max.y = (boundary_y - from_v.y) / dir.y
	if dir.z != 0.0:
		t_delta.z = absf(1.0 / dir.z)
		var boundary_z := float(cell.z + (1 if dir.z > 0.0 else 0))
		t_max.z = (boundary_z - from_v.z) / dir.z
	# Стартовая клетка: если она твёрдая и видимая, луч начинается внутри грунта —
	# как физический луч с hit_from_inside=false, попадания нет (точки входа на
	# грань у стартовой клетки нет). Скрытая cutaway стартовая клетка просто
	# пропускается: луч идёт дальше до видимой стенки под срезом.
	if _is_inside_world(cell) and _is_cell_visible(cell) and _is_solid_cell(cell):
		return result
	while true:
		var enter_normal: Vector3
		var t_enter: float
		if t_max.x <= t_max.y and t_max.x <= t_max.z:
			t_enter = t_max.x
			if t_enter > max_dist_v:
				break
			cell.x += step.x
			t_max.x += t_delta.x
			enter_normal = Vector3(-float(step.x), 0.0, 0.0)
		elif t_max.y <= t_max.z:
			t_enter = t_max.y
			if t_enter > max_dist_v:
				break
			cell.y += step.y
			t_max.y += t_delta.y
			enter_normal = Vector3(0.0, -float(step.y), 0.0)
		else:
			t_enter = t_max.z
			if t_enter > max_dist_v:
				break
			cell.z += step.z
			t_max.z += t_delta.z
			enter_normal = Vector3(0.0, 0.0, -float(step.z))
		# Луч вне мира и больше не может в него вернуться — выходим.
		if (cell.x < 0 and step.x <= 0) or (cell.x >= size.x and step.x >= 0) \
				or (cell.y < 0 and step.y <= 0) or (cell.y >= size.y and step.y >= 0) \
				or (cell.z < 0 and step.z <= 0) or (cell.z >= size.z and step.z >= 0):
			break
		if not _is_inside_world(cell):
			continue
		if not _is_cell_visible(cell):
			continue
		if not _is_solid_cell(cell):
			continue
		# Точка входа на грани (в воксельных единицах): координату по оси нормали
		# берём точно (плоскость грани целочисленна), остальные — из параметра
		# пересечения; затем переводим в мировые метры.
		var position := from_v + dir * t_enter
		if enter_normal.x != 0.0:
			position.x = float(cell.x) if enter_normal.x < 0.0 else float(cell.x + 1)
		elif enter_normal.y != 0.0:
			position.y = float(cell.y) if enter_normal.y < 0.0 else float(cell.y + 1)
		else:
			position.z = float(cell.z) if enter_normal.z < 0.0 else float(cell.z + 1)
		position *= VoxelWorld.VOXEL_SIZE
		result["hit"] = true
		result["position"] = position
		result["normal"] = enter_normal
		result["cell"] = cell
		result["material"] = get_material(cell)
		return result
	return result


## Видима ли клетка при текущем cutaway (срез по Z): шейдер cutaway_clip.gdshader
## отбрасывает фрагменты с world.z < cut_z, значит ряд клеток z (мировой Z
## [z*0.5, (z+1)*0.5)) скрыт целиком при z < z_cut / VOXEL_SIZE:
## z_cut=0.5 ⇒ скрыт ряд z=0; z_cut=1.0 ⇒ скрыты z=0,1; z_cut=1.5 ⇒ все.
## Без cutaway видны все ряды.
func _is_cell_visible(cell: Vector3i) -> bool:
	if _cutaway_enabled and float(cell.z) < _cutaway_z_cut / VoxelWorld.VOXEL_SIZE:
		return false
	return true


## Клетки SDF, затронутые изменением occupancy changed_cells: {cell + (dx, dy, dz)},
## dx,dy,dz ∈ {0,1} (октант клетки cell содержит изменённую клетку), в границах
## мира и без дублей.
func _expanded_sdf_cells(changed_cells: Array[Vector3i]) -> Array[Vector3i]:
	var size := get_world_size()
	var seen: Dictionary = {}
	var result: Array[Vector3i] = []
	for cell in changed_cells:
		for dz in range(0, 2):
			for dy in range(0, 2):
				for dx in range(0, 2):
					var c := Vector3i(cell.x + dx, cell.y + dy, cell.z + dz)
					if c.x < 0 or c.y < 0 or c.z < 0 \
							or c.x >= size.x or c.y >= size.y or c.z >= size.z:
						continue
					if seen.has(c):
						continue
					seen[c] = true
					result.append(c)
	return result


## Единая схема SDF от занятости TYPE: истина, если среди 8 клеток
## {cell - (dx, dy, dz), dx,dy,dz ∈ {0,1}} есть AIR (клетки вне мира — не AIR).
## Обоснование схемы (компенсация размещения сэмплов Transvoxel) — в шапке класса.
func _is_air_in_negative_octant(tool: VoxelTool, cell: Vector3i, size: Vector3i) -> bool:
	for dz in range(0, 2):
		for dy in range(0, 2):
			for dx in range(0, 2):
				var n := Vector3i(cell.x - dx, cell.y - dy, cell.z - dz)
				if n.x < 0 or n.y < 0 or n.z < 0 \
						or n.x >= size.x or n.y >= size.y or n.z >= size.z:
					continue
				if tool.get_voxel(n) == VOXEL_AIR:
					return true
	return false


## Пересчитать SDF-канал для клеток cells (затрагиваемая область) И согласованного
## ободка в 1 клетку (26-окрестность) по единой схеме от занятости TYPE
## (SDF_AIR/SDF_SOLID), восстановить канал TYPE. Клетки cells должны быть внутри
## мира и уникальны. Ободок нужен, чтобы изоповерхность SMOOTH опиралась на ±1 с
## обеих сторон: иначе соседи с генерационным SDF (величина ~2–10) сдвигают точку
## перехода к +1-сэмплу, полость сужается и становится несимметричной. Значения
## всех клеток (и cells, и ободка) — чистая функция TYPE, поэтому результат не
## зависит от порядка соседних копаний. Клетки в незагруженных блоках пропускаются
## (без warning'ов аддона «Area not editable»).
func _sync_sdf_cells(tool: VoxelTool, cells: Array[Vector3i]) -> void:
	if cells.is_empty():
		return
	var size := get_world_size()
	var targets: Dictionary = {}
	for cell in cells:
		for dz in range(-1, 2):
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var c := Vector3i(cell.x + dx, cell.y + dy, cell.z + dz)
					if c.x < 0 or c.y < 0 or c.z < 0 \
							or c.x >= size.x or c.y >= size.y or c.z >= size.z:
						continue
					targets[c] = true
	var editable: Array[Vector3i] = []
	var values: Array[float] = []
	tool.channel = VoxelBuffer.CHANNEL_TYPE
	for key in targets.keys():
		var cell: Vector3i = key
		if not tool.is_area_editable(AABB(Vector3(cell), Vector3.ONE)):
			continue
		editable.append(cell)
		values.append(SDF_AIR if _is_air_in_negative_octant(tool, cell, size) else SDF_SOLID)
	if editable.is_empty():
		return
	tool.channel = VoxelBuffer.CHANNEL_SDF
	for i in editable.size():
		tool.set_voxel_f(editable[i], values[i])
	tool.channel = VoxelBuffer.CHANNEL_TYPE


func _collect(groups: Dictionary, material: int, cell: Vector3i) -> void:
	var cells: Array[Vector3i]
	if groups.has(material):
		cells = groups[material]
	else:
		cells = []
		groups[material] = cells
	cells.append(cell)


func _emit_material_removed(groups: Dictionary) -> void:
	for material in groups.keys():
		var cells: Array[Vector3i] = groups[material]
		material_removed.emit(cells, int(material))


## Суммарное число незавершённых задач VoxelEngine (мешинг, главный поток и т.д.).
func _count_pending_tasks() -> int:
	var stats: Dictionary = VoxelEngine.get_stats()
	var total := 0
	var tasks: Dictionary = stats.get("tasks", {})
	total += int(tasks.get("meshing", 0))
	total += int(tasks.get("main_thread", 0))
	total += int(tasks.get("generation", 0))
	total += int(tasks.get("streaming", 0))
	var pools: Dictionary = stats.get("thread_pools", {})
	var general: Dictionary = pools.get("general", {})
	total += int(general.get("tasks", 0))
	return total
