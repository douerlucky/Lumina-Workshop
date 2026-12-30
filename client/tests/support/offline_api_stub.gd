extends Node

## Offline test double for the `ApiClient` autoload.
##
## run_all.gd swaps this script onto the existing autoload node (`set_script`)
## before instantiating any stage, so every stage sees a backend that is never
## alive. That keeps the whole suite deterministic even if another process happens
## to have Flask running on port 5000, and guarantees no real LLM call is made.
##
## Methods are coroutines on purpose: stage code always writes
## `await ApiClient.is_backend_alive()` / `await ApiClient.parse_instruction(...)`.

var calls: Array[Dictionary] = []
## 可选：按指令子串返回预置响应，供需要多步后端语义的离线用例使用
## （例如第 1 关 FMM 的「白天鹅」/「白色的天鹅」分支）。为空时保持纯离线兜底。
var scripted: Dictionary = {}
## 可选：默认 false（后端不可达 → 各关走离线兜底）。测试可临时置 true 模拟
## “后端可达但返回错误响应”，以覆盖 api_level 传参、grid 载荷与错误兜底路径；
## 使用后必须恢复为 false（测试模块收尾时 reset）。
var alive: bool = false
## 每次请求开始时确定等待帧数，便于模拟旧响应晚于重开面板到达。
var response_frames := 1


func is_backend_alive() -> bool:
	await get_tree().process_frame
	return alive


func can_start_local() -> bool:
	return false


func start_local() -> bool:
	return false


func parse_instruction(level_id: String, instruction: String, extra: Dictionary = {}) -> Dictionary:
	calls.append({"level_id": level_id, "instruction": instruction, "extra": extra})
	for frame in response_frames:
		await get_tree().process_frame
	for key: String in scripted:
		if key in instruction:
			var response: Variant = scripted[key]
			return response.duplicate(true) if response is Dictionary else {}
	# 与后端错误契约同形：非 200 响应由 ApiClient 归一为 {error, status, code}。
	return {"error": "离线测试桩：未启用 Flask 后端。", "status": 0, "code": "network"}
