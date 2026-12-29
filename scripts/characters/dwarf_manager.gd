class_name DwarfManager
extends Node
## Владелец гномов и выбор гнома мышью (Этап 2 ТЗ).
##
## Гномы собираются в _ready из группы "dwarves" (гномы, добавленные в сцену
## или созданные spawn_dwarves). Выбор:
##   - ЛКМ — луч из камеры (PhysicsRayQueryParameters3D, длина PICK_RANGE);
##     луч идёт ТОЛЬКО по слою гномов (layer 2), поэтому грунт лучу не
##     мешает (упрощение MVP: выбор возможен сквозь стену);
##   - ПКМ или Esc — снять выбор. Choice зафиксирован: реализованы ОБА
##     способа отмены (Esc удобнее на клавиатуре, ПКМ — «клик мимо»).
##
## Выбран всегда не более одного гнома; смена выбора снимает предыдущий.

## Издаётся при смене выбора: аргумент — выбранный гном или null (с снятие).
signal selection_changed(dwarf: Dwarf)

## Длина луча выбора, метры.
const PICK_RANGE := 100.0

## Слой гномов для лучей выбора (совпадает с Dwarf.collision_layer).
const DWARF_LAYER := 2

## Все гномы, которыми владеет менеджер (порядок добавления).
var dwarves: Array[Dwarf] = []

# Текущий выбранный гном (null, если выбор снят).
var _selected: Dwarf


func _ready() -> void:
	# Собрать гномов, уже добавленных в сцену (группа "dwarves").
	for node: Node in get_tree().get_nodes_in_group("dwarves"):
		var dwarf := node as Dwarf
		if dwarf != null and not dwarves.has(dwarf):
			dwarves.append(dwarf)


## Создать и добавить count гномов в заданных позициях (по одной на позицию).
## Возвращает перечень созданных гномов. dwarf_id — порядковый номер
## в списке владения менеджера.
func spawn_dwarves(count: int, positions: Array[Vector3]) -> Array[Dwarf]:
	var result: Array[Dwarf] = []
	for i in range(count):
		if i >= positions.size():
			break
		var dwarf := Dwarf.new()
		dwarf.dwarf_id = dwarves.size()
		# Сначала в дерево, потом позиция: global_position вне дерева не задаётся.
		add_child(dwarf)
		dwarf.global_position = positions[i]
		dwarves.append(dwarf)
		result.append(dwarf)
	return result


## Выбрать гнома (снять выбор с остальных). Пустой аргумент — безопасен.
func select_dwarf(dwarf: Dwarf) -> void:
	deselect_all()
	if dwarf == null:
		return
	dwarf.set_selected(true)
	_selected = dwarf
	selection_changed.emit(dwarf)


## Снять выбор со всех гномов.
func deselect_all() -> void:
	var had_selection := _selected != null
	for dwarf in dwarves:
		dwarf.set_selected(false)
	_selected = null
	if had_selection:
		selection_changed.emit(null)


## Текущий выбранный гном или null.
func get_selected() -> Dwarf:
	return _selected


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			return
		match mb.button_index:
			MOUSE_BUTTON_LEFT:
				_pick_at(mb.position)
			MOUSE_BUTTON_RIGHT:
				deselect_all()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_ESCAPE:
			deselect_all()


## Луч из камеры в точку экранных координат; выбор гнома либо снятие выбора.
func _pick_at(screen_pos: Vector2) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var from := cam.project_ray_origin(screen_pos)
	var to := from + cam.project_ray_normal(screen_pos) * PICK_RANGE
	var query := PhysicsRayQueryParameters3D.create(from, to)
	# Только слой гномов: грунт (layer 1) луч игнорирует.
	query.collision_mask = DWARF_LAYER
	var hit: Dictionary = get_viewport().get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		deselect_all()
		return
	var collider: Node = hit.get("collider")
	if collider is Dwarf:
		select_dwarf(collider as Dwarf)
	else:
		deselect_all()
