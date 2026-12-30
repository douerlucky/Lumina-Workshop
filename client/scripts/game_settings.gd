extends Node

## 全局用户设置（Autoload 名：GameSettings）。
##
## 显示和声音选项存于 user://settings.cfg（ConfigFile），修改后立即应用并保存。
## 模型凭据单独保存，只有用户明确保存或清除时才写入，重置显示和声音不会影响凭据。
## 启动时在 _ready 中读取并应用。无头测试/服务器环境下不会调用真实窗口 API。
## 读取失败、值越界或文件损坏时一律回退默认值，不影响游戏启动。

signal settings_changed

const DEFAULT_SETTINGS_PATH := "user://settings.cfg"
const MODEL_SETTINGS_PATH := "user://model_settings.json"
const DEFAULT_MODEL_BASE_URL := "https://api.deepseek.com"
const DEFAULT_MODEL_NAME := "DeepSeek Flash"
const SECTION := "display"
const AUDIO_SECTION := "audio"
const DEFAULT_FULLSCREEN := false
const DEFAULT_WINDOW_SIZE_INDEX := 0
const DEFAULT_SHOW_FPS := false
const DEFAULT_BGM_ENABLED := true
const DEFAULT_SFX_ENABLED := true
const WINDOW_SIZES: Array[Vector2i] = [
	Vector2i(960, 540),
	Vector2i(1440, 810),
	Vector2i(1920, 1080),
]
const WINDOW_LABELS: Array[String] = ["960 × 540", "1440 × 810", "1920 × 1080"]
const FPS_UPDATE_INTERVAL := 0.25

var settings_path: String = DEFAULT_SETTINGS_PATH
var model_settings_path := MODEL_SETTINGS_PATH
var fullscreen: bool = DEFAULT_FULLSCREEN
var window_size_index: int = DEFAULT_WINDOW_SIZE_INDEX
var show_fps: bool = DEFAULT_SHOW_FPS
var bgm_enabled: bool = DEFAULT_BGM_ENABLED
var sfx_enabled: bool = DEFAULT_SFX_ENABLED

var _fps_layer: CanvasLayer
var _fps_label: Label
var _fps_accum := 0.0


func _ready() -> void:
	load_settings()
	_ensure_fps_overlay()
	_apply_fps_overlay()
	apply_video_settings()


func _process(delta: float) -> void:
	if not show_fps or _fps_label == null or not is_instance_valid(_fps_label):
		return
	_fps_accum += delta
	if _fps_accum >= FPS_UPDATE_INTERVAL:
		_fps_accum = 0.0
		_fps_label.text = "%d FPS" % int(round(Engine.get_frames_per_second()))


# ========== 1. 读取 / 保存 ==========
func load_settings() -> void:
	fullscreen = DEFAULT_FULLSCREEN
	window_size_index = DEFAULT_WINDOW_SIZE_INDEX
	show_fps = DEFAULT_SHOW_FPS
	bgm_enabled = DEFAULT_BGM_ENABLED
	sfx_enabled = DEFAULT_SFX_ENABLED
	var config := ConfigFile.new()
	if config.load(settings_path) != OK:
		return
	fullscreen = bool(config.get_value(SECTION, "fullscreen", DEFAULT_FULLSCREEN))
	window_size_index = clampi(
		int(config.get_value(SECTION, "window_size_index", DEFAULT_WINDOW_SIZE_INDEX)),
		0,
		WINDOW_SIZES.size() - 1
	)
	show_fps = bool(config.get_value(SECTION, "show_fps", DEFAULT_SHOW_FPS))
	bgm_enabled = bool(config.get_value(AUDIO_SECTION, "bgm_enabled", DEFAULT_BGM_ENABLED))
	sfx_enabled = bool(config.get_value(AUDIO_SECTION, "sfx_enabled", DEFAULT_SFX_ENABLED))


func save_settings() -> bool:
	var config := ConfigFile.new()
	config.set_value(SECTION, "fullscreen", fullscreen)
	config.set_value(SECTION, "window_size_index", window_size_index)
	config.set_value(SECTION, "show_fps", show_fps)
	config.set_value(AUDIO_SECTION, "bgm_enabled", bgm_enabled)
	config.set_value(AUDIO_SECTION, "sfx_enabled", sfx_enabled)
	return config.save(settings_path) == OK


func reset_defaults() -> void:
	fullscreen = DEFAULT_FULLSCREEN
	window_size_index = DEFAULT_WINDOW_SIZE_INDEX
	show_fps = DEFAULT_SHOW_FPS
	bgm_enabled = DEFAULT_BGM_ENABLED
	sfx_enabled = DEFAULT_SFX_ENABLED
	save_settings()
	apply_video_settings()
	_apply_fps_overlay()
	settings_changed.emit()


# ========== 2. 修改接口（立即生效 + 自动保存） ==========
func set_fullscreen(value: bool) -> void:
	if fullscreen == value:
		return
	fullscreen = value
	save_settings()
	apply_video_settings()
	settings_changed.emit()


func set_window_size_index(index: int) -> void:
	var next_index := clampi(index, 0, WINDOW_SIZES.size() - 1)
	if window_size_index == next_index:
		return
	window_size_index = next_index
	save_settings()
	apply_video_settings()
	settings_changed.emit()


## 循环切换窗口尺寸（960×540 → 1440×810 → 1920×1080 → 960×540），返回新下标。
func cycle_window_size() -> int:
	var next_index := (window_size_index + 1) % WINDOW_SIZES.size()
	set_window_size_index(next_index)
	return window_size_index


func set_show_fps(value: bool) -> void:
	if show_fps == value:
		return
	show_fps = value
	_fps_accum = 0.0
	save_settings()
	_apply_fps_overlay()
	settings_changed.emit()


func set_bgm_enabled(value: bool) -> void:
	if bgm_enabled == value:
		return
	bgm_enabled = value
	save_settings()
	settings_changed.emit()


func set_sfx_enabled(value: bool) -> void:
	if sfx_enabled == value:
		return
	sfx_enabled = value
	save_settings()
	settings_changed.emit()


func window_size_label() -> String:
	return WINDOW_LABELS[clampi(window_size_index, 0, WINDOW_LABELS.size() - 1)]


func current_window_size() -> Vector2i:
	return WINDOW_SIZES[clampi(window_size_index, 0, WINDOW_SIZES.size() - 1)]


# ========== 3. 应用 ==========
## 把全屏 / 窗口尺寸应用到当前窗口。headless（测试、服务器）下不触碰窗口 API。
func apply_video_settings() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if fullscreen:
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		return
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	var target := current_window_size()
	if DisplayServer.window_get_size() != target:
		DisplayServer.window_set_size(target)
	# 将窗口居中到当前屏幕（屏幕比目标窗口小时保持系统默认位置）。
	var screen_index := DisplayServer.window_get_current_screen()
	var screen_size := DisplayServer.screen_get_size(screen_index)
	if screen_size.x > target.x and screen_size.y > target.y:
		DisplayServer.window_set_position(Vector2i(
			(screen_size.x - target.x) / 2,
			(screen_size.y - target.y) / 2
		))


func _ensure_fps_overlay() -> void:
	if is_instance_valid(_fps_layer):
		return
	_fps_layer = CanvasLayer.new()
	_fps_layer.name = "FpsOverlay"
	_fps_layer.layer = 100
	add_child(_fps_layer)
	_fps_label = Label.new()
	_fps_label.name = "FpsLabel"
	_fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_label.add_theme_font_size_override(&"font_size", 7)
	_fps_label.add_theme_color_override(&"font_color", Color("#dbe7ff"))
	_fps_label.add_theme_color_override(&"font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	_fps_label.add_theme_constant_override(&"shadow_offset_x", 1)
	_fps_label.add_theme_constant_override(&"shadow_offset_y", 1)
	_fps_label.anchor_left = 1.0
	_fps_label.anchor_right = 1.0
	_fps_label.offset_left = -78.0
	_fps_label.offset_right = -8.0
	_fps_label.offset_top = 6.0
	_fps_label.offset_bottom = 20.0
	_fps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_fps_layer.add_child(_fps_label)


func _apply_fps_overlay() -> void:
	_ensure_fps_overlay()
	if _fps_label != null and is_instance_valid(_fps_label):
		_fps_label.visible = show_fps
	set_process(show_fps)


## 测试/调试用：当前帧率标签（不存在时返回 null）。
func get_fps_label() -> Label:
	return _fps_label


# ========== 4. 在线模型 ==========

## 不把旧密钥交给界面，避免被复制或写进日志。
func get_model_settings() -> Dictionary:
	var saved := _read_model_settings()
	return {
		"base_url": saved.get("base_url", DEFAULT_MODEL_BASE_URL),
		"model": saved.get("model", DEFAULT_MODEL_NAME),
		"has_key": saved.has("api_key"),
		"offline": saved.get("offline", false),
	}


func save_model_settings(base_url: String, model: String, api_key: String) -> String:
	var url := _normalize_base_url(base_url)
	if url.is_empty():
		return "请填写 HTTPS 地址或本机 HTTP 地址"
	model = model.strip_edges()
	if not _valid_model(model):
		return "请填写有效的模型名"
	if api_key.strip_edges().is_empty():
		var saved := _read_model_settings()
		if saved.has("api_key") and saved.base_url != url:
			return "更换接口地址后请重新填写密钥"
		api_key = saved.get("api_key", "")
	api_key = api_key.strip_edges()
	if not _valid_key(api_key):
		return "请填写有效的 API Key"
	return _write_model_settings({"base_url": url, "model": model, "api_key": api_key})


func clear_model_settings() -> String:
	# 即使开发环境配置了密钥，显式离线后也停止发送在线请求。
	return _write_model_settings({"offline": true})


func _read_model_settings() -> Dictionary:
	if not FileAccess.file_exists(model_settings_path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(model_settings_path)) != OK or not json.data is Dictionary:
		return {"offline": true}
	var data: Dictionary = json.data
	if not is_same(data.get("offline", false), false) or not data.get("base_url") is String \
			or not data.get("model") is String or not data.get("api_key") is String:
		return {"offline": true}
	var url := _normalize_base_url(data.base_url)
	if url.is_empty() or not _valid_model(data.model) or not _valid_key(data.api_key):
		return {"offline": true}
	return {"base_url": url, "model": data.model, "api_key": data.api_key}


func _write_model_settings(data: Dictionary) -> String:
	# 临时文件与最终文件同目录。写密钥前先限制访问权限，再以一次重命名完成替换。
	var path := ProjectSettings.globalize_path(model_settings_path)
	var temp := path + ".%d.tmp" % OS.get_process_id()
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return "无法创建模型配置，请检查写入权限"
	var ok := true
	if OS.get_name() in ["macOS", "Linux"]:
		ok = FileAccess.set_unix_permissions(temp, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER) == OK
	if ok:
		ok = file.store_string(JSON.stringify(data))
		file.flush()
		ok = ok and file.get_error() == OK
	file.close()
	if not ok or DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)
		return "无法保存模型配置，请检查写入权限"
	return ""


## 接受 OpenAI 兼容的根地址，粘贴完整接口时去掉后端会追加的路径。
static func _normalize_base_url(value: String) -> String:
	value = value.strip_edges()
	if value.rstrip("/").to_lower() in ["deepseek.com", "api.deepseek.com"]:
		return DEFAULT_MODEL_BASE_URL
	var pattern := RegEx.create_from_string(r"(?i)^(https?)://([a-z0-9.-]+|\[[0-9a-f:]+\])(?::([0-9]{1,5}))?(/[^\\?#\p{Z}\p{C}]*)?$")
	var parts := pattern.search(value)
	if parts == null:
		return ""
	var scheme := parts.get_string(1).to_lower()
	var host := parts.get_string(2).to_lower()
	var port := parts.get_string(3)
	if scheme == "http" and host not in ["localhost", "127.0.0.1", "[::1]"]:
		return ""
	if host == "deepseek.com" and port.is_empty():
		host = "api.deepseek.com"
	if host.begins_with("["):
		if not host.substr(1, host.length() - 2).is_valid_ip_address():
			return ""
	else:
		for label in host.split("."):
			if label.is_empty() or label.length() > 63 or label.begins_with("-") or label.ends_with("-"):
				return ""
	if not port.is_empty():
		if port.to_int() < 1 or port.to_int() > 65535:
			return ""
		host += ":" + str(port.to_int())
	var path := parts.get_string(4).rstrip("/").trim_suffix("/chat/completions").rstrip("/")
	return scheme + "://" + host + path


static func _is_placeholder(value: String) -> bool:
	# 与 server/settings.py 一致，示例占位值不能让界面显示配置已生效。
	return RegEx.create_from_string(r"(?i)^(?:$|none$|null$|your[-_]|replace[-_]|change-?me|placeholder|todo|<.*>$|x{3,}$|\*{3,}$|sk-x{3,})").search(value) != null


static func _valid_model(value: String) -> bool:
	return not _is_placeholder(value.strip_edges()) and RegEx.create_from_string(r"[\p{C}\p{Z}]").search(value.replace(" ", "")) == null


static func _valid_key(value: String) -> bool:
	return not _is_placeholder(value) and RegEx.create_from_string(r"[^!-~]").search(value) == null
