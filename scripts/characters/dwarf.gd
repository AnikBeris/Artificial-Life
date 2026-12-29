class_name Dwarf
extends CharacterBody3D
## Гном — самостоятельный 3D-персонаж (Этап 2 ТЗ).
##
## Визуал — заглушка из примитивов, создаётся в _ready:
##   - тело: CapsuleMesh (насыщенная красно-коричневая «одёжка»);
##   - голова: SphereMesh (светлый телесный цвет);
##   - маркер выбора: PrismMesh над головой, виден только при is_selected;
##   - имя: Label3D «Гном N» над головой (виден в 3D с любого ракурса).
##
## Движение: если гном выбран (is_selected), направление WASD берётся
## относительно камеры и проецируется на XZ (тот же приём, что у
## WalkTestBody); гравитация — стандартная проектная. Не выбранный гном
## только «оседает» под действием гравитации.
##
## Копание (Этап 3 ТЗ): при активной Dig-задаче (assign_job) гном выполняет
## работу самостоятельно — фаза APPROACH (прямое движение к job.work_position
## + гравитация) и фаза DIG (удары по текущей work_cell со скоростью
## dig_speed, постепенное разрушение через TerrainWorld.dig_cell). Полноценный
## 3D-поиск пути — этап 4; на время задачи ручное управление (WASD) отключено.
##
## Коллизия: капсула (radius 0.4, height 1.8) — как у WalkTestBody.
## Гном находится на layer 2 (маска лучей DwarfManager) и столкивается
## с грунтом (layer 1). Гномы между собой не столкиваются (упрощение прототипа).

enum Action {
	IDLE, ## стоит, без текущего перемещения.
	MOVE, ## перемещается.
	DIG, ## копает (выполняет активную Dig-задачу).
}

## Издаётся при завершении активной Dig-задачи (все work_cells разрушены).
## Связка сцены (StarterGame) обрабатывает его: JobSystem.complete_job →
## гном свободен, Диспетчер назначает следующую задачу.
signal job_complete(job: Job)

## Уникальный идентификатор гнома (задаётся сценой или менеджером).
@export var dwarf_id: int = 0

## Скорость перемещения, м/с.
@export var speed := 4.0

## Скорость копания: ударов в секунду (навык «Камень» гнома — этап 5+;
## для прототипа фиксирована, см. Docs/diggles-mechanics.md раздел 3).
@export var dig_speed := 1.0

## Выбран ли гном игроком (управляется DwarfManager через set_selected).
var is_selected := false

## Текущее действие (обновляется в _physics_process).
var current_action: Action = Action.IDLE

## Ссылка на мир (грунт) для постепенного разрушения ячеек (dig_cell) и поиска
## точек подхода. Задаётся сценой (StarterGame); без неё гном не копает.
var terrain: TerrainWorld

## Активная Dig-задача (null — гном свободен, выполняет только выбор/Idle).
var active_job: Job

## Идентификатор активной задачи (-1 — нет активной задачи).
var active_job_id: int = -1

# Состояние копания: индекс текущей work_cell в job.work_cells и накопитель
# ударов (фаза DIG). Обновляются в _process_dig_job.
var _work_index := 0
var _dig_timer := 0.0

## Порог перехода в фазу копания по расстоянию до точки подхода work_position, м.
const DIG_REACH := 0.5

## Запас «достаняемости» ячейки копания от гнома, м (капсула ~1 м в ширину и
## ~1.8 м в высоту; запас на прототип без поиска пути): гном копает текущую
## work_cell, если её центр в пределах этого расстояния от гнома ИЛИ гном у
## точки подхода work_position. Полноценная смежность/путь — этап 4 ТЗ.
const DIG_CELL_REACH := 1.8

## Скорость разворота по горизонтали (доля поворота в секунду, лерп).
const TURN_SPEED := 12.0

## Цвета заглушки: «одёжка», кожа, маркер выбора. Яркие контрастные оттенки —
## гном должен читаться на фоне грунта в тёмной стартовой комнате.
const BODY_COLOR := Color(0.72, 0.20, 0.08)
const HEAD_COLOR := Color(1.00, 0.88, 0.74)
const MARKER_COLOR := Color(1.00, 0.97, 0.25)

# Накопленная скорость падения (гравитация), как у WalkTestBody.
var _gravity_velocity := 0.0

# Дочерние узлы визуала (создаются в _ready).
var _marker: MeshInstance3D


func _ready() -> void:
	add_to_group("dwarves")
	_create_collision()
	_create_body_mesh()
	_create_head_mesh()
	_create_marker()
	_create_name_label()
	# Начальное состояние маркера синхронизируется с is_selected.
	_marker.visible = is_selected


## Создать коллизионную капсулу и выставить слои (см. комментарий класса).
func _create_collision() -> void:
	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape"
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	collision.shape = capsule
	add_child(collision)
	# Layer 2 — слой «выбираемых гномов» (лучи DwarfManager);
	# mask 1 — столкивание со статическим грунтом (layer 1).
	collision_layer = 2
	collision_mask = 1


## Выбрать/снять выбор гнома (вызывает DwarfManager).
func set_selected(value: bool) -> void:
	is_selected = value
	if _marker != null:
		_marker.visible = value


## Взять активную Dig-задачу (вызывается связкой сцены по сигналу job_assigned
## JobSystem). Гном с уже активной задачей новую не берёт — защита от двойного
## назначения (основной запрет на стороне JobSystem.assign_job).
func assign_job(job: Job) -> void:
	if job == null:
		return
	if active_job != null and (active_job.state == Job.JobState.ASSIGNED \
			or active_job.state == Job.JobState.IN_PROGRESS):
		push_warning("Dwarf %d: уже выполняет задачу %d — новая задача %d игнорируется." \
				% [dwarf_id, active_job.id, job.id])
		return
	active_job = job
	active_job_id = job.id
	_work_index = 0
	_dig_timer = 0.0
	# Пропустить уже разрушенные ячейки (задача могла выполняться частично).
	if terrain != null and terrain.voxel != null:
		while _work_index < job.work_cells.size() \
				and _is_cell_air(job.work_cells[_work_index]):
			_work_index += 1
	# ASSIGNED → IN_PROGRESS: гном приступил к выполнению.
	if job.state == Job.JobState.ASSIGNED:
		job.state = Job.JobState.IN_PROGRESS
	current_action = Action.MOVE


## Освободить гнома от активной задачи (завершена/отменена извне/провалена).
func _release_active_job() -> void:
	active_job = null
	active_job_id = -1
	_work_index = 0
	_dig_timer = 0.0
	current_action = Action.IDLE


## Пустая ли ячейка (нет грунта); нет данных мира — считаем занятой.
func _is_cell_air(cell: Vector3i) -> bool:
	if terrain == null or terrain.voxel == null:
		return false
	return terrain.voxel.get_cell(cell.x, cell.y, cell.z) == VoxelData.VoxMaterial.AIR


## Точка подхода к заданной клетке (центр AIR-клетки рядом с ней) или
## work_position задачи как fallback, если подходящей клетки нет.
func _access_position_for_cell(cell: Vector3i, fallback: Vector3) -> Vector3:
	if terrain == null:
		return fallback
	var access: Vector3i = terrain.find_access_cell_near([cell])
	if access == TerrainWorld.NO_ACCESS_CELL:
		return fallback
	return terrain.cell_center(access)


## Обработать активную Dig-задачу: фаза APPROACH (прямое движение к
## work_position) или фаза DIG (удары по текущей work_cell со скоростью
## dig_speed). Возвращает горизонтальное направление движения (ZERO в фазе
## копания). current_action выставляется здесь; завершение задачи издаёт
## job_complete и освобождает гнома.
func _process_dig_job(delta: float) -> Vector3:
	var job := active_job
	# Задача завершена/провалена/отменена извне — освободить гнома.
	if job.state == Job.JobState.DONE or job.state == Job.JobState.FAILED \
			or job.state == Job.JobState.CANCELLED:
		_release_active_job()
		return Vector3.ZERO
	if terrain == null or terrain.voxel == null:
		# Нет данных мира — копать нечем; гном ждёт (задача не ломается).
		current_action = Action.IDLE
		return Vector3.ZERO
	# Текущая цель: первая ещё не разрушенная ячейка work_cells.
	var cells := job.work_cells
	while _work_index < cells.size() and _is_cell_air(cells[_work_index]):
		_work_index += 1
	if _work_index >= cells.size():
		# Все ячейки разрушены — задача выполнена. Гном освобождается ДО издавания
		# сигнала (диспетчер может рекуррентно назначить новую задачу).
		var finished := job
		_release_active_job()
		job_complete.emit(finished)
		return Vector3.ZERO
	var target_cell: Vector3i = cells[_work_index]
	# Точка подхода должна соответствовать текущей ячейке (обновить при необходимости).
	var expected_wp := _access_position_for_cell(target_cell, job.work_position)
	if job.work_position.distance_to(expected_wp) > 0.01:
		job.work_position = expected_wp
	# Фаза DIG: гном у точки подхода ИЛИ уже соседствует с целью (достаняемость).
	var dist_wp := global_position.distance_to(job.work_position)
	var dist_cell := global_position.distance_to(terrain.cell_center(target_cell))
	if dist_wp < DIG_REACH or dist_cell <= DIG_CELL_REACH:
		current_action = Action.DIG
		# Удары со скоростью dig_speed (ударов/сек): накопительный таймер.
		_dig_timer += delta
		var interval := 1.0 / maxf(dig_speed, 0.01)
		while _dig_timer >= interval:
			_dig_timer -= interval
			if terrain.dig_cell(target_cell):
				# Ячейка разрушена — следующая work_cell; обновить точку подхода.
				_work_index += 1
				break
		return Vector3.ZERO
	# Фаза APPROACH: прямое движение к work_position (поиск пути — этап 4 ТЗ).
	# Гравитация и коллизии обрабатываются общим кодом _physics_process.
	current_action = Action.MOVE
	var to_target := job.work_position - global_position
	to_target.y = 0.0
	var dist_xz := to_target.length()
	if dist_xz > 0.001:
		# Замедление у цели, чтобы гном не осциллировал вокруг точки подхода.
		var arrive_scale := clampf(dist_xz / DIG_REACH, 0.0, 1.0)
		return (to_target / dist_xz) * arrive_scale
	return Vector3.ZERO


## Тело-капсула («одёжка» — коричневый матовый материал).
func _create_body_mesh() -> void:
	var body := MeshInstance3D.new()
	body.name = "Body"
	var mesh := CapsuleMesh.new()
	mesh.radius = 0.4
	mesh.height = 1.8
	body.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = BODY_COLOR
	material.roughness = 0.9
	body.material_override = material
	add_child(body)


## Голова-сфера (телесный цвет) над телом.
func _create_head_mesh() -> void:
	var head := MeshInstance3D.new()
	head.name = "Head"
	var mesh := SphereMesh.new()
	mesh.radius = 0.24
	mesh.height = 0.48
	head.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = HEAD_COLOR
	material.roughness = 0.8
	head.material_override = material
	head.position = Vector3(0.0, 1.05, 0.0)
	add_child(head)


## Маркер выбора — жёлтый примитив над головой, без освещения (всегда яркий).
## Октаэдра в Godot 4.8 нет; вместо него — PrismMesh (треугольная призма),
## повёрнутая так, что читается как «стрелка-указатель» над головой.
func _create_marker() -> void:
	_marker = MeshInstance3D.new()
	_marker.name = "SelectionMarker"
	var mesh := PrismMesh.new()
	mesh.size = Vector3(0.25, 0.3, 0.25)
	_marker.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = MARKER_COLOR
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_marker.material_override = material
	_marker.position = Vector3(0.0, 1.55, 0.0)
	_marker.visible = false
	add_child(_marker)


## Имя гнома над головой — Label3D-заглушка («Гном 0», «Гном 1»).
## Billboard (фиксированная по Y ось) — текст читаем с любого ракурса камеры;
## no_depth_test — имя не прячется за грунтом/стенами комнаты.
func _create_name_label() -> void:
	var label := Label3D.new()
	label.name = "NameLabel"
	label.text = "Гном %d" % dwarf_id
	label.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	label.pixel_size = 0.01
	label.font_size = 48
	label.outline_size = 8
	label.no_depth_test = true
	label.position = Vector3(0.0, 1.95, 0.0)
	add_child(label)


## Направление ввода (WASD) в осях камеры, спроецированное на XZ.
## Тот же приём, что у WalkTestBody (в проекте нет действий ввода).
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


## Вектор ввода по физическим клавишам WASD (см. WalkTestBody).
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


## Центр текущей цели копания (world-координаты); Vector3.ZERO — цели нет.
func _current_dig_target_center() -> Vector3:
	if active_job == null or terrain == null:
		return Vector3.ZERO
	var cells := active_job.work_cells
	if _work_index < cells.size():
		return terrain.cell_center(cells[_work_index])
	return Vector3.ZERO


func _physics_process(delta: float) -> void:
	# Гравитация (стандартная для проекта: 9.8 м/с²). Ось Y направлена вверх,
	# поэтому скорость падения накапливается со знаком МИНУС: положительный
	# velocity.y выталкивал бы гнома к потолку вместо удержания на полу.
	var gravity := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	_gravity_velocity = maxf(_gravity_velocity - gravity * delta, -30.0)

	# Активная Dig-задача имеет приоритет над ручным управлением (WASD).
	var move_dir := Vector3.ZERO
	var job_active := false
	if active_job != null:
		if active_job.type == Job.JobType.DIG:
			job_active = true
			move_dir = _process_dig_job(delta)
		else:
			# Задача другого типа (Haul/Build — этап 6+): гном пока бездействует.
			current_action = Action.IDLE
	if not job_active and is_selected:
		# Движение только у выбранного гнома (когда он не выполняет задачу);
		# остальные просто оседают.
		move_dir = _get_input_direction()

	velocity.x = move_dir.x * speed
	velocity.z = move_dir.z * speed
	velocity.y = _gravity_velocity
	move_and_slide()

	# Касание земли сбрасывает накопленную скорость падения.
	if is_on_floor():
		_gravity_velocity = 0.0

	# Действие и разворот по горизонтали.
	if job_active:
		# current_action выставлен _process_dig_job (MOVE — подход, DIG — копка).
		if current_action == Action.MOVE and move_dir.length_squared() > 0.001:
			rotation.y = lerp_angle(rotation.y, atan2(move_dir.x, move_dir.z), \
					clampf(delta * TURN_SPEED, 0.0, 1.0))
		elif current_action == Action.DIG:
			# Разворот к текущей цели копания.
			var dig_center := _current_dig_target_center()
			if dig_center != Vector3.ZERO:
				var to_dig := dig_center - global_position
				to_dig.y = 0.0
				if to_dig.length_squared() > 0.001:
					rotation.y = lerp_angle(rotation.y, atan2(to_dig.x, to_dig.z), \
							clampf(delta * TURN_SPEED, 0.0, 1.0))
	else:
		var moving := move_dir.length_squared() > 0.001
		current_action = Action.MOVE if moving else Action.IDLE
		if moving:
			var target_yaw := atan2(move_dir.x, move_dir.z)
			rotation.y = lerp_angle(rotation.y, target_yaw, clampf(delta * TURN_SPEED, 0.0, 1.0))
