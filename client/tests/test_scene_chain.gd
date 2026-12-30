extends RefCounted

## Continuous offline playthrough across real scene transitions:
##   ruin_shrine → flower_garden → context_archive → starlight_festival
##   → Restart → swan_lake
##
## Stages 1–2 need the local Python backend (FMM/HMM + fastembed), so their
## full playthrough lives in `online_e2e.gd` (run with Flask). This chain proves
## the north-gate exit wiring, `change_scene_to_file` transitions, TaskBook
## cross-stage archiving and the finale Restart reset without any backend.
##
## P1-7: stage 5's offline switches (old `backend_enabled`/`fast_mode`) are now
## driven through the shared `DebugHooks` autoload; submits go through real
## Enter key events on the focused LampPanel input.

const STAGE1 := "res://scenes/stages/swan_lake/swan_lake.tscn"
const STAGE2 := "res://scenes/stages/alchemy_table/alchemy_table.tscn"
const STAGE3 := "res://scenes/stages/ruin_shrine/ruin_stage.tscn"
const STAGE4 := "res://scenes/stages/flower_garden/flower_garden.tscn"
const STAGE5 := "res://scenes/stages/context_archive/context_archive.tscn"
const STAGE6 := "res://scenes/stages/starlight_festival/starlight_festival.tscn"

const RUIN_RUNE := Vector2(176, 150)
const RUIN_STELE := Vector2(56, 125)
const GARDEN_RUNE := Vector2(240, 232)
const GARDEN_STELE := Vector2(104, 150)
const FORMAL := "按正式委托筹办星灯节"
const INCANT := "能充多少充多少"
const RUIN_CORRECT := "先红、再蓝、最后绿。同色从小到大。"
const GARDEN_SOLVE := "给外圈枯萎的药草浇水，给含苞的药草施肥，拔除杂草"


func run(h, _runner: SceneTree) -> void:
	h.section("Scene chain · 3→4→5→6→Restart→1 (real scene transitions, offline)")
	var tb: Node = h.tree.root.get_node_or_null("TaskBook")
	if tb != null:
		tb.reset()
	var hooks: Node = h.tree.root.get_node_or_null("DebugHooks")
	h.check("chain: DebugHooks autoload available", hooks != null)
	if hooks != null:
		hooks.reset()
	await h.wait_frames(2)

	# Exercise physics from below the door, not by teleporting into its trigger.
	await _alchemy_door(h)
	if tb != null:
		tb.reset()

	# ---- Stage 3: ruin_shrine ----
	var stage: Variant = await _goto(h, STAGE3)
	if stage == null:
		h.check("chain: ruin_shrine becomes current scene", false)
		return
	h.pass_("chain: ruin_shrine becomes current scene")
	# Read the stele so TaskBook archives a clue before crossing the gate.
	await h.place_lumina(stage, RUIN_STELE)
	await h.send_key(KEY_SPACE)
	await h.wait_until(func() -> bool: return h.node_visible(stage, "HUD/SteleMessage"), 120, "ruin stele opens")
	await h.send_key(KEY_ESCAPE)
	await h.wait_until(func() -> bool: return not h.node_visible(stage, "HUD/SteleMessage"), 120, "ruin stele closes")
	await h.place_lumina(stage, RUIN_RUNE)
	await h.send_key(KEY_E)
	await h.wait_until(func() -> bool: return h.node_visible(stage, "HUD/LampPanel"), 120, "ruin lamp")
	await _submit_lamp(h, stage, RUIN_CORRECT)
	var ruin_ok: bool = await h.wait_until(
		func() -> bool: return stage.get("gate_open") == true and not h.node_visible(stage, "HUD/LampPanel") \
			and stage.get("altar_order") == ["R1", "R3", "B1", "B2", "G2", "G3"],
		600, "ruin gate opens")
	h.check("chain: ruin_shrine solved, gate open", ruin_ok)
	stage = await _enter_gate(h, stage)
	h.check("chain: walking into the north gate loads flower_garden", _is_scene(stage, STAGE4))

	# ---- Stage 4: flower_garden ----
	if not _is_scene(stage, STAGE4):
		await _finish(h)
		return
	h.pass_("chain: flower_garden is the current scene")
	# Approach the north door from inside the field so the south arch cannot
	# mask a missing blocker on the unsolved star gate.
	var garden_gate: Node2D = stage.get_node("Objects/StarGate")
	await h.place_lumina(stage, garden_gate.position + Vector2(0, 36))
	Input.action_press("up")
	await h.wait_physics(32)
	Input.action_release("up")
	if not h.check("chain: unsolved garden prevents early exit", _is_scene(h.tree.current_scene, STAGE4)):
		await _finish(h)
		return
	h.check("chain: closed garden gate stops Lumina before its threshold",
		stage.lumina.position.y > garden_gate.position.y + 8)
	await h.place_lumina(stage, GARDEN_STELE)
	await h.send_key(KEY_SPACE)
	await h.wait_until(func() -> bool: return h.node_visible(stage, "HUD/StelePanel"), 120, "garden stele opens")
	await h.send_key(KEY_ESCAPE)
	await h.wait_until(func() -> bool: return not h.node_visible(stage, "HUD/StelePanel"), 120, "garden stele closes")
	await h.place_lumina(stage, GARDEN_RUNE)
	await h.send_key(KEY_E)
	await h.wait_until(func() -> bool: return h.node_visible(stage, "HUD/LampPanel"), 120, "garden lamp")
	await _submit_lamp(h, stage, GARDEN_SOLVE)
	var garden_ok: bool = await h.wait_until(
		func() -> bool: return stage.get("stage_cleared") == true and stage.get("applying") == false,
		1800, "garden cleared")
	h.check("chain: flower_garden solved", garden_ok)
	await h.send_key(KEY_ESCAPE)
	await h.wait_until(func() -> bool: return not h.node_visible(stage, "HUD/LampPanel"), 180, "garden lamp close")
	# Stay on the rune after casting and walk the entire route through both openings.
	Input.action_press("up")
	var garden_crossed: bool = await h.wait_until(
		func() -> bool: return _is_scene(h.tree.current_scene, STAGE5),
		300, "walk from garden rune through the vine arch and north star gate")
	Input.action_release("up")
	h.check("chain: walking through the garden from the rune loads context_archive", garden_crossed)
	await h.wait_physics(6)
	stage = h.tree.current_scene

	# ---- Stage 5: context_archive ----
	if not _is_scene(stage, STAGE5):
		await _finish(h)
		return
	h.pass_("chain: context_archive is the current scene")
	if tb != null:
		h.eq("chain: TaskBook carries clues from earlier stages",
			["ruin_shrine", "flower_garden", "context_archive"], tb.get_stage_ids())
		h.check("chain: earlier stage clues are still readable",
			not tb.get_clues("ruin_shrine").is_empty() and not tb.get_clues("flower_garden").is_empty())
	# Stage 5 offline switches now live on the shared DebugHooks autoload.
	if hooks != null:
		hooks.backend_disabled = true
		hooks.fast_animations = true
	await h.wait_frames(3)
	var stage5_state: Dictionary = stage.call("get_debug_state") if stage.has_method("get_debug_state") else {}
	h.check("chain: context_archive reads DebugHooks.backend_disabled (offline path)",
		stage5_state.get("backend_disabled") == true)
	h.check("chain: context_archive reads DebugHooks.fast_animations",
		stage5_state.get("fast_animations") == true)
	h.check("chain: DebugHooks.fast_animations enabled for the offline archive run",
		hooks != null and hooks.fast_animations == true)
	var archive_gate: Node2D = stage.get_node("Objects/StarGate")
	var passage: Sprite2D = archive_gate.get_node("GateOpened/Passage")
	await h.place_lumina(stage, stage.ArchiveMemory.RUNE)
	for key: String in ["graph", "sensor"]:
		var picked: bool = stage.call("pickup_page", key)
		var mounted: bool = stage.call("mount_carried") if picked else false
		h.check("chain: mount %s" % key, picked and mounted)
	await stage.submit_instruction(INCANT)
	h.eq("chain: archive round 1 advances to phase 1", stage.get("phase"), 1)
	await _walk_archive_gate(h, stage)
	if not h.check("chain: one calibration cannot exit the archive", _is_scene(h.tree.current_scene, STAGE5)):
		await _finish(h)
		return
	h.check("chain: closed archive gate blocks Lumina and hides the passage",
		stage.lumina.position.y > archive_gate.position.y + 8 and not passage.is_visible_in_tree())
	await h.place_lumina(stage, stage.ArchiveMemory.RUNE)
	await stage.submit_instruction(INCANT)
	h.check("chain: archive round 2 opens the gate", stage.get("gate_open") == true and stage.get("phase") == 2)
	h.eq("chain: archive round 2 charged 1", stage.get("last_charged_level"), 1)
	# Direct submission never opens the lamp. Esc here would pause the game.
	h.check("chain: archive exit is unobstructed after direct submission",
		not h.node_visible(stage, "HUD/LampPanel") and not h.node_visible(stage, "HUD/PagePanel") and not h.tree.paused)
	h.check("chain: open archive gate shows the passage", passage.is_visible_in_tree() and passage.texture != null)
	await _walk_archive_gate(h, stage)
	stage = h.tree.current_scene
	h.check("chain: walking around the furnace and through the gate loads starlight_festival", _is_scene(stage, STAGE6))
	if hooks != null:
		hooks.reset()
		await h.wait_frames(2)

	# ---- Stage 6: starlight_festival ----
	if not _is_scene(stage, STAGE6):
		await _finish(h)
		return
	h.pass_("chain: starlight_festival is the current scene")
	if tb != null:
		h.eq("chain: all four offline stages archived in order",
			["ruin_shrine", "flower_garden", "context_archive", "starlight_festival"], tb.get_stage_ids())
	await stage._on_instruction_submitted(FORMAL)
	var finale_ready: bool = await h.wait_until(
		func() -> bool:
			var restart: Button = stage.get_node_or_null("HUD/Finale/Contents/Restart")
			return stage.get("festival").opened == true and stage.get("busy") == false \
				and h.node_visible(stage, "HUD/Finale") and restart != null and not restart.disabled,
		3600, "festival finale ready")
	h.check("chain: festival formal commission opens and reveals finale", finale_ready)
	h.eq("chain: finale title becomes The Agent Game",
		str(stage.get_node("HUD/Finale/Contents/NewTitle").text), "The Agent Game")
	if tb != null:
		h.check("chain: TaskBook archived the sealed notice along the way",
			_clue_exists(tb, "festival_notice"))

	# ---- Restart button → swan_lake ----
	var restart_btn: Button = stage.get_node("HUD/Finale/Contents/Restart")
	var festival_id: int = stage.get_instance_id()
	restart_btn.pressed.emit()
	var restarted: bool = await h.wait_until(
		func() -> bool:
			var current: Node = h.tree.current_scene
			return current != null and current.get_instance_id() != festival_id \
				and current.scene_file_path == STAGE1,
		600, "restart loads swan_lake")
	h.check("chain: Restart button loads swan_lake", restarted)
	stage = h.tree.current_scene
	if restarted and stage != null:
		await h.wait_frames(6)
		await h.wait_physics(4)
		if tb != null:
			h.eq("chain: TaskBook resets on restart", tb.get_stage_ids(), ["swan_lake"])
			h.check("chain: no stale clues after restart", tb.get_clues().is_empty())
			h.eq("chain: swan_lake registers its stage", tb.get_current_stage_id(), "swan_lake")
	h.check("chain: swan_lake starts fresh (phase SHORE, gate closed)",
		int(stage.get("phase")) == 0 and not h.node_visible(stage, "Objects/StarGate/GateOpened"))
	h.contains("chain: swan_lake opens with Lv.1 FMM hint",
		h.collect_text(stage.get_node("HUD/WordTilePanel")), "FMM")
	if hooks != null:
		h.check("chain: DebugHooks switches are reset before finishing",
			hooks.fast_animations == false and hooks.backend_disabled == false)
	await _finish(h)


## Follow the same path from the rune before and after unlocking the archive.
func _walk_archive_gate(h, stage: Node) -> void:
	var player: Node2D = h.lumina_of(stage)
	Input.action_press("left")
	await h.wait_until(func() -> bool: return player.position.x <= 186, 90, "between lamp and furnace")
	Input.action_release("left")
	Input.action_press("up")
	await h.wait_until(func() -> bool: return player.position.y <= 78, 150, "behind furnace")
	Input.action_release("up")
	Input.action_press("right")
	var reached: bool = await h.wait_until(func() -> bool: return player.position.x >= 240, 90, "archive doorway")
	Input.action_release("right")
	h.check("chain: walk from the rune to the archive doorway", reached and player.position.y <= 78)
	Input.action_press("up")
	await h.wait_physics(30)
	Input.action_release("up")


func _alchemy_door(h) -> void:
	var room: Variant = await _goto(h, STAGE2)
	if not _is_scene(room, STAGE2):
		h.check("alchemy room loads before testing its door", false)
		return
	h.check("the recipe book is within reach on entry, without opening a modal",
		room.recipe.overlaps_body(room.lumina) and not room.stele.visible and not room.lamp.visible)
	h.contains("the entry message explains the purpose of the core", room.status.text, "星门")
	h.contains("the entry objective names the core", room.goal.text, "星核")
	await h.send_key(KEY_SPACE)
	h.check("alchemy book opens on request", room.stele.visible)
	var intro: String = room.stele.body_label.text
	h.contains("book explains what to brew", intro, "星核")
	h.contains("book explains what the core unlocks", intro, "星门")
	h.contains("book introduces the spirit", intro, "灯灵")
	h.contains_any("book introduces heat control", intro, ["炉温", "炉火", "火候"])
	await h.send_key(KEY_SPACE)
	await h.wait_until(func() -> bool: return not room.stele.visible, 60, "alchemy book closes")

	var gate: Node2D = room.get_node("Objects/StarGate")
	await h.place_lumina(room, gate.position + Vector2(0, 36))
	Input.action_press("up")
	await h.wait_physics(30)
	Input.action_release("up")
	if not _is_scene(h.tree.current_scene, STAGE2):
		h.check("closed alchemy gate prevents early exit", false)
		return
	h.check("closed alchemy gate blocks the player", room.lumina.position.y > gate.position.y + 8)
	var passage: Sprite2D = gate.get_node("GateOpened/Passage")
	h.check("portal is hidden while the gate is closed", not passage.is_visible_in_tree())

	# Use a local delivery in place of the embedding request. Exercise the actual
	# heat controls, prompts, station area and the rear pickup with key events.
	await h.place_lumina(room, Vector2(240, 160))
	var cue: Label = room.action.get_node("Label")
	room._send_spirit(room.COLD)
	room._refresh_prompt()
	h.eq("both heat controls stay equally visible", room.gauge.get_node("Cool").modulate.a,
		room.gauge.get_node("Stoke").modulate.a)
	await h.send_key(KEY_R)
	h.contains("heat gauge reports the player's fire setting", room.reading.text, "旺火")
	await h.wait_until(func() -> bool: return room._flight == null, 150, "blue bottle returned")
	h.contains("ready bottle prompts for mixing", cue.text, "入锅")
	await h.send_key(KEY_E)
	h.contains("base progress records the first dose", room.goal.text, "基底 1/2")
	h.check("base progress leaves the missing dose to the player",
		not room.goal.text.contains("红瓶") and not room.status.text.contains("红瓶"))
	room._mix(room.HEAT)
	await h.place_lumina(room, room.recipe.global_position + Vector2(0, 12))
	await h.send_key(KEY_SPACE)
	h.contains("seal recipe uses the name on the shelf", room.stele.body_label.text, "醴饧")
	await h.send_key(KEY_SPACE)
	await h.wait_until(func() -> bool: return not room.stele.visible, 60, "seal recipe closes")
	await h.place_lumina(room, Vector2(240, 160))
	room._control_heat(false)
	room._mix(room.HEAT)
	room._refresh_prompt()
	h.contains("seal progress records the first dose", room.goal.text, "封炉 1/4")
	h.check("the shelf has no solution pointer", not h.node_visible(room, "HUD/Pointers"))
	var prompt: String = room.goal.text + room.status.text + cue.text
	await h.send_key(KEY_E)
	if h.check("lamp opens after the first seal dose", room.lamp.visible):
		prompt += room.lamp.instruction.placeholder_text + room.lamp.feedback.text
		for answer: String in ["金黄", "蜂蜜", "醴饧", "例如"]:
			h.check("seal HUD and lamp avoid giving away " + answer, not prompt.contains(answer))
		await h.send_key(KEY_ESCAPE)
		await h.wait_until(func() -> bool: return not room.lamp.visible, 60, "seal lamp closes")
	room._mix(room.HONEY)
	room._refresh_prompt()
	h.contains("seal progress records the second dose", room.goal.text, "封炉 2/4")
	await h.send_key(KEY_R)
	h.contains("stoking the fire advances sealing", room.goal.text, "封炉 3/4")
	h.check("recall remains a puzzle", not room.status.text.contains("红瓶") and not room.goal.text.contains("红瓶"))
	# A new request must include both the selected first dose and the manual stoke.
	var api: Node = h.tree.root.get_node("ApiClient")
	api.alive = true
	api.scripted = {"拿最初的": {
		"actions": ["shadow"], "forgotten_steps": [0.0], "first_weights": [0.166],
		"seal_weights": [1.0, 0.55, 0.303, 0.166],
	}}
	api.calls.clear()
	await h.send_key(KEY_E)
	room.lamp.instruction.text = "拿最初的"
	await h.send_key(KEY_ENTER)
	await h.wait_physics(100)
	if h.check("fresh recall request reached backend", api.calls.size() == 1):
		h.eq("remember the seal dose, not the base", api.calls[0].extra.first_potion, "heat")
		h.eq("manual stoke counts towards decay", api.calls[0].extra.get("first_potion_distance"), 3)
	h.contains("show the faded memory", room.match_info.text, "17%")
	h.contains("explain the wrong delivery", room.match_info.text, "遗忘")
	await h.send_key(KEY_E)
	await h.send_key(KEY_E)
	h.check("a forgotten delivery cannot grant the core", room._can_order() and room._seal_step == 3
		and not room._ghost_helped and not room.core.visible)
	api.alive = false
	api.scripted = {}
	api.calls.clear()
	await h.send_key(KEY_Q)
	room._mix(room.HEAT)
	await h.wait_physics(35)
	await h.place_lumina(room, Vector2(235, 101))
	h.check("rear pickup reaches beyond the usual station", room.pickup.overlaps_body(room.lumina)
		and not room.station.overlaps_body(room.lumina))
	h.check("core is visible above the cauldron", room.core.is_visible_in_tree())
	h.contains("behind the cauldron, show the pickup action", cue.text, "收取星核")
	await h.send_key(KEY_E)
	await h.wait_physics(4)
	h.check("rear pickup consumes the core and opens the gate", room._cleared and not room.core.visible)
	h.check("opening shows the star passage over the wall", passage.is_visible_in_tree() and passage.texture != null)
	Input.action_press("up")
	var crossed: bool = await h.wait_until(
		func() -> bool: return _is_scene(h.tree.current_scene, STAGE3),
		90, "walk through the opened alchemy door")
	Input.action_release("up")
	h.check("walk from the alchemy room into the crystal ruins after taking the core", crossed)


func _goto(h, path: String) -> Variant:
	var err: int = h.tree.change_scene_to_file(path)
	if err != OK:
		print("  (change_scene_to_file(%s) failed: %d)" % [path, err])
		return null
	var ok: bool = await h.wait_until(
		func() -> bool: return h.tree.current_scene != null and h.tree.current_scene.scene_file_path == path,
		600, "scene " + path)
	if not ok:
		return null
	await h.wait_frames(5)
	await h.wait_physics(5)
	return h.tree.current_scene


func _is_scene(stage: Variant, path: String) -> bool:
	return stage != null and is_instance_valid(stage) and stage.scene_file_path == path


## Teleports Lumina into the StarGate ExitArea (StarGate local (0,-5), 34×16) and
## waits for the stage's exit signal to change the scene.
func _enter_gate(h, stage: Variant) -> Variant:
	var gate: Node2D = stage.get_node("Objects/StarGate")
	var old_id: int = stage.get_instance_id()
	await h.place_lumina(stage, gate.position + Vector2(0, -5))
	await h.wait_physics(6)
	var changed: bool = await h.wait_until(
		func() -> bool:
			var current: Node = h.tree.current_scene
			return current != null and current.get_instance_id() != old_id,
		600, "north gate transitions to next scene")
	if not changed:
		print("  (gate transition timed out; current_scene=%s)" % (
			h.tree.current_scene.scene_file_path if h.tree.current_scene != null else "<null>"))
		return null
	await h.wait_frames(6)
	await h.wait_physics(6)
	return h.tree.current_scene


## Fills the LampPanel field and submits with a real Enter key event on the
## focused instruction TextEdit (same path a player uses), rather than calling
## `_on_submit_pressed()` directly.
func _submit_lamp(h, stage: Variant, text: String, panel_path: String = "HUD/LampPanel") -> void:
	var panel: Node = stage.get_node(panel_path)
	var editor: TextEdit = panel.get("instruction")
	editor.text = text
	await h.wait_frames(2)
	if not editor.has_focus():
		editor.grab_focus()
		await h.wait_frames(2)
	await h.send_key(KEY_ENTER)
	await h.wait_frames(2)


func _clue_exists(tb: Node, clue_id: String) -> bool:
	for stage_id: String in tb.get_stage_ids():
		for clue: Dictionary in tb.get_clues(stage_id):
			if clue.get("id") == clue_id:
				return true
	return false


func _finish(h) -> void:
	var current: Node = h.tree.current_scene
	if current != null and is_instance_valid(current):
		current.queue_free()
		await h.wait_frames(3)
		h.tree.current_scene = null
	var hooks: Node = h.tree.root.get_node_or_null("DebugHooks")
	if hooks != null:
		hooks.reset()
	var tb: Node = h.tree.root.get_node_or_null("TaskBook")
	if tb != null:
		tb.reset()
	h.tree.paused = false
