extends Node

## 只记住最近成功载入的关卡。标题画面、过场和失败的跳转不覆盖进度。
const StageFlow = preload("res://scripts/stage_flow.gd")
const SAVE_PATH := "user://progress.cfg"

# 无头 QA 默认只用内存，避免六关冒烟或选关测试覆盖玩家的记录。
var progress_path := "" if DisplayServer.get_name() == "headless" else SAVE_PATH
var last_stage_id := ""


func _ready() -> void:
	load_progress()
	get_tree().scene_changed.connect(_record_current_scene)
	_record_current_scene.call_deferred()


func load_progress() -> void:
	last_stage_id = ""
	if progress_path.is_empty() or not FileAccess.file_exists(progress_path):
		return
	var config := ConfigFile.new()
	if config.load(progress_path) != OK:
		return
	var saved: Variant = config.get_value("progress", "stage_id", "")
	if saved is String and StageFlow.index_of(saved) >= 0:
		last_stage_id = saved.strip_edges()


func _record_current_scene() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var stage := StageFlow.def_for_scene(scene.scene_file_path)
	if stage.is_empty() or last_stage_id == stage.id:
		return
	last_stage_id = stage.id
	if progress_path.is_empty():
		return
	var config := ConfigFile.new()
	config.set_value("progress", "stage_id", last_stage_id)
	# 先写临时文件，写入失败时仍可读取之前的存档。
	var temp_path := progress_path + ".tmp"
	var err := config.save(temp_path)
	if err == OK:
		err = DirAccess.rename_absolute(temp_path, progress_path)
	if err != OK:
		push_warning("无法保存关卡进度，当前进度仅在本次游戏内有效。%s" % error_string(err))
