extends CanvasLayer

## 只接收关卡尚未处理的 Esc。手账、对话、配方和配送取消保留优先级。
const StageFlow = preload("res://scripts/stage_flow.gd")
const MenuStyle = preload("res://scenes/ui/menu_style.gd")
const StageSelect = preload("res://scenes/ui/stage_select_panel.gd")
const SettingsPanel = preload("res://scenes/ui/settings_panel.gd")
const MAIN_MENU := "res://scenes/ui/main_menu.tscn"

var _stage_id := ""
var _previous_focus: Control
var _window: ColorRect
var _stage_label: Label
var _icon: TextureRect
var _resume: Button
var _select: Button
var _selector: StageSelect
var _settings_button: Button
var _settings: SettingsPanel


func _ready() -> void:
	_build()
	get_tree().scene_changed.connect(_on_scene_changed)


func is_open() -> bool:
	return visible


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_cancel") or _selector.is_open() or _settings.is_open():
		return
	if visible:
		get_viewport().set_input_as_handled()
		_resume_game()
		return
	var tree := get_tree()
	if tree.paused or tree.current_scene == null or TaskBook.is_open():
		return
	var stage := StageFlow.def_for_scene(tree.current_scene.scene_file_path)
	if stage.is_empty():
		return
	get_viewport().set_input_as_handled()
	_stage_id = stage.id
	_stage_label.text = "第 %02d 关  ·  %s" % [StageFlow.index_of(_stage_id) + 1, stage.title]
	_icon.texture = StageSelect.ICONS.get(_stage_id)
	_previous_focus = get_viewport().gui_get_focus_owner()
	tree.paused = true
	show()
	_resume.grab_focus()


func _resume_game() -> void:
	_close()
	AudioManager.play_sfx("ui_click", 0.85)
	if is_instance_valid(_previous_focus) and _previous_focus.is_visible_in_tree():
		_previous_focus.grab_focus()
	_previous_focus = null


func _close() -> void:
	if _selector.is_open():
		_selector.close()
	if _settings.is_open():
		_settings.close()
	hide()
	get_tree().paused = false
	_stage_id = ""


func _on_scene_changed() -> void:
	if visible:
		_close()
	_previous_focus = null


func _choose_stage() -> void:
	AudioManager.play_sfx("ui_click")
	_window.hide()
	_selector.open(_select, _stage_id)


func _open_settings() -> void:
	AudioManager.play_sfx("ui_click")
	_window.hide()
	_settings.open(_settings_button)


func _restart_stage() -> void:
	_go_to_stage(_stage_id)


func _go_to_stage(stage_id: String) -> void:
	if StageFlow.goto_stage(self, stage_id):
		TaskBook.reset_stage(stage_id)
		_close()


func _return_to_menu() -> void:
	if get_tree().change_scene_to_file(MAIN_MENU) == OK:
		_close()
	else:
		push_warning("无法返回主界面，请重试。")


func _build() -> void:
	_window = ColorRect.new()
	_window.name = "PauseWindow"
	_window.color = MenuStyle.COLOR_DIM_OVERLAY
	add_child(_window)
	_window.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	_window.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 212
	panel.add_theme_stylebox_override(&"panel", MenuStyle.panel_style())
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 6)
	panel.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override(&"separation", 8)
	column.add_child(header)
	_icon = TextureRect.new()
	_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon.custom_minimum_size = Vector2(32, 32)
	header.add_child(_icon)
	var info := VBoxContainer.new()
	info.add_theme_constant_override(&"separation", 1)
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(info)
	info.add_child(MenuStyle.make_label("游戏暂停   /   当前关卡", MenuStyle.FONT_BODY, MenuStyle.COLOR_SKY))
	_stage_label = MenuStyle.make_label("", 11, MenuStyle.COLOR_GOLD_BRIGHT)
	_stage_label.name = "CurrentStageLabel"
	info.add_child(_stage_label)
	column.add_child(MenuStyle.make_divider())

	_resume = _add_button(column, "ResumeButton", "返回", _resume_game, "primary")
	var restart := _add_button(column, "RestartStageButton", "重新开始本关", _restart_stage)
	_select = _add_button(column, "StageSelectButton", "关卡选择", _choose_stage)
	_settings_button = _add_button(column, "SettingsButton", "设置", _open_settings)
	var home := _add_button(column, "MainMenuButton", "返回主界面", _return_to_menu)
	var buttons := [_resume, restart, _select, _settings_button, home]
	for i in buttons.size():
		var button: Button = buttons[i]
		button.focus_neighbor_top = button.get_path_to(buttons[i - 1])
		button.focus_neighbor_bottom = button.get_path_to(buttons[(i + 1) % buttons.size()])
		button.focus_previous = button.focus_neighbor_top
		button.focus_next = button.focus_neighbor_bottom
		button.focus_neighbor_left = ^"."
		button.focus_neighbor_right = ^"."
	var hint := MenuStyle.make_label("Esc 继续游戏   ·   Enter 确认", MenuStyle.FONT_BODY, MenuStyle.COLOR_MUTED, false)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(hint)

	_selector = StageSelect.new()
	add_child(_selector)
	_selector.closed.connect(_window.show)
	_selector.stage_selected.connect(_go_to_stage)
	_settings = SettingsPanel.new()
	add_child(_settings)
	_settings.closed.connect(_window.show)


func _add_button(column: VBoxContainer, node_name: String, text: String, action: Callable, kind: String = "secondary") -> Button:
	var button := MenuStyle.make_button(text, kind, MenuStyle.FONT_SUBHEADING, Vector2(0, 24))
	button.name = node_name
	button.pressed.connect(action)
	column.add_child(button)
	return button
