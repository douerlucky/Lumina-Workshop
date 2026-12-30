extends Control

## 只有成功进入第一关才会覆盖进度。默认焦点放在「取消」。
signal closed
signal confirmed

const MenuStyle = preload("res://scenes/ui/menu_style.gd")
var _cancel: Button
var _return_focus: Control


func _ready() -> void:
	hide()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = MenuStyle.COLOR_DIM_OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(_on_dim_input)
	add_child(dim)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 244
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override(&"panel", MenuStyle.panel_style())
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 10)
	panel.add_child(column)
	column.add_child(MenuStyle.make_label("从第一关重新开始？", MenuStyle.FONT_HEADING, MenuStyle.COLOR_GOLD_BRIGHT))
	column.add_child(MenuStyle.make_label("当前的关卡进度和手账将被重置。", MenuStyle.FONT_BUTTON, MenuStyle.COLOR_MUTED))
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override(&"separation", 8)
	column.add_child(actions)
	_cancel = MenuStyle.make_button("取消", "secondary", 9, Vector2(0, 24))
	_cancel.name = "CancelNewGameButton"
	_cancel.pressed.connect(close)
	var confirm := MenuStyle.make_button("重新开始", "primary", 9, Vector2(0, 24))
	confirm.name = "ConfirmNewGameButton"
	confirm.pressed.connect(_confirm)
	for button: Button in [_cancel, confirm]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		actions.add_child(button)
	_cancel.focus_next = _cancel.get_path_to(confirm)
	_cancel.focus_previous = _cancel.focus_next
	confirm.focus_next = confirm.get_path_to(_cancel)
	confirm.focus_previous = confirm.focus_next


func open(opener: Control) -> void:
	_return_focus = opener
	show()
	_cancel.grab_focus()


func close() -> void:
	if not visible:
		return
	hide()
	closed.emit()
	if is_instance_valid(_return_focus):
		_return_focus.grab_focus()


func _confirm() -> void:
	close()
	confirmed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		close()


func _on_dim_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		accept_event()
		close()
