class_name DigMarker
extends Node
## Инструмент игрока: marking области раскопки (ТЗ 5.6, шаги 1–2; этап 3).
##
## ЛКМ по грунту — луч из камеры (коллизии чанков, layer 1); при попадании в
## грунт отмечается область dig_area_size вокруг попавшей клетки (клампинг в
## границы мира), создаётся задача Dig (JobSystem.create_dig_job) и показывается
## полупрозрачный зелёный бокс. ПКМ/Esc — снять пометку: визуал скрыть; если
## задача ещё не назначена гному — отменить (cancel_job), иначе гном доработает.
##
## Конфликт ввода с DwarfManager (выбор гнома ЛКМ/ПКМ/Esc) снят: луч DigMarker
## захватывает и слой гномов (layer 2) — если ближайшее попадание гном, пометка
## не ставится (выбор гнома — задача DwarfManager).

## Издаётся при постановке пометки: границы области (ячейки, включительно).
signal mark_placed(area_min: Vector3i, area_max: Vector3i)
## Издаётся при снятии пометки.
signal mark_cleared()

## Размер области раскопки вокруг попавшей клетки (ячейки).
@export var dig_area_size: Vector3i = Vector3i(2, 2, 2)

## Приоритет создаваемых задач Dig.
@export var job_priority: int = 0

## Мир (грунт) — задаётся сценой (StarterGame).
@export var terrain: TerrainWorld

## Диспетчер работ — задаётся сценой (StarterGame).
@export var job_system: JobSystem

## Длина луча выбора точки, метры.
const PICK_RANGE := 100.0

## Слой грунта (коллизии чанков — layer 1 по умолчанию).
const TERRAIN_LAYER := 1

## Слой гномов (совпадает с Dwarf.collision_layer) — для отсечки кликов по гному.
const DWARF_LAYER := 2

## Текущая задача пометки (null — пометки нет).
var _job: Job

## Видима ли пометка (бокс-визуал).
var _marked := false

## Полупрозрачный бокс-визуал области раскопки.
var _box: MeshInstance3D


func _ready() -> void:
	_create_visual()


## Создать визуал пометки: полупрозрачный зелёный бокс (alpha ~0.3).
## Прозрачность в Godot 4 задаётся альфа-каналом albedo_color + режим
## transparency = TRANSPARENCY_ALPHA (отдельного свойства material.alpha нет —
## его установка даёт warning «SpatialMaterial remapped parameter not found»).
func _create_visual() -> void:
	_box = MeshInstance3D.new()
	_box.name = "DigAreaBox"
	var mesh := BoxMesh.new()
	mesh.size = Vector3(dig_area_size)
	_box.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.25, 0.9, 0.4, 0.3)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_box.material_override = material
	_box.visible = false
	add_child(_box)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			return
		match mb.button_index:
			MOUSE_BUTTON_LEFT:
				_try_mark_at(mb.position)
			MOUSE_BUTTON_RIGHT:
				_clear_mark()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_ESCAPE:
			_clear_mark()


## Луч из камеры в экранную точку; при попадании в грунт — mark_cell.
## Клик по гному (ближайшее попадание) пометку не ставит — выбор гнома — задача
## DwarfManager.
func _try_mark_at(screen_pos: Vector2) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var from := cam.project_ray_origin(screen_pos)
	var to := from + cam.project_ray_normal(screen_pos) * PICK_RANGE
	var query := PhysicsRayQueryParameters3D.create(from, to)
	# Коллизии чанков (layer 1) + гномы (layer 2): отсечка кликов по гному.
	query.collision_mask = TERRAIN_LAYER | DWARF_LAYER
	var hit: Dictionary = get_viewport().get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return
	var collider: Node = hit.get("collider")
	if collider is Dwarf:
		return # Клик по гному — выбор обрабатывает DwarfManager.
	# Точка попадания лежит на границе ячейки; сместимся на пол-шага вдоль нормали
	# внутрь, чтобы получить саму твёрдую клетку.
	var hit_pos: Vector3 = hit["position"]
	var hit_normal: Vector3 = hit["normal"]
	var inner := hit_pos - hit_normal * 0.5
	mark_cell(Vector3i(floori(inner.x), floori(inner.y), floori(inner.z)))


## Отметить область раскопки вокруг клетки: задача Dig + визуал.
## Возвращает true, если пометка поставлена и задача создана.
func mark_cell(cell: Vector3i) -> bool:
	if terrain == null or terrain.voxel == null or job_system == null:
		return false
	var size := terrain.voxel.get_size()
	# Область dig_area_size вокруг клетки (клетка попадания включительно).
	var half := dig_area_size / 2
	var area_min := cell - half
	var area_max := area_min + dig_area_size - Vector3i.ONE
	# Клампинг в границы мира.
	area_min = Vector3i(maxi(area_min.x, 0), maxi(area_min.y, 0), maxi(area_min.z, 0))
	area_max = Vector3i(mini(area_max.x, size.x - 1), mini(area_max.y, size.y - 1), mini(area_max.z, size.z - 1))
	if area_min.x > area_max.x or area_min.y > area_max.y or area_min.z > area_max.z:
		return false
	# Предыдущая пометка: если её задача ещё не назначена гному — отменить.
	if _job != null and _job.assigned_dwarf_id == -1:
		job_system.cancel_job(_job)
	_job = null
	var job := job_system.create_dig_job(area_min, area_max, job_priority)
	if job == null:
		return false
	_job = job
	_marked = true
	_show_box(area_min, area_max)
	mark_placed.emit(area_min, area_max)
	return true


## Снять пометку (ПКМ/Esc): скрыть визуал; неназначенную задачу отменить,
## назначенную — оставить (гном дорабатывает). Издать mark_cleared.
func _clear_mark() -> void:
	if not _marked and _job == null:
		return
	_marked = false
	if _box != null:
		_box.visible = false
	if _job != null:
		if _job.assigned_dwarf_id == -1:
			# Задача ещё не назначена гному — удалить/отменить.
			job_system.cancel_job(_job)
		# Если назначена — гном продолжает работу (пометка снята, работа не прервана).
		_job = null
	mark_cleared.emit()


## Показать бокс-визуал области [area_min, area_max] (ячейки → метры).
func _show_box(area_min: Vector3i, area_max: Vector3i) -> void:
	if _box == null:
		return
	var size_vec := Vector3(area_max - area_min + Vector3i.ONE)
	var mesh := _box.mesh as BoxMesh
	if mesh == null:
		mesh = BoxMesh.new()
		_box.mesh = mesh
	mesh.size = size_vec
	var center := (Vector3(area_min) + Vector3(area_max) + Vector3.ONE) * 0.5
	_box.global_position = center
	_box.visible = true