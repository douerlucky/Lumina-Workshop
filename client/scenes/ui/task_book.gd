extends Control

## 魔女手账的纯视图层：由 Autoload res://scripts/task_book.gd 驱动。
## 只负责渲染状态、滚动与轻提示动画，不持有任何存档数据。

signal close_requested

const COLOR_GROUP_CURRENT := Color(0.99, 0.86, 0.60, 1.0)
const COLOR_GROUP_PAST := Color(0.74, 0.82, 0.90, 0.92)
const COLOR_GROUP_COUNT := Color(0.68, 0.76, 0.84, 0.62)
const COLOR_CLUE_TITLE := Color(0.97, 0.94, 0.86, 0.98)
const COLOR_CLUE_BODY := Color(0.86, 0.92, 0.96, 0.92)
const COLOR_MUTED := Color(0.72, 0.80, 0.88, 0.70)
const COLOR_GOLD_DARK := Color(0.14, 0.10, 0.04, 1.0)
const COLOR_BADGE_TEXT := Color(0.82, 0.88, 0.94, 0.92)
const EMPTY_CLUES_TEXT := "还没有归档线索。按 Space 阅读石碑、配方、公告或卷页，会自动收进手账。"
const EMPTY_ALL_TEXT := "还没有归档线索。踏上旅程后，读过的石碑与线索会自动收进手账。"

@export var clue_card_style: StyleBoxFlat
@export var clue_card_current_style: StyleBoxFlat
@export var new_badge_style: StyleBoxFlat
@export var group_badge_style: StyleBoxFlat
@export var group_badge_current_style: StyleBoxFlat

@onready var book: Control = $Book
@onready var backdrop: ColorRect = $Book/Backdrop
@onready var panel: PanelContainer = $Book/Panel
@onready var close_button: Button = %CloseButton
@onready var stage_meta: Label = %StageMeta
@onready var stage_title: Label = %StageTitle
@onready var objective_label: Label = %Objective
@onready var scroll: ScrollContainer = %Scroll
@onready var clues_box: VBoxContainer = %Clues
@onready var count_label: Label = %CountLabel
@onready var pill: PanelContainer = $Pill
@onready var pill_badge: PanelContainer = %PillBadge
@onready var pill_badge_label: Label = %PillBadgeLabel
@onready var toast: PanelContainer = $Toast
@onready var toast_label: Label = %ToastLabel

var _data: Dictionary = {}
var _open: bool = false
var _book_tween: Tween
var _toast_tween: Tween
var _toast_top_right := false
var _pill_tween: Tween
var _pill_pulse: Tween
var _pill_target_visible: bool = true
var _current_group_header: Control


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	book.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	book.hide()
	toast.hide()
	pill_badge.hide()
	backdrop.gui_input.connect(_on_backdrop_gui_input)
	close_button.pressed.connect(func() -> void: close_requested.emit())
	panel.resized.connect(func() -> void: panel.pivot_offset = panel.size * 0.5)
	resized.connect(_layout_floating)
	_configure_scrollbar()
	_layout_floating.call_deferred()


# ========== 1. 由 TaskBook 调用的视图接口 ==========
func open_book(data: Dictionary) -> void:
	AudioManager.play_sfx("book_page")
	_data = data
	_open = true
	cancel_toast()
	if _book_tween and _book_tween.is_valid():
		_book_tween.kill()
	_rebuild()
	book.show()
	book.modulate.a = 0.0
	panel.pivot_offset = panel.size * 0.5
	panel.scale = Vector2(0.965, 0.965)
	_book_tween = create_tween().set_parallel(true)
	_book_tween.tween_property(book, "modulate:a", 1.0, 0.16)
	_book_tween.tween_property(panel, "scale", Vector2.ONE, 0.22)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_scroll_to_current.call_deferred()


func close_book() -> void:
	if not _open:
		return
	AudioManager.play_sfx("book_page", 0.86)
	_open = false
	cancel_toast()
	if _book_tween and _book_tween.is_valid():
		_book_tween.kill()
	_book_tween = create_tween().set_parallel(true)
	_book_tween.tween_property(book, "modulate:a", 0.0, 0.12)
	_book_tween.tween_property(panel, "scale", Vector2(0.98, 0.98), 0.12)
	_book_tween.chain().tween_callback(func() -> void:
		book.hide()
		book.modulate.a = 1.0
		panel.scale = Vector2.ONE
	)


func close_book_immediate() -> void:
	_open = false
	cancel_toast()
	if _book_tween and _book_tween.is_valid():
		_book_tween.kill()
	book.hide()
	book.modulate.a = 1.0
	panel.scale = Vector2.ONE


## 手账未打开时只同步角标；打开时保留滚动位置并即时刷新内容。
func update_state(data: Dictionary) -> void:
	_data = data
	if not _open:
		_update_pill_badge(int(data.get("unread", 0)))
		return
	var saved_scroll := scroll.scroll_vertical
	_rebuild()
	_restore_scroll.call_deferred(saved_scroll)


func set_pill(show_pill: bool, unread: int) -> void:
	_pill_target_visible = show_pill
	_update_pill_badge(unread)
	if _pill_tween and _pill_tween.is_valid():
		_pill_tween.kill()
	if show_pill:
		if not pill.visible:
			pill.show()
			pill.modulate.a = 0.0
		_layout_floating.call_deferred()
		_pill_tween = create_tween()
		_pill_tween.tween_property(pill, "modulate:a", 1.0, 0.16)
	else:
		pill.hide()


func show_toast(text: String, top_right: bool = false) -> void:
	_toast_top_right = top_right
	AudioManager.play_sfx("toast", 1.0, -10.0)
	toast_label.text = text
	if _toast_tween and _toast_tween.is_valid():
		_toast_tween.kill()
	toast.show()
	toast.modulate.a = 0.0
	_layout_floating()
	_layout_floating.call_deferred()
	_toast_tween = create_tween()
	_toast_tween.tween_property(toast, "modulate:a", 1.0, 0.16)
	_toast_tween.tween_interval(1.7)
	_toast_tween.tween_property(toast, "modulate:a", 0.0, 0.3)
	_toast_tween.tween_callback(func() -> void: toast.hide())


func cancel_toast() -> void:
	if _toast_tween and _toast_tween.is_valid():
		_toast_tween.kill()
	toast.hide()
	toast.modulate.a = 0.0


func pulse_badge() -> void:
	if not pill.visible or not pill_badge.visible:
		return
	if _pill_pulse and _pill_pulse.is_valid():
		_pill_pulse.kill()
	pill_badge.pivot_offset = pill_badge.size * 0.5
	pill_badge.scale = Vector2.ONE
	_pill_pulse = create_tween()
	_pill_pulse.tween_property(pill_badge, "scale", Vector2(1.5, 1.5), 0.12)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_pill_pulse.tween_property(pill_badge, "scale", Vector2.ONE, 0.24)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


# ========== 2. 键盘滚动（鼠标滚轮/拖动滚动条由 ScrollContainer 处理） ==========
func scroll_by(amount: float) -> void:
	scroll.scroll_vertical = maxi(0, scroll.scroll_vertical + roundi(amount))


func scroll_page(direction: int) -> void:
	scroll_by(direction * maxf(scroll.size.y * 0.82, 24.0))


func scroll_home() -> void:
	scroll.scroll_vertical = 0


func scroll_end() -> void:
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)


# ========== 3. 渲染 ==========
func _rebuild() -> void:
	var stages: Array = _data.get("stages", [])
	var current: Dictionary = {}
	for stage: Dictionary in stages:
		if bool(stage.get("current", false)):
			current = stage
			break
	if current.is_empty():
		stage_meta.text = "尚无关卡记录"
		stage_title.text = "魔女手账"
		objective_label.text = "踏上旅程后，当前关卡目标会显示在这里。"
	else:
		stage_meta.text = "第 %d 站 · 当前目标" % int(current.get("index", 1))
		stage_title.text = str(current.get("title", ""))
		var objective := str(current.get("objective", ""))
		objective_label.text = objective if not objective.is_empty() else "暂无目标说明。"
	_rebuild_clues(stages)
	var total := _count_clues(stages)
	if total > 0:
		count_label.text = "已归档 %d 条线索" % total
	else:
		count_label.text = "尚未归档线索"
	_update_pill_badge(int(_data.get("unread", 0)))
	_layout_floating.call_deferred()


func _rebuild_clues(stages: Array) -> void:
	for child in clues_box.get_children():
		clues_box.remove_child(child)
		child.queue_free()
	_current_group_header = null
	if stages.is_empty():
		clues_box.add_child(_make_empty_hint(EMPTY_ALL_TEXT))
		return
	var added_group := false
	for stage: Dictionary in stages:
		var clues: Array = stage.get("clues", [])
		var is_current := bool(stage.get("current", false))
		if clues.is_empty() and not is_current:
			continue
		if added_group:
			var gap := Control.new()
			gap.custom_minimum_size = Vector2(0, 3)
			gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
			clues_box.add_child(gap)
		added_group = true
		var header := _make_group_header(stage, clues.size())
		clues_box.add_child(header)
		if is_current:
			_current_group_header = header
		if clues.is_empty():
			clues_box.add_child(_make_empty_hint(EMPTY_CLUES_TEXT))
			continue
		for clue: Dictionary in clues:
			clues_box.add_child(_make_clue_card(clue, is_current))
	if not added_group:
		clues_box.add_child(_make_empty_hint(EMPTY_ALL_TEXT))


func _make_group_header(stage: Dictionary, clue_count: int) -> HBoxContainer:
	var is_current := bool(stage.get("current", false))
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override(&"separation", 4)

	var badge := PanelContainer.new()
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	badge.add_theme_stylebox_override(
		&"panel", group_badge_current_style if is_current else group_badge_style
	)
	var badge_label := Label.new()
	badge_label.text = str(int(stage.get("index", 1)))
	badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge_label.add_theme_font_size_override(&"font_size", 6)
	badge_label.add_theme_color_override(
		&"font_color", COLOR_GOLD_DARK if is_current else COLOR_BADGE_TEXT
	)
	badge.add_child(badge_label)
	row.add_child(badge)

	var title := Label.new()
	title.text = str(stage.get("title", ""))
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.add_theme_font_size_override(&"font_size", 8)
	title.add_theme_color_override(
		&"font_color", COLOR_GROUP_CURRENT if is_current else COLOR_GROUP_PAST
	)
	row.add_child(title)

	if is_current:
		var tag := Label.new()
		tag.text = "当前"
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		tag.add_theme_font_size_override(&"font_size", 6)
		tag.add_theme_color_override(&"font_color", Color(0.99, 0.86, 0.60, 0.85))
		row.add_child(tag)

	var count := Label.new()
	count.text = "暂无" if clue_count == 0 else "%d 条" % clue_count
	count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	count.add_theme_font_size_override(&"font_size", 6)
	count.add_theme_color_override(&"font_color", COLOR_GROUP_COUNT)
	row.add_child(count)
	return row


func _make_clue_card(clue: Dictionary, is_current: bool) -> PanelContainer:
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override(
		&"panel", clue_card_current_style if is_current else clue_card_style
	)

	var content := VBoxContainer.new()
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override(&"separation", 1)
	card.add_child(content)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override(&"separation", 4)
	content.add_child(head)

	var title := Label.new()
	title.text = str(clue.get("title", "线索"))
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.add_theme_font_size_override(&"font_size", 8)
	title.add_theme_color_override(&"font_color", COLOR_CLUE_TITLE)
	head.add_child(title)

	if bool(clue.get("is_new", false)):
		var badge := PanelContainer.new()
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		badge.add_theme_stylebox_override(&"panel", new_badge_style)
		var badge_label := Label.new()
		badge_label.text = "新"
		badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge_label.add_theme_font_size_override(&"font_size", 6)
		badge_label.add_theme_color_override(&"font_color", COLOR_GOLD_DARK)
		badge.add_child(badge_label)
		head.add_child(badge)

	var body := Label.new()
	body.text = str(clue.get("body", ""))
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_size_override(&"font_size", 7)
	body.add_theme_color_override(&"font_color", COLOR_CLUE_BODY)
	body.add_theme_constant_override(&"line_spacing", 2)
	content.add_child(body)
	return card


func _make_empty_hint(text: String) -> Label:
	var hint := Label.new()
	hint.text = text
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override(&"font_size", 7)
	hint.add_theme_color_override(&"font_color", COLOR_MUTED)
	hint.add_theme_constant_override(&"line_spacing", 2)
	return hint


func _count_clues(stages: Array) -> int:
	var total := 0
	for stage: Dictionary in stages:
		total += (stage.get("clues", []) as Array).size()
	return total


func _update_pill_badge(unread: int) -> void:
	if unread > 0:
		pill_badge_label.text = str(unread) if unread < 10 else "9+"
		pill_badge.show()
	else:
		pill_badge.hide()
	_layout_floating.call_deferred()


# ========== 4. 滚动 / 布局 / 交互细节 ==========
func _restore_scroll(saved: int) -> void:
	await get_tree().process_frame
	if _open and is_inside_tree():
		scroll.scroll_vertical = maxi(0, saved)


## 打开手账时：内容装得下就停在顶部；装不下则滚到「当前关卡分组」的标题处，
## 既不会把分组标题截掉，也能让玩家一眼看到最新关卡的线索（更早的线索向上滚即可）。
func _scroll_to_current() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if not _open or not is_inside_tree():
		return
	var target := 0
	if _current_group_header != null and is_instance_valid(_current_group_header):
		target = int(_current_group_header.position.y)
	scroll.scroll_vertical = clampi(target, 0, int(scroll.get_v_scroll_bar().max_value))


func _layout_floating() -> void:
	if not is_inside_tree() or pill == null or toast == null:
		return
	var view_size := size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		view_size = get_viewport_rect().size
	# 右下角常驻胶囊
	pill.reset_size()
	pill.position = Vector2(
		view_size.x - pill.size.x - 6.0,
		view_size.y - pill.size.y - 6.0
	)
	# 顶部居中轻提示（避开各关左上/右上 HUD 与底部提示条）
	toast.reset_size()
	if _toast_top_right:
		toast.position = Vector2(view_size.x - toast.size.x - 12.0, 2.0)
	else:
		toast.position = Vector2(roundf((view_size.x - toast.size.x) * 0.5), 8.0)


func _configure_scrollbar() -> void:
	var bar := scroll.get_v_scroll_bar()
	bar.custom_minimum_size.x = 5.0
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.055)
	track.set_corner_radius_all(3)
	track.content_margin_left = 1.0
	track.content_margin_right = 1.0
	bar.add_theme_stylebox_override(&"scroll", track)
	var grabber := StyleBoxFlat.new()
	grabber.bg_color = Color(1, 1, 1, 0.28)
	grabber.set_corner_radius_all(3)
	bar.add_theme_stylebox_override(&"grabber", grabber)
	var hover := grabber.duplicate() as StyleBoxFlat
	hover.bg_color = Color(1.0, 0.88, 0.64, 0.58)
	bar.add_theme_stylebox_override(&"grabber_highlight", hover)
	var pressed := grabber.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(1.0, 0.88, 0.64, 0.82)
	bar.add_theme_stylebox_override(&"grabber_pressed", pressed)


func _on_backdrop_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		close_requested.emit()
