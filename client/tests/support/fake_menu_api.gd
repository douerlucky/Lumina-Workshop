extends Node

## 主菜单 / 设置 / 制作人测试用 `ApiClient` 替身（离线，不启动进程、不访问 5000 端口）。
##
## 用法（见 test_main_menu.gd）：
##   var original: Script = api.get_script()
##   api.set_script(load("res://tests/support/fake_menu_api.gd"))
##   api.reset_for_test()
##   api.alive = false          # is_backend_alive() 的返回值
##   api.start_result = true    # 下一轮 start_local() 的结果
##   api.start_delay_frames = 4 # 启动耗时（以 process_frame 计）
##   ...
##   api.set_script(original)   # 测试结束务必恢复 run_all 安装的 offline_api_stub
##
## 并发语义与真实 ApiClient 对齐（简化版）：
##   * 已有后端存活（alive == true）时 start_local() 立即成功，不增加 start_calls；
##   * 已有一轮启动在途时，再次调用只等待同一轮并返回同一结果（start_calls 只加一次）；
##   * 成功时 alive 变为 true；失败时 get_start_error() 返回可配置的中文错误；
##   * 成功 / 失败 / 超时都在返回前把 is_starting() 复位为 false。
##
## 不触碰网络 / 系统进程 / OS.execute_with_pipe，只 await 场景树的 process_frame。

signal round_finished

const DEFAULT_START_ERROR := "本地灯灵启动失败（测试桩）：未找到可用的 Python 3.12 解释器。"

## is_backend_alive() 的返回值。
var alive := false
## can_start_local() 的返回值（false 表示当前环境不允许自动启动）。
var can_start := true
## 下一轮 start_local() 的结果；成功后 fake 会把自己标记为 alive。
var start_result := true
## 一轮启动等待的 process_frame 数（0 表示立即完成）。
var start_delay_frames := 0
## 启动失败时 get_start_error() 返回的可读文案。
var start_error := DEFAULT_START_ERROR

## start_local() 实际被调用（开启新一轮启动）的次数（共享同一轮的并发调用不重复计数）。
var start_calls := 0
## is_backend_alive() 被调用的次数。
var alive_calls := 0

var _starting := false
var _round_result := false
var _last_error := ""


## 恢复初始配置（不改变“是否已在途”，只清理已结束的状态）。
func reset_for_test() -> void:
	if _starting:
		# 释放仍在等待同一轮的调用者，避免残留的 await 卡住测试收尾。
		_round_result = false
		_starting = false
		round_finished.emit()
	alive = false
	can_start = true
	start_result = true
	start_delay_frames = 0
	start_error = DEFAULT_START_ERROR
	start_calls = 0
	alive_calls = 0
	_round_result = false
	_last_error = ""


## 与真实 ApiClient 同名的测试清理入口：只清启动状态（保留 alive 等配置）。
func reset_start_state_for_tests() -> void:
	if _starting:
		_round_result = false
		_starting = false
		round_finished.emit()
	_round_result = false
	_last_error = ""


func is_backend_alive() -> bool:
	alive_calls += 1
	await get_tree().process_frame
	return alive


func get_backend_address() -> String:
	return "127.0.0.1:53218" if alive else ""


func can_start_local() -> bool:
	return can_start


func is_starting() -> bool:
	return _starting


func get_start_error() -> String:
	return _last_error


## 模拟一轮本地启动：已有 alive 直接成功；否则按 start_result 成功/失败。
## 与真实 ApiClient 一样是协程，菜单里统一用 `await ApiClient.start_local()`。
func start_local() -> bool:
	if _starting:
		# 已有启动在途：等同一轮结束并返回同一结果，不重复启动、不增加 start_calls。
		await round_finished
		return _round_result
	# 在第一次 await 之前同步占位，避免并发调用同时通过 _starting 判断。
	_starting = true
	start_calls += 1
	_round_result = false
	_last_error = ""
	for _frame in maxi(start_delay_frames, 0):
		await get_tree().process_frame
	var ok := alive
	if not ok and start_result:
		alive = true
		ok = true
	if not ok:
		_last_error = start_error
	_round_result = ok
	_starting = false
	round_finished.emit()
	return ok


## 主菜单不会在 _ready 里解析指令；保留同名方法以便关卡代码误触时走离线兜底。
func parse_instruction(_level_id: String, _instruction: String, _extra: Dictionary = {}) -> Dictionary:
	await get_tree().process_frame
	return {"error": "fake_menu_api：离线测试桩不提供后端解析。", "status": 0, "code": "network"}
