class_name WalkTestBody
extends CharacterBody3D
## Тестовый физический объект для критерия готовности Этапа 1:
## «провести объект через полость». Простая капсула с гравитацией и
## движением WASD по XZ относительно направления камеры; движется через
## move_and_slide, т.е. реально столкивается с коллизиями грунта.
##
## Управление: W/A/S/D — движение (проецируется на плоскость XZ камеры),
## гравитация — стандартная для проекта. Прыжок не нужен для прототипа.

## Скорость бега, м/с.
@export var speed := 5.0

# Скорость падения (накапливается гравитацией).
var _gravity_velocity := 0.0


## Получить направление ввода (WASD) в осях камеры, спроецированное на XZ.
func _get_input_direction() -> Vector3:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return Vector3.ZERO
	var input := _raw_key_vector()
	var forward := -cam.global_basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var right := cam.global_basis.x
	right.y = 0.0
	right = right.normalized()
	return (forward * input.y + right * input.x).normalized()


## Вектор ввода по физическим клавишам WASD (в project.godot нет
## описанных действий ввода, поэтому читаем клавиши напрямую).
func _raw_key_vector() -> Vector2:
	var dir := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		dir.y += 1.0
	if Input.is_physical_key_pressed(KEY_S):
		dir.y -= 1.0
	if Input.is_physical_key_pressed(KEY_A):
		dir.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D):
		dir.x += 1.0
	return dir


func _physics_process(delta: float) -> void:
	# Гравитация (стандартная для проекта: 9.8 м/с²). Ось Y направлена вверх,
	# поэтому скорость падения накапливается со знаком МИНУС:
	# maxf(_gravity_velocity - gravity * delta, -30.0).
	# Латентный баг дефекта гравитации (с mirror в dwarf.gd): формула с ПЛЮСОМ
	# (minf(_gravity_velocity + gravity * delta, 30.0)) выталкивала тело к
	# потолку вместо удержания на полу — симптом «всплытие к потолку».
	var gravity := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	_gravity_velocity = maxf(_gravity_velocity - gravity * delta, -30.0)


	var move_dir := _get_input_direction()
	velocity.x = move_dir.x * speed
	velocity.z = move_dir.z * speed
	velocity.y = _gravity_velocity

	move_and_slide()

	# Касание земли сбрасывает накопленную скорость падения.
	if is_on_floor():
		_gravity_velocity = 0.0
