extends RefCounted

## StageFlow registry + scene-flow regression (P1-5).
##
## Covers:
##   * registry order, ids, api_levels (ruin_shrine -> ruin), titles, scenes;
##   * pure lookup helpers, deep-copy semantics and unknown-id behaviour;
##   * every registered scene file exists and server/app.py STAGES keys match the
##     client api_level set;
##   * every stage scene registers the registry id/title in TaskBook and no
##     longer hardcodes STAGE_ID / STAGE_TITLE / NEXT_SCENE / NEXT_STAGE;
##   * TaskBook "back to the first stage" reset is driven only by StageFlow index;
##   * real transitions: goto_next -> goto_stage -> restart (with TaskBook reset).
##
## Note: negative goto_stage / goto_next paths call push_error(), which the QA
## engine-error scan treats as a failure; they are not invoked from the
## in-process strict suite (they are still covered by the pure-function checks
## next_id("") / index_of(-1) etc.).

const StageFlow = preload("res://scripts/stage_flow.gd")
const TASK_BOOK_SCRIPT := "res://scripts/task_book.gd"
const EXPECTED_IDS := ["swan_lake", "alchemy_table", "ruin_shrine", "flower_garden", "context_archive", "starlight_festival"]
const EXPECTED_API_LEVELS := ["swan_lake", "alchemy_table", "ruin", "flower_garden", "context_archive", "starlight_festival"]
const EXPECTED_TITLES := ["月光天鹅湖", "微光炼金台", "野外晶石阵", "魔药对称花园", "星灯藏书阁", "星灯节庆典广场"]
const LEGACY_CONSTANTS := ["STAGE_ID", "STAGE_TITLE", "NEXT_SCENE", "NEXT_STAGE", "GAME_START"]


func run(h, _runner: SceneTree) -> void:
	_test_registry(h)
	await _test_stage_registration(h)
	_test_taskbook_restart_reset(h)
	await _test_real_transitions(h)


# ========== 1. registry + cross-checks ==========

func _test_registry(h) -> void:
	h.section("StageFlow · registry order / ids / api_level / scenes / helpers")
	h.check("stage_flow.gd preloads", StageFlow != null)
	var all: Array = StageFlow.all()
	h.eq("count() == 6", StageFlow.count(), EXPECTED_IDS.size())
	h.eq("all().size() == 6", all.size(), EXPECTED_IDS.size())
	h.eq("first_id() == swan_lake", StageFlow.first_id(), EXPECTED_IDS[0])
	h.eq("ACTUAL order matches the design flow", _field(all, "id"), EXPECTED_IDS)
	h.eq("api_level order matches backend level ids", _field(all, "api_level"), EXPECTED_API_LEVELS)
	h.eq("titles match the design", _field(all, "title"), EXPECTED_TITLES)
	h.eq("ruin_shrine api_level == ruin", StageFlow.api_level_for("ruin_shrine"), "ruin")
	h.check("all six api_levels are unique (scene ids != backend level ids only for stage 3)",
		_count_unique_api_levels(all) == EXPECTED_IDS.size(), "api_levels=" + str(_field(all, "api_level")))

	for index in all.size():
		var def: Dictionary = all[index]
		var expected_id: String = EXPECTED_IDS[index]
		var keys := def.keys()
		keys.sort()
		h.eq("%s definition exposes exactly id/api_level/title/scene" % expected_id, keys, ["api_level", "id", "scene", "title"])
		h.eq("%s id" % expected_id, str(def.get("id", "")), expected_id)
		h.eq("%s api_level" % expected_id, str(def.get("api_level", "")), EXPECTED_API_LEVELS[index])
		h.eq("%s title" % expected_id, str(def.get("title", "")), EXPECTED_TITLES[index])
		var scene_path: String = str(def.get("scene", ""))
		h.check("%s scene is a res:// scene path" % expected_id, scene_path.begins_with("res://scenes/stages/") and scene_path.ends_with(".tscn"), scene_path)
		h.check("%s scene file exists" % expected_id, ResourceLoader.exists(scene_path), scene_path)
		h.eq("def_for_id(%s)" % expected_id, StageFlow.def_for_id(expected_id), def)
		h.eq("def_for_scene(%s)" % expected_id, StageFlow.def_for_scene(scene_path), def)
		h.eq("index_of(%s)" % expected_id, StageFlow.index_of(expected_id), index)
		h.eq("api_level_for(%s)" % expected_id, StageFlow.api_level_for(expected_id), EXPECTED_API_LEVELS[index])
		h.eq("title_for(%s)" % expected_id, StageFlow.title_for(expected_id), EXPECTED_TITLES[index])
		h.eq("scene_for(%s)" % expected_id, StageFlow.scene_for(expected_id), scene_path)
		var expected_next: String = EXPECTED_IDS[index + 1] if index + 1 < EXPECTED_IDS.size() else ""
		h.eq("next_id(%s)" % expected_id, StageFlow.next_id(expected_id), expected_next)
		# def_for_scene accepts globalized absolute and project-relative paths.
		h.eq("def_for_scene(absolute path: %s)" % expected_id,
			StageFlow.def_for_scene(ProjectSettings.globalize_path(scene_path)), def)
		h.eq("def_for_scene(relative path: %s)" % expected_id,
			StageFlow.def_for_scene(scene_path.trim_prefix("res://")), def)

	# Deep-copy semantics: callers cannot mutate the registry.
	var mutated: Array = StageFlow.all()
	mutated[0]["id"] = "hacked"
	mutated[0]["title"] = "hacked"
	mutated[0]["scene"] = "res://nope.tscn"
	h.eq("all() returns a deep copy (ids intact)", StageFlow.all()[0]["id"], EXPECTED_IDS[0])
	h.eq("all() returns a deep copy (titles intact)", StageFlow.all()[0]["title"], EXPECTED_TITLES[0])
	var def_mut: Dictionary = StageFlow.def_for_id("ruin_shrine")
	def_mut["api_level"] = "hacked"
	h.eq("def_for_id returns a copy", StageFlow.api_level_for("ruin_shrine"), "ruin")

	# Unknown / empty ids.
	h.eq("def_for_id(unknown) returns {}", StageFlow.def_for_id("not_a_stage"), {})
	h.eq("def_for_id(empty) returns {}", StageFlow.def_for_id(""), {})
	h.eq("def_for_scene(unknown) returns {}", StageFlow.def_for_scene("res://scenes/nope.tscn"), {})
	h.eq("index_of(unknown) == -1", StageFlow.index_of("not_a_stage"), -1)
	h.eq("index_of(empty) == -1", StageFlow.index_of(""), -1)
	h.eq("next_id(last stage) == ''", StageFlow.next_id(EXPECTED_IDS[EXPECTED_IDS.size() - 1]), "")
	h.eq("next_id(unknown) == ''", StageFlow.next_id("not_a_stage"), "")
	h.eq("api_level_for(unknown) == ''", StageFlow.api_level_for("not_a_stage"), "")
	h.eq("title_for(unknown) == ''", StageFlow.title_for("not_a_stage"), "")
	h.eq("scene_for(unknown) == ''", StageFlow.scene_for("not_a_stage"), "")

	# Cross-check the backend level registry in server/app.py (repo layout:
	# client/../server/app.py). Hard check: a mismatch would 400 every request.
	var client_dir := ProjectSettings.globalize_path("res://")
	var server_path := client_dir.path_join("../server/app.py").simplify_path()
	h.check("server/app.py is readable for the STAGES cross-check", FileAccess.file_exists(server_path), server_path)
	if FileAccess.file_exists(server_path):
		var server_keys := _server_stage_keys(server_path)
		var client_levels: Array = _field(all, "api_level")
		var missing_in_server: Array[String] = []
		var extra_in_server: Array[String] = []
		for level: String in client_levels:
			if level not in server_keys:
				missing_in_server.append(level)
		for level: String in server_keys:
			if level not in client_levels:
				extra_in_server.append(level)
		h.check("server STAGES keys cover every StageFlow api_level", missing_in_server.is_empty(), "missing: " + ", ".join(missing_in_server) + " (server=" + str(server_keys) + ")")
		h.check("server STAGES keys have no extra level", extra_in_server.is_empty(), "extra: " + ", ".join(extra_in_server))
		h.check("server STAGES uses ruin (not the scene name ruin_shrine)", "ruin" in server_keys and "ruin_shrine" not in server_keys, str(server_keys))


func _field(defs: Array, key: String) -> Array:
	var values: Array = []
	for def: Dictionary in defs:
		values.append(def.get(key, ""))
	return values


func _count_unique_api_levels(defs: Array) -> int:
	var seen: Array = []
	for level: String in _field(defs, "api_level"):
		if level not in seen:
			seen.append(level)
	return seen.size()


func _server_stage_keys(server_path: String) -> Array:
	var source := FileAccess.get_file_as_string(server_path)
	var body_re := RegEx.new()
	body_re.compile("(?s)STAGES\\s*=\\s*\\{(.*?)\\n\\}")
	var match := body_re.search(source)
	if match == null:
		return []
	var key_re := RegEx.new()
	key_re.compile("\"([a-z0-9_]+)\"\\s*:")
	var keys: Array = []
	for key_match: RegExMatch in key_re.search_all(match.get_string(1)):
		var key := key_match.get_string(1)
		if key not in keys:
			keys.append(key)
	return keys


# ========== 2. every stage registers the registry definition ==========

func _test_stage_registration(h) -> void:
	h.section("StageFlow · every stage's begin_stage id/title matches the registry")
	var tb: Node = h.tree.root.get_node_or_null("TaskBook")
	h.check("TaskBook autoload available", tb != null)
	if tb == null:
		return
	for def: Dictionary in StageFlow.all():
		var stage_id := str(def["id"])
		var scene_path := str(def["scene"])
		tb.reset()
		await h.wait_frames(2)
		var stage: Node = await h.make_stage(scene_path, 4)
		if stage == null:
			h.check("%s loads for registration check" % stage_id, false, scene_path)
			continue
		h.eq("%s registers TaskBook stage id" % stage_id, tb.get_current_stage_id(), stage_id)
		h.eq("%s registers TaskBook stage title" % stage_id, str(tb.get_current_stage().get("title", "")), str(def["title"]))
		h.eq("%s registers a single stage group" % stage_id, tb.get_stage_ids(), [stage_id])
		var script: Script = stage.get_script()
		h.check("%s has an attached stage script" % stage_id, script != null)
		if script != null:
			var consts: Dictionary = script.get_script_constant_map()
			var legacy_found: Array[String] = []
			for legacy: String in LEGACY_CONSTANTS:
				if consts.has(legacy):
					legacy_found.append(legacy)
			h.check("%s has no hardcoded legacy constants (%s)" % [stage_id, ", ".join(LEGACY_CONSTANTS)], legacy_found.is_empty(), "still defined: " + ", ".join(legacy_found))
			var source := FileAccess.get_file_as_string(script.resource_path)
			h.check("%s resolves its definition via StageFlow.def_for_scene" % stage_id, source.contains("StageFlow.def_for_scene"), script.resource_path)
		await h.free_stage(stage)
	tb.reset()
	await h.wait_frames(2)


# ========== 3. TaskBook reset is driven only by StageFlow.index_of ==========

func _test_taskbook_restart_reset(h) -> void:
	h.section("StageFlow · TaskBook first-stage reset driven by StageFlow index")
	var tb: Node = h.tree.root.get_node_or_null("TaskBook")
	if tb == null:
		h.check("TaskBook autoload available for reset rules", false)
		return
	var taskbook_consts: Dictionary = tb.get_script().get_script_constant_map()
	h.check("TaskBook no longer hardcodes START_STAGE_ID", not taskbook_consts.has("START_STAGE_ID"))
	var taskbook_source := FileAccess.get_file_as_string(TASK_BOOK_SCRIPT)
	h.check("TaskBook resolves the first stage through StageFlow.index_of", taskbook_source.contains("StageFlow.index_of"), TASK_BOOK_SCRIPT)

	var first: String = StageFlow.first_id()
	var second: String = EXPECTED_IDS[1]
	var fourth: String = EXPECTED_IDS[3]
	var fifth: String = EXPECTED_IDS[4]
	var sixth: String = EXPECTED_IDS[5]

	# Re-entering the first stage while only the first stage is recorded keeps clues.
	tb.reset()
	tb.begin_stage(first, "天鹅湖畔", "目标一")
	tb.add_clue("c1", "线索一", "正文一")
	tb.begin_stage(first, "天鹅湖畔", "目标二")
	h.eq("re-entering first stage keeps its group", tb.get_stage_ids(), [first])
	h.eq("re-entering first stage keeps clues", tb.get_clues(first).size(), 1)
	h.eq("re-entering first stage updates objective", str(tb.get_current_stage().get("objective", "")), "目标二")

	# Moving forward keeps earlier stages; returning to the first stage resets.
	tb.begin_stage(second, "微光炼金台", "目标")
	tb.add_clue("c2", "线索二", "正文二")
	h.eq("forward move keeps both stages in order", tb.get_stage_ids(), [first, second])
	tb.begin_stage(first, "天鹅湖畔", "重新开始")
	h.eq("returning to first stage from a later stage resets", tb.get_stage_ids(), [first])
	h.check("returning to first stage clears earlier groups", tb.get_clues(second).is_empty())
	h.check("returning to first stage clears its own old clues", tb.get_clues(first).is_empty())

	# A non-first -> non-first move never resets.
	tb.reset()
	tb.begin_stage(fifth, "星灯藏书阁", "目标")
	tb.add_clue("c5", "线索", "正文")
	tb.begin_stage(sixth, "星灯节庆典广场", "目标")
	tb.add_clue("c6", "线索", "正文")
	h.eq("later-to-later move keeps both groups", tb.get_stage_ids(), [fifth, sixth])
	tb.begin_stage(sixth, "星灯节庆典广场", "新目标")
	h.eq("re-entering a later stage keeps all groups", tb.get_stage_ids(), [fifth, sixth])
	h.eq("re-entering a later stage keeps its clues", tb.get_clues(sixth).size(), 1)
	tb.begin_stage(first, "天鹅湖畔", "重开")
	h.eq("returning to first stage from the last stage resets", tb.get_stage_ids(), [first])
	h.check("reset clears the last stage's clues", tb.get_clues(sixth).is_empty() and tb.get_clues(fifth).is_empty())

	# An unknown id counts as "not the first stage" (index -1): coming back resets.
	tb.reset()
	tb.begin_stage("not_a_stage", "未知", "目标")
	tb.add_clue("cx", "线索", "正文")
	tb.begin_stage(first, "天鹅湖畔", "重开")
	h.eq("unknown stage id is treated as non-first (index -1)", tb.get_stage_ids(), [first])
	h.check("unknown stage group is cleared by the reset", tb.get_clues("not_a_stage").is_empty())

	# The first stage is only special while recorded alone: jumping from the
	# first stage straight to a later one keeps the first stage's archive.
	tb.reset()
	tb.begin_stage(first, "天鹅湖畔", "目标")
	tb.add_clue("keep", "留下", "正文")
	tb.begin_stage(fourth, "魔药对称花园", "目标")
	tb.add_clue("c4", "线索", "正文")
	tb.begin_stage(sixth, "星灯节庆典广场", "目标")
	h.eq("first -> fourth -> sixth keeps all groups in order", tb.get_stage_ids(), [first, fourth, sixth])
	h.check("earlier clues stay readable", tb.get_clues(first).size() == 1 and tb.get_clues(fourth).size() == 1)
	tb.reset()
	await h.wait_frames(2)


# ========== 4. real scene transitions ==========

func _test_real_transitions(h) -> void:
	h.section("StageFlow · real transitions: goto_next -> goto_stage -> restart")
	var tb: Node = h.tree.root.get_node_or_null("TaskBook")
	if tb == null:
		h.check("TaskBook autoload available for transition test", false)
		return
	tb.reset()
	var err: int = h.tree.change_scene_to_file(StageFlow.scene_for("swan_lake"))
	h.eq("change_scene_to_file(swan_lake) returns OK", err, OK)
	var stage: Node = await _wait_scene(h, StageFlow.scene_for("swan_lake"))
	h.check("swan_lake becomes the current scene", stage != null)
	if stage == null:
		await _cleanup_current_scene(h)
		return
	await h.wait_frames(4)
	await h.wait_physics(4)
	h.eq("swan_lake _ready registers TaskBook stage", tb.get_current_stage_id(), "swan_lake")

	h.check("goto_next(swan_lake) returns true", StageFlow.goto_next(stage, "swan_lake"))
	stage = await _wait_scene(h, StageFlow.scene_for("alchemy_table"))
	h.check("goto_next loads alchemy_table", stage != null)
	await h.wait_frames(4)
	await h.wait_physics(4)
	h.eq("alchemy_table _ready registers TaskBook stage", tb.get_current_stage_id(), "alchemy_table")

	stage = h.tree.current_scene
	if stage == null:
		h.check("current scene available for second goto_next", false)
		await _cleanup_current_scene(h)
		return
	h.check("goto_next(alchemy_table) returns true", StageFlow.goto_next(stage, "alchemy_table"))
	stage = await _wait_scene(h, StageFlow.scene_for("ruin_shrine"))
	h.check("goto_next loads ruin_shrine", stage != null)
	await h.wait_frames(4)
	await h.wait_physics(4)
	h.eq("ruin_shrine _ready registers TaskBook stage", tb.get_current_stage_id(), "ruin_shrine")

	# Jump straight to the last stage with goto_stage().
	stage = h.tree.current_scene
	if stage == null:
		h.check("current scene available for goto_stage", false)
		await _cleanup_current_scene(h)
		return
	h.check("goto_stage(starlight_festival) returns true", StageFlow.goto_stage(stage, "starlight_festival"))
	stage = await _wait_scene(h, StageFlow.scene_for("starlight_festival"))
	h.check("goto_stage loads starlight_festival", stage != null)
	await h.wait_frames(5)
	await h.wait_physics(4)
	h.eq("starlight_festival _ready registers TaskBook stage", tb.get_current_stage_id(), "starlight_festival")
	var before_ids: Array = tb.get_stage_ids()
	h.check("TaskBook kept the visited stages before restart",
		before_ids.has("swan_lake") and before_ids.has("alchemy_table") and before_ids.has("ruin_shrine") and before_ids.has("starlight_festival"),
		str(before_ids))
	tb.add_clue("restart_probe", "重开探针", "回到第一关后应被清空")

	# restart() -> first stage; TaskBook resets because the previous stage is not first.
	stage = h.tree.current_scene
	h.check("restart(starlight_festival) returns true", StageFlow.restart(stage))
	stage = await _wait_scene(h, StageFlow.scene_for("swan_lake"))
	h.check("restart loads swan_lake", stage != null)
	await h.wait_frames(5)
	await h.wait_physics(4)
	h.eq("restart resets TaskBook to the first stage only", tb.get_stage_ids(), ["swan_lake"])
	h.check("restart clears clues collected before the restart",
		tb.get_clues("starlight_festival").is_empty() and tb.get_clues().is_empty())
	h.eq("swan_lake registers again after restart", tb.get_current_stage_id(), "swan_lake")

	await _cleanup_current_scene(h)
	tb.reset()
	await h.wait_frames(2)


func _wait_scene(h, path: String) -> Variant:
	var ok: bool = await h.wait_until(
		func() -> bool:
			var current: Node = h.tree.current_scene
			return current != null and is_instance_valid(current) and current.scene_file_path == path,
		900, "current scene " + path)
	if not ok:
		return null
	return h.tree.current_scene


func _cleanup_current_scene(h) -> void:
	var current: Node = h.tree.current_scene
	if current != null and is_instance_valid(current):
		current.queue_free()
		await h.wait_frames(4)
		h.tree.current_scene = null
	await h.wait_frames(2)
	h.tree.paused = false
