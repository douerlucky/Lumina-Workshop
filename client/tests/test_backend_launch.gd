extends RefCounted

## 主菜单自动启动本地后端：脚本路径探测、Python 解释器候选、单次启动并发安全。
##
## 纯离线：不启动 Python/Flask、不访问 5000 端口、不写仓库文件。
## run_all.gd 在跑模块前会把 ApiClient autoload 换成 offline_api_stub.gd，
## 所以这里自己加载真实脚本，并用覆盖了「探活 / 拉起进程」钩子的 fake 子类
## 驱动真实的 start_local() 状态机（不会调用 OS.execute_with_pipe）。

const API_SCRIPT_PATH := "res://scripts/api_client.gd"
const SERVER_ENV := "LUMINA_SERVER_SCRIPT"

var _tmp_root := ""
var _real_api: Node


func run(h, _runner: SceneTree) -> void:
	_tmp_root = _make_fixture_tree()
	var api_script: Script = load(API_SCRIPT_PATH)
	if api_script == null:
		h.check("real ApiClient script loads", false, API_SCRIPT_PATH)
		await _cleanup(h)
		return
	_real_api = api_script.new()
	_real_api.name = "RealApiForBackendLaunchTests"
	h.tree.root.add_child(_real_api)
	_test_script_detection(h)
	_test_python_candidates(h)
	_test_bundled_sessions(h)
	_test_model_settings(h)
	_test_runtime_state(h)
	await _test_single_flight(h)
	await _test_start_outcomes(h)
	await _test_timeout_and_retry(h)
	await _test_pipe_cleanup(h)
	await _cleanup(h)


# ---------- 1. 路径探测 ----------

func _test_script_detection(h) -> void:
	h.section("Backend launch · script path detection")
	var repo_client := _tmp_root.path_join("repo/client")
	var repo_root := _tmp_root.path_join("repo")
	var repo_exe_dir := repo_root.path_join("builds/windows")
	var expected := repo_root.path_join("server/game_session.py")

	var candidates: Array = _real_api.session_script_candidates(repo_client, "")
	h.check("editor layout: repo/server/game_session.py is the first candidate",
		not candidates.is_empty() and candidates[0] == expected, "candidates=%s" % str(candidates))
	h.eq("editor layout resolves to repo/server/game_session.py",
		_real_api.resolve_session_script(repo_client, "", ""), expected)
	h.check("candidate list is deduplicated", _has_no_duplicates(candidates), str(candidates))
	var slash_candidates: Array = _real_api.session_script_candidates("C:\\fake\\repo\\client", "")
	h.check("Windows backslash paths are normalized",
		not slash_candidates.is_empty() and slash_candidates[0] == "C:/fake/repo/server/game_session.py",
		str(slash_candidates))
	h.eq("trailing slash in the client dir is tolerated",
		_real_api.resolve_session_script(repo_client + "/", "", ""), expected)

	var win_candidates: Array = _real_api.session_script_candidates(repo_client, repo_exe_dir)
	h.check("builds/windows candidates include the repo server script",
		expected in win_candidates, "candidates=%s" % str(win_candidates))
	h.eq("builds/windows exe resolves two levels up to repo/server",
		_real_api.resolve_session_script(repo_client, repo_exe_dir, ""), expected)
	h.eq("builds/windows exe resolves even without the client dir",
		_real_api.resolve_session_script("", repo_exe_dir, ""), expected)
	h.eq("exe at repo root resolves exe_dir/server",
		_real_api.resolve_session_script("", repo_root, ""), expected)
	h.eq("exe in repo/bin resolves exe_dir/../server",
		_real_api.resolve_session_script("", repo_root.path_join("bin"), ""), expected)
	h.eq("exe nested below builds/windows still finds the repo server",
		_real_api.resolve_session_script("", repo_exe_dir.path_join("nested"), ""), expected)
	var bundled := repo_exe_dir.path_join("server/game_session.py")
	DirAccess.make_dir_recursive_absolute(bundled.get_base_dir())
	h.check("create standalone server fixture", _write_text(bundled, "# fixture only\n"))
	h.eq("exported game uses the bundled server even inside a checkout",
		_real_api.resolve_session_script(repo_client, repo_exe_dir, ""), bundled)

	var alt_script := _tmp_root.path_join("alt/game_session.py")
	h.eq("LUMINA_SERVER_SCRIPT override wins over the repo script",
		_real_api.resolve_session_script(repo_client, repo_exe_dir, alt_script), alt_script)
	h.eq("override path with backslashes resolves too",
		_real_api.resolve_session_script("", "", alt_script.replace("/", "\\")), alt_script)
	h.eq("missing override does not silently fall back to another script",
		_real_api.resolve_session_script(repo_client, repo_exe_dir, alt_script + ".missing"), "")
	h.eq("relative override resolves against the exe dir",
		_real_api.resolve_session_script("", repo_root, "server/game_session.py"), expected)

	var missing_client := _tmp_root.path_join("empty/client")
	var missing_exe := _tmp_root.path_join("empty/windows")
	h.check("unknown layout yields candidates but resolves nothing",
		not _real_api.session_script_candidates(missing_client, missing_exe).is_empty()
		and _real_api.resolve_session_script(missing_client, missing_exe, "") == "")
	h.eq("missing script resolves to an empty string",
		_real_api.resolve_session_script(missing_client, missing_exe, ""), "")

	var editor_expected := _norm(ProjectSettings.globalize_path("res://").path_join("../server/game_session.py"))
	h.eq("current editor environment finds the repo game_session.py",
		_real_api._session_script(), editor_expected)
	h.check("resolved editor script exists on disk", FileAccess.file_exists(_real_api._session_script()))

	var had_env := OS.has_environment(SERVER_ENV)
	var previous_env := OS.get_environment(SERVER_ENV)
	OS.set_environment(SERVER_ENV, alt_script)
	var overridden: String = _real_api._session_script()
	var custom_commands: Array = _real_api._python_candidates(overridden)
	OS.set_environment(SERVER_ENV, alt_script + ".missing")
	var missing_override: String = _real_api._session_script()
	if had_env:
		OS.set_environment(SERVER_ENV, previous_env)
	else:
		OS.unset_environment(SERVER_ENV)
	h.eq("LUMINA_SERVER_SCRIPT overrides _session_script() at runtime", overridden, alt_script)
	h.eq("custom scripts keep the old arguments and receive no model settings",
		custom_commands, _real_api.python_candidates(alt_script, OS.get_name(), false))
	h.eq("missing LUMINA_SERVER_SCRIPT override yields no script", missing_override, "")
	h.eq("_session_script() is restored after the override test", _real_api._session_script(), editor_expected)

	var source := FileAccess.get_file_as_string(API_SCRIPT_PATH)
	h.check("launcher source has no hard-coded personal path",
		not source.contains("LANCANG") and not source.contains("C:/Users") and not source.contains("C:\\Users"))


# ---------- 2. 解释器候选表 ----------

func _test_python_candidates(h) -> void:
	h.section("Backend launch · Python interpreter candidates")
	var script := _tmp_root.path_join("repo/server/game_session.py")
	var win: Array = _real_api.python_candidates(script, "Windows")
	h.eq("Windows tries three interpreters", win.size(), 3)
	h.eq("Windows candidate 1: py -3.12 -B", win[0], ["py", "-3.12", "-B", script])
	h.eq("Windows candidate 2: python -B", win[1], ["python", "-B", script])
	h.eq("Windows candidate 3: python3 -B", win[2], ["python3", "-B", script])
	for platform in ["Linux", "macOS"]:
		var posix: Array = _real_api.python_candidates(script, platform)
		var args := ["-B", script, "--dynamic-port"] if platform == "macOS" else ["-B", script]
		h.eq("%s tries two interpreters" % platform, posix.size(), 2)
		h.eq("%s candidate 1: python3 -B" % platform, posix[0], ["python3"] + args)
		h.eq("%s candidate 2: python -B" % platform, posix[1], ["python"] + args)
		h.check("%s candidates are well formed" % platform, _candidates_are_well_formed(posix, script))
	var current: Array = _real_api._python_candidates(script)
	var expected: Array = _real_api.python_candidates(script, OS.get_name())
	for command in expected:
		command.append_array(["--model-settings", ProjectSettings.globalize_path("user://model_settings.json")])
	h.eq("_python_candidates() passes just the absolute settings path to the game session", current, expected)

	# 用临时文件模拟两个平台的解释器，不依赖开发机是否装过虚拟环境。
	var win_python := script.get_base_dir().path_join(".venv/Scripts/python.exe")
	var posix_python := script.get_base_dir().path_join(".venv/bin/python")
	for interpreter in [win_python, posix_python]:
		DirAccess.make_dir_recursive_absolute(interpreter.get_base_dir())
		h.check("create virtualenv fixture %s" % interpreter, _write_text(interpreter, "fixture only\n"))
	h.eq("Windows prefers the script's virtualenv and keeps all fallbacks",
		_real_api.python_candidates(script, "Windows"), [[win_python, "-B", script]] + win)
	var embedded := script.get_base_dir().path_join("runtime/python.exe")
	DirAccess.make_dir_recursive_absolute(embedded.get_base_dir())
	h.check("create portable interpreter fixture", _write_text(embedded, "fixture only\n"))
	h.eq("Windows portable build uses its own isolated UTF-8 interpreter",
		_real_api.python_candidates(script, "Windows"), [[embedded, "-B", "-X", "utf8", script]])
	for platform in ["Linux", "macOS"]:
		var args := ["-B", script, "--dynamic-port"] if platform == "macOS" else ["-B", script]
		h.eq("%s prefers the script's virtualenv and keeps all fallbacks" % platform,
			_real_api.python_candidates(script, platform),
			[[posix_python] + args, ["python3"] + args, ["python"] + args])
	h.eq("an alternate script does not inherit the repo virtualenv",
		_real_api._python_candidates(_tmp_root.path_join("alt/game_session.py"))[0][0], current[0][0])
	h.eq("startup timeout defaults to 20 seconds", _real_api.LOCAL_START_TIMEOUT_MSEC, 20000)
	h.check("poll interval stays within 0.25–0.3 seconds",
		_real_api.LOCAL_START_POLL_INTERVAL >= 0.25 and _real_api.LOCAL_START_POLL_INTERVAL <= 0.3)


func _test_bundled_sessions(h) -> void:
	h.section("Backend launch · macOS and Windows bundles and port handshake")
	var contents := _tmp_root.path_join("The Prompt Game.app/Contents")
	var script := contents.path_join("Resources/server/game_session.py")
	var embedded := script.get_base_dir().path_join("runtime/bin/python3")
	var repo := _tmp_root.path_join("repo/client")
	var override_path := _tmp_root.path_join("alt/game_session.py")
	var exe := contents.path_join("MacOS")
	_real_api._bundled_platform = "macOS"
	h.eq("bundle never probes a default port", _real_api.get_backend_address(), "")
	h.eq("missing bundled server cannot fall back to the override or repo",
		_real_api.resolve_session_script(repo, exe, override_path, "macOS"), "")
	DirAccess.make_dir_recursive_absolute(embedded.get_base_dir())
	_write_text(script, "# fixture only\n")
	h.eq("bundle always resolves its own server",
		_real_api.resolve_session_script(repo, exe, override_path, "macOS"), script)
	h.eq("missing bundled runtime cannot fall back to system Python", _real_api._python_candidates(script), [])
	_write_text(embedded, "fixture only\n")
	h.eq("bundle uses its isolated interpreter and an absolute settings path",
		_real_api._python_candidates(script), [[embedded, "-I", "-B", "-X", "utf8", script,
		"--bundled", "--model-settings", ProjectSettings.globalize_path("user://model_settings.json")]])
	_real_api._bundled_platform = "Windows"
	var win_dir := _tmp_root.path_join("独立游戏 The Prompt Game")
	var win_script := win_dir.path_join("server/game_session.py")
	var win_python := win_dir.path_join("server/runtime/python.exe")
	h.eq("Windows single exe never probes an external service", _real_api.get_backend_address(), "")
	h.eq("Windows single exe ignores repo and override when missing bundled script",
		_real_api.resolve_session_script(repo, win_dir, override_path, "Windows"), "")
	DirAccess.make_dir_recursive_absolute(win_python.get_base_dir())
	_write_text(win_script, "# fixture only\n")
	h.eq("Windows single exe only uses adjacent server",
		_real_api.resolve_session_script(repo, win_dir, override_path, "Windows"), win_script)
	h.eq("Windows single exe strictly requires bundled Python", _real_api._python_candidates(win_script), [])
	_write_text(win_python, "fixture only\n")
	var settings := h.tree.root.get_node("GameSettings") as Node
	var original_path: String = settings.model_settings_path
	settings.model_settings_path = settings.MODEL_SETTINGS_PATH
	h.eq("Windows embedded Python receives the public settings path",
		_real_api._python_candidates(win_script), [[win_python, "-B", "-X", "utf8", win_script,
		"--bundled", "--model-settings", ProjectSettings.globalize_path("user://model_settings.json")]])
	settings.model_settings_path = original_path
	var fixture := _tmp_root.path_join("handshake")
	_write_text(fixture, "LUMINA_PORT=50192\r\n")
	_real_api._session = {"stdio": FileAccess.open(fixture, FileAccess.READ), "port": 0}
	h.eq("Windows CRLF port announcement", _real_api._read_session_port(), 50192)
	_real_api._close_session()
	for line in ["LUMINA_PORT=0", "LUMINA_PORT=65536", "LUMINA_PORT=23x", "1234", "PORT=1234"]:
		_write_text(fixture, line + "\n")
		_real_api._session = {"stdio": FileAccess.open(fixture, FileAccess.READ), "port": 0}
		h.eq("reject invalid port announcement " + line, _real_api._read_session_port(), -1)
		_real_api._close_session()
	_write_text(fixture, "LUMINA_PORT=51")
	_real_api._session = {"stdio": FileAccess.open(fixture, FileAccess.READ), "port": 0}
	h.eq("partial announcement waits", _real_api._read_session_port(), 0)
	_real_api._session.stdio.close()
	_write_text(fixture, "234\n")
	_real_api._session.stdio = FileAccess.open(fixture, FileAccess.READ)
	h.eq("partial reads assemble one port", _real_api._read_session_port(), 51234)
	_real_api._close_session()
	var fake := FakeLaunchApi.new()
	fake._bundled_platform = "Windows"
	fake._session = {"port": 51234}
	h.eq("exited child invalidates the address", fake.get_backend_address(), "")
	fake.session_alive = true
	h.eq("live child routes to loopback and the announced port", fake.get_backend_address(), "127.0.0.1:51234")
	fake.free()
	_real_api._bundled_platform = ""


func _test_model_settings(h) -> void:
	h.section("Backend launch · model settings handoff")
	var settings: Node = load("res://scripts/game_settings.gd").new()
	var path := _tmp_root.path_join("模型 配置.json")
	settings.model_settings_path = path
	h.eq("unsaved settings leave server defaults available", settings.get_model_settings().offline, false)
	h.eq("default address and friendly name, without a key", settings.get_model_settings(),
		{"base_url": "https://api.deepseek.com", "model": "DeepSeek Flash", "has_key": false, "offline": false})
	for alias in ["deepseek.com", "api.deepseek.com/", "https://deepseek.com/chat/completions"]:
		h.eq("DeepSeek aliases use the official endpoint", settings._normalize_base_url(alias), "https://api.deepseek.com")
	var url := "https://server.example/v1"
	h.check("a new configuration requires a key", not settings.save_model_settings(url, "chat", "").is_empty())
	h.eq("save OpenAI-compatible full endpoint", settings.save_model_settings(
		" HTTPS://SERVER.example/v1/chat/completions/ ", " chat ", "fixture-key"), "")
	h.eq("only non-secret values reach the UI", settings.get_model_settings(),
		{"base_url": url, "model": "chat", "has_key": true, "offline": false})
	if OS.get_name() in ["macOS", "Linux"]:
		h.eq("model settings are owner-only", FileAccess.get_unix_permissions(path),
			FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	h.eq("a model-only edit preserves the saved key", settings.save_model_settings(url, "new", ""), "")
	h.check("preserved key remains usable", FileAccess.get_file_as_string(path).contains("fixture-key"))
	h.check("never send a retained key to another host",
		not settings.save_model_settings("https://other.example", "new", "").is_empty())
	for invalid in ["http://remote.example", "https://name:pass@server.example", "https://name?key=foo",
			"https://name/#fragment", "https://host:65536", "https:///missing", "https://host/v\n1",
			"http://localhost.example", "https://host\\bad", "https://host/with space"]:
		h.check("invalid address rejected " + invalid, not settings.save_model_settings(invalid, "new", "fixture-key").is_empty())
	for invalid in ["bad key", "sk-xxx", "your-api-key-here", "key\nvalue", "错误"]:
		h.check("invalid key rejected", not settings.save_model_settings(url, "new", invalid).is_empty())
	h.check("no placeholder model", not settings.save_model_settings(url, "your-model", "").is_empty())
	h.eq("invalid edits leave prior settings intact", settings.get_model_settings().model, "new")
	for host in ["localhost", "127.0.0.1", "[::1]"]:
		h.eq("local endpoint " + host, settings.save_model_settings("http://" + host + ":08080/v1", "m", "abc"), "")
		h.eq("local port normalized", settings.get_model_settings().base_url, "http://" + host + ":8080/v1")
	h.eq("clear removes the key", settings.clear_model_settings(), "")
	h.eq("cleared settings prefill DeepSeek while remaining offline", settings.get_model_settings(),
		{"base_url": "https://api.deepseek.com", "model": "DeepSeek Flash", "has_key": false, "offline": true})
	h.eq("explicit offline takes precedence over server environment",
		JSON.parse_string(FileAccess.get_file_as_string(path)), {"offline": true})
	h.check("cleared key cannot be reused", not settings.save_model_settings(url, "new", "").is_empty())
	for invalid in ["bad", "[]", '{"model":0}', '{"offline":"false"}']:
		_write_text(path, invalid)
		h.check("damaged settings fail closed", settings.get_model_settings().offline and not settings.get_model_settings().has_key)
	settings.free()


# ---------- 3. 初始状态与平台门槛 ----------

func _test_runtime_state(h) -> void:
	h.section("Backend launch · initial state and platform gate")
	h.check("initial is_starting() is false", not _real_api.is_starting())
	h.eq("initial get_start_error() is empty", _real_api.get_start_error(), "")
	h.check("suite runs from the Godot editor build (repo layout)", OS.has_feature("editor"))
	h.check("desktop platforms allow local start",
		_real_api.is_desktop_platform() and _real_api.is_desktop_platform("Windows")
		and _real_api.is_desktop_platform("macOS") and _real_api.is_desktop_platform("Linux"))
	h.check("web and mobile are rejected",
		not _real_api.is_desktop_platform("Web") and not _real_api.is_desktop_platform("Android")
		and not _real_api.is_desktop_platform("iOS") and not _real_api.is_desktop_platform("Linux", true))
	h.check("current repo environment reports can_start_local() == true", _real_api.can_start_local())


# ---------- 4. 并发安全：同时调用只启动一次 ----------

func _test_single_flight(h) -> void:
	h.section("Backend launch · concurrent callers share one round")
	var fake := _new_fake(h, "FakeSingleFlightApi")
	fake.reset_for_test()
	fake.probe_delay_frames = 3
	fake.probe_queue = [false, true]
	fake.launch_queue = [true]
	fake.launch_alive_plan = [true]

	var results := {}
	_start_in_background(fake, "first", results)
	await h.wait_frames(1)
	h.check("first caller is still waiting for the round", not results.has("first") and fake.is_starting())
	h.check("first caller probed once before the second call", fake.probe_calls == 1,
		"probes=%d" % fake.probe_calls)
	_start_in_background(fake, "second", results)
	await h.wait_frames(1)
	h.check("second caller waits instead of finishing immediately", not results.has("second"))
	h.check("second caller did not start another probe or launch",
		fake.is_starting() and fake.probe_calls == 1 and fake.launch_commands.is_empty(),
		"probes=%d launches=%s" % [fake.probe_calls, str(fake.launch_commands)])

	var done: bool = await h.wait_until(
		func() -> bool: return results.has("first") and results.has("second"),
		600, "single-flight start")
	h.check("both concurrent callers finish", done, "results=%s" % str(results))
	h.check("both concurrent callers get true",
		results.get("first") == true and results.get("second") == true)
	h.eq("only one interpreter launch happened", fake.launch_commands, ["fake-py"])
	h.eq("both callers shared the same probe round", fake.probe_calls, 2)
	h.check("is_starting() is false after the shared round", not fake.is_starting())
	h.eq("shared success clears the error", fake.get_start_error(), "")
	await _free_node(h, fake)

	# 失败的一轮：两个调用者都收到 false 和同一份可读错误。
	fake = _new_fake(h, "FakeSharedFailureApi")
	fake.reset_for_test()
	fake.probe_delay_frames = 3
	fake.script_path = ""
	results = {}
	_start_in_background(fake, "first", results)
	await h.wait_frames(1)
	_start_in_background(fake, "second", results)
	await h.wait_frames(1)
	h.check("a failing round keeps the second caller waiting", not results.has("second") and fake.is_starting())
	done = await h.wait_until(
		func() -> bool: return results.has("first") and results.has("second"),
		600, "shared failure")
	h.check("both callers of a failing round finish", done, "results=%s" % str(results))
	h.check("both callers of a failing round get false",
		results.get("first") == false and results.get("second") == false)
	h.eq("a failing round only probed once", fake.probe_calls, 1)
	h.check("shared failure exposes the start error", fake.get_start_error().contains("game_session.py"),
		fake.get_start_error())
	h.check("is_starting() is false after the shared failure", not fake.is_starting())
	h.check("a failing round launches nothing", fake.launch_commands.is_empty())

	# 失败后的下一次调用是全新的一轮，可以成功并清掉旧错误。
	fake.script_path = "/fake/server/game_session.py"
	fake.probe_queue = [true]
	var retry_ok: bool = await fake.start_local()
	h.check("retry after a shared failure succeeds when the service is alive", retry_ok)
	h.eq("retry probes once more and does not launch", fake.probe_calls, 2)
	h.eq("retry clears the previous error", fake.get_start_error(), "")
	h.check("retry leaves is_starting() false", not fake.is_starting())
	await _free_node(h, fake)


# ---------- 5. 启动结果与候选回退 ----------

func _test_start_outcomes(h) -> void:
	h.section("Backend launch · start outcomes and interpreter fallback")
	var fake := _new_fake(h, "FakeOutcomeApi")

	fake.reset_for_test()
	fake.probe_queue = [true]
	var ok: bool = await fake.start_local()
	h.check("an already-alive backend returns true", ok)
	h.check("an already-alive backend launches no Python", fake.launch_commands.is_empty())
	h.eq("already-alive keeps the error empty", fake.get_start_error(), "")
	h.check("already-alive leaves is_starting() false", not fake.is_starting())

	fake.reset_for_test()
	fake.probe_queue = [false, true]
	fake.launch_queue = [false, true]
	ok = await fake.start_local()
	h.check("a candidate that cannot launch falls through to the next one", ok)
	h.eq("interpreters are tried in order", fake.launch_commands, ["fake-py", "fake-python"])
	h.eq("fallback success clears the error", fake.get_start_error(), "")
	h.check("fallback success leaves is_starting() false", not fake.is_starting())

	fake.reset_for_test()
	fake.probe_queue = [false, true]
	fake.default_launch = true
	fake.launch_alive_plan = [false, true]
	ok = await fake.start_local()
	h.check("a candidate process that exits falls through to the next one", ok)
	h.eq("an exited candidate is replaced by the next candidate", fake.launch_commands, ["fake-py", "fake-python"])
	h.eq("exit-fallback success clears the error", fake.get_start_error(), "")

	fake.reset_for_test()
	fake.default_launch = true
	fake.launch_alive_plan = [false, false]
	fake.fake_exit_code = 3
	ok = await fake.start_local()
	var err: String = fake.get_start_error()
	h.check("all candidates exiting returns false", not ok)
	h.check("all-exit error is readable and names the failure",
		err.contains("本地服务启动失败") and err.contains("Python"), err)
	h.check("all-exit error lists every attempted candidate",
		err.contains("fake-py") and err.contains("fake-python"), err)
	h.check("all-exit error reports the last exit code", err.contains("退出码 3"), err)
	h.eq("all-exit error tries every candidate", fake.launch_commands.size(), 2)
	h.check("all-exit leaves is_starting() false", not fake.is_starting())

	fake.reset_for_test()
	ok = await fake.start_local()
	err = fake.get_start_error()
	h.check("no launchable interpreter returns false", not ok)
	h.check("no-interpreter error mentions the missing Python", err.contains("未找到可用的 Python 3 解释器"), err)
	h.check("no-interpreter error lists every attempted candidate",
		err.contains("fake-py") and err.contains("fake-python"), err)
	h.eq("no-interpreter attempts every candidate", fake.launch_commands, ["fake-py", "fake-python"])

	fake.reset_for_test()
	fake.script_path = ""
	h.check("can_start_local() is false when no script is found", not fake.can_start_local())
	ok = await fake.start_local()
	err = fake.get_start_error()
	h.check("a missing script returns false", not ok)
	h.check("missing-script error names game_session.py", err.contains("game_session.py"), err)
	h.check("missing-script error mentions LUMINA_SERVER_SCRIPT", err.contains("LUMINA_SERVER_SCRIPT"), err)
	h.check("missing script launches nothing", fake.launch_commands.is_empty())

	fake.reset_start_state_for_tests()
	h.eq("reset_start_state_for_tests clears the start error", fake.get_start_error(), "")
	h.check("reset_start_state_for_tests clears is_starting()", not fake.is_starting())
	await _free_node(h, fake)


# ---------- 6. 超时、重试复用与状态复位 ----------

func _test_timeout_and_retry(h) -> void:
	h.section("Backend launch · timeout, retry reuse and reset")
	var fake := _new_fake(h, "FakeTimeoutApi")
	fake.reset_for_test()
	fake.default_launch = true
	fake._start_timeout_msec = 80
	fake._poll_interval_sec = 0.005
	var started_at := Time.get_ticks_msec()
	var ok: bool = await fake.start_local()
	var elapsed := Time.get_ticks_msec() - started_at
	var err: String = fake.get_start_error()
	h.check("a launched-but-never-ready service times out", not ok)
	h.check("timeout returns within the bounded wait", elapsed < 5000, "elapsed=%d ms" % elapsed)
	h.check("timeout error is readable", err.contains("超时") and err.contains("本地服务"), err)
	h.check("timeout error names the configured limit in seconds", err.contains("1 秒"), err)
	h.check("timeout leaves is_starting() false", not fake.is_starting())
	h.eq("timeout tries the first candidate once", fake.launch_commands, ["fake-py"])
	h.check("a timed-out process stays tracked for a retry", fake.session_alive)

	# 重试时进程仍在运行：继续等它，不重复拉起。
	fake.probe_queue = [false, true]
	var launches_before: int = fake.launch_commands.size()
	var retry_ok: bool = await fake.start_local()
	h.check("retry after timeout can still succeed", retry_ok)
	h.eq("retry reuses the still-running process (no second launch)", fake.launch_commands.size(), launches_before)
	h.eq("retry success clears the timeout error", fake.get_start_error(), "")
	h.check("retry leaves is_starting() false", not fake.is_starting())

	fake.reset_start_state_for_tests()
	h.eq("reset_start_state_for_tests clears the error after timeout", fake.get_start_error(), "")
	h.check("reset_start_state_for_tests clears the running flag", not fake.is_starting())
	await _free_node(h, fake)


# ---------- 7. 管道清理（_close_session / _exit_tree） ----------

func _test_pipe_cleanup(h) -> void:
	h.section("Backend launch · pipe cleanup")
	var fixture := _tmp_root.path_join("pipe_fixture.txt")
	_write_text(fixture, "fixture")
	var handle := FileAccess.open(fixture, FileAccess.READ)
	h.check("pipe fixture handle opens", handle != null and handle.is_open())
	_real_api._session = {"stdio": handle, "pid": 0}
	_real_api._close_session()
	h.check("_close_session() closes held pipe handles", handle != null and not handle.is_open())
	h.check("_close_session() clears the session dictionary", _real_api._session.is_empty())
	_real_api._close_session()
	h.check("_close_session() is safe to call twice", _real_api._session.is_empty())

	var exiting: Node = load(API_SCRIPT_PATH).new()
	h.tree.root.add_child(exiting)
	var handle2 := FileAccess.open(fixture, FileAccess.READ)
	h.check("second pipe fixture handle opens", handle2 != null and handle2.is_open())
	exiting._session = {"stdio": handle2, "pid": 0}
	exiting.queue_free()
	await h.wait_frames(3)
	h.check("leaving the tree (_exit_tree) closes the held pipe", handle2 != null and not handle2.is_open())


# ---------- helpers ----------

func _new_fake(h, node_name: String) -> Node:
	var fake := FakeLaunchApi.new()
	fake.name = node_name
	h.tree.root.add_child(fake)
	return fake


func _free_node(h, node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.queue_free()
		await h.wait_frames(2)


## 启动一个后台调用者；不 await 它，让多个 start_local() 真正同时在途。
func _start_in_background(api: Node, key: String, results: Dictionary) -> void:
	results[key] = await api.start_local()


func _make_fixture_tree() -> String:
	var root := _norm(OS.get_temp_dir()).path_join(
		"lumina_backend_launch_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	for rel in ["repo/client", "repo/server", "repo/builds/windows", "repo/builds/windows/nested",
			"repo/bin", "alt", "empty/client", "empty/windows"]:
		DirAccess.make_dir_recursive_absolute(root.path_join(rel))
	_write_text(root.path_join("repo/server/game_session.py"), "# fixture only; never executed\n")
	_write_text(root.path_join("repo/builds/windows/Lumina-Workshop.exe"), "fixture only\n")
	_write_text(root.path_join("alt/game_session.py"), "# alternate fixture; never executed\n")
	return root


func _write_text(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _norm(path: String) -> String:
	return path.strip_edges().replace("\\", "/").simplify_path()


func _has_no_duplicates(items: Array) -> bool:
	var seen := {}
	for item in items:
		if seen.has(item):
			return false
		seen[item] = true
	return true


func _candidates_are_well_formed(candidates: Array, script: String) -> bool:
	for command in candidates:
		if not command is Array or command.size() < 3:
			return false
		if not ("-B" in command):
			return false
		if script not in command:
			return false
		if str(command[0]).is_empty():
			return false
	return true


func _cleanup(h) -> void:
	if _real_api != null and is_instance_valid(_real_api):
		_real_api.queue_free()
		_real_api = null
	await h.wait_frames(2)
	if not _tmp_root.is_empty():
		_remove_tree(_tmp_root)
		_tmp_root = ""


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true  # 包括测试创建的 .venv。
	var files: Array[String] = []
	var dirs: Array[String] = []
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			if dir.current_is_dir():
				dirs.append(path.path_join(entry))
			else:
				files.append(path.path_join(entry))
		entry = dir.get_next()
	dir.list_dir_end()
	for file_path in files:
		DirAccess.remove_absolute(file_path)
	for dir_path in dirs:
		_remove_tree(dir_path)
	DirAccess.remove_absolute(path)


## 离线 fake：覆盖所有会触碰真实网络/进程的钩子，只驱动真实的 start_local() 状态机。
## _probe_local_service / _launch_command / _session_running 都不接触 5000 端口或系统进程。
class FakeLaunchApi extends "res://scripts/api_client.gd":
	var probe_queue: Array = []
	var default_probe := false
	var probe_calls := 0
	var probe_delay_frames := 0
	var launch_queue: Array = []
	var default_launch := false
	var launch_commands: Array = []
	var launch_alive_plan: Array = []
	var session_alive := false
	var script_path := "/fake/server/game_session.py"
	var candidate_names: Array = []
	var fake_exit_code := -1

	func reset_for_test() -> void:
		probe_queue.clear()
		default_probe = false
		probe_calls = 0
		probe_delay_frames = 0
		launch_queue.clear()
		default_launch = false
		launch_commands.clear()
		launch_alive_plan.clear()
		session_alive = false
		script_path = "/fake/server/game_session.py"
		candidate_names.clear()
		fake_exit_code = -1
		_start_timeout_msec = LOCAL_START_TIMEOUT_MSEC
		_poll_interval_sec = LOCAL_START_POLL_INTERVAL
		reset_start_state_for_tests()

	func _probe_local_service() -> bool:
		probe_calls += 1
		for _frame in probe_delay_frames:
			await get_tree().process_frame
		if not probe_queue.is_empty():
			return bool(probe_queue.pop_front())
		return default_probe

	func _session_script() -> String:
		return script_path

	func _python_candidates(script: String = "") -> Array:
		var names: Array = candidate_names if not candidate_names.is_empty() else ["fake-py", "fake-python"]
		var commands: Array = []
		for candidate_name in names:
			commands.append([str(candidate_name), "-B", script])
		return commands

	func _launch_command(command: Array) -> bool:
		launch_commands.append(_command_label(command))
		var launched := default_launch
		if not launch_queue.is_empty():
			launched = bool(launch_queue.pop_front())
		if not launched:
			return false
		if not launch_alive_plan.is_empty():
			session_alive = bool(launch_alive_plan.pop_front())
		else:
			session_alive = true
		return true

	func _session_running() -> bool:
		return session_alive

	func _session_exit_code() -> int:
		return fake_exit_code
