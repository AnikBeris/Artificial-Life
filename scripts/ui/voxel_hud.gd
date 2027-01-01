class_name VoxelHUD
extends CanvasLayer
## HUD воксельной сцены (v0.11.0 «Кисти, пещеры, лазание»).
##
## Отдельный от GameHUD класс (scripts/ui/hud.gd обслуживает старую сцену
## starter_map и не трогается). Панели строятся кодом в _ready — тот же приём,
## что и в GameHUD:
##   - HintPanel / HintLabel — текст подсказки по управлению;
##   - ModePanel / ModeLabel — текущая кисть и её размеры (обновляет DigZoneTool
##     через set_mode_text(): «Кисть: Тоннель (3×3×2 вокс.)»);
##   - ToolPanel / ToolButtons — панель-тулбар с кнопками-иконками SVG
##     (assets/icons/hud/*.svg) в порядке:
##       1. DigButton      — «Копать» (иконка dig.svg, горячая клавиша G, кисть
##                           Тоннель 3×3×2);
##       2. CancelButton   — «Отменить» (cancel.svg, горячая клавиша X:
##                           cancel_last_pending_job; задел под строительство);
##       3. CaveSmallButton  — «Малая пещера 5×4×4» (cave_small.svg);
##       4. CaveMediumButton — «Средняя пещера 7×6×6» (cave_medium.svg);
##       5. CaveLargeButton  — «Большая пещера 9×6×6» (cave_large.svg).
##     Кнопки кликабельны мышью (mouse_filter = STOP), активная кисть подсвечена
##     (button_pressed + полная яркость, неактивные приглушены). Клик по иконке
##     вызывает DigZoneTool.select_dig_tool()/set_mode(...), «Отменить» —
##     cancel_last_pending_job(). Вне панели ввод мира не перехватывается
##     (панели подсказки/режима — mouse_filter = IGNORE).
##
## Панели подсказки/режима НЕ интерактивные: mouse_filter = IGNORE, поэтому
## подсказки не перехватывают ввод — колесо зума, СКМ-панорама и наведение на
## грунт работают и над панелями. Защита от начала выделения «сквозь» панель —
## в DigZoneTool._is_over_hud(): он проверяет прямоугольники ВСЕХ панелей HUD
## (HintPanel, ModePanel, ToolPanel) через is_point_over_hud().
##
## Программный API для тестов/отладки: get_hint_text(), set_mode_text(text),
## get_mode_text(), get_panels(), is_point_over_hud(point), get_toolbar_panel(),
## get_toolbar_buttons(), get_toolbar_button(tool_id), press_tool(tool_id),
## get_active_tool(), is_tool_active(tool_id), set_active_tool(tool_id),
## get_tool_icon_path(tool_id), get_tool_tip(tool_id), mode_to_tool_id(mode).

## Текст подсказки по управлению воксельной сценой (v0.11.0: кисти-штампы,
## пещеры с иконками, лазание, отмена, срез, камера). Несколько строк — чтобы
## панель не растягивалась на всю ширину окна.
const HINT_TEXT := "ЛКМ — поставить кисть (штамп); R — кисть: Тоннель/Малая/Средняя/Большая пещера; G — копать (тоннель 3×3×2); X — отменить задание\nПКМ/Esc — отменить выделение; C — срез; +/− — глубина среза; колесо — зум; СКМ — панорама; [/] — наклон\nиконки слева: Копать (G) / Отменить (X) / Малая 5×4×4 / Средняя 7×6×6 / Большая 9×6×6 пещеры; гномы 1.0 м"
## Текст строки режима по умолчанию (до первого обновления от DigZoneTool).
const DEFAULT_MODE_TEXT := "Кисть: Тоннель (3×3×2 вокс.)"
## Отступ панелей от края экрана, пиксели (как в GameHUD).
const PANEL_MARGIN := 12.0
## Зазор между панелью режима и панелью подсказки, пиксели.
const PANEL_GAP := 6.0
## Размер шрифта подсказки, пиксели.
const FONT_SIZE := 14
## Цвет полупрозрачного фона панели (как в GameHUD).
const BG_COLOR := Color(0.08, 0.08, 0.1, 0.65)
## Зазор между кнопками тулбара, пиксели.
const TOOL_GAP := 6
## Размер кнопки-иконки тулбара, пиксели.
const TOOL_BUTTON_SIZE := 44

## Идентификаторы инструментов/кнопок тулбара.
const TOOL_DIG := "dig"
const TOOL_CANCEL := "cancel"
const TOOL_SMALL_CAVE := "cave_small"
const TOOL_MEDIUM_CAVE := "cave_medium"
const TOOL_LARGE_CAVE := "cave_large"
## Порядок кнопок тулбара (слева направо / сверху вниз).
const TOOL_ORDER := [TOOL_DIG, TOOL_CANCEL, TOOL_SMALL_CAVE, TOOL_MEDIUM_CAVE, TOOL_LARGE_CAVE]
## Пути к SVG-иконкам (Project/assets/icons/hud/).
const TOOL_ICONS := {
	"dig": "res://assets/icons/hud/dig.svg",
	"cancel": "res://assets/icons/hud/cancel.svg",
	"cave_small": "res://assets/icons/hud/cave_small.svg",
	"cave_medium": "res://assets/icons/hud/cave_medium.svg",
	"cave_large": "res://assets/icons/hud/cave_large.svg",
}
## Всплывающие подсказки кнопок (название и размеры).
const TOOL_TIPS := {
	"dig": "Копать (тоннель 3×3×2)",
	"cancel": "Отменить",
	"cave_small": "Малая пещера 5×4×4",
	"cave_medium": "Средняя пещера 7×6×6",
	"cave_large": "Большая пещера 9×6×6",
}
## Имена узлов кнопок тулбара (для get_node_or_null/find_child).
const TOOL_BUTTON_NAMES := {
	"dig": "DigButton",
	"cancel": "CancelButton",
	"cave_small": "CaveSmallButton",
	"cave_medium": "CaveMediumButton",
	"cave_large": "CaveLargeButton",
}
## Приглушённый цвет неактивной кнопки-кисти (активная — белая, полная яркость).
const TOOL_INACTIVE_MODULATE := Color(0.60, 0.60, 0.60, 0.85)
const TOOL_ACTIVE_MODULATE := Color(1.0, 1.0, 1.0, 1.0)

var _panel: PanelContainer
var _label: Label
var _mode_panel: PanelContainer
var _mode_label: Label
var _mode_text: String = DEFAULT_MODE_TEXT
var _tool_panel: PanelContainer
var _tool_box: VBoxContainer
## Кнопки тулбара: tool_id → Button.
var _tool_buttons: Dictionary = {}
## Активная кисть (tool_id; TOOL_DIG по умолчанию).
var _active_tool: String = TOOL_DIG
var _tool: DigZoneTool


func _ready() -> void:
	_build_ui()
	call_deferred("_bind_tool")


## Ленивая привязка к DigZoneTool мира (родитель — VoxelWorld).
func _bind_tool() -> void:
	var tool := _get_tool()
	if tool == null:
		return
	_active_tool = tool.get_mode_tool_id()
	_update_tool_highlight()


## Текущий текст подсказки (для тестов/отладки).
func get_hint_text() -> String:
	if _label == null:
		return ""
	return _label.text


## Обновить строку текущей кисти (вызывает DigZoneTool).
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


## Все панели HUD (HintPanel, ModePanel, ToolPanel) — для изоляции ввода DigZoneTool.
func get_panels() -> Array[Control]:
	var result: Array[Control] = []
	if _panel != null:
		result.append(_panel)
	if _mode_panel != null:
		result.append(_mode_panel)
	if _tool_panel != null:
		result.append(_tool_panel)
	return result


## Курсор над любой видимой панелью HUD: прямоугольник панели (работает и в
## headless, и для синтетических событий).
func is_point_over_hud(point: Vector2) -> bool:
	for panel: Control in get_panels():
		if panel.is_visible_in_tree() and panel.get_global_rect().has_point(point):
			return true
	return false


# --- Тулбар с иконками (v0.11.0) ---

## Панель-тулбар (для отладки/зондов).
func get_toolbar_panel() -> Control:
	return _tool_panel


## Кнопки тулбара в порядке TOOL_ORDER: [DigButton, CancelButton, CaveSmallButton,
## CaveMediumButton, CaveLargeButton].
func get_toolbar_buttons() -> Array[Button]:
	var result: Array[Button] = []
	for tool_id: String in TOOL_ORDER:
		var button := _tool_buttons.get(tool_id) as Button
		if button != null:
			result.append(button)
	return result


## Кнопка тулбара по идентификатору инструмента ("dig", "cancel", "cave_small",
## "cave_medium", "cave_large"); null — нет такой.
func get_toolbar_button(tool_id: String) -> Button:
	return _tool_buttons.get(tool_id) as Button


## Программно «нажать» кнопку тулбара (как клик мышью): выбор кисти или отмена.
## true — кнопка найдена и действие выполнено.
func press_tool(tool_id: String) -> bool:
	if not _tool_buttons.has(tool_id):
		return false
	_on_tool_button_pressed(tool_id)
	return true


## Идентификатор активной кисти ("dig"/"cave_small"/"cave_medium"/"cave_large").
func get_active_tool() -> String:
	return _active_tool


## Активна ли кисть/инструмент tool_id (подсвечена ли кнопка).
func is_tool_active(tool_id: String) -> bool:
	return _active_tool == tool_id


## Подсветить активную кисть (вызывает DigZoneTool при смене режима).
## Допустимы только кисти (dig/cave_small/cave_medium/cave_large); cancel — нет.
func set_active_tool(tool_id: String) -> bool:
	if not _is_brush_tool(tool_id):
		return false
	_active_tool = tool_id
	_update_tool_highlight()
	return true


## Путь к SVG-иконке инструмента.
func get_tool_icon_path(tool_id: String) -> String:
	return String(TOOL_ICONS.get(tool_id, ""))


## Всплывающая подсказка инструмента.
func get_tool_tip(tool_id: String) -> String:
	return String(TOOL_TIPS.get(tool_id, ""))


## Режим кисти DigJob.Mode (int) → идентификатор кнопки тулбара.
static func mode_to_tool_id(mode_value: int) -> String:
	match mode_value:
		DigJob.Mode.SMALL_CAVE:
			return TOOL_SMALL_CAVE
		DigJob.Mode.MEDIUM_CAVE:
			return TOOL_MEDIUM_CAVE
		DigJob.Mode.LARGE_CAVE:
			return TOOL_LARGE_CAVE
		_:
			return TOOL_DIG


## Кисть ли это (не «Отменить»).
func _is_brush_tool(tool_id: String) -> bool:
	return tool_id == TOOL_DIG or tool_id == TOOL_SMALL_CAVE \
		or tool_id == TOOL_MEDIUM_CAVE or tool_id == TOOL_LARGE_CAVE


## Нажатие кнопки тулбара: «Отменить» → cancel_last_pending_job; кисти →
## выбор кисти в DigZoneTool (и подсветка активной кнопки).
func _on_tool_button_pressed(tool_id: String) -> void:
	if tool_id == TOOL_CANCEL:
		var cancel_tool := _get_tool()
		if cancel_tool != null:
			cancel_tool.cancel_last_pending_job()
		return
	var tool := _get_tool()
	if tool != null:
		match tool_id:
			TOOL_DIG:
				tool.select_dig_tool()
			TOOL_SMALL_CAVE:
				tool.set_mode(DigJob.Mode.SMALL_CAVE)
			TOOL_MEDIUM_CAVE:
				tool.set_mode(DigJob.Mode.MEDIUM_CAVE)
			TOOL_LARGE_CAVE:
				tool.set_mode(DigJob.Mode.LARGE_CAVE)
		set_active_tool(tool.get_mode_tool_id())
	else:
		set_active_tool(tool_id)


## Подсветка кнопок: активная кисть — нажатое состояние и полная яркость,
## остальные кисти приглушены; «Отменить» — без изменений.
func _update_tool_highlight() -> void:
	for tool_id: String in TOOL_ORDER:
		var button := _tool_buttons.get(tool_id) as Button
		if button == null:
			continue
		if tool_id == TOOL_CANCEL:
			button.modulate = TOOL_ACTIVE_MODULATE
			continue
		var active: bool = tool_id == _active_tool
		button.button_pressed = active
		button.modulate = TOOL_ACTIVE_MODULATE if active else TOOL_INACTIVE_MODULATE


func _get_tool() -> DigZoneTool:
	if _tool != null and is_instance_valid(_tool):
		return _tool
	var world := get_parent()
	if world == null:
		return null
	_tool = world.get_node_or_null("DigZoneTool") as DigZoneTool
	return _tool


func _build_ui() -> void:
	# --- Панель подсказки (левый нижний угол) ---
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

	# --- Панель текущей кисти (над панелью подсказки) ---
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

	# --- Тулбар с иконками (левый верхний угол, вертикальный ряд) ---
	_tool_panel = PanelContainer.new()
	_tool_panel.name = "ToolPanel"
	var tool_style := StyleBoxFlat.new()
	tool_style.bg_color = BG_COLOR
	tool_style.set_corner_radius_all(6)
	tool_style.set_content_margin_all(6.0)
	_tool_panel.add_theme_stylebox_override("panel", tool_style)
	_tool_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	# Панель тулбара перехватывает клики в своей области (кнопки STOP), вне
	# панели ввод мира не затрагивается.
	_tool_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_tool_panel)

	_tool_box = VBoxContainer.new()
	_tool_box.name = "ToolButtons"
	_tool_box.add_theme_constant_override("separation", TOOL_GAP)
	_tool_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tool_panel.add_child(_tool_box)

	for tool_id: Variant in TOOL_ORDER:
		var id: String = String(tool_id)
		var button := Button.new()
		button.name = String(TOOL_BUTTON_NAMES.get(id, id))
		button.text = ""
		button.tooltip_text = String(TOOL_TIPS.get(id, ""))
		button.icon = _load_tool_icon(id)
		button.expand_icon = true
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
		button.custom_minimum_size = Vector2(TOOL_BUTTON_SIZE, TOOL_BUTTON_SIZE)
		button.focus_mode = Control.FOCUS_NONE
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		if id != TOOL_CANCEL:
			# Кисти — переключаемые кнопки (нажатое состояние = активная кисть).
			button.toggle_mode = true
		button.pressed.connect(_on_tool_button_pressed.bind(id))
		_tool_box.add_child(button)
		_tool_buttons[id] = button

	_size_panel()
	_size_mode_panel()
	_size_tool_panel()
	_update_tool_highlight()


## Загрузить SVG-иконку кнопки; при отсутствии импорта — простая заглушка-цвет.
func _load_tool_icon(tool_id: String) -> Texture2D:
	var path: String = String(TOOL_ICONS.get(tool_id, ""))
	if path != "" and ResourceLoader.exists(path):
		var res: Resource = load(path)
		if res is Texture2D:
			return res as Texture2D
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.65, 0.68, 0.75, 1.0))
	return ImageTexture.create_from_image(image)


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


## Прижать тулбар к левому верхнему углу.
func _size_tool_panel() -> void:
	if _tool_panel == null:
		return
	var min_size := _tool_panel.get_combined_minimum_size()
	_tool_panel.offset_left = PANEL_MARGIN
	_tool_panel.offset_top = PANEL_MARGIN
	_tool_panel.offset_right = PANEL_MARGIN + min_size.x
	_tool_panel.offset_bottom = PANEL_MARGIN + min_size.y
