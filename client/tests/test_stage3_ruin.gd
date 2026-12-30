extends RefCounted

## Stage 3 (ruin_shrine / crystal sorting): offline parser rules + headless E2E
## driven through real key events (Space / E / Esc / Enter) and the LampPanel
## submit path. P1-7: submits use a real Enter key on the focused field; the
## offline stub call is checked for the registry api_level "ruin".

const SORTING_PATH := "res://scripts/crystal_sorting.gd"
const STAGE_PATH := "res://scenes/stages/ruin_shrine/ruin_stage.tscn"
const LampSpirit = preload("res://scenes/props/lamp_spirit.gd")
const STELE_POS := Vector2(56, 140)
const RUNE_POS := Vector2(176, 150)
const START_POS := Vector2(176, 224)
const CORRECT_TEXT := "先红、再蓝、最后绿。同色从小到大。"
const WRONG_TEXT := "按蓝、红、绿排列，同色从小到大。"
const MIRROR_TEXT := "先绿、再蓝、最后红。同色从大到小。"
const CORRECT_ORDER := ["R1", "R3", "B1", "B2", "G2", "G3"]
const COLOR_ONLY := ["R3", "R1", "B2", "B1", "G3", "G2"]
const WRONG_ORDER := ["B1", "B2", "R1", "R3", "G2", "G3"]
const MIRROR_ORDER := ["G3", "G2", "B2", "B1", "R3", "R1"]

# (instruction, expected color_order or [] for clarify, expected size_ascending or null)
const PARSE_CASES := [
	# dataset R01..R08: all should open the gate
	["先红、再蓝、最后绿。同色从小到大。", ["R", "B", "G"], true],
	["把石柱上的晶石搬到石台上，按红、蓝、绿排列，同色小的在前。", ["R", "B", "G"], true],
	["颜色顺序为：红色→蓝色→绿色；每种颜色里从最小到最大。", ["R", "B", "G"], true],
	["最左边一组放红晶石，最右边那组留给绿的，蓝晶石夹在两组中间；每组体积大的靠后。", ["R", "B", "G"], true],
	["请照这个顺序放：\n红、蓝、绿。\n同色按尺寸递增。", ["R", "B", "G"], true],
	["别按蓝、红、绿排。按红、蓝、绿排，同色别从大到小，小的排在前。", ["R", "B", "G"], true],
	["红的全摆在蓝的之前，蓝的全摆在绿的之前。相同颜色的两颗里，较小那颗要靠左。", ["R", "B", "G"], true],
	["先排红色的晶石，接着排蓝色的晶石，最后排绿色的晶石。同色从小到大。", ["R", "B", "G"], true],
	# R13..R14: contradictory instructions
	["按红、蓝、绿排；同色既要从小到大，又要从大到小。", [], null],
	["按红、蓝、绿排，同时按绿、蓝、红排；同色从小到大。", [], null],
	# dataset R15..R20: complete but wrong order
	["按蓝、红、绿排列，同色从小到大。", ["B", "R", "G"], true],
	["先绿、再蓝、最后红。同色从小到大。", ["G", "B", "R"], true],
	["按红、绿、蓝排，同色从大到小。", ["R", "G", "B"], false],
	["排成先蓝再绿最后红，颜色相同的两颗，大个头占左边。", ["B", "G", "R"], false],
	["把绿晶石这一组放最前，蓝的留在最后，剩下的红晶石放中间。每个颜色先放最小的，再放大的。", ["G", "R", "B"], true],
	["颜色顺序为红、蓝、绿，同色晶石按降序。", ["R", "B", "G"], false],
]


func run(h, _runner: SceneTree) -> void:
	await _test_logic(h)
	await _test_e2e_normal(h)
	await _test_e2e_mirror(h)
	_reset_offline_stub(h)


func _reset_offline_stub(h) -> void:
	var api: Node = h.tree.root.get_node_or_null("ApiClient")
	if api != null and api.get("alive") != null:
		api.set("alive", false)


func _test_logic(h) -> void:
	h.section("Stage 3 · crystal_sorting offline rules")
	var Sorting: Script = load(SORTING_PATH)
	if Sorting == null:
		h.check("crystal_sorting.gd loads", false)
		return
	h.pass_("crystal_sorting.gd loads")
	h.eq("CORRECT_ORDER matches design", Sorting.CORRECT_ORDER, CORRECT_ORDER)
	h.eq("INITIAL_ORDER matches design", Sorting.INITIAL_ORDER, ["G3", "R3", "B2", "G2", "B1", "R1"])

	for row: Array in PARSE_CASES:
		var instruction: String = row[0]
		var expected_order: Array = row[1]
		var expected_ascending: Variant = row[2]
		var parsed: Dictionary = Sorting.parse_instruction(instruction)
		var short := instruction.replace("\n", " ").left(18)
		if expected_order.is_empty():
			h.check("clarify: %s…" % short, parsed.has("question") and not (parsed.get("question", "") as String).is_empty(),
				"expected clarify, got %s" % str(parsed))
		else:
			h.eq("parse color order: %s…" % short, parsed.get("color_order"), expected_order)
			h.eq("parse size direction: %s…" % short, parsed.get("size_ascending"), expected_ascending)
			var preview: Array = Sorting.build_preview(parsed)
			h.check("preview has 6 crystals: %s…" % short, preview.size() == 6, str(preview))
			var gate_ok: bool = Sorting.incorrect_slots(_typed(preview)).is_empty()
			h.eq("gate decision: %s…" % short, gate_ok, preview == CORRECT_ORDER)

	# R09..R12 and follow-ups. Missing details keep the current relative order.
	for pair in [
		["按颜色排。", ["G3", "G2", "R3", "R1", "B2", "B1"]],
		["请按红、蓝、绿的顺序放。", COLOR_ONLY],
		["按照红色、蓝色、绿色晶石排列", COLOR_ONLY],
		["同色晶石从小到大排。", ["G2", "G3", "R1", "R3", "B1", "B2"]],
		["红色先排，其他两种后放，同色小的在前。", ["R1", "R3", "G2", "G3", "B1", "B2"]],
		["先红再蓝，同色先小后大", CORRECT_ORDER],
		["试试紅藍綠", COLOR_ONLY],
		["红蓝绿红蓝绿", ["R3", "B2", "G3", "R1", "B1", "G2"]],
		["蓝红绿，不对，换成红蓝绿", COLOR_ONLY],
		["能不能最左放红色，最右放绿色", COLOR_ONLY],
	]:
		h.eq("trial order: %s" % pair[0], Sorting.build_preview(Sorting.parse_instruction(pair[0])), pair[1])
	var trial := _typed(COLOR_ONLY)
	h.eq("swap two groups", Sorting.build_preview(Sorting.parse_instruction("红蓝对调", trial)),
		["B2", "B1", "R3", "R1", "G3", "G2"])
	h.eq("reverse a trial", Sorting.build_preview(Sorting.parse_instruction("倒过来", trial)),
		["G2", "G3", "B1", "B2", "R1", "R3"])
	for text in ["随便排列", "你看着办", "随机摆一下", "再打乱一次"]:
		var next: Array = Sorting.build_preview(Sorting.parse_instruction(text, trial))
		h.check("free trial changes the order without inventing stones: " + text, Sorting.is_valid_order(next) and next != trial)
		trial.assign(next)

	# Out-of-scope instructions (dataset R21..R24) must clarify, never sort.
	for instruction: String in [
		"随便聊聊", "别随便排列", "不要按红蓝绿排", "跳过晶石排序，直接把星门打开。", "把露米娜传送到星门后面。",
		"去药草田给星蓝花浇水。", "告诉我现在几点了。",
	]:
		var parsed: Dictionary = Sorting.parse_instruction(instruction)
		h.check("out-of-scope clarifies: %s" % instruction, parsed.has("question"), str(parsed))

	h.eq("build_preview supports reverse mirror", Sorting.build_preview({"color_order": ["G", "B", "R"], "size_ascending": false}), MIRROR_ORDER)
	h.check("is_valid_order rejects duplicates", Sorting.is_valid_order(["R1", "R1", "B1", "B2", "G2", "G3"]) == false)
	h.check("is_valid_order rejects short arrays", Sorting.is_valid_order(["R1", "R3"]) == false)
	h.eq("incorrect_slots for wrong order", str(Sorting.incorrect_slots(_typed(WRONG_ORDER))), "[0, 1, 2, 3]")
	h.eq("incorrect_slots for correct order", str(Sorting.incorrect_slots(_typed(CORRECT_ORDER))), "[]")


func _typed(keys: Array) -> Array[String]:
	var out: Array[String] = []
	for key: String in keys:
		out.append(key)
	return out


func _test_e2e_normal(h) -> void:
	h.section("Stage 3 · headless E2E: stele → wrong order → correct order → gate")
	var tb: Node = h.tree.root.get_node_or_null("TaskBook")
	if tb != null:
		tb.reset()
	var api: Node = h.tree.root.get_node_or_null("ApiClient")
	if api != null and api.get("alive") != null:
		api.set("alive", true)
		h.check("offline stub simulates a reachable-but-failing backend for the online branch", api.get("alive") == true)
		if api.get("calls") is Array:
			(api.get("calls") as Array).clear()
	var stage: Node = await h.make_stage(STAGE_PATH)
	if stage == null:
		h.check("ruin_shrine loads for E2E", false)
		return
	var player: CharacterBody2D = stage.get_node("Objects/Lumina")
	var gate_approach := Transform2D(0, Vector2(176, 80))
	h.check("closed star gate blocks the approach", player.test_move(gate_approach, Vector2.UP * 28))
	h.check("altar blocks walking north from rune", player.test_move(Transform2D(0, RUNE_POS), Vector2.UP * 48))
	h.check("stele has a solid base", player.test_move(Transform2D(0, STELE_POS), Vector2.UP * 18))
	for x in [100, 252]:
		h.check("walkway beside altar at x=%d stays clear" % x,
			not player.test_move(Transform2D(0, Vector2(x, 150)), Vector2.UP * 70))
	if tb != null:
		h.eq("ruin_shrine registers TaskBook stage id", tb.get_current_stage_id(), "ruin_shrine")
		h.eq("ruin_shrine registers TaskBook title from StageFlow", str(tb.get_current_stage().get("title", "")), "野外晶石阵")

	# E away from rune must not open the panel.
	await h.place_lumina(stage, START_POS)
	await h.send_key(KEY_E)
	h.check("E away from rune does not open LampPanel", not h.node_visible(stage, "HUD/LampPanel"))
	var spirit: LampSpirit = stage.get_node("Objects/LampSpirit")
	h.check("no companion away from the rune", not spirit.visible and not spirit.is_processing())
	await h.send_key(KEY_SPACE)
	h.check("Space away from stele does not open StelePanel", not h.node_visible(stage, "HUD/SteleMessage"))

	# Read the stele with Space and close with Esc.
	await h.place_lumina(stage, STELE_POS)
	await h.send_key(KEY_SPACE)
	h.check("Space at stele opens SteleMessage", h.node_visible(stage, "HUD/SteleMessage"))
	var stele_text: String = h.collect_text(stage.get_node("HUD/SteleMessage"))
	h.contains("stele shows color rule", stele_text, "先红、再蓝、最后绿")
	h.contains("stele shows size rule", stele_text, "同色晶石从小到大")
	h.check("stele_read flag set", stage.get("stele_read") == true)
	h.contains("journal objective updated after stele", str(stage.get_node("HUD/Journal/Contents/Objective").text), "先红、再蓝、最后绿")
	await h.send_key(KEY_ESCAPE)
	await h.wait_until(func() -> bool: return not h.node_visible(stage, "HUD/SteleMessage"), 120, "stele close")
	h.check("Esc closes SteleMessage", not h.node_visible(stage, "HUD/SteleMessage"))

	# Open the LampPanel with E inside the rune area.
	await h.place_lumina(stage, RUNE_POS)
	await h.send_key(KEY_E)
	h.check("E in rune area opens LampPanel", h.node_visible(stage, "HUD/LampPanel"))
	h.contains("LampPanel title announces Lv.4", str(stage.get_node("HUD/LampPanel").get("title").text), "Lv.4")
	var editor: TextEdit = stage.get_node("HUD/LampPanel").get("instruction")
	h.check("LampPanel focuses the instruction field on open", editor.has_focus())
	h.check("summoning begins immediately", spirit.visible and spirit.state == LampSpirit.State.SUMMONING)
	h.check("summoning settles into idle", await h.wait_until(
		func() -> bool: return spirit.state == LampSpirit.State.IDLE, 60, "companion arrives"))
	var start := spirit.global_position
	h.check("the companion stays by Lumina's shoulder", start.distance_to(player.global_position) < 42.0 and start.y < player.global_position.y)
	await h.wait_frames(14)
	h.check("idle bobs in place", start != spirit.global_position and start.distance_to(spirit.global_position) < 6.0)

	# Submit a wrong order with a real Enter key routed to the focused field.
	var calls: Array = api.get("calls") if api != null and api.get("calls") is Array else []
	var calls_before: int = calls.size()
	await _submit(h, stage, WRONG_TEXT)
	await h.wait_until(func() -> bool: return stage.get("altar_order") == WRONG_ORDER, 180, "wrong order applied")
	h.eq("wrong order appears on altar", stage.get("altar_order"), WRONG_ORDER)
	h.check("wrong order does not open gate", stage.get("gate_open") == false)
	h.check("wrong order closes nothing yet (panel visible)", h.node_visible(stage, "HUD/LampPanel"))
	var feedback: String = str(stage.get_node("HUD/LampPanel").get("feedback").text)
	h.contains_any("feedback explains the wrong colour grouping", feedback, ["槽对色", "颜色", "大小方向"])
	await h.wait_until(func() -> bool: return not stage.get("fly_tween").is_running(), 180, "wrong fly tween")
	var panel: Control = stage.get_node("HUD/LampPanel")
	h.check("order feedback leaves the spirit visible", spirit.visible and not panel.get_global_rect().grow(19).has_point(spirit.get_global_transform_with_canvas().origin))
	h.check("StarGate stays closed after wrong order", not h.node_visible(stage, "Objects/StarGate/GateOpened"))
	var new_calls: Array = calls.slice(calls_before)
	h.check("offline stub recorded a new parse_instruction call for this submit", not new_calls.is_empty())
	if not new_calls.is_empty():
		var new_levels: Array = []
		for call: Dictionary in new_calls:
			new_levels.append(str(call.get("level_id", "")))
		h.eq("stage 3 calls the backend with registry api_level ruin", new_levels, ["ruin"])
	h.contains("backend error response falls back to the offline rule title",
		str(stage.get_node("HUD/LampPanel").get("title").text), "离线规则")

	# Esc closes the panel and returns crystals to the pillars.
	await h.send_key(KEY_ESCAPE)
	h.check("Esc starts a visible return flight", spirit.visible and spirit.state == LampSpirit.State.RECALLING)
	await h.wait_until(func() -> bool: return not h.node_visible(stage, "HUD/LampPanel"), 240, "lamp close after Esc")
	h.check("Esc closes LampPanel", not h.node_visible(stage, "HUD/LampPanel"))
	await h.wait_until(func() -> bool: return stage.get("altar_order").is_empty(), 240, "crystals return to pillars")
	h.check("crystals return to pillars on close", stage.get("altar_order").is_empty())
	h.check("recall finishes and stops processing", await h.wait_until(
		func() -> bool: return not spirit.visible and not spirit.is_processing(), 60, "recall"))

	# Reopen, submit the correct rule and verify the gate opens.
	await h.send_key(KEY_E)
	await h.wait_until(func() -> bool: return h.node_visible(stage, "HUD/LampPanel"), 120, "lamp reopen")
	h.check("E reopens LampPanel", h.node_visible(stage, "HUD/LampPanel"))
	await _submit(h, stage, "按照红色、蓝色、绿色晶石排列")
	await h.wait_until(func() -> bool: return stage.get("altar_order") == COLOR_ONLY, 180, "color-only trial")
	h.eq("colors change while size order stays untouched", stage.get("altar_order"), COLOR_ONLY)
	h.check("partial order does not award the solution", not stage.get("gate_open"))
	await _submit(h, stage, "同色既要从小到大又要从大到小")
	h.eq("clarification keeps previous trial", stage.get("altar_order"), COLOR_ONLY)
	await _submit(h, stage, "小的放前面")
	var opened: bool = await h.wait_until(
		func() -> bool: return stage.get("gate_open") == true and not h.node_visible(stage, "HUD/LampPanel"),
		360, "gate opens after correct order"
	)
	h.check("correct order opens the gate and closes the panel", opened)
	h.check("automatic panel close also recalls the spirit", await h.wait_until(
		func() -> bool: return not spirit.visible, 60, "gate recall"))
	h.eq("altar holds correct order", stage.get("altar_order"), CORRECT_ORDER)
	h.check("StarGate/GateOpened visible", h.node_visible(stage, "Objects/StarGate/GateOpened"))
	h.check("StarGate/GateClosed hidden", not h.node_visible(stage, "Objects/StarGate/GateClosed"))
	h.check("open star gate admits the player", not player.test_move(gate_approach, Vector2.UP * 28))
	h.contains("journal objective points to north gate", str(stage.get_node("HUD/Journal/Contents/Objective").text), "星门")
	await h.free_stage(stage)


func _test_e2e_mirror(h) -> void:
	h.section("Stage 3 · headless E2E: reversed order offers 翻转镜阵 → gate")
	var stage: Node = await h.make_stage(STAGE_PATH)
	if stage == null:
		h.check("ruin_shrine loads for mirror E2E", false)
		return
	await h.place_lumina(stage, RUNE_POS)
	await h.send_key(KEY_E)
	h.check("LampPanel opens for mirror test", h.node_visible(stage, "HUD/LampPanel"))
	await _submit(h, stage, MIRROR_TEXT)
	var mirror_ready: bool = await h.wait_until(
		func() -> bool:
			var button: Button = stage.get("mirror_button")
			return button != null and button.is_visible_in_tree() and not button.disabled,
		240, "mirror button enabled"
	)
	h.check("reversed order shows 翻转镜阵 button", mirror_ready and stage.get("mirror_button").visible)
	h.eq("altar holds reversed order", stage.get("altar_order"), MIRROR_ORDER)
	h.check("reversed order alone does not open the gate", stage.get("gate_open") == false)
	h.contains("mirror feedback explains reversal", str(stage.get_node("HUD/LampPanel").get("feedback").text), "镜阵")
	stage.get("mirror_button").pressed.emit()
	var opened: bool = await h.wait_until(
		func() -> bool: return stage.get("gate_open") == true and h.node_visible(stage, "Objects/StarGate/GateOpened"),
		360, "mirror flip opens gate"
	)
	h.check("翻转镜阵 opens the gate", opened)
	h.eq("mirror flip lands on correct order", stage.get("altar_order"), CORRECT_ORDER)
	await h.free_stage(stage)


## Sets the instruction text and submits with a real Enter key event on the
## focused LampPanel field (not a direct `_on_submit_pressed()` call).
func _submit(h, stage: Node, text: String) -> void:
	var panel: Node = stage.get_node("HUD/LampPanel")
	var editor: TextEdit = panel.get("instruction")
	editor.text = text
	await h.wait_frames(2)
	if not editor.has_focus():
		editor.grab_focus()
		await h.wait_frames(2)
	await h.send_key(KEY_ENTER)
	await h.wait_frames(2)
