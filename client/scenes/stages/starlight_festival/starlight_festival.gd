extends Node2D

# 第 6 关 · 星灯节庆典广场（控制器，P1-3 拆分后）
# 只负责流程编排：输入/交互、ReAct 委托（在线→离线兜底）、工具裁决接线、TaskBook 归档、
# 终局与重开、只读调试快照。规则判定在 festival_rules.gd；静态文案/映射在 festival_content.gd；
# 节点演出与 async 节奏在 festival_fx.gd（由本脚本在 _ready 里创建并 bind 节点）。

const FestivalRules = preload("res://scenes/stages/starlight_festival/festival_rules.gd")
const Content = preload("res://scenes/stages/starlight_festival/festival_content.gd")
const FestivalFx = preload("res://scenes/stages/starlight_festival/festival_fx.gd")
const LampSpirit = preload("res://scenes/props/lamp_spirit.gd")
const StageFlow = preload("res://scripts/stage_flow.gd")
const RUN_LIMIT := 18
const ONLINE_BUDGET_MS := 45000
const STAGE_OBJECTIVE := "先了解星灯节的真实委托：读公告板与手册、询问 NPC、查看散落便签，再委托灯灵按盖章公告筹办。"
const MESS_OBJECTIVE := "刚才被传闻带偏，庆典搞砸了！按公告板上的盖章委托重新筹办星灯节。"
const END_OBJECTIVE := "星灯节点亮，标题改写为 The Agent Game！"
const STATUS_COLOR = FestivalFx.STATUS_COLOR
const WARNING_COLOR = FestivalFx.WARNING_COLOR

## 场景里可按 Space 查阅的目标（NPC/便签/公告/手册）与按 E 委托的符文。
## 新增 NPC/便签只需在 festival_content.gd 加内容 + 这里加一行节点与提示。
const READABLES := {
	"notice": {"node": "Objects/Notice", "kind": "notice", "prompt": "按 Space 阅读庆典委托", "radius": 31.0, "title": "庆典委托公告板"},
	"manual": {"node": "Objects/Manual", "kind": "manual", "prompt": "按 Space 阅读机关手册", "radius": 31.0, "title": "魔导机关手册"},
	"lamp_elder": {"node": "Objects/LampElder", "kind": "npc", "prompt": "按 Space 与灯灵长老交谈", "radius": 34.0},
	"goose": {"node": "Objects/Goose", "kind": "npc", "prompt": "按 Space 与大鹅团长交谈", "radius": 34.0},
	"manual_scrap": {"node": "Objects/NoteManualScrap", "kind": "note", "prompt": "按 Space 阅读手册残页", "radius": 27.0},
	"care_tip": {"node": "Objects/NoteCareTip", "kind": "note", "prompt": "按 Space 阅读灯芯保养贴士", "radius": 27.0},
	"gossip_note": {"node": "Objects/NoteGossipNote", "kind": "note", "prompt": "按 Space 阅读小妖便签", "radius": 27.0},
}

const RUNE_TARGET := {"node": "Rune", "kind": "rune", "prompt": "按 E 委托灯灵", "radius": 31.0}

## 工具 → 灯灵飞行的默认目标（talk_to_npc / read_scattered_note / light_lantern / dry_wick 按参数取目标）。
const TOOL_DEFAULT_TARGETS := {
	"read_notice_board": "notice", "read_tool_manual": "manual",
	"sweep_leaves": "leaf_pile", "place_flowers": "flower_table", "ring_bell": "bell",
}

@onready var lumina = $Objects/Lumina
@onready var lamp_panel = $HUD/LampPanel
@onready var stele_panel = $HUD/StelePanel
@onready var status: Label = $HUD/Status/Label
@onready var spirit: LampSpirit = $Objects/Spirit
@onready var finale: Control = $HUD/Finale
@onready var restart_button: Button = $HUD/Finale/Contents/Restart
@onready var dusk: CanvasModulate = $Dusk
@onready var fireflies: CPUParticles2D = $Fireflies
@onready var bell: Node2D = $Objects/Bell
@onready var lanterns := {
	"left": $Objects/Left, "center": $Objects/Center, "right": $Objects/Right,
}

# 场景目标节点：可查阅目标 + 符文 + 工具演出落点（叶堆/花桌/星钟/三盏主灯）。
var targets := {}
var _fx: FestivalFx
var _stage_def := {}
var festival: FestivalRules
var theme_index := 0
var damp_index := 0
var current_target := ""
var opened_panel := ""
var busy := false
var messing := false
var mess_count := 0
var _intent_request := 0
var _finding := ""

# 最近一次调查或正式委托的工具轨迹（在线/离线），供调试、实验记录与 QA 在线验收读取。
var tool_trace: Array[Dictionary] = []
var _current_via := "offline"

func _ready() -> void:
	_stage_def = StageFlow.def_for_scene(scene_file_path)
	if _stage_def.is_empty():
		push_error("starlight_festival: StageFlow 未注册场景 %s" % scene_file_path)
	theme_index = randi_range(0, Content.THEMES.size() - 1)
	damp_index = randi_range(0, 2)
	festival = FestivalRules.new(theme_index, damp_index)
	_build_targets()
	_fx = FestivalFx.new()
	_fx.name = "FestivalFx"
	add_child(_fx)
	_fx.bind({
		"lanterns": lanterns, "targets": targets, "bell": bell, "dusk": dusk, "fireflies": fireflies,
		"spirit": spirit, "status": status, "flower_table": targets["flower_table"],
		"leaf_pile": targets["leaf_pile"], "deco_root": get_node_or_null("Decor/DecoLanterns"),
		"finale": finale, "old_title": $HUD/Finale/Contents/OldTitle,
		"new_title": $HUD/Finale/Contents/NewTitle, "restart": restart_button,
		"strike": $HUD/Finale/Contents/OldTitle/Strike,
	})
	_fx.lay_plaza($Ground/Grass, $Ground/Path)
	lamp_panel.set_title("灯灵 · 星灯节委托")
	lamp_panel.set_placeholder("先问问广场的 NPC，看看散落的便签")
	lamp_panel.instruction_submitted.connect(_on_instruction_submitted)
	lamp_panel.visibility_changed.connect(_sync_status)
	stele_panel.visibility_changed.connect(_sync_status)
	restart_button.disabled = true
	restart_button.pressed.connect(_restart)
	# 模态互斥：终局面板登记到 TaskBook；LampPanel/StelePanel 由共享面板自行注册。
	TaskBook.register_modal(finale)
	TaskBook.begin_stage(str(_stage_def.get("id", "")), str(_stage_def.get("title", "")), STAGE_OBJECTIVE)

func _sync_status() -> void:
	$HUD/Status.visible = not lamp_panel.visible and not stele_panel.visible

func _build_targets() -> void:
	for key: String in READABLES:
		targets[key] = get_node(str(READABLES[key]["node"]))
	targets["rune"] = get_node(str(RUNE_TARGET["node"]))
	targets["leaf_pile"] = $Objects/LeafPile
	targets["flower_table"] = $Objects/FlowerTable
	targets["bell"] = bell
	# 主灯按灯位并入目标表，供 _tool_target 按 slot 取落点。
	for slot: String in lanterns:
		targets[slot] = lanterns[slot]

# ===================== 交互目标与输入 =====================
func _physics_process(_delta: float) -> void:
	var target := ""
	if not busy and not messing and not festival.opened and opened_panel.is_empty():
		var nearest := INF
		for key: String in targets:
			var entry := _target_info(key)
			if entry.is_empty():
				continue
			var distance: float = lumina.position.distance_to((targets[key] as Node2D).position)
			if distance < float(entry["radius"]) and distance < nearest:
				nearest = distance
				target = key
	if target == current_target:
		return
	current_target = target
	_apply_prompt(current_target)

func _target_info(key: String) -> Dictionary:
	if key == "rune":
		return RUNE_TARGET
	return READABLES.get(key, {})

func _apply_prompt(key: String) -> void:
	var entry := _target_info(key)
	if entry.is_empty():
		lumina.hide_prompt()
	else:
		lumina.show_prompt(str(entry["prompt"]))

func _input(event: InputEvent) -> void:
	if opened_panel == "rune":
		if event.is_action_pressed("ui_cancel"):
			_close_panels()
			get_viewport().set_input_as_handled()
		return
	if not opened_panel.is_empty():
		if event.is_action_pressed("ui_cancel") or (event.is_action_pressed("read") and not event.is_echo()):
			_close_panels()
			get_viewport().set_input_as_handled()
		return

func _unhandled_input(event: InputEvent) -> void:
	if current_target.is_empty() or busy or messing or not opened_panel.is_empty() or event.is_echo():
		return
	if TaskBook.is_open():
		return
	if current_target == "rune":
		if not event.is_action_pressed("interact"):
			return
	else:
		if not event.is_action_pressed("read"):
			return
	_open_target(current_target)
	get_viewport().set_input_as_handled()

## 打开当前目标的阅读/对话面板（或符文处的灯灵委托面板），并归档对应线索。
func _open_target(key: String) -> void:
	var screen_pos: Vector2 = lumina.get_global_transform_with_canvas().origin
	opened_panel = key
	lumina.movement_enabled = false
	if key == "rune":
		lamp_panel.open_near(screen_pos)
		if lamp_panel.instruction.text.is_empty():
			var hint := "可以先打听线索，或直接说" if _finding.is_empty() else _finding
			lamp_panel.show_question(hint + "\n「按盖章公告筹办星灯节」。")
		return
	var entry: Dictionary = READABLES[key]
	var title := str(entry.get("title", ""))
	match str(entry["kind"]):
		"notice":
			stele_panel.open_near(screen_pos, title, festival.notice_text())
			_archive_tool("read_notice_board", {})
		"manual":
			stele_panel.open_near(screen_pos, title, Content.MANUAL)
			_archive_tool("read_tool_manual", {})
		"npc":
			festival.talk_to_npc(key)
			stele_panel.open_near(screen_pos, str(Content.NPCS[key]["clue_title"]), str(Content.NPCS[key]["clue_body"]), _placement_for(key))
			_archive_tool("talk_to_npc", {"npc": key})
		"note":
			festival.read_scattered_note(key)
			stele_panel.open_near(screen_pos, str(Content.NOTES[key]["clue_title"]), str(Content.NOTES[key]["clue_body"]), _placement_for(key))
			_archive_tool("read_scattered_note", {"note": key})

func _placement_for(key: String) -> String:
	return "left" if (targets[key] as Node2D).position.x >= 280.0 else "right"

func _close_panels() -> void:
	_intent_request += 1
	if not busy and lamp_panel.submit_button.disabled:
		lamp_panel.clear_preview()
		lamp_panel.set_submitting(false)
	lamp_panel.close()
	stele_panel.close()
	opened_panel = ""
	lumina.movement_enabled = not busy and not messing and not festival.opened

# ===================== 委托入口 =====================
func _on_instruction_submitted(raw_instruction: String) -> void:
	if busy or messing or festival.opened or lamp_panel.submit_button.disabled:
		return
	var instruction := raw_instruction.strip_edges()
	var intent := FestivalRules.classify_instruction(instruction)
	# 明确的正式委托直接进入原有 ReAct 流程。查阅和未识别的口语只做一次意图识别。
	if intent in ["question", "investigate"] and not FestivalRules.is_override(instruction):
		_intent_request += 1
		var request := _intent_request
		lamp_panel.set_submitting(true)
		lamp_panel.show_question("灯灵正在听你说…")
		var answer := {}
		if await ApiClient.is_backend_alive() and request == _intent_request:
			answer = await ApiClient.parse_instruction(_stage_def["api_level"], instruction, {"mode": "intent"})
		if request != _intent_request:
			return
		lamp_panel.set_submitting(false)
		var remote_plan := _clue_plan(answer)
		# 玩家只要查阅时，即使模型误判，也不能替玩家点灯、布置或触发恶作剧。
		if intent == "investigate":
			var requested := FestivalRules.investigation_calls(instruction)
			# 保留点名、排除项和泛问范围，模型漏掉目标时也能查完。
			if requested.size() != remote_plan.size() or not requested.all(func(c): return c in remote_plan):
				await _investigate(requested, false)
				return
		if not remote_plan.is_empty():
			await _investigate(remote_plan, true)
			return
		if answer.get("intent") in ["formal", "misled", "freestyle"] and FestivalRules.allows_remote_action(instruction):
			intent = answer["intent"]
	match intent:
		"empty":
			lamp_panel.show_question("要交给灯灵什么庆典任务？")
			return
		"misled":
			await _run_mess_branch(instruction)
			return
		"freestyle":
			_close_panels()
			_start_goose_parade()
			return
		"question":
			if FestivalRules.blocks_opening(instruction):
				lamp_panel.show_question("筹办到最后会敲钟开幕。要先帮你查查线索吗？")
			else:
				lamp_panel.show_question("想查哪条线索？可以说「问问长老」\n或「看看散落的便签」。")
			return
	await _run_formal_commission(instruction)

## 校验整份调查计划。无论服务器返回什么，查阅都不能调用操作机关的工具。
func _clue_plan(answer: Dictionary) -> Array:
	var calls: Variant = answer.get("calls")
	if answer.get("intent") != "investigate" or not calls is Array:
		return []
	var plan: Array = []
	for call in calls:
		if not call is Dictionary or not call.get("args") is Dictionary:
			return []
		var args: Dictionary = call["args"]
		match call.get("tool"):
			"talk_to_npc":
				if args.size() != 1 or args.get("npc") not in Content.NPCS:
					return []
			"read_scattered_note":
				if args.size() != 1 or args.get("note") not in Content.NOTES:
					return []
			"read_notice_board", "read_tool_manual":
				if not args.is_empty():
					return []
			_:
				return []
		if call not in plan:
			plan.append(call)
	return plan

func _investigate(calls: Array, online: bool) -> void:
	busy = true
	lamp_panel.set_submitting(true)
	_prepare_spirit()
	tool_trace.clear()
	_current_via = "online" if online else "offline"
	var heard_rumour := false
	_finding = "线索已记入手账。可以再说"
	for call: Dictionary in calls:
		var reply := await _perform_call(call["tool"], call["args"], true)
		if not reply.get("trusted", true):
			heard_rumour = true
		elif call.tool == "read_notice_board":
			_finding = "盖章主题是「%s」。试试说" % festival.notice["name"]
		elif call.args.get("note") == "manual_scrap":
			_finding = "灯芯受潮要先烘干。试试说"
		else:
			_finding = "先扫落叶，再点灯。试试说"
	if heard_rumour:
		_finding = "没盖章的传闻不可信。试试说"
	spirit.recall()
	lamp_panel.instruction.clear()
	lamp_panel.set_placeholder("接下来想让我做什么？")
	lamp_panel.set_submitting(false)
	busy = false
	lumina.movement_enabled = true
	var result := "传闻别当真，认准盖章公告。" if heard_rumour else "已记入手账。"
	_fx.show_status("查到 %d 条线索，%sF 查看 · E 继续" % [calls.size(), result], STATUS_COLOR)

## 从露米娜肩边出发，接手委托后关闭面板不会提前收回正在工作的灯灵。
func _prepare_spirit() -> void:
	_fx.clear_goose_parade()
	spirit.begin_action()
	_close_panels()

## 正式委托：在线 ReAct 逐轮工具（45s 预算 / 18 轮）→ 未开幕则离线兜底（18 轮）。
## 在线与离线共用同一循环：每轮取一个调用 → 演出/裁决 → 未开幕就继续。
func _run_formal_commission(instruction: String) -> void:
	busy = true
	lamp_panel.set_submitting(true)
	_prepare_spirit()
	var intro_calls: Array = FestivalRules.offline_intro_calls(instruction)
	var online: bool = await ApiClient.is_backend_alive()
	tool_trace = []
	_current_via = "online" if online else "offline"
	var history: Array[Dictionary] = []
	var pending_intro: Array = intro_calls.duplicate()
	# 暂停期间保留本轮委托的剩余时间，不把选关和菜单停留计入预算。
	var online_budget := get_tree().create_timer(ONLINE_BUDGET_MS / 1000.0, false, false, true) if online else null
	var online_done := not online
	var offline_started := false
	var online_turns := 0
	var offline_turns := 0
	while not festival.opened and (online_turns < RUN_LIMIT or offline_turns < RUN_LIMIT):
		var use_online := not online_done and online_turns < RUN_LIMIT and online_budget.time_left > 0.0
		if use_online:
			online_turns += 1
			_fx.show_status("在线灯灵正在查看机关反馈…", STATUS_COLOR)
			var api_level := str(_stage_def.get("api_level", "starlight_festival"))
			var call: Dictionary = await ApiClient.parse_instruction(api_level, instruction, {"tool_history": history})
			var tool: Variant = call.get("tool")
			var args: Variant = call.get("args", {})
			# 后端 400/503（只剩 error 字段）或无效工具调用 → 下一轮切离线兜底。
			if not tool is String or not args is Dictionary or tool not in Content.TOOL_LABELS:
				online_done = true
				continue
			var reply: Dictionary = await _perform_call(tool, args)
			if not festival.opened:
				history.append({"tool": tool, "args": args, "result": reply})
			continue
		if not offline_started:
			offline_started = true
			_fx.show_status("本地灯灵接过委托，开始筹办庆典。", STATUS_COLOR)
			await get_tree().create_timer(0.55, false).timeout
			_current_via = "offline"
		if offline_turns >= RUN_LIMIT:
			break
		offline_turns += 1
		var offline_call: Dictionary = _next_offline_step(pending_intro)
		await _perform_call(str(offline_call["tool"]), offline_call.get("args", {}))
	busy = false
	lamp_panel.set_submitting(false)
	if festival.opened:
		_finish_festival()
	else:
		spirit.recall()
		lumina.movement_enabled = true
		_fx.show_status("灯灵还没布置完，可以在符文处再次委托。", WARNING_COLOR)

func _next_offline_step(pending_intro: Array) -> Dictionary:
	while not pending_intro.is_empty():
		var call: Dictionary = pending_intro.pop_front()
		if _intro_done(call):
			continue
		return call
	return festival.next_offline_call()

func _intro_done(call: Dictionary) -> bool:
	var tool: String = str(call.get("tool", ""))
	var args: Dictionary = call.get("args", {})
	if tool == "talk_to_npc":
		return festival.talked_npcs.has(str(args.get("npc", "")))
	if tool == "read_scattered_note":
		return festival.read_notes.has(str(args.get("note", "")))
	return false

# ===================== 工具演出与裁决 =====================
func _perform_call(tool: String, args: Dictionary, reading_only := false) -> Dictionary:
	var target := _tool_target(tool, args)
	_fx.show_status("灯灵 · " + str(Content.TOOL_LABELS.get(tool, tool)), STATUS_COLOR)
	await _fx.fly_spirit_to(target, 0.38)
	# 和玩家按 Space 查阅一致，先翻手册也可以，不代替正式委托的查验步骤。
	var reply: Dictionary
	if reading_only and tool in ["read_notice_board", "read_tool_manual"]:
		var title := "盖章公告「%s」" % festival.notice["name"] if tool == "read_notice_board" else "魔导机关手册"
		reply = {"ok": true, "message": "读完了" + title}
	else:
		reply = festival.use_tool(tool, args)
	tool_trace.append({
		"via": _current_via, "tool": tool, "args": args.duplicate(true),
		"ok": reply.get("ok", false), "message": reply.get("message", ""),
	})
	_fx.show_status(str(reply["message"]), STATUS_COLOR if reply["ok"] else WARNING_COLOR)
	if reply["ok"]:
		if tool in Content.CLUE_TOOLS:
			_archive_tool(tool, args)
		if tool == "dry_wick":
			AudioManager.play_sfx("spell_fire", 1.15, -8.0)
		_update_world(tool, args)
	else:
		AudioManager.play_sfx("warn")
		_fx.play_omen(reply)
	await get_tree().create_timer(0.38 if reply["ok"] else 0.9, false).timeout
	return reply

func _tool_target(tool: String, args: Dictionary) -> Vector2:
	var key := ""
	match tool:
		"talk_to_npc":
			key = str(args.get("npc", ""))
		"read_scattered_note":
			key = str(args.get("note", ""))
		"light_lantern", "dry_wick":
			key = str(args.get("slot", ""))
		_:
			key = str(TOOL_DEFAULT_TARGETS.get(tool, ""))
	if key in targets and targets[key] is Node2D:
		return (targets[key] as Node2D).position
	return spirit.position

func _update_world(tool: String, args: Dictionary) -> void:
	match tool:
		"sweep_leaves":
			AudioManager.play_sfx("spell_light")
			_fx.show_swept()
		"light_lantern":
			AudioManager.play_sfx("spell_fire")
			var slot: String = str(args["slot"])
			_fx.set_lamp_lit(slot, str(festival.lights[slot]))
		"place_flowers":
			AudioManager.play_sfx("herb_misc")
			_fx.place_flowers(str(festival.flower))
		"ring_bell":
			AudioManager.play_sfx("star_bell", 0.72, -4.0)
			_fx.ring_bell()

# ===================== 误信传闻的搞砸分支 =====================
func _run_mess_branch(instruction: String) -> void:
	if busy or messing:
		return
	AudioManager.play_sfx("warn")
	busy = true
	messing = true
	mess_count += 1
	lamp_panel.set_submitting(true)
	_prepare_spirit()
	# 剧情顺序与演出在 fx；在“被带偏”的节点回调控制器，把两条不可靠线索记进规则/手账。
	await _fx.play_mess_show(Content.other_flower(str(festival.notice["flower"])), {
		"read_gossip": _record_gossip_clue,
		"talk_goose": _record_goose_clue,
	})
	reset_festival(true)
	busy = false
	messing = false
	lamp_panel.set_submitting(false)
	lumina.movement_enabled = true
	_fx.show_status("搞砸了！正式委托还贴在公告板上，重新按印章委托吧。", WARNING_COLOR)
	TaskBook.set_objective(MESS_OBJECTIVE)

func _record_gossip_clue() -> void:
	festival.read_scattered_note("gossip_note")
	_archive_tool("read_scattered_note", {"note": "gossip_note"})

func _record_goose_clue() -> void:
	festival.talk_to_npc("goose")
	_archive_tool("talk_to_npc", {"npc": "goose"})

# ===================== 复位（P2-3 单一入口） =====================
## 统一复位入口：清空机关进度并同步复位场景视觉（灯/花/钟/落叶/鹅/暮色/萤火）。
## preserve_archive=true（默认，也是搞砸分支）：保留已问 NPC / 已读便签，与手账和场景 Done 标记一致；
## false：连归档一起清空，并恢复 NPC 气泡 / 便签星光。
func reset_festival(preserve_archive: bool = true) -> void:
	festival.reset(preserve_archive)
	_fx.reset_after_mess()
	if not preserve_archive:
		_finding = ""
		lamp_panel.set_placeholder("先问问广场的 NPC，看看散落的便签")
		_fx.reset_read_markers()
	current_target = ""
	lumina.hide_prompt()

## 兼容旧入口（搞砸分支/测试）：等价于 reset_festival(true)。
func reset_festival_after_mess() -> void:
	reset_festival(true)

# ===================== 终局与重开 =====================
func _finish_festival() -> void:
	busy = false
	lamp_panel.set_submitting(false)
	lumina.movement_enabled = false
	TaskBook.set_objective(END_OBJECTIVE)
	_fx.play_finale()

func _restart() -> void:
	_restart_with(func() -> bool: return StageFlow.restart(self))

## 重开：先清空手账再回第一关（StageFlow.restart 同步校验 Error）；切换失败时恢复手账并提示。
func _restart_with(switcher: Callable) -> void:
	var backup: Dictionary = TaskBook.get_state()
	TaskBook.reset()
	if switcher.call():
		return
	_restore_taskbook(backup)
	_fx.show_status("重开失败：手账已恢复，请再按一次「重新开始」。", WARNING_COLOR)

## 重开失败时把快照写回手账（只走 TaskBook 公开 API，保持记录与当前关不变）。
func _restore_taskbook(snapshot: Dictionary) -> void:
	var stages: Array = snapshot.get("stages", [])
	for entry: Dictionary in stages:
		var sid := str(entry.get("id", ""))
		if sid.is_empty():
			continue
		TaskBook.begin_stage(sid, str(entry.get("title", "")), str(entry.get("objective", "")))
		for clue: Dictionary in entry.get("clues", []):
			TaskBook.add_clue(str(clue.get("id", "")), str(clue.get("title", "")), str(clue.get("body", "")))
	var current := str(snapshot.get("current_stage", ""))
	for entry: Dictionary in stages:
		if not current.is_empty() and str(entry.get("id", "")) == current:
			TaskBook.begin_stage(current, str(entry.get("title", "")), str(entry.get("objective", "")))

# ===================== 彩排彩蛋：大鹅合唱团 =====================
func _start_goose_parade() -> void:
	if _fx.has_goose_parade():
		return
	# 临时彩排只在灯架上放鹅，正式委托仍从查验印章开始。
	_fx.play_goose_parade()
	_fx.show_status("嘎！大鹅合唱团到齐。按 E 再说「按公告筹办星灯节」。", WARNING_COLOR)

# ===================== TaskBook 归档 =====================
func _archive_tool(tool: String, args: Dictionary) -> void:
	match tool:
		"read_notice_board":
			TaskBook.add_clue("festival_notice", "庆典委托公告板（盖章）", festival.notice_clue_body())
			TaskBook.set_objective("按盖章公告「%s」筹办星灯节：左%s · 中%s · 右%s，摆%s，就绪后敲钟。" % [
				festival.notice["name"], festival.notice["colors"][0], festival.notice["colors"][1],
				festival.notice["colors"][2], festival.notice["flower"],
			])
		"read_tool_manual":
			TaskBook.add_clue(
				"festival_manual", "魔导机关手册",
				Content.MANUAL + "\n\n【提醒】先扫落叶再点灯；受潮先 dry_wick 再重点；灯色代号只认手册。",
			)
		"talk_to_npc":
			var npc := str(args.get("npc", ""))
			if npc in Content.NPCS:
				var data: Dictionary = Content.NPCS[npc]
				TaskBook.add_clue(str(data["clue_id"]), str(data["clue_title"]), str(data["clue_body"]))
				_fx.mark_visited(npc)
		"read_scattered_note":
			var note := str(args.get("note", ""))
			if note in Content.NOTES:
				var data2: Dictionary = Content.NOTES[note]
				TaskBook.add_clue(str(data2["clue_id"]), str(data2["clue_title"]), str(data2["clue_body"]))
				_fx.mark_visited(note)

# ===================== 只读调试快照（P1-7） =====================
## 供离线测试、QA 与在线 E2E 断言的状态快照；不暴露内部节点与私有实现细节。
func get_debug_state() -> Dictionary:
	var snap: Dictionary = festival.snapshot()
	var trace_last: Dictionary = {}
	if not tool_trace.is_empty():
		trace_last = tool_trace[tool_trace.size() - 1].duplicate(true)
	var clue_ids: Array = []
	for stage_id: String in TaskBook.get_stage_ids():
		for clue: Dictionary in TaskBook.get_clues(stage_id):
			clue_ids.append("%s/%s" % [stage_id, str(clue.get("id", ""))])
	return {
		"stage_id": str(_stage_def.get("id", "")), "theme": str(snap["notice"].get("name", "")),
		"opened": snap["opened"], "lights": snap["lights"], "flower": snap["flower"],
		"swept": snap["swept"], "read_notice": snap["read_notice"], "read_manual": snap["read_manual"],
		"damp_found": snap["damp_found"], "dried": snap["dried"], "damp_slot": snap["damp_slot"],
		"talked_npcs": snap["talked_npcs"].keys(), "read_notes": snap["read_notes"].keys(),
		"mess_count": mess_count, "busy": busy, "messing": messing, "current_via": _current_via,
		"current_target": current_target, "opened_panel": opened_panel,
		"tool_trace_count": tool_trace.size(), "tool_trace_last": trace_last,
		"taskbook_stage": TaskBook.get_current_stage_id(), "taskbook_open": TaskBook.is_open(),
		"taskbook_objective": str(TaskBook.get_current_stage().get("objective", "")),
		"taskbook_clues": clue_ids, "finale_visible": finale.is_visible_in_tree(),
		"finale_restart_enabled": not restart_button.disabled,
		"lumina_locked": lumina.is_movement_locked(), "lumina_movement_enabled": lumina.movement_enabled,
	}
