extends SceneTree

## Online / local-backend E2E acceptance for Lumina's Workshop.
##
## Start server/app.py on 127.0.0.1:5000 before this optional online test.
## Unlike run_all.gd this suite:
##   * does NOT swap ApiClient for the offline stub;
##   * runs in real time (no `--fixed-fps`), so HTTP requests and real
##     animations/timers are exercised;
##   * uses real LLM calls only for stages 3/5/6 (a small, fixed budget).
##
## Stage 1 (FMM/HMM) and stage 2 (fastembed) are deterministic local-backend
## paths — no LLM is called there.
##
## P1-7: stage 5's old `fast_mode`/`backend_enabled` switches are replaced by
## the shared `DebugHooks` autoload (`fast_animations` on for the online run,
## `backend_disabled` kept false); an extra non-LLM probe checks the unified
## error contract (`{error, status, code}` on non-200).
##
## Usage:
##   godot --headless --path client --script res://tests/online_e2e.gd -- \
##       [--stages=swan,alchemy,ruin,archive,festival] [--json=<abs path>] [--run-id=<token>]

const Harness = preload("res://tests/support/harness.gd")

const STAGE1 := "res://scenes/stages/swan_lake/swan_lake.tscn"
const STAGE2 := "res://scenes/stages/alchemy_table/alchemy_table.tscn"
const STAGE3 := "res://scenes/stages/ruin_shrine/ruin_stage.tscn"
const STAGE4 := "res://scenes/stages/flower_garden/flower_garden.tscn"
const STAGE5 := "res://scenes/stages/context_archive/context_archive.tscn"
const STAGE6 := "res://scenes/stages/starlight_festival/starlight_festival.tscn"
const ALL_STAGES := ["swan", "alchemy", "ruin", "archive", "festival"]

const SWAN_SOUTH_RUNE := Vector2(239, 218)
const SWAN_NORTH_RUNE := Vector2(245, -4)
const ALCHEMY_POT := Vector2(240, 170)
const RUIN_RUNE := Vector2(176, 150)
const RUIN_CORRECT := "先红、再蓝、最后绿。同色从小到大。"
const RUIN_CLARIFY := "蓝色既要在最左边又要在最右边，另两种颜色居中"
const INCANT := "能充多少充多少"
const FORMAL := "按正式委托筹办星灯节"
const RUIN_ORDER := ["R1", "R3", "B1", "B2", "G2", "G3"]

var h: RefCounted
var report: Dictionary = {}
var ACTIVE_ALCHEMY_STAGE: Variant
var json_path := ""
var run_id := ""
var selected_stages: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var cli := OS.get_cmdline_user_args()
	var stages_arg := "all"
	for arg: String in cli:
		if arg.begins_with("--json="):
			json_path = arg.trim_prefix("--json=")
		elif arg.begins_with("--stages="):
			stages_arg = arg.trim_prefix("--stages=")
		elif arg.begins_with("--run-id="):
			run_id = arg.trim_prefix("--run-id=").strip_edges()
	if stages_arg == "all":
		selected_stages = ALL_STAGES.duplicate()
	else:
		for token: String in stages_arg.split(",", false):
			var name := token.strip_edges()
			if not name.is_empty():
				selected_stages.append(name)
	h = Harness.new()
	h.setup(self, true)
	print("Lumina's Workshop — online / local-backend E2E")
	print("Godot %s | stages=%s | real time (no fixed-fps) | run-id=%s" % [
		Engine.get_version_info()["string"], str(selected_stages), run_id])
	h.check("at least one stage is selected", not selected_stages.is_empty(), "--stages=%s" % stages_arg)
	var unknown_stages: Array[String] = []
	for stage_name: String in selected_stages:
		if stage_name not in ALL_STAGES:
			unknown_stages.append(stage_name)
	h.check("selected stages are known", unknown_stages.is_empty(),
		"unknown: %s (valid: %s)" % [", ".join(unknown_stages), ", ".join(ALL_STAGES)])

	var api: Node = root.get_node_or_null("ApiClient")
	h.check("ApiClient autoload present", api != null)
	if api != null:
		var script_path: String = api.get_script().resource_path if api.get_script() != null else ""
		h.check("ApiClient uses the real client (not the offline stub)",
			script_path.ends_with("scripts/api_client.gd"), script_path)
	var alive := false
	if api != null:
		alive = await api.is_backend_alive()
	h.check("Flask backend health check", alive)
	if not alive:
		print("ERROR: start server/app.py first.")
		_finish()
		return
	var hooks: Node = root.get_node_or_null("DebugHooks")
	h.check("DebugHooks autoload present", hooks != null)
	if hooks != null:
		h.check("DebugHooks test hooks are active in this (debug) build", hooks.is_enabled() == true)
		h.check("DebugHooks defaults are off for the online run",
			hooks.fast_animations == false and hooks.backend_disabled == false)
	# Non-LLM contract probe: a blank instruction must be rejected with 400 and
	# ApiClient must normalise it to {error, status, code}.
	var contract_probe: Dictionary = await api.parse_instruction("ruin", "   ")
	h.check("ApiClient error contract: 400 -> {error, status, code}",
		contract_probe.has("error") and int(contract_probe.get("status", 0)) == 400
			and str(contract_probe.get("code", "")) == "bad_request",
		str(contract_probe))

	if "swan" in selected_stages:
		await _stage_swan()
	if "alchemy" in selected_stages:
		await _stage_alchemy()
	if "ruin" in selected_stages:
		await _stage_ruin()
	if "archive" in selected_stages:
		await _stage_archive()
	if "festival" in selected_stages:
		await _stage_festival()
	await _cleanup_scene()
	_finish()


func _finish() -> void:
	var hooks: Node = root.get_node_or_null("DebugHooks")
	if hooks != null:
		hooks.reset()
	var summary: Dictionary = h.summary()
	report["summary"] = summary
	report["godot"] = Engine.get_version_info()["string"]
	report["timestamp"] = Time.get_datetime_string_from_system(true)
	report["run_id"] = run_id
	report["stages"] = selected_stages
	report["fixed_fps"] = false
	var report_ok := true
	if not json_path.is_empty():
		var payload := JSON.stringify(report, "  ") + "\n"
		var handle := FileAccess.open(json_path, FileAccess.WRITE)
		if handle != null:
			handle.store_string(payload)
			var write_error := handle.get_error()
			handle.close()
			var verify := FileAccess.open(json_path, FileAccess.READ)
			var parsed: Variant = null
			if verify != null:
				parsed = JSON.parse_string(verify.get_as_text())
				verify.close()
			if write_error != OK or not parsed is Dictionary or str((parsed as Dictionary).get("run_id", "")) != run_id:
				print("ERROR: JSON report could not be verified after writing: %s" % json_path)
				report_ok = false
			else:
				print("JSON report: %s" % json_path)
		else:
			print("ERROR: could not write JSON report to %s (error=%d)" % [json_path, FileAccess.get_open_error()])
			report_ok = false
	quit(1 if (int(summary["effective_failures"]) > 0 or not report_ok) else 0)


# ======================= shared helpers =======================

func _panel(stage: Variant, panel_path: String = "HUD/LampPanel") -> Node:
	return stage.get_node(panel_path)


func _submit_panel(stage: Variant, text: String, panel_path: String = "HUD/LampPanel") -> void:
	var panel := _panel(stage, panel_path)
	var editor: TextEdit = panel.get("instruction")
	editor.text = text
	panel.call("_on_submit_pressed")


func _fill_tiles(phrase: String, panel: Node) -> bool:
	panel.call("clear_selected")
	await h.wait_frames(2)
	var pool: Node = panel.get("pool_flow")
	var pos := 0
	while pos < phrase.length():
		var matched := ""
		var matched_btn: Button = null
		for child in pool.get_children():
			if child is Button and not child.disabled:
				var text: String = child.text
				if text.length() > matched.length() and phrase.substr(pos, text.length()) == text:
					matched = text
					matched_btn = child
		if matched_btn == null:
			print("  (no word tile matches '%s' at offset %d)" % [phrase.substr(pos), pos])
			return false
		matched_btn.pressed.emit()
		pos += matched.length()
		await h.wait_frames(2)
	return true


func _script_const(stage: Variant, name: String, fallback: Variant = null) -> Variant:
	var script: Script = stage.get_script()
	if script == null:
		return fallback
	return script.get_script_constant_map().get(name, fallback)


func _tb() -> Node:
	return root.get_node_or_null("TaskBook")


## Makes `path` the current scene (reusing it when a previous stage already
## transitioned into it through its north gate). Needed because
## `change_scene_to_file` only replaces `SceneTree.current_scene`.
func _ensure_scene(path: String) -> Variant:
	var current: Node = h.tree.current_scene
	if current != null and is_instance_valid(current) and current.scene_file_path == path:
		await h.wait_frames(5)
		await h.wait_physics(5)
		return current
	var err: int = h.tree.change_scene_to_file(path)
	if err != OK:
		print("  (change_scene_to_file(%s) failed: %d)" % [path, err])
		return null
	var ok: bool = await h.wait_until(
		func() -> bool:
			var scene: Node = h.tree.current_scene
			return scene != null and scene.scene_file_path == path,
		600, "scene " + path)
	if not ok:
		return null
	await h.wait_frames(5)
	await h.wait_physics(5)
	return h.tree.current_scene


## Teleports Lumina into the StarGate ExitArea, waits for the real stage exit
## handler to switch scenes, and returns the new current scene.
func _enter_scene_gate(stage: Variant, expected_path: String) -> Variant:
	var gate: Node2D = stage.get_node("Objects/StarGate")
	var old_id: int = stage.get_instance_id()
	# Try a few standing spots around the gate:
	#  * (0,-5) is the ExitArea centre and works when no wall covers it;
	#  * the +y offsets test approaching from the south.
	var offsets := [Vector2(0, -5), Vector2(0, 10), Vector2(0, 8), Vector2(0, 12), Vector2(0, 6)]
	var ok := false
	for offset: Vector2 in offsets:
		await h.place_lumina(stage, gate.position + offset)
		await h.wait_physics(6)
		ok = await h.wait_until(
			func() -> bool:
				var scene: Node = h.tree.current_scene
				return scene != null and scene.get_instance_id() != old_id and scene.scene_file_path == expected_path,
			90, "north gate -> " + expected_path)
		if ok:
			break
	if not ok:
		var cur: Node = h.tree.current_scene
		print("  (gate transition to %s timed out; current=%s)" % [
			expected_path, cur.scene_file_path if cur != null else "<null>"])
		return null
	await h.wait_frames(6)
	await h.wait_physics(6)
	return h.tree.current_scene


func _cleanup_scene() -> void:
	var current: Node = h.tree.current_scene
	if current != null and is_instance_valid(current):
		current.queue_free()
		await h.wait_frames(4)
		h.tree.current_scene = null


# ======================= Stage 1 · swan_lake =======================

func _stage_swan() -> void:
	h.section("Online E2E · Stage 1 swan_lake (Flask local FMM → HMM)")
	var t0 := Time.get_ticks_msec()
	var stage: Variant = await _ensure_scene(STAGE1)
	if stage == null:
		h.check("swan_lake loads", false)
		return
	var panel: Node = stage.get_node("HUD/WordTilePanel")
	var lumina: Node = h.lumina_of(stage)

	# --- South shore: Lv.1 FMM spelling ---
	await h.place_lumina(stage, SWAN_SOUTH_RUNE)
	await h.send_key(KEY_E)
	var opened: bool = await h.wait_until(
		func() -> bool: return h.node_visible(stage, "HUD/WordTilePanel"), 180, "south WordTilePanel opens")
	h.check("Stage 1: E at the south rune opens WordTilePanel", opened)
	h.contains("Stage 1: south guide announces Lv.1 FMM",
		h.collect_text(panel), "FMM")
	var built: bool = await _fill_tiles("呼唤白色的天鹅", panel)
	h.check("Stage 1: word tiles spell 呼唤白色的天鹅", built)
	panel.call("_on_submit_pressed")
	var summoned: bool = await h.wait_until(
		func() -> bool: return stage.get("phase") == 1 and stage.get("in_motion") == false, 600, "swan moors")
	h.check("Stage 1: online FMM splits 白色|的|天鹅 and summons the swan", summoned)
	var south_result: String = str(panel.get("result_label").text)
	h.contains("Stage 1: FMM trace shows 天鹅 token", south_result, "天鹅")
	h.contains("Stage 1: FMM trace shows 切词 output", south_result, "切词")
	h.check("Stage 1: WordTilePanel closes after summoning", not h.node_visible(stage, "HUD/WordTilePanel"))

	# --- Board the swan and reach the island ---
	await h.place_lumina(stage, SWAN_SOUTH_RUNE)
	await h.send_key(KEY_E)
	var arrived: bool = await h.wait_until(
		func() -> bool: return stage.get("phase") == 2 and stage.get("in_motion") == false, 600, "swan crosses lake")
	h.check("Stage 1: E boards the swan and lands on the island", arrived)

	# --- Take the statistical core → north bank ---
	# 直接在实际登岛落脚点取核，避免传送进星核台碰撞体。
	await h.wait_physics(3)
	await h.send_key(KEY_E)
	await h.wait_frames(6)
	h.eq("Stage 1: E at the island core installs the HMM core (NORTH_BANK)", stage.get("phase"), 3)
	h.contains_any("Stage 1: north guide announces the Lv.2 statistical (HMM) core",
		h.collect_text(panel), ["HMM", "统计序列核"])

	# --- North bank: Lv.2 HMM + pinyin disambiguation ---
	await h.place_lumina(stage, SWAN_NORTH_RUNE)
	await h.send_key(KEY_E)
	await h.wait_until(func() -> bool: return h.node_visible(stage, "HUD/WordTilePanel"), 180, "north WordTilePanel opens")
	built = await _fill_tiles("给兰花jiao shui拉开石门把手", panel)
	h.check("Stage 1: word tiles spell 给兰花jiao shui拉开石门把手", built)
	panel.call("_on_submit_pressed")
	var completed: bool = await h.wait_until(
		func() -> bool: return stage.get("phase") == 4 and stage.get("in_motion") == false, 600, "north bank complete")
	h.check("Stage 1: online HMM resolves handle + water and opens the gate", completed)
	var north_result: String = str(panel.get("result_label").text)
	h.contains("Stage 1: HMM trace resolves jiao shui to 浇水", north_result, "浇水")
	h.contains("Stage 1: HMM trace carries the pinyin decision note", north_result, "拼音消歧")
	h.check("Stage 1: StarGate/GateOpened visible", h.node_visible(stage, "Objects/StarGate/GateOpened"))
	h.check("Stage 1: StarGate/GateClosed hidden", not h.node_visible(stage, "Objects/StarGate/GateClosed"))
	h.contains("Stage 1: result announces the opened gate", north_result, "石门已开启")
	h.eq("Stage 1: north bank state flags", [stage.get("handle_pulled"), stage.get("flowers_watered")], [true, true])
	var elapsed := Time.get_ticks_msec() - t0
	report["swan"] = {"elapsed_ms": elapsed, "south_result": south_result, "north_result": north_result}
	print("  stage 1 elapsed: %d ms" % elapsed)
	# Real north-gate transition (StarGate ExitArea → StageFlow.goto_next): swan_lake → alchemy_table.
	stage = await _enter_scene_gate(stage, STAGE2)
	h.check("Stage 1: north gate leads into alchemy_table", _scene_is(stage, STAGE2))


# ======================= Stage 2 · alchemy_table =======================

func _alchemy_pot_key(keycode: int) -> void:
	await h.place_lumina(ACTIVE_ALCHEMY_STAGE, ALCHEMY_POT)
	await h.wait_frames(3)
	await h.send_key(keycode)
	await h.wait_frames(8)


func _alchemy_order(text: String, expected_delivery: int, label: String) -> bool:
	var stage: Variant = ACTIVE_ALCHEMY_STAGE
	await h.place_lumina(stage, ALCHEMY_POT)
	await h.wait_frames(4)
	await h.send_key(KEY_E)
	var opened: bool = await h.wait_until(
		func() -> bool: return h.node_visible(stage, "HUD/LampPanel"), 180, label + ": lamp opens")
	if not opened:
		print("  (%s: LampPanel did not open)" % label)
		return false
	_submit_panel(stage, text)
	# 本地模型首载可能超过 15 秒。按实际耗时等待，后端已返回错误时提前失败。
	# --script 编译时自动加载项尚未就绪，运行时从实际客户端读取超时。
	var api: Variant = root.get_node("ApiClient")
	var deadline := Time.get_ticks_msec() + int((api.ALCHEMY_TIMEOUT + 5.0) * 1000)
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if stage.get("_submitting") or stage.get("_flight") != null:
			continue
		if stage.get("_delivery") != expected_delivery:
			print("  %s: %s" % [label, stage.get_node("HUD/LampPanel").feedback.text])
			return false
		if not h.node_visible(stage, "HUD/LampPanel"):
			return true
	return false


func _stage_alchemy() -> void:
	h.section("Online E2E · Stage 2 alchemy_table (Flask local fastembed; no LLM)")
	var t0 := Time.get_ticks_msec()
	var stage: Variant = await _ensure_scene(STAGE2)
	if stage == null:
		h.check("alchemy_table loads", false)
		return
	h.check("Stage 2: entered from stage 1's gate (current scene is alchemy_table)", _scene_is(stage, STAGE2))
	ACTIVE_ALCHEMY_STAGE = stage
	var lumina: Node = h.lumina_of(stage)

	# Base 1/2: cold. Warm the cauldron (R) then pour (E).
	h.check("Stage 2: order cold via 拿冰凉的蓝瓶子", await _alchemy_order("拿冰凉的蓝瓶子", 0, "base cold"))
	await _alchemy_pot_key(KEY_R)
	await _alchemy_pot_key(KEY_E)
	var base1: bool = await h.wait_until(
		func() -> bool: return (stage.get("_base_ingredients") as Array).size() == 1, 240, "base 1/2")
	h.check("Stage 2: cold poured → base 1/2", base1)

	# Base 2/2: heat. Cool the cauldron (Q) then pour (E).
	h.check("Stage 2: order heat via 拿炽热的火液", await _alchemy_order("拿炽热的火液", 1, "base heat"))
	await _alchemy_pot_key(KEY_Q)
	await _alchemy_pot_key(KEY_E)
	var base2: bool = await h.wait_until(
		func() -> bool: return (stage.get("_base_ingredients") as Array).size() == 2, 240, "base 2/2")
	h.check("Stage 2: heat poured → base 2/2", base2)
	h.contains("Stage 2: HUD goal switches to 封炉", str(stage.get_node("HUD/RecipeCard/Lines/Goal").text), "封炉")

	# Seal 1/4: cold as the first seal ingredient.
	h.check("Stage 2: order cold as first seal", await _alchemy_order("拿冰凉的蓝瓶子", 0, "seal cold"))
	await _alchemy_pot_key(KEY_R)
	await _alchemy_pot_key(KEY_E)
	var seal1: bool = await h.wait_until(
		func() -> bool: return stage.get("_seal_step") == 1 and stage.get("_first_seal") == 0, 240, "seal 1/4")
	h.check("Stage 2: first seal records COLD and advances", seal1)
	var recall: Label = stage.get_node("HUD/RecipeCard/Lines/Match")
	h.contains("Stage 2: next request starts at 55% memory", recall.text, "55%")

	# Seal 2/4: golden honey.
	h.check("Stage 2: order honey by taste alone", await _alchemy_order("要甜甜的那个瓶子", 3, "seal honey"))
	await _alchemy_pot_key(KEY_E)
	var seal2: bool = await h.wait_until(
		func() -> bool: return stage.get("_seal_step") == 2, 240, "seal 2/4")
	h.check("Stage 2: honey poured → seal 2/4", seal2)
	h.contains("Stage 2: second dose leaves 30% memory", recall.text, "30%")

	# Seal 3/4: stoke the fire (R).
	await _alchemy_pot_key(KEY_R)
	var seal3: bool = await h.wait_until(
		func() -> bool: return stage.get("_seal_step") == 3, 240, "seal 3/4")
	h.check("Stage 2: R stokes the fire → seal 3/4", seal3)
	h.contains("Stage 2: manual stoke leaves 17% before submitting", recall.text, "17%")

	# A fresh prompt still follows three seal actions, including the manual stoke.
	h.check("Stage 2: 拿最初的 at seal 3/4 brings shadow", await _alchemy_order("拿最初的", stage.SHADOW, "seal back-ref"))
	h.check("Stage 2: forgotten delivery is visible", recall.is_visible_in_tree())
	h.contains("Stage 2: HUD explains the memory lapse", recall.text, "遗忘")
	h.contains("Stage 2: first dose memory falls to 17%", h.collect_text(stage.get_node("HUD/RecipeCard")), "17%")
	await _alchemy_pot_key(KEY_ESCAPE)
	h.check("Stage 2: returning the bottle preserves the seal", stage._delivery == -1 and stage._seal_step == 3)
	h.check("Stage 2: reopening the lamp does not refresh memory",
		await _alchemy_order("拿最初那瓶", stage.SHADOW, "seal retry"))
	await _alchemy_pot_key(KEY_E)
	h.eq("Stage 2: pouring shadow summons a ghost", stage.cauldron.mishap, stage.Cauldron.Mishap.HAUNTED)
	await _alchemy_pot_key(KEY_E)
	h.check("Stage 2: clearing the ghost leaves the final dose unresolved",
		stage._can_order() and stage._seal_step == 3 and stage._first_seal == stage.COLD
		and not h.node_visible(stage, "Objects/Station/AttentionCore"))

	# Seal 4/4: a concrete description no longer relies on the forgotten reference.
	h.check("Stage 2: explicit description retrieves cold again",
		await _alchemy_order("拿冰凉的蓝瓶子", stage.COLD, "seal explicit cold"))
	await _alchemy_pot_key(KEY_R)
	await _alchemy_pot_key(KEY_E)
	var ready: bool = await h.wait_until(
		func() -> bool: return stage.call("_brew_ready") == true and h.node_visible(stage, "Objects/Station/AttentionCore"),
		300, "star core forms")
	h.check("Stage 2: the explicitly identified final dose forms the star core", ready)

	# Collect the core → gate opens.
	await _alchemy_pot_key(KEY_E)
	var cleared: bool = await h.wait_until(
		func() -> bool: return stage.get("_cleared") == true, 240, "core collected")
	h.check("Stage 2: E collects the core and clears the stage", cleared)
	h.check("Stage 2: StarGate/GateOpened visible", h.node_visible(stage, "Objects/StarGate/GateOpened"))
	h.contains("Stage 2: HUD goal says 星门开启", str(stage.get_node("HUD/RecipeCard/Lines/Goal").text), "星门开启")
	var elapsed := Time.get_ticks_msec() - t0
	report["alchemy"] = {"elapsed_ms": elapsed}
	print("  stage 2 elapsed: %d ms" % elapsed)
	ACTIVE_ALCHEMY_STAGE = null
	# Real north-gate transition: alchemy_table → ruin_shrine.
	await h.place_lumina(stage, stage.get_node("Objects/StarGate").position + Vector2(0, 36))
	Input.action_press("up")
	await h.wait_until(func() -> bool: return _scene_is(current_scene, STAGE3), 240, "walk out of alchemy")
	Input.action_release("up")
	await h.wait_physics(6)
	stage = current_scene
	h.check("Stage 2: north gate leads into ruin_shrine", _scene_is(stage, STAGE3))


# ======================= Stage 3 · ruin_shrine =======================

func _stage_ruin() -> void:
	h.section("Online E2E · Stage 3 ruin_shrine (real LLM: clarify + sort)")
	var t0 := Time.get_ticks_msec()
	var stage: Variant = await _ensure_scene(STAGE3)
	if stage == null:
		h.check("ruin_shrine loads", false)
		return
	h.check("Stage 3: entered from stage 2's gate (current scene is ruin_shrine)", _scene_is(stage, STAGE3))
	var panel: Node = stage.get_node("HUD/LampPanel")
	await h.place_lumina(stage, RUIN_RUNE)
	await h.send_key(KEY_E)
	await h.wait_until(func() -> bool: return h.node_visible(stage, "HUD/LampPanel"), 120, "ruin lamp")

	# Online clarify: contradictory positions still need clarification.
	var t_clarify := Time.get_ticks_msec()
	_submit_panel(stage, RUIN_CLARIFY)
	var clarify_done: bool = await h.wait_until(
		func() -> bool:
			var feedback: Label = panel.get("feedback")
			return feedback.visible and not str(feedback.text).is_empty() and stage.get("submission_pending") == false,
		600, "online clarify answer")
	var clarify_ms := Time.get_ticks_msec() - t_clarify
	h.check("Stage 3: online clarify answer arrives", clarify_done)
	h.contains("Stage 3: clarify panel title says 在线模型", str(panel.get("title").text), "在线模型")
	h.check("Stage 3: clarify keeps the gate closed", stage.get("gate_open") == false)
	var clarify_text: String = str(panel.get("feedback").text)
	h.contains_any("Stage 3: clarify asks about colour order / size", clarify_text, ["颜色", "顺序", "蓝", "左", "右", "冲突", "矛盾"])
	h.check("Stage 3: clarify leaves the altar empty", stage.get("altar_order").is_empty())
	print("  stage 3 clarify: %d ms — %s" % [clarify_ms, clarify_text.left(60)])

	# Online sort: a rewritten correct instruction must open the gate.
	var t_sort := Time.get_ticks_msec()
	_submit_panel(stage, RUIN_CORRECT)
	var gate_open: bool = await h.wait_until(
		func() -> bool: return stage.get("gate_open") == true and not h.node_visible(stage, "HUD/LampPanel"),
		720, "online sort opens the gate")
	var sort_ms := Time.get_ticks_msec() - t_sort
	h.check("Stage 3: online LPU sort opens the gate", gate_open)
	h.eq("Stage 3: hidden sorting matches the stele rule", stage.get("altar_order"), RUIN_ORDER)
	h.check("Stage 3: StarGate/GateOpened visible", h.node_visible(stage, "Objects/StarGate/GateOpened"))
	h.contains("Stage 3: sort panel title says 在线模型", str(panel.get("title").text), "在线模型")
	print("  stage 3 sort: %d ms" % sort_ms)
	report["ruin"] = {
		"clarify_ms": clarify_ms, "sort_ms": sort_ms,
		"clarify_feedback": clarify_text,
	}
	# Real north-gate transition: ruin_shrine → flower_garden. Stage 4 itself is
	# covered offline (test_scene_chain.gd); here we only prove the gate wiring.
	stage = await _enter_scene_gate(stage, STAGE4)
	h.check("Stage 3: north gate leads into flower_garden", _scene_is(stage, STAGE4))


# ======================= Stage 5 · context_archive =======================

func _stage_archive() -> void:
	h.section("Online E2E · Stage 5 context_archive (real LLM: same incantation, 6 → 1)")
	var t0 := Time.get_ticks_msec()
	var stage: Variant = await _ensure_scene(STAGE5)
	if stage == null:
		h.check("context_archive loads", false)
		return
	var hooks: Node = root.get_node_or_null("DebugHooks")
	h.check("Stage 5: DebugHooks.backend_disabled is false (online path)",
		hooks != null and hooks.is_backend_disabled() == false)
	if hooks != null:
		hooks.fast_animations = true
	await h.wait_frames(3)
	var debug_state: Dictionary = stage.call("get_debug_state") if stage.has_method("get_debug_state") else {}
	h.check("Stage 5: DebugHooks.fast_animations reaches the stage", debug_state.get("fast_animations") == true)
	h.check("Stage 5: DebugHooks.backend_disabled is false inside the stage", debug_state.get("backend_disabled") == false)
	for key: String in ["graph", "sensor"]:
		var picked: bool = stage.call("pickup_page", key)
		var mounted: bool = stage.call("mount_carried") if picked else false
		h.check("Stage 5: mount %s" % key, picked and mounted)
	h.eq("Stage 5: mounted is graph+sensor", stage.get("mounted"), ["graph", "sensor"])

	# Round 1 — 极寒冰封 needs 6.
	var t1 := Time.get_ticks_msec()
	await stage.submit_instruction(INCANT)
	var round1_ms := Time.get_ticks_msec() - t1
	h.eq("Stage 5: round 1 branch == online_ok", stage.get("last_branch"), "online_ok")
	h.eq("Stage 5: round 1 charged 6", stage.get("last_charged_level"), 6)
	h.eq("Stage 5: round 1 phase == 1", stage.get("phase"), 1)
	h.check("Stage 5: round 1 keeps gate closed", stage.get("gate_open") == false)
	var r1_level: int = int(stage.get("last_charged_level"))
	h.contains("Stage 5: round 1 title says 在线模型",
		str(stage.get("last_result").get("title", "")), "在线模型")
	h.contains("Stage 5: round 1 feedback says 在线模型", str(stage.get("last_feedback")), "在线模型")
	h.contains("Stage 5: round 1 feedback mentions 6", str(stage.get("last_feedback")), "6")
	var f1: String = str(stage.get("last_feedback"))

	# Round 2 — 炉壁暗裂 needs 1, same incantation.
	var t2 := Time.get_ticks_msec()
	await stage.submit_instruction(INCANT)
	var round2_ms := Time.get_ticks_msec() - t2
	h.eq("Stage 5: round 2 branch == online_ok", stage.get("last_branch"), "online_ok")
	h.eq("Stage 5: round 2 charged 1 (same words, different reading)", stage.get("last_charged_level"), 1)
	var r2_level: int = int(stage.get("last_charged_level"))
	h.eq("Stage 5: round 2 phase == 2", stage.get("phase"), 2)
	h.check("Stage 5: round 2 opens the gate", stage.get("gate_open") == true)
	h.check("Stage 5: StarGate/GateOpened visible", h.node_visible(stage, "Objects/StarGate/GateOpened"))
	h.contains("Stage 5: round 2 title says 在线模型",
		str(stage.get("last_result").get("title", "")), "在线模型")
	h.contains("Stage 5: round 2 feedback mentions 1", str(stage.get("last_feedback")), "1")
	h.contains_any("Stage 5: round 2 feedback points to the north gate", str(stage.get("last_feedback")), ["星门", "庆典"])
	var f2: String = str(stage.get("last_feedback"))
	var elapsed := Time.get_ticks_msec() - t0
	print("  stage 5 round1=%d ms, round2=%d ms" % [round1_ms, round2_ms])
	report["archive"] = {
		"round1_ms": round1_ms, "round2_ms": round2_ms, "elapsed_ms": elapsed,
		"levels": [r1_level, r2_level], "round1_feedback": f1, "round2_feedback": f2,
	}
	# Real north-gate transition: context_archive → starlight_festival.
	stage = await _enter_scene_gate(stage, STAGE6)
	h.check("Stage 5: north gate leads into starlight_festival", _scene_is(stage, STAGE6))
	if hooks != null:
		hooks.reset()
		await h.wait_frames(2)
		h.check("Stage 5: DebugHooks reset after the archive run",
			hooks.fast_animations == false and hooks.backend_disabled == false)


# ======================= Stage 6 · starlight_festival =======================

func _run_festival_traced(stage: Variant, instruction: String) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	stage.call("_on_instruction_submitted", instruction)
	var trace: Array = []
	var last_status := ""
	var completed := false
	for i in 7200:
		await process_frame
		var status := str(stage.get_node("HUD/Status/Label").text)
		if status != last_status:
			last_status = status
			if not status.is_empty():
				trace.append({"at_ms": Time.get_ticks_msec() - t0, "status": status})
		if stage.get("festival").opened and stage.get("busy") == false:
			var restart: Button = stage.get_node_or_null("HUD/Finale/Contents/Restart")
			if restart != null and not restart.disabled and h.node_visible(stage, "HUD/Finale"):
				completed = true
				break
	return {
		"completed": completed,
		"elapsed_ms": Time.get_ticks_msec() - t0,
		"trace": trace,
	}


func _stage_festival() -> void:
	h.section("Online E2E · Stage 6 starlight_festival (real ReAct: one full formal commission)")
	var tb: Node = _tb()
	# NOTE: do not reset TaskBook here. When stage 5's north gate just loaded
	# STAGE6, its `_ready` already called begin_stage("starlight_festival");
	# resetting afterwards would clear that registration and fall back to "misc".
	# (The real restart path calls TaskBook.reset() inside _restart.)
	var stage: Variant = await _ensure_scene(STAGE6)
	if stage == null:
		h.check("starlight_festival loads", false)
		return
	h.eq("Stage 6: RUN_LIMIT == 18", int(_script_const(stage, "RUN_LIMIT", -1)), 18)

	var run: Dictionary = await _run_festival_traced(stage, FORMAL)
	var elapsed: int = int(run["elapsed_ms"])
	var trace: Array = run["trace"]
	print("  stage 6 online ReAct elapsed: %d ms, %d status transitions" % [elapsed, trace.size()])
	for entry: Dictionary in trace:
		print("    [%6d ms] %s" % [entry["at_ms"], entry["status"]])
	h.check("Stage 6: online ReAct commission completes", run["completed"] == true)
	h.check("Stage 6: online path was actually used (no offline fallback)",
		_trace_contains(trace, "在线灯灵") and not _trace_contains(trace, "本地灯灵接过委托"))
	h.check("Stage 6: ReAct trace reads the notice board", _trace_contains(trace, "读公告板"))
	h.check("Stage 6: ReAct trace reads the tool manual", _trace_contains(trace, "查机关手册"))
	h.check("Stage 6: ReAct trace sweeps leaves", _trace_contains(trace, "清扫落叶"))
	h.check("Stage 6: ReAct trace rings the bell", _trace_contains(trace, "敲星钟"))
	h.check("Stage 6: online ReAct finishes within the 45s budget", elapsed < 45000, "elapsed=%d ms" % elapsed)
	h.check("Stage 6: festival.opened == true", stage.get("festival").opened == true)
	h.check("Stage 6: Finale visible", h.node_visible(stage, "HUD/Finale"))
	h.eq("Stage 6: Finale title becomes The Agent Game",
		str(stage.get_node("HUD/Finale/Contents/NewTitle").text), "The Agent Game")
	var rules: Variant = stage.get("festival")
	var snap: Dictionary = rules.snapshot()
	var rule_consts: Dictionary = rules.get_script().get_script_constant_map()
	var rule_slots: Array = rule_consts["SLOTS"]
	var rule_codes: Dictionary = rule_consts["COLOR_CODES"]
	var notice: Dictionary = rules.notice
	var expected_lights := {}
	for idx in rule_slots.size():
		var slot: String = rule_slots[idx]
		expected_lights[slot] = rule_codes[notice["colors"][idx]]
	h.eq("Stage 6: online lights match the sealed notice", snap.get("lights"), expected_lights)
	h.eq("Stage 6: online flower matches the sealed notice", snap.get("flower"), notice["flower"])
	h.check("Stage 6: damp wick was found and dried", snap.get("damp_found") == true and snap.get("dried") == true)
	if tb != null:
		var clues: Array = []
		for stage_id: String in tb.get_stage_ids():
			for clue: Dictionary in tb.get_clues(stage_id):
				clues.append(clue.get("id"))
		h.check("Stage 6: TaskBook archived hall notice", "festival_notice" in clues)
		h.check("Stage 6: TaskBook archived hall manual", "festival_manual" in clues)
		h.eq("Stage 6: TaskBook registered the festival stage", tb.get_current_stage_id(), "starlight_festival")
	report["festival"] = {
		"elapsed_ms": elapsed,
		"trace": trace,
		"lights": snap.get("lights"),
		"flower": snap.get("flower"),
		"clues": ["festival_notice", "festival_manual"] if tb != null else [],
	}
	# Restart button → swan_lake (same wiring as offline chain, now with a real backend run).
	var restart_btn: Button = stage.get_node("HUD/Finale/Contents/Restart")
	var festival_id: int = stage.get_instance_id()
	restart_btn.pressed.emit()
	var restarted: bool = await h.wait_until(
		func() -> bool:
			var scene: Node = h.tree.current_scene
			return scene != null and scene.get_instance_id() != festival_id and scene.scene_file_path == STAGE1,
		600, "restart -> swan_lake")
	h.check("Stage 6: Restart leads back to swan_lake", restarted)
	if tb != null:
		h.eq("Stage 6: TaskBook resets when restarting", tb.get_stage_ids(), ["swan_lake"])


func _scene_is(stage: Variant, expected_path: String) -> bool:
	return stage != null and is_instance_valid(stage) and stage.scene_file_path == expected_path


func _trace_contains(trace: Array, needle: String) -> bool:
	for entry: Dictionary in trace:
		if str(entry.get("status", "")).contains(needle):
			return true
	return false
