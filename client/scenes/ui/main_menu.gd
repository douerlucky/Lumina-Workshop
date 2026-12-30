extends Control

## 游戏主菜单（项目主场景）。
##
## 关卡入口共用灯灵连接和淡出流程。继续游戏恢复关卡入口，
## 重新开始需要确认，选关、设置和制作人使用互斥的覆盖层。
## 输入：鼠标点击；键盘 ↑↓（ui_up/ui_down）选择、Enter（ui_accept）确认、Esc（ui_cancel）关闭覆盖层。
## 说明：TaskBook 会在检测到 `main_menu` 组时忽略 F 键，避免手账盖在主菜单上。

enum BackendState { CHECKING, STARTING, READY, FAILED, OFFLINE }

const StageFlow = preload("res://scripts/stage_flow.gd")
const MenuStyle = preload("res://scenes/ui/menu_style.gd")
const SettingsPanelScript = preload("res://scenes/ui/settings_panel.gd")
const CreditsPanelScript = preload("res://scenes/ui/credits_panel.gd")
const StageSelect = preload("res://scenes/ui/stage_select_panel.gd")
const NewGamePanel = preload("res://scenes/ui/new_game_panel.gd")
const BACKDROP_SCRIPT_PATH := "res://scenes/ui/menu_backdrop.gd"
const START_FADE_SECONDS := 0.16
const BACKEND_TIMEOUT_HINT := "请确认已安装 Python 和 server/requirements.txt 中的依赖，再点击重试。"

var _backend_state: int = BackendState.CHECKING
var _backend_error := ""
var _entering := false
var _opened_overlay: Control
var _selector: StageSelect
var _confirmation: NewGamePanel
var _stage_button: Button
var _new_button: Button

var _title_label: Label
var _eyebrow_label: Label
var _start_button: Button
var _settings_button: Button
var _credits_button: Button
var _quit_button: Button
var _status_holder: Control
var _status_dot: ColorRect
var _status_button: Button
var _settings_overlay: Control
var _credits_overlay: Control
var _fade: ColorRect


func _ready() -> void:
	name = "MainMenu"
	add_to_group(&"main_menu")
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_backdrop()
	_build_title()
	_build_actions()
	_build_status()
	_build_overlays()
	_build_fade()
	_refresh_backend_ui()
	_auto_connect.call_deferred()
	_start_button.grab_focus.call_deferred()


# ========== 1. 构建：背景 / 标题 ==========
func _build_backdrop() -> void:
	var backdrop_script: Script = null
	if ResourceLoader.exists(BACKDROP_SCRIPT_PATH):
		backdrop_script = load(BACKDROP_SCRIPT_PATH) as Script
	if backdrop_script != null:
		var instance: Variant = backdrop_script.new()
		if instance is Control:
			# 固定背景的像素网格，窗口放大时只放大已有像素。文字和交互仍走主视口。
			var screen := TextureRect.new()
			screen.name = "Backdrop"
			screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(screen)
			screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			var canvas := SubViewport.new()
			canvas.name = "PixelCanvas"
			canvas.size = Vector2i(480, 270)
			canvas.disable_3d = true
			canvas.gui_disable_input = true
			screen.add_child(canvas)
			instance.name = "MoonlitLake"
			canvas.add_child(instance)
			screen.texture = canvas.get_texture()
			return
	# 视觉脚本缺失时的安全降级：深色夜空底，不阻塞菜单功能。
	var fallback := ColorRect.new()
	fallback.name = "Backdrop"
	fallback.color = Color("#081024")
	fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fallback)
	fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _build_title() -> void:
	var layer := Control.new()
	layer.name = "TitleLayer"
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_eyebrow_label = MenuStyle.make_label("LUMINA'S WORKSHOP  ·  课程版 2.0", MenuStyle.FONT_SMALL + 1, Color("#b6c9f2"))
	_eyebrow_label.name = "EyebrowLabel"
	_eyebrow_label.position = Vector2(29, 13)
	layer.add_child(_eyebrow_label)

	_title_label = MenuStyle.make_label("The Prompt Game", MenuStyle.FONT_TITLE, MenuStyle.COLOR_GOLD_BRIGHT)
	_title_label.name = "TitleLabel"
	_title_label.position = Vector2(26, 25)
	_title_label.add_theme_color_override(&"font_shadow_color", Color(0.0, 0.0, 0.0, 0.62))
	_title_label.add_theme_constant_override(&"shadow_offset_x", 2)
	_title_label.add_theme_constant_override(&"shadow_offset_y", 2)
	layer.add_child(_title_label)

	var subtitle := MenuStyle.make_label("星灯物语 · 从一句咒语开始", MenuStyle.FONT_BUTTON + 1, MenuStyle.COLOR_IVORY)
	subtitle.name = "SubtitleLabel"
	subtitle.position = Vector2(29, 65)
	layer.add_child(subtitle)

	var tagline := MenuStyle.make_label("从月夜天鹅湖，走到星灯节庆典广场", MenuStyle.FONT_SMALL + 1, MenuStyle.COLOR_MUTED)
	tagline.name = "TaglineLabel"
	tagline.position = Vector2(29, 81)
	layer.add_child(tagline)

	var divider := Control.new()
	divider.name = "TitleDivider"
	divider.position = Vector2(29, 94)
	divider.size = Vector2(170, 7)
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	divider.draw.connect(_draw_divider.bind(divider))
	layer.add_child(divider)


func _draw_divider(item: Control) -> void:
	for x in [0, 93]:
		item.draw_rect(Rect2(x, 3, 77, 1), Color("#836847"))
	for x in [78, 90]:
		item.draw_rect(Rect2(x, 3, 2, 1), MenuStyle.COLOR_GOLD)
	item.draw_rect(Rect2(84, 0, 1, 7), MenuStyle.COLOR_GOLD_BRIGHT)
	item.draw_rect(Rect2(81, 3, 7, 1), MenuStyle.COLOR_GOLD_BRIGHT)
	item.draw_rect(Rect2(83, 2, 3, 3), MenuStyle.COLOR_GOLD)
	item.draw_rect(Rect2(84, 3, 1, 1), Color.WHITE)


# ========== 2. 构建：菜单按钮 / 底部状态 ==========
func _build_actions() -> void:
	var saved := not GameProgress.last_stage_id.is_empty()
	var stage_id: String = GameProgress.last_stage_id if saved else StageFlow.first_id()
	var column := VBoxContainer.new()
	column.name = "MenuButtons"
	column.position = Vector2(29, 106)
	column.custom_minimum_size.x = 170
	column.add_theme_constant_override(&"separation", 5)
	add_child(column)

	_start_button = MenuStyle.make_button("继续游戏" if saved else "开始游戏", "primary", 11, Vector2(170, 35))
	_start_button.name = "StartButton"
	_start_button.tooltip_text = "从「%s」的起点开始" % StageFlow.title_for(stage_id)
	_start_button.pressed.connect(_enter_stage.bind(stage_id, not saved))
	column.add_child(_start_button)
	_decorate_start(stage_id)

	var play_row := _add_row(column)
	_stage_button = _add_action(play_row, "StageSelectButton", "关卡选择", _on_stage_select_pressed)
	_new_button = _add_action(play_row, "NewGameButton", "重新开始", _on_new_game_pressed)
	_new_button.visible = saved
	var more_row := _add_row(column)
	_settings_button = _add_action(more_row, "SettingsButton", "设置", _on_settings_pressed)
	_credits_button = _add_action(more_row, "CreditsButton", "制作人团队", _on_credits_pressed)

	_quit_button = MenuStyle.make_button("退出游戏", "ghost", MenuStyle.FONT_SMALL + 1, Vector2(68, 18))
	_quit_button.name = "QuitButton"
	_quit_button.position = Vector2(29, 204)
	_quit_button.pressed.connect(_on_quit_pressed)
	add_child(_quit_button)
	var hint := MenuStyle.make_label("↑↓←→ 选择 · Enter 确认", MenuStyle.FONT_SMALL, MenuStyle.COLOR_MUTED)
	hint.name = "HintLabel"
	hint.position = Vector2(104, 208)
	add_child(hint)

	# 上下移动到相邻行，左右在同一行切换。Tab 始终按阅读顺序遍历。
	_start_button.focus_neighbor_top = _start_button.get_path_to(_quit_button)
	_start_button.focus_neighbor_bottom = _start_button.get_path_to(_stage_button)
	_stage_button.focus_neighbor_top = _stage_button.get_path_to(_start_button)
	_stage_button.focus_neighbor_bottom = _stage_button.get_path_to(_settings_button)
	_settings_button.focus_neighbor_top = _settings_button.get_path_to(_stage_button)
	_settings_button.focus_neighbor_bottom = _settings_button.get_path_to(_quit_button)
	_credits_button.focus_neighbor_top = _credits_button.get_path_to(_new_button if saved else _stage_button)
	_credits_button.focus_neighbor_bottom = _credits_button.get_path_to(_quit_button)
	_new_button.focus_neighbor_top = _new_button.get_path_to(_start_button)
	_new_button.focus_neighbor_bottom = _new_button.get_path_to(_credits_button)
	_quit_button.focus_neighbor_top = _quit_button.get_path_to(_settings_button)
	_quit_button.focus_neighbor_bottom = _quit_button.get_path_to(_start_button)


func _decorate_start(stage_id: String) -> void:
	_pixel_frame(_start_button)
	_start_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	for state in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
		var style := _start_button.get_theme_stylebox(state)
		style.content_margin_left = 43
		style.content_margin_top = 2
		style.content_margin_bottom = 14
	var icon := TextureRect.new()
	icon.texture = StageSelect.ICONS.get(stage_id)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.position = Vector2(7, 3)
	icon.size = Vector2(29, 29)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_start_button.add_child(icon)
	var caption := "第 %02d 关  ·  %s" % [StageFlow.index_of(stage_id) + 1, StageFlow.title_for(stage_id)]
	var detail := MenuStyle.make_label(caption, MenuStyle.FONT_BODY, Color("#594122"), false)
	detail.name = "StageCaption"
	detail.position = Vector2(43, 20)
	_start_button.add_child(detail)


func _add_row(parent: VBoxContainer) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	parent.add_child(row)
	return row


func _add_action(row: HBoxContainer, node_name: String, text: String, action: Callable) -> Button:
	var button := MenuStyle.make_button(text, "secondary", MenuStyle.FONT_BUTTON, Vector2(0, 24))
	_pixel_frame(button)
	button.name = node_name
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(action)
	row.add_child(button)
	return button


## 仅标题页的按钮使用像素台阶。复用主题已有的焦点、禁用态和边距。
func _pixel_frame(button: Button) -> void:
	for state in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
		var source := button.get_theme_stylebox(state) as StyleBoxFlat
		var frame := PixelFrame.new()
		frame.fill = source.bg_color
		frame.edge = source.border_color
		frame.focus = state == &"focus"
		for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			frame.set_content_margin(side, source.get_content_margin(side))
		button.add_theme_stylebox_override(state, frame)


class PixelFrame extends StyleBox:
	var fill: Color
	var edge: Color
	var focus: bool

	func _draw(canvas: RID, rect: Rect2) -> void:
		var w := rect.size.x
		var h := rect.size.y
		var p := rect.position
		if not focus:
			RenderingServer.canvas_item_add_rect(canvas, Rect2(p + Vector2(2, 1), Vector2(w - 4, h - 2)), fill)
			for x in [1, w - 2]:
				RenderingServer.canvas_item_add_rect(canvas, Rect2(p + Vector2(x, 3), Vector2(1, h - 6)), fill)
			RenderingServer.canvas_item_add_rect(canvas, Rect2(p + Vector2(3, h - 3), Vector2(w - 6, 2)), Color("#09082238"))
		var thickness := 2 if focus else 1
		for y in [0, h - thickness]:
			RenderingServer.canvas_item_add_rect(canvas, Rect2(p + Vector2(3, y), Vector2(w - 6, thickness)), edge)
		for x in [0, w - thickness]:
			RenderingServer.canvas_item_add_rect(canvas, Rect2(p + Vector2(x, 3), Vector2(thickness, h - 6)), edge)
		for x in [1, w - 3]:
			for y in [1, h - 3]:
				RenderingServer.canvas_item_add_rect(canvas, Rect2(p + Vector2(x, y), Vector2(2, 2)), edge)


func _build_status() -> void:
	_status_holder = Control.new()
	_status_holder.name = "BackendStatusHolder"
	_status_holder.position = Vector2(22, 244)
	_status_holder.size = Vector2(310, 20)
	_status_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_status_holder)

	_status_dot = ColorRect.new()
	_status_dot.name = "StatusDot"
	_status_dot.position = Vector2(6, 7)
	_status_dot.size = Vector2(6, 6)
	_status_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_holder.add_child(_status_dot)

	_status_button = MenuStyle.make_button("", "ghost", MenuStyle.FONT_SMALL + 1, Vector2(288, 20))
	_status_button.name = "BackendStatus"
	_status_button.position = Vector2(16, 0)
	_status_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_status_button.clip_text = true
	_status_button.focus_mode = Control.FOCUS_ALL
	_status_button.pressed.connect(_on_status_pressed)
	_status_holder.add_child(_status_button)


func _build_overlays() -> void:
	_settings_overlay = SettingsPanelScript.new()
	_settings_overlay.name = "SettingsOverlay"
	add_child(_settings_overlay)
	_settings_overlay.closed.connect(_on_overlay_closed)
	_credits_overlay = CreditsPanelScript.new()
	_credits_overlay.name = "CreditsOverlay"
	add_child(_credits_overlay)
	_credits_overlay.closed.connect(_on_overlay_closed)
	_selector = StageSelect.new()
	add_child(_selector)
	_selector.closed.connect(_on_overlay_closed)
	_selector.stage_selected.connect(_enter_stage)
	_confirmation = NewGamePanel.new()
	_confirmation.name = "NewGameOverlay"
	add_child(_confirmation)
	_confirmation.closed.connect(_on_overlay_closed)
	_confirmation.confirmed.connect(_enter_stage.bind(StageFlow.first_id(), true))


func _build_fade() -> void:
	_fade = ColorRect.new()
	_fade.name = "Fade"
	_fade.color = Color("#04060d")
	_fade.mouse_filter = Control.MOUSE_FILTER_STOP
	_fade.visible = false
	_fade.modulate.a = 0.0
	add_child(_fade)
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


# ========== 3. 后端自动启动与状态 ==========
func _auto_connect() -> void:
	if _entering or _opened_overlay != null:
		return
	await _ensure_backend_ready()


## 确保本地灯灵后端可用：已存活直接成功；否则自动启动（无可用启动入口时失败）。
## 与 ApiClient.start_local 的并发安全配合：自动启动进行中时再次调用会等待同一轮结果。
func _ensure_backend_ready() -> bool:
	if DebugHooks.is_backend_disabled():
		_set_backend_state(BackendState.OFFLINE)
		return true
	if not ApiClient.has_method("is_backend_alive"):
		_set_backend_state(BackendState.FAILED)
		return false
	var api_starting: bool = ApiClient.has_method("is_starting") and ApiClient.is_starting()
	if (_backend_state == BackendState.STARTING or api_starting) and ApiClient.has_method("start_local"):
		_set_backend_state(BackendState.STARTING)
		var waited: bool = await ApiClient.start_local()
		_set_backend_state(BackendState.READY if waited else BackendState.FAILED)
		return waited
	_set_backend_state(BackendState.CHECKING)
	if await ApiClient.is_backend_alive():
		_set_backend_state(BackendState.READY)
		return true
	if ApiClient.has_method("start_local") and ApiClient.can_start_local():
		_set_backend_state(BackendState.STARTING)
		var started: bool = await ApiClient.start_local()
		if started:
			_set_backend_state(BackendState.READY)
		else:
			_set_backend_state(BackendState.FAILED)
		return started
	_set_backend_state(BackendState.FAILED)
	return false


func _set_backend_state(state: int, error_text: String = "") -> void:
	_backend_state = state
	if state == BackendState.READY and (OS.has_feature("bundled_macos") or OS.has_feature("bundled_windows")):
		print_verbose("Local backend ready at ", ApiClient.get_backend_address())
	if state == BackendState.FAILED:
		_backend_error = error_text
		if _backend_error.is_empty() and ApiClient.has_method("get_start_error"):
			_backend_error = str(ApiClient.get_start_error())
	else:
		_backend_error = ""
	_refresh_backend_ui()
	_update_interactivity()


func _backend_text(state: int) -> String:
	match state:
		BackendState.CHECKING:
			return "正在检测灯灵…"
		BackendState.STARTING:
			return "正在唤醒灯灵…"
		BackendState.READY:
			return "灯灵已就绪"
		BackendState.FAILED:
			return "灯灵未连接 · 点击重试"
		BackendState.OFFLINE:
			return "离线测试模式"
	return ""


func _backend_color(state: int) -> Color:
	match state:
		BackendState.STARTING:
			return MenuStyle.COLOR_AMBER
		BackendState.READY:
			return MenuStyle.COLOR_MINT
		BackendState.FAILED:
			return MenuStyle.COLOR_CORAL
		BackendState.OFFLINE:
			return MenuStyle.COLOR_DIM
	return MenuStyle.COLOR_MUTED


func _backend_tooltip(state: int) -> String:
	match state:
		BackendState.READY:
			var address: String = ApiClient.get_backend_address() if ApiClient.has_method("get_backend_address") else ""
			var detail := "（%s）" % address if not address.is_empty() else ""
			return "本地灯灵服务已连接%s。点击可重新检测。" % detail
		BackendState.STARTING:
			return "正在启动本地 Python / Flask 服务，请稍候…"
		BackendState.FAILED:
			if OS.has_feature("bundled_macos") or OS.has_feature("bundled_windows"):
				return _backend_error if not _backend_error.is_empty() else "请检查游戏包是否完整并重试。"
			if OS.has_feature("windows") and not OS.has_feature("editor"):
				return "请完整解压游戏，保留 exe 旁的 server 文件夹。检查 5000 端口是否被占用后点击重试。"
			if not _backend_error.is_empty():
				return "本地灯灵启动失败：%s\n%s" % [_backend_error, BACKEND_TIMEOUT_HINT]
			return BACKEND_TIMEOUT_HINT
		BackendState.OFFLINE:
			return "离线测试 / 预览模式（DebugHooks.backend_disabled）"
	return "正在检查本地灯灵服务…"


func _refresh_backend_ui() -> void:
	if _status_button == null:
		return
	var color := _backend_color(_backend_state)
	_status_button.text = _backend_text(_backend_state)
	_status_button.tooltip_text = _backend_tooltip(_backend_state)
	_status_button.add_theme_color_override(&"font_color", color)
	_status_button.add_theme_color_override(&"font_hover_color", color.lightened(0.18))
	_status_button.add_theme_color_override(&"font_focus_color", color.lightened(0.18))
	_status_button.add_theme_color_override(&"font_pressed_color", color)
	_status_button.add_theme_color_override(&"font_disabled_color", color)
	_status_dot.color = color


func _update_interactivity() -> void:
	if _start_button == null:
		return
	var locked := _entering or _opened_overlay != null
	for button: Button in [_start_button, _stage_button, _new_button, _settings_button, _credits_button, _quit_button]:
		button.disabled = locked
	_status_button.disabled = locked or _backend_state == BackendState.STARTING or _backend_state == BackendState.OFFLINE
	_status_button.mouse_default_cursor_shape = (
		Control.CURSOR_ARROW if _status_button.disabled else Control.CURSOR_POINTING_HAND
	)


func _on_status_pressed() -> void:
	if _entering or _opened_overlay != null or _backend_state == BackendState.STARTING:
		return
	await _ensure_backend_ready()


# ========== 4. 菜单交互 ==========
func _enter_stage(stage_id: String, new_game: bool = false) -> void:
	if _entering or _opened_overlay != null:
		return
	AudioManager.play_sfx("ui_click")
	_entering = true
	_update_interactivity()
	_refresh_backend_ui()
	var ready: bool = await _ensure_backend_ready()
	if not ready:
		_entering = false
		_update_interactivity()
		_refresh_backend_ui()
		if is_instance_valid(_start_button) and _start_button.is_visible_in_tree():
			_start_button.grab_focus()
		return
	# 淡出后再切场；切场失败则恢复菜单。
	_fade.visible = true
	_fade.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(_fade, "modulate:a", 1.0, START_FADE_SECONDS)
	await tween.finished
	if StageFlow.goto_stage(self, stage_id):
		# 切场成功后、下一场景进入树前再清理手账，连接失败不影响进度。
		if new_game:
			TaskBook.reset()
		else:
			TaskBook.reset_stage(stage_id)
	else:
		_entering = false
		_fade.visible = false
		_update_interactivity()
		_set_backend_state(BackendState.FAILED)
		_start_button.grab_focus()


func _on_stage_select_pressed() -> void:
	if _entering or _opened_overlay != null:
		return
	AudioManager.play_sfx("ui_click")
	_opened_overlay = _selector
	_update_interactivity()
	_selector.open(_stage_button, GameProgress.last_stage_id)


func _on_new_game_pressed() -> void:
	if _entering or _opened_overlay != null:
		return
	AudioManager.play_sfx("ui_click")
	_open_overlay(_confirmation, _new_button)


func _on_settings_pressed() -> void:
	if _entering or _opened_overlay != null:
		return
	AudioManager.play_sfx("ui_click")
	_open_overlay(_settings_overlay, _settings_button)


func _on_credits_pressed() -> void:
	if _entering or _opened_overlay != null:
		return
	AudioManager.play_sfx("ui_click")
	_open_overlay(_credits_overlay, _credits_button)


func _open_overlay(overlay: Control, opener: Control) -> void:
	_opened_overlay = overlay
	_update_interactivity()
	overlay.call("open", opener)


func _on_overlay_closed() -> void:
	_opened_overlay = null
	_update_interactivity()
	_refresh_backend_ui()


func _on_quit_pressed() -> void:
	AudioManager.quit_game()


# ========== 5. 测试/外部只读状态 ==========
func get_backend_state() -> int:
	return _backend_state


func is_backend_ready() -> bool:
	return _backend_state == BackendState.READY


func is_entering() -> bool:
	return _entering
