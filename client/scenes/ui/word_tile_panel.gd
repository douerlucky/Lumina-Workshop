extends PanelContainer

signal instruction_submitted(instruction: String)
signal summon_changed(active: bool)
signal panel_closed

@onready var guide_label: Label = %Guide
@onready var selected_flow: HFlowContainer = %SelectedFlow
@onready var pool_flow: HFlowContainer = %PoolFlow
@onready var submit_btn: Button = %Submit
@onready var result_label: Label = %Result
@onready var results: ScrollContainer = $Margin/VBox/Results
var service := preload("res://scenes/ui/service_button.gd").new()
var _anchor := Vector2.ZERO
var _retry := false
var _tile_styles: Dictionary = {}
var _chip_styles: Dictionary = {}



func _ready() -> void:
	hide()
	_build_tile_styles()
	_configure_scrollbar()
	submit_btn.pressed.connect(_on_submit_pressed)
	submit_btn.get_parent().add_child(service)
	submit_btn.get_parent().move_child(service, submit_btn.get_index())
	service.state_changed.connect(_layout_panel)
	service.reconnected.connect(func(): show_result("已连上灯灵，可以施法了。"))
	result_label.minimum_size_changed.connect(_layout_panel)
	resized.connect(_place_panel)
	_clear_feedback()
	# 模态互斥：登记到 TaskBook（自动加入 modal_ui group，可见性变化即时同步）。
	TaskBook.register_modal(self)


func _make_box(bg: Color, border: Color, pad_h: float, pad_v: float, radius: int = 4) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = pad_h
	style.content_margin_right = pad_h
	style.content_margin_top = pad_v
	style.content_margin_bottom = pad_v
	style.anti_aliasing = false
	return style


func _build_tile_styles() -> void:
	_tile_styles = {
		"normal": _make_box(Color(0.11, 0.15, 0.24, 0.92), Color(0.76, 0.84, 0.96, 0.26), 4.0, 2.0),
		"hover": _make_box(Color(0.17, 0.24, 0.38, 0.98), Color(0.95, 0.78, 0.47, 0.78), 4.0, 2.0),
		"pressed": _make_box(Color(0.12, 0.17, 0.29, 0.98), Color(0.99, 0.88, 0.64, 0.9), 4.0, 2.0),
		"disabled": _make_box(Color(0.06, 0.08, 0.13, 0.45), Color(1.0, 1.0, 1.0, 0.07), 4.0, 2.0),
	}
	_chip_styles = {
		"normal": _make_box(Color(0.95, 0.78, 0.47, 0.2), Color(0.99, 0.86, 0.58, 0.68), 4.0, 1.0),
		"hover": _make_box(Color(0.95, 0.78, 0.47, 0.34), Color(1.0, 0.91, 0.7, 0.92), 4.0, 1.0),
		"pressed": _make_box(Color(0.85, 0.66, 0.36, 0.38), Color(0.95, 0.78, 0.47, 0.9), 4.0, 1.0),
	}


func _style_pool_tile(btn: Button) -> void:
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_size_override(&"font_size", 6)
	btn.add_theme_color_override(&"font_color", Color(0.95, 0.96, 0.98, 1.0))
	btn.add_theme_color_override(&"font_hover_color", Color(1.0, 0.92, 0.72, 1.0))
	btn.add_theme_color_override(&"font_pressed_color", Color(0.95, 0.78, 0.47, 1.0))
	btn.add_theme_color_override(&"font_disabled_color", Color(0.55, 0.62, 0.72, 0.42))
	for state_name: String in _tile_styles:
		btn.add_theme_stylebox_override(StringName(state_name), _tile_styles[state_name])


func _style_selected_chip(chip: Button) -> void:
	chip.focus_mode = Control.FOCUS_NONE
	chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	chip.add_theme_font_size_override(&"font_size", 6)
	chip.add_theme_color_override(&"font_color", Color(1.0, 0.95, 0.84, 1.0))
	chip.add_theme_color_override(&"font_hover_color", Color(1.0, 0.84, 0.72, 1.0))
	chip.add_theme_color_override(&"font_pressed_color", Color(1.0, 0.78, 0.55, 1.0))
	for state_name: String in _chip_styles:
		chip.add_theme_stylebox_override(StringName(state_name), _chip_styles[state_name])


func _configure_scrollbar() -> void:
	var bar := results.get_v_scroll_bar()
	bar.custom_minimum_size.x = 4.0
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.05)
	track.set_corner_radius_all(2)
	bar.add_theme_stylebox_override(&"scroll", track)
	var grabber := StyleBoxFlat.new()
	grabber.bg_color = Color(0.95, 0.78, 0.47, 0.42)
	grabber.set_corner_radius_all(2)
	bar.add_theme_stylebox_override(&"grabber", grabber)
	var hover := grabber.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.95, 0.78, 0.47, 0.72)
	bar.add_theme_stylebox_override(&"grabber_highlight", hover)
	bar.add_theme_stylebox_override(&"grabber_pressed", hover)


# 设置指引文字 生成下面候选字牌池（支持单字和整块拼音牌，自动去重并洗牌）
func setup(guide_text: String, tile_items: Array[String]) -> void:
	guide_label.text = guide_text
	clear_selected()
	_clear_feedback()

	# 拿到 PoolFlow 下面当前所有的子节点列表
	for child in pool_flow.get_children():
		child.queue_free()

	# 1. 去重后收集进数组
	var tiles: Array[String] = []
	for raw_item in tile_items:
		var item: String = raw_item.strip_edges()
		if not item.is_empty() and item not in tiles:
			tiles.append(item)

	# 2. 原地洗牌打乱！
	tiles.shuffle()

	# 3. 按打乱后的顺序生成按钮（多字符拼音牌自适应宽度）
	for item in tiles:
		var btn := Button.new()
		btn.text = item
		btn.custom_minimum_size = Vector2(16, 15) if item.length() == 1 else Vector2(0, 15)
		btn.pressed.connect(_add_selected_char.bind(item, btn))
		_style_pool_tile(btn)
		pool_flow.add_child(btn)

# 2. 点下面字牌 -> 锁住原字牌，并在上面 SelectedFlow 生成一个“点自己就退回”的字牌
func _add_selected_char(ch: String, source_btn: Button) -> void:
	AudioManager.play_sfx("ui_click")
	source_btn.disabled = true
	var chip := Button.new()
	chip.text = ch + " ×"
	_style_selected_chip(chip)
	chip.set_meta("char", ch)           # 偷偷把纯单字存进 meta，提交时拼句子用
	chip.pressed.connect(func() -> void:
		AudioManager.play_sfx("ui_click", 0.82)
		if is_instance_valid(source_btn):
			source_btn.disabled = false
		chip.queue_free()
		reset_size.call_deferred()
	)
	selected_flow.add_child(chip)
	_clear_feedback()
	reset_size.call_deferred()


func clear_selected() -> void:
	for child in selected_flow.get_children():
		child.queue_free()
	for child in pool_flow.get_children():
		if child is Button:
			child.disabled = false


# 3. 拼出当前句子并发给关卡 / 后端
func _on_submit_pressed() -> void:
	AudioManager.play_sfx("spell_cast")
	var sentence: String = ""
	for chip in selected_flow.get_children():
		if not chip.is_queued_for_deletion():
			sentence += str(chip.get_meta("char"))
	instruction_submitted.emit(sentence)


# 4. 显示后端切词结果 & 开关面板
func show_result(text: String, is_warning: bool = false) -> void:
	if is_warning:
		AudioManager.play_sfx("warn")
	_retry = false
	if not submit_btn.disabled:
		submit_btn.text = "施法"
	var color := Color(1.0, 0.78, 0.55) if is_warning else Color(0.77, 0.91, 0.88)
	result_label.add_theme_color_override(&"font_color", color)
	result_label.text = text
	result_label.show()
	results.show()
	results.scroll_vertical = 0
	_layout_panel.call_deferred()


func show_disconnected() -> void:
	service.show_disconnected()
	show_result("还没连上灯灵。字牌已保留，连接后再试。", true)
	_retry = true
	submit_btn.text = "重试施法"


func _clear_feedback() -> void:
	_retry = false
	result_label.text = ""
	result_label.hide()
	results.hide()
	if not submit_btn.disabled:
		submit_btn.text = "施法"


func _layout_panel() -> void:
	if not visible:
		return
	results.custom_minimum_size.y = clampf(result_label.get_minimum_size().y, 12, 64)
	reset_size()
	_place_panel()


func _place_panel() -> void:
	var vp := get_viewport_rect().size
	# 字牌换行时只调整高度，避开玩家、码头和北门。
	var x := _anchor.x - size.x - 30
	if x < 8:
		x = _anchor.x + 30
	position = Vector2(clampf(x, 8, vp.x - size.x - 8),
			clampf(_anchor.y - 174, 8, vp.y - size.y - 8))

# 弹窗开关 展示后端切词结果
func open_near(anchor_screen_pos: Vector2) -> void:
	AudioManager.play_sfx("spell_cast", 1.05, -8.0)
	_anchor = anchor_screen_pos
	_clear_feedback()
	show()
	_layout_panel()
	# 首次显示后字牌才按实际宽度换行，重新收紧面板，避免顶部字牌被裁掉。
	_layout_panel.call_deferred()
	summon_changed.emit(true)


func close() -> void:
	if not visible:
		return
	summon_changed.emit(false)
	AudioManager.play_sfx("ui_click", 0.82)
	hide()
	panel_closed.emit()
	
func set_submitting(busy: bool) -> void:
	submit_btn.disabled = busy
	submit_btn.text = "施法中…" if busy else ("重试施法" if _retry else "施法")
