extends RefCounted

## 单一关卡注册表 + 流程流转（P1-4）。
##
## 用法（静态调用，无需实例化）：
##   const StageFlow = preload("res://scripts/stage_flow.gd")
##   var def := StageFlow.def_for_scene(scene_file_path)   # {id, api_level, title, scene}
##   StageFlow.goto_next(self, def.id)                     # 穿过星门进入下一关
##   StageFlow.restart(self)                               # 终局重开，回到第一关
##
## 约定：
##   - STAGES 的顺序就是玩家流程顺序，也是 TaskBook 的关卡序号来源。
##   - `api_level` 是发给后端的 level_id（第 3 关场景叫 ruin_shrine，后端契约叫 ruin）。
##   - 新增一关只需在 STAGES 里加一项；关卡脚本不再硬编码 STAGE_ID / NEXT_SCENE 等常量。
##   - 场景脚本通过 `scene_file_path` 反查自己的定义，避免 id 与场景文件两处维护。
##   - 不声明 class_name，避免与使用方 `const StageFlow = preload(...)` 的局部常量重名。

const STAGES: Array[Dictionary] = [
	{
		"id": "swan_lake",
		"api_level": "swan_lake",
		"title": "月光天鹅湖",
		"scene": "res://scenes/stages/swan_lake/swan_lake.tscn",
	},
	{
		"id": "alchemy_table",
		"api_level": "alchemy_table",
		"title": "微光炼金台",
		"scene": "res://scenes/stages/alchemy_table/alchemy_table.tscn",
	},
	{
		"id": "ruin_shrine",
		"api_level": "ruin",
		"title": "野外晶石阵",
		"scene": "res://scenes/stages/ruin_shrine/ruin_stage.tscn",
	},
	{
		"id": "flower_garden",
		"api_level": "flower_garden",
		"title": "魔药对称花园",
		"scene": "res://scenes/stages/flower_garden/flower_garden.tscn",
	},
	{
		"id": "context_archive",
		"api_level": "context_archive",
		"title": "星灯藏书阁",
		"scene": "res://scenes/stages/context_archive/context_archive.tscn",
	},
	{
		"id": "starlight_festival",
		"api_level": "starlight_festival",
		"title": "星灯节庆典广场",
		"scene": "res://scenes/stages/starlight_festival/starlight_festival.tscn",
	},
]


# ========== 1. 注册表查询 ==========
## 按流程顺序返回全部关卡定义（深拷贝，防止调用方意外改动注册表）。
static func all() -> Array[Dictionary]:
	var copied: Array[Dictionary] = []
	for def: Dictionary in STAGES:
		copied.append(def.duplicate(true))
	return copied


static func count() -> int:
	return STAGES.size()


static func first_id() -> String:
	if STAGES.is_empty():
		return ""
	return str(STAGES[0].get("id", ""))


## 按 id 取关卡定义；未知 id 返回空字典。
static func def_for_id(id: String) -> Dictionary:
	var needle := id.strip_edges()
	if needle.is_empty():
		return {}
	for def: Dictionary in STAGES:
		if str(def.get("id", "")) == needle:
			return def.duplicate(true)
	return {}


## 按场景路径取关卡定义；兼容 res:// 路径、项目内绝对路径与相对路径。
## 关卡脚本在 _ready 中传 `scene_file_path` 即可。
static func def_for_scene(scene_path: String) -> Dictionary:
	var needle := _normalize_scene_path(scene_path)
	if needle.is_empty():
		return {}
	for def: Dictionary in STAGES:
		if _normalize_scene_path(str(def.get("scene", ""))) == needle:
			return def.duplicate(true)
	return {}


## 关卡在流程中的下标（0 起）；未知关卡返回 -1。
static func index_of(id: String) -> int:
	var needle := id.strip_edges()
	for index in STAGES.size():
		if str(STAGES[index].get("id", "")) == needle:
			return index
	return -1


## 下一关 id；末关或未知关卡返回 ""。
static func next_id(id: String) -> String:
	var index := index_of(id)
	if index < 0 or index + 1 >= STAGES.size():
		return ""
	return str(STAGES[index + 1].get("id", ""))


static func api_level_for(id: String) -> String:
	return str(def_for_id(id).get("api_level", ""))


static func title_for(id: String) -> String:
	return str(def_for_id(id).get("title", ""))


static func scene_for(id: String) -> String:
	return str(def_for_id(id).get("scene", ""))


# ========== 2. 流程流转 ==========
## 切换到指定关卡场景。成功返回 true；未知关卡 / 场景切换失败时 push_error 并返回 false（不崩溃）。
## 注意：这里直接调用 change_scene_to_file 而不 call_deferred，以便立刻检查返回码；
## 旧场景实际释放发生在当前帧末尾（Godot 的既有语义），调用方在返回后不要继续操作旧场景节点。
static func goto_stage(stage: Node, stage_id: String) -> bool:
	var def := def_for_id(stage_id)
	if def.is_empty():
		push_error("StageFlow.goto_stage: 未知关卡 id: %s" % stage_id)
		return false
	var tree := _tree_of(stage)
	if tree == null:
		push_error("StageFlow.goto_stage: 关卡节点不在场景树中，无法切换到 %s" % stage_id)
		return false
	var path := str(def.get("scene", ""))
	var err := tree.change_scene_to_file(path)
	if err != OK:
		push_error("StageFlow.goto_stage: 切换场景失败（%s，错误码 %d）" % [path, err])
		return false
	return true


## 前往当前关卡的下一关；末关返回 false 并 push_error（由调用方决定如何提示，不应崩）。
static func goto_next(stage: Node, current_id: String) -> bool:
	var next := next_id(current_id)
	if next.is_empty():
		push_error("StageFlow.goto_next: 关卡 %s 已是最后一关或未注册，没有下一关" % current_id)
		return false
	return goto_stage(stage, next)


## 重开：回到第一关（终局「重新开始」/测试用）。
static func restart(stage: Node) -> bool:
	return goto_stage(stage, first_id())


# ========== 3. 内部工具 ==========
static func _tree_of(stage: Node) -> SceneTree:
	if stage == null or not is_instance_valid(stage):
		return null
	if not stage.is_inside_tree():
		return null
	var tree := stage.get_tree()
	if tree == null or not is_instance_valid(tree):
		return null
	return tree


static func _normalize_scene_path(path: String) -> String:
	var p := path.strip_edges().replace("\\", "/")
	if p.is_empty():
		return ""
	if p.begins_with("res://"):
		return p.simplify_path()
	if p.is_absolute_path():
		# 兼容测试/工具传入 ProjectSettings.globalize_path 后的绝对路径。
		var root := ProjectSettings.globalize_path("res://").replace("\\", "/")
		if not root.ends_with("/"):
			root += "/"
		if p.begins_with(root):
			return ("res://" + p.substr(root.length())).simplify_path()
		return p.simplify_path()
	# 相对路径按项目根解析。
	return ("res://" + p).simplify_path()
