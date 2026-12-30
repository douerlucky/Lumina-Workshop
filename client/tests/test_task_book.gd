extends SceneTree

## TaskBook（魔女手账）独立无头自测。
## 运行（Godot 4.8 控制台版）：
##   godot --headless --fixed-fps 60 --path client --script res://tests/test_task_book.gd
## 约定：自动退出；每项输出 `PASS: ...` / `FAIL: ...`；全过退出码 0，否则 1。
## 机器可读汇总：`TASKBOOK_SUMMARY: PASS=<n> FAIL=<m>`（run_tests.ps1 据此校验）。
## 覆盖：API/去重/跨关/重开重置、F/ESC、模态互斥、延迟轻提示与角标、滚动、
##       第 1~4 关石碑与配方归档、炼金台 E 唤灯灵与 F 冲突解除、过场移动锁恢复、
##       P1 原因锁隔离（手账只释放自己的 task_book 锁）、register_modal 模态注册。

const SWAN_SCENE := "res://scenes/stages/swan_lake/swan_lake.tscn"
const ALCHEMY_SCENE := "res://scenes/stages/alchemy_table/alchemy_table.tscn"
const RUIN_SCENE := "res://scenes/stages/ruin_shrine/ruin_stage.tscn"
const FLOWER_SCENE := "res://scenes/stages/flower_garden/flower_garden.tscn"
const SCROLL_LINE := 18

var _book: Node
var _passed := 0
var _failed := 0
var _failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_book = root.get_node_or_null("TaskBook")
	if _book == null:
		printerr("FAIL: TaskBook autoload not found in /root")
		quit(1)
		return
	await _test_api_basics()
	await _test_modal_toast_and_finale()
	await _test_keys_and_scroll()
	await _test_swan_lake()
	await _test_lock_reasons()
	await _test_alchemy_table()
	await _test_ruin_shrine()
	await _test_flower_garden()
	_finish()


# ========== 0. 断言与输入辅助 ==========
func _check(ok: bool, label: String) -> void:
	if ok:
		_passed += 1
		print("PASS: ", label)
	else:
		_failed += 1
		_failures.append(label)
		print("FAIL: ", label)


func _section(title: String) -> void:
	print("")
	print("== ", title, " ==")


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _frames(count: int = 2) -> void:
	for i in count:
		await process_frame


func _physics_frames(count: int = 4) -> void:
	for i in count:
		await physics_frame


func _send_key(keycode: Key) -> void:
	var down := InputEventKey.new()
	down.physical_keycode = keycode
	down.keycode = keycode
	down.pressed = true
	Input.parse_input_event(down)
	await _frames(2)
	var up := InputEventKey.new()
	up.physical_keycode = keycode
	up.keycode = keycode
	up.pressed = false
	Input.parse_input_event(up)
	await _frames(1)


func _send_action(action: StringName) -> void:
	var down := InputEventAction.new()
	down.action = action
	down.pressed = true
	Input.parse_input_event(down)
	await _frames(2)
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await _frames(1)


func _click(pos: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var down := InputEventMouseButton.new()
	down.button_index = button
	down.pressed = true
	down.position = pos
	down.global_position = pos
	root.push_input(down, true)
	await _frames(2)
	var up := InputEventMouseButton.new()
	up.button_index = button
	up.pressed = false
	up.position = pos
	up.global_position = pos
	root.push_input(up, true)
	await _frames(2)


func _view() -> Control:
	return _book.get_child(0)


func _toast_text() -> String:
	return str(_view().get_node("Toast/ToastMargin/ToastRow/ToastLabel").text)


func _toast_visible() -> bool:
	return _view().get_node("Toast").visible


func _book_visible() -> bool:
	return _view().get_node("Book").visible


func _pill_visible() -> bool:
	return _view().get_node("Pill").visible


func _badge_text() -> String:
	return str(_view().get_node("Pill/PillMargin/PillRow/PillBadge/PillBadgeLabel").text)


func _badge_visible() -> bool:
	return _view().get_node("Pill/PillMargin/PillRow/PillBadge").visible


func _same(value: Variant, expected: Variant) -> bool:
	return value == expected


func _load_stage(path: String) -> Node:
	if current_scene != null:
		if is_instance_valid(current_scene):
			current_scene.queue_free()
		current_scene = null
		await _frames(2)
	var packed: PackedScene = load(path)
	if packed == null:
		_check(false, "加载场景失败: " + path)
		return null
	var stage := packed.instantiate()
	root.add_child(stage)
	current_scene = stage
	await _frames(3)
	await _physics_frames(3)
	return stage


func _unload_stage(stage: Node) -> void:
	if stage != null and is_instance_valid(stage):
		stage.queue_free()
	await _frames(2)
	if current_scene != null and not is_instance_valid(current_scene):
		current_scene = null
	await _frames(1)


# ========== 1. API 基础 ==========
func _test_api_basics() -> void:
	_section("API 基础：begin_stage / set_objective / add_clue / 去重 / 跨关 / 重开重置")
	_book.reset()
	await _frames(2)
	_check(not _book.is_open(), "reset 后手账为关闭状态")
	_check(_book.get_current_stage_id() == "", "reset 后无当前关卡")
	_check(_book.get_stage_ids().is_empty(), "reset 后无关卡记录")
	_check(_book.get_unread_count() == 0, "reset 后未读数为 0")
	_check(_book.get_clues().is_empty(), "reset 后无线索")

	# 无当前关卡时 set_objective 安全无操作
	_book.set_objective("无主目标")
	_check(_book.get_current_stage_id() == "", "无当前关卡时 set_objective 安全无操作")

	_book.begin_stage("swan_lake", "月光天鹅湖", "目标一")
	_check(_book.get_current_stage_id() == "swan_lake", "begin_stage 登记当前关卡 id")
	_check(_book.get_current_stage().get("title", "") == "月光天鹅湖", "begin_stage 登记关卡标题")
	_check(_book.get_current_stage().get("objective", "") == "目标一", "begin_stage 登记关卡目标")
	_check(_same(_book.get_stage_ids(), ["swan_lake"]), "get_stage_ids 返回按登记顺序的关卡")

	_book.set_objective("目标二")
	_check(_book.get_current_stage().get("objective", "") == "目标二", "set_objective 更新当前目标")

	_book.add_clue("c1", "线索一", "正文一")
	_check(_book.get_clues().size() == 1, "add_clue 归档一条新线索")
	_check(_book.get_unread_count() == 1, "新线索计入未读角标")
	var clue: Dictionary = _book.get_clues()[0]
	_check(clue.get("id", "") == "c1" and clue.get("title", "") == "线索一" and clue.get("body", "") == "正文一", "线索 id/标题/正文正确")
	_check(clue.get("unread", false) == true, "未读线索标记 unread=true")
	var copy_clues: Array = _book.get_clues()
	copy_clues[0]["body"] = "外部篡改"
	_check(_book.get_clues()[0]["body"] == "正文一", "只读查询返回副本，外部修改不污染存档")

	_book.add_clue("c1", "线索一", "正文一")
	_check(_book.get_clues().size() == 1, "相同 stage_id + clue_id 去重，不重复追加")
	_check(_book.get_unread_count() == 1, "相同内容重复归档不重复计未读")

	_book.add_clue("c1", "线索一", "正文一（更新）")
	_check(_book.get_clues().size() == 1 and _book.get_clues()[0]["body"] == "正文一（更新）", "同 id 内容变化时更新正文")
	_check(_book.get_unread_count() == 1, "内容更新后保持未读（提醒回看）")

	_book.add_clue("c2", "线索二", "正文二")
	_check(_book.get_clues().size() == 2 and _book.get_unread_count() == 2, "第二条线索追加并累计未读")

	# 切关：保留前面关卡线索，可回看
	_book.begin_stage("alchemy_table", "微光炼金台", "基底配方")
	_book.add_clue("r1", "基底配方", "冷热各一瓶")
	_check(_same(_book.get_stage_ids(), ["swan_lake", "alchemy_table"]), "切关后按顺序保留关卡分组")
	_check(_book.get_current_stage_id() == "alchemy_table", "切关后当前关卡更新")
	_check(_book.get_clues("swan_lake").size() == 2, "前面关卡的线索可跨关回看")
	_check(_book.get_clues().size() == 1 and _book.get_clues()[0]["id"] == "r1", "当前关线索独立归档（get_clues 默认当前关）")
	_check(_book.get_state().get("stages", []).size() == 2, "get_state 快照包含两关分组")
	_check(_book.get_state().has("open") and _book.get_state().has("current_stage") and _book.get_state().has("unread"), "get_state 字段齐全")

	# 从后续关回到首关 → 自动清空旧记录
	_book.begin_stage("swan_lake", "月光天鹅湖", "重新开始")
	_check(_same(_book.get_stage_ids(), ["swan_lake"]), "从后续关回到 swan_lake 时清空旧关卡记录")
	_check(_book.get_clues().is_empty(), "从后续关回到 swan_lake 时清空旧线索")
	_check(_book.get_unread_count() == 0, "重开后未读清零")
	_check(_book.get_current_stage().get("objective", "") == "重新开始", "重开后登记新目标")

	# 仍在首关重进 → 不清空
	_book.add_clue("c1", "线索一", "正文一")
	_book.begin_stage("swan_lake", "月光天鹅湖", "仍在首关")
	_check(_book.get_clues().size() == 1, "仅在首关重进时保留已有线索")
	_check(_book.get_current_stage().get("objective", "") == "仍在首关", "仅在首关重进时更新目标")

	# 从终局关回到首关 → 清空
	_book.begin_stage("starlight_festival", "星灯节庆典广场", "筹办星灯节")
	_book.add_clue("f1", "庆典公告", "公告内容")
	_book.begin_stage("swan_lake", "月光天鹅湖", "再次启程")
	_check(_same(_book.get_stage_ids(), ["swan_lake"]), "从终局关重开回到 swan_lake 时清空后面关卡")
	_check(_book.get_clues().is_empty(), "从终局关重开回到 swan_lake 时清空旧线索")

	# reset 全清
	_book.begin_stage("ruin_shrine", "野外晶石阵", "目标")
	_book.add_clue("x1", "线索", "正文")
	_book.reset()
	await _frames(2)
	_check(_book.get_stage_ids().is_empty() and _book.get_current_stage_id() == "", "reset 清空关卡记录与当前关卡")
	_check(_book.get_unread_count() == 0 and _book.get_clues().is_empty(), "reset 清空线索与未读")
	_check(not _book.is_open(), "reset 后手账关闭")

	# 未调用 begin_stage 时 add_clue 的兜底
	_book.add_clue("loose", "散落线索", "正文")
	_check(_book.get_current_stage_id() == "misc" and _book.get_clues().size() == 1, "未 begin_stage 时 add_clue 归入兜底分组")
	_book.reset()
	await _frames(2)
	await _wait(0.1)


# ========== 2. 模态互斥、轻提示、角标、register_modal 注册 ==========
func _test_modal_toast_and_finale() -> void:
	_section("模态互斥 / 延迟轻提示 / 角标 / register_modal 注册")
	_book.reset()
	var dummy := Node2D.new()
	dummy.name = "DummyScene"
	root.add_child(dummy)
	current_scene = dummy
	await _frames(2)
	_book.begin_stage("swan_lake", "月光天鹅湖", "目标")
	await _wait(0.3)

	_check(not _book.has_blocking_modal(), "无模态面板时 has_blocking_modal() 为 false")
	_check(_pill_visible(), "无模态时右下角 F 手账胶囊可见")
	_check(not _badge_visible(), "无新线索时角标隐藏")

	var modal := Control.new()
	modal.name = "FakeModal"
	modal.add_to_group("modal_ui")
	dummy.add_child(modal)
	modal.show()
	await _frames(2)
	# P1：只认 register_modal 登记过的节点；仅加入 modal_ui group 的节点不阻塞，
	# 旧的全树扫描 / 名字兜底已删除。
	_check(not _book.has_blocking_modal(), "未注册节点即使加入 modal_ui group 也不阻塞手账")
	_check(_pill_visible(), "未注册节点可见时胶囊仍显示")
	_book.register_modal(modal)
	await _frames(2)
	_check(_book.has_blocking_modal(), "register_modal 登记后可见节点识别为模态")
	_check(modal.is_in_group("modal_ui"), "register_modal 自动把节点加入 modal_ui group")
	_book.register_modal(modal)
	await _frames(2)
	_check(_book.has_blocking_modal(), "register_modal 可重复调用（幂等）")
	await _wait(0.2)
	_check(not _pill_visible(), "模态面板可见时胶囊隐藏")

	_book.toggle()
	_check(not _book.is_open(), "模态可见时 toggle() 不打开手账")
	await _send_key(KEY_F)
	_check(not _book.is_open(), "模态可见时 F 不打开手账")

	# 模态期间归档线索：角标累计，但轻提示延后到面板关闭
	_book.add_clue("m1", "模态期间线索", "正文")
	_check(_book.get_clues().size() == 1 and _book.get_unread_count() == 1, "模态期间仍可归档线索并累计未读")
	await _wait(0.35)
	_check(not _toast_visible(), "模态面板可见期间不弹轻提示（不遮挡面板）")

	modal.hide()
	await _frames(2)
	await _wait(0.35)
	_check(not _book.has_blocking_modal(), "隐藏模态后解除互斥")
	_check(_toast_visible(), "模态关闭后补显示「已记入手账」轻提示")
	_check(_toast_text().begins_with("已记入手账"), "轻提示文案以「已记入手账」开头")
	_check(_toast_text().contains("模态期间线索"), "轻提示包含线索标题")
	_check(_pill_visible(), "模态关闭后胶囊重新出现")
	_check(_badge_visible() and _badge_text() == "1", "新线索后角标显示未读数 1")

	# F 打开手账：未读清零、新线索带「新」标记、胶囊隐藏
	await _send_key(KEY_F)
	await _wait(0.4)
	_check(_book.is_open(), "模态关闭后 F 打开手账")
	_check(_book.get_unread_count() == 0, "打开手账后未读清零")
	_check(not _pill_visible(), "手账打开时胶囊隐藏")
	_check(_book_visible(), "手账打开时 Book 可见")
	var state: Dictionary = _book.get_state()
	_check(state["stages"][0]["clues"][0]["is_new"] == true, "本次打开手账的新线索带「新」标记")

	# 再关再开：新线索已读，「新」标记清除
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(not _book.is_open(), "再按 F 关闭手账")
	_check(not _book_visible(), "关闭动画结束后 Book 隐藏")
	await _send_key(KEY_F)
	await _wait(0.4)
	_check(_book.is_open(), "再次按 F 打开手账")
	_check(_book.get_state()["stages"][0]["clues"][0]["is_new"] == false, "已读线索再次打开时不再带「新」标记")
	await _send_key(KEY_ESCAPE)
	await _wait(0.3)
	_check(not _book.is_open() and not _book_visible(), "ESC 关闭手账并隐藏 Book")

	# 手账打开期间若游戏自动弹出模态面板（如终局），手账应自动收起让位
	await _send_key(KEY_F)
	await _wait(0.4)
	_check(_book.is_open(), "再次打开手账（用于自动让位测试）")
	modal.show()
	await _frames(3)
	await _wait(0.25)
	_check(not _book.is_open(), "手账打开时出现模态面板会自动收起手账")
	_check(modal.visible, "自动收起手账不会关闭模态面板")
	_check(not _book_visible(), "自动收起后 Book 隐藏")
	modal.hide()
	await _frames(2)
	await _wait(0.2)

	# 回归（stage6 报告）：轻提示未消失时立刻打开新面板，旧提示必须收起，新线索提示延后
	_book.add_clue("t1", "第一条提示", "正文")
	await _wait(0.25)
	_check(_toast_visible(), "无模态时新线索立刻弹出轻提示")
	modal.show()
	_book.add_clue("t2", "面板期间新线索", "正文")
	await _frames(2)
	await _wait(0.2)
	_check(not _toast_visible(), "轻提示未消失时打开面板并归档新线索：旧提示立即收起")
	_check(not _pill_visible(), "面板打开后胶囊隐藏")
	modal.hide()
	await _frames(2)
	await _wait(0.35)
	_check(_toast_visible() and _toast_text().contains("面板期间新线索"), "面板关闭后补弹最新一条线索的轻提示")
	modal.show()
	await _wait(0.2)
	_check(not _toast_visible(), "轻提示显示期间打开面板（即使不归档线索）也会立即收起提示")
	modal.hide()
	await _frames(2)
	await _wait(0.3)

	# P1：Finale 名字兜底已删除；只有 register_modal 登记且可见的 Finale 才阻塞。
	var finale := Control.new()
	finale.name = "Finale"
	finale.visible = false
	dummy.add_child(finale)
	await _frames(2)
	finale.show()
	await _frames(2)
	_check(not _book.has_blocking_modal(), "未注册的同名 Finale 节点不再按名字兜底为模态")
	await _send_key(KEY_F)
	await _wait(0.35)
	_check(_book.is_open(), "未注册 Finale 可见时 F 仍可打开手账（无名字兜底）")
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(not _book.is_open(), "关闭手账（准备注册 Finale）")
	_book.register_modal(finale)
	await _frames(2)
	_check(_book.has_blocking_modal(), "register_modal 后的 Finale 可见时识别为模态")
	_check(finale.is_in_group("modal_ui"), "注册后的 Finale 自动加入 modal_ui group")
	await _send_key(KEY_F)
	await _wait(0.2)
	_check(not _book.is_open(), "注册后的 Finale 可见时 F 不打开手账")
	finale.hide()
	await _frames(2)
	_check(not _book.has_blocking_modal(), "注册后的 Finale 隐藏后解除模态")

	# 节点离树后自动注销，不残留阻塞状态。
	finale.show()
	await _frames(2)
	_check(_book.has_blocking_modal(), "Finale 再次可见时阻塞手账")
	finale.queue_free()
	await _frames(3)
	_check(not _book.has_blocking_modal(), "已注册模态节点离树后自动注销，不残留阻塞")

	_book.reset()
	dummy.queue_free()
	await _frames(2)
	current_scene = null
	await _frames(1)
	_check(not _book.has_blocking_modal(), "场景释放后已注册模态全部清理")


# ========== 3. 键盘开关、滚动、吞键 ==========
func _test_keys_and_scroll() -> void:
	_section("F/ESC 开关、滚动与多线索显示")
	_book.reset()
	current_scene = null
	await _frames(1)
	_book.begin_stage("swan_lake", "月光天鹅湖", "收集线索")
	for i in 10:
		_book.add_clue(
			"k%d" % (i + 1),
			"第 %d 条线索" % (i + 1),
			"这是用于验证手账滚动与换行的较长正文，编号 %d。读过的石碑会按关卡归档，跨关仍可回看。" % (i + 1),
		)
	await _send_key(KEY_F)
	await _wait(0.45)
	_check(_book.is_open(), "F 打开手账")
	var scroll: ScrollContainer = _view().get_node("Book/Panel/Margin/Content/Scroll")
	_check(scroll.get_v_scroll_bar().max_value > scroll.size.y, "多线索内容超出可视区，可滚动")
	_check(_view().get_node("Book/Panel/Margin/Content/CurrentCard/CurrentBox/CurrentHead/StageTitle").text == "月光天鹅湖", "手账显示当前关卡标题")
	_check(_view().get_node("Book/Panel/Margin/Content/CurrentCard/CurrentBox/Objective").text == "收集线索", "手账显示当前关卡目标")
	_check(_view().get_node("Book/Panel/Margin/Content/Footer/CountLabel").text == "已归档 10 条线索", "手账显示线索计数")
	_check(_view().get_node("Book/Panel/Margin/Content/Scroll/Clues").get_child_count() >= 11, "线索列表按分组渲染（分组标题 + 10 条线索）")

	await _send_key(KEY_HOME)
	_check(scroll.scroll_vertical == 0, "Home 滚动到顶部")
	await _send_key(KEY_END)
	_check(scroll.scroll_vertical > 0, "End 滚动到底部")
	await _send_key(KEY_HOME)
	await _send_key(KEY_DOWN)
	_check(scroll.scroll_vertical == SCROLL_LINE, "方向键下滚一行")
	await _send_key(KEY_PAGEDOWN)
	_check(scroll.scroll_vertical > SCROLL_LINE, "PageDown 向下翻页")
	var page_pos := scroll.scroll_vertical
	await _send_key(KEY_PAGEUP)
	_check(scroll.scroll_vertical < page_pos, "PageUp 向上翻页")
	await _send_key(KEY_END)
	await _send_key(KEY_UP)
	_check(scroll.scroll_vertical < int(scroll.get_v_scroll_bar().max_value), "方向键上滚一行")

	# 打开时吞掉 Space/E 等动作事件，手账保持打开
	await _send_action(&"read")
	await _send_action(&"interact")
	_check(_book.is_open(), "打开时 Space/E 不会关闭手账或触发场景")

	await _send_key(KEY_ESCAPE)
	await _wait(0.3)
	_check(not _book.is_open() and not _book_visible(), "ESC 关闭手账")

	# InputMap 动作 toggle_book（F）与物理 F 走同一开关路径（P1）。
	await _send_action(&"toggle_book")
	await _wait(0.4)
	_check(_book.is_open(), "InputEventAction(toggle_book) 打开手账")
	await _send_action(&"toggle_book")
	await _wait(0.3)
	_check(not _book.is_open() and not _book_visible(), "InputEventAction(toggle_book) 关闭手账")

	await _send_key(KEY_F)
	await _wait(0.4)
	# InputEventAction(ui_cancel) 也能关闭（便于手柄/自动化）
	var cancel := InputEventAction.new()
	cancel.action = &"ui_cancel"
	cancel.pressed = true
	Input.parse_input_event(cancel)
	await _frames(2)
	_check(not _book.is_open(), "InputEventAction(ui_cancel) 也能关闭手账")
	await _frames(2)
	# 鼠标交互：滚轮滚动、点击背景关闭、点击「收起」按钮关闭
	await _send_key(KEY_F)
	await _wait(0.45)
	_check(_book.is_open(), "再次按 F 打开手账（鼠标交互测试）")
	await _send_key(KEY_HOME)
	var scroll_rect: Rect2 = scroll.get_global_rect()
	await _click(scroll_rect.position + scroll_rect.size * 0.5, MOUSE_BUTTON_WHEEL_DOWN)
	_check(scroll.scroll_vertical > 0, "鼠标滚轮可滚动手账线索")
	await _click(Vector2(12, 12))
	await _wait(0.35)
	_check(not _book.is_open() and not _book_visible(), "点击手账面板外的背景可关闭手账")
	await _send_key(KEY_F)
	await _wait(0.45)
	var close_button: Button = _view().get_node("Book/Panel/Margin/Content/Header/CloseButton")
	await _click(close_button.get_global_rect().get_center())
	await _wait(0.35)
	_check(not _book.is_open() and not _book_visible(), "点击「F / ESC 收起」按钮可关闭手账")
	_book.reset()
	await _frames(2)


# ========== 4. 第 1 关：天鹅湖 ==========
func _test_swan_lake() -> void:
	_section("第 1 关 月光天鹅湖：石碑归档 / 模态互斥 / 移动锁 / 过场恢复")
	_book.reset()
	var stage := await _load_stage(SWAN_SCENE)
	if stage == null:
		return
	var consts: Dictionary = stage.get_script().get_script_constant_map()
	var south_text: String = str(consts.get("SOUTH_STELE", ""))
	_check(_book.get_current_stage_id() == "swan_lake", "swan_lake 启动时 begin_stage 登记当前关卡")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_SHORE", "")), "swan_lake 初始目标写入手账")

	var lumina = get_first_node_in_group("lumina")
	_check(lumina != null, "Lumina 已加入 lumina group（手账可定位玩家）")
	_check(lumina != null and lumina.movement_enabled == true, "初始玩家可移动")

	# 走到南岸石碑按 Space
	lumina.position = stage.south_stele.global_position
	await _physics_frames(8)
	_check(stage.south_stele.overlaps_body(lumina), "玩家进入南岸石碑区域")
	await _send_action(&"read")
	await _wait(0.3)
	_check(stage.stele.visible, "Space 正常打开石碑（保留原有交互）")
	_check(_book.get_clues("swan_lake").size() == 1 and _book.get_clues("swan_lake")[0]["id"] == "south_stele", "读南岸石碑自动归档 south_stele")
	_check(_book.get_clues("swan_lake")[0]["body"] == south_text, "南岸石碑线索正文与碑文一致")
	_check(_book.get_unread_count() == 1, "新归档线索计入未读")
	_check(not _toast_visible(), "石碑面板可见期间不弹轻提示")

	# 石碑可见时 F 不打开手账
	await _send_key(KEY_F)
	_check(not _book.is_open(), "石碑面板可见时 F 不打开手账")
	_check(stage.stele.visible, "石碑未被 F 干扰")

	# 关闭石碑后补弹轻提示
	await _send_action(&"read")
	await _wait(0.45)
	_check(not stage.stele.visible, "Space 关闭石碑（保留原有交互）")
	_check(_toast_visible() and _toast_text().contains("南岸航标"), "关闭石碑后补弹「已记入手账 · 南岸航标」")

	# F 打开手账
	await _send_key(KEY_F)
	await _wait(0.4)
	_check(_book.is_open(), "F 打开手账")
	_check(_book.get_unread_count() == 0, "打开手账后未读清零")
	_check(lumina.movement_enabled == false and lumina.is_movement_locked() and lumina.has_lock(&"task_book"),
		"手账打开时禁用玩家移动（持有 task_book 锁，无 stage 锁）")
	_check(not lumina.has_lock(&"stage"), "初始打开手账只持有 task_book 锁")

	# 打开时吞 Space：玩家正站在石碑区也不应打开石碑
	await _send_action(&"read")
	await _frames(2)
	_check(not stage.stele.visible, "手账打开时 InputEventAction(read) 不会触发石碑（输入被吞）")
	await _send_key(KEY_SPACE)
	_check(not stage.stele.visible, "手账打开时键盘 Space 不会触发石碑")

	# 移动锁：按住方向键位置不变
	var before_pos: Vector2 = lumina.position
	Input.action_press("left")
	await _physics_frames(12)
	Input.action_release("left")
	_check(before_pos.distance_to(lumina.position) < 0.01, "手账打开时按住方向键玩家不移动")

	# 关手账后恢复移动
	await _send_key(KEY_ESCAPE)
	await _wait(0.3)
	_check(not _book.is_open(), "ESC 关闭手账")
	_check(lumina.movement_enabled == true and not lumina.is_movement_locked()
		and not lumina.has_lock(&"task_book") and not lumina.has_lock(&"stage"),
		"关闭手账后释放 task_book 锁并恢复玩家移动")
	Input.action_press("left")
	var pos_before_move: Vector2 = lumina.position
	await _physics_frames(12)
	Input.action_release("left")
	_check(pos_before_move.distance_to(lumina.position) > 1.0, "关闭手账后玩家可正常移动")

	# 过场期间打开手账：记录并恢复关卡最新移动意图
	stage._summon_swan()
	await _frames(2)
	_check(stage.in_motion, "召唤天鹅过场进行中")
	_check(lumina.movement_enabled == false and lumina.has_lock(&"stage") and not lumina.has_lock(&"task_book"),
		"过场开始时关卡通过 stage 锁禁用移动")
	await _send_key(KEY_F)
	await _wait(0.25)
	_check(_book.is_open(), "过场期间也能打开手账")
	await _wait(1.0)
	_check(stage.phase == 1, "过场结束进入 MOORING 阶段")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_MOORING", "")), "阶段推进时 set_objective 同步手账目标")
	_check(lumina.movement_enabled == false and not lumina.has_lock(&"stage") and lumina.has_lock(&"task_book"),
		"过场结束关卡把移动改回 true：stage 锁释放，手账 task_book 锁仍保持静止")
	Input.action_press("left")
	var pos_hold: Vector2 = lumina.position
	await _physics_frames(10)
	Input.action_release("left")
	_check(pos_hold.distance_to(lumina.position) < 0.01, "过场结束但手账仍开着时玩家不会移动")
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(not _book.is_open(), "过场结束后 F 关闭手账")
	_check(lumina.movement_enabled == true and not lumina.is_movement_locked()
		and not lumina.has_lock(&"task_book") and not lumina.has_lock(&"stage"),
		"关闭手账时保留关卡最新意图（不会误恢复成过场前的 false）")

	await _unload_stage(stage)


# ========== 4.1 P1 原因锁隔离回归 ==========
func _test_lock_reasons() -> void:
	_section("P1 原因锁隔离：开书期间关卡写 false / true 与「只释放自己的锁」")
	_book.reset()
	var stage := await _load_stage(SWAN_SCENE)
	if stage == null:
		return
	var lumina = get_first_node_in_group("lumina")
	if lumina == null:
		_check(false, "锁回归：找不到 lumina")
		await _unload_stage(stage)
		return

	# 旧实现清理：lumina 不再反查 /root/TaskBook，TaskBook 不再保存移动快照。
	_check(not lumina.has_method("_task_book_open"), "lumina 不再反查 /root/TaskBook（_task_book_open 已删）")
	_check(not _book.has_method("_capture_player_lock") and not _book.has_method("_restore_player_lock")
		and not _book.has_method("_track_player_movement"), "TaskBook 旧移动锁快照逻辑已删除")
	_check(_book.get("_saved_movement") == null and _book.get("_last_movement") == null
		and _book.get("_stage_touched_movement") == null, "TaskBook 不再保存旧 movement 快照字段")
	var tb_source := FileAccess.get_file_as_string("res://scripts/task_book.gd")
	_check(not tb_source.contains("MODAL_FALLBACK_NAMES") and not tb_source.contains("find_children(\"Finale\"")
		and not tb_source.contains("find_children(node_name") and tb_source.contains("register_modal"),
		"TaskBook 不再全树扫描 / 按名字兜底识别模态（改为 register_modal 登记列表）")

	# 锁 API 基础语义。
	_check(lumina.movement_enabled == true and not lumina.is_movement_locked(), "锁回归：初始无锁可移动")
	lumina.acquire_lock(&"stage")
	await _frames(1)
	_check(lumina.has_lock(&"stage") and lumina.movement_enabled == false and lumina.is_movement_locked(),
		"锁回归：acquire_lock(stage) 后不可移动")
	lumina.acquire_lock(&"stage")
	_check(lumina.get_lock_reasons().size() == 1, "锁回归：同原因重复 acquire 幂等")
	lumina.movement_enabled = true
	await _frames(1)
	_check(not lumina.has_lock(&"stage") and lumina.movement_enabled == true,
		"锁回归：movement_enabled=true 清 stage 锁")
	lumina.release_lock(&"unknown_reason")
	_check(lumina.movement_enabled == true, "锁回归：release_lock(未知原因) 无副作用")

	# A) 开书期间关卡写 movement_enabled=false → 关书后仍 false（旧实现会误恢复 true）。
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(_book.is_open(), "锁回归 A：F 打开手账")
	_check(lumina.has_lock(&"task_book") and not lumina.has_lock(&"stage") and lumina.movement_enabled == false,
		"锁回归 A：开书只持有 task_book 锁")
	lumina.movement_enabled = false
	await _frames(2)
	_check(lumina.has_lock(&"stage") and lumina.has_lock(&"task_book") and lumina.movement_enabled == false,
		"锁回归 A：开书期间关卡写 false 叠加 stage 锁")
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(not _book.is_open(), "锁回归 A：F 关闭手账")
	_check(lumina.movement_enabled == false and lumina.has_lock(&"stage") and not lumina.has_lock(&"task_book"),
		"锁回归 A：关书后仍保持关卡写入的 false（不误恢复成 true）")
	lumina.movement_enabled = true
	await _frames(2)
	_check(lumina.movement_enabled == true and not lumina.is_movement_locked(), "锁回归 A：清理 stage 锁后恢复移动")

	# B) 开书期间关卡写 movement_enabled=true → 关书后 true；手账锁独立保持静止。
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(_book.is_open(), "锁回归 B：F 再次打开手账")
	lumina.movement_enabled = true
	await _frames(2)
	_check(not lumina.has_lock(&"stage") and lumina.has_lock(&"task_book") and lumina.movement_enabled == false,
		"锁回归 B：开书期间关卡写 true 只清 stage 锁，手账锁仍使 movement_enabled 为 false")
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(lumina.movement_enabled == true and not lumina.is_movement_locked()
		and not lumina.has_lock(&"task_book") and not lumina.has_lock(&"stage"),
		"锁回归 B：关书后保留关卡写入的 true")

	# C) TaskBook 只释放自己的锁：其它原因（模拟过场）持有的锁不受开/关书影响。
	lumina.acquire_lock(&"cutscene")
	await _frames(2)
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(_book.is_open(), "锁回归 C：其它原因持锁时仍可打开手账")
	_check(lumina.has_lock(&"cutscene") and lumina.has_lock(&"task_book") and lumina.movement_enabled == false,
		"锁回归 C：手账打开时叠加 task_book 锁，原 cutscene 锁保留")
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(lumina.has_lock(&"cutscene") and not lumina.has_lock(&"task_book") and lumina.movement_enabled == false,
		"锁回归 C：关书只释放 task_book 锁，cutscene 锁保留")
	lumina.release_lock(&"cutscene")
	await _frames(2)
	_check(lumina.movement_enabled == true and not lumina.is_movement_locked(), "锁回归 C：释放其它原因后恢复移动")

	# D) 手账打开期间方向键仍不能移动（锁真正作用于 _physics_process）。
	await _send_key(KEY_F)
	await _wait(0.3)
	Input.action_press("left")
	var before_pos: Vector2 = lumina.position
	await _physics_frames(10)
	Input.action_release("left")
	_check(before_pos.distance_to(lumina.position) < 0.01, "锁回归 D：仅 task_book 锁时按住方向键不移动")
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(not _book.is_open() and lumina.movement_enabled == true, "锁回归 D：关闭手账后解除移动锁")

	_book.reset()
	await _unload_stage(stage)
	await _frames(2)


# ========== 5. 第 2 关：炼金台 ==========
func _test_alchemy_table() -> void:
	_section("第 2 关 微光炼金台：E 唤灯灵 / 旧 F 分支移除 / 配方归档")
	_book.reset()
	var stage := await _load_stage(ALCHEMY_SCENE)
	if stage == null:
		return
	var consts: Dictionary = stage.get_script().get_script_constant_map()
	_check(_book.get_current_stage_id() == "alchemy_table", "alchemy_table 启动时 begin_stage 登记当前关卡")
	_check(_book.get_current_stage().get("title", "") == "微光炼金台", "炼金台标题写入手账")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_BASE", "")), "炼金台初始目标写入手账")

	var lumina = get_first_node_in_group("lumina")
	lumina.position = stage.station.global_position
	await _physics_frames(8)
	_check(stage.station.overlaps_body(lumina), "玩家站到坩埚旁")
	_check(stage._can_order(), "初始可唤灯灵取药")

	# 坩埚旁按 E 唤灯灵
	await _send_action(&"interact")
	await _wait(0.35)
	_check(stage.lamp.visible, "坩埚旁按 E 打开灯灵面板（完整保留原玩法）")
	_check(not _book.is_open(), "E 打开灯灵时不会打开手账")
	_check(stage.lamp.instruction.has_focus(), "灯灵输入框获得焦点")
	_check(lumina.movement_enabled == false and lumina.has_lock(&"stage") and not lumina.has_lock(&"task_book"),
		"灯灵面板打开时关卡持 stage 锁（不依赖手账锁）")

	# 灯灵面板可见时按 F：不打开手账、不关闭灯灵（F 留给输入框）
	await _send_key(KEY_F)
	_check(not _book.is_open(), "灯灵面板可见时 F 不打开手账")
	_check(stage.lamp.visible, "灯灵面板可见时 F 不会关闭灯灵面板")

	await _send_key(KEY_ESCAPE)
	await _wait(0.35)
	_check(not stage.lamp.visible, "ESC 关闭灯灵面板")
	_check(lumina.movement_enabled == true, "关闭灯灵面板后恢复移动")

	# 无面板时 F 只开手账，不再打开灯灵
	await _send_key(KEY_F)
	await _wait(0.4)
	_check(_book.is_open(), "无面板时 F 打开手账")
	_check(not stage.lamp.visible, "按 F 不再打开灯灵面板（旧 F 分支已移除）")
	await _send_key(KEY_F)
	await _wait(0.3)
	_check(not _book.is_open(), "F 关闭手账")

	# 读基底配方
	lumina.position = stage.recipe.global_position
	await _physics_frames(8)
	_check(stage.recipe.overlaps_body(lumina), "玩家站到配方石碑旁")
	await _send_action(&"read")
	await _wait(0.35)
	_check(stage.stele.visible, "Space 打开配方石碑")
	_check(_book.get_clues("alchemy_table").size() == 1 and _book.get_clues("alchemy_table")[0]["id"] == "recipe_base", "读基底配方自动归档 recipe_base")
	_check(_book.get_clues("alchemy_table")[0]["body"] == str(consts.get("RECIPE_BASE", "")), "基底配方正文与石碑一致")
	await _send_action(&"read")
	await _wait(0.45)
	_check(not stage.stele.visible, "Space 关闭配方石碑")
	_check(_toast_visible() and _toast_text().contains("基底配方"), "关闭石碑后提示「已记入手账 · 基底配方」")

	# 基底完成后目标切到封炉，再读封炉配方
	stage._advance(stage.COLD)
	stage._advance(stage.HEAT)
	await _frames(2)
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_SEAL", "")), "基底完成后手账目标切到封炉配方")
	await _send_action(&"read")
	await _wait(0.35)
	_check(stage.stele.visible and stage.stele.title_label.text == "封炉配方", "基底完成后读到封炉配方")
	_check(_book.get_clues("alchemy_table").size() == 2 and _book.get_clues("alchemy_table")[1]["id"] == "recipe_seal", "读封炉配方自动归档 recipe_seal")
	_check(_book.get_clues("alchemy_table")[1]["body"] == str(consts.get("RECIPE_SEAL", "")), "封炉配方正文与石碑一致")
	await _send_action(&"read")
	await _wait(0.5)
	_check(not stage.stele.visible, "Space 关闭封炉配方石碑")

	# 封炉首剂阶段，坩埚旁 E 仍能唤灯灵（完整可玩）
	lumina.position = stage.station.global_position
	await _physics_frames(8)
	await _send_action(&"interact")
	await _wait(0.35)
	_check(stage.lamp.visible, "封炉阶段在坩埚旁按 E 仍能唤灯灵")
	await _send_key(KEY_ESCAPE)
	await _wait(0.35)

	# 直接驱动封炉状态机（跳过联网配药步骤），验证移除 F 分支后仍能完整走到收取星核
	stage._advance(stage.COLD)   # 首剂
	stage._advance(stage.HONEY)
	stage._advance(stage.STOKE)
	stage._advance(stage.COLD)   # 最初那瓶
	await _frames(3)
	_check(stage._brew_ready(), "封炉四步完成后星核成形")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_CORE", "")), "星核成形时手账目标更新为收取星核")
	lumina.position = stage.station.global_position
	await _physics_frames(8)
	await _send_action(&"interact")
	await _wait(0.35)
	_check(stage._cleared, "坩埚旁按 E 收取星核并开启星门")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_CLEARED", "")), "收取星核后手账目标更新为前往晶石阵")

	await _unload_stage(stage)


# ========== 6. 第 3 关：晶石阵 ==========
func _test_ruin_shrine() -> void:
	_section("第 3 关 野外晶石阵：石碑归档 / 保留 Journal / 目标同步")
	_book.reset()
	var stage := await _load_stage(RUIN_SCENE)
	if stage == null:
		return
	var consts: Dictionary = stage.get_script().get_script_constant_map()
	_check(_book.get_current_stage_id() == "ruin_shrine", "ruin_stage 启动时 begin_stage 登记当前关卡")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_START", "")), "晶石阵初始目标写入手账")

	var lumina = get_first_node_in_group("lumina")
	lumina.position = stage.stele_area.global_position
	await _physics_frames(8)
	_check(stage.stele_area.overlaps_body(lumina), "玩家进入石碑区域")
	await _send_action(&"read")
	await _wait(0.35)
	_check(stage.stele_message.visible, "Space 打开石台铭文")
	_check(stage.stele_read, "原 stele_read 状态仍被置位（保留原有逻辑）")
	_check(stage.objective.text.begins_with("已抄下铭文"), "原 Journal 目标文本保留")
	_check(_book.get_clues("ruin_shrine").size() == 1 and _book.get_clues("ruin_shrine")[0]["id"] == "stele_ruin", "读石台铭文自动归档 stele_ruin")
	_check(_book.get_clues("ruin_shrine")[0]["body"] == str(consts.get("STELE_TEXT", "")), "铭文正文与石碑一致")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_READ", "")), "读石碑后 set_objective 同步手账目标")
	await _send_action(&"read")
	await _wait(0.5)
	_check(not stage.stele_message.visible, "Space 关闭石台铭文")
	_check(_toast_visible() and _toast_text().contains("石台铭文"), "关闭铭文后提示已记入手账")

	await _unload_stage(stage)


# ========== 7. 第 4 关：花园 ==========
func _test_flower_garden() -> void:
	_section("第 4 关 魔药对称花园：石碑归档 / 保留 FieldStatus / 目标同步")
	_book.reset()
	var stage := await _load_stage(FLOWER_SCENE)
	if stage == null:
		return
	var consts: Dictionary = stage.get_script().get_script_constant_map()
	_check(_book.get_current_stage_id() == "flower_garden", "flower_garden 启动时 begin_stage 登记当前关卡")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_START", "")), "花园初始目标写入手账")

	var lumina = get_first_node_in_group("lumina")
	lumina.position = stage.stele_area.global_position
	await _physics_frames(8)
	_check(stage.stele_area.overlaps_body(lumina), "玩家进入花园石碑区域")
	await _send_action(&"read")
	await _wait(0.35)
	_check(stage.stele_panel.visible, "Space 打开花园石碑")
	_check(stage.in_stele_area, "原 in_stele_area 状态保留")
	_check(stage.counts_label.text.begins_with("枯萎"), "原 FieldStatus 仍正常显示")
	_check(_book.get_clues("flower_garden").size() == 1 and _book.get_clues("flower_garden")[0]["id"] == "stele_garden", "读花园石碑自动归档 stele_garden")
	_check(_book.get_clues("flower_garden")[0]["body"] == str(consts.get("STELE_TEXT", "")), "花园石碑正文与碑文一致")
	_check(_book.get_current_stage().get("objective", "") == str(consts.get("OBJECTIVE_READ", "")), "读石碑后 set_objective 同步手账目标")
	await _send_action(&"read")
	await _wait(0.5)
	_check(not stage.stele_panel.visible, "Space 关闭花园石碑")
	_check(_toast_visible() and _toast_text().contains("魔药对称花园"), "关闭石碑后提示已记入手账")

	await _unload_stage(stage)


func _finish() -> void:
	print("")
	print("========================================")
	print("TASKBOOK_SUMMARY: PASS=%d FAIL=%d" % [_passed, _failed])
	print("TaskBook 自测结果：PASS %d / FAIL %d" % [_passed, _failed])
	if _failed > 0:
		for failure: String in _failures:
			print("  FAILED: ", failure)
	print("========================================")
	quit(1 if _failed > 0 else 0)
