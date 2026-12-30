extends CanvasLayer

## 全局随身「魔女手账 / 任务书」Autoload（项目内单例名：TaskBook）。
##
## 数据与输入由本脚本管理，画面委托 res://scenes/ui/task_book.tscn。
## 对外稳定 API（第 1~6 关、QA 测试均可调用）：
##   begin_stage(stage_id, title, objective) / set_objective(text)
##   add_clue(clue_id, title, body)
##   toggle() / close_book() / open_book() / is_open() / reset()
## 只读查询（测试/调试）：
##   get_current_stage_id() / get_current_stage() / get_clues(stage_id = "")
##   get_stage_ids() / get_unread_count() / get_state() / has_blocking_modal()
##
## 交互约定：
##   - F（InputMap 动作 toggle_book，兼容物理 F）开关手账；打开时 F / ESC 关闭；
##     打开时吞掉全部键盘输入，并通过玩家原因锁（&"task_book"）禁用移动。
##   - 其它模态面板（LampPanel/StelePanel/WordTilePanel/Finale 等）在自己 _ready 时调用
##     register_modal(self) 登记（自动加入 group: modal_ui）；只有已登记且可见的模态才阻塞。
##     模态可见时，F 不打开手账，也不抢它们的键盘输入（输入框仍可输入 f / ESC）。
##   - 线索按当前关卡分组归档，跨关保留可回看；从终局重开回到 swan_lake 时清空。

const VIEW_SCENE := preload("res://scenes/ui/task_book.tscn")
const StageFlow = preload("res://scripts/stage_flow.gd")
const MODAL_GROUP := &"modal_ui"
const PLAYER_GROUP := &"lumina"
const TASK_BOOK_LOCK := &"task_book"
const BOOK_ACTION := &"toggle_book"
const FALLBACK_STAGE_ID := "misc"
const FALLBACK_STAGE_TITLE := "旅途线索"
const FALLBACK_STAGE_OBJECTIVE := "读过的线索都会自动收进手账。"
const SCROLL_STEP := 18
const TOAST_TITLE_LIMIT := 16
const LAYER_INDEX := 40

var _view: Control
var _open: bool = false
var _current_stage: String = ""
var _stage_order: Array[String] = []
## stage_id -> {"title": String, "objective": String, "clues": Array[Dictionary]}
## 每条线索：{"id": String, "title": String, "body": String, "unread": bool}
var _stages: Dictionary = {}
## 本次打开手账期间需要高亮「新」的线索（"stage_id/clue_id"）。
var _fresh_keys: Dictionary = {}
var _pending_toast: String = ""
var _pending_toast_title: String = ""
var _modal_visible: bool = false
## 已登记模态面板（只查这张表，不再每帧全树扫描 / 名字兜底）。
var _modals: Array[Node] = []
## 打开手账时持有 &"task_book" 锁的玩家；找不到时在后续帧重试。
var _player: Node
var _scene_ref: Node


func _ready() -> void:
	layer = LAYER_INDEX
	_view = VIEW_SCENE.instantiate()
	add_child(_view)
	if _view.has_signal("close_requested"):
		_view.close_requested.connect(close_book)
	_sync_scene()
	_modal_visible = has_blocking_modal()
	_refresh_view()


func _process(_delta: float) -> void:
	_sync_scene()
	if _view == null:
		return
	# 主菜单不显示手账胶囊/页面；离开菜单（进入关卡）后恢复。
	var in_menu := _is_menu_scene()
	if _view.visible == in_menu:
		_view.visible = not in_menu
	# 只检查已登记模态（数量很小，不做全树 find_children）；visible 变化还会由信号即时触发。
	_sync_modal_state()
	if _open:
		_ensure_player_lock()
	if not _pending_toast.is_empty() and not _open and not _modal_visible:
		_try_flush_toast()


## 统一处理「模态面板出现/消失」的副作用：
##   - 出现：立刻收起轻提示（避免盖在石碑/灯灵/终局上）；若手账开着则自动收起让位。
##   - 消失：恢复胶囊并按需补弹延迟的轻提示。
## 关键：add_clue 可能在同一帧先于 _process 把面板打开，所以 add_clue 也会主动调用本函数，
## 避免 _modal_visible 被提前置位而漏掉收起 toast。
func _sync_modal_state() -> void:
	if _view == null:
		return
	var modal := has_blocking_modal()
	if modal == _modal_visible:
		return
	_modal_visible = modal
	if modal:
		_view.cancel_toast()
		if _open:
			# 极端情况：手账开着时游戏触发了模态面板（如委托完成弹出终局），
			# 自动收起手账，把面板/终局让到最前。
			close_book()
			return
		_update_pill()
	else:
		_update_pill()
		_try_flush_toast()


func _input(event: InputEvent) -> void:
	# 主菜单不启用手账（F 留给菜单/输入框），避免空手账或旧记录盖在标题页上。
	if _is_menu_scene():
		return
	if _open:
		_handle_open_input(event)
		return
	# 优先走 InputMap 动作 toggle_book（物理 F）；F 的物理键兼容在下方 _is_book_key 兜底。
	if event.is_action_pressed(BOOK_ACTION):
		# 模态面板可见时 F 不打开手账，也不拦截事件（文本输入框仍要能输入 f）。
		if has_blocking_modal():
			return
		open_book()
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	if not _is_book_key(key_event):
		return
	# 模态面板可见时 F 不打开手账，也不拦截事件（文本输入框仍要能输入 f）。
	if has_blocking_modal():
		return
	open_book()
	get_viewport().set_input_as_handled()


# ========== 1. 对外 API ==========
## 登记当前关卡标题与目标；若回到首关且已有后续关卡记录，则清空旧手账。
func begin_stage(stage_id: String, title: String, objective: String) -> void:
	_sync_scene()
	var sid := stage_id.strip_edges()
	if sid.is_empty():
		sid = FALLBACK_STAGE_ID
	# 回第一关是否清空旧手账由 StageFlow 的流程顺序决定（首关 = index 0）。
	if StageFlow.index_of(sid) == 0 and _should_reset_for_restart():
		reset()
	_current_stage = sid
	_ensure_stage(sid, title, objective)
	_refresh_view()


## 更新当前关卡目标（手账打开时会即时刷新）。
func set_objective(text: String) -> void:
	var stage := _current_stage_dict(false)
	if stage.is_empty():
		return
	if str(stage["objective"]) == text:
		return
	stage["objective"] = text
	_refresh_view()


## 归档一条线索：按当前关卡 + clue_id 去重，内容变化时更新并提醒。
func add_clue(clue_id: String, title: String, body: String) -> void:
	var cid := clue_id.strip_edges()
	if cid.is_empty():
		cid = title.strip_edges()
	if cid.is_empty():
		return
	var stage := _current_stage_dict(true)
	if stage.is_empty():
		return
	var clues: Array = stage["clues"]
	var existing: Dictionary = {}
	for clue: Dictionary in clues:
		if str(clue["id"]) == cid:
			existing = clue
			break
	var is_new := existing.is_empty()
	var changed := is_new
	var clue: Dictionary
	if is_new:
		clue = {"id": cid, "title": title, "body": body, "unread": false}
		clues.append(clue)
	else:
		clue = existing
		if str(existing["title"]) != title or str(existing["body"]) != body:
			existing["title"] = title
			existing["body"] = body
			changed = true
	if not changed:
		return
	# 关卡脚本通常「先打开面板 → 再 add_clue」；这里先同步模态状态，
	# 确保已有的旧轻提示立刻收起、_modal_visible 不会在 _process 之前被置位。
	_sync_modal_state()
	var key := _clue_key(_current_stage, cid)
	if _open:
		clue["unread"] = false
		_fresh_keys[key] = true
		_refresh_view()
		return
	clue["unread"] = true
	_pending_toast = "已记入手账" if is_new else "已更新手账"
	_pending_toast_title = title
	_update_pill()
	_try_flush_toast()


## 开关手账；模态面板可见时不会打开。
func toggle() -> void:
	if _open:
		close_book()
	else:
		open_book()


func open_book() -> void:
	if _is_menu_scene():
		return
	_sync_scene()
	if _open or _view == null:
		return
	_sync_modal_state()
	if has_blocking_modal():
		return
	_open = true
	_pending_toast = ""
	_pending_toast_title = ""
	_acquire_player_lock()
	_fresh_keys.clear()
	for key: String in _unread_keys():
		_fresh_keys[key] = true
	_mark_all_read()
	_view.open_book(_snapshot())
	_update_pill()


func close_book() -> void:
	if not _open:
		return
	_open = false
	_release_player_lock()
	_fresh_keys.clear()
	if _view != null:
		_view.close_book()
	_update_pill()


func is_open() -> bool:
	return _open


## 选关或重玩切场成功后，清掉目标关的旧线索，保留其他关卡的记录。
func reset_stage(stage_id: String) -> void:
	# 解除旧场景的登记，避免下一次 begin_stage 把选回首关当成通关重开。
	_current_stage = ""
	if _stages.has(stage_id):
		_stages[stage_id]["clues"].clear()
	_pending_toast = ""
	_pending_toast_title = ""
	_fresh_keys.clear()
	if _view != null:
		_view.cancel_toast()
		_refresh_view()


## 清空所有关卡记录、线索、角标与待显示提示。
func reset() -> void:
	if _open:
		close_book()
	# 防御：即使状态异常，也不让手账的玩家锁残留。
	_release_player_lock()
	_current_stage = ""
	_stage_order.clear()
	_stages.clear()
	_fresh_keys.clear()
	_pending_toast = ""
	_pending_toast_title = ""
	if _view != null:
		_view.cancel_toast()
		_view.close_book_immediate()
		_refresh_view()


# ========== 2. 只读查询（供测试 / 调试 / 其它系统） ==========
func get_current_stage_id() -> String:
	return _current_stage


func get_current_stage() -> Dictionary:
	var stage := _current_stage_dict(false)
	if stage.is_empty():
		return {}
	return {
		"id": _current_stage,
		"title": str(stage["title"]),
		"objective": str(stage["objective"]),
		"clues": _copy_clues(stage["clues"]),
	}


func get_clues(stage_id: String = "") -> Array[Dictionary]:
	var sid := stage_id if not stage_id.is_empty() else _current_stage
	if not _stages.has(sid):
		return []
	return _copy_clues(_stages[sid]["clues"])


func get_stage_ids() -> Array[String]:
	return _stage_order.duplicate()


func get_unread_count() -> int:
	return _unread_count()


## 一次取回完整快照（含每关目标、线索、是否当前关、是否新线索、未读数）。
func get_state() -> Dictionary:
	return _snapshot()


## 登记一个模态面板：加入内部列表 + modal_ui group（便于测试/检查），
## 可见性变化时即时同步（出现时收起 toast/让位手账，消失时恢复胶囊与轻提示）。
## 可在 _ready 中调用（推荐）或节点入树前调用（入树时自动补加 group）。
func register_modal(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node in _modals:
		return
	_modals.append(node)
	if node.is_inside_tree():
		_add_modal_group(node)
	else:
		node.tree_entered.connect(_on_modal_tree_entered.bind(node), CONNECT_ONE_SHOT)
	if node.has_signal("visibility_changed") and not node.visibility_changed.is_connected(_sync_modal_state):
		node.visibility_changed.connect(_sync_modal_state)
	if node.has_signal("tree_exiting") and not node.tree_exiting.is_connected(_on_modal_tree_exiting):
		node.tree_exiting.connect(_on_modal_tree_exiting.bind(node))
	_sync_modal_state()


## 注销模态面板（一般无需手动调用：节点离开场景树时会自动清理）。
func unregister_modal(node: Node) -> void:
	if node == null:
		return
	_detach_modal(node)
	_modals.erase(node)
	_sync_modal_state()


## 当前是否有其它模态面板可见：只检查已登记且有效的节点。
func has_blocking_modal() -> bool:
	if not is_inside_tree():
		return false
	for node: Node in _modals:
		if not is_instance_valid(node) or not node.is_inside_tree():
			continue
		if node is CanvasItem:
			if (node as CanvasItem).is_visible_in_tree():
				return true
		elif node.get("visible") == true:
			return true
	return false


# ========== 2.1 模态登记内部辅助 ==========
func _add_modal_group(node: Node) -> void:
	if node.is_inside_tree() and not node.is_in_group(MODAL_GROUP):
		node.add_to_group(MODAL_GROUP)


func _on_modal_tree_entered(node: Node) -> void:
	if not is_instance_valid(node):
		return
	_add_modal_group(node)
	_sync_modal_state()


func _on_modal_tree_exiting(node: Node) -> void:
	_detach_modal(node)
	_modals.erase(node)
	_sync_modal_state()


func _detach_modal(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if node.has_signal("visibility_changed") and node.visibility_changed.is_connected(_sync_modal_state):
		node.visibility_changed.disconnect(_sync_modal_state)
	if node.has_signal("tree_exiting") and node.tree_exiting.is_connected(_on_modal_tree_exiting):
		node.tree_exiting.disconnect(_on_modal_tree_exiting)
	# 注销（或节点离开场景树）后不再对外宣称自己是模态。
	if node.is_inside_tree() and node.is_in_group(MODAL_GROUP):
		node.remove_from_group(MODAL_GROUP)


# ========== 3. 输入处理 ==========
func _handle_open_input(event: InputEvent) -> void:
	if event is InputEventMouse:
		# 鼠标事件留给 UI（滚轮、滚动条、收起按钮、点击背景关闭）。
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo:
			if _is_book_key(key_event) or _is_cancel_key(key_event):
				close_book()
				get_viewport().set_input_as_handled()
				return
			if _handle_scroll_key(key_event):
				get_viewport().set_input_as_handled()
				return
		elif key_event.pressed and key_event.echo and _handle_scroll_key(key_event):
			get_viewport().set_input_as_handled()
			return
		# 剩余全部键盘事件一律吞掉，防止 Space/E 等触发场景机关或移动。
		get_viewport().set_input_as_handled()
		return
	# 支持用 InputEventAction("ui_cancel"/"toggle_book") 模拟 ESC / F（手柄/自动化测试）。
	if event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(BOOK_ACTION):
		close_book()
		get_viewport().set_input_as_handled()
		return
	# 其它输入（手柄、InputEventAction、触摸等）同样吞掉，避免误触发场景机关。
	get_viewport().set_input_as_handled()


func _handle_scroll_key(event: InputEventKey) -> bool:
	if _view == null:
		return false
	var key := event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	match key:
		KEY_UP, KEY_W:
			_view.scroll_by(-SCROLL_STEP)
			return true
		KEY_DOWN, KEY_S:
			_view.scroll_by(SCROLL_STEP)
			return true
		KEY_PAGEUP:
			_view.scroll_page(-1)
			return true
		KEY_PAGEDOWN:
			_view.scroll_page(1)
			return true
		KEY_HOME:
			_view.scroll_home()
			return true
		KEY_END:
			_view.scroll_end()
			return true
	return false


func _is_book_key(event: InputEventKey) -> bool:
	if event.physical_keycode == KEY_F or event.keycode == KEY_F:
		return true
	return event.is_action_pressed(BOOK_ACTION)


func _is_cancel_key(event: InputEventKey) -> bool:
	if event.physical_keycode == KEY_ESCAPE or event.keycode == KEY_ESCAPE:
		return true
	return event.is_action_pressed(&"ui_cancel")


# ========== 4. 玩家移动锁（按原因） ==========
## 手账只申请/释放自己的 &"task_book" 锁；关卡脚本写入的 &"stage" 锁保持不变，
## 因此“开书期间关卡置 false → 关书后仍 false；置 true → 关书后 true”。
func _acquire_player_lock() -> void:
	if _player != null and is_instance_valid(_player):
		if _player.has_method("acquire_lock"):
			_player.call("acquire_lock", TASK_BOOK_LOCK)
		return
	_player = null
	var player := _find_player()
	if player == null:
		return
	_player = player
	if player.has_method("acquire_lock"):
		player.call("acquire_lock", TASK_BOOK_LOCK)


func _ensure_player_lock() -> void:
	if _player != null and is_instance_valid(_player):
		return
	_player = null
	_acquire_player_lock()


func _release_player_lock() -> void:
	if _player != null and is_instance_valid(_player) and _player.has_method("release_lock"):
		_player.call("release_lock", TASK_BOOK_LOCK)
	_player = null


func _find_player() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	var grouped := tree.get_first_node_in_group(PLAYER_GROUP)
	if grouped != null and is_instance_valid(grouped):
		return grouped
	var scene := tree.current_scene
	if scene != null:
		var candidate := scene.find_child("Lumina", true, false)
		if candidate != null and candidate.has_method("acquire_lock"):
			return candidate
	return null


## 主菜单场景通过 `main_menu` 组标识（菜单根节点 _ready 时加入）。
func _is_menu_scene() -> bool:
	var tree := get_tree()
	return tree != null and tree.get_first_node_in_group(&"main_menu") != null


# ========== 5. 状态与快照 ==========
func _sync_scene() -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree == null:
		return
	var scene := tree.current_scene
	if scene == _scene_ref:
		return
	_scene_ref = scene
	if _open:
		# 切关时旧场景的玩家通常已释放；若仍有效，先归还手账自己的锁再收书。
		_release_player_lock()
		_open = false
		_fresh_keys.clear()
		if _view != null:
			_view.close_book_immediate()
		_update_pill()
	elif _player != null:
		# 非开书状态下的旧玩家引用不应跨场景保留。
		_player = null


func _should_reset_for_restart() -> bool:
	if _current_stage.is_empty():
		return false
	# 当前不是流程首关（未知/兜底 stage 也算非首关）→ 视为重开。
	if not _is_first_stage(_current_stage):
		return true
	for sid: String in _stage_order:
		if not _is_first_stage(sid):
			return true
	return false


func _is_first_stage(stage_id: String) -> bool:
	return StageFlow.index_of(stage_id) == 0


func _ensure_stage(stage_id: String, title: String, objective: String) -> Dictionary:
	if not _stages.has(stage_id):
		_stages[stage_id] = {"title": title, "objective": objective, "clues": []}
		_stage_order.append(stage_id)
		return _stages[stage_id]
	var stage: Dictionary = _stages[stage_id]
	stage["title"] = title
	stage["objective"] = objective
	return stage


func _current_stage_dict(create: bool = false) -> Dictionary:
	if _current_stage.is_empty():
		if not create:
			return {}
		_ensure_stage(FALLBACK_STAGE_ID, FALLBACK_STAGE_TITLE, FALLBACK_STAGE_OBJECTIVE)
		_current_stage = FALLBACK_STAGE_ID
	if not _stages.has(_current_stage):
		if not create:
			return {}
		_ensure_stage(_current_stage, _current_stage, "")
	return _stages[_current_stage]


func _clue_key(stage_id: String, clue_id: String) -> String:
	return stage_id + "/" + clue_id


func _copy_clues(clues: Array) -> Array[Dictionary]:
	var copied: Array[Dictionary] = []
	for clue: Dictionary in clues:
		copied.append({
			"id": str(clue["id"]),
			"title": str(clue["title"]),
			"body": str(clue["body"]),
			"unread": bool(clue.get("unread", false)),
		})
	return copied


func _unread_keys() -> Array[String]:
	var keys: Array[String] = []
	for sid: String in _stage_order:
		var stage: Dictionary = _stages[sid]
		for clue: Dictionary in stage["clues"]:
			if bool(clue.get("unread", false)):
				keys.append(_clue_key(sid, str(clue["id"])))
	return keys


func _mark_all_read() -> void:
	for sid: String in _stage_order:
		var stage: Dictionary = _stages[sid]
		for clue: Dictionary in stage["clues"]:
			clue["unread"] = false


func _unread_count() -> int:
	var count := 0
	for sid: String in _stage_order:
		var stage: Dictionary = _stages[sid]
		for clue: Dictionary in stage["clues"]:
			if bool(clue.get("unread", false)):
				count += 1
	return count


func _snapshot() -> Dictionary:
	var stages: Array[Dictionary] = []
	for index in _stage_order.size():
		var sid: String = _stage_order[index]
		var stage: Dictionary = _stages[sid]
		var clues: Array[Dictionary] = []
		for clue: Dictionary in stage["clues"]:
			clues.append({
				"id": str(clue["id"]),
				"title": str(clue["title"]),
				"body": str(clue["body"]),
				"is_new": _fresh_keys.has(_clue_key(sid, str(clue["id"]))),
			})
		stages.append({
			"id": sid,
			"index": index + 1,
			"title": str(stage["title"]),
			"objective": str(stage["objective"]),
			"current": sid == _current_stage,
			"clues": clues,
		})
	return {
		"open": _open,
		"current_stage": _current_stage,
		"stages": stages,
		"unread": _unread_count(),
	}


# ========== 6. 视图与轻提示 ==========
func _refresh_view() -> void:
	if _view == null:
		return
	_view.update_state(_snapshot())
	_update_pill()


func _update_pill() -> void:
	if _view == null:
		return
	_view.set_pill(not (_open or _modal_visible), _unread_count())


func _try_flush_toast() -> void:
	if _pending_toast.is_empty() or _open or _view == null:
		return
	if has_blocking_modal():
		return
	var text := _pending_toast
	if not _pending_toast_title.is_empty():
		text += " · " + _shorten(_pending_toast_title, TOAST_TITLE_LIMIT)
	_pending_toast = ""
	_pending_toast_title = ""
	# 藏书阁正上方是星门，右侧炉况栏上方预留了一行给手账。
	_view.show_toast(text, _current_stage == "context_archive")
	_view.pulse_badge()


func _shorten(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= limit:
		return trimmed
	return trimmed.left(maxi(limit - 1, 1)) + "…"
