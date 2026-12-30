extends Control

## 主菜单和暂停菜单共用。显示与声音自动保存，在线模型需明确保存后才生效。
## Esc / 点击遮罩 / 返回按钮均只退回上一层，并把焦点还给打开它的按钮。

signal closed

const MenuStyle = preload("res://scenes/ui/menu_style.gd")
const ModelSettingsPage = preload("res://scenes/ui/model_settings_page.gd")
const PANEL_SIZE := Vector2(360, 248)

var _dim: ColorRect
var _panel: PanelContainer
var _general: VBoxContainer
var _model_page: ModelSettingsPage
var _model_btn: Button
var _hint_label: Label
var _fullscreen_btn: Button
var _window_btn: Button
var _fps_btn: Button
var _bgm_btn: Button
var _sfx_btn: Button
var _reset_btn: Button
var _back_btn: Button
var _return_focus: Control


func _ready() -> void:
	name = "SettingsOverlay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()
	resized.connect(_center_panel)
	if not GameSettings.settings_changed.is_connected(_on_settings_changed):
		GameSettings.settings_changed.connect(_on_settings_changed)
	_refresh()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not event.is_action_pressed(&"ui_cancel"):
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit and (focus.has_ime_text() or focus.is_menu_visible()):
		return
	get_viewport().set_input_as_handled()
	_go_back()


func open(return_focus: Control = null) -> void:
	_return_focus = return_focus
	_refresh()
	show()
	_center_panel()
	_back_btn.grab_focus()


func close() -> void:
	if not visible:
		return
	_remove_model_page()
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
	_general = column
	column.name = "Column"
	column.add_theme_constant_override(&"separation", 5)
	_panel.add_child(column)

	# 标题行
	var header := HBoxContainer.new()
	header.add_theme_constant_override(&"separation", 6)
	column.add_child(header)
	var title := MenuStyle.make_label("设置", MenuStyle.FONT_HEADING, MenuStyle.COLOR_GOLD_BRIGHT)
	title.name = "SettingsTitle"
	header.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	_hint_label = MenuStyle.make_label("修改立即生效并自动保存", MenuStyle.FONT_SMALL, MenuStyle.COLOR_DIM, false)
	_hint_label.name = "HintLabel"
	_hint_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(_hint_label)

	column.add_child(MenuStyle.make_divider())

	# 全屏
	_fullscreen_btn = MenuStyle.make_button("关", "secondary", MenuStyle.FONT_SMALL, Vector2(56, 20))
	_fullscreen_btn.name = "FullscreenToggle"
	_fullscreen_btn.tooltip_text = "切换全屏 / 窗口显示"
	_fullscreen_btn.pressed.connect(_on_fullscreen_pressed)
	column.add_child(_make_row("全屏显示", "让画面铺满整块屏幕", _fullscreen_btn))

	# 窗口尺寸
	_window_btn = MenuStyle.make_button("960 × 540", "secondary", MenuStyle.FONT_SMALL, Vector2(104, 20))
	_window_btn.name = "WindowSizeButton"
	_window_btn.tooltip_text = "在 960×540 / 1440×810 / 1920×1080 之间切换（全屏时不可用）"
	_window_btn.pressed.connect(_on_window_size_pressed)
	column.add_child(_make_row("窗口大小", "16:9，点击循环切换", _window_btn))

	# 帧率
	_fps_btn = MenuStyle.make_button("关", "secondary", MenuStyle.FONT_SMALL, Vector2(56, 20))
	_fps_btn.name = "FpsToggle"
	_fps_btn.tooltip_text = "在右上角显示当前帧率"
	_fps_btn.pressed.connect(_on_fps_pressed)
	column.add_child(_make_row("显示帧率", "右上角实时 FPS", _fps_btn))

	# 背景音乐
	_bgm_btn = MenuStyle.make_button("开", "secondary", MenuStyle.FONT_SMALL, Vector2(56, 20))
	_bgm_btn.name = "BgmToggle"
	_bgm_btn.tooltip_text = "开启或关闭关卡背景音乐"
	_bgm_btn.pressed.connect(_on_bgm_pressed)
	column.add_child(_make_row("背景音乐", "随关卡切换的氛围配乐", _bgm_btn))

	# 交互音效
	_sfx_btn = MenuStyle.make_button("开", "secondary", MenuStyle.FONT_SMALL, Vector2(56, 20))
	_sfx_btn.name = "SfxToggle"
	_sfx_btn.tooltip_text = "开启或关闭按键、施法与机关音效"
	_sfx_btn.pressed.connect(_on_sfx_pressed)
	column.add_child(_make_row("交互音效", "施法、翻页与机关反馈", _sfx_btn))

	var note := MenuStyle.make_label("显示和声音保存在 user://settings.cfg，恢复默认不影响在线模型。", MenuStyle.FONT_SMALL, MenuStyle.COLOR_DIM, false)
	note.name = "NoteLabel"
	column.add_child(note)

	var fill := Control.new()
	fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(fill)

	# 底部按钮
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override(&"separation", 8)
	column.add_child(footer)
	_reset_btn = MenuStyle.make_button("恢复默认", "secondary", MenuStyle.FONT_SMALL, Vector2(78, 22))
	_reset_btn.name = "ResetButton"
	_reset_btn.pressed.connect(_on_reset_pressed)
	footer.add_child(_reset_btn)
	_model_btn = MenuStyle.make_button("在线模型", "secondary", MenuStyle.FONT_SMALL + 1, Vector2(80, 22))
	_model_btn.name = "ModelSettingsButton"
	_model_btn.tooltip_text = "配置接口地址、模型名和 API Key"
	_model_btn.pressed.connect(_open_model_page)
	footer.add_child(_model_btn)
	var footer_spacer := Control.new()
	footer_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_spacer)
	_back_btn = MenuStyle.make_button("返回", "primary", MenuStyle.FONT_SMALL + 1, Vector2(72, 22))
	_back_btn.name = "BackButton"
	_back_btn.pressed.connect(close)
	footer.add_child(_back_btn)


func _make_row(label_text: String, hint_text: String, control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	var label := MenuStyle.make_label(label_text, MenuStyle.FONT_BODY + 1, MenuStyle.COLOR_IVORY)
	label.custom_minimum_size.x = 70
	row.add_child(label)
	var hint := MenuStyle.make_label(hint_text, MenuStyle.FONT_SMALL, MenuStyle.COLOR_DIM, false)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hint.clip_text = true
	row.add_child(hint)
	row.add_child(control)
	return row


func _center_panel() -> void:
	if _panel == null:
		return
	_panel.position = ((size - PANEL_SIZE) * 0.5).floor()


# ========== 2. 交互 ==========
func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT:
			_go_back()
			accept_event()


func _open_model_page() -> void:
	AudioManager.play_sfx("ui_click")
	_general.hide()
	_model_page = ModelSettingsPage.new()
	_panel.add_child(_model_page)
	_model_page.back_pressed.connect(_go_back)


func _go_back() -> void:
	if _model_page == null:
		close()
		return
	AudioManager.play_sfx("ui_click", 0.82)
	_remove_model_page()
	_model_btn.grab_focus()


func _remove_model_page() -> void:
	if _model_page != null:
		_model_page.hide()
		_model_page.queue_free()
		_model_page = null
		_general.show()


func _on_fullscreen_pressed() -> void:
	AudioManager.play_sfx("ui_click")
	GameSettings.set_fullscreen(not GameSettings.fullscreen)


func _on_window_size_pressed() -> void:
	AudioManager.play_sfx("ui_click")
	GameSettings.cycle_window_size()


func _on_fps_pressed() -> void:
	AudioManager.play_sfx("ui_click")
	GameSettings.set_show_fps(not GameSettings.show_fps)


func _on_bgm_pressed() -> void:
	AudioManager.play_sfx("ui_click")
	GameSettings.set_bgm_enabled(not GameSettings.bgm_enabled)


func _on_sfx_pressed() -> void:
	var next := not GameSettings.sfx_enabled
	GameSettings.set_sfx_enabled(next)
	if next:
		AudioManager.play_sfx("ui_click")


func _on_reset_pressed() -> void:
	GameSettings.reset_defaults()
	AudioManager.play_sfx("ui_click")
	_hint_label.text = "已恢复默认设置"


func _on_settings_changed() -> void:
	_refresh()


func _refresh() -> void:
	if _fullscreen_btn == null:
		return
	_fullscreen_btn.text = "开" if GameSettings.fullscreen else "关"
	_window_btn.text = GameSettings.window_size_label()
	_window_btn.disabled = GameSettings.fullscreen
	_fps_btn.text = "开" if GameSettings.show_fps else "关"
	_bgm_btn.text = "开" if GameSettings.bgm_enabled else "关"
	_sfx_btn.text = "开" if GameSettings.sfx_enabled else "关"
	_hint_label.text = "修改立即生效并自动保存"
