class_name MaterialDefs
extends RefCounted
## Таблица свойств воксельных материалов (игровой слой, не backend Voxel Tools).
##
## Спецификация мира 2026-12-29: воксельная сетка X (128) × Y (96) × Z (3),
## воксель 0.5×0.5×0.5 м. ID материалов совпадают с индексами моделей
## VoxelBlockyLibrary в VoxelWorld (канал TYPE воксельных данных).
##
## v0.10.0 «Система копания гномами»: добавлен материал «обычная земля» NORMAL
## (ID 6 — в конец, чтобы индексы blocky-моделей 0..5 не сдвигались). Время
## разрушения одного участка при силе 1 (сек) задаётся get_dig_durability:
## мягкая земля 2.0, обычная 4.0, плотная 7.0, камень 12.0, руда 12.0,
## неразрушаемая — запрещено копать (is_diggable = false, прочность -1).
##
## Backend (Voxel Tools) хранит только ID материала; прочность, копаемость,
## проходимость, возможность постройки и ресурс — свойства ИГРОВОГО слоя и
## используются системами (копка, навигация, постройки, ресурсы).
## Методы статические: таблица не требует экземпляра.

# --- ID материалов (порядок жёстко фиксирован: индекс модели blocky-библиотеки) ---
const AIR := 0
## Мягкий (рыхлый) грунт — верхний слой.
const SOFT := 1
## Плотный грунт — средний слой (ниже обычной земли).
const DENSE := 2
## Камень — нижний слой и отдельные каменные участки.
const STONE := 3
## Неразрушаемая порода — внешняя рамка мира.
const INDESTRUCTIBLE := 4
## Рудная жила в камне.
const ORE := 5
## Обычная земля — слой между мягкой и плотной землёй (v0.10.0, ID 6).
const NORMAL := 6
## Число материалов (допустимые ID: 0..COUNT-1).
const COUNT := 7

# --- Время разрушения одного участка при силе 1 (сек) — v0.10.0 ---
## Обоснование цифр (ТЗ v0.10.0): SOFT — 2 с (рыхлый грунт), NORMAL — 4 с,
## DENSE — 7 с, STONE — 12 с, ORE — 12 с (руда в камне, по твёрдости равна
## камню); INDESTRUCTIBLE — не копается (-1 — запрет), AIR — копать нечего (0).
const DIG_DURABILITY_AIR := 0.0
const DIG_DURABILITY_SOFT := 2.0
const DIG_DURABILITY_NORMAL := 4.0
const DIG_DURABILITY_DENSE := 7.0
const DIG_DURABILITY_STONE := 12.0
const DIG_DURABILITY_INDESTRUCTIBLE := -1.0
const DIG_DURABILITY_ORE := 12.0

# --- Прочность в целых единицах (совместимость с HP-реестром) ---
## Прочность = целое время копки при силе 1 (2/4/7/12); INDESTRUCTIBLE — -1
## (не копается), AIR — 0 (прочности нет). HP-реестр DigJobSystem хранит
## оставшееся время копки (float) и инициализируется из get_dig_durability.
const HARDNESS_AIR := 0
const HARDNESS_SOFT := 2
const HARDNESS_NORMAL := 4
const HARDNESS_DENSE := 7
const HARDNESS_STONE := 12
const HARDNESS_INDESTRUCTIBLE := -1
const HARDNESS_ORE := 12

# --- Имена ресурсов, добываемых из материала ---
const RESOURCE_NONE := ""
## Грунт (мягкая, обычная и плотная земля) даёт «землю».
const RESOURCE_SOIL := "soil"
## Камень даёт «камень».
const RESOURCE_STONE := "stone"
## Руда даёт «руду».
const RESOURCE_ORE := "ore"


## Время разрушения одного участка при силе 1 (сек): SOFT 2.0, NORMAL 4.0,
## DENSE 7.0, STONE 12.0, ORE 12.0; AIR/неизвестный — 0.0; INDESTRUCTIBLE — -1.0
## (копать запрещено — проверять также is_diggable).
static func get_dig_durability(material: int) -> float:
	match material:
		SOFT:
			return DIG_DURABILITY_SOFT
		NORMAL:
			return DIG_DURABILITY_NORMAL
		DENSE:
			return DIG_DURABILITY_DENSE
		STONE:
			return DIG_DURABILITY_STONE
		ORE:
			return DIG_DURABILITY_ORE
		INDESTRUCTIBLE:
			return DIG_DURABILITY_INDESTRUCTIBLE
		_:
			return DIG_DURABILITY_AIR


## Прочность материала в целых единицах (совместимость с существующим API):
## округлённое время копки при силе 1 (2/4/7/12); INDESTRUCTIBLE — -1,
## AIR/вне таблицы — 0.
static func get_hardness(material: int) -> int:
	var durability: float = get_dig_durability(material)
	if durability < 0.0:
		return HARDNESS_INDESTRUCTIBLE
	return int(round(durability))


## Можно ли выкопать материал: SOFT/NORMAL/DENSE/STONE/ORE — да; AIR и
## INDESTRUCTIBLE — нет.
static func is_diggable(material: int) -> bool:
	return material == SOFT or material == NORMAL or material == DENSE \
		or material == STONE or material == ORE


## Проходим ли материал для персонажей: только пустота (AIR).
static func is_passable(material: int) -> bool:
	return material == AIR


## Можно ли разместить постройку в клетке материала: только в пустой клетке
## (AIR). Опора/фундамент под постройкой проверяются отдельно системой построек.
static func can_place_building(material: int) -> bool:
	return material == AIR


## Имя добываемого ресурса: SOFT/NORMAL/DENSE → "soil", STONE → "stone",
## ORE → "ore", остальные (AIR, INDESTRUCTIBLE) → "" (нет ресурса).
static func get_resource(material: int) -> String:
	match material:
		SOFT, NORMAL, DENSE:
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
