extends PanelContainer

# ========== 1. 信号与节点引用 ==========
signal instruction_submitted(instruction: String)
signal editing_changed(active: bool)
signal summon_changed(active: bool)
signal panel_closed

const SLOT_COUNT := 6
const FEEDBACK_COLOR := Color(0.77, 0.91, 0.88)
const WARNING_COLOR := Color(1.0, 0.78, 0.55)

@export var slot_style: StyleBoxFlat
@export var incorrect_slot_style: StyleBoxFlat

@onready var instruction: TextEdit = %Instruction
@onready var submit_button: Button = %Submit
@onready var title: Label = $Margin/Contents/Header/Title
@onready var feedback: Label = %Feedback
@onready var feedback_scroll: ScrollContainer = $Margin/Contents/FeedbackScroll
@onready var preview: HBoxContainer = %Preview

var _open_x: float
var _bottom_anchor := Vector2.INF
var _panel_tween: Tween


# ========== 2. 初始化右侧 6 个预览槽位 ==========
func _ready() -> void:
	for slot_index in SLOT_COUNT:
		var slot := PanelContainer.new()
		slot.custom_minimum_size = Vector2(15, 18)
		slot.add_theme_stylebox_override(&"panel", slot_style)
		preview.add_child(slot)

		var crystal := TextureRect.new()
		crystal.name = &"Crystal"
		crystal.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		crystal.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		slot.add_child(crystal)
	_open_x = position.x
	clear_preview()
	# 模态互斥：登记到 TaskBook（自动加入 modal_ui group，可见性变化即时同步）。
	TaskBook.register_modal(self)


# ========== 3. 面板开关与按钮控制 ==========
func open() -> void:
	_bottom_anchor = Vector2.INF
	_play_open_at(Vector2(_open_x, position.y))


# placement 支持 "right" / "left" / "bottom" / "top"
func open_near(anchor_screen_pos: Vector2, placement: String = "right") -> void:
	_bottom_anchor = anchor_screen_pos if placement == "bottom" else Vector2.INF
	size = Vector2(custom_minimum_size.x, 0.0)
	show()
	reset_size()
	var viewport_size := get_viewport_rect().size
	var margin := 8.0
	var x := anchor_screen_pos.x + 18.0
	var y := anchor_screen_pos.y - size.y * 0.75

	match placement:
		"left":
			x = anchor_screen_pos.x - size.x - 18.0
		"bottom":
			x = anchor_screen_pos.x - size.x * 0.5
			y = anchor_screen_pos.y + 12.0
		"top":
			x = anchor_screen_pos.x - size.x * 0.5
			y = anchor_screen_pos.y - size.y - 44.0
		_: # "right"
			if x + size.x > viewport_size.x - margin:
				x = anchor_screen_pos.x - size.x - 18.0

	x = clampf(x, margin, viewport_size.x - size.x - margin)
	y = clampf(y, margin, viewport_size.y - size.y - margin)
	_open_x = x
	_play_open_at(Vector2(x, y))


func _play_open_at(target_pos: Vector2) -> void:
	AudioManager.play_sfx("spell_cast", 1.05, -8.0)
	if _panel_tween and _panel_tween.is_valid():
		_panel_tween.kill()
	position = target_pos + Vector2(14.0, 0.0)
	modulate.a = 0.0
	show()
	summon_changed.emit(true)
	reset_size.call_deferred()
	instruction.grab_focus()
	_panel_tween = create_tween().set_parallel(true)
	_panel_tween.tween_property(self, "position:x", target_pos.x, 0.28)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_panel_tween.tween_property(self, "modulate:a", 1.0, 0.22)

func close() -> void:
	if not visible:
		return
	summon_changed.emit(false)
	AudioManager.play_sfx("ui_click", 0.82)
	if instruction.is_inside_tree():
		instruction.release_focus()
	if _panel_tween and _panel_tween.is_valid():
		_panel_tween.kill()
	_panel_tween = create_tween().set_parallel(true)
	_panel_tween.tween_property(self, "position:x", _open_x + 40.0, 0.2)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_panel_tween.tween_property(self, "modulate:a", 0.0, 0.18)
	_panel_tween.chain().tween_callback(func() -> void:
		hide()
		panel_closed.emit()
	)


func set_submit_enabled(enabled: bool) -> void:
	submit_button.disabled = not enabled


func set_submitting(submitting: bool) -> void:
	instruction.editable = not submitting
	set_submit_enabled(not submitting)


func set_title(text: String) -> void:
	title.text = text


func set_placeholder(text: String) -> void:
	instruction.placeholder_text = text


func clear_preview() -> void:
	preview.hide()
	feedback_scroll.hide()
	feedback.hide()
	feedback.text = ""
	for slot: PanelContainer in preview.get_children():
		var crystal: TextureRect = slot.get_node("Crystal")
		crystal.texture = null
		crystal.tooltip_text = ""
		slot.add_theme_stylebox_override(&"panel", slot_style)
	reset_size.call_deferred()


# ========== 4. 显示追问与排序结果 ==========
func show_question(question: String) -> void:
	clear_preview()
	show_feedback(question, FEEDBACK_COLOR, 26)


func show_preview(order: Array[String], crystal_textures: Dictionary, wrong_slots: Array[int]) -> void:
	if order.size() != SLOT_COUNT:
		show_question("这次还没排齐六颗晶石。")
		return

	for slot_index in SLOT_COUNT:
		var slot: PanelContainer = preview.get_child(slot_index)
		var crystal: TextureRect = slot.get_node("Crystal")
		crystal.texture = crystal_textures[order[slot_index]]
		crystal.tooltip_text = order[slot_index]
		slot.add_theme_stylebox_override(
			&"panel", incorrect_slot_style if slot_index in wrong_slots else slot_style
		)

	if wrong_slots.is_empty():
		show_feedback("顺序正确！星门正在开启...", FEEDBACK_COLOR, 16)
	else:
		var nums := PackedStringArray()
		for i in wrong_slots:
			nums.append(str(i + 1))
		show_feedback("第 %s 槽和石碑规则不符。" % "、".join(nums), WARNING_COLOR, 16)
	preview.show()


func show_feedback(message: String, color: Color, height: int) -> void:
	if color == WARNING_COLOR:
		AudioManager.play_sfx("warn")
	feedback.add_theme_color_override(&"font_color", color)
	feedback.text = message
	feedback_scroll.custom_minimum_size.y = height
	feedback_scroll.scroll_vertical = 0
	feedback_scroll.show()
	feedback.show()
	_clamp_into_viewport.call_deferred()


func _clamp_into_viewport() -> void:
	if not is_inside_tree():
		return
	reset_size()
	var viewport_size := get_viewport_rect().size
	var margin := 8.0
	# 晶石预览、镜阵按钮会让面板长高。下方放不下时挪到右边，给角色和左肩灯灵留空。
	if _bottom_anchor.is_finite() and _bottom_anchor.y + 12.0 + size.y > viewport_size.y - margin:
		_open_x = minf(_bottom_anchor.x + 28.0, viewport_size.x - size.x - margin)
		position.x = _open_x
	position.x = clampf(position.x, margin, viewport_size.x - size.x - margin)
	position.y = clampf(position.y, margin, viewport_size.y - size.y - margin)


# ========== 5. UI 控件信号回调 ==========
func _on_instruction_gui_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed:
		return
	# 只拦截单独的回车，保留输入法选词和 TextEdit 的 Shift + Enter 换行。
	if event.get_keycode_with_modifiers() not in [KEY_ENTER, KEY_KP_ENTER] or instruction.has_ime_text():
		return
	instruction.accept_event()
	if not event.echo and instruction.editable and not submit_button.disabled:
		_on_submit_pressed()


func _on_instruction_text_changed() -> void:
	clear_preview()


func _on_instruction_focus_entered() -> void:
	editing_changed.emit(true)


func _on_instruction_focus_exited() -> void:
	editing_changed.emit(false)


func _on_submit_pressed() -> void:
	AudioManager.play_sfx("spell_cast")
	instruction_submitted.emit(instruction.text)
