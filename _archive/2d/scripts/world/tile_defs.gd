class_name TileDefs
## Определения типов клеток карты и правила с ними.
## Размер клетки зафиксирован для всего проекта: 16x16 пикселей.


enum TileType {
	EMPTY,       ## Пустота / выработанное пространство (проходимо).
	FLOOR,       ## Пол внутри комнат и коридоров.
	WALL,        ## Порождающая стена (непроходима, неразрушаема).
	DIRT,        ## Залежь земли (разрушаема).
	ORE_STONE,   ## Рудная залежь (разрушаема).
	DOOR,        ## Дверь (проходима; ставится Construction System позже).
	STAIR_DOWN,  ## Лестница вниз.
	STAIR_UP,    ## Лестница вверх.
}

## Размер клетки в пикселях (зафиксирован: 16x16).
const TILE_SIZE: int = 16

## Количество значений TileType (порядковый номер последнего + 1).
const TILE_COUNT: int = 8


## Проходимость: всё, кроме стен и залежей, по чему гном может ходить.
static func is_passable(type: TileType) -> bool:
	return type != TileType.WALL \
		and type != TileType.DIRT \
		and type != TileType.ORE_STONE


## Разрушаемость: копать можно только залежи земли и руды.
static func is_destructible(type: TileType) -> bool:
	return type == TileType.DIRT or type == TileType.ORE_STONE


## Твёрдость при копании: сколько ударов нужно, чтобы клетка полностью разрушилась.
## 0 означает, что тип неразрушаем.
static func hardness(type: TileType) -> int:
	match type:
		TileType.DIRT:
			return 2
		TileType.ORE_STONE:
			return 4
		_:
			return 0