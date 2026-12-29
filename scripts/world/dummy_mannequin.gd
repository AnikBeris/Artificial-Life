class_name DummyMannequin
extends Node3D
## Тестовый манекен («болванчик») для проверки метрик мира (фидбек пользователя).
##
## Габариты = будущий игровой персонаж (гном): 1×2×1 вокселя по 0.5 м ⇒
## 0.5 м ширина × 1.0 м высота × 0.5 м глубина. Узел ставится на поверхность
## пола: начало координат — ступни (y = 0), поэтому мировая высота макушки =
## position.y + height_m (для пола стартовой пещеры y = 24.0 → макушка 25.0).
##
## Визуал строится в _ready(): капсула-тело + сфера-голова, без физики
## (статичные MeshInstance3D — только маркеры метрик, лучей по грунту не
## перехватывают: у них нет коллайдеров). Материал без освещения (unshaded) —
## яркий контрастный цвет виден в любой части пещеры. Над головой — Label3D
## с габаритами (billboard, чтобы читался при любом наклоне камеры).
##
## Контроль высоты: тело (капсула) стоит на полу от y = 0 до y = body_height,
## голова (сфера) — от body_height до height_m; итоговый AABB визуала —
## [0, height_m] по Y (см. get_local_aabb()).

## Доля меньшей из ширины/глубины, приходящаяся на радиус головы (0.28·0.5 = 0.14 м).
const HEAD_RADIUS_RATIO := 0.28
## Просвет между макушкой и подписью, метры.
const LABEL_GAP_M := 0.08
## Размер шрифта подписи (пиксели) и размер пикселя (метры).
const LABEL_FONT_SIZE := 40
const LABEL_PIXEL_SIZE := 0.005
## Толщина обводки подписи (пиксели) и её цвет.
const LABEL_OUTLINE_SIZE := 8

## Габариты манекена, метры (по умолчанию — гном: 1×2×1 вокселя по 0.5 м).
@export var height_m: float = 1.0
@export var width_m: float = 0.5
@export var depth_m: float = 0.5
## Основной цвет манекена (яркий, контрастный).
@export var body_color: Color = Color(1.0, 0.42, 0.08)
## Показывать ли подпись с габаритами над головой.
@export var show_label: bool = true

var _body: MeshInstance3D
var _head: MeshInstance3D
var _label: Label3D


func _ready() -> void:
	_build()


## AABB визуала (тело + голова, без подписи) в локальных координатах узла:
## от пола (y = 0) до макушки (y = height_m). До _ready() — номинальный габарит.
func get_local_aabb() -> AABB:
	var result := AABB()
	var first := true
	for part: MeshInstance3D in [_body, _head]:
		if part == null or part.mesh == null:
			continue
		var aabb: AABB = part.transform * part.mesh.get_aabb()
		result = aabb if first else result.merge(aabb)
		first = false
	if first:
		return AABB(Vector3(0.0, 0.0, -depth_m * 0.5), Vector3(width_m, height_m, depth_m))
	return result


## Текст подписи над головой (для тестов/отладки).
func get_size_label_text() -> String:
	return "гном\n%.1f×%.1f×%.1f м" % [height_m, width_m, depth_m]


func _build() -> void:
	# Капсула: диаметр = min(ширина, глубина), высота — остаток роста после
	# головы. CapsuleMesh требует height >= 2*radius, поэтому радиус ограничен
	# половиной высоты тела (для дефолтных 1.0×0.5×0.5: тело 0.72 м, радиус 0.25).
	var capsule_diameter: float = minf(width_m, depth_m)
	var head_radius: float = minf(capsule_diameter * HEAD_RADIUS_RATIO, height_m * 0.5)
	var head_diameter: float = head_radius * 2.0
	var body_height: float = height_m - head_diameter
	var body_radius: float = minf(capsule_diameter, body_height) * 0.5

	if body_height > 0.0 and body_radius > 0.0:
		_body = MeshInstance3D.new()
		_body.name = "Body"
		var capsule := CapsuleMesh.new()
		capsule.radius = body_radius
		capsule.height = body_height
		capsule.radial_segments = 16
		capsule.rings = 6
		_body.mesh = capsule
		# Капсула центрирована в начале координат — поднимаем на половину роста,
		# чтобы её низ стоял на полу (y = 0).
		_body.position = Vector3(0.0, body_height * 0.5, 0.0)
		_body.material_override = _make_material(body_color)
		add_child(_body)

	if head_radius > 0.0:
		_head = MeshInstance3D.new()
		_head.name = "Head"
		var sphere := SphereMesh.new()
		sphere.radius = head_radius
		sphere.height = head_diameter
		sphere.radial_segments = 16
		sphere.rings = 8
		_head.mesh = sphere
		# Сфера стоит ровно на теле: от body_height до height_m.
		_head.position = Vector3(0.0, body_height + head_radius, 0.0)
		_head.material_override = _make_material(body_color.lightened(0.35))
		add_child(_head)

	if show_label:
		_label = Label3D.new()
		_label.name = "SizeLabel"
		_label.text = get_size_label_text()
		_label.font_size = LABEL_FONT_SIZE
		_label.pixel_size = LABEL_PIXEL_SIZE
		_label.outline_size = LABEL_OUTLINE_SIZE
		_label.modulate = Color(1.0, 1.0, 1.0)
		_label.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
		_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		# Подпись — над макушкой (две строки текста), центр по вертикали.
		_label.position = Vector3(0.0, height_m + LABEL_GAP_M + LABEL_FONT_SIZE * LABEL_PIXEL_SIZE, 0.0)
		add_child(_label)


## Материал без освещения: манекен ярко виден в любой части пещеры/среза.
func _make_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material
