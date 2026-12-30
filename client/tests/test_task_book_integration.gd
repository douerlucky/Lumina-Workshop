extends RefCounted

## TaskBook (魔女手账) integration checks: data API, F/ESC/modal/input-swallow
## behaviour on real stage scenes, and clue archiving in stages 1–4.
## The TaskBook owner keeps their own unit script in `test_task_book.gd`; this
## module is the in-game acceptance layer that the owner does not edit.
##
## P1-7: stale PENDING branches were replaced by hard checks; modal assertions
## rely on `modal_ui` membership added by `TaskBook.register_modal`; player
## movement assertions use the P1 reason locks (`task_book` / `stage`).

const STAGE1 := "res://scenes/stages/swan_lake/swan_lake.tscn"
const STAGE2 := "res://scenes/stages/alchemy_table/alchemy_table.tscn"
const STAGE3 := "res://scenes/stages/ruin_shrine/ruin_stage.tscn"
const STAGE4 := "res://scenes/stages/flower_garden/flower_garden.tscn"

const SWAN_STELE_POS := Vector2(164, 249)
const ALCHEMY_RECIPE_POS := Vector2(142, 152)
const ALCHEMY_POT_POS := Vector2(240, 148)
const RUIN_STELE_POS := Vector2(56, 125)
const RUIN_RUNE_POS := Vector2(176, 150)
const GARDEN_STELE_POS := Vector2(104, 150)


func _tb(h) -> Node:
	return h.tree.root.get_node_or_null("TaskBook")


func run(h, _runner: SceneTree) -> void:
	var tb: Node = _tb(h)
	if tb == null:
		h.section("TaskBook integration")
		h.check("TaskBook autoload present", false, "autoload TaskBook must exist in project.godot")
		return
	await _test_data_api(h, tb)
	await _test_f_key_and_modals(h, tb)
	await _test_clue_archiving(h, tb)
	await _test_cross_stage(h, tb)


func _clue_ids(tb: Node, stage_id: String) -> Array:
	var ids: Array = []
	for clue: Dictionary in tb.get_clues(stage_id):
		ids.append(clue.get("id"))
	return ids


func _find_clue(tb: Node, stage_id: String, clue_id: String) -> Dictionary:
	for clue: Dictionary in tb.get_clues(stage_id):
		if clue.get("id") == clue_id:
			return clue
	return {}


func _test_data_api(h, tb: Node) -> void:
	h.section("TaskBook · data API")
	tb.reset()
	h.check("API: is_open()", tb.is_open() == false)
	h.check("API: get_state()", tb.get_state() is Dictionary)
	h.check("API: get_current_stage_id()", tb.get_current_stage_id() == "")
	h.check("API: get_stage_ids() empty after reset", tb.get_stage_ids() == [])
	h.check("API: get_clues() empty after reset", tb.get_clues().is_empty())

	tb.begin_stage("swan_lake", "天鹅湖畔", "唤醒渡湖的天鹅")
	h.eq("begin_stage sets current stage", tb.get_current_stage_id(), "swan_lake")
	h.eq("begin_stage stores stage ids", tb.get_stage_ids(), ["swan_lake"])
	var current: Dictionary = tb.get_current_stage()
	h.eq("begin_stage stores title", current.get("title"), "天鹅湖畔")
	h.eq("begin_stage stores objective", current.get("objective"), "唤醒渡湖的天鹅")
	tb.set_objective("新的目标文本")
	h.eq("set_objective updates objective", tb.get_current_stage().get("objective"), "新的目标文本")

	tb.add_clue("c1", "线索一", "正文一")
	h.eq("add_clue appends clue", _clue_ids(tb, "swan_lake"), ["c1"])
	h.eq("new clue counts as unread", tb.get_unread_count(), 1)
	tb.add_clue("c1", "线索一", "正文一")
	h.eq("add_clue dedupes identical clue", _clue_ids(tb, "swan_lake").size(), 1)
	h.eq("dedupe does not add unread", tb.get_unread_count(), 1)
	tb.add_clue("c1", "线索一（更新）", "正文二")
	var updated := _find_clue(tb, "swan_lake", "c1")
	h.eq("add_clue updates changed body", updated.get("body"), "正文二")
	h.eq("add_clue updates changed title", updated.get("title"), "线索一（更新）")
	tb.add_clue("c2", "线索二", "正文三")
	h.eq("second clue appended", _clue_ids(tb, "swan_lake"), ["c1", "c2"])
	h.eq("unread count reflects both clues", tb.get_unread_count(), 2)

	tb.open_book()
	h.check("open_book sets is_open", tb.is_open() == true)
	h.eq("opening book marks clues read", tb.get_unread_count(), 0)
	h.check("get_state reports open", tb.get_state().get("open") == true)
	tb.close_book()
	h.check("close_book closes", tb.is_open() == false)
	tb.toggle()
	h.check("toggle opens", tb.is_open() == true)
	tb.toggle()
	h.check("toggle closes", tb.is_open() == false)
	h.check("add_clue while open does not create unread", _add_while_open(tb) == 0)

	# Cross-stage grouping (unit level; E2E below)
	tb.begin_stage("alchemy_table", "微光炼金台", "取冷热两瓶药水")
	tb.add_clue("r1", "基底配方", "冷热交融")
	h.eq("stages keep insertion order", tb.get_stage_ids(), ["swan_lake", "alchemy_table"])
	h.eq("earlier stage clues remain readable", _clue_ids(tb, "swan_lake"), ["c1", "c2", "c_open"])
	h.eq("current stage clues only for get_clues()", _clue_ids(tb, "alchemy_table"), ["r1"])
	h.eq("get_state lists both stages", (tb.get_state().get("stages", []) as Array).size(), 2)

	# Returning to the first stage after later stages resets the notebook.
	tb.begin_stage("swan_lake", "天鹅湖畔", "重新开始")
	h.eq("restart into swan_lake resets old records", tb.get_stage_ids(), ["swan_lake"])
	h.check("restart into swan_lake clears clues", tb.get_clues("swan_lake").is_empty())
	h.eq("unread cleared after restart", tb.get_unread_count(), 0)
	tb.reset()
	h.check("reset clears stages", tb.get_stage_ids().is_empty() and tb.get_current_stage_id() == "")


func _add_while_open(tb: Node) -> int:
	tb.open_book()
	tb.add_clue("c_open", "打开时新增", "正文")
	var unread: int = tb.get_unread_count()
	var is_new := false
	for stage: Dictionary in tb.get_state().get("stages", []):
		for clue: Dictionary in stage.get("clues", []):
			if clue.get("id") == "c_open":
				is_new = bool(clue.get("is_new", false))
	tb.close_book()
	if is_new:
		return unread
	return -1


func _test_f_key_and_modals(h, tb: Node) -> void:
	h.section("TaskBook · F / ESC / modal exclusivity / input swallow")
	tb.reset()
	var stage: Node = await h.make_stage(STAGE3)
	if stage == null:
		h.check("ruin_shrine loads for TaskBook input test", false)
		return
	h.eq("stage _ready registers stage in TaskBook", tb.get_current_stage_id(), "ruin_shrine")
	var lumina: Node = h.lumina_of(stage)
	h.check("lumina joins the 'lumina' group", lumina.is_in_group("lumina"))
	h.check("lumina starts movable", lumina.movement_enabled == true and not lumina.is_movement_locked())

	# F opens the notebook and locks movement; W must not move Lumina.
	var start_pos: Vector2 = lumina.position
	h.check("book initially closed", tb.is_open() == false)
	await h.send_key(KEY_F)
	h.check("F opens TaskBook", tb.is_open() == true)
	h.check("opening locks lumina.movement_enabled (task_book lock)",
		lumina.movement_enabled == false and lumina.has_lock(&"task_book") and not lumina.has_lock(&"stage"))
	var view: Node = tb.get_child(0)
	await h.wait_frames(20)
	h.check("TaskBook view Book is visible", view.get_node_or_null("Book") != null and view.get_node("Book").visible)
	await _hold_key(h, KEY_W, 10)
	h.check("WASD is blocked while book is open", lumina.position == start_pos)
	h.check("Pill hides while book is open", view.get_node_or_null("Pill") != null and view.get_node("Pill").visible == false)
	await h.send_key(KEY_F)
	await h.wait_frames(15)
	h.check("F closes TaskBook", tb.is_open() == false)
	h.check("closing restores movement", lumina.movement_enabled == true and not lumina.is_movement_locked())
	h.check("Book hides after close animation", view.get_node("Book").visible == false)

	# ESC closes the open book.
	await h.send_key(KEY_F)
	h.check("F reopens TaskBook", tb.is_open() == true)
	await h.send_key(KEY_ESCAPE)
	await h.wait_frames(15)
	h.check("ESC closes TaskBook", tb.is_open() == false)

	# P1 lock regression: a stage writing movement_enabled while the book is open
	# must survive closing the book (the old snapshot logic restored true).
	await h.send_key(KEY_F)
	h.check("F reopens TaskBook for lock regression", tb.is_open() == true)
	lumina.movement_enabled = false
	await h.wait_frames(2)
	h.check("stage write false while book open stacks the stage lock",
		lumina.has_lock(&"stage") and lumina.has_lock(&"task_book") and lumina.movement_enabled == false)
	await h.send_key(KEY_F)
	await h.wait_frames(15)
	h.check("closing the book keeps the stage's false (no false restore to true)",
		lumina.movement_enabled == false and lumina.has_lock(&"stage") and not lumina.has_lock(&"task_book"))
	lumina.movement_enabled = true
	await h.wait_frames(2)
	h.check("clearing the stage lock restores movement", lumina.movement_enabled == true)
	await h.send_key(KEY_F)
	h.check("F reopens TaskBook for second lock regression", tb.is_open() == true)
	lumina.movement_enabled = true
	await h.wait_frames(2)
	h.check("stage write true while book open only clears the stage lock",
		not lumina.has_lock(&"stage") and lumina.has_lock(&"task_book") and lumina.movement_enabled == false)
	await h.send_key(KEY_F)
	await h.wait_frames(15)
	h.check("closing the book keeps the stage's true", lumina.movement_enabled == true and not lumina.is_movement_locked())

	# Nearby rune: with the book open, E must not open LampPanel; after closing it must.
	await h.place_lumina(stage, RUIN_RUNE_POS)
	await h.send_key(KEY_F)
	h.check("book opens inside rune area", tb.is_open() == true)
	await h.send_key(KEY_E)
	await h.wait_frames(10)
	h.check("E is swallowed while book is open (no LampPanel)", not h.node_visible(stage, "HUD/LampPanel"))
	await h.send_key(KEY_F)
	await h.wait_frames(15)
	h.check("book closed again", tb.is_open() == false)
	await h.send_key(KEY_E)
	await h.wait_frames(10)
	h.check("E opens LampPanel after book closes", h.node_visible(stage, "HUD/LampPanel"))
	h.check("LampPanel is in modal_ui group", stage.get_node("HUD/LampPanel").is_in_group("modal_ui"))
	h.check("TaskBook sees the registered LampPanel as a blocking modal", tb.has_blocking_modal() == true)

	# LampPanel visible => F must not open the book.
	await h.send_key(KEY_F)
	await h.wait_frames(10)
	h.check("F does not open book while LampPanel is visible", tb.is_open() == false)
	h.check("LampPanel stays visible while F is pressed", h.node_visible(stage, "HUD/LampPanel"))
	h.check("has_blocking_modal() true with LampPanel", tb.has_blocking_modal() == true)
	await h.send_key(KEY_ESCAPE)
	await h.wait_until(func() -> bool: return not h.node_visible(stage, "HUD/LampPanel"), 120, "lamp close")
	h.check("ESC still closes LampPanel with TaskBook present", not h.node_visible(stage, "HUD/LampPanel"))
	h.check("closing LampPanel clears the blocking modal", tb.has_blocking_modal() == false)

	# StelePanel visible => F must not open the book either.
	await h.place_lumina(stage, RUIN_STELE_POS)
	await h.send_key(KEY_SPACE)
	h.check("Space opens SteleMessage", h.node_visible(stage, "HUD/SteleMessage"))
	h.check("SteleMessage is in modal_ui group", stage.get_node("HUD/SteleMessage").is_in_group("modal_ui"))
	await h.send_key(KEY_F)
	await h.wait_frames(10)
	h.check("F does not open book while SteleMessage is visible", tb.is_open() == false)
	h.check("SteleMessage stays visible while F is pressed", h.node_visible(stage, "HUD/SteleMessage"))
	await h.send_key(KEY_ESCAPE)
	await h.wait_until(func() -> bool: return not h.node_visible(stage, "HUD/SteleMessage"), 120, "stele close")

	# Opening the book from the stele position, then Space must not re-open the stele.
	await h.send_key(KEY_F)
	h.check("book opens near stele after closing panel", tb.is_open() == true)
	await h.send_key(KEY_SPACE)
	await h.wait_frames(10)
	h.check("Space is swallowed while book is open (no SteleMessage)", not h.node_visible(stage, "HUD/SteleMessage"))
	await h.send_key(KEY_F)
	await h.wait_frames(15)

	tb.reset()
	await h.free_stage(stage)


func _hold_key(h, keycode: int, frames: int) -> void:
	var down := InputEventKey.new()
	down.physical_keycode = keycode
	down.keycode = keycode
	down.pressed = true
	Input.parse_input_event(down)
	await h.wait_frames(frames)
	var up := InputEventKey.new()
	up.physical_keycode = keycode
	up.keycode = keycode
	up.pressed = false
	Input.parse_input_event(up)
	await h.wait_frames(2)


func _read_stele(h, stage: Node, position: Vector2, panel_path: String = "HUD/SteleMessage") -> bool:
	await h.place_lumina(stage, position)
	await h.send_key(KEY_SPACE)
	var opened: bool = await h.wait_until(
		func() -> bool: return h.node_visible(stage, panel_path), 90, "read panel opens at " + str(position)
	)
	await h.wait_frames(4)
	return opened


func _close_read_panel(h, stage: Node, panel_path: String = "HUD/SteleMessage") -> void:
	await h.send_key(KEY_ESCAPE)
	await h.wait_until(func() -> bool: return not h.node_visible(stage, panel_path), 120, "read panel closes")


func _test_clue_archiving(h, tb: Node) -> void:
	h.section("TaskBook · clue archiving in stages 1–4")
	# Stage 1: swan_lake south stele
	tb.reset()
	var stage: Node = await h.make_stage(STAGE1)
	if stage != null:
		h.eq("swan_lake registers stage", tb.get_current_stage_id(), "swan_lake")
		var opened: bool = await _read_stele(h, stage, SWAN_STELE_POS, "HUD/StelePanel")
		h.check("swan_lake Space opens stele", opened)
		await _close_read_panel(h, stage, "HUD/StelePanel")
		var clues: Array = tb.get_clues("swan_lake")
		var found: Dictionary = _find_clue(tb, "swan_lake", "south_stele")
		h.check("swan_lake stele auto-archived (south_stele)", not found.is_empty(),
			"clue missing: stage script did not call TaskBook.add_clue")
		h.contains("swan_lake clue body contains stele text", str(found.get("body", "")), "白天鹅")
		h.eq("swan_lake clue title", found.get("title", ""), "南岸航标")
		h.check("swan_lake clue list non-empty", not clues.is_empty())
		await h.free_stage(stage)

	# Stage 2: alchemy_table recipe
	tb.reset()
	stage = await h.make_stage(STAGE2)
	if stage != null:
		h.eq("alchemy_table registers stage", tb.get_current_stage_id(), "alchemy_table")
		var opened: bool = await _read_stele(h, stage, ALCHEMY_RECIPE_POS, "HUD/StelePanel")
		h.check("alchemy_table Space opens recipe stele", opened)
		await _close_read_panel(h, stage, "HUD/StelePanel")
		var found: Dictionary = _find_clue(tb, "alchemy_table", "recipe_base")
		h.check("alchemy_table recipe auto-archived (recipe_base)", not found.is_empty(),
			"clue missing: stage script did not call TaskBook.add_clue")
		h.contains("alchemy_table clue body contains recipe", str(found.get("body", "")), "冷")
		await h.free_stage(stage)

	# Stage 3: ruin_shrine stele + book UI content
	tb.reset()
	stage = await h.make_stage(STAGE3)
	if stage != null:
		var opened: bool = await _read_stele(h, stage, RUIN_STELE_POS, "HUD/SteleMessage")
		h.check("ruin_shrine Space opens stele", opened)
		await _close_read_panel(h, stage, "HUD/SteleMessage")
		var found: Dictionary = _find_clue(tb, "ruin_shrine", "stele_ruin")
		h.check("ruin_shrine stele auto-archived (stele_ruin)", not found.is_empty(),
			"clue missing: stage script did not call TaskBook.add_clue")
		h.contains("ruin_shrine clue body contains color rule", str(found.get("body", "")), "先红、再蓝、最后绿")
		h.eq("unread badge counts the archived clue", tb.get_unread_count(), 1)
		await h.send_key(KEY_F)
		await h.wait_frames(20)
		h.check("F opens book after reading stele", tb.is_open() == true)
		h.eq("opening book clears unread badge", tb.get_unread_count(), 0)
		var view: Node = tb.get_child(0)
		var ui_text: String = h.collect_text(view)
		h.contains("book UI shows current stage title", ui_text, "晶石")
		h.contains("book UI lists the archived clue title", ui_text, "石台铭文")
		h.contains("book UI lists the archived clue body", ui_text, "先红、再蓝、最后绿")
		await h.send_key(KEY_F)
		await h.wait_frames(15)
		await h.free_stage(stage)

	# Stage 4: flower_garden stele
	tb.reset()
	stage = await h.make_stage(STAGE4)
	if stage != null:
		var opened: bool = await _read_stele(h, stage, GARDEN_STELE_POS, "HUD/StelePanel")
		h.check("flower_garden Space opens stele", opened)
		await _close_read_panel(h, stage, "HUD/StelePanel")
		var found: Dictionary = _find_clue(tb, "flower_garden", "stele_garden")
		h.check("flower_garden stele auto-archived (stele_garden)", not found.is_empty(),
			"clue missing: stage script did not call TaskBook.add_clue")
		h.contains("flower_garden clue body contains rule", str(found.get("body", "")), "枯萎的药草先浇水")
		await h.free_stage(stage)

	# Stage 2 F key no longer opens the LampPanel (E does).
	tb.reset()
	stage = await h.make_stage(STAGE2)
	if stage != null:
		await h.place_lumina(stage, ALCHEMY_POT_POS)
		await h.wait_frames(4)
		await h.send_key(KEY_F)
		await h.wait_frames(10)
		h.check("alchemy_table: F opens TaskBook, not LampPanel", tb.is_open() == true)
		h.check("alchemy_table: old F-to-lamp branch is gone", not h.node_visible(stage, "HUD/LampPanel"))
		await h.send_key(KEY_E)
		await h.wait_frames(8)
		h.check("alchemy_table: E is swallowed while book is open", not h.node_visible(stage, "HUD/LampPanel"))
		await h.send_key(KEY_F)
		await h.wait_frames(15)
		await h.send_key(KEY_E)
		await h.wait_frames(15)
		h.check("alchemy_table: E at cauldron opens LampPanel", h.node_visible(stage, "HUD/LampPanel"))
		await h.send_key(KEY_ESCAPE)
		await h.wait_until(func() -> bool: return not h.node_visible(stage, "HUD/LampPanel"), 120, "alchemy lamp close")
		await h.free_stage(stage)
	tb.reset()


func _test_cross_stage(h, tb: Node) -> void:
	h.section("TaskBook · cross-stage archive and restart reset (E2E)")
	tb.reset()
	var ruin: Node = await h.make_stage(STAGE3)
	if ruin == null:
		h.check("ruin_shrine loads for cross-stage test", false)
		return
	await _read_stele(h, ruin, RUIN_STELE_POS, "HUD/SteleMessage")
	await _close_read_panel(h, ruin, "HUD/SteleMessage")
	await h.free_stage(ruin)

	var alchemy: Node = await h.make_stage(STAGE2)
	if alchemy == null:
		h.check("alchemy_table loads for cross-stage test", false)
		return
	await _read_stele(h, alchemy, ALCHEMY_RECIPE_POS, "HUD/StelePanel")
	await _close_read_panel(h, alchemy, "HUD/StelePanel")
	await h.free_stage(alchemy)

	h.eq("two stages archived in order", tb.get_stage_ids(), ["ruin_shrine", "alchemy_table"])
	h.check("ruin_shrine clue survives entering alchemy_table", not _find_clue(tb, "ruin_shrine", "stele_ruin").is_empty())
	h.check("alchemy_table clue present", not _find_clue(tb, "alchemy_table", "recipe_base").is_empty())

	# Loading the first stage again means a fresh playthrough -> notebook resets.
	var swan: Node = await h.make_stage(STAGE1)
	if swan == null:
		h.check("swan_lake loads for restart reset test", false)
		return
	h.eq("re-entering swan_lake resets the notebook", tb.get_stage_ids(), ["swan_lake"])
	h.check("old stage clues cleared on restart", tb.get_clues("alchemy_table").is_empty())
	h.eq("current stage after restart", tb.get_current_stage_id(), "swan_lake")
	await h.free_stage(swan)
	tb.reset()
