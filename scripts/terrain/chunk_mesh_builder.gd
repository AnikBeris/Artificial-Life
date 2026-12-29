class_name ChunkMeshBuilder
extends RefCounted
## Генерация видимой геометрии и коллизий чанка по voxel-данным.
##
## Алгоритм — простой face-culling: для каждой непустой ячейки чанка
## генерируются только те грани, соседние ячейки которых пустые (AIR).
## Marching cubes сознательно НЕ используется (решение ТЗ: начать с простого
## варианта и не вводить сложную оптимизацию до измерения производительности).
##
## Материалы различаются vertex colors: SOIL — коричневый, STONE — серый,
## WOOD — тёмно-коричневый. Общая схема: одна поверхность меша +
## общий StandardMaterial3D с vertex_color_use_as_albedo = true (простой способ).

## Цвета материалов (vertex color вершин соответствующих граней).
const COLOR_SOIL := Color(0.55, 0.36, 0.20)
const COLOR_STONE := Color(0.50, 0.50, 0.53)
const COLOR_WOOD := Color(0.45, 0.30, 0.16)

# Описание граней ячейки: смещения 4 вершин (порядок — против часовой
# стрелки, если смотреть на грань снаружи) и нормаль.
# Вершины согласованы так, что (v1 - v0) × (v2 - v0) равен нормали.
const _FACES: Array[Dictionary] = [
	{ # +X
		"verts": [Vector3i(1, 0, 0), Vector3i(1, 1, 0), Vector3i(1, 1, 1), Vector3i(1, 0, 1)],
		"normal": Vector3i(1, 0, 0),
	},
	{ # -X
		"verts": [Vector3i(0, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 1, 1), Vector3i(0, 1, 0)],
		"normal": Vector3i(-1, 0, 0),
	},
	{ # +Y (верх)
		"verts": [Vector3i(0, 1, 0), Vector3i(0, 1, 1), Vector3i(1, 1, 1), Vector3i(1, 1, 0)],
		"normal": Vector3i(0, 1, 0),
	},
	{ # -Y (низ)
		"verts": [Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(1, 0, 1), Vector3i(0, 0, 1)],
		"normal": Vector3i(0, -1, 0),
	},
	{ # +Z
		"verts": [Vector3i(0, 0, 1), Vector3i(1, 0, 1), Vector3i(1, 1, 1), Vector3i(0, 1, 1)],
		"normal": Vector3i(0, 0, 1),
	},
	{ # -Z
		"verts": [Vector3i(0, 0, 0), Vector3i(0, 1, 0), Vector3i(1, 1, 0), Vector3i(1, 0, 0)],
		"normal": Vector3i(0, 0, -1),
	},
]

# Кэш общего материала меша (создаётся один раз на процесс).
static var _shared_material: StandardMaterial3D


## Цвет материала ячейки для vertex colors.
static func _cell_color(material: int) -> Color:
	match material:
		VoxelData.VoxMaterial.SOIL:
			return COLOR_SOIL
		VoxelData.VoxMaterial.STONE:
			return COLOR_STONE
		VoxelData.VoxMaterial.WOOD:
			return COLOR_WOOD
	return Color.MAGENTA # отладочный цвет для неизвестного материала


## Общий материал: vertex color используется как albedo.
static func _get_material() -> StandardMaterial3D:
	if _shared_material == null:
		_shared_material = StandardMaterial3D.new()
		_shared_material.vertex_color_use_as_albedo = true
		_shared_material.roughness = 0.9
	return _shared_material


## Собрать меш чанка [chunk_min, chunk_min + chunk_size) с face culling.
## chunk_min — глобальные координаты ячеек начала чанка.
static func build_mesh(voxel: VoxelData, chunk_min: Vector3i, chunk_size: Vector3i) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	var max_x: int = chunk_min.x + chunk_size.x
	var max_y: int = chunk_min.y + chunk_size.y
	var max_z: int = chunk_min.z + chunk_size.z
	for y in range(chunk_min.y, max_y):
		for z in range(chunk_min.z, max_z):
			for x in range(chunk_min.x, max_x):
				var material := voxel.get_cell(x, y, z)
				if material == VoxelData.VoxMaterial.AIR:
					continue # face culling: пустая ячейка невидима
				var color := _cell_color(material)
				for face in _FACES:
					var n: Vector3i = face["normal"]
					# Грань видна только если сосед пуст (в т.ч. за границей сетки).
					if voxel.is_solid(x + n.x, y + n.y, z + n.z):
						continue
					var base := verts.size()
					var normal := Vector3(n)
					for v: Vector3i in face["verts"]:
						# x, y, z уже глобальные (итерация идёт от chunk_min до max):
						# вершина = мировые координаты ячейки (глобальные координаты
						# × CELL_SIZE, CELL_SIZE = 1). Повторное добавление chunk_min
						# недопустимо — оно удваивало смещение чанка.
						verts.append(Vector3(x + v.x, y + v.y, z + v.z))
						normals.append(normal)
						colors.append(color)
					# Два треугольника на квад: (0,1,2) и (0,2,3).
					indices.append(base + 0)
					indices.append(base + 1)
					indices.append(base + 2)
					indices.append(base + 0)
					indices.append(base + 2)
					indices.append(base + 3)

	var mesh := ArrayMesh.new()
	if verts.is_empty():
		return mesh
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _get_material())
	return mesh


## Собрать коллизию чанка того же диапазона, что и build_mesh.
## Треугольники граней передаются в ConcavePolygonShape3D (trimesh):
## грань всегда плоская, а соседние ячейки чанка/сетки учитывают face culling
## так же, как при построении меша, — коллизия совпадает с видимой геометрией.
static func build_collision(voxel: VoxelData, chunk_min: Vector3i, chunk_size: Vector3i) -> ConcavePolygonShape3D:
	var faces := PackedVector3Array()

	var max_x: int = chunk_min.x + chunk_size.x
	var max_y: int = chunk_min.y + chunk_size.y
	var max_z: int = chunk_min.z + chunk_size.z
	for y in range(chunk_min.y, max_y):
		for z in range(chunk_min.z, max_z):
			for x in range(chunk_min.x, max_x):
				if voxel.get_cell(x, y, z) == VoxelData.VoxMaterial.AIR:
					continue
				for face in _FACES:
					var n: Vector3i = face["normal"]
					if voxel.is_solid(x + n.x, y + n.y, z + n.z):
						continue
					var pts: Array = face["verts"]
					# x, y, z уже глобальные (итерация идёт от chunk_min до max):
					# вершины тримеша = мировые координаты ячеек, коллизия совпадает
					# с видимой геометрией build_mesh. Без повторного chunk_min.
					var p0 := Vector3(x + pts[0].x, y + pts[0].y, z + pts[0].z)
					var p1 := Vector3(x + pts[1].x, y + pts[1].y, z + pts[1].z)
					var p2 := Vector3(x + pts[2].x, y + pts[2].y, z + pts[2].z)
					var p3 := Vector3(x + pts[3].x, y + pts[3].y, z + pts[3].z)
					# Порядок обхода треугольников перевёрнут относительно видимого
					# меша: для ConcavePolygonShape3D (коллизия Godot) сплошной считается
					# сторона, противоположная нормали грани из _FACES. Без переворота
					# грани, смежные с воздухом (стены тоннелей и полостей, поверхности
					# мира), не блокируют объект со стороны воздуха — капсула проходит
					# сквозь стену тоннеля. Перевёрнутый порядок делает коллизию сплошной
					# и сохраняет совпадение вершин с видимой геометрией build_mesh.
					faces.append(p0)
					faces.append(p2)
					faces.append(p1)
					faces.append(p0)
					faces.append(p3)
					faces.append(p2)

	var shape := ConcavePolygonShape3D.new()
	if not faces.is_empty():
		shape.set_faces(faces)
	return shape
