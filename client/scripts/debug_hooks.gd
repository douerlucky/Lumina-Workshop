extends Node

## 集中调试 / 测试开关（Autoload 名：DebugHooks，P1-5）。
##
## 目的：把散落在各关卡里的测试后门（如旧的 fast_mode / backend_enabled / force_offline）
## 收敛到一个默认关闭的入口，避免测试开关散落生产代码。
##
## 约定：
##   - 默认全部关闭；游戏正常游玩行为不受影响。
##   - 仅在 debug 构建（编辑器 / 调试运行 / 无头测试）生效；release 导出时读取恒为 false、
##     写入被忽略，防止测试开关进入生产包。
##   - 测试在 setup 阶段设置，teardown 时调用 reset()。
##   - 用法：
##       DebugHooks.fast_animations = true          # 加速/跳过演出等待
##       DebugHooks.backend_disabled = true         # 模拟后端不可用，强制走离线兜底
##       DebugHooks.reset()
##       if DebugHooks.is_fast(): ...
##       if DebugHooks.is_backend_disabled(): ...

var _fast_animations: bool = false
var _backend_disabled: bool = false

## 测试/调试用：加速或跳过演出等待（不改变规则判定）。
var fast_animations: bool:
	get:
		return _fast_animations and _debug_enabled()
	set(value):
		_fast_animations = bool(value) and _debug_enabled()

## 测试/调试用：禁用后端请求，强制各关走离线兜底路径。
var backend_disabled: bool:
	get:
		return _backend_disabled and _debug_enabled()
	set(value):
		_backend_disabled = bool(value) and _debug_enabled()


## 清空所有调试开关（恢复默认关闭）。
func reset() -> void:
	_fast_animations = false
	_backend_disabled = false


## 当前构建是否允许调试开关生效（release 导出恒为 false）。
func is_enabled() -> bool:
	return _debug_enabled()


func is_fast() -> bool:
	return fast_animations


func is_backend_disabled() -> bool:
	return backend_disabled


static func _debug_enabled() -> bool:
	return OS.is_debug_build()
