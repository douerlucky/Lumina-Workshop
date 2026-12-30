extends RefCounted

## GameSettings（Autoload）回归：默认值、保存/加载往返、窗口尺寸越界夹取、
## reset_defaults、settings_changed 信号、headless 下 apply_video_settings 的安全
## no-op，以及 FPS 标签的显隐与模拟时间下的文本刷新。
##
## 隔离策略：全程把 `GameSettings.settings_path` 指向临时文件
## `user://test_game_settings_<pid>.cfg`，**绝不写入用户真实的 user://settings.cfg**；
## 结束时恢复原 settings_path / 原值 / FPS 标签状态，删除临时文件，并校验原设置文件
## 的存在性与内容指纹在测试前后一致。

const SETTINGS_SCRIPT := "res://scripts/game_settings.gd"
const DISPLAY := "display"

var _gs: Node
var _orig_path := ""
var _orig_fullscreen := false
var _orig_window_size_index := 0
var _orig_show_fps := false
var _orig_file_state := ""
var _temp_path := ""
var _signal_count := 0
var _signal_connected := false


func _on_settings_changed() -> void:
	_signal_count += 1


func run(h, _runner: SceneTree) -> void:
	h.section("GameSettings · preconditions")
	_gs = h.tree.root.get_node_or_null("GameSettings")
	h.check("GameSettings autoload available", _gs != null)
	if _gs == null:
		return
	for method_name: String in [
		"load_settings", "save_settings", "reset_defaults", "set_fullscreen",
		"set_window_size_index", "cycle_window_size", "set_show_fps",
		"window_size_label", "current_window_size", "apply_video_settings", "get_fps_label",
	]:
		h.check("GameSettings exposes %s()" % method_name, _gs.has_method(method_name))
	h.check("GameSettings exposes the settings_changed signal", _gs.has_signal("settings_changed"))

	_snapshot_original()
	_prepare_temp_path(h)
	_test_defaults(h)
	await _test_setters_and_roundtrip(h)
	_test_index_clamping(h)
	await _test_reset_defaults(h)
	_test_apply_video_settings_headless(h)
	await _test_fps_label(h)
	await _test_model_settings_ui(h)
	await _cleanup(h)


# ---------- setup / teardown ----------

func _snapshot_original() -> void:
	_orig_path = str(_gs.settings_path)
	_orig_fullscreen = bool(_gs.fullscreen)
	_orig_window_size_index = int(_gs.window_size_index)
	_orig_show_fps = bool(_gs.show_fps)
	_orig_file_state = _file_state(_orig_path)


func _prepare_temp_path(h) -> void:
	h.section("GameSettings · test isolation (temporary settings file)")
	_temp_path = "user://test_game_settings_%d.cfg" % OS.get_process_id()
	_remove_path(_temp_path)
	h.check("temporary settings file starts absent", not FileAccess.file_exists(_abs(_temp_path)))
	_gs.settings_path = _temp_path
	_gs.load_settings()
	_gs._apply_fps_overlay()
	_gs.apply_video_settings()
	h.check("tests use a temporary settings_path, not the real user file",
		str(_gs.settings_path) == _temp_path and _temp_path != _orig_path, _temp_path)
	h.eq("missing settings file falls back to defaults (fullscreen)", _gs.fullscreen, false)
	h.eq("missing settings file falls back to defaults (window index)", _gs.window_size_index, 0)
	h.eq("missing settings file falls back to defaults (show_fps)", _gs.show_fps, false)


# ---------- 1. defaults / window table ----------

func _test_defaults(h) -> void:
	h.section("GameSettings · defaults, labels and window size table")
	h.eq("default fullscreen is false", _gs.fullscreen, false)
	h.eq("default window_size_index is 0", _gs.window_size_index, 0)
	h.eq("default show_fps is false", _gs.show_fps, false)
	h.eq("default window_size_label() is 960 × 540", _gs.window_size_label(), "960 × 540")
	h.eq("default current_window_size() is (960, 540)", _gs.current_window_size(), Vector2i(960, 540))

	var constants: Dictionary = _gs.get_script().get_script_constant_map()
	h.eq("WINDOW_SIZES lists three 16:9 window sizes",
		constants.get("WINDOW_SIZES"),
		[Vector2i(960, 540), Vector2i(1440, 810), Vector2i(1920, 1080)])
	h.eq("WINDOW_LABELS matches WINDOW_SIZES",
		constants.get("WINDOW_LABELS"), ["960 × 540", "1440 × 810", "1920 × 1080"])
	h.eq("DEFAULT_SETTINGS_PATH is user://settings.cfg",
		constants.get("DEFAULT_SETTINGS_PATH"), "user://settings.cfg")
	h.eq("default settings section is display", constants.get("SECTION"), DISPLAY)

	var label: Label = _gs.get_fps_label()
	h.check("get_fps_label() returns a Label", label != null and label is Label)
	if label != null:
		h.eq("FPS label node is named FpsLabel", label.name, "FpsLabel")
		h.check("FPS label lives under a CanvasLayer named FpsOverlay",
			label.get_parent() is CanvasLayer and label.get_parent().name == "FpsOverlay")
		h.check("FPS label starts hidden when show_fps is false", label.visible == false)
		h.check("FPS label is not interactive (mouse_filter ignore)",
			label.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	h.check("show_fps=false leaves GameSettings._process disabled", _gs.is_processing() == false)
	h.check("no temp settings file is written just by loading defaults",
		not FileAccess.file_exists(_abs(_temp_path)))


# ---------- 2. setters: save + signal + reload round-trip ----------

func _test_setters_and_roundtrip(h) -> void:
	h.section("GameSettings · setters save, notify and round-trip")
	_signal_count = 0
	_gs.settings_changed.connect(_on_settings_changed)
	_signal_connected = true

	_gs.set_fullscreen(true)
	h.eq("set_fullscreen(true) updates fullscreen", _gs.fullscreen, true)
	h.eq("set_fullscreen(true) emits settings_changed once", _signal_count, 1)
	h.check("set_fullscreen(true) writes the config file", FileAccess.file_exists(_abs(_temp_path)))
	h.eq("config stores display/fullscreen=true", _config_value("fullscreen"), true)
	h.eq("set_fullscreen(true) leaves the window index untouched", _gs.window_size_index, 0)
	h.eq("set_fullscreen(true) leaves show_fps untouched", _gs.show_fps, false)
	_gs.set_fullscreen(true)
	h.eq("set_fullscreen with the same value is a silent no-op", _signal_count, 1)

	h.eq("cycle_window_size() from 0 returns 1", _gs.cycle_window_size(), 1)
	h.eq("cycle_window_size() advances the index to 1", _gs.window_size_index, 1)
	h.eq("window_size_label() follows index 1", _gs.window_size_label(), "1440 × 810")
	h.eq("current_window_size() follows index 1", _gs.current_window_size(), Vector2i(1440, 810))
	h.eq("cycle to index 1 emits settings_changed", _signal_count, 2)
	h.eq("config stores display/window_size_index=1", _config_value("window_size_index"), 1)

	h.eq("cycle_window_size() from 1 returns 2", _gs.cycle_window_size(), 2)
	h.eq("window_size_label() follows index 2", _gs.window_size_label(), "1920 × 1080")
	h.eq("current_window_size() follows index 2", _gs.current_window_size(), Vector2i(1920, 1080))
	h.eq("cycle to index 2 emits settings_changed", _signal_count, 3)
	h.eq("config stores display/window_size_index=2", _config_value("window_size_index"), 2)

	h.eq("cycle_window_size() wraps from 2 back to 0", _gs.cycle_window_size(), 0)
	h.eq("window_size_label() follows the wrap to 960 × 540", _gs.window_size_label(), "960 × 540")
	h.eq("current_window_size() follows the wrap", _gs.current_window_size(), Vector2i(960, 540))
	h.eq("wrap emits settings_changed", _signal_count, 4)
	h.eq("config stores the wrapped index 0", _config_value("window_size_index"), 0)

	_gs.set_window_size_index(2)
	h.eq("set_window_size_index(2) sets the index", _gs.window_size_index, 2)
	h.eq("set_window_size_index(2) emits settings_changed", _signal_count, 5)
	h.eq("set_window_size_index(2) persists to disk", _config_value("window_size_index"), 2)
	_gs.set_window_size_index(2)
	h.eq("set_window_size_index with the same value is a silent no-op", _signal_count, 5)

	_gs.set_show_fps(true)
	h.eq("set_show_fps(true) updates show_fps", _gs.show_fps, true)
	h.eq("set_show_fps(true) emits settings_changed", _signal_count, 6)
	h.eq("config stores display/show_fps=true", _config_value("show_fps"), true)
	h.check("set_show_fps(true) starts processing for the FPS counter", _gs.is_processing())
	var label: Label = _gs.get_fps_label()
	h.check("set_show_fps(true) makes the FPS label visible", label != null and label.visible)
	_gs.set_show_fps(true)
	h.eq("set_show_fps with the same value is a silent no-op", _signal_count, 6)
	await h.wait_frames(24)
	h.check("FPS label refreshes its text in simulated time",
		label != null and label.text.ends_with(" FPS") and label.text.trim_suffix(" FPS").is_valid_int(),
		"text=%s" % (str(label.text) if label != null else "<no label>"))

	# 往返：先破坏内存值，再从磁盘重新加载（load_settings 不应发信号）。
	_gs.fullscreen = false
	_gs.window_size_index = 0
	_gs.show_fps = false
	_gs.load_settings()
	h.eq("load_settings() restores fullscreen from disk", _gs.fullscreen, true)
	h.eq("load_settings() restores window_size_index from disk", _gs.window_size_index, 2)
	h.eq("load_settings() restores show_fps from disk", _gs.show_fps, true)
	h.eq("load_settings() does not emit settings_changed", _signal_count, 6)
	h.eq("load_settings() round-trip keeps the window label", _gs.window_size_label(), "1920 × 1080")
	h.eq("load_settings() round-trip keeps current_window_size()", _gs.current_window_size(), Vector2i(1920, 1080))


# ---------- 3. index clamping / malformed config ----------

func _test_index_clamping(h) -> void:
	h.section("GameSettings · index clamping and malformed config fallback")
	# 当前 state：fullscreen=true, index=2, show_fps=true, signals=6。
	_gs.set_window_size_index(99)
	h.eq("set_window_size_index(99) clamps to the last size (2)", _gs.window_size_index, 2)
	h.eq("clamped-to-current 99 is a silent no-op", _signal_count, 6)
	h.eq("clamped window label stays 1920 × 1080", _gs.window_size_label(), "1920 × 1080")

	_gs.set_window_size_index(-7)
	h.eq("set_window_size_index(-7) clamps to 0", _gs.window_size_index, 0)
	h.eq("index clamped from -7 emits settings_changed", _signal_count, 7)
	h.eq("clamped window label becomes 960 × 540", _gs.window_size_label(), "960 × 540")
	h.eq("clamped current_window_size() becomes (960, 540)", _gs.current_window_size(), Vector2i(960, 540))
	h.eq("clamped index 0 is persisted", _config_value("window_size_index"), 0)

	_gs.set_window_size_index(123456)
	h.eq("set_window_size_index(123456) clamps to 2", _gs.window_size_index, 2)
	h.eq("index clamped from 123456 emits settings_changed", _signal_count, 8)
	h.eq("clamped window label becomes 1920 × 1080", _gs.window_size_label(), "1920 × 1080")
	h.eq("clamped index 2 is persisted", _config_value("window_size_index"), 2)

	# load_settings 也要夹取磁盘上的越界值。
	_write_raw_config({"fullscreen": false, "window_size_index": 99, "show_fps": false})
	_reload_from_disk()
	h.eq("load_settings() clamps an on-disk index of 99 to 2", _gs.window_size_index, 2)
	h.eq("load_settings() reads the other keys alongside the clamped index", _gs.fullscreen, false)
	h.eq("load_settings() does not emit settings_changed", _signal_count, 8)
	h.eq("clamped load reports 1920 × 1080", _gs.window_size_label(), "1920 × 1080")

	_write_raw_config({"fullscreen": false, "window_size_index": -4, "show_fps": false})
	_reload_from_disk()
	h.eq("load_settings() clamps an on-disk index of -4 to 0", _gs.window_size_index, 0)
	h.eq("negative on-disk index reports 960 × 540", _gs.window_size_label(), "960 × 540")
	h.eq("negative on-disk index reports (960, 540)", _gs.current_window_size(), Vector2i(960, 540))

	# 损坏 / 缺键的配置一律安全回退，不让游戏启动失败。
	_write_text(_abs(_temp_path), "this is definitely not a ConfigFile {{{")
	_reload_from_disk()
	h.check("corrupt settings file falls back to defaults",
		_gs.fullscreen == false and _gs.window_size_index == 0 and _gs.show_fps == false)

	_write_raw_config({"fullscreen": true})
	_reload_from_disk()
	h.eq("partial config: fullscreen is read", _gs.fullscreen, true)
	h.eq("partial config: missing window index falls back to 0", _gs.window_size_index, 0)
	h.eq("partial config: missing show_fps falls back to false", _gs.show_fps, false)

	_write_raw_config({"show_fps": true})
	_reload_from_disk()
	h.check("partial config: missing fullscreen/window index use defaults",
		_gs.fullscreen == false and _gs.window_size_index == 0)
	h.check("partial config: show_fps=true turns the FPS label on",
		_gs.show_fps == true and _gs.get_fps_label() != null and _gs.get_fps_label().visible)


# ---------- 4. reset_defaults ----------

func _test_reset_defaults(h) -> void:
	h.section("GameSettings · reset_defaults restores defaults and writes them to disk")
	# 先切到非默认值（之后 reset 应全部回到默认）。
	if not _gs.fullscreen:
		_gs.set_fullscreen(true)
	_gs.set_window_size_index(2)
	_gs.set_show_fps(true)
	await h.wait_frames(2)
	h.check("precondition: values are non-default before reset",
		_gs.fullscreen == true and _gs.window_size_index == 2 and _gs.show_fps == true)
	h.check("precondition: FPS label is visible before reset",
		_gs.get_fps_label() != null and _gs.get_fps_label().visible)

	var before: int = _signal_count
	_gs.reset_defaults()
	h.eq("reset_defaults() resets fullscreen", _gs.fullscreen, false)
	h.eq("reset_defaults() resets window_size_index", _gs.window_size_index, 0)
	h.eq("reset_defaults() resets show_fps", _gs.show_fps, false)
	h.eq("reset_defaults() emits settings_changed once", _signal_count, before + 1)
	h.eq("reset_defaults() restores the 960 × 540 label", _gs.window_size_label(), "960 × 540")
	h.eq("reset_defaults() restores current_window_size()", _gs.current_window_size(), Vector2i(960, 540))
	h.check("reset_defaults() hides the FPS label",
		_gs.get_fps_label() != null and _gs.get_fps_label().visible == false)
	h.check("reset_defaults() stops FPS processing", _gs.is_processing() == false)
	h.eq("reset_defaults() writes fullscreen=false to disk", _config_value("fullscreen"), false)
	h.eq("reset_defaults() writes window_size_index=0 to disk", _config_value("window_size_index"), 0)
	h.eq("reset_defaults() writes show_fps=false to disk", _config_value("show_fps"), false)

	# 模拟重启：破坏内存后从磁盘读回，确认 reset 的结果确实落盘。
	_gs.fullscreen = true
	_gs.window_size_index = 2
	_gs.show_fps = true
	_gs.load_settings()
	h.check("reset_defaults() result survives a reload from disk",
		_gs.fullscreen == false and _gs.window_size_index == 0 and _gs.show_fps == false)
	_gs._apply_fps_overlay()

	_gs.reset_defaults()
	h.eq("reset_defaults() emits settings_changed even when already at defaults",
		_signal_count, before + 2)


# ---------- 5. headless video apply ----------

func _test_apply_video_settings_headless(h) -> void:
	h.section("GameSettings · apply_video_settings() is a safe no-op in headless")
	h.eq("the suite runs under the headless display server", DisplayServer.get_name(), "headless")
	var window_size_before: Vector2i = DisplayServer.window_get_size()
	var window_mode_before: int = DisplayServer.window_get_mode()
	var screen_before: int = DisplayServer.window_get_current_screen()

	_gs.set_fullscreen(true)
	var signals_after_set: int = _signal_count
	_gs.apply_video_settings()
	h.eq("headless apply_video_settings() with fullscreen=true keeps the window size",
		DisplayServer.window_get_size(), window_size_before)
	h.eq("headless apply_video_settings() with fullscreen=true keeps the window mode",
		DisplayServer.window_get_mode(), window_mode_before)
	h.eq("headless apply_video_settings() does not change fullscreen state", _gs.fullscreen, true)
	h.eq("apply_video_settings() does not emit settings_changed (fullscreen path)",
		_signal_count, signals_after_set)

	_gs.set_fullscreen(false)
	_gs.set_window_size_index(2)
	var signals_before_apply: int = _signal_count
	_gs.apply_video_settings()
	h.eq("headless apply_video_settings() with a new window size keeps the window size",
		DisplayServer.window_get_size(), window_size_before)
	h.eq("headless apply_video_settings() with a new window size keeps the window mode",
		DisplayServer.window_get_mode(), window_mode_before)
	h.eq("headless apply_video_settings() keeps the current screen", DisplayServer.window_get_current_screen(), screen_before)
	h.eq("apply_video_settings() does not emit settings_changed (window-size path)",
		_signal_count, signals_before_apply)
	h.eq("state still reflects the requested window size after the no-op apply", _gs.current_window_size(), Vector2i(1920, 1080))
	_gs.reset_defaults()

	# 源码契约：headless 提前返回，绝不调用真实窗口 API。
	var source := FileAccess.get_file_as_string(SETTINGS_SCRIPT)
	h.check("apply_video_settings() guards DisplayServer headless early",
		source.contains("DisplayServer.get_name() == \"headless\""))
	h.check("apply_video_settings() calls window_set_mode/size only after the headless guard",
		source.find("DisplayServer.get_name() == \"headless\"") >= 0
		and source.find("DisplayServer.get_name() == \"headless\"") < source.find("DisplayServer.window_set_mode"))


# ---------- 6. FPS label ----------

func _test_fps_label(h) -> void:
	h.section("GameSettings · FPS overlay visibility follows show_fps")
	_gs.reset_defaults()
	await h.wait_frames(2)
	var label: Label = _gs.get_fps_label()
	h.check("FPS label is available after reset", label != null and is_instance_valid(label))
	if label == null:
		return
	h.check("FPS label starts hidden after reset", label.visible == false)
	h.check("FPS processing is disabled after reset", _gs.is_processing() == false)
	h.eq("get_fps_label() is stable across calls", _gs.get_fps_label(), label)

	_gs.set_show_fps(true)
	h.check("enabling show_fps makes the label visible", label.visible == true)
	h.check("enabling show_fps enables _process for the counter", _gs.is_processing() == true)
	await h.wait_frames(24)
	h.check("FPS label text is '<n> FPS' after ~0.25s simulated",
		label.text.ends_with(" FPS") and label.text.trim_suffix(" FPS").is_valid_int(),
		"text=%s" % label.text)

	_gs.set_show_fps(false)
	h.check("disabling show_fps hides the label", label.visible == false)
	h.check("disabling show_fps stops _process", _gs.is_processing() == false)

	_gs.set_show_fps(true)
	_gs.reset_defaults()
	h.check("reset_defaults() hides the FPS label again", label.visible == false)
	h.check("reset_defaults() stops FPS processing again", _gs.is_processing() == false)


# ---------- 7. 在线模型面板（临时文件、暂停状态，不连接服务商） ----------

func _test_model_settings_ui(h) -> void:
	h.section("GameSettings · model settings while paused")
	var original: String = _gs.model_settings_path
	var path := OS.get_temp_dir().path_join("lumina_model_ui_%d_%d.json" % [OS.get_process_id(), Time.get_ticks_usec()])
	_gs.model_settings_path = path
	var pause := h.tree.root.get_node("PauseMenu") as CanvasLayer
	var opener := pause.find_child("SettingsButton", true, false) as Button
	var panel := pause.find_child("SettingsOverlay", true, false) as Control
	var models := panel.find_child("ModelSettingsButton", true, false) as Button
	h.tree.paused = true
	pause.show()
	opener.grab_focus()
	await h.send_key(KEY_ENTER)
	await h.send_key(KEY_LEFT)
	h.eq("left from Back reaches online model settings", h.tree.root.gui_get_focus_owner(), models)
	await h.send_key(KEY_ENTER)
	var url := panel.find_child("ModelBaseURL", true, false) as LineEdit
	var model := panel.find_child("ModelName", true, false) as LineEdit
	var key := panel.find_child("ModelAPIKey", true, false) as LineEdit
	var status := panel.find_child("ModelStatus", true, false) as Label
	var save := panel.find_child("SaveModelButton", true, false) as Button
	h.check("model settings opens with URL focused", url.has_focus() and url.is_editing())
	h.eq("official default URL", url.text, "https://api.deepseek.com")
	h.eq("friendly default model", model.text, "DeepSeek Flash")
	h.check("key field starts empty", key.text.is_empty())
	url.clear()
	save.pressed.emit()
	h.check("invalid input shows an error and does not save", status.text.contains("地址") and not FileAccess.file_exists(path))
	url.insert_text_at_caret("https://example.invalid/v1")
	await h.send_key(KEY_ENTER)
	h.check("Enter advances to the model field", model.has_focus() and model.is_editing())
	model.clear()
	model.insert_text_at_caret("test-model")
	await h.send_key(KEY_ENTER)
	h.check("API Key input is masked", key.has_focus() and key.secret and key.is_editing())
	key.insert_text_at_caret("local-test-only")
	await h.send_key(KEY_TAB)
	h.check("Tab reaches Save without writing credentials", save.has_focus() and not FileAccess.file_exists(path))
	await h.send_key(KEY_ENTER)
	h.check("save clears key input and reports success", key.text.is_empty() and status.text.contains("已保存"))
	h.check("saved model is available to the game", _gs.get_model_settings().model == "test-model")
	h.check("panel stays inside the viewport", h.tree.root.get_visible_rect().encloses(
		(panel.find_child("Panel", true, false) as Control).get_global_rect()))
	await h.send_key(KEY_ESCAPE)
	h.check("Esc returns to general settings while paused", models.has_focus() and h.tree.paused)
	await h.send_key(KEY_ENTER)
	key = panel.find_child("ModelAPIKey", true, false) as LineEdit
	h.check("reopening never displays the stored key", key.text.is_empty() and key.placeholder_text.contains("保留"))
	var clear := panel.find_child("ClearModelButton", true, false) as Button
	clear.grab_focus()
	await h.send_key(KEY_ENTER)
	h.check("first clear press only asks for confirmation", _gs.get_model_settings().has_key and clear.text == "确认清除")
	await h.send_key(KEY_ENTER)
	h.check("confirmed clear switches to offline mode", _gs.get_model_settings().offline and key.text.is_empty())
	key.grab_focus()
	await h.send_key(KEY_ESCAPE)
	h.check("Esc from a field only closes the model page", models.has_focus() and h.tree.paused)
	await h.send_key(KEY_ESCAPE)
	h.check("Esc from settings returns to pause", opener.has_focus() and h.tree.paused)
	await h.send_key(KEY_ESCAPE)
	h.check("Esc from pause resumes the game", not pause.visible and not h.tree.paused)
	_gs.model_settings_path = original
	_remove_path(path)


# ---------- cleanup ----------

func _cleanup(h) -> void:
	h.section("GameSettings · cleanup and restore")
	if _signal_connected and _gs != null and is_instance_valid(_gs):
		if _gs.settings_changed.is_connected(_on_settings_changed):
			_gs.settings_changed.disconnect(_on_settings_changed)
		_signal_connected = false
	var temp_abs := _abs(_temp_path)
	if not _temp_path.is_empty():
		_remove_path(_temp_path)
	h.check("temporary settings file was removed", _temp_path.is_empty() or not FileAccess.file_exists(temp_abs))

	if _gs != null and is_instance_valid(_gs):
		_gs.settings_path = _orig_path
		_gs.load_settings()
		_gs._apply_fps_overlay()
		_gs.apply_video_settings()
		h.eq("settings_path restored to the original path", str(_gs.settings_path), _orig_path)
		h.check("in-memory settings restored to the original values",
			_gs.fullscreen == _orig_fullscreen
			and _gs.window_size_index == _orig_window_size_index
			and _gs.show_fps == _orig_show_fps,
			"fullscreen=%s index=%s show_fps=%s" % [str(_gs.fullscreen), str(_gs.window_size_index), str(_gs.show_fps)])
		var label: Label = _gs.get_fps_label()
		h.check("FPS label visibility restored to the original show_fps value",
			label != null and label.visible == _orig_show_fps)
		h.check("original user settings file was not created or modified by this test",
			_file_state(_orig_path) == _orig_file_state,
			"before=%s after=%s" % [_orig_file_state, _file_state(_orig_path)])


# ---------- helpers ----------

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


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _write_raw_config(values: Dictionary) -> void:
	var config := ConfigFile.new()
	for key: Variant in values.keys():
		config.set_value(DISPLAY, str(key), values[key])
	config.save(_temp_path)


func _config_value(key: String) -> Variant:
	var config := ConfigFile.new()
	if config.load(_temp_path) != OK:
		return "<unreadable>"
	return config.get_value(DISPLAY, key, "<missing>")


func _reload_from_disk() -> void:
	_gs.load_settings()
	_gs._apply_fps_overlay()
	_gs.apply_video_settings()
