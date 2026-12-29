shader_type spatial;
render_mode cull_back;

// Cutaway — срез передних рядов глубины (Z) ТОЛЬКО для отображения
// (спецификация 2026-12-29). Камера фронтальная и смотрит вдоль +Z от камеры
// вглубь экрана; мир имеет 3 ряда Z (0 — передний, 1 — средний, 2 — дальний).
// Фрагменты с мировой координатой z < cut_z отбрасываются (discard), т.е.
// скрываются ПЕРЕДНИЕ ряды:
//   cut_z = 0.0 — срез выключен; 0.5 — скрыт ряд z=0; 1.0 — скрыты z=0,1;
//   1.5 — скрыт весь объём. Данные вокселей НЕ меняются: коллизии, данные
// симуляции и меши остаются нетронутыми.
//
// Глубинная читаемость: лёгкое послойное затемнение по Z — ряд 0 (ближний)
// ×1.0, ряд 1 ×0.85, ряд 2 ×0.7, чтобы три ряда визуально различались.

// Включён ли срез (управляется CutawayController, клавиша C).
uniform bool cutaway_enabled = false;
// Плоскость среза в метрах по мировому Z: всё, что ближе (z < cut_z), скрывается.
uniform float cut_z = 0.0;
// Размер вокселя в метрах — шаг рядов глубины для затемнения.
uniform float voxel_size = 0.5;
// Базовый альбедо-цвет (перемножается на вершинный цвет в BLOCKY-режиме).
uniform vec3 albedo : source_color = vec3(1.0);
// Использовать вершинные цвета: blocky-мешер пишет в COLOR цвет модели
// (см. VoxelWorld._build_blocky_library); Transvoxel (smooth) вершинные цвета
// не пишет — тогда используется albedo.
uniform bool use_vertex_color = true;

// Затемнение на один ряд глубины: ряд 0 — 1.0, 1 — 0.85, 2 — 0.7.
const float DEPTH_SHADE_STEP = 0.15;

varying vec3 v_world_pos;

void vertex() {
	// Мировая позиция вершины: INV_VIEW_MATRIX * MODELVIEW_MATRIX == модельная
	// матрица (в Godot 4 нет встроенного MODEL_MATRIX).
	v_world_pos = (INV_VIEW_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Срез: фрагменты передних рядов (z < cut_z) отбрасываются (видимость и тени).
	if (cutaway_enabled && v_world_pos.z < cut_z) {
		discard;
	}
	vec3 color = albedo;
	if (use_vertex_color) {
		color *= COLOR.rgb;
	}
	// Послойное затемнение по глубине: три ряда Z визуально различимы.
	float depth_row = clamp(floor(v_world_pos.z / voxel_size), 0.0, 2.0);
	color *= 1.0 - depth_row * DEPTH_SHADE_STEP;
	ALBEDO = color;
	ROUGHNESS = 0.95;
}
