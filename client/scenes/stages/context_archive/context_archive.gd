extends Node2D

## 第 5 关 · 星灯藏书阁（Context Engineering 物理化）
##   Space 阅读卷页 / 重读；E 拿起在架卷页、取回已挂载卷页、在施法阵唤灯灵；
##   Q 只在星炉前施法阵把手中卷页放进固定记忆槽；靠近自己书架原位按 E 可放回。
##
## 分层：
##   archive_memory.gd —— 规则 / 数据单一事实源（纯函数）
##   archive_hud.gd    —— 记忆/炉况 HUD、目标栏、Toast、灯灵上下文与提示文案
##   archive_fx.gd     —— 闪光/震屏/灯灵/小妖/充能演出序列（DebugHooks.fast_animations 加速）
##   archive_room.gd / archive_pages.gd —— 程序化绘制（共用 archive_draw.gd）
## 本脚本只做状态机、交互与流程编排（StageFlow 流转 / TaskBook 归档 / InputMap 动作）。

const StageFlow = preload("res://scripts/stage_flow.gd")
const ArchiveMemory = preload("res://scenes/stages/context_archive/archive_memory.gd")
const ArchiveHud = preload("res://scenes/stages/context_archive/archive_hud.gd")
const ArchiveFx = preload("res://scenes/stages/context_archive/archive_fx.gd")
const ArchiveRoom = preload("res://scenes/stages/context_archive/archive_room.gd")
const ArchivePages = preload("res://scenes/stages/context_archive/archive_pages.gd")
const LampPanel = preload("res://scenes/ui/lamp_panel.gd")
const StelePanel = preload("res://scenes/ui/stele_panel.gd")
const Lumina = preload("res://scenes/player/lumia.gd")
const StarGate = preload("res://scenes/props/star_gate.gd")

## 关卡脚本持有的玩家移动锁原因（与 TaskBook 的 &"task_book" 锁互不覆盖）。
const PLAYER_LOCK := &"stage"
const STELE_TITLE := "守炉人的碑文"
const STELE_TEXT := (
	"星炉结了冰，通往庆典的星门也关上了。\n\n"
	+ "炉况一变，火候也得跟着变。\n灯灵两次调准炉火，星门才会重开。\n\n"
	+ "灯灵的记忆只有 %d Token。\n它只能读到你放进炉前法阵的卷页。\n馆中记载新旧混杂，你信得过哪几卷？\n\n"
	+ "用自己的话托它照看炉火吧（最多 %d 字）。"
) % [ArchiveMemory.CAPACITY, ArchiveMemory.MAX_CHARACTERS]

const WARNING_COLOR := ArchiveHud.WARNING_COLOR
const DANGER_COLOR := ArchiveHud.DANGER_COLOR
const FEEDBACK_COLOR := ArchiveHud.FEEDBACK_COLOR
const SUCCESS_COLOR := ArchiveHud.SUCCESS_COLOR

@onready var floor_tiles: TileMapLayer = $Floor
@onready var room: ArchiveRoom = $Room
@onready var pages_layer: ArchivePages = $Pages
@onready var lumina: Lumina = $Objects/Lumina
@onready var star_gate: StarGate = $Objects/StarGate
@onready var stele: Area2D = $Objects/Stele
@onready var hud: CanvasLayer = $HUD
@onready var lamp_panel: LampPanel = $HUD/LampPanel
@onready var page_panel: StelePanel = $HUD/PagePanel

## ---------- 对外可断言状态（QA / 无头测试通过 get_debug_state() 读取） ----------
## 已归档进 TaskBook 的卷页 key（阅读或拿起即收录）
var collected: Array[String] = []
## 当前已挂载到记忆槽的卷页 key（顺序即挂载顺序）
var mounted: Array[String] = []
## 手中拿着的卷页 key；空串 = 空手
var carried := ""
## 0 = 极寒冰封，1 = 炉壁暗裂，2 = 两轮完成
var phase := 0
## 北侧星门是否已开启
var gate_open := false
## 正在等待后端/离线裁决
var request_pending := false
## 正在播放充能 / 搞砸演出（期间锁输入）
var recharging := false
## 正在切换场景
var transitioning := false
## 最近一次裁决分支：见 ArchiveMemory.BRANCH_* / BRANCH_INVALID / BRANCH_PENDING
var last_branch := ""
var last_feedback := ""
var last_result: Dictionary = {}
## 最近一次实际充入的档位（overload 为 -1；小妖为 0；其余为错误/正确档位）
var last_charged_level := -1

## ---------- 内部状态 ----------
var _stage_id := ""
var _api_level := ""
var _stage_title := ""
var _request_serial := 0
var _prompt_text := ""
var _hud: ArchiveHud
var _fx: ArchiveFx


func _ready() -> void:
	var def := StageFlow.def_for_scene(scene_file_path)
	_stage_id = str(def.get("id", ""))
	_api_level = str(def.get("api_level", _stage_id))
	_stage_title = str(def.get("title", ""))
	_build_floor()

	var objective_label: Label = $HUD/Objective
	var stage_title_label: Label = $HUD/StageTitle
	var toast_label: Label = $HUD/Toast
	_hud = ArchiveHud.new()
	_hud.name = "HudController"
	add_child(_hud)
	_hud.setup(hud, lamp_panel, page_panel, objective_label, stage_title_label, toast_label, _stage_title)

	var lamp_spirit: Sprite2D = $Objects/LampSpirit
	var imp: Sprite2D = $Objects/Imp
	var carried_page: Sprite2D = $Objects/Lumina/CarriedPage
	var carried_glow: Sprite2D = $Objects/Lumina/CarriedGlow
	var camera: Camera2D = $Camera
	var flash: ColorRect = $HUD/Flash
	_fx = ArchiveFx.new()
	_fx.name = "FxController"
	add_child(_fx)
	_fx.setup(room, lamp_spirit, imp, carried_page, carried_glow, camera, flash)

	lamp_panel.instruction_submitted.connect(_on_instruction_submitted)
	lamp_panel.panel_closed.connect(_on_panel_closed)
	page_panel.panel_closed.connect(_on_panel_closed)
	star_gate.exit_entered.connect(_on_exit_entered)

	_sync_visual_state()
	_refresh_hud()
	TaskBook.begin_stage(_stage_id, _stage_title, _hud.refresh_status(phase))
	_fx.set_spirit_state("idle")
	_prompt_text = ""


func _process(delta: float) -> void:
	_fx.tick(delta)
	_hud.refresh_pips(phase, room.charge, recharging)
	if _is_ui_blocking():
		pages_layer.highlight = ""
		if lumina.key_prompt.visible:
			lumina.hide_prompt()
			_prompt_text = ""
		return
	var target := _nearby_target()
	pages_layer.highlight = "" if gate_open else str(target.get("key", ""))
	var prompt := "" if gate_open else _hud.prompt_text_for(target, carried)
	if prompt != _prompt_text:
		_prompt_text = prompt
		if prompt.is_empty():
			lumina.hide_prompt()
		else:
			lumina.show_prompt(prompt)


func _build_floor() -> void:
	for row in range(3, 16):
		for column in range(1, 29):
			var tile := Vector2i(2 if (column + row * 3) % 7 else 3, 0)
			floor_tiles.set_cell(Vector2i(column, row), 0, tile)


# ===========================================================================
# 输入：Space 阅读 / E 交互 / Q 放入记忆槽 / ESC 关面板（统一走 InputMap 动作）
# ===========================================================================
func _input(event: InputEvent) -> void:
	if TaskBook.is_open():
		return
	if lamp_panel.visible:
		if event.is_action_pressed(&"ui_cancel"):
			_cancel_request()
			lamp_panel.close()
			get_viewport().set_input_as_handled()
		return
	if page_panel.visible:
		if event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"read"):
			page_panel.close()
			get_viewport().set_input_as_handled()
		return


func _unhandled_input(event: InputEvent) -> void:
	if _is_ui_blocking() or event.is_echo():
		return
	var is_e := event.is_action_pressed(&"interact")
	var is_space := event.is_action_pressed(&"read")
	var is_q := event.is_action_pressed(&"item_action")
	if not (is_e or is_space or is_q):
		return
	var target := _nearby_target()
	if gate_open and not is_space:
		get_viewport().set_input_as_handled()
		return
	if is_q:
		_handle_q(target)
		get_viewport().set_input_as_handled()
		return
	if is_e:
		_handle_e(target)
		get_viewport().set_input_as_handled()
	elif is_space:
		if _handle_space(target):
			get_viewport().set_input_as_handled()


func _handle_q(target: Dictionary) -> void:
	if carried == "":
		if str(target.get("kind", "")) == "rune":
			_hud.show_toast("先按 E 拿起一卷卷页，再回到施法阵按 Q 放入记忆槽。", WARNING_COLOR)
		else:
			_hud.show_toast("Q 只用于把手中卷页放进记忆槽；靠近星炉前的施法阵再按。", WARNING_COLOR)
		return
	if lumina.global_position.distance_to(ArchiveMemory.RUNE) < ArchiveMemory.RUNE_RADIUS:
		mount_carried()
	else:
		_hud.show_toast("拿着《%s》靠近星炉前的记忆阵，再按 Q 放入记忆槽。" % ArchiveMemory.PAGES[carried]["short"], WARNING_COLOR)


func _handle_e(target: Dictionary) -> void:
	match str(target.get("kind", "")):
		"rune":
			_open_lamp_panel()
		"page":
			var key: String = target["key"]
			if carried != "":
				_hud.show_toast("一次只能拿一卷卷页。先按 Q 挂载或按 E 放回手中的《%s》。" % ArchiveMemory.PAGES[carried]["short"], WARNING_COLOR)
			else:
				pickup_page(key)
		"mounted":
			var mounted_key: String = target["key"]
			if carried != "":
				_hud.show_toast("手里还拿着《%s》，先挂入记忆槽或放回书架，再取回这一卷。" % ArchiveMemory.PAGES[carried]["short"], WARNING_COLOR)
			else:
				retrieve_page(mounted_key)
		"home":
			return_carried()


func _handle_space(target: Dictionary) -> bool:
	var kind := str(target.get("kind", ""))
	if kind == "stele":
		_hide_prompt()
		_lock_player()
		page_panel.open_near(lumina.get_global_transform_with_canvas().origin, STELE_TITLE, STELE_TEXT)
		TaskBook.add_clue("archive_stele", STELE_TITLE, STELE_TEXT)
		return true
	if kind == "page" or kind == "mounted":
		return read_page(str(target["key"]))
	if carried != "":
		return read_page(carried)
	return false


func _nearby_target() -> Dictionary:
	var target := ArchiveMemory.nearby_target(lumina.global_position, carried, mounted)
	# 只有走到碑旁才能读碑，手持卷页时空格仍翻阅手中的卷页。
	if target.is_empty() and carried.is_empty() and stele.overlaps_body(lumina):
		return {"kind": "stele"}
	return target


func _hide_prompt() -> void:
	_prompt_text = ""
	lumina.hide_prompt()


func _is_ui_blocking() -> bool:
	return _stage_blocks_input() or TaskBook.is_open()


## 手账自己管理 task_book 锁，演出结束时只根据本关状态释放 stage 锁。
func _stage_blocks_input() -> bool:
	return lamp_panel.visible or page_panel.visible or transitioning or recharging or request_pending


# ===========================================================================
# 公开操作（输入层与测试共用；这些方法只校验状态规则，不校验距离）
# ===========================================================================
## 拿起在架卷页（须空手）。不检查与玩家的距离；距离由按键交互层检查。
func pickup_page(key: String) -> bool:
	if not ArchiveMemory.PAGES.has(key) or key in mounted or key == carried:
		return false
	if carried != "":
		_hud.show_toast("一次只能拿一卷卷页。先按 Q 挂载或按 E 放回手中的《%s》。" % ArchiveMemory.PAGES[carried]["short"], WARNING_COLOR)
		return false
	carried = key
	AudioManager.play_sfx("book_page")
	_collect_page(key)
	_after_state_change()
	var page: Dictionary = ArchiveMemory.PAGES[key]
	_hud.show_toast("拿起了《%s》（%d Token）" % [page["name"], page["cost"]], page["color"].lightened(0.4))
	return true


## 把手中卷页放进它的固定记忆槽。
func mount_carried() -> bool:
	if carried == "":
		return false
	var key := carried
	if key in mounted:
		return false
	mounted.append(key)
	carried = ""
	_collect_page(key)
	_after_state_change()
	var page: Dictionary = ArchiveMemory.PAGES[key]
	var cost := ArchiveMemory.loaded_cost(mounted)
	if cost > ArchiveMemory.CAPACITY:
		AudioManager.play_sfx("warn")
		_hud.show_toast("记忆超载：%d / %d Token！请取回一卷卷页再提交。" % [cost, ArchiveMemory.CAPACITY], DANGER_COLOR)
	else:
		AudioManager.play_sfx("lock_click")
		_hud.show_toast("《%s》挂入记忆槽 · 记忆 %d / %d Token" % [page["short"], cost, ArchiveMemory.CAPACITY], page["color"].lightened(0.4))
	return true


## 从记忆槽取回卷页（须空手），进入 carried。
func retrieve_page(key: String) -> bool:
	if not (key in mounted):
		return false
	if carried != "":
		_hud.show_toast("手里还拿着《%s》，先挂入记忆槽或放回书架，再取回这一卷。" % ArchiveMemory.PAGES[carried]["short"], WARNING_COLOR)
		return false
	retrieve_from_mount(key)
	return true


func retrieve_from_mount(key: String) -> void:
	AudioManager.play_sfx("book_page", 0.9)
	mounted.erase(key)
	carried = key
	AudioManager.play_sfx("book_page")
	_collect_page(key)
	_after_state_change()
	var cost := ArchiveMemory.loaded_cost(mounted)
	_hud.show_toast("取回《%s》 · 记忆 %d / %d Token" % [ArchiveMemory.PAGES[key]["short"], cost, ArchiveMemory.CAPACITY], WARNING_COLOR)


## 把手中卷页放回它的书架原位（清空 carried 最稳的方式）。
func return_carried() -> bool:
	if carried == "":
		return false
	var key := carried
	AudioManager.play_sfx("book_page", 0.85)
	carried = ""
	_after_state_change()
	_hud.show_toast("把《%s》放回了书架。" % ArchiveMemory.PAGES[key]["short"], WARNING_COLOR)
	return true


## 阅读卷页（在架 / 已挂载 / 手中均可）：归档进 TaskBook 并打开阅读面板。
func read_page(key: String) -> bool:
	if not ArchiveMemory.PAGES.has(key) or lamp_panel.visible:
		return false
	var page: Dictionary = ArchiveMemory.PAGES[key]
	_collect_page(key)
	var state := "已挂载" if key in mounted else ("手中" if key == carried else "在架")
	var title := "《%s》 · %d Token · %s" % [page["name"], page["cost"], state]
	var anchor: Vector2
	if key == carried:
		anchor = lumina.get_global_transform_with_canvas().origin + Vector2(24, -26)
	else:
		var visual: Vector2 = page["slot_visual"] if key in mounted else page["stand_visual"]
		anchor = get_global_transform_with_canvas() * visual
	_hide_prompt()
	_lock_player()
	page_panel.open_near(anchor, title, ArchiveMemory.page_text(key, phase))
	return true


func _open_lamp_panel() -> void:
	if lamp_panel.visible or page_panel.visible or transitioning or recharging or request_pending:
		return
	_hide_prompt()
	_lock_player()
	_fx.set_spirit_state("thinking")
	# 给角色和炉况面板留出空间。
	if lumina.position.x > ArchiveMemory.RUNE.x:
		lamp_panel.open_near(Vector2(228, 196), "left")
	else:
		lamp_panel.open_near(Vector2(252, 196))
	lamp_panel.position.y = 98.0
	_refresh_lamp_context()


# ===========================================================================
# 提交委托与裁决
# ===========================================================================
func _on_instruction_submitted(instruction: String) -> void:
	submit_instruction(instruction)


## 提交委托（可直接 await）。先本地校验长度 → 确定性前置裁决 → 在线模型 / 离线规则。
func submit_instruction(raw: String) -> void:
	if request_pending or recharging or transitioning or phase >= ArchiveMemory.PHASES.size():
		return
	var instruction := raw.strip_edges()
	var error := ArchiveMemory.instruction_error(instruction)
	if not error.is_empty():
		last_branch = ArchiveMemory.BRANCH_INVALID
		last_feedback = error
		last_result = {"branch": ArchiveMemory.BRANCH_INVALID, "level": -1, "message": error, "title": ArchiveHud.LAMP_TITLE}
		last_charged_level = -1
		lamp_panel.show_feedback(error, WARNING_COLOR, 34)
		return

	if carried != "":
		_hud.show_toast("手中的《%s》还没挂进记忆槽，不算作灯灵的记忆。" % ArchiveMemory.PAGES[carried]["short"], WARNING_COLOR)

	# ① 客户端确定性前置裁决（先于 / 独立于 LLM）
	var pre := ArchiveMemory.pre_adjudicate(mounted, phase)
	if pre["branch"] != ArchiveMemory.BRANCH_OK:
		await _run_mishap(pre)
		return

	# ② 上下文正确：尝试在线模型；不可用 / 出错走离线规则
	_request_serial += 1
	var serial := _request_serial
	_set_request_pending(true)
	last_branch = ArchiveMemory.BRANCH_PENDING
	last_feedback = "灯灵正在读取已挂载的卷页，查询星炉…"
	last_result = {"branch": ArchiveMemory.BRANCH_PENDING, "level": -1, "message": last_feedback, "title": ArchiveHud.LAMP_TITLE}
	lamp_panel.set_title(ArchiveHud.LAMP_TITLE)
	lamp_panel.show_feedback(last_feedback, FEEDBACK_COLOR, 34)
	_fx.set_spirit_state("thinking")

	var alive := false
	if not DebugHooks.backend_disabled:
		alive = await ApiClient.is_backend_alive()
		if serial != _request_serial or not request_pending:
			return
	var response: Dictionary = {}
	if alive:
		response = await ApiClient.parse_instruction(
			_api_level,
			instruction,
			{"pages": ArchiveMemory.request_pages(mounted, phase), "phase": phase},
		)
		if serial != _request_serial or not request_pending:
			return
	_set_request_pending(false)

	var verdict := ArchiveMemory.evaluate_online_response(response, mounted, phase, alive, instruction)
	last_branch = str(verdict["branch"])
	last_feedback = str(verdict["message"])
	last_result = verdict.duplicate()
	lamp_panel.set_title(str(verdict["title"]))

	match last_branch:
		ArchiveMemory.BRANCH_ONLINE_OK, ArchiveMemory.BRANCH_OFFLINE:
			await _run_success(verdict)
		ArchiveMemory.BRANCH_ONLINE_WRONG:
			await _run_wrong_level(verdict)
		ArchiveMemory.BRANCH_CLARIFY, ArchiveMemory.BRANCH_REFUSE:
			last_charged_level = -1
			lamp_panel.show_feedback(last_feedback, FEEDBACK_COLOR if last_branch == ArchiveMemory.BRANCH_CLARIFY else WARNING_COLOR, 46)
			_fx.set_spirit_state("thinking")
			_finish_ruling()
		_:
			last_charged_level = -1
			_finish_ruling()


func _run_mishap(pre: Dictionary) -> void:
	AudioManager.play_sfx("spell_overload")
	recharging = true
	var branch := str(pre["branch"])
	last_branch = branch
	last_feedback = str(pre["message"])
	last_result = pre.duplicate()
	last_result["title"] = ArchiveHud.LAMP_TITLE
	last_charged_level = int(pre["level"])
	_hide_prompt()
	lamp_panel.set_submit_enabled(false)
	lamp_panel.set_title(ArchiveHud.LAMP_TITLE)
	lamp_panel.show_feedback(pre["message"], DANGER_COLOR, 48)
	match branch:
		ArchiveMemory.BRANCH_OVERLOAD:
			lamp_panel.set_title(ArchiveHud.LAMP_TITLE_OVERLOAD)
			last_result["title"] = ArchiveHud.LAMP_TITLE_OVERLOAD
		ArchiveMemory.BRANCH_IMP:
			lamp_panel.set_title(ArchiveHud.LAMP_TITLE_IMP)
			last_result["title"] = ArchiveHud.LAMP_TITLE_IMP
	await _fx.play_mishap(branch, str(pre["effect"]), int(pre["level"]), ArchiveMemory.expected_charge(phase))
	_finish_ruling()


func _run_wrong_level(verdict: Dictionary) -> void:
	AudioManager.play_sfx("spell_overload")
	recharging = true
	var level := int(verdict["level"])
	last_branch = ArchiveMemory.BRANCH_ONLINE_WRONG
	last_feedback = str(verdict["message"])
	last_result = verdict.duplicate()
	last_charged_level = level
	_hide_prompt()
	lamp_panel.set_submit_enabled(false)
	lamp_panel.set_title(str(verdict["title"]))
	lamp_panel.show_feedback(last_feedback, DANGER_COLOR, 48)
	await _fx.play_wrong_level(level, ArchiveMemory.safe_charge(phase), ArchiveMemory.expected_charge(phase))
	_finish_ruling()


func _run_success(verdict: Dictionary) -> void:
	AudioManager.play_sfx("spell_cool")
	recharging = true
	var level := int(verdict["level"])
	var branch := str(verdict["branch"])
	var title := str(verdict["title"])
	last_branch = branch
	last_feedback = str(verdict["message"])
	last_result = verdict.duplicate()
	last_charged_level = level
	_hide_prompt()
	lamp_panel.set_submit_enabled(false)
	_fx.set_spirit_state("casting")
	lamp_panel.set_title(title)
	lamp_panel.show_feedback(last_feedback, SUCCESS_COLOR, 46)
	room.phase = phase
	await _fx.play_success(level)

	# 推进阶段（搞砸分支不会走到这里）；反馈里保留「离线规则 / 在线模型」标记与最终档位
	var tag := "离线规则" if branch == ArchiveMemory.BRANCH_OFFLINE else "在线模型"
	phase += 1
	if phase >= ArchiveMemory.PHASES.size():
		gate_open = true
		star_gate.open()
		last_feedback = "%s · 第二次校准成功。\n炉火稳定在 %d 格，星门缓缓开启。" % [tag, level]
	else:
		last_feedback = "%s · 第一次校准成功。\n炉火升到 %d 格，冰层融化了。\n冰下的炉壁上，露出了一道暗裂。" % [tag, level]
	last_result["message"] = last_feedback
	last_result["title"] = title
	last_result["level"] = level
	lamp_panel.set_title(title)
	lamp_panel.show_feedback(last_feedback, SUCCESS_COLOR, 46)
	# 炉况变化后同步更新已归档的传感器线索文本（此刻观测：…）
	if "sensor" in collected:
		_collect_page("sensor")
	_fx.set_spirit_state("happy")
	_finish_ruling()
	_refresh_status()


func _finish_ruling() -> void:
	recharging = false
	_sync_visual_state()
	_refresh_hud()
	_refresh_phase_pips()
	_refresh_lamp_state()
	if not _stage_blocks_input():
		_unlock_player()
	_prompt_text = ""


func _set_request_pending(active: bool) -> void:
	request_pending = active
	lamp_panel.set_submitting(active)
	if not active:
		_refresh_lamp_state()


func _refresh_lamp_state() -> void:
	_hud.refresh_submit_enabled(phase, request_pending, recharging)


func _cancel_request() -> void:
	if request_pending:
		_request_serial += 1
		_set_request_pending(false)
		_fx.reset_spirit_idle()
		lamp_panel.clear_preview()


func _refresh_lamp_context() -> void:
	_hud.refresh_lamp_context(mounted, carried)
	_refresh_lamp_state()


func _on_panel_closed() -> void:
	_fx.on_panel_closed()
	_prompt_text = ""
	if not _stage_blocks_input():
		_unlock_player()


# ===========================================================================
# 状态同步与归档
# ===========================================================================
func _after_state_change() -> void:
	_sync_visual_state()
	_refresh_hud()
	_prompt_text = ""
	if lamp_panel.visible:
		_refresh_lamp_context()


func _sync_visual_state() -> void:
	room.phase = phase
	room.mounted = mounted.duplicate()
	room.carried = carried
	if not recharging:
		room.charge = float(ArchiveMemory.expected_charge(phase))
	pages_layer.mounted = mounted.duplicate()
	pages_layer.carried = carried
	pages_layer.phase = phase
	_fx.sync_carried(carried)
	_fx.sync_imp(mounted)


func _refresh_hud() -> void:
	_hud.refresh(mounted, carried, phase, room.charge, recharging)


func _refresh_phase_pips() -> void:
	_hud.refresh_pips(phase, room.charge, recharging)


func _refresh_status() -> void:
	TaskBook.set_objective(_hud.refresh_status(phase))


## 收录卷页：标记已读并把原文按当前炉况归档进 TaskBook（阅读 / 拿起 / 取回 / 挂载均会调用）。
func _collect_page(key: String) -> void:
	if not ArchiveMemory.PAGES.has(key):
		return
	if key not in collected:
		collected.append(key)
	var page: Dictionary = ArchiveMemory.PAGES[key]
	TaskBook.add_clue("page_" + key, str(page["name"]), ArchiveMemory.page_text(key, phase))


func _lock_player() -> void:
	lumina.acquire_lock(PLAYER_LOCK)


func _unlock_player() -> void:
	lumina.release_lock(PLAYER_LOCK)


# ===========================================================================
# 场景切换（StageFlow 单一注册表）
# ===========================================================================
func _on_exit_entered(body: Node2D) -> void:
	if body != lumina or not gate_open or phase < ArchiveMemory.PHASES.size() or transitioning:
		return
	transitioning = true
	_lock_player()
	_go_to_next.call_deferred()


func _go_to_next() -> void:
	if StageFlow.goto_next(self, _stage_id):
		return
	transitioning = false
	_unlock_player()
	_hud.show_objective_error("星门另一侧暂时无法抵达。")


# ===========================================================================
# 调试 / 测试快照
# ===========================================================================
## 一次性暴露 HUD、状态机与演出快照，供无头测试少读私有字段。
func get_debug_state() -> Dictionary:
	var state := _hud.get_debug_state()
	state.merge(_fx.get_debug_state())
	state.merge({
		"stage_id": _stage_id,
		"api_level": _api_level,
		"stage_title": _stage_title,
		"collected": collected.duplicate(),
		"mounted": mounted.duplicate(),
		"carried": carried,
		"phase": phase,
		"gate_open": gate_open,
		"request_pending": request_pending,
		"recharging": recharging,
		"transitioning": transitioning,
		"last_branch": last_branch,
		"last_feedback": last_feedback,
		"last_result": last_result.duplicate(true),
		"last_charged_level": last_charged_level,
		"lamp_visible": lamp_panel.visible,
		"page_panel_visible": page_panel.visible,
		"room_charge": room.charge,
		"room_phase": room.phase,
		"prompt_text": _prompt_text,
		"highlight": pages_layer.highlight,
		"player_locked": lumina.is_movement_locked(),
		"player_lock_reasons": lumina.get_lock_reasons(),
		"taskbook_open": TaskBook.is_open(),
		"fast_animations": DebugHooks.fast_animations,
		"backend_disabled": DebugHooks.backend_disabled,
	})
	return state
