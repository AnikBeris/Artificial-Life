class_name CutawayController
extends Node
## Контроллер среза передних рядов глубины (Z) — спецификация 2026-12-29.
##
## Мир имеет 3 ряда Z (0 — передний/ближний к камере, 1 — средний, 2 — дальний),
## воксель 0.5 м. Срез скрывает ПЕРЕДНИЕ ряды, чтобы видеть глубже: реализация —
## shader discard в cutaway_clip.gdshader (единый material_override на
## VoxelTerrain) по мировому z < cut_z. Данные вокселей НЕ меняются (cutaway —
## только способ отображения).
##
## Семантика z_cut (метры, мировой Z):
##   - 0.0 — срез выключен; 0.5 — скрыт ряд z=0; 1.0 — скрыты z=0,1;
##     1.5 — скрыт весь объём.
## Управление:
##   - C — включить/выключить срез (выкл ↔ Z_CUT_DEFAULT = 0.5);
##   - "+" (=) / "-" — шаг среза ±Z_CUT_STEP (0.5 м), кламп [0.0, 1.5];
##   - @export z_cut — стартовая глубина среза (инспектор).
##
## Состояние также толкается в адаптер (set_cutaway_state(enabled, z_cut)):
## raycast_surface при срезе игнорирует скрытые передние ряды z < z_cut/0.5.

const Z_CUT_MIN := 0.0
const Z_CUT_MAX := 1.5
const Z_CUT_STEP := 0.5
## Глубина среза по умолчанию: скрывает передний ряд z=0, открывая ряды 1 и 2.
const Z_CUT_DEFAULT := 0.5

## Глубина среза по Z в метрах (мировые координаты).
@export var z_cut: float = Z_CUT_DEFAULT

var _cutaway_enabled := false
var _material: ShaderMaterial


func _ready() -> void:
	# _ready дочерних узлов выполняется раньше _ready родителя (VoxelWorld ещё
	# не создал материал) — применяем стартовые параметры отложенно.
	call_deferred("_apply")


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed:
			return
		match key.keycode:
			KEY_C:
				if not key.echo:
					set_cutaway_enabled(not _cutaway_enabled)
			KEY_EQUAL, KEY_KP_ADD:
				adjust_z_cut(Z_CUT_STEP)
			KEY_MINUS, KEY_KP_SUBTRACT:
				adjust_z_cut(-Z_CUT_STEP)


## Включить/выключить режим среза. При включении с нулевой глубиной
## выставляется Z_CUT_DEFAULT (0.5 м — скрыт передний ряд z=0).
func set_cutaway_enabled(enabled: bool) -> void:
	_cutaway_enabled = enabled
	if enabled and z_cut <= Z_CUT_MIN:
		z_cut = Z_CUT_DEFAULT
	_apply()


## Текущее состояние среза.
func is_cutaway_enabled() -> bool:
	return _cutaway_enabled


## Сместить глубину среза на delta (клавиши +/-). Если срез был выключен —
## включается (с Z_CUT_DEFAULT, если глубина нулевая).
func adjust_z_cut(delta: float) -> void:
	if not _cutaway_enabled:
		_cutaway_enabled = true
		if z_cut <= Z_CUT_MIN:
			z_cut = Z_CUT_DEFAULT
	set_z_cut(z_cut + delta)


## Установить глубину среза (кламп [Z_CUT_MIN, Z_CUT_MAX]).
func set_z_cut(value: float) -> void:
	z_cut = clampf(value, Z_CUT_MIN, Z_CUT_MAX)
	_apply()


## Текущая глубина среза, метры.
func get_z_cut() -> float:
	return z_cut


## Лениво находит ShaderMaterial у VoxelWorld (родительский узел сцены).
func _get_material() -> ShaderMaterial:
	if _material != null and is_instance_valid(_material):
		return _material
	var world := get_parent() as VoxelWorld
	if world != null:
		_material = world.get_cutaway_material()
	return _material


## Толкает параметры среза в material_override terrain и состояние cutaway в
## адаптер (raycast_surface при срезе игнорирует скрытые ряды z < z_cut).
func _apply() -> void:
	var mat := _get_material()
	if mat != null:
		mat.set_shader_parameter("cutaway_enabled", _cutaway_enabled)
		mat.set_shader_parameter("cut_z", z_cut)
	# Синхронизация с адаптером: _apply вызывается отложенно из _ready (адаптер к
	# этому моменту уже создан в VoxelWorld._ready) и после каждого изменения среза.
	# get_adapter() вернёт null, если мир ещё не готов — это безопасно, состояние
	# дотолкнётся при следующем изменении/старте.
	var world := get_parent() as VoxelWorld
	if world != null:
		var adapter := world.get_adapter()
		if adapter != null:
			adapter.set_cutaway_state(_cutaway_enabled, z_cut)
