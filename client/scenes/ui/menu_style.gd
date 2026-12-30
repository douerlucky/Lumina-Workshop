extends RefCounted

## 主菜单 / 设置 / 制作人面板共用的配色、字体与样式（静态工具）。
## 与关卡内面板保持同一套「深色半透明玻璃 + 暖金描边」语言，配合像素字体。

const COLOR_GOLD := Color("#f2c879")
const COLOR_GOLD_BRIGHT := Color("#ffe9b3")
const COLOR_GOLD_DEEP := Color("#c9954a")
const COLOR_IVORY := Color("#f6f2e6")
const COLOR_MUTED := Color("#a9b6d2")
const COLOR_DIM := Color("#7d8aa8")
const COLOR_SKY := Color("#a9c8ff")
const COLOR_MINT := Color("#9fe8c4")
const COLOR_CORAL := Color("#ff9f8a")
const COLOR_AMBER := Color("#ffd58a")
const COLOR_INK := Color("#1b1820")
const COLOR_PANEL := Color(0.035, 0.055, 0.105, 0.95)
const COLOR_DIM_OVERLAY := Color(0.015, 0.025, 0.06, 0.74)

const FONT_TITLE := 27
const FONT_HEADING := 14
const FONT_SUBHEADING := 10
const FONT_BUTTON := 9
const FONT_BODY := 7
const FONT_SMALL := 6
const FONT_TINY := 5


# ========== 1. 样式盒 ==========
static func _box(
	background: Color,
	border: Color,
	border_width: int = 1,
	radius: int = 5,
	margin_h: float = 8.0,
	margin_v: float = 4.0
) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.border_width_left = border_width
	style.border_width_top = border_width
	style.border_width_right = border_width
	style.border_width_bottom = border_width
	style.corner_radius_top_left = radius
	style.corner_radius_top_right = radius
	style.corner_radius_bottom_left = radius
	style.corner_radius_bottom_right = radius
	style.content_margin_left = margin_h
	style.content_margin_right = margin_h
	style.content_margin_top = margin_v
	style.content_margin_bottom = margin_v
	style.anti_aliasing = false
	return style


static func panel_style() -> StyleBoxFlat:
	var style := _box(COLOR_PANEL, Color(0.95, 0.78, 0.47, 0.55), 1, 6, 14.0, 11.0)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.5)
	style.shadow_size = 10
	style.shadow_offset = Vector2(0, 3)
	return style


static func overlay_style() -> StyleBoxFlat:
	var style := _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), 0, 0, 0.0, 0.0)
	return style


static func divider_style() -> StyleBoxFlat:
	return _box(Color(0.95, 0.78, 0.47, 0.32), Color(0.0, 0.0, 0.0, 0.0), 0, 0, 0.0, 0.0)


static func _button_box(kind: String, state: String) -> StyleBoxFlat:
	var primary := kind == "primary"
	var ghost := kind == "ghost"
	if primary:
		match state:
			"hover":
				return _box(Color("#ffe2a2"), COLOR_GOLD_BRIGHT, 1, 5, 10.0, 5.0)
			"pressed":
				return _box(Color("#d9aa5c"), COLOR_GOLD_DEEP, 1, 5, 10.0, 5.0)
			"focus":
				return _box(Color(0.0, 0.0, 0.0, 0.0), COLOR_GOLD_BRIGHT, 2, 5, 10.0, 5.0)
			"disabled":
				return _box(Color(0.30, 0.32, 0.40, 0.85), Color(1.0, 1.0, 1.0, 0.08), 1, 5, 10.0, 5.0)
			_:
				return _box(Color("#f2c879"), Color("#ffe9b3"), 1, 5, 10.0, 5.0)
	if ghost:
		match state:
			"hover":
				return _box(Color(1.0, 1.0, 1.0, 0.07), Color(1.0, 1.0, 1.0, 0.14), 1, 4, 7.0, 3.0)
			"pressed":
				return _box(Color(1.0, 1.0, 1.0, 0.12), Color(1.0, 1.0, 1.0, 0.18), 1, 4, 7.0, 3.0)
			"focus":
				return _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.95, 0.78, 0.47, 0.8), 1, 4, 7.0, 3.0)
			"disabled":
				return _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), 0, 4, 7.0, 3.0)
			_:
				return _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), 0, 4, 7.0, 3.0)
	# secondary（默认）
	match state:
		"hover":
			return _box(Color(0.12, 0.18, 0.31, 0.96), Color(0.95, 0.78, 0.47, 0.72), 1, 5, 10.0, 5.0)
		"pressed":
			return _box(Color(0.09, 0.13, 0.23, 0.96), Color(0.95, 0.78, 0.47, 0.55), 1, 5, 10.0, 5.0)
		"focus":
			return _box(Color(0.0, 0.0, 0.0, 0.0), COLOR_GOLD_BRIGHT, 2, 5, 10.0, 5.0)
		"disabled":
			return _box(Color(0.06, 0.08, 0.13, 0.62), Color(1.0, 1.0, 1.0, 0.06), 1, 5, 10.0, 5.0)
		_:
			return _box(Color(0.055, 0.082, 0.145, 0.88), Color(1.0, 1.0, 1.0, 0.16), 1, 5, 10.0, 5.0)


# ========== 2. 控件工厂 ==========
## kind: primary / secondary / ghost；返回已套好主题的 Button。
static func make_button(
	text: String,
	kind: String = "secondary",
	font_size: int = FONT_BUTTON,
	min_size: Vector2 = Vector2.ZERO
) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_size_override(&"font_size", font_size)
	style_button(button, kind)
	if min_size != Vector2.ZERO:
		button.custom_minimum_size = min_size
	return button


## 给已有 Button 套用主菜单样式（按钮/设置项/状态条通用）。
static func style_button(button: Button, kind: String = "secondary") -> void:
	button.add_theme_stylebox_override(&"normal", _button_box(kind, "normal"))
	button.add_theme_stylebox_override(&"hover", _button_box(kind, "hover"))
	button.add_theme_stylebox_override(&"pressed", _button_box(kind, "pressed"))
	button.add_theme_stylebox_override(&"focus", _button_box(kind, "focus"))
	button.add_theme_stylebox_override(&"disabled", _button_box(kind, "disabled"))

	var normal_color := COLOR_IVORY
	var hover_color := COLOR_GOLD_BRIGHT
	var pressed_color := COLOR_GOLD
	var disabled_color := COLOR_DIM
	if kind == "primary":
		normal_color = COLOR_INK
		hover_color = COLOR_INK
		pressed_color = COLOR_INK
		disabled_color = Color("#bbbfcc")
	elif kind == "ghost":
		normal_color = COLOR_MUTED
		hover_color = COLOR_IVORY
		pressed_color = COLOR_GOLD_BRIGHT
		disabled_color = Color(0.55, 0.6, 0.7, 0.55)
	button.add_theme_color_override(&"font_color", normal_color)
	button.add_theme_color_override(&"font_hover_color", hover_color)
	button.add_theme_color_override(&"font_focus_color", hover_color)
	button.add_theme_color_override(&"font_pressed_color", pressed_color)
	button.add_theme_color_override(&"font_hover_pressed_color", pressed_color)
	button.add_theme_color_override(&"font_disabled_color", disabled_color)


static func make_label(
	text: String,
	font_size: int,
	color: Color = COLOR_IVORY,
	shadow: bool = true
) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override(&"font_size", font_size)
	label.add_theme_color_override(&"font_color", color)
	if shadow:
		label.add_theme_color_override(&"font_shadow_color", Color(0.0, 0.0, 0.0, 0.78))
		label.add_theme_constant_override(&"shadow_offset_x", 1)
		label.add_theme_constant_override(&"shadow_offset_y", 1)
	return label


static func make_divider(color: Color = Color(0.95, 0.78, 0.47, 0.32)) -> ColorRect:
	var line := ColorRect.new()
	line.color = color
	line.custom_minimum_size = Vector2(0, 1)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line
