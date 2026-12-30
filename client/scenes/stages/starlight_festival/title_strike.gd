extends Control

## 在终局标题「The Prompt Game」上给 “Prompt” 画一条划线。
## 背景：Godot 4.8 默认字体不渲染 RichTextLabel 的 [s] 删除线（实测 [s] 只影响解析文本、不画线），
## 所以 OldTitle 仍保留 `[s]Prompt[/s]` 语义文本，另由本控件用字体度量画出可见的划线并做从左到右的划除动画。

var progress := 0.0: set = _set_progress
var color := Color("#ffb08f")
var line_width := 1.7

var _label: RichTextLabel


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label = get_parent() as RichTextLabel
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)
	visibility_changed.connect(queue_redraw)


func _set_progress(value: float) -> void:
	progress = clampf(value, 0.0, 1.0)
	queue_redraw()


func _draw() -> void:
	if progress <= 0.0 or _label == null or not _label.is_inside_tree():
		return
	var font := _label.get_theme_font("normal_font")
	var font_size := _label.get_theme_font_size("normal_font")
	if font == null or font_size <= 0:
		return
	var full_width := font.get_string_size("The Prompt Game", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var prefix_width := font.get_string_size("The ", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var word_width := font.get_string_size("Prompt", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if full_width <= 0.0 or word_width <= 0.0:
		return
	var left := (size.x - full_width) * 0.5 + prefix_width
	var y := size.y * 0.54
	var x0 := left - 1.5
	var x1 := left + word_width + 1.5
	var current := lerpf(x0, x1, progress)
	if current > x0:
		draw_line(Vector2(x0, y), Vector2(current, y), color, maxf(1.2, line_width), true)
