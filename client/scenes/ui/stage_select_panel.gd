extends Control

## 主菜单与暂停菜单共用。这里只负责选择，切场与进度保存交给调用方。
signal stage_selected(stage_id: String)
signal closed

const StageFlow = preload("res://scripts/stage_flow.gd")
const MenuStyle = preload("res://scenes/ui/menu_style.gd")
const ICONS := {
	"swan_lake": preload("res://assets/props/moonlit_swan_lake/sliced/swan_glide.png"),
	"alchemy_table": preload("res://assets/props/alchemy_table/regions/potion_heat.tres"),
	"ruin_shrine": preload("res://assets/props/outdoor_shrine/crystals/b2.png"),
	"flower_garden": preload("res://assets/props/flower_garden/sliced/pot_flowering.png"),
	"context_archive": preload("res://assets/props/alchemy_table/regions/spellbooks.tres"),
	"starlight_festival": preload("res://assets/props/starlight_festival/lamp_elder.png"),
}

var _cards: Array[Button] = []
var _back: Button
var _return_focus: Control


func _ready() -> void:
	name = "StageSelectOverlay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	hide()
	_build()


func open(return_focus: Control = null, current_id: String = "") -> void:
	_return_focus = return_focus
	var current := StageFlow.index_of(current_id)
	for i in _cards.size():
		_cards[i].get_node("Current").visible = i == current
	show()
	if _cards.is_empty():
		_back.grab_focus()
	else:
		_cards[maxi(0, current)].grab_focus()


func close() -> void:
	if not visible:
		return
	hide()
	AudioManager.play_sfx("ui_click", 0.82)
	closed.emit()
	if (is_instance_valid(_return_focus) and _return_focus.is_visible_in_tree()
			and _return_focus.focus_mode != Control.FOCUS_NONE
			and not (_return_focus is BaseButton and _return_focus.disabled)):
		_return_focus.grab_focus()
	_return_focus = null


func is_open() -> bool:
	return visible


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		close()


func _on_dim_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		accept_event()
		close()


func _select(stage_id: String) -> void:
	if not visible:
		return
	close()
	stage_selected.emit(stage_id)


func _build() -> void:
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = MenuStyle.COLOR_DIM_OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(_on_dim_input)
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size.x = 378
	panel.add_theme_stylebox_override(&"panel", MenuStyle.panel_style())
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 7)
	panel.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := MenuStyle.make_label("关卡选择", MenuStyle.FONT_HEADING, MenuStyle.COLOR_GOLD_BRIGHT)
	title.name = "StageSelectTitle"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	header.add_child(MenuStyle.make_label("从所选关卡的起点开始", MenuStyle.FONT_BODY, MenuStyle.COLOR_MUTED))
	column.add_child(MenuStyle.make_divider())

	var grid := GridContainer.new()
	grid.name = "Stages"
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 8)
	grid.add_theme_constant_override(&"v_separation", 6)
	column.add_child(grid)
	for stage in StageFlow.all():
		var card := _make_card(stage.id, stage.title, _cards.size() + 1)
		grid.add_child(card)
		_cards.append(card)

	var footer := HBoxContainer.new()
	column.add_child(footer)
	var hint := MenuStyle.make_label("方向键选择  ·  Enter 确认  ·  Esc 返回", MenuStyle.FONT_BODY, MenuStyle.COLOR_MUTED, false)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(hint)
	_back = MenuStyle.make_button("返回", "secondary", MenuStyle.FONT_BUTTON, Vector2(68, 22))
	_back.name = "BackButton"
	_back.pressed.connect(close)
	footer.add_child(_back)
	_wire_focus(grid.columns)


func _make_card(stage_id: String, title: String, number: int) -> Button:
	var card := MenuStyle.make_button(title, "secondary", 11, Vector2(0, 43))
	card.name = "Stage_" + stage_id
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.alignment = HORIZONTAL_ALIGNMENT_LEFT
	card.pressed.connect(_select.bind(stage_id))
	# 保留 Button 原生文本和键盘焦点，在标题上方留出一行关卡信息。
	for state in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
		var style := card.get_theme_stylebox(state)
		style.content_margin_left = 49
		style.content_margin_top = 17
		style.content_margin_bottom = 3
	var icon := TextureRect.new()
	icon.name = "Illustration"
	icon.texture = ICONS.get(stage_id, ICONS.starlight_festival)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.position = Vector2(9, 5)
	icon.size = Vector2(32, 32)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(icon)
	var index := MenuStyle.make_label("第 %02d 关" % number, MenuStyle.FONT_BODY, MenuStyle.COLOR_SKY, false)
	index.position = Vector2(49, 6)
	card.add_child(index)
	var marker := MenuStyle.make_label("当前", MenuStyle.FONT_BODY, MenuStyle.COLOR_GOLD, false)
	marker.name = "Current"
	card.add_child(marker)
	marker.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	marker.offset_left = -26
	marker.offset_top = 6
	return card


func _wire_focus(columns: int) -> void:
	# 显式闭环，避免 Tab 或边缘方向键把焦点交回下层菜单。
	var order := _cards.duplicate()
	order.append(_back)
	for i in order.size():
		var item: Button = order[i]
		item.focus_previous = item.get_path_to(order[i - 1])
		item.focus_next = item.get_path_to(order[(i + 1) % order.size()])
		var has_left := i < _cards.size() and i % columns > 0
		var has_right := i + 1 < _cards.size() and (i + 1) % columns > 0
		item.focus_neighbor_left = item.get_path_to(order[i - 1] if has_left else item)
		item.focus_neighbor_right = item.get_path_to(order[i + 1] if has_right else item)
		item.focus_neighbor_top = item.get_path_to(order[i - columns] if i >= columns else _back)
		item.focus_neighbor_bottom = item.get_path_to(order[i + columns] if i + columns < _cards.size() else _back)
	_back.focus_neighbor_top = _back.focus_previous
	_back.focus_neighbor_bottom = _back.focus_next
