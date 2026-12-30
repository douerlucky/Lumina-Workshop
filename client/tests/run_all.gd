extends SceneTree

## Lumina's Workshop — headless QA suite entry point (offline, deterministic).
##
## Usage (from the repository root, via the PowerShell wrapper):
##   powershell -ExecutionPolicy Bypass -File client/tests/run_tests.ps1
##
## Or directly (the `--fixed-fps 60` engine argument is REQUIRED with `--strict`):
##   godot --headless --fixed-fps 60 --path client --script res://tests/run_all.gd -- \
##       [--strict] [--json=<abs path>] [--only=<module substring>] [--run-id=<token>]
##
## `--fixed-fps 60` makes game timers/tweens run in simulated time (a 1 s timer
## finishes almost instantly), so offline E2E runs in a couple of real seconds.
## Strict mode (`--strict`) refuses to run when simulated time is not accelerated:
## Godot 4.8 strips the space-separated `--fixed-fps 60` from
## `OS.get_cmdline_args()` (only the ignored `--fixed-fps=60` spelling survives),
## so the check scans the args AND measures a 0.25 s SceneTree timer in real time.
##
## The script swaps the ApiClient autoload onto `support/offline_api_stub.gd`
## for the whole run: no Flask / LLM / network is used.
##
## Exit codes:
##   0  all selected checks passed and the requested JSON report was written
##   1  test failures (or PENDING under --strict) / `--only` matched no module /
##      JSON report could not be written or verified
##   2  invalid arguments, or --strict without accelerated (fixed-fps) time
##
## Stdout contract consumed by run_tests.ps1 (ASCII, stable):
##   QA_MODULE:  name=<module> pass=<n> fail=<n> pending=<n> skip=<n> effective_failures=<n>
##   QA_SUMMARY: strict=<bool> pass=<n> fail=<n> pending=<n> skip=<n> effective_failures=<n> modules_selected=<n> modules_executed=<n> json_ok=<bool> run_id=<token>
##   QA_RESULT:  PASS|FAIL exit=<code>
## The JSON report is authoritative; PS also cross-checks the QA_SUMMARY line.

const Harness = preload("res://tests/support/harness.gd")
const OFFLINE_STUB := "res://tests/support/offline_api_stub.gd"
const MODULES := [
	"res://tests/test_backend_launch.gd",
	"res://tests/test_scene_load.gd",
	"res://tests/test_stage_flow.gd",
	"res://tests/test_stage1_swan.gd",
	"res://tests/test_request_lifetime.gd",
	"res://tests/test_stage3_ruin.gd",
	"res://tests/test_stage4_garden.gd",
	"res://tests/test_lamp_panel.gd",
	"res://tests/test_stage5_archive.gd",
	"res://tests/test_stage6_festival.gd",
	"res://tests/test_task_book_integration.gd",
	"res://tests/test_scene_chain.gd",
	"res://tests/test_main_menu.gd",
	"res://tests/test_pause_menu.gd",
	"res://tests/test_game_settings.gd",
]
## Simulated-time probe: with `--fixed-fps 60` this timer fires in ~0-2 ms real;
## without it, Godot paces frames in real time and a 0.25 s timer costs ~180 ms.
const SIM_TIME_PROBE_SECONDS := 0.25
const SIM_TIME_MAX_REAL_MS := 120

var _h: RefCounted
var _strict := false
var _json_path := ""
var _only := ""
var _run_id := ""
var _arg_errors: Array[String] = []
var _matched_modules: Array[String] = []
var _module_entries: Array[Dictionary] = []
var _fixed_fps_measured := false
var _fixed_fps_probe_ms := -1
var _fixed_fps_arg := -1
var _abort_exit := -1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await _measure_fixed_fps()
	_parse_args(OS.get_cmdline_user_args())
	_h = Harness.new()
	_h.setup(self, _strict)
	print("Lumina's Workshop — headless QA suite")
	print("Godot %s | strict=%s | fixed-fps=%s | offline ApiClient stub" % [
		Engine.get_version_info()["string"], str(_strict), _fixed_fps_description(),
	])
	if _fixed_fps_arg > 0 and not _fixed_fps_measured:
		print("NOTE: --fixed-fps was present in OS.get_cmdline_args() but simulated time is NOT accelerated.")
		print("      Godot only honours the space-separated form (`--fixed-fps 60`); `--fixed-fps=60` is ignored.")

	if not _arg_errors.is_empty():
		_h.section("Arguments")
		for message: String in _arg_errors:
			_h.check("valid command-line arguments", false, message)
		_abort_exit = 2
		await _finish()
		return

	if _strict and not _fixed_fps_measured:
		_h.section("Strict preconditions")
		_h.check("strict mode requires accelerated simulated time (--fixed-fps 60)", false,
			"a %.2fs timer took %d ms real; run: godot --headless --fixed-fps 60 --path client --script res://tests/run_all.gd -- --strict" % [
				SIM_TIME_PROBE_SECONDS, _fixed_fps_probe_ms])
		_abort_exit = 2
		await _finish()
		return

	await _swap_offline_stub()
	await _run_modules()
	await _finish()


# ========== 1. arguments / fixed-fps ==========

func _parse_args(args: PackedStringArray) -> void:
	for arg: String in args:
		if arg == "--strict":
			_strict = true
		elif arg.begins_with("--json="):
			_json_path = arg.trim_prefix("--json=").strip_edges()
			if _json_path.is_empty():
				_arg_errors.append("--json= requires a non-empty output path")
		elif arg.begins_with("--only="):
			_only = arg.trim_prefix("--only=").strip_edges()
			if _only.is_empty():
				_arg_errors.append("--only= requires a non-empty module substring")
		elif arg.begins_with("--run-id="):
			_run_id = arg.trim_prefix("--run-id=").strip_edges()
			if _run_id.is_empty():
				_arg_errors.append("--run-id= requires a non-empty token")
		elif arg == "--help" or arg == "-h":
			_arg_errors.append("help requested: see the usage block at the top of client/tests/run_all.gd")
		else:
			_arg_errors.append("unknown argument: %s (supported: --strict, --json=<path>, --only=<substr>, --run-id=<token>)" % arg)


func _measure_fixed_fps() -> void:
	_fixed_fps_arg = _fixed_fps_arg_value(OS.get_cmdline_args())
	for _i in 3:
		await process_frame
	var started := Time.get_ticks_msec()
	await create_timer(SIM_TIME_PROBE_SECONDS).timeout
	_fixed_fps_probe_ms = Time.get_ticks_msec() - started
	_fixed_fps_measured = _fixed_fps_probe_ms <= SIM_TIME_MAX_REAL_MS


func _fixed_fps_arg_value(args: PackedStringArray) -> int:
	for index in args.size():
		var arg: String = args[index]
		if arg == "--fixed-fps" and index + 1 < args.size():
			return int(args[index + 1])
		if arg.begins_with("--fixed-fps="):
			return int(arg.trim_prefix("--fixed-fps="))
	return -1


func _fixed_fps_description() -> String:
	if _fixed_fps_measured:
		return "on (probe: %.2fs simulated in %d ms real)" % [SIM_TIME_PROBE_SECONDS, _fixed_fps_probe_ms]
	return "OFF (probe: %.2fs simulated in %d ms real; strict requires --fixed-fps 60)" % [
		SIM_TIME_PROBE_SECONDS, _fixed_fps_probe_ms]


# ========== 2. offline stub + modules ==========

func _swap_offline_stub() -> void:
	var api := root.get_node_or_null("ApiClient")
	if api == null:
		_h.check("ApiClient autoload present", false)
		return
	var original: Script = api.get_script()
	var stub: Script = load(OFFLINE_STUB)
	if stub == null:
		_h.check("offline ApiClient stub loads", false, OFFLINE_STUB)
		return
	api.set_script(stub)
	print("ApiClient swapped to offline stub (was %s)" % (
		original.resource_path if original != null else "<no script>"))


func _run_modules() -> void:
	var selected: Array[String] = []
	for module_path: String in MODULES:
		if _only.is_empty() or module_path.contains(_only):
			selected.append(module_path)
	_matched_modules = selected
	for module_path: String in MODULES:
		_module_entries.append({
			"path": module_path,
			"name": module_path.get_file().get_basename(),
			"selected": module_path in selected,
			"executed": false,
			"ok": false,
			"pass": 0,
			"fail": 0,
			"pending": 0,
			"skip": 0,
			"effective_failures": 0,
		})

	_h.module_name = "selection"
	_h.section("Module selection")
	if _only.is_empty():
		print("  all %d modules selected" % MODULES.size())
	else:
		var valid_names: Array[String] = []
		for module_path: String in MODULES:
			valid_names.append(module_path.get_file().get_basename())
		print("  --only=%s -> %d of %d modules: %s" % [_only, selected.size(), MODULES.size(), ", ".join(selected)])
		if selected.is_empty():
			_h.check("--only matches at least one module", false,
				"--only=%s matched 0 of %d modules; valid module names: %s" % [
					_only, MODULES.size(), ", ".join(valid_names)])
	if selected.is_empty():
		return

	for module_path: String in selected:
		await _run_single_module(module_path)


func _run_single_module(module_path: String) -> void:
	var entry := _entry_for(module_path)
	var module_name: String = entry["name"]
	_h.module_name = module_name
	_h.section("Module · " + module_name)
	var start: int = _h.results.size()
	print("  path: %s" % module_path)
	var module_script: Script = load(module_path)
	if module_script == null:
		_h.check("module loads: %s" % module_name, false, "load(%s) returned null" % module_path)
	else:
		var module: Object = module_script.new()
		if module == null or not module.has_method("run"):
			_h.check("module exposes run(h, tree): %s" % module_name, false, module_path)
		else:
			await module.run(_h, self)

	await _h.free_remaining()
	await _h.wait_frames(2)

	entry["executed"] = true
	_collect_module_counts(entry, start, _h.results.size())
	if entry["pass"] + entry["fail"] + entry["pending"] + entry["skip"] == 0:
		_h.check("module recorded at least one check: %s" % module_name, false,
			"the module finished without recording any PASS/FAIL result")
		_collect_module_counts(entry, start, _h.results.size())
	entry["effective_failures"] = int(entry["fail"]) + (int(entry["pending"]) if _strict else 0)
	entry["ok"] = int(entry["effective_failures"]) == 0
	print("QA_MODULE: name=%s pass=%d fail=%d pending=%d skip=%d effective_failures=%d" % [
		module_name, entry["pass"], entry["fail"], entry["pending"], entry["skip"], entry["effective_failures"]])


func _entry_for(module_path: String) -> Dictionary:
	for entry: Dictionary in _module_entries:
		if entry["path"] == module_path:
			return entry
	return {}


func _collect_module_counts(entry: Dictionary, start: int, finish: int) -> void:
	var pass_count := 0
	var fail_count := 0
	var pending_count := 0
	var skip_count := 0
	for index in range(start, mini(finish, _h.results.size())):
		match str(_h.results[index]["status"]):
			"PASS": pass_count += 1
			"FAIL": fail_count += 1
			"PENDING": pending_count += 1
			"SKIP": skip_count += 1
	entry["pass"] = pass_count
	entry["fail"] = fail_count
	entry["pending"] = pending_count
	entry["skip"] = skip_count


# ========== 3. report + exit ==========

func _build_report(summary: Dictionary) -> Dictionary:
	var executed := 0
	for entry: Dictionary in _module_entries:
		if bool(entry["executed"]):
			executed += 1
	return {
		"godot": Engine.get_version_info()["string"],
		"fixed_fps": _fixed_fps_measured,
		"fixed_fps_probe_ms": _fixed_fps_probe_ms,
		"fixed_fps_arg": _fixed_fps_arg,
		"strict": _strict,
		"run_id": _run_id,
		"only": _only,
		"timestamp": Time.get_datetime_string_from_system(true),
		"modules_total": MODULES.size(),
		"modules_selected": _matched_modules.size(),
		"modules_executed": executed,
		"modules": _module_entries,
		"summary": summary,
		"results": _h.results,
	}


## Writes, closes and re-reads the report; returns false (and prints ERROR) when
## the target path cannot be written or the file does not parse back as JSON.
func _write_report(path: String, report: Dictionary) -> bool:
	var payload := JSON.stringify(report, "  ") + "\n"
	if payload.strip_edges().is_empty() or payload == "\n":
		print("ERROR: JSON serialisation produced an empty report")
		return false
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("ERROR: could not open JSON report for writing: %s (error=%d)" % [path, FileAccess.get_open_error()])
		return false
	handle.store_string(payload)
	var write_error := handle.get_error()
	handle.close()
	if write_error != OK:
		print("ERROR: could not write JSON report: %s (error=%d)" % [path, write_error])
		return false
	var verify := FileAccess.open(path, FileAccess.READ)
	if verify == null:
		print("ERROR: JSON report disappeared after writing: %s" % path)
		return false
	var text := verify.get_as_text()
	verify.close()
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		print("ERROR: JSON report failed to parse back after writing: %s" % path)
		return false
	return true


func _finish() -> void:
	await _h.free_remaining()
	var summary: Dictionary = _h.build_summary()
	var report := _build_report(summary)
	var report_ok := true
	if not _json_path.is_empty():
		report_ok = _write_report(_json_path, report)
		if not report_ok:
			_h.check("JSON report written: %s" % _json_path, false,
				"the requested JSON report could not be written or verified")
	summary = _h.summary()

	var effective := int(summary["effective_failures"])
	var exit_code := 0
	if _abort_exit >= 0:
		exit_code = _abort_exit
	elif effective > 0 or not report_ok:
		exit_code = 1
	var executed := 0
	for entry: Dictionary in _module_entries:
		if bool(entry["executed"]):
			executed += 1
	print("QA_SUMMARY: strict=%s pass=%d fail=%d pending=%d skip=%d effective_failures=%d modules_selected=%d modules_executed=%d json_ok=%s run_id=%s" % [
		str(_strict), summary["pass"], summary["fail"], summary["pending"], summary["skip"],
		effective, _matched_modules.size(), executed, str(report_ok), _run_id])
	print("QA_RESULT: %s exit=%d" % ["PASS" if exit_code == 0 else "FAIL", exit_code])
	if report_ok and not _json_path.is_empty():
		print("JSON report: %s" % _json_path)
	quit(exit_code)
