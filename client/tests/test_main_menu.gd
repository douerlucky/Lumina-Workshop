extends RefCounted

## 主菜单 / 设置覆盖层 / 制作人覆盖层 / 启动自动拉起本地后端的离线集成测试。
##
## · 通过 `change_scene_to_file` 把 main_menu.tscn 设为真正的 current_scene（与游戏启动一致），
##   这样「开始游戏」的 StageFlow.goto_stage 才能走真实的换场路径进入 swan_lake。
## · 用 `support/fake_menu_api.gd` 临时替换 ApiClient autoload 的 script 来模拟
##   探活 / 启动成功 / 启动失败 / 启动在途；不启动 Python、不访问 5000 端口。
## · 模块结束恢复 run_all 安装的 offline_api_stub、场景树、TaskBook、DebugHooks 与
##   临时 GameSettings（测试期间 settings_path 指向临时文件，不写用户真实设置）。
##
## 覆盖：主场景契约与文案、开始/设置/制作人/退出按钮、焦点与键盘导航、
## 设置/制作人覆盖层（ESC / 返回 / 点击 Dim 关闭、焦点归还、互斥禁用、设置项即时生效）、
## 自动启动成功 / 已存活不重复启动 / 失败重试 / 失败态点开始 / 启动中等待 / 离线测试模式、
## 以及 F 键不会打开空手账。

const MENU_SCENE := "res://scenes/ui/main_menu.tscn"
const STAGE1_SCENE := "res://scenes/stages/swan_lake/swan_lake.tscn"
const STAGE1_ID := "swan_lake"
const FAKE_SCRIPT_PATH := "res://tests/support/fake_menu_api.gd"

const STATUS_CHECKING := "正在检测灯灵…"
const STATUS_STARTING := "正在唤醒灯灵…"
const STATUS_READY := "灯灵已就绪"
const STATUS_FAILED := "灯灵未连接 · 点击重试"
const STATUS_OFFLINE := "离线测试模式"

## 与 main_menu.gd 的 BackendState 枚举一致（仅用于按状态轮询/断言）。
const STATE_CHECKING := 0
const STATE_STARTING := 1
const STATE_READY := 2
const STATE_FAILED := 3
const STATE_OFFLINE := 4

var _api: Node
var _hooks: Node
var _tb: Node
var _gs: Node
var _original_api_script: Script
var _fake_script: Script
var _temp_settings_path := ""
var _saved_settings_path := ""
var _saved_fullscreen := false
var _saved_window_size_index := 0
var _saved_show_fps := false
var _saved_settings_digest := ""


func run(h, _runner: SceneTree) -> void:
	h.section("Main menu · preconditions")
	_api = h.tree.root.get_node_or_null("ApiClient")
	_hooks = h.tree.root.get_node_or_null("DebugHooks")
	_tb = h.tree.root.get_node_or_null("TaskBook")
	_gs = h.tree.root.get_node_or_null("GameSettings")
	h.check("menu tests: ApiClient autoload available", _api != null)
	h.check("menu tests: TaskBook autoload available", _tb != null)
	h.check("menu tests: DebugHooks autoload available", _hooks != null)
	h.check("menu tests: GameSettings autoload available", _gs != null)
	_fake_script = load(FAKE_SCRIPT_PATH) as Script
	h.check("menu tests: fake menu ApiClient script loads", _fake_script != null)
	if _api == null or _tb == null or _hooks == null or _gs == null or _fake_script == null:
		await _cleanup(h)
		return
	_original_api_script = _api.get_script()
	h.check("menu tests: ApiClient starts on the offline stub installed by run_all",
		_original_api_script != null
		and str(_original_api_script.resource_path).ends_with("offline_api_stub.gd"),
		str(_original_api_script.resource_path) if _original_api_script != null else "<no script>")
	_setup_temp_settings(h)
	# 前面的场景流转用例会在内存里留下关卡记录；本组验证首次进入的菜单。
	var progress: Node = h.tree.root.get_node("GameProgress")
	var saved_stage: String = progress.last_stage_id
	progress.last_stage_id = ""
	_hooks.reset()
	_tb.reset()
	await h.wait_frames(2)

	await _test_structure(h)
	await _test_autostart_success(h)
	await _test_overlays(h)
	await _test_already_alive(h)
	await _test_failure_retry_and_start(h)
	await _test_start_during_autostart(h)
	await _test_keyboard(h)
	await _test_offline_mode(h)
	await _cleanup(h)
	progress.last_stage_id = saved_stage


# ========== 1. main scene / structure / copy ==========

func _test_structure(h) -> void:
	h.section("Main menu · main scene contract, structure and copy")
	var main_scene: String = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	h.eq("project.godot run/main_scene is the main menu", main_scene, MENU_SCENE)
	var project_source := FileAccess.get_file_as_string("res://project.godot")
	h.check("project.godot declares run/main_scene=\"res://scenes/ui/main_menu.tscn\"",
		project_source.contains("run/main_scene=\"res://scenes/ui/main_menu.tscn\""))
	h.check("main menu scene file exists on disk", ResourceLoader.exists(MENU_SCENE))

	_install_fake(h, true)
	var menu: Control = await _load_menu(h, 4)
	if menu == null:
		h.check("main menu loads as the current scene", false, MENU_SCENE)
		await _teardown_scene(h)
		return
	await _wait_ready(h, menu, 120)

	h.check("the main menu is the current scene", h.tree.current_scene == menu)
	h.eq("the current scene is main_menu.tscn", str(menu.scene_file_path), MENU_SCENE)
	h.eq("menu root node is named MainMenu", str(menu.name), "MainMenu")
	h.check("menu root joins the main_menu group", menu.is_in_group(&"main_menu"))
	h.check("get_first_node_in_group(main_menu) finds the menu", h.tree.get_first_node_in_group(&"main_menu") == menu)
	h.check("menu is not a stage: no Lumina player in the tree", h.tree.get_first_node_in_group("lumina") == null)
	h.check("menu is not a stage: no HUD / Objects nodes",
		menu.get_node_or_null("HUD") == null and menu.get_node_or_null("Objects") == null)

	h.eq("TitleLabel reads The Prompt Game", _label_text(menu, "TitleLabel"), "The Prompt Game")
	h.eq("EyebrowLabel reads LUMINA'S WORKSHOP · 课程版 2.0",
		_squash(_label_text(menu, "EyebrowLabel")), "LUMINA'S WORKSHOP · 课程版 2.0")
	h.eq("SubtitleLabel reads 星灯物语 · 从一句咒语开始", _label_text(menu, "SubtitleLabel"), "星灯物语 · 从一句咒语开始")
	h.eq("TaglineLabel reads 从月夜天鹅湖，走到星灯节庆典广场",
		_label_text(menu, "TaglineLabel"), "从月夜天鹅湖，走到星灯节庆典广场")
	h.contains("HintLabel shows the arrow-key hint", _label_text(menu, "HintLabel"), "↑↓")
	h.contains("HintLabel shows the Enter hint", _label_text(menu, "HintLabel"), "Enter")

	h.check("Backdrop exists, is a Control and is visible", _backdrop_ok(menu))
	h.check("Backdrop fills the viewport", _backdrop_fills(menu))
	var canvas := menu.get_node_or_null("Backdrop/PixelCanvas") as SubViewport
	h.check("title art renders at a fixed pixel size with nearest sampling",
		canvas != null and canvas.size == Vector2i(480, 270)
		and canvas.get_parent().texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST)

	var start_btn: Button = _find(menu, "StartButton") as Button
	var settings_btn: Button = _find(menu, "SettingsButton") as Button
	var credits_btn: Button = _find(menu, "CreditsButton") as Button
	var quit_btn: Button = _find(menu, "QuitButton") as Button
	h.eq("StartButton reads 开始游戏", _button_text(start_btn), "开始游戏")
	h.eq("SettingsButton reads 设置", _button_text(settings_btn), "设置")
	h.eq("CreditsButton reads 制作人团队", _button_text(credits_btn), "制作人团队")
	h.eq("QuitButton reads 退出游戏", _button_text(quit_btn), "退出游戏")
	h.check("StartButton is visible, enabled and clickable", _button_clickable(start_btn))
	h.check("SettingsButton is visible, enabled and clickable", _button_clickable(settings_btn))
	h.check("CreditsButton is visible, enabled and clickable", _button_clickable(credits_btn))
	h.check("QuitButton is visible, enabled and clickable", _button_clickable(quit_btn))

	var focused: bool = await _wait_focus(h, menu, start_btn, 60)
	h.check("StartButton owns the default keyboard focus", focused, _focus_detail(menu))

	var settings_overlay: Control = _find(menu, "SettingsOverlay") as Control
	var credits_overlay: Control = _find(menu, "CreditsOverlay") as Control
	h.check("SettingsOverlay exists as a direct child of the menu",
		settings_overlay != null and settings_overlay.get_parent() == menu)
	h.check("CreditsOverlay exists as a direct child of the menu",
		credits_overlay != null and credits_overlay.get_parent() == menu)
	h.check("both overlays start closed",
		settings_overlay != null and credits_overlay != null
		and not settings_overlay.is_open() and not credits_overlay.is_open())
	var fade: ColorRect = _find(menu, "Fade") as ColorRect
	h.check("Fade overlay exists and starts hidden", fade != null and not fade.visible)
	h.check("BackendStatusHolder and StatusDot exist",
		_find(menu, "BackendStatusHolder") != null and _find(menu, "StatusDot") != null)
	var status_btn: Button = _find(menu, "BackendStatus") as Button
	h.check("BackendStatus exists as a Button", status_btn != null)
	if status_btn != null:
		h.eq("BackendStatus reads 灯灵已就绪 with the already-alive fake", status_btn.text, STATUS_READY)
	h.check("the menu exposes the backend readiness accessors",
		menu.has_method("is_backend_ready") and menu.has_method("get_backend_state") and menu.has_method("is_entering"))

	# TaskBook：主菜单不显示空手账，F 键被 menu 守卫忽略。
	h.check("TaskBook starts closed with no stale stages",
		_tb.is_open() == false and _tb.get_stage_ids().is_empty(), str(_tb.get_stage_ids()))
	await h.send_key(KEY_F)
	await h.wait_frames(3)
	h.check("pressing F on the main menu does not open an empty TaskBook", _tb.is_open() == false)
	h.check("pressing F on the main menu archives no stage", _tb.get_stage_ids().is_empty(), str(_tb.get_stage_ids()))
	h.check("menu is still the current scene after F", h.tree.current_scene == menu)
	h.check("menu does not enter the start flow on its own", not menu.is_entering())
	await _teardown_scene(h)


# ========== 2. autostart: STARTING -> READY ==========

func _test_autostart_success(h) -> void:
	h.section("Main menu · autostart success: STARTING -> READY in a single round")
	_install_fake(h, false, true, 4, true, "模拟启动失败：未找到 Python 3.12")
	var menu: Control = await _load_menu(h, 0)
	if menu == null:
		h.check("menu loads for the autostart success test", false)
		await _teardown_scene(h)
		return
	var status_btn: Button = _find(menu, "BackendStatus") as Button
	var start_btn: Button = _find(menu, "StartButton") as Button

	var saw_starting_state := false
	var saw_starting_text := false
	var saw_status_locked := false
	var saw_starting_after_first_call := false
	for _i in 300:
		if not is_instance_valid(menu):
			break
		var state: int = _backend_state(menu)
		if state == STATE_STARTING and status_btn != null:
			saw_starting_state = true
			if status_btn.text == STATUS_STARTING:
				saw_starting_text = true
			if status_btn.disabled:
				saw_status_locked = true
			if int(_api.start_calls) == 1:
				saw_starting_after_first_call = true
		if menu.is_backend_ready():
			break
		await h.wait_frames(1)

	h.check("autostart: the menu reaches READY", menu.is_backend_ready(), "state=%d" % _backend_state(menu))
	h.eq("autostart: exactly one start_local() round was started", int(_api.start_calls), 1)
	h.eq("autostart: the fake backend becomes alive", bool(_api.alive), true)
	h.eq("autostart: BackendStatus reads 灯灵已就绪",
		status_btn.text if status_btn != null else "", STATUS_READY)
	h.check("autostart: the transient STARTING state is observable", saw_starting_state)
	h.check("autostart: STARTING shows 正在唤醒灯灵…", saw_starting_text)
	h.check("autostart: BackendStatus is locked while STARTING", saw_status_locked)
	h.check("autostart: STARTING follows the first start call", saw_starting_after_first_call)
	h.eq("autostart: fake reports no error after success", str(_api.get_start_error()), "")
	h.check("autostart: fake is no longer starting", not _api.is_starting())
	h.check("autostart: StartButton is enabled once READY", start_btn != null and not start_btn.disabled)
	h.check("autostart: loading the menu did not navigate away",
		h.tree.current_scene == menu and not menu.is_entering())

	# 就绪后 F 仍不能打开手账。
	await h.send_key(KEY_F)
	await h.wait_frames(2)
	h.check("autostart: F still does not open TaskBook once the backend is ready", _tb.is_open() == false)
	h.check("autostart: TaskBook still holds no stages", _tb.get_stage_ids().is_empty())
	await _teardown_scene(h)


# ========== 3. settings & credits overlays ==========

func _test_overlays(h) -> void:
	h.section("Main menu · settings & credits overlays: layout, focus, mutual exclusion, controls")
	_install_fake(h, true)
	var menu: Control = await _load_menu(h, 4)
	if menu == null:
		h.check("menu loads for the overlay test", false)
		await _teardown_scene(h)
		return
	await _wait_ready(h, menu, 120)

	var start_btn: Button = _find(menu, "StartButton") as Button
	var settings_btn: Button = _find(menu, "SettingsButton") as Button
	var credits_btn: Button = _find(menu, "CreditsButton") as Button
	var quit_btn: Button = _find(menu, "QuitButton") as Button
	var status_btn: Button = _find(menu, "BackendStatus") as Button
	var settings_overlay: Control = _find(menu, "SettingsOverlay") as Control
	var credits_overlay: Control = _find(menu, "CreditsOverlay") as Control
	if settings_overlay == null or credits_overlay == null:
		h.check("settings/credits overlay nodes are available", false)
		await _teardown_scene(h)
		return

	# ---- 3.1 Settings open via a real mouse click ----
	await _click_control(h, settings_btn)
	var settings_opened: bool = await h.wait_until(
		func() -> bool: return settings_overlay.is_open(), 30, "settings overlay opens")
	h.check("settings: clicking 设置 opens SettingsOverlay", settings_opened and settings_overlay.visible)
	h.check("settings: CreditsOverlay stays closed while settings is open", not credits_overlay.is_open())
	h.check("settings: all four menu buttons are disabled while the overlay is open",
		start_btn.disabled and settings_btn.disabled and credits_btn.disabled and quit_btn.disabled)
	h.check("settings: BackendStatus is disabled while the overlay is open", status_btn.disabled)
	var settings_back: Button = _find(settings_overlay, "BackButton") as Button
	var settings_focus_ok: bool = await _wait_focus(h, menu, settings_back, 30)
	h.check("settings: BackButton takes focus when the overlay opens", settings_focus_ok, _focus_detail(menu))
	for node_name: String in [
		"Dim", "Panel", "FullscreenToggle", "WindowSizeButton", "FpsToggle",
		"ResetButton", "BackButton", "HintLabel", "NoteLabel",
	]:
		h.check("settings: overlay has %s" % node_name, _find(settings_overlay, node_name) != null)
	h.check("settings: Dim covers the overlay", _dim_covers(settings_overlay))

	var fullscreen_toggle: Button = _find(settings_overlay, "FullscreenToggle") as Button
	var window_size_btn: Button = _find(settings_overlay, "WindowSizeButton") as Button
	var fps_toggle: Button = _find(settings_overlay, "FpsToggle") as Button
	var reset_btn: Button = _find(settings_overlay, "ResetButton") as Button
	var settings_note: Label = _find(settings_overlay, "NoteLabel") as Label
	var settings_hint: Label = _find(settings_overlay, "HintLabel") as Label
	var settings_title: Label = _find(settings_overlay, "SettingsTitle") as Label
	h.eq("settings: overlay title reads 设置", settings_title.text if settings_title != null else "", "设置")
	h.eq("settings: FullscreenToggle reflects fullscreen=false as 关", fullscreen_toggle.text if fullscreen_toggle != null else "", "关")
	h.eq("settings: WindowSizeButton reflects the default 960 × 540",
		window_size_btn.text if window_size_btn != null else "", "960 × 540")
	h.check("settings: WindowSizeButton is enabled in windowed mode", window_size_btn != null and not window_size_btn.disabled)
	h.eq("settings: FpsToggle reflects show_fps=false as 关", fps_toggle.text if fps_toggle != null else "", "关")
	h.contains("settings: NoteLabel explains where settings are persisted",
		settings_note.text if settings_note != null else "", "user://settings.cfg")

	# 设置项即时生效并写盘（此时 GameSettings.settings_path 指向临时文件）。
	await _click_control(h, fullscreen_toggle)
	h.eq("settings: clicking FullscreenToggle turns fullscreen on in GameSettings", bool(_gs.fullscreen), true)
	h.eq("settings: FullscreenToggle text becomes 开", fullscreen_toggle.text, "开")
	h.check("settings: WindowSizeButton becomes disabled while fullscreen", window_size_btn.disabled)
	h.eq("settings: fullscreen change is saved immediately", _cfg_value("fullscreen"), true)
	await _click_control(h, fullscreen_toggle)
	h.eq("settings: clicking FullscreenToggle again turns fullscreen off", bool(_gs.fullscreen), false)
	h.eq("settings: FullscreenToggle text returns to 关", fullscreen_toggle.text, "关")
	h.check("settings: WindowSizeButton is re-enabled in windowed mode", not window_size_btn.disabled)
	h.eq("settings: turning fullscreen off is saved immediately", _cfg_value("fullscreen"), false)

	await _click_control(h, window_size_btn)
	h.eq("settings: clicking WindowSizeButton cycles to 1440 × 810", window_size_btn.text, "1440 × 810")
	h.eq("settings: GameSettings.window_size_index follows the click", int(_gs.window_size_index), 1)
	h.eq("settings: GameSettings.current_window_size() follows the click", _gs.current_window_size(), Vector2i(1440, 810))
	h.eq("settings: window size change is saved immediately", _cfg_value("window_size_index"), 1)
	await _click_control(h, window_size_btn)
	h.eq("settings: a second click cycles to 1920 × 1080", window_size_btn.text, "1920 × 1080")
	h.eq("settings: window_size_index follows the second click", int(_gs.window_size_index), 2)

	await _click_control(h, fps_toggle)
	h.eq("settings: clicking FpsToggle enables show_fps", bool(_gs.show_fps), true)
	h.eq("settings: FpsToggle text becomes 开", fps_toggle.text, "开")
	h.check("settings: clicking FpsToggle shows the FPS label immediately",
		_gs.get_fps_label() != null and _gs.get_fps_label().visible)
	h.eq("settings: show_fps change is saved immediately", _cfg_value("show_fps"), true)

	await _click_control(h, reset_btn)
	h.check("settings: ResetButton restores defaults",
		bool(_gs.fullscreen) == false and int(_gs.window_size_index) == 0 and bool(_gs.show_fps) == false)
	h.eq("settings: ResetButton refreshes FullscreenToggle text", fullscreen_toggle.text, "关")
	h.eq("settings: ResetButton refreshes WindowSizeButton text", window_size_btn.text, "960 × 540")
	h.eq("settings: ResetButton refreshes FpsToggle text", fps_toggle.text, "关")
	h.eq("settings: ResetButton shows the reset confirmation hint",
		settings_hint.text if settings_hint != null else "", "已恢复默认设置")
	h.check("settings: ResetButton hides the FPS label", _gs.get_fps_label() != null and _gs.get_fps_label().visible == false)
	h.check("settings: ResetButton persists defaults to disk",
		_cfg_value("fullscreen") == false and _cfg_value("window_size_index") == 0 and _cfg_value("show_fps") == false)
	h.check("settings: the overlay stays open while its controls are used", settings_overlay.is_open())
	h.check("settings: the overlay remains the only open overlay", not credits_overlay.is_open())

	# 返回按钮关闭 + 焦点回到 SettingsButton。
	await _click_control(h, settings_back)
	var settings_closed: bool = await h.wait_until(
		func() -> bool: return not settings_overlay.is_open(), 30, "settings overlay closes")
	h.check("settings: clicking BackButton closes SettingsOverlay", settings_closed and not settings_overlay.visible)
	h.check("settings: menu buttons are re-enabled after closing",
		not start_btn.disabled and not settings_btn.disabled and not credits_btn.disabled and not quit_btn.disabled)
	h.check("settings: BackendStatus is re-enabled after closing", not status_btn.disabled)
	var focus_back: bool = await _wait_focus(h, menu, settings_btn, 30)
	h.check("settings: closing returns focus to SettingsButton", focus_back, _focus_detail(menu))
	h.eq("settings: backend state is unchanged by the overlay", _backend_state(menu), STATE_READY)

	# ---- 3.2 Credits open via a real mouse click ----
	await _click_control(h, credits_btn)
	var credits_opened: bool = await h.wait_until(
		func() -> bool: return credits_overlay.is_open(), 30, "credits overlay opens")
	h.check("credits: clicking 制作人团队 opens CreditsOverlay", credits_opened and credits_overlay.visible)
	h.check("credits: SettingsOverlay stays closed", not settings_overlay.is_open())
	h.check("credits: menu buttons are disabled while CreditsOverlay is open",
		start_btn.disabled and settings_btn.disabled and credits_btn.disabled and quit_btn.disabled)
	h.check("credits: BackendStatus is disabled while CreditsOverlay is open", status_btn.disabled)
	var credits_back: Button = _find(credits_overlay, "BackButton") as Button
	var credits_focus_ok: bool = await _wait_focus(h, menu, credits_back, 30)
	h.check("credits: BackButton takes focus when the overlay opens", credits_focus_ok, _focus_detail(menu))
	for node_name: String in ["Dim", "Panel", "Scroll", "CreditsContent", "BackButton"]:
		h.check("credits: overlay has %s" % node_name, _find(credits_overlay, node_name) != null)
	h.check("credits: Scroll is a ScrollContainer", _find(credits_overlay, "Scroll") is ScrollContainer)
	var credits_text: String = h.collect_text(credits_overlay)
	for needle: String in [
		"制作人团队", "CREDITS", "Lancang-hzau", "douer_lucky", "技术支持",
		"字体与素材", "Godot 4.8", "Fusion Pixel", "docs/CREDITS.md", "特别感谢",
	]:
		h.contains("credits: content mentions %s" % needle, credits_text, needle)
	h.contains("credits: content credits the producers", credits_text, "制作人")
	h.check("credits: Dim covers the overlay", _dim_covers(credits_overlay))

	# ESC 关闭 + 焦点回到 CreditsButton。
	await h.send_key(KEY_ESCAPE)
	var credits_esc_closed: bool = await h.wait_until(
		func() -> bool: return not credits_overlay.is_open(), 60, "ESC closes credits")
	h.check("credits: ESC closes CreditsOverlay", credits_esc_closed and not credits_overlay.visible)
	h.check("credits: menu buttons are re-enabled after ESC",
		not start_btn.disabled and not credits_btn.disabled and not settings_btn.disabled)
	h.check("credits: BackendStatus is re-enabled after ESC", not status_btn.disabled)
	h.check("credits: focus returns to CreditsButton after ESC",
		_focus_owner(menu) == credits_btn, _focus_detail(menu))

	# 重新打开后点击 Dim 遮罩关闭 + 焦点回到 CreditsButton。
	await _click_control(h, credits_btn)
	var credits_reopened: bool = await h.wait_until(
		func() -> bool: return credits_overlay.is_open(), 30, "credits overlay reopens")
	h.check("credits: CreditsButton reopens the overlay after ESC", credits_reopened)
	var credits_dim: Control = _find(credits_overlay, "Dim") as Control
	if credits_dim != null:
		var dim_rect: Rect2 = credits_dim.get_global_rect()
		await _click_point(h, dim_rect.position + Vector2(8.0, 8.0))
	var credits_dim_closed: bool = await h.wait_until(
		func() -> bool: return not credits_overlay.is_open(), 60, "clicking Dim closes credits")
	h.check("credits: clicking the Dim backdrop closes CreditsOverlay",
		credits_dim_closed and not credits_overlay.visible)
	h.check("credits: menu buttons are re-enabled after clicking Dim",
		not start_btn.disabled and not credits_btn.disabled)
	h.check("credits: focus returns to CreditsButton after clicking Dim",
		_focus_owner(menu) == credits_btn, _focus_detail(menu))
	h.check("credits: clicking Dim did not open SettingsOverlay", not settings_overlay.is_open())
	h.eq("credits: backend state is unchanged by the overlay", _backend_state(menu), STATE_READY)
	await _teardown_scene(h)


# ========== 4. already alive backend ==========

func _test_already_alive(h) -> void:
	h.section("Main menu · an already-alive backend is reused without start_local()")
	_install_fake(h, true)
	var menu: Control = await _load_menu(h, 3)
	if menu == null:
		h.check("menu loads for the already-alive test", false)
		await _teardown_scene(h)
		return
	var ready: bool = await _wait_ready(h, menu, 120)
	var status_btn: Button = _find(menu, "BackendStatus") as Button
	var start_btn: Button = _find(menu, "StartButton") as Button
	h.check("already-alive: the menu reaches READY", ready)
	h.eq("already-alive: no start_local() call is made", int(_api.start_calls), 0)
	h.check("already-alive: the backend was probed at least once", int(_api.alive_calls) >= 1,
		"alive_calls=%d" % int(_api.alive_calls))
	h.eq("already-alive: BackendStatus reads 灯灵已就绪",
		status_btn.text if status_btn != null else "", STATUS_READY)
	h.check("already-alive: the fake backend remains alive", bool(_api.alive))
	h.check("already-alive: StartButton is enabled", start_btn != null and not start_btn.disabled)
	h.check("already-alive: the menu is still the current scene", h.tree.current_scene == menu)
	h.check("already-alive: TaskBook stays empty", _tb.get_stage_ids().is_empty() and not _tb.is_open())
	await _teardown_scene(h)


# ========== 5. failure -> retry -> start ==========

func _test_failure_retry_and_start(h) -> void:
	h.section("Main menu · failed autostart, failure-state Start, retry and successful Start")
	var error_text := "模拟启动失败：未找到可用的 Python 3.12 解释器。"
	_install_fake(h, false, false, 2, true, error_text)
	var menu: Control = await _load_menu(h, 0)
	if menu == null:
		h.check("menu loads for the failure/retry test", false)
		await _teardown_scene(h)
		return
	var status_btn: Button = _find(menu, "BackendStatus") as Button
	var start_btn: Button = _find(menu, "StartButton") as Button
	var settings_btn: Button = _find(menu, "SettingsButton") as Button

	var failed: bool = await h.wait_until(
		func() -> bool: return _backend_state(menu) == STATE_FAILED and not menu.is_entering(),
		300, "menu autostart FAILED")
	h.check("failure: autostart settles in the FAILED state", failed, "state=%d" % _backend_state(menu))
	h.eq("failure: exactly one start attempt was made", int(_api.start_calls), 1)
	h.eq("failure: BackendStatus reads 灯灵未连接 · 点击重试",
		status_btn.text if status_btn != null else "", STATUS_FAILED)
	h.check("failure: is_backend_ready() is false", not menu.is_backend_ready())
	h.check("failure: is_entering() is false after the failed autostart", not menu.is_entering())
	h.eq("failure: the fake exposes a readable start error", str(_api.get_start_error()), error_text)
	h.check("failure: status tooltip gives recovery guidance (Python / retry)",
		status_btn != null and status_btn.tooltip_text.contains("Python") and status_btn.tooltip_text.contains("重试"),
		status_btn.tooltip_text if status_btn != null else "")
	h.contains("failure: status tooltip surfaces the readable start error",
		status_btn.tooltip_text if status_btn != null else "", error_text)
	h.check("failure: BackendStatus stays clickable for retry", status_btn != null and not status_btn.disabled)
	h.check("failure: StartButton stays clickable in the failed state", start_btn != null and not start_btn.disabled)
	h.check("failure: the menu is still the current scene", h.tree.current_scene == menu and not menu.is_entering())

	# 失败态点击「开始游戏」：应留在菜单并再次显示失败（不进入关卡）。
	await _click_control(h, start_btn)
	var failed_start: bool = await h.wait_until(
		func() -> bool: return int(_api.start_calls) == 2 and not menu.is_entering() and _backend_state(menu) == STATE_FAILED,
		300, "failure-state Start settles back to FAILED")
	h.check("failure-state Start: a new attempt ran and settled back to FAILED", failed_start,
		"calls=%d state=%d entering=%s" % [int(_api.start_calls), _backend_state(menu), str(menu.is_entering())])
	h.check("failure-state Start: the menu stays the current scene",
		h.tree.current_scene == menu and str(menu.scene_file_path) == MENU_SCENE)
	h.eq("failure-state Start: BackendStatus still reads 灯灵未连接 · 点击重试",
		status_btn.text if status_btn != null else "", STATUS_FAILED)
	h.check("failure-state Start: is_backend_ready() stays false", not menu.is_backend_ready())
	h.check("failure-state Start: buttons are re-enabled for another attempt",
		start_btn != null and not start_btn.disabled and settings_btn != null and not settings_btn.disabled)
	var fade: ColorRect = _find(menu, "Fade") as ColorRect
	h.check("failure-state Start: the fade overlay is not left visible", fade != null and not fade.visible)
	var focus_after_fail: bool = await _wait_focus(h, menu, start_btn, 30)
	h.check("failure-state Start: focus returns to StartButton", focus_after_fail, _focus_detail(menu))
	h.eq("failure-state Start: no new stage was archived", _tb.get_stage_ids(), [])

	# 把 fake 改为“下一轮成功”，点击 BackendStatus 重试 → READY。
	_api.start_result = true
	await _click_control(h, status_btn)
	var retried: bool = await h.wait_until(
		func() -> bool: return menu.is_backend_ready(), 300, "BackendStatus retry reaches READY")
	h.check("retry: clicking BackendStatus retries and reaches READY", retried,
		"state=%d calls=%d" % [_backend_state(menu), int(_api.start_calls)])
	h.eq("retry: a new start round was started for the retry", int(_api.start_calls), 3)
	h.eq("retry: the fake backend becomes alive", bool(_api.alive), true)
	h.eq("retry: BackendStatus reads 灯灵已就绪", status_btn.text if status_btn != null else "", STATUS_READY)
	h.eq("retry: success clears the fake start error", str(_api.get_start_error()), "")
	h.check("retry: the READY tooltip shows the active port instead of the old error",
		status_btn != null and not status_btn.tooltip_text.contains("模拟启动失败") and status_btn.tooltip_text.contains("127.0.0.1:53218"),
		status_btn.tooltip_text if status_btn != null else "")
	h.check("retry: BackendStatus is re-enabled after READY", status_btn != null and not status_btn.disabled)
	h.check("retry: StartButton stays enabled after READY", start_btn != null and not start_btn.disabled)
	h.check("retry: the menu is still the current scene", h.tree.current_scene == menu)

	# 成功后点击 Start：进入 swan_lake 第一关，TaskBook 登记，菜单被换场释放。
	await _click_control(h, start_btn)
	var entered: bool = await h.wait_until(func() -> bool: return _scene_is(h, STAGE1_SCENE), 600, "Start after retry loads swan_lake")
	h.check("successful Start: clicking StartButton loads swan_lake.tscn", entered)
	if entered:
		await h.wait_frames(5)
		await h.wait_physics(4)
		var stage: Node = h.tree.current_scene
		h.check("successful Start: swan_lake is the current scene",
			stage != null and is_instance_valid(stage) and str(stage.scene_file_path) == STAGE1_SCENE)
		h.eq("successful Start: TaskBook registers swan_lake as the current stage",
			_tb.get_current_stage_id(), STAGE1_ID)
		h.eq("successful Start: TaskBook holds only the fresh swan_lake stage", _tb.get_stage_ids(), [STAGE1_ID])
		h.check("successful Start: the menu group is gone after the transition",
			h.tree.get_first_node_in_group(&"main_menu") == null)
		h.check("successful Start: the old menu node has been freed", not is_instance_valid(menu))
		h.eq("successful Start: no additional backend round was started by Start", int(_api.start_calls), 3)
		h.check("successful Start: TaskBook stays closed after entering the stage", _tb.is_open() == false)
	await _teardown_scene(h)


# ========== 6. Start while autostart is in flight ==========

func _test_start_during_autostart(h) -> void:
	h.section("Main menu · Start waits for the in-flight autostart round (one shared start)")
	_install_fake(h, false, true, 8)
	var menu: Control = await _load_menu(h, 0)
	if menu == null:
		h.check("menu loads for the Start-during-autostart test", false)
		await _teardown_scene(h)
		return
	var start_btn: Button = _find(menu, "StartButton") as Button
	var settings_btn: Button = _find(menu, "SettingsButton") as Button
	var credits_btn: Button = _find(menu, "CreditsButton") as Button
	var initial_state: int = _backend_state(menu)
	h.check("start-wait: autostart is still in flight when Start is emitted",
		not menu.is_backend_ready() and (initial_state == STATE_CHECKING or initial_state == STATE_STARTING or _api.is_starting()),
		"state=%d starting=%s" % [initial_state, str(_api.is_starting())])

	start_btn.pressed.emit()
	h.check("start-wait: Start marks the menu as entering", menu.is_entering())
	h.check("start-wait: Start locks the menu buttons while waiting",
		start_btn.disabled and settings_btn.disabled and credits_btn.disabled)

	var entered: bool = await h.wait_until(func() -> bool: return _scene_is(h, STAGE1_SCENE), 900, "Start waits for the same round and loads swan_lake")
	h.check("start-wait: Start waits for the in-flight round and loads swan_lake", entered)
	h.eq("start-wait: no extra start_local() call was made (one shared round)", int(_api.start_calls), 1)
	h.check("start-wait: the fake backend is alive after the shared round", bool(_api.alive))
	if entered:
		await h.wait_frames(5)
		await h.wait_physics(4)
		var stage: Node = h.tree.current_scene
		h.check("start-wait: swan_lake is the current scene",
			stage != null and is_instance_valid(stage) and str(stage.scene_file_path) == STAGE1_SCENE)
		h.eq("start-wait: TaskBook registers swan_lake", _tb.get_current_stage_id(), STAGE1_ID)
		h.eq("start-wait: TaskBook holds only swan_lake", _tb.get_stage_ids(), [STAGE1_ID])
		h.check("start-wait: the menu group is gone after the transition",
			h.tree.get_first_node_in_group(&"main_menu") == null)
		h.check("start-wait: no second backend round was started after the transition", int(_api.start_calls) == 1)
	await _teardown_scene(h)


# ========== 7. real keyboard: focus, arrows, Enter, Esc ==========

func _test_keyboard(h) -> void:
	h.section("Main menu · keyboard focus ring, arrow navigation, Enter and Esc")
	_install_fake(h, true)
	var menu: Control = await _load_menu(h, 4)
	if menu == null:
		h.check("menu loads for the keyboard test", false)
		await _teardown_scene(h)
		return
	await _wait_ready(h, menu, 120)
	var start_btn: Button = _find(menu, "StartButton") as Button
	var settings_btn: Button = _find(menu, "SettingsButton") as Button
	var credits_btn: Button = _find(menu, "CreditsButton") as Button
	var quit_btn: Button = _find(menu, "QuitButton") as Button
	var settings_overlay: Control = _find(menu, "SettingsOverlay") as Control
	var credits_overlay: Control = _find(menu, "CreditsOverlay") as Control

	var initial_focus: bool = await _wait_focus(h, menu, start_btn, 60)
	h.check("keyboard: StartButton owns the initial focus", initial_focus, _focus_detail(menu))

	var select_btn: Button = _find(menu, "StageSelectButton") as Button
	await h.send_key(KEY_DOWN)
	h.check("keyboard: ui_down moves focus from Start to Stage Select",
		_focus_owner(menu) == select_btn, _focus_detail(menu))
	await h.send_key(KEY_DOWN)
	h.check("keyboard: ui_down moves focus from Stage Select to Settings",
		_focus_owner(menu) == settings_btn, _focus_detail(menu))
	await h.send_key(KEY_RIGHT)
	h.check("keyboard: ui_right moves focus from Settings to Credits",
		_focus_owner(menu) == credits_btn, _focus_detail(menu))
	await h.send_key(KEY_DOWN)
	h.check("keyboard: ui_down moves focus from Credits to Quit",
		_focus_owner(menu) == quit_btn, _focus_detail(menu))
	await h.send_key(KEY_UP)
	h.check("keyboard: ui_up moves focus from Quit back to Settings",
		_focus_owner(menu) == settings_btn, _focus_detail(menu))

	# Enter on the focused SettingsButton opens the overlay; Esc closes and restores focus.
	await h.send_key(KEY_ENTER)
	var settings_by_key: bool = await h.wait_until(
		func() -> bool: return settings_overlay.is_open(), 60, "Enter opens SettingsOverlay")
	h.check("keyboard: Enter on the focused SettingsButton opens SettingsOverlay", settings_by_key)
	var settings_back: Button = _find(settings_overlay, "BackButton") as Button
	var overlay_focus: bool = await _wait_focus(h, menu, settings_back, 30)
	h.check("keyboard: the settings overlay takes focus (BackButton)", overlay_focus, _focus_detail(menu))
	await h.send_key(KEY_ESCAPE)
	var settings_esc_closed: bool = await h.wait_until(
		func() -> bool: return not settings_overlay.is_open(), 60, "Esc closes SettingsOverlay")
	h.check("keyboard: Esc closes SettingsOverlay", settings_esc_closed)
	h.check("keyboard: Esc returns focus to SettingsButton",
		_focus_owner(menu) == settings_btn, _focus_detail(menu))

	await h.send_key(KEY_RIGHT)
	await h.send_key(KEY_ENTER)
	var credits_by_key: bool = await h.wait_until(
		func() -> bool: return credits_overlay.is_open(), 60, "Enter opens CreditsOverlay")
	h.check("keyboard: Enter on the focused CreditsButton opens CreditsOverlay", credits_by_key)
	await h.send_key(KEY_ESCAPE)
	var credits_esc_closed: bool = await h.wait_until(
		func() -> bool: return not credits_overlay.is_open(), 60, "Esc closes CreditsOverlay")
	h.check("keyboard: Esc closes CreditsOverlay", credits_esc_closed)
	h.check("keyboard: Esc returns focus to CreditsButton",
		_focus_owner(menu) == credits_btn, _focus_detail(menu))

	# Back to StartButton and press real Enter -> first stage.
	await h.send_key(KEY_LEFT)
	h.check("keyboard: ui_left moves focus back to Settings",
		_focus_owner(menu) == settings_btn, _focus_detail(menu))
	await h.send_key(KEY_UP)
	h.check("keyboard: ui_up moves focus back to the stage selector",
		_focus_owner(menu) == select_btn, _focus_detail(menu))
	await h.send_key(KEY_UP)
	h.check("keyboard: ui_up moves focus back to StartButton",
		_focus_owner(menu) == start_btn, _focus_detail(menu))
	await h.send_key(KEY_ENTER)
	var entered: bool = await h.wait_until(func() -> bool: return _scene_is(h, STAGE1_SCENE), 900, "Enter on StartButton loads swan_lake")
	h.check("keyboard: Enter on the focused StartButton loads swan_lake", entered)
	h.eq("keyboard: keyboard start does not invoke start_local() on an alive backend", int(_api.start_calls), 0)
	if entered:
		await h.wait_frames(5)
		await h.wait_physics(4)
		h.check("keyboard: swan_lake is the current scene after Enter",
			h.tree.current_scene != null and str(h.tree.current_scene.scene_file_path) == STAGE1_SCENE)
		h.eq("keyboard: TaskBook registers swan_lake after Enter", _tb.get_current_stage_id(), STAGE1_ID)
		h.eq("keyboard: TaskBook holds only swan_lake after Enter", _tb.get_stage_ids(), [STAGE1_ID])
	await _teardown_scene(h)


# ========== 8. offline test mode ==========

func _test_offline_mode(h) -> void:
	h.section("Main menu · offline test mode (DebugHooks.backend_disabled + offline stub)")
	_restore_offline_stub()
	h.check("offline: DebugHooks hooks are active in this debug build", _hooks.is_enabled())
	_hooks.backend_disabled = true
	await h.wait_frames(2)
	h.check("offline: DebugHooks.backend_disabled is set",
		_hooks.backend_disabled == true and _hooks.is_backend_disabled())

	var menu: Control = await _load_menu(h, 4)
	if menu == null:
		h.check("menu loads for the offline-mode test", false)
		_hooks.reset()
		await _teardown_scene(h)
		return
	var status_btn: Button = _find(menu, "BackendStatus") as Button
	var start_btn: Button = _find(menu, "StartButton") as Button
	var offline_ready: bool = await h.wait_until(
		func() -> bool: return _backend_state(menu) == STATE_OFFLINE, 120, "menu enters OFFLINE state")
	h.check("offline: the menu enters the OFFLINE state on load", offline_ready,
		"state=%d" % _backend_state(menu))
	h.eq("offline: BackendStatus reads 离线测试模式",
		status_btn.text if status_btn != null else "", STATUS_OFFLINE)
	h.check("offline: is_backend_ready() is false in offline mode", not menu.is_backend_ready())
	h.check("offline: is_entering() is false in offline mode", not menu.is_entering())
	h.check("offline: BackendStatus retry is disabled in offline mode", status_btn != null and status_btn.disabled)
	h.check("offline: StartButton is enabled in offline mode", start_btn != null and not start_btn.disabled)
	var stub_calls: Array = _api.get("calls") if _api.get("calls") is Array else []
	h.check("offline: loading the menu makes no backend request", stub_calls.is_empty(), str(stub_calls))

	await _click_control(h, start_btn)
	var entered: bool = await h.wait_until(func() -> bool: return _scene_is(h, STAGE1_SCENE), 900, "offline Start loads swan_lake")
	h.check("offline: clicking Start enters swan_lake without a backend", entered)
	if entered:
		await h.wait_frames(5)
		await h.wait_physics(4)
		var stage: Node = h.tree.current_scene
		h.check("offline: swan_lake is the current scene",
			stage != null and is_instance_valid(stage) and str(stage.scene_file_path) == STAGE1_SCENE)
		h.eq("offline: swan_lake registers in TaskBook", _tb.get_current_stage_id(), STAGE1_ID)
		h.eq("offline: TaskBook holds only swan_lake", _tb.get_stage_ids(), [STAGE1_ID])
		stub_calls = _api.get("calls") if _api.get("calls") is Array else []
		h.check("offline: swan_lake _ready makes no backend request", stub_calls.is_empty(), str(stub_calls))
	await _teardown_scene(h)
	_hooks.reset()
	await h.wait_frames(2)
	h.check("offline: DebugHooks reset after the offline run",
		_hooks.backend_disabled == false and _hooks.fast_animations == false)
	h.check("offline: offline stub still reports no backend after the run",
		await _offline_stub_alive_probe(h) == false)


# ========== shared helpers ==========

func _install_fake(h, alive: bool, start_result: bool = true, delay_frames: int = 0,
		can_start: bool = true, error_text: String = "") -> Node:
	if _api.get_script() != _fake_script:
		_api.set_script(_fake_script)
	_api.reset_for_test()
	_api.alive = alive
	_api.start_result = start_result
	_api.start_delay_frames = delay_frames
	_api.can_start = can_start
	if not error_text.is_empty():
		_api.start_error = error_text
	return _api


func _restore_offline_stub() -> void:
	if _api == null or not is_instance_valid(_api):
		return
	if _api.has_method("reset_for_test"):
		_api.reset_for_test()
	if _original_api_script != null and _api.get_script() != _original_api_script:
		_api.set_script(_original_api_script)
	_normalize_offline_stub()


## set_script 换回 offline stub 后，显式把 stub 的可变状态归零，保证后续模块的离线语义。
func _normalize_offline_stub() -> void:
	if _api == null or not is_instance_valid(_api):
		return
	if _original_api_script == null:
		return
	if not str(_original_api_script.resource_path).ends_with("offline_api_stub.gd"):
		return
	_api.set("alive", false)
	_api.set("scripted", {})
	_api.set("calls", [])
	_api.set("response_frames", 1)


func _load_menu(h, settle_frames: int = 2) -> Control:
	if h.tree.current_scene != null:
		await _free_current_scene(h)
	var err: int = h.tree.change_scene_to_file(MENU_SCENE)
	if err != OK:
		print("  (change_scene_to_file(%s) failed: %d)" % [MENU_SCENE, err])
		return null
	var ok: bool = await h.wait_until(
		func() -> bool:
			var current: Node = h.tree.current_scene
			return current != null and is_instance_valid(current) and str(current.scene_file_path) == MENU_SCENE,
		300, "menu scene becomes current")
	if not ok:
		return null
	if settle_frames > 0:
		await h.wait_frames(settle_frames)
	return h.tree.current_scene as Control


func _free_current_scene(h) -> void:
	var current: Node = h.tree.current_scene
	if current != null and is_instance_valid(current):
		current.queue_free()
		await h.wait_frames(3)
		h.tree.current_scene = null
	# 防御：若上一次换场没有把菜单当作 current_scene 释放，别让它留在树里污染 main_menu 组。
	var stray: Node = h.tree.get_first_node_in_group(&"main_menu")
	if stray != null and is_instance_valid(stray):
		stray.queue_free()
		await h.wait_frames(2)
	await h.wait_frames(1)
	h.tree.paused = false


func _teardown_scene(h) -> void:
	if _api != null and is_instance_valid(_api) and _api.has_method("is_starting"):
		await h.wait_until(func() -> bool: return not _api.is_starting(), 240, "fake start round settles")
	await _free_current_scene(h)
	if _api != null and is_instance_valid(_api) and _api.has_method("reset_for_test"):
		_api.reset_for_test()
	if _tb != null:
		_tb.reset()
	if _hooks != null:
		_hooks.reset()
	await h.wait_frames(2)


func _wait_ready(h, menu: Node, max_frames: int = 240) -> bool:
	return await h.wait_until(
		func() -> bool:
			return is_instance_valid(menu) and menu.is_backend_ready() == true,
		max_frames, "menu backend READY")


func _scene_is(h, path: String) -> bool:
	var current: Node = h.tree.current_scene
	return current != null and is_instance_valid(current) and str(current.scene_file_path) == path


func _backend_state(menu: Node) -> int:
	if menu == null or not is_instance_valid(menu):
		return -1
	return int(menu.get_backend_state())


func _find(root: Node, node_name: String) -> Node:
	if root == null or not is_instance_valid(root):
		return null
	return root.find_child(node_name, true, false)


func _label_text(menu: Node, node_name: String) -> String:
	var node: Node = _find(menu, node_name)
	if node is Label:
		return (node as Label).text
	if node is Button:
		return (node as Button).text
	return ""


func _button_text(button: Button) -> String:
	return button.text if button != null else ""


func _squash(text: String) -> String:
	return " ".join(text.strip_edges().split(" ", false))


func _button_clickable(button: Button) -> bool:
	if button == null or not is_instance_valid(button):
		return false
	var rect: Rect2 = button.get_global_rect()
	return button.is_visible_in_tree() and not button.disabled \
		and button.focus_mode != Control.FOCUS_NONE \
		and button.mouse_filter != Control.MOUSE_FILTER_IGNORE \
		and rect.size.x > 0.0 and rect.size.y > 0.0


func _backdrop_ok(menu: Node) -> bool:
	var backdrop: Node = menu.get_node_or_null("Backdrop")
	return backdrop != null and backdrop is Control and (backdrop as Control).visible


func _backdrop_fills(menu: Node) -> bool:
	var backdrop: Control = menu.get_node_or_null("Backdrop") as Control
	if backdrop == null:
		return false
	var view_rect: Rect2 = menu.get_viewport_rect()
	var rect: Rect2 = backdrop.get_global_rect()
	return rect.position.x <= 1.0 and rect.position.y <= 1.0 \
		and rect.size.x >= view_rect.size.x - 1.0 and rect.size.y >= view_rect.size.y - 1.0


func _dim_covers(overlay: Control) -> bool:
	var dim: Control = _find(overlay, "Dim") as Control
	if dim == null or not dim.visible:
		return false
	var view_rect: Rect2 = overlay.get_viewport_rect()
	var rect: Rect2 = dim.get_global_rect()
	return rect.position.x <= 1.0 and rect.position.y <= 1.0 \
		and rect.size.x >= view_rect.size.x - 1.0 and rect.size.y >= view_rect.size.y - 1.0


func _focus_owner(menu: Node) -> Control:
	if menu == null or not is_instance_valid(menu):
		return null
	return menu.get_viewport().gui_get_focus_owner()


func _focus_detail(menu: Node) -> String:
	var owner: Control = _focus_owner(menu)
	return "focus=%s" % (str(owner.name) if owner != null else "<null>")


func _wait_focus(h, menu: Node, control: Control, max_frames: int = 60) -> bool:
	if menu == null or not is_instance_valid(menu) or control == null:
		return false
	return await h.wait_until(
		func() -> bool:
			return is_instance_valid(menu) and is_instance_valid(control) \
				and menu.get_viewport().gui_get_focus_owner() == control,
		max_frames, "focus on %s" % str(control.name))


func _click_control(h, control: Control) -> bool:
	if control == null or not is_instance_valid(control) or not control.is_visible_in_tree():
		return false
	var rect: Rect2 = control.get_global_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return false
	await _click_point(h, rect.get_center())
	return true


## 经由根 Viewport 注入真实的鼠标按下/抬起事件（不走 Button.pressed.emit()），
## 坐标使用 viewport 逻辑坐标（push_input in_local_coords=true）。
func _click_point(h, pos: Vector2) -> void:
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = pos
	down.global_position = pos
	h.tree.root.push_input(down, true)
	await h.wait_frames(2)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	up.global_position = pos
	h.tree.root.push_input(up, true)
	await h.wait_frames(2)


func _offline_stub_alive_probe(h) -> bool:
	if _api == null or not is_instance_valid(_api) or not _api.has_method("is_backend_alive"):
		return true
	var alive: bool = await _api.is_backend_alive()
	return alive


# ---------- settings isolation ----------

func _setup_temp_settings(h) -> void:
	_saved_settings_path = str(_gs.settings_path)
	_saved_fullscreen = bool(_gs.fullscreen)
	_saved_window_size_index = int(_gs.window_size_index)
	_saved_show_fps = bool(_gs.show_fps)
	_saved_settings_digest = _file_state(_saved_settings_path)
	_temp_settings_path = "user://test_main_menu_settings_%d.cfg" % OS.get_process_id()
	_remove_path(_temp_settings_path)
	_gs.settings_path = _temp_settings_path
	_gs.load_settings()
	_gs._apply_fps_overlay()
	_gs.apply_video_settings()


func _restore_settings() -> void:
	if _gs == null or not is_instance_valid(_gs):
		return
	_gs.settings_path = _saved_settings_path
	_gs.load_settings()
	_gs._apply_fps_overlay()
	_gs.apply_video_settings()


func _cfg_value(key: String) -> Variant:
	var config := ConfigFile.new()
	if config.load(_temp_settings_path) != OK:
		return "<unreadable>"
	return config.get_value("display", key, "<missing>")


func _abs(path: String) -> String:
	if path.begins_with("user://") or path.begins_with("res://"):
		return ProjectSettings.globalize_path(path)
	return path


func _remove_path(path: String) -> void:
	var abs_path := _abs(path)
	if FileAccess.file_exists(abs_path):
		DirAccess.remove_absolute(abs_path)


func _file_state(path: String) -> String:
	var abs_path := _abs(path)
	if not FileAccess.file_exists(abs_path):
		return "<missing>"
	var content := FileAccess.get_file_as_string(abs_path)
	return "len=%d sha256=%s" % [content.length(), content.sha256_text()]


# ========== cleanup ==========

func _cleanup(h) -> void:
	h.section("Main menu · cleanup and state restore")
	await _teardown_scene(h)
	if _api != null and is_instance_valid(_api):
		if _original_api_script != null and _api.get_script() != _original_api_script:
			if _api.has_method("reset_start_state_for_tests"):
				_api.reset_start_state_for_tests()
			_api.set_script(_original_api_script)
		_normalize_offline_stub()
		if _api.has_method("reset_start_state_for_tests"):
			_api.reset_start_state_for_tests()
		h.check("cleanup: ApiClient script restored to the original offline stub",
			_original_api_script != null and _api.get_script() == _original_api_script)
		h.check("cleanup: offline stub is back in its pristine state",
			_api.get("alive") == false and _api.get("calls") is Array and (_api.get("calls") as Array).is_empty())
	if _hooks != null:
		_hooks.reset()
		h.check("cleanup: DebugHooks reset",
			_hooks.backend_disabled == false and _hooks.fast_animations == false)
	if _tb != null:
		_tb.reset()
		h.check("cleanup: TaskBook reset and closed",
			_tb.is_open() == false and _tb.get_stage_ids().is_empty())
	if _gs != null and is_instance_valid(_gs):
		_restore_settings()
		h.eq("cleanup: GameSettings.settings_path restored", str(_gs.settings_path), _saved_settings_path)
		h.check("cleanup: GameSettings values restored",
			bool(_gs.fullscreen) == _saved_fullscreen
			and int(_gs.window_size_index) == _saved_window_size_index
			and bool(_gs.show_fps) == _saved_show_fps)
		h.check("cleanup: original user settings file was not created or modified by this test",
			_file_state(_saved_settings_path) == _saved_settings_digest,
			"before=%s after=%s" % [_saved_settings_digest, _file_state(_saved_settings_path)])
	if not _temp_settings_path.is_empty():
		_remove_path(_temp_settings_path)
		h.check("cleanup: temporary settings file removed", not FileAccess.file_exists(_abs(_temp_settings_path)))
	h.check("cleanup: no main_menu group node remains", h.tree.get_first_node_in_group(&"main_menu") == null)
	h.check("cleanup: current_scene is cleared", h.tree.current_scene == null)
	h.tree.paused = false
