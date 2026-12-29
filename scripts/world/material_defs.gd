class_name MaterialDefs
extends RefCounted
## Таблица свойств воксельных материалов (игровой слой, не backend Voxel Tools).
##
## Спецификация мира 2026-12-29: воксельная сетка X (128) × Y (96) × Z (3),
## воксель 0.5×0.5×0.5 м. ID материалов совпадают с индексами моделей
## VoxelBlockyLibrary в VoxelWorld (канал TYPE воксельных данных).
##
## Backend (Voxel Tools) хранит только ID материала; прочность, копаемость,
## проходимость, возможность постройки и ресурс — свойства ИГРОВОГО слоя и
## используются будущими системами (копка, навигация, постройки, ресурсы).
## Методы статические: таблица не требует экземпляра.

# --- ID материалов (порядок жёстко фиксирован: индекс модели blocky-библиотеки) ---
const AIR := 0
## Мягкий (рыхлый) грунт — верхний слой.
const SOFT := 1
## Плотный грунт — средний слой.
const DENSE := 2
## Камень — нижний слой и отдельные каменные участки.
const STONE := 3
## Неразрушаемая порода — внешняя рамка мира.
const INDESTRUCTIBLE := 4
## Рудная жила в камне.
const ORE := 5
## Число материалов (допустимые ID: 0..COUNT-1).
const COUNT := 6

# --- Прочность (условные единицы «стоимость копки» клетки) ---
## Обоснование цифр: SOFT — 1 (ручная копка за один шаг, рыхлый грунт);
## DENSE — 2 (плотнее, вдвое дольше SOFT); STONE — 3 (камень тяжелее грунта);
## ORE — 3 (руда залегает в каменной породе и по твёрдости равна камню);
## INDESTRUCTIBLE — не копается (отрицательная прочность = «нет прочности»,
## проверять через is_diggable); AIR — прочности нет (0).
const HARDNESS_AIR := 0
const HARDNESS_SOFT := 1
const HARDNESS_DENSE := 2
const HARDNESS_STONE := 3
const HARDNESS_INDESTRUCTIBLE := -1
const HARDNESS_ORE := 3

# --- Имена ресурсов, добываемых из материала ---
const RESOURCE_NONE := ""
## Грунт (мягкий и плотный) даёт «землю».
const RESOURCE_SOIL := "soil"
## Камень даёт «камень».
const RESOURCE_STONE := "stone"
## Руда даёт «руду».
const RESOURCE_ORE := "ore"


## Прочность материала (условные единицы). Вне таблицы — 0.
static func get_hardness(material: int) -> int:
	match material:
		SOFT:
			return HARDNESS_SOFT
		DENSE:
			return HARDNESS_DENSE
		STONE:
			return HARDNESS_STONE
		ORE:
			return HARDNESS_ORE
		INDESTRUCTIBLE:
			return HARDNESS_INDESTRUCTIBLE
		_:
			return HARDNESS_AIR


## Можно ли выкопать материал: SOFT/DENSE/STONE/ORE — да; AIR и
## INDESTRUCTIBLE — нет.
static func is_diggable(material: int) -> bool:
	return material == SOFT or material == DENSE \
		or material == STONE or material == ORE


## Проходим ли материал для персонажей: только пустота (AIR).
static func is_passable(material: int) -> bool:
	return material == AIR


## Можно ли разместить постройку в клетке материала: только в пустой клетке
## (AIR). Опора/фундамент под постройкой проверяются отдельно системой построек.
static func can_place_building(material: int) -> bool:
	return material == AIR


## Имя добываемого ресурса: SOFT/DENSE → "soil", STONE → "stone",
## ORE → "ore", остальные (AIR, INDESTRUCTIBLE) → "" (нет ресурса).
static func get_resource(material: int) -> String:
	match material:
		SOFT, DENSE:
			return RESOURCE_SOIL
		STONE:
			return RESOURCE_STONE
		ORE:
			return RESOURCE_ORE
		_:
			return RESOURCE_NONE


## Допустимый ли ID материала (0..COUNT-1).
static func is_valid(material: int) -> bool:
	return material >= 0 and material < COUNT
