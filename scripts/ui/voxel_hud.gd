class_name VoxelHUD
extends CanvasLayer
## HUD воксельной сцены (ТЗ-world-v2 Этап 2): панели-подсказки по управлению
## (v0.10.0 «Система копания гномами»).
##
## Отдельный от GameHUD класс (scripts/ui/hud.gd обслуживает старую сцену
## starter_map и не трогается). Панели строятся кодом в _ready — тот же приём,
## что и в GameHUD: тёмные полупрозрачные PanelContainer в левом нижнем углу:
##   - HintPanel / HintLabel — текст подсказки по управлению;
##   - ModePanel / ModeLabel — текущий режим раскопки (обновляет DigZoneTool
##     через set_mode_text(): «Режим: Тоннель (высота 2 вокс. = 1.0 м)»).
##
## Панели НЕ интерактивные: mouse_filter = IGNORE, поэтому подсказки не
## перехватывают ввод — колесо зума, СКМ-панорама и наведение на грунт работают
## и над панелями. Защита от начала выделения «сквозь» панель — в
## DigZoneTool._is_over_hud(): он проверяет прямоугольники ВСЕХ панелей HUD
## (HintPanel и ModePanel) через is_point_over_hud().

## Текст подсказки по управлению воксельной сценой (v0.10.0: раскопки областью
## XY, режимы тоннель/малая/большая пещера, глубина Z 1/2/3, отмена последнего
## невыполненного задания, срез, камера). Несколько строк — чтобы панель не
## растягивалась на всю ширину окна.
const HINT_TEXT := "ЛКМ (drag) — выделить область раскопки; R — режим (тоннель/малая/большая пещера); 1/2/3 — глубина Z\nПКМ/Esc — отмена выделения; X — отменить последнее невыполненное задание; C — срез; +/- — глубина среза\nколесо — зум; СКМ — панорама; [/] — наклон; гномы 1.0 м"
## Текст строки режима по умолчанию (до первого обновления от DigZoneTool).
const DEFAULT_MODE_TEXT := "Режим: Тоннель (высота 2 вокс. = 1.0 м)"
## Отступ панели от края экрана, пиксели (как в GameHUD).
const PANEL_MARGIN := 12.0
## Зазор между панелью режима и панелью подсказки, пиксели.
const PANEL_GAP := 6.0
## Размер шрифта подсказки, пиксели.
const FONT_SIZE := 14
## Цвет полупрозрачного фона панели (как в GameHUD).
const BG_COLOR := Color(0.08, 0.08, 0.1, 0.65)

var _panel: PanelContainer
var _label: Label
var _mode_panel: PanelContainer
var _mode_label: Label
var _mode_text: String = DEFAULT_MODE_TEXT


func _ready() -> void:
	_build_ui()


## Текущий текст подсказки (для тестов/отладки).
func get_hint_text() -> String:
	if _label == null:
		return ""
	return _label.text


## Обновить строку текущего режима раскопки (вызывает DigZoneTool).
func set_mode_text(text: String) -> void:
	_mode_text = text
	if _mode_label == null:
		return
	_mode_label.text = text
	_size_mode_panel()


## Текущий текст строки режима (для тестов/отладки).
func get_mode_text() -> String:
	if _mode_label == null:
		return _mode_text
	return _mode_label.text


## Все панели HUD (HintPanel, ModePanel) — для изоляции ввода DigZoneTool.
func get_panels() -> Array[Control]:
	var result: Array[Control] = []
	if _panel != null:
		result.append(_panel)
	if _mode_panel != null:
		result.append(_mode_panel)
	return result


## Курсор над любой видимой панелью HUD (HintPanel или ModePanel): прямоугольник
## панели (mouse_filter=IGNORE не делает её hovered-контролом, поэтому проверка
## по глобальному прямоугольнику — работает и в headless, и для синтетических
## событий).
func is_point_over_hud(point: Vector2) -> bool:
	for panel: Control in get_panels():
		if panel.is_visible_in_tree() and panel.get_global_rect().has_point(point):
			return true
	return false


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
	# DigZoneTool._is_over_hud() по прямоугольнику HintPanel.
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)

	_label = Label.new()
	_label.name = "HintLabel"
	_label.text = HINT_TEXT
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_label)

	# Панель текущего режима раскопки (над панелью подсказки).
	_mode_panel = PanelContainer.new()
	_mode_panel.name = "ModePanel"
	var mode_style := StyleBoxFlat.new()
	mode_style.bg_color = BG_COLOR
	mode_style.set_corner_radius_all(6)
	mode_style.set_content_margin_all(8.0)
	_mode_panel.add_theme_stylebox_override("panel", mode_style)
	_mode_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_mode_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_mode_panel)

	_mode_label = Label.new()
	_mode_label.name = "ModeLabel"
	_mode_label.text = _mode_text
	_mode_label.add_theme_font_size_override("font_size", FONT_SIZE)
	_mode_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mode_panel.add_child(_mode_label)

	_size_panel()
	_size_mode_panel()


## Подобрать размер панели под содержимое и прижать к левому нижнему углу.
func _size_panel() -> void:
	var min_size := _panel.get_combined_minimum_size()
	_panel.offset_left = PANEL_MARGIN
	_panel.offset_right = PANEL_MARGIN + min_size.x
	_panel.offset_bottom = -PANEL_MARGIN
	_panel.offset_top = -PANEL_MARGIN - min_size.y


## Прижать панель режима к левому нижнему углу над панелью подсказки.
func _size_mode_panel() -> void:
	if _mode_panel == null or _panel == null:
		return
	var min_size := _mode_panel.get_combined_minimum_size()
	_mode_panel.offset_left = PANEL_MARGIN
	_mode_panel.offset_right = PANEL_MARGIN + min_size.x
	_mode_panel.offset_bottom = _panel.offset_top - PANEL_GAP
	_mode_panel.offset_top = _mode_panel.offset_bottom - min_size.y
