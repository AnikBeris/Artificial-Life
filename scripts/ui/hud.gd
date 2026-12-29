class_name GameHUD
extends CanvasLayer
## HUD прототипа Artificial Life: заголовок, список управления и подсказки.
##
## Самодостаточная сцена (res://scenes/ui/hud.tscn): корень — CanvasLayer
## со скриптом; все элементы интерфейса создаются кодом в _ready, поэтому
## сцену можно инстанцировать в любую другую сцену без внешних зависимостей.
##
## Публичное API:
##   - set_hint(text) — заменить текст подсказки (нижняя строка панели);
##   - get_hint() — текущий текст подсказки;
##   - сигнал hint_changed(text) — издан при смене текста подсказки.

## Заголовок прототипа.
const TITLE := "Artificial Life — прототип v0.6.x"
## Текст списка управления (многострочный).
const CONTROLS_TEXT := """Управление:
ЛКМ по гному — выбрать гнома
WASD — движение выбранного гнома
Колесо мыши — зум камеры
Средняя кнопка мыши — панорамирование камеры
ЛКМ по грунту — пометить зону копания (копание подключается)
Esc — снять выбор и пометку"""
## Подпись о текущем состоянии прототипа (начальный текст подсказки).
const DEFAULT_HINT := "Подсказка: гномы в стартовой комнате; управление — ниже"
## Отступ панели от края экрана, пиксели.
const PANEL_MARGIN := 12.0
## Минимальная ширина панели, пиксели (расчёт под окно 1280×720).
const PANEL_MIN_WIDTH := 430.0

## Сигнал: текст подсказки изменён (для будущих подключений игровых подсказок).
signal hint_changed(text: String)

# Панель подсказок (создаётся в _ready).
var _panel: PanelContainer
# Label списка управления.
var _controls_label: Label
# Label подсказки (нижняя строка панели).
var _hint_label: Label


func _ready() -> void:
	_build_ui()


## Собрать интерфейс: панель с заголовком, списком управления и подсказкой.
func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "HintPanel"
	# Полупрозрачный тёмный фон — текст читается на любом фоне сцены.
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.08, 0.1, 0.65)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(14.0)
	_panel.add_theme_stylebox_override("panel", style)
	# Якорь — левый нижний угол: список управления не перекрывает центр
	# кадра (окно 1280×720). Якоря задаются методом (свойство anchors_preset
	# в runtime якоря не меняет).
	_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	add_child(_panel)

	var box := VBoxContainer.new()
	box.name = "Box"
	box.add_theme_constant_override("separation", 6)
	_panel.add_child(box)

	var title := Label.new()
	title.name = "TitleLabel"
	title.text = TITLE
	title.add_theme_font_size_override("font_size", 20)
	box.add_child(title)

	_controls_label = Label.new()
	_controls_label.name = "ControlsLabel"
	_controls_label.text = CONTROLS_TEXT
	_controls_label.add_theme_font_size_override("font_size", 14)
	box.add_child(_controls_label)

	_hint_label = Label.new()
	_hint_label.name = "HintLabel"
	_hint_label.text = DEFAULT_HINT
	_hint_label.add_theme_font_size_override("font_size", 12)
	_hint_label.modulate = Color(0.75, 0.75, 0.78)
	box.add_child(_hint_label)

	_size_panel()


## Подобрать размер панели под минимальный размер содержимого + отступы.
func _size_panel() -> void:
	var min_size := _panel.get_combined_minimum_size()
	var width := maxf(min_size.x, PANEL_MIN_WIDTH)
	_panel.offset_left = PANEL_MARGIN
	_panel.offset_right = PANEL_MARGIN + width
	_panel.offset_bottom = -PANEL_MARGIN
	_panel.offset_top = -PANEL_MARGIN - min_size.y


## Заменить текст подсказки (нижняя строка панели).
## Пустой текст скрывает строку подсказки.
func set_hint(text: String) -> void:
	if _hint_label == null:
		return
	_hint_label.text = text
	_hint_label.visible = not text.is_empty()
	hint_changed.emit(text)


## Текущий текст подсказки (пустая строка, если панель ещё не построена).
func get_hint() -> String:
	if _hint_label == null:
		return ""
	return _hint_label.text