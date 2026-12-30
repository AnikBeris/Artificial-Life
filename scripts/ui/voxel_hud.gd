class_name VoxelHUD
extends CanvasLayer
## HUD воксельной сцены (ТЗ-world-v2 Этап 2): панель-подсказка по управлению.
##
## Отдельный от GameHUD класс (scripts/ui/hud.gd обслуживает старую сцену
## starter_map и не трогается). Панель строится кодом в _ready — тот же приём,
## что и в GameHUD: тёмный полупрозрачный PanelContainer в левом нижнем углу и
## Label с текстом подсказки.
##
## Панель НЕ интерактивная: mouse_filter = IGNORE, поэтому подсказка не
## перехватывает ввод — колесо зума, СКМ-панорама и наведение на грунт работают
## и над панелью. Защита от начала выделения «сквозь» подсказку — в
## DigZoneTool._is_over_hud(): он дополнительно проверяет прямоугольник
## HintPanel, поэтому ЛКМ по подсказке выделение раскопки не начинает.

## Текст подсказки по управлению воксельной сценой (v0.9.0: раскопки областью
## XY + глубина Z 1/2/3 ряда, гномы-исполнители). Несколько строк — чтобы панель
## не растягивалась на всю ширину окна.
const HINT_TEXT := "ЛКМ (drag) — выделить область раскопки в плоскости X/Y; 1/2/3 — глубина раскопки (рядов Z)\nПКМ/Esc — отмена выделения; C — срез передних рядов; +/- — глубина среза\nколесо — зум; СКМ — панорама; [/] — наклон камеры; гномы 1.0 м — рост персонажа"
## Отступ панели от края экрана, пиксели (как в GameHUD).
const PANEL_MARGIN := 12.0
## Размер шрифта подсказки, пиксели.
const FONT_SIZE := 14
## Цвет полупрозрачного фона панели (как в GameHUD).
const BG_COLOR := Color(0.08, 0.08, 0.1, 0.65)

var _panel: PanelContainer
var _label: Label


func _ready() -> void:
	_build_ui()


## Текущий текст подсказки (для тестов/отладки).
func get_hint_text() -> String:
	if _label == null:
		return ""
	return _label.text


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "HintPanel"
	var style := StyleBoxFlat.new()
	style.bg_color = BG_COLOR
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10.0)
	_panel.add_theme_stylebox_override("panel", style)
	# Якорь — левый нижний угол (как GameHUD); якоря задаются методом.
	_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	# Панель — только подсказка, ввод не перехватывает (иначе колесо зума над
	# нижней строкой не доходило бы до камеры). Клики по подсказке отсекает
	# VoxelDigTool._is_over_hud() по прямоугольнику HintPanel.
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)

	_label = Label.new()
	_label.name = "HintLabel"
	_label.text = HINT_TEXT
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_label)

	_size_panel()


## Подобрать размер панели под содержимое и прижать к левому нижнему углу.
func _size_panel() -> void:
	var min_size := _panel.get_combined_minimum_size()
	_panel.offset_left = PANEL_MARGIN
	_panel.offset_right = PANEL_MARGIN + min_size.x
	_panel.offset_bottom = -PANEL_MARGIN
	_panel.offset_top = -PANEL_MARGIN - min_size.y
