class_name VoxelGameCamera
extends Camera3D
## Ортографическая камера воксельного мира с наклоном сверху-спереди
## (спецификация 2026-12-29; наклон и усиленный зум — по фидбеку пользователя).
## НЕ заменяет GameCamera — тот используется старыми сценами (starter_map,
## terrain_demo) и не трогается.
##
## Мир: X — горизонталь (64 м), Y — вертикаль вверх (48 м), Z — глубина 1.5 м
## (3 ряда вокселей по 0.5 м). Камера смотрит на target сверху-спереди:
##   - направление взгляда d = (0, −sin(pitch), cos(pitch)) — вдоль +Z и вниз
##     на угол pitch_deg (дефолт 30°: плоскость X/Y читается, а три ряда Z
##     визуально различаются по высоте — ряд z+1 смещён вверх на sin(pitch)·0.5 м);
##   - позиция камеры = pivot − d · distance, где pivot = (target.x, target.y, 0):
##     камера выше target по Y и перед миром по Z (z < 0);
##   - ориентация — look_at(pivot, Vector3.UP): forward = −basis.z = d, без крена.
##     При pitch_deg = 0 камера вырождается в прежнюю фронтальную (d = (0, 0, 1)).
##
## Управление:
##   - панорама X/Y: перетаскивание СРЕДНЕЙ кнопкой мыши — сдвиг target;
##     target клампится границами мира: X 0..64 м, Y 0..48 м. По вертикали шаг
##     делится на cos(pitch) — содержимое следует за курсором 1:1 и при наклоне;
##   - зум: колесо мыши — ортографический размер view_size (высота видимой
##     области в метрах), шаг ZOOM_STEP_FACTOR = 1.15, кламп
##     [VIEW_SIZE_MIN, VIEW_SIZE_MAX] = [4, 54];
##   - наклон: [ / ] или PageDown / PageUp — ±PITCH_STEP_DEG (5°), кламп
##     [PITCH_MIN_DEG, PITCH_MAX_DEG] = [0, 60];
##   - старт — на стартовой пещере (VoxelTerrainGenerator.START_CAVE_RECT:
##     воксели x 14..36, y 48..62 ⇒ метры x 7..18, y 24..31).
##
## Дистанция камеры (distance = 60 м) на видимый размер ортокамеры не влияет:
## она нужна, чтобы весь видимый объём оставался ПЕРЕД камерой при крайних
## наклонах и зуме. Наклонённая ортокамера срезает ближней плоскостью то, что
## оказалось позади неё, а глубина точки на верхнем краю кадра при pitch = 60°
## и view_size = 54 достигает −(54/2)·tan(60°) ≈ −46.8 м от pivot. Запас
## distance = 60 > 46.8 + near (0.05) гарантирует отсутствие среза.
##
## ВАЖНО: для генерации блоков Voxel Terrain требуется узел VoxelViewer в сцене
## (в voxel_world.tscn он — потомок этой камеры; движок грузит блоки только
## вокруг зарегистрированных viewers). Из-за увеличенной distance радиус
## view_distance VoxelViewer в сцене больше расстояния до дальних углов мира
## при любом допустимом наклоне.

## Пределы ортографического размера (высота видимой области), метры.
const VIEW_SIZE_MIN := 4.0
const VIEW_SIZE_MAX := 54.0
## Стартовый ортографический размер: стартовая пещера (7.5 м по Y) и
## окружающие слои читаются целиком.
const VIEW_SIZE_START := 28.0
## Границы панорамирования target: X 0..64 м, Y 0..48 м (размер мира).
const PAN_MIN := Vector2(0.0, 0.0)
const PAN_MAX := Vector2(64.0, 48.0)
## Множитель шага зума колесом (заметный шаг: 1.15 за щелчок).
const ZOOM_STEP_FACTOR := 1.15
## Наклон камеры (градусы): 0 — фронтальный вид вдоль +Z, 90 — строго сверху.
## Дефолт 30° — вид сверху-спереди: три ряда Z различаются по высоте.
const PITCH_DEFAULT_DEG := 30.0
const PITCH_MIN_DEG := 0.0
const PITCH_MAX_DEG := 60.0
## Шаг изменения наклона клавишами [ / ] и PageDown / PageUp, градусы.
const PITCH_STEP_DEG := 5.0
## Дистанция камеры от pivot вдоль направления взгляда, метры (см. шапку).
const CAMERA_DISTANCE := 60.0
## Стартовая точка взгляда — центр стартовой пещеры:
## воксели x = (14 + 36) / 2 = 25, y = (48 + 62) / 2 = 55 ⇒ метры (12.5, 27.5).
const START_TARGET := Vector2(12.5, 27.5)

## Точка, на которую смотрит камера (центр видимой области в плоскости X/Y, метры).
@export var target: Vector2 = START_TARGET
## Ортографический размер — высота видимой области в метрах (зум колесом).
@export var view_size: float = VIEW_SIZE_START
## Дистанция камеры от pivot вдоль направления взгляда (см. шапку), метры.
@export var distance: float = CAMERA_DISTANCE
## Наклон камеры вниз относительно горизонта, градусы (кламп [0, 60]).
@export var pitch_deg: float = PITCH_DEFAULT_DEG

var _dragging := false


func _ready() -> void:
	projection = PROJECTION_ORTHOGONAL
	_apply_transform()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					zoom(1.0 / ZOOM_STEP_FACTOR)
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					zoom(ZOOM_STEP_FACTOR)
			MOUSE_BUTTON_MIDDLE:
				_dragging = mb.pressed
	elif event is InputEventMouseMotion and _dragging:
		_pan((event as InputEventMouseMotion).relative)
	elif event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed:
			return
		# physical_keycode — чтобы [ / ] работали независимо от раскладки клавиатуры.
		var code: int = key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
		match code:
			KEY_BRACKETLEFT, KEY_PAGEDOWN:
				adjust_pitch(-PITCH_STEP_DEG)
			KEY_BRACKETRIGHT, KEY_PAGEUP:
				adjust_pitch(PITCH_STEP_DEG)


## Положить view_size в допустимые пределы и применить трансформ.
func set_view_size(value: float) -> void:
	view_size = clampf(value, VIEW_SIZE_MIN, VIEW_SIZE_MAX)
	_apply_transform()


## Текущий ортографический размер (высота видимой области), метры.
func get_view_size() -> float:
	return view_size


## Установить точку взгляда (центр видимой области X/Y, метры); клампится миром.
func set_target(value: Vector2) -> void:
	target = value.clamp(PAN_MIN, PAN_MAX)
	_apply_transform()


## Текущая точка взгляда (X/Y, метры).
func get_target() -> Vector2:
	return target


## Установить наклон камеры (градусы, кламп [PITCH_MIN_DEG, PITCH_MAX_DEG]).
func set_pitch_deg(value: float) -> void:
	pitch_deg = clampf(value, PITCH_MIN_DEG, PITCH_MAX_DEG)
	_apply_transform()


## Текущий наклон камеры, градусы.
func get_pitch_deg() -> float:
	return pitch_deg


## Сместить наклон на delta градусов (клавиши [ / ], PageDown / PageUp).
func adjust_pitch(delta: float) -> void:
	set_pitch_deg(pitch_deg + delta)


## Направление взгляда камеры d = (0, −sin(pitch), cos(pitch)) в мировых осях.
func get_look_direction() -> Vector3:
	var pitch := deg_to_rad(pitch_deg)
	return Vector3(0.0, -sin(pitch), cos(pitch))


## Зум: умножить view_size на factor (кламп [VIEW_SIZE_MIN, VIEW_SIZE_MAX]).
func zoom(factor: float) -> void:
	set_view_size(view_size * factor)


## Пересчитать позицию и ориентацию камеры из target/view_size/distance/pitch.
## pivot — точка плоскости z = 0, на которую смотрит камера (центр кадра):
##   позиция = pivot − d · distance (выше pivot по Y и перед миром по Z),
##   ориентация — look_at(pivot, Vector3.UP) ⇒ forward = −basis.z = d.
func _apply_transform() -> void:
	target = target.clamp(PAN_MIN, PAN_MAX)
	view_size = clampf(view_size, VIEW_SIZE_MIN, VIEW_SIZE_MAX)
	pitch_deg = clampf(pitch_deg, PITCH_MIN_DEG, PITCH_MAX_DEG)
	distance = maxf(distance, 0.1)
	if not is_inside_tree():
		return
	projection = PROJECTION_ORTHOGONAL
	size = view_size
	var pivot := Vector3(target.x, target.y, 0.0)
	global_position = pivot - get_look_direction() * distance
	look_at(pivot, Vector3.UP)


## Панорамирование: сдвиг target по X/Y перетаскиванием СКМ. Мировой шаг на
## пиксель = view_size / высота viewport (ортографическая проекция). Экранная
## вертикаль наклонённой камеры — (0, cos(pitch), sin(pitch)), поэтому
## вертикальный сдвиг target делится на cos(pitch): содержимое «следует» за
## курсором один к одному при любом наклоне (при pitch = 0 — как раньше).
func _pan(relative: Vector2) -> void:
	var viewport_height := 720.0
	if is_inside_tree() and get_viewport() != null:
		viewport_height = maxf(1.0, get_viewport().get_visible_rect().size.y)
	var step := view_size / viewport_height
	# cos(pitch) >= cos(60°) = 0.5 — деление безопасно.
	var vertical_step := step / cos(deg_to_rad(pitch_deg))
	target = (target + Vector2(-relative.x * step, relative.y * vertical_step)).clamp(PAN_MIN, PAN_MAX)
	_apply_transform()
