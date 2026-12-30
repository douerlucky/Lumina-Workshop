extends Button

## 前两关共用。连接状态与施法反馈分开，探活不清空玩家输入。
## 主菜单会在游戏启动时自动尝试拉起本地服务；这里的按钮作为后端中途掉线时的兜底重连入口。
## 注意：离线测试会把 ApiClient 换成 offline_api_stub.gd，它没有 is_starting/get_start_error，
## 所以新增状态查询都要先用 has_method 兜底。
signal state_changed
signal reconnected

var _probe := 0


func _ready() -> void:
	hide()
	name = "ServiceButton"
	focus_mode = Control.FOCUS_NONE
	add_theme_font_size_override(&"font_size", 7)
	pressed.connect(_connect_local)
	check_connection()


func check_connection() -> bool:
	_probe += 1
	var token := _probe
	var ok: bool = await ApiClient.is_backend_alive()
	if token == _probe:
		if ok:
			hide()
		elif not disabled:
			show_disconnected()
		state_changed.emit()
	return ok


func show_disconnected() -> void:
	if _start_in_progress():
		text = "正在连接灯灵…"
		tooltip_text = "游戏启动时会自动尝试连接本地服务，请稍候…"
	elif ApiClient.can_start_local():
		text = "灯灵未连接 · 重新连接本地服务"
		var hint := _start_error_hint()
		tooltip_text = hint if not hint.is_empty() else "点击重新启动或连接本地灯灵服务。"
	else:
		text = "灯灵未连接 · 重新检测"
		tooltip_text = "请检查游戏包是否完整并重试。" if OS.has_feature("bundled_macos") or OS.has_feature("bundled_windows") else "请先启动 server/game_session.py，再点此检测。"
	show()


func _connect_local() -> void:
	_probe += 1
	disabled = true
	var launch: bool = ApiClient.can_start_local() or _start_in_progress()
	text = "正在连接灯灵…"
	var ok: bool = await ApiClient.start_local() if launch else await ApiClient.is_backend_alive()
	disabled = false
	if ok:
		hide()
		reconnected.emit()
	else:
		var hint := _start_error_hint()
		if launch:
			text = "连接失败 · 重试连接本地服务"
			if not hint.is_empty():
				tooltip_text = hint
		else:
			text = "请检查应用完整性" if OS.has_feature("bundled_macos") or OS.has_feature("bundled_windows") else "请启动服务，再点此检测"
	state_changed.emit()


## 真实 ApiClient 才有启动状态；离线 stub 走 has_method 兜底。
func _start_in_progress() -> bool:
	return ApiClient.has_method("is_starting") and bool(ApiClient.is_starting())


func _start_error_hint() -> String:
	if not ApiClient.has_method("get_start_error"):
		return ""
	return str(ApiClient.get_start_error())
