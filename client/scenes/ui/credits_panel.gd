extends Control

## 主菜单「制作人团队」覆盖层：团队、技术、字体与素材致谢。
## ESC / 点击遮罩 / 返回按钮均可关闭，关闭后把焦点还给打开它的按钮。

signal closed

const MenuStyle = preload("res://scenes/ui/menu_style.gd")
const PANEL_SIZE := Vector2(408, 252)
const CONTENT_WIDTH := 364.0

var _dim: ColorRect
var _panel: PanelContainer
var _scroll: ScrollContainer
var _content: VBoxContainer
var _back_btn: Button
var _return_focus: Control


func _ready() -> void:
	name = "CreditsOverlay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()
	resized.connect(_center_panel)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed(&"ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func open(return_focus: Control = null) -> void:
	_return_focus = return_focus
	show()
	_center_panel()
	_scroll.scroll_vertical = 0
	_back_btn.grab_focus()


func close() -> void:
	if not visible:
		return
	AudioManager.play_sfx("ui_click", 0.82)
	hide()
	closed.emit()
	if is_instance_valid(_return_focus):
		_return_focus.grab_focus()


func is_open() -> bool:
	return visible


# ========== 1. 构建 ==========
func _build() -> void:
	_dim = ColorRect.new()
	_dim.name = "Dim"
	_dim.color = MenuStyle.COLOR_DIM_OVERLAY
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.gui_input.connect(_on_dim_gui_input)
	add_child(_dim)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.add_theme_stylebox_override(&"panel", MenuStyle.panel_style())
	_panel.custom_minimum_size = PANEL_SIZE
	_panel.size = PANEL_SIZE
	add_child(_panel)
	_center_panel()

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override(&"separation", 7)
	_panel.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override(&"separation", 6)
	column.add_child(header)
	var title := MenuStyle.make_label("制作人团队", MenuStyle.FONT_HEADING, MenuStyle.COLOR_GOLD_BRIGHT)
	title.name = "CreditsTitle"
	header.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	var eyebrow := MenuStyle.make_label("CREDITS · v2.0", MenuStyle.FONT_SMALL, MenuStyle.COLOR_DIM, false)
	eyebrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(eyebrow)

	column.add_child(MenuStyle.make_divider())

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	column.add_child(_scroll)

	_content = VBoxContainer.new()
	_content.name = "CreditsContent"
	_content.custom_minimum_size.x = CONTENT_WIDTH
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override(&"separation", 2)
	_scroll.add_child(_content)

	_add_lead("Lumina's Workshop 制作组", 10, MenuStyle.COLOR_GOLD_BRIGHT)
	_add_body("制作人：Lancang-hzau · douer_lucky", 7, MenuStyle.COLOR_IVORY)
	_add_body("设计 · 程序 · 美术 · 测试：制作组共同完成", 7, MenuStyle.COLOR_MUTED)
	_add_gap(4)
	_add_section("技术支持")
	_add_body("Godot 4.8 · Python 3.12 · Flask · fastembed（BAAI/bge-small-zh-v1.5）", 7)
	_add_body("在线灯灵：DeepSeek Chat Completions", 7)
	_add_gap(2)
	_add_section("字体与素材")
	_add_body("字体：Fusion Pixel 12px（TakWolf）· SIL Open Font License 1.1", 7)
	_add_body("音乐：Indie Meditations（YannZ / Yanni Ziangos）· CC BY 4.0", 7)
	_add_body("音效：80 CC0 RPG SFX（rubberduck）与 Bottle & Drink（qubodup）· CC0", 7)
	_add_body("美术：项目自绘与 Codex ImageGen 生成；完整授权清单见仓库 docs/CREDITS.md", 7)
	_add_gap(2)
	_add_section("特别感谢")
	_add_body("课程指导老师，以及所有参与试玩与反馈的朋友。", 7)
	_add_gap(4)
	_add_body("The Prompt Game · 课程版 2.0 · 2026", 6, MenuStyle.COLOR_DIM, false)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override(&"separation", 8)
	column.add_child(footer)
	var footer_hint := MenuStyle.make_label("Lumina's Workshop", MenuStyle.FONT_SMALL, MenuStyle.COLOR_DIM, false)
	footer_hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(footer_hint)
	var footer_spacer := Control.new()
	footer_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_spacer)
	_back_btn = MenuStyle.make_button("返回", "primary", MenuStyle.FONT_SMALL + 1, Vector2(72, 22))
	_back_btn.name = "BackButton"
	_back_btn.pressed.connect(close)
	footer.add_child(_back_btn)


func _add_lead(text: String, font_size: int, color: Color) -> void:
	var label := _add_body(text, font_size, color)
	label.add_theme_color_override(&"font_shadow_color", Color(0.0, 0.0, 0.0, 0.7))


func _add_section(text: String) -> void:
	var label := MenuStyle.make_label(text, MenuStyle.FONT_SMALL, MenuStyle.COLOR_GOLD, false)
	_content.add_child(label)


func _add_body(text: String, font_size: int, color: Color = MenuStyle.COLOR_IVORY, shadow: bool = false) -> Label:
	var label := MenuStyle.make_label(text, font_size, color, shadow)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = CONTENT_WIDTH
	_content.add_child(label)
	return label


func _add_gap(height: float) -> void:
	var gap := Control.new()
	gap.custom_minimum_size.y = height
	_content.add_child(gap)


func _center_panel() -> void:
	if _panel == null:
		return
	_panel.position = ((size - PANEL_SIZE) * 0.5).floor()


# ========== 2. 交互 ==========
func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT:
			close()
			accept_event()
