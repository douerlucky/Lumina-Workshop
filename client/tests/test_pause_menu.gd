extends RefCounted

## 用真实 current_scene、按键和临时存档验证两个菜单之间的完整往返。
const StageFlow = preload("res://scripts/stage_flow.gd")
const MAIN_MENU := "res://scenes/ui/main_menu.tscn"

var _progress: Node
var _pause: Node
var _book: Node


func run(h, _runner: SceneTree) -> void:
	h.section("Pause menu · isolated offline session")
	_progress = h.tree.root.get_node_or_null("GameProgress")
	_pause = h.tree.root.get_node_or_null("PauseMenu")
	_book = h.tree.root.get_node("TaskBook")
	var hooks: Node = h.tree.root.get_node("DebugHooks")
	var api: Node = h.tree.root.get_node("ApiClient")
	if not h.check("pause and progress autoloads are available", _progress != null and _pause != null):
		return
	if not h.check("backend is stubbed", api.get_script().resource_path.ends_with("offline_api_stub.gd")):
		return
	var old_path: String = _progress.progress_path
	var old_stage: String = _progress.last_stage_id
	var old_disabled: bool = hooks.backend_disabled
	var path := OS.get_temp_dir().path_join("lumina_progress_%d_%d.cfg" % [OS.get_process_id(), Time.get_ticks_usec()])
	hooks.backend_disabled = true
	_book.reset()
	_progress.progress_path = path
	_progress.load_progress()
	h.eq("missing save starts without a checkpoint", _progress.last_stage_id, "")
	await _play_session(h)

	# 即使前面的断言失败，也要收起可能仍在显示的嵌套选关和暂停面板。
	for i in 2:
		if _pause.is_open():
			await h.send_key(KEY_ESCAPE)
	h.tree.paused = false
	if h.tree.current_scene != null:
		h.tree.current_scene.queue_free()
		await h.wait_frames(3)
		h.tree.current_scene = null
	_book.reset()
	_test_invalid_progress(h, path)
	_progress.progress_path = old_path
	_progress.last_stage_id = old_stage
	hooks.backend_disabled = old_disabled
	for file_path in [path, path + ".tmp"]:
		if FileAccess.file_exists(file_path):
			h.eq("temporary checkpoint removed", DirAccess.remove_absolute(file_path), OK)


func _play_session(h) -> void:
	h.section("Main menu · first visit and stage selection")
	if not h.eq("load the main menu", h.tree.change_scene_to_file(MAIN_MENU), OK):
		return
	if not await _arrived(h, MAIN_MENU):
		return
	var menu: Node = h.tree.current_scene
	h.eq("no save offers a fresh start", _text(menu, "StartButton"), "开始游戏")
	var new_game := menu.find_child("NewGameButton", true, false) as Button
	h.check("no duplicate restart action on first visit", new_game == null or not new_game.is_visible_in_tree())
	await h.send_key(KEY_ESCAPE)
	h.check("Escape on the title never pauses", not _pause.is_open() and not h.tree.paused)
	if not await _activate(h, menu, "StageSelectButton"):
		return
	for stage: Dictionary in StageFlow.all():
		var button := menu.find_child("Stage_" + str(stage.id), true, false) as Button
		h.check("can choose %s" % stage.title, button != null and button.is_visible_in_tree() and not button.disabled)
	await h.send_key(KEY_DOWN)
	h.eq("Down selects the third stage", h.tree.root.gui_get_focus_owner(), menu.find_child("Stage_ruin_shrine", true, false))
	await h.send_key(KEY_ENTER)
	if not await _arrived(h, StageFlow.scene_for("ruin_shrine")):
		return
	h.eq("title selection creates a checkpoint", _progress.last_stage_id, "ruin_shrine")

	h.section("Pause menu · input priority and resume")
	await h.send_key(KEY_F)
	h.check("F opens the notebook", _book.is_open())
	await h.send_key(KEY_ESCAPE)
	h.check("Escape dismisses the notebook alone", not _book.is_open() and not _pause.is_open() and not h.tree.paused)
	await h.send_key(KEY_ESCAPE)
	h.check("Escape pauses the stage", _pause.is_open() and h.tree.paused)
	h.contains("pause identifies the active stage", _text(_pause, "CurrentStageLabel"), StageFlow.title_for("ruin_shrine"))
	await h.send_key(KEY_F)
	h.check("the notebook cannot open over pause", not _book.is_open() and _pause.is_open())
	await h.send_key(KEY_ESCAPE)
	h.check("Escape resumes", not _pause.is_open() and not h.tree.paused)
	await h.send_key(KEY_ESCAPE)
	if not await _activate(h, _pause, "ResumeButton"):
		return
	h.check("return resumes", not _pause.is_open() and not h.tree.paused)

	h.section("Pause menu · cancel selection, switch stages and restart")
	await h.send_key(KEY_ESCAPE)
	if not await _activate(h, _pause, "StageSelectButton"):
		return
	var selector := _pause.find_child("StageSelectOverlay", true, false) as Control
	h.check("stage selector opens above pause", selector != null and selector.is_visible_in_tree())
	await h.send_key(KEY_ESCAPE)
	h.check("Escape only closes selection", selector != null and not selector.is_visible_in_tree() and _pause.is_open() and h.tree.paused)
	h.eq("focus returns to the selector opener", h.tree.root.gui_get_focus_owner(), _pause.find_child("StageSelectButton", true, false))
	if not await _activate(h, _pause, "StageSelectButton"):
		return
	await h.send_key(KEY_RIGHT)
	h.eq("Right moves from the current stage to the garden", h.tree.root.gui_get_focus_owner(), _pause.find_child("Stage_flower_garden", true, false))
	await h.send_key(KEY_ENTER)
	var garden := StageFlow.scene_for("flower_garden")
	if not await _arrived(h, garden):
		return
	var old_id: int = h.tree.current_scene.get_instance_id()
	_book.add_clue("test_old_clue", "测试线索", "重开后清除")
	await h.send_key(KEY_ESCAPE)
	if not await _activate(h, _pause, "RestartStageButton") or not await _arrived(h, garden, old_id):
		return
	h.eq("restart stays on the selected stage", _progress.last_stage_id, "flower_garden")
	h.check("restart clears the stage's old clues", _book.get_clues("flower_garden").is_empty())

	h.section("Main menu · disk checkpoint, continue and new game")
	_progress.last_stage_id = ""
	_progress.load_progress()
	h.eq("reload from disk restores the last stage", _progress.last_stage_id, "flower_garden")
	if not await _back_to_title(h):
		return
	menu = h.tree.current_scene
	h.eq("checkpoint offers continue", _text(menu, "StartButton"), "继续游戏")
	h.eq("checkpoint also offers new game", _text(menu, "NewGameButton"), "重新开始")
	if not await _activate(h, menu, "NewGameButton") or not await _activate(h, menu, "CancelNewGameButton"):
		return
	h.check("cancel preserves the menu and checkpoint", h.tree.current_scene == menu and _progress.last_stage_id == "flower_garden")
	if not await _activate(h, menu, "StartButton") or not await _arrived(h, garden):
		return

	h.section("Selecting the first stage is distinct from starting a new game")
	_book.add_clue("garden_memory", "花园记录", "跨关保留")
	var first := StageFlow.first_id()
	await h.send_key(KEY_ESCAPE)
	if not await _activate(h, _pause, "StageSelectButton") or not await _activate(h, _pause, "Stage_" + first):
		return
	if not await _arrived(h, StageFlow.scene_for(first)):
		return
	h.eq("pause selection preserves the garden clue", _book.get_clues("flower_garden").size(), 1)
	if not await _back_to_title(h):
		return
	menu = h.tree.current_scene
	if not await _activate(h, menu, "StageSelectButton") or not await _activate(h, menu, "Stage_" + first):
		return
	if not await _arrived(h, StageFlow.scene_for(first)):
		return
	h.eq("title selection preserves the garden clue", _book.get_clues("flower_garden").size(), 1)
	if not await _back_to_title(h):
		return
	menu = h.tree.current_scene
	if not await _activate(h, menu, "NewGameButton") or not await _activate(h, menu, "ConfirmNewGameButton"):
		return
	if not await _arrived(h, StageFlow.scene_for(StageFlow.first_id())):
		return
	_progress.load_progress()
	h.eq("confirmed new game saves the first stage", _progress.last_stage_id, StageFlow.first_id())
	h.eq("new game clears the old notebook", _book.get_stage_ids(), [StageFlow.first_id()])


func _test_invalid_progress(h, path: String) -> void:
	h.section("Progress · obsolete or malformed checkpoint")
	for bad_id in ["unknown_stage", 42]:
		var cfg := ConfigFile.new()
		cfg.set_value("progress", "stage_id", bad_id)
		if h.eq("write checkpoint with invalid id %s" % str(bad_id), cfg.save(path), OK):
			_progress.last_stage_id = StageFlow.first_id()
			_progress.load_progress()
			h.eq("invalid id %s falls back to no save" % str(bad_id), _progress.last_stage_id, "")


func _back_to_title(h) -> bool:
	await h.send_key(KEY_ESCAPE)
	if not await _activate(h, _pause, "MainMenuButton"):
		return false
	return await _arrived(h, MAIN_MENU)


func _arrived(h, path: String, previous_id: int = 0) -> bool:
	var found: bool = await h.wait_until(func() -> bool:
		var scene: Node = h.tree.current_scene
		return scene != null and scene.scene_file_path == path and scene.get_instance_id() != previous_id,
		180, path)
	await h.wait_frames(4)
	return h.check("loaded and unpaused · %s" % path.get_file(), found and not h.tree.paused and not _pause.is_open())


func _activate(h, parent: Node, button_name: String) -> bool:
	var button := parent.find_child(button_name, true, false) as Button
	if not h.check("activate %s" % button_name, button != null and button.is_visible_in_tree() and not button.disabled):
		return false
	button.grab_focus()
	await h.send_key(KEY_ENTER)
	return true


func _text(parent: Node, node_name: String) -> String:
	var node := parent.find_child(node_name, true, false)
	return str(node.text) if node is Label or node is Button else ""
