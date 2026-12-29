class_name GameCamera
extends Camera3D
## Простая игровая камера вида сверху под углом (изометрия-style).
##
## Управление (зафиксировано для прототипа):
##   - зум: колесо мыши (меняет расстояние до точки interest, дистанция
##     ограничена MIN_DISTANCE / MAX_DISTANCE);
##   - панорамирование: перетаскивание СРЕДНЕЙ кнопкой мыши по плоскости XZ
##     (выбран простой вариант; перемещение краями экрана — не реализуем).
##
## Камера всегда смотрит на точку interest с фиксированным наклоном PITCH_DEG.
##
## Защита от «камеры внутри грунта»: если путь от точки interest к желаемой
## позиции камеры перекрыт грунтом (чанк TerrainWorld), камера приближается
## к точке попадания луча на CAMERA_CLEARANCE метров — остаётся в воздухе,
## а не «внутри» solid-клеток (см. _resolve_occlusion). Зум, панорама и
## наклон сохранены; защита работает при любом distance.

## Наклон камеры к горизонту, градусы (45–60 по ТЗ).
const PITCH_DEG := 55.0
## Ограничения дистанции зума, метры.
const MIN_DISTANCE := 6.0
const MAX_DISTANCE := 60.0
## Границы панорамирования точки interest (вокруг мира 32×16×32).
const PAN_MIN := Vector3(-16.0, 4.0, -16.0)
const PAN_MAX := Vector3(48.0, 20.0, 48.0)

## Слой гнома (совпадает с Dwarf.collision_layer / DwarfManager.DWARF_LAYER).
const DWARF_LAYER := 2
## Маска лучей защиты камеры: все тела КРОМЕ гнома (бит слоя 2 исключён).
## Чанки грунта — StaticBody3D со слоем по умолчанию 1 (та же маска, что
## у DigMarker.TERRAIN_LAYER), грунт в маске есть; гном исключён, чтобы
## луч не «упирал» в гнома и камера не дёргалась при проходе луча рядом с гномами.
const OCCLUDER_MASK := 0xFFFFFFFF & ~(1 << (DWARF_LAYER - 1))
## Запас (метры) от точки попадания луча: камера стоит в воздухе перед
## препятствием, а не касается его поверхности.
const CAMERA_CLEARANCE := 0.5

## Точка, на которую смотрит камера (перемещается панорамированием).
## Экспорт позволяет сценам задавать стартовую точку interest.
@export var target := Vector3(16.0, 8.0, 16.0)
## Расстояние до точки interest (зум колесом).
@export var distance := 26.0

# Флаг: зажата ли средняя кнопка (панорамирование).
var _dragging := false
# Флаг: защита от окклюзии уже проверена на первом кадре (см. _process).
var _occlusion_checked := false


func _ready() -> void:
	_apply_transform()


func _process(_delta: float) -> void:
	# Коллизии чанков грунта строятся в _ready TerrainWorld. Повторная
	# проверка на первом кадре гарантирует, что защита сработает, даже если
	# GameCamera._ready выполнился раньше чанков (иной порядок в дереве
	# сцены или отложенная генерация мира).
	if not _occlusion_checked:
		_occlusion_checked = true
		_apply_transform()


## Пересчитать позицию и ориентацию камеры из target/distance.
func _apply_transform() -> void:
	# Вне дерева (инстанс без сцены/мира) позицию и ориентацию применить
	# нельзя; защита актуализируется при входе в дерево (_ready/_process).
	if not is_inside_tree():
		return
	var pitch := deg_to_rad(PITCH_DEG)
	# Смещение: позади и выше точки interest (в плоскости XZ — по +Z).
	var offset := Vector3(0.0, sin(pitch), cos(pitch)) * distance
	# Желаемая позиция без учёта препятствий.
	var desired := target + offset
	# Защита от «камеры внутри грунта»: скорректировать позицию, если
	# путь от точки interest к desired перекрыт грунтом.
	var resolved := _resolve_occlusion(desired)
	global_position = resolved
	# look_at не определён, если камера совпала с точкой interest
	# (крайний случай: точка interest внутри сплозного грунта).
	if resolved.distance_squared_to(target) > 0.0001:
		look_at(target, Vector3.UP)


## Защита от «камеры внутри грунта».
##
## Луч из точки interest в желаемую позицию камеры (длина = distance,
## PhysicsRayQueryParameters3D, маска OCCLUDER_MASK — всё, кроме гнома).
## Если луч во что-то попадает (грань чанка грунта), камера приближается
## к точке попадания на CAMERA_CLEARANCE метров назад вдоль луча — позиция
## остаётся в воздухе (по ту сторону препятствия от точки interest).
## Если препятствий нет или мир/physics-пространство недоступен
## (инстанс без сцены) — возвращается желаемая позиция без изменений.
func _resolve_occlusion(desired: Vector3) -> Vector3:
	var to_desired := desired - target
	if to_desired.length_squared() <= 0.0001:
		return desired
	# Инстанс вне дерева (или без 3D-мира) — raycast недоступен; возвращаем
	# желаемую позицию без попыток запроса мира (избегаем ошибок движка).
	if not is_inside_tree():
		return desired
	var world := get_world_3d()
	if world == null or world.direct_space_state == null:
		return desired
	var query := PhysicsRayQueryParameters3D.create(target, desired, OCCLUDER_MASK)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	var hit: Dictionary = world.direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return desired
	var hit_point: Vector3 = hit["position"]
	var dir := to_desired.normalized()
	# Отступ от точки попадания обратно к точке interest: камера стоит
	# в воздухе перед препятствием, а не на его поверхности.
	return hit_point - dir * CAMERA_CLEARANCE


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					distance = clampf(distance * 0.9, MIN_DISTANCE, MAX_DISTANCE)
					_apply_transform()
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					distance = clampf(distance * 1.1, MIN_DISTANCE, MAX_DISTANCE)
					_apply_transform()
			MOUSE_BUTTON_MIDDLE:
				_dragging = mb.pressed
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_pan(mm.relative)


## Панорамирование: сдвиг точки interest по плоскости XZ в осях камеры.
## Скорость пропорциональна distance — при отдалении камера движется быстрее.
func _pan(relative: Vector2) -> void:
	var right := global_basis.x
	right.y = 0.0
	right = right.normalized()
	var forward := -global_basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var step := distance * 0.002
	target -= right * relative.x * step
	target += forward * relative.y * step
	target = target.clamp(PAN_MIN, PAN_MAX)
	_apply_transform()