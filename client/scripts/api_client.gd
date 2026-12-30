extends Node

## 一轮启动结束（成功/失败）后发出；并发调用者靠它等待同一轮结果。
signal _start_round_finished

#  全局配置
const DEFAULT_ADDRESS := "127.0.0.1:5000"
const HEALTH_TIMEOUT := 1.5
const PARSE_TIMEOUT := 15.0
# 首次炼金请求可能触发本地模型下载，给它单独的等待时间。
const ALCHEMY_TIMEOUT := 90.0

# 本地服务自动启动（由主菜单触发；关卡按钮兜底重连）。整轮启动共享 20s 总预算。
const LOCAL_START_TIMEOUT_MSEC := 20000
const LOCAL_START_POLL_INTERVAL := 0.25
const SERVER_SCRIPT_ENV := "LUMINA_SERVER_SCRIPT"
const SERVER_SCRIPT_RELATIVE := "server/game_session.py"
const DESKTOP_PLATFORMS: Array[String] = ["Windows", "macOS", "Linux"]
# _await_backend_ready() 的结果码。
const START_READY := 0
const START_PROCESS_EXITED := 1
const START_TIMED_OUT := 2

var _bundled_platform := _detect_bundle()
var _session: Dictionary = {}
var _starting := false
var _start_error := ""
var _start_result := false
var _last_exit_code := -1
# 仅离线测试会注入更短的超时/间隔；正常运行使用上面的默认值。
var _start_timeout_msec: int = LOCAL_START_TIMEOUT_MSEC
var _poll_interval_sec: float = LOCAL_START_POLL_INTERVAL

# 错误返回约定（各关只需继续判断 res.has("error") / intent == "unavailable"）：
#   {"error": "可读中文", "status": HTTP 状态码（网络失败为 0）, "code": "bad_request"|"unavailable"|"internal_error"|"network"|"invalid_response"|...}
# 200 成功时原样返回后端 JSON（不含 status/code）。


static func _detect_bundle() -> String:
	if OS.has_feature("bundled_windows"):
		return "Windows"
	if OS.has_feature("bundled_macos"):
		return "macOS"
	return ""


## 一体包只连接本次启动的子进程。源码模式仍允许复用默认端口上的开发服务。
func get_backend_address() -> String:
	if not _session.has("port"):
		return DEFAULT_ADDRESS if _bundled_platform.is_empty() else ""
	if _session.port <= 0 or not _session_running():
		return ""
	return "127.0.0.1:%d" % _session.port


# 探活检查
func is_backend_alive() -> bool:
	var address := get_backend_address()
	if address.is_empty():
		return false
	var req := HTTPRequest.new()
	req.timeout = HEALTH_TIMEOUT
	add_child(req)
	if req.request("http://" + address + "/health") != OK:
		req.queue_free()
		return false
	var res: Array = await req.request_completed
	req.queue_free()
	if res[0] != HTTPRequest.RESULT_SUCCESS or res[1] != 200:
		return false
	var json := JSON.new()
	return json.parse(res[3].get_string_from_utf8()) == OK and json.data is Dictionary and json.data.get("ok") == true


# ========== 本地服务自动启动 ==========

func is_starting() -> bool:
	return _starting


## 最近一轮 start_local() 失败时的可读中文原因（不含密钥/敏感信息）；成功或未启动时为空。
func get_start_error() -> String:
	return _start_error


## 仅测试/QA 使用：丢弃启动状态并关闭本客户端持有的服务管道。不要在启动进行中调用。
func reset_start_state_for_tests() -> void:
	var was_starting := _starting
	_close_session()
	_starting = false
	_start_error = ""
	_start_result = false
	_last_exit_code = -1
	if was_starting:
		_start_round_finished.emit()


## 桌面平台（Windows/macOS/Linux，非 Web）且已找到本地服务脚本时为 true。
func can_start_local() -> bool:
	if not is_desktop_platform():
		return false
	return not _session_script().is_empty()


## 纯函数：按平台判断是否允许自动拉起本地服务（web 构建不可用）。
static func is_desktop_platform(platform_name: String = "", web: bool = false) -> bool:
	if web:
		return false
	var resolved := platform_name if not platform_name.is_empty() else OS.get_name()
	return resolved in DESKTOP_PLATFORMS


## 启动本地服务。幂等且并发安全：
##   · 已有后端在跑 → 立即返回 true；
##   · 已有一轮启动在进行 → 等待同一轮结束并返回同一结果（只启动一次）；
##   · 否则由本次调用负责整轮启动（探活 → 按候选表拉起 Python → 等就绪）。
## 失败原因见 get_start_error()；无论成功/失败/超时，返回前都会复位 is_starting()。
func start_local() -> bool:
	if _starting:
		return await _wait_for_start_round()
	# 在第一次 await 之前同步占位，避免两个调用者同时通过 _starting 判断。
	_starting = true
	_start_error = ""
	_start_result = false
	_last_exit_code = -1
	var ok: bool = await _run_start_round()
	_start_result = ok
	_starting = false
	_start_round_finished.emit()
	return ok


func _wait_for_start_round() -> bool:
	while _starting:
		await _start_round_finished
	return _start_result


func _run_start_round() -> bool:
	# 已有外部服务（或上一轮拉起的进程刚就绪）：不重复启动，直接复用。
	if await _probe_local_service():
		return true
	if not is_desktop_platform():
		_start_error = "当前平台不支持自动启动本地服务，请手动启动后端后重试。"
		return false
	var script := _session_script()
	if script.is_empty():
		if not _bundled_platform.is_empty():
			_start_error = "游戏缺少内置灯灵服务，请检查游戏包是否完整。"
			return false
		_start_error = "未找到本地服务脚本 %s。请从仓库目录启动游戏，或设置环境变量 %s 指向脚本路径。" % [
			SERVER_SCRIPT_RELATIVE, SERVER_SCRIPT_ENV]
		return false
	var deadline := Time.get_ticks_msec() + _start_timeout_msec
	# 上一轮超时但进程仍在运行：继续等它，不重复拉起。
	if _session_running():
		var reused := await _await_backend_ready(deadline)
		if reused == START_READY:
			return true
		if reused == START_TIMED_OUT:
			_start_error = _timeout_error()
			return false
		# 进程在等待期间退出：关掉旧管道后按候选表重新启动。
		_close_session()
	var commands := _python_candidates(script)
	var attempted: Array[String] = []
	var launched := 0
	for command in commands:
		attempted.append(_command_label(command))
		_close_session()
		if not _launch_command(command):
			continue
		launched += 1
		var outcome := await _await_backend_ready(deadline)
		if outcome == START_READY:
			return true
		if outcome == START_TIMED_OUT:
			# 进程仍在跑：保留 _session，下次调用会继续等它（不重复启动）。
			_start_error = _timeout_error()
			return false
		# 候选解释器退出（未安装该 Python 版本 / 导入依赖失败等）：关管道并试下一个。
		_last_exit_code = _session_exit_code()
		_close_session()
	_start_error = _all_candidates_failed_error(attempted, launched)
	return false


func _probe_local_service() -> bool:
	return await is_backend_alive()


func _python_candidates(script_path: String = "") -> Array:
	var script := script_path if not script_path.is_empty() else _session_script()
	var commands: Array
	if not _bundled_platform.is_empty():
		var windows := _bundled_platform == "Windows"
		var embedded := script.get_base_dir().path_join("runtime/python.exe" if windows else "runtime/bin/python3")
		if script.is_empty() or not FileAccess.file_exists(embedded):
			return []
		# Windows 嵌入式 Python 的 python313._pth 已隔离导入目录。
		var interpreter := [embedded] if windows else [embedded, "-I"]
		commands = [interpreter + ["-B", "-X", "utf8", script, "--bundled"]]
	elif not OS.get_environment(SERVER_SCRIPT_ENV).strip_edges().is_empty():
		# 自定义脚本仍沿用固定端口，不向它传递玩家配置路径。
		return python_candidates(script, OS.get_name(), false)
	else:
		commands = python_candidates(script, OS.get_name())
	# 仅传本机路径。后端在每次请求时读取配置，密钥不经过命令行或 HTTP。
	var model_path := ProjectSettings.globalize_path(GameSettings.model_settings_path)
	for command in commands:
		command.append_array(["--model-settings", model_path])
	return commands


## Windows 便携包只用随包解释器。源码运行时优先使用虚拟环境，再尝试系统 Python。
## 每项均为 [可执行文件, 参数...]。
static func python_candidates(script_path: String, platform_name: String = "", dynamic_port: bool = true) -> Array:
	var resolved := platform_name if not platform_name.is_empty() else OS.get_name()
	var candidates: Array = []
	var server_dir := _normalize_path(script_path).get_base_dir()
	if resolved == "Windows" and not server_dir.is_empty():
		var embedded := server_dir.path_join("runtime/python.exe")
		if FileAccess.file_exists(embedded):
			return [[embedded, "-B", "-X", "utf8", script_path]]
	var arguments := ["-B", script_path]
	# macOS 上 AirPlay 接收器可能占用 5000。源码自动拉起的服务也由系统分配端口。
	if resolved == "macOS" and dynamic_port:
		arguments.append("--dynamic-port")
	var venv_path := ".venv/Scripts/python.exe" if resolved == "Windows" else ".venv/bin/python"
	var venv_python := server_dir.path_join(venv_path)
	if not server_dir.is_empty() and FileAccess.file_exists(venv_python):
		candidates.append([venv_python] + arguments)
	if resolved == "Windows":
		candidates.append(["py", "-3.12", "-B", script_path])
		candidates.append(["python", "-B", script_path])
		candidates.append(["python3", "-B", script_path])
	else:
		candidates.append(["python3"] + arguments)
		candidates.append(["python"] + arguments)
	return candidates


## 拉起一个 Python 候选进程并持有其 stdin 管道（关闭管道 → 游戏退出后服务收到 EOF）。
## 返回 false 表示该候选连进程都无法创建（如解释器不存在）。
func _launch_command(command: Array) -> bool:
	if command.is_empty():
		return false
	var executable := str(command[0])
	var arguments := PackedStringArray()
	for index in range(1, command.size()):
		arguments.append(str(command[index]))
	var session: Dictionary = OS.execute_with_pipe(executable, arguments, false)
	if session.is_empty() or int(session.get("pid", 0)) <= 0:
		_close_session_dict(session)
		return false
	_session = session
	if "--bundled" in arguments or "--dynamic-port" in arguments:
		_session["port"] = 0
	return true


## 从非阻塞 stdout 管道读取 LUMINA_PORT=<端口>\n。返回 0 表示尚未收齐，-1 表示协议错误。
func _read_session_port() -> int:
	var pipe: FileAccess = _session.get("stdio")
	if pipe == null or not pipe.is_open():
		return -1
	var available := pipe.get_length()
	if available == 0:
		return 0
	var line := str(_session.get("port_line", "")) + pipe.get_buffer(mini(available, 32)).get_string_from_ascii()
	if not line.contains("\n"):
		_session["port_line"] = line
		return 0 if line.length() < 32 else -1
	line = line.get_slice("\n", 0).trim_suffix("\r")
	var port := line.trim_prefix("LUMINA_PORT=").to_int()
	if port < 1 or port > 65535 or line != "LUMINA_PORT=%d" % port:
		return -1
	return port


## 等待当前候选进程就绪：START_READY / START_PROCESS_EXITED / START_TIMED_OUT。
## 每轮都会先确认进程仍存活（后台进程退出能立刻感知），再探活。
func _await_backend_ready(deadline_ms: int) -> int:
	while _session_running():
		if _session.get("port", -1) == 0:
			var port := _read_session_port()
			if port < 0:
				_close_session()
				return START_PROCESS_EXITED
			_session["port"] = port
		if _session.get("port", -1) != 0 and await _probe_local_service():
			return START_READY
		var remaining := deadline_ms - Time.get_ticks_msec()
		if remaining <= 0:
			return START_TIMED_OUT
		var wait_seconds := clampf(_poll_interval_sec, 0.001, maxf(float(remaining) / 1000.0, 0.001))
		await get_tree().create_timer(wait_seconds).timeout
	return START_PROCESS_EXITED


func _session_running() -> bool:
	if _session.is_empty():
		return false
	var pid := int(_session.get("pid", 0))
	return pid > 0 and OS.is_process_running(pid)


func _session_exit_code() -> int:
	if _session.is_empty():
		return -1
	var pid := int(_session.get("pid", 0))
	if pid <= 0:
		return -1
	return OS.get_process_exit_code(pid)


## 关闭本客户端持有的服务管道，不读取输出、不抛异常；可重复调用。
## 关闭 stdin 后 game_session.py 读到 EOF 会自行退出。
func _close_session() -> void:
	_close_session_dict(_session)
	_session = {}


static func _close_session_dict(session: Dictionary) -> void:
	for key in session.keys():
		var handle: Variant = session[key]
		if handle is FileAccess:
			var pipe: FileAccess = handle
			if pipe.is_open():
				pipe.close()


func _command_label(command: Array) -> String:
	if command.is_empty():
		return "(空命令)"
	var label := str(command[0])
	# 形如 py -3.12 的版本选择器一起显示，便于错误提示。
	if command.size() > 1 and str(command[1]).begins_with("-") and str(command[1]) != "-B":
		label += " " + str(command[1])
	return label


func _timeout_error() -> String:
	var seconds := int(ceil(_start_timeout_msec / 1000.0))
	if not _bundled_platform.is_empty():
		return "内置灯灵服务启动超时（%d 秒），请稍后点击重试。" % seconds
	return "本地服务启动超时（%d 秒）：Python 进程已启动但尚未就绪。请稍后重试，或手动运行后端服务。" % seconds


func _all_candidates_failed_error(attempted: Array[String], launched: int) -> String:
	if not _bundled_platform.is_empty():
		return "内置灯灵服务启动失败，请检查游戏包是否完整并重试。"
	var tried := "、".join(attempted) if not attempted.is_empty() else "（无可用候选）"
	if launched == 0:
		return "未找到可用的 Python 3 解释器（已尝试：%s）。请安装 Python 3.12 与后端依赖后重试，或手动启动后端服务。" % tried
	var detail := ""
	if _last_exit_code > 0:
		detail = "（最后退出码 %d）" % _last_exit_code
	return "本地服务启动失败：已尝试 %s，Python 进程均退出%s。请确认已安装 Python 3.12 与 server/requirements.txt 依赖，或手动运行后端服务。" % [
		tried, detail]


# ========== 本地服务脚本探测 ==========

## 当前运行环境找到的 game_session.py 绝对路径；找不到返回 ""。
## 一体包限定包内脚本。其他环境允许 LUMINA_SERVER_SCRIPT 覆盖。
func _session_script() -> String:
	var client_dir := _normalize_path(ProjectSettings.globalize_path("res://"))
	var exe_dir := ""
	if not OS.has_feature("editor"):
		exe_dir = _normalize_path(OS.get_executable_path().get_base_dir())
	return resolve_session_script(client_dir, exe_dir, OS.get_environment(SERVER_SCRIPT_ENV), _bundled_platform)


## 纯函数：按优先级返回可能放置本地服务脚本的绝对路径（不检查是否存在，已去重）。
## client_dir 是 res:// 指向的目录（仓库里是 client/）；exe_dir 是导出后可执行文件所在目录。
static func session_script_candidates(client_dir: String, exe_dir: String) -> Array[String]:
	var candidates: Array[String] = []
	var seen := {}
	var client_root := _normalize_path(client_dir)
	var exe_root := _normalize_path(exe_dir)
	if not exe_root.is_empty():
		# 导出包不能误用父目录里另一份工程的后端。
		_add_candidate(candidates, seen, exe_root.path_join(SERVER_SCRIPT_RELATIVE))
	if not client_root.is_empty():
		# (a) godot --path client：res:// 是 client/ → 上一级仓库的 server/。
		_add_candidate(candidates, seen, client_root.get_base_dir().path_join(SERVER_SCRIPT_RELATIVE))
		# 兼容 res:// 就是仓库根目录（server/ 在 res:// 下）。
		_add_candidate(candidates, seen, client_root.path_join(SERVER_SCRIPT_RELATIVE))
		_add_candidate(candidates, seen, client_root.path_join("../" + SERVER_SCRIPT_RELATIVE))
	if not exe_root.is_empty():
		# (c) exe 在仓库根/分发目录或仓库下一级； (b) exe 在 builds/windows（上两级 → 仓库）。
		_add_candidate(candidates, seen, exe_root.path_join("../" + SERVER_SCRIPT_RELATIVE))
		_add_candidate(candidates, seen, exe_root.path_join("../../" + SERVER_SCRIPT_RELATIVE))
		_add_candidate(candidates, seen, exe_root.path_join("../../../" + SERVER_SCRIPT_RELATIVE))
	return candidates


## 纯函数：解析实际使用的脚本路径。环境变量覆盖优先（相对路径按 exe_dir 解析，只设了它时以
## 可执行文件目录为基准）；显式覆盖指向的文件不存在时返回 ""（不静默回退到别的脚本）。
static func resolve_session_script(client_dir: String, exe_dir: String, env_override: String = "", bundled_platform: String = "") -> String:
	if not bundled_platform.is_empty():
		var root := _normalize_path(exe_dir)
		if root.is_empty():
			return ""
		if bundled_platform == "macOS":
			root = root.get_base_dir().path_join("Resources")
		var script := root.path_join(SERVER_SCRIPT_RELATIVE)
		return script if FileAccess.file_exists(script) else ""
	var override_path := _resolve_env_override(env_override, exe_dir)
	if not override_path.is_empty():
		return override_path if FileAccess.file_exists(override_path) else ""
	for candidate in session_script_candidates(client_dir, exe_dir):
		if FileAccess.file_exists(candidate):
			return candidate
	return ""


static func _resolve_env_override(raw_override: String, exe_dir: String) -> String:
	var raw := raw_override.strip_edges().replace("\\", "/")
	if raw.is_empty():
		return ""
	if raw.is_relative_path() and not exe_dir.is_empty():
		raw = _normalize_path(exe_dir).path_join(raw)
	return _normalize_path(raw)


static func _add_candidate(candidates: Array[String], seen: Dictionary, raw_path: String) -> void:
	var path := _normalize_path(raw_path)
	if path.is_empty() or seen.has(path):
		return
	seen[path] = true
	candidates.append(path)


static func _normalize_path(raw_path: String) -> String:
	var path := raw_path.strip_edges().replace("\\", "/")
	if path.is_empty():
		return ""
	path = path.simplify_path()
	while path.length() > 1 and path.ends_with("/"):
		path = path.trim_suffix("/")
	return path


func _exit_tree() -> void:
	# 关闭 stdin 管道 → Python 读到 EOF 后退出本次服务。
	_close_session()


# 根据 HTTP 状态码推断错误码（后端 JSON 没带 code 时兜底）。
func _default_error_code(status: int) -> String:
	if status == 0:
		return "network"
	if status == 400:
		return "bad_request"
	if status == 503:
		return "unavailable"
	if status >= 500:
		return "internal_error"
	if status >= 400:
		return "bad_request"
	return "http_error"


func _error_result(message: String, status: int, code: String = "") -> Dictionary:
	var resolved_code := code if not code.is_empty() else _default_error_code(status)
	return {"error": message, "status": status, "code": resolved_code}


# 解析非 200 响应体：优先保留后端 JSON 里的可读 message 与 code；无 JSON 时给通用消息 + 状态码。
func _error_from_response(raw_body: String, status: int) -> Dictionary:
	var generic := "后端请求失败（HTTP %d），请检查 Flask 服务。" % status
	var response := JSON.new()
	if response.parse(raw_body) != OK or not response.data is Dictionary:
		return _error_result(generic, status)
	var body: Dictionary = response.data
	var message: Variant = body.get("error")
	var code: Variant = body.get("code")
	var resolved_message := generic
	if message is String and not str(message).strip_edges().is_empty():
		resolved_message = str(message).strip_edges()
	var resolved_code := ""
	if code is String and not str(code).strip_edges().is_empty():
		resolved_code = str(code).strip_edges()
	return _error_result(resolved_message, status, resolved_code)


# 统一发送指令并拿回 JSON 字典
func parse_instruction(level_id: String, instruction: String, extra: Dictionary = {}) -> Dictionary:
	var address := get_backend_address()
	if address.is_empty():
		return _error_result("本地灯灵服务未连接，请重试。", 0, "network")
	var req := HTTPRequest.new()
	req.timeout = ALCHEMY_TIMEOUT if level_id == "alchemy_table" else PARSE_TIMEOUT
	add_child(req)

	var payload := {"level_id": level_id, "instruction": instruction}
	payload.merge(extra)  # 把额外字段（如 grid）合并进请求体
	var body := JSON.stringify(payload)

	if req.request("http://" + address + "/api/parse", ["Content-Type: application/json"], HTTPClient.METHOD_POST, body) != OK:
		req.queue_free()
		return _error_result("无法发送请求，请检查 Flask 服务。", 0, "network")
	var res: Array = await req.request_completed
	req.queue_free()

	# 传输层失败（连接被拒/超时/无响应）：status=0，code=network。
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		if res[0] == HTTPRequest.RESULT_TIMEOUT and level_id == "alchemy_table":
			var timeout := _error_result("等待本地语义模型超时，请稍后重试。", 0, "network")
			timeout["timed_out"] = true
			return timeout
		return _error_result("后端请求失败，请检查 Flask 服务。", 0, "network")

	var status: int = int(res[1])
	var raw_text := ""
	if res.size() > 3 and res[3] is PackedByteArray:
		var raw_body: PackedByteArray = res[3]
		raw_text = raw_body.get_string_from_utf8()
	if status != 200:
		return _error_from_response(raw_text, status)

	var response := JSON.new()
	if response.parse(raw_text) != OK or not response.data is Dictionary:
		return _error_result("后端返回格式有误，请重试。", status, "invalid_response")
	return response.data
