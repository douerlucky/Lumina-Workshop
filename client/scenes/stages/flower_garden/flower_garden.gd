extends Node2D

# ========== 1. 常量与类型定义 ==========
enum HerbType { EMPTY, STARBLUE, CRIMSON_FLAME, MOONLIGHT_BELL, SUNLEAF_GOLD, WEED }
# 星蓝花 / 绯红草 / 月光铃兰 / 暖金阳草 / 杂草
enum HerbState { WITHERED, BUDDING, BLOOMING } # 枯萎 / 含苞 / 绽放
enum Action { WATER, FERTILIZE, WEED }         # 浇水 / 施肥 / 除草

const ACTION_MAP := {
	"water": Action.WATER,
	"fertilize": Action.FERTILIZE,
	"weed": Action.WEED,
}

const GRID_SIZE: int = 6
const ACTION_NAMES := ["浇水", "施肥", "除草"]
const ACTION_COLORS := [Color("#90d8ff"), Color("#ffdc84"), Color("#a3f0a5")]
const NO_CELL := Vector2i(-1, -1)
const GRID_ORIGIN := Vector2i(12, 5)           # FlowerGarden 图层中 6x6 泥土的左上角瓦片坐标
const FENCE_GATE_CELLS := [
	Vector2i(14, 3), Vector2i(15, 3),
	Vector2i(14, 12), Vector2i(15, 12),
]
const HERB_TEXTURE := preload("res://assets/props/flower_garden/herb_growth.png")
const GardenLanguage = preload("res://scenes/stages/flower_garden/garden_language.gd")
const Lumina = preload("res://scenes/player/lumia.gd")
const StageFlow = preload("res://scripts/stage_flow.gd")
const OBJECTIVE_START := "读石碑了解药草规则，到南侧符文按 E 召唤灯灵，让药草全部绽放并清空杂草。"
const OBJECTIVE_READ := "让药草全部绽放并清空杂草：枯萎先浇水，含苞再施肥，已绽放请保留，杂草可拔除。"
const OBJECTIVE_CLEARED := "药草全部绽放、杂草清空！穿过北侧星门，前往星灯藏书阁。"
const LampPanel = preload("res://scenes/ui/lamp_panel.gd")
const StelePanel = preload("res://scenes/ui/stele_panel.gd")
const STELE_TITLE := "魔药对称花园"
const STELE_TEXT := "枯萎的药草先浇水，含苞的药草再施肥。已绽放的药草请留在原处。杂草可以拔除。\n\n试着描述外圈、中央 2×2 和对角线。行从北往南数，列从西往东数。药草全绽放、杂草清空时，星门会开。"
const MAGIC_BOLT_SCENE := preload("res://scenes/props/magic_bolt.tscn")

const HERB_SPRITE_ROW := {
	HerbType.STARBLUE: 0,
	HerbType.CRIMSON_FLAME: 1,
	HerbType.MOONLIGHT_BELL: 2,
	HerbType.SUNLEAF_GOLD: 3,
	HerbType.WEED: 4,
}

const HERB_NAMES := {
	HerbType.EMPTY: "空",
	HerbType.STARBLUE: "星蓝花",
	HerbType.CRIMSON_FLAME: "绯红草",
	HerbType.MOONLIGHT_BELL: "月光铃兰",
	HerbType.SUNLEAF_GOLD: "暖金阳草",
	HerbType.WEED: "杂草",
}

const STATE_NAMES := {
	HerbState.WITHERED: "枯萎",
	HerbState.BUDDING: "含苞",
	HerbState.BLOOMING: "绽放",
}

# 棋盘表字符映射：B=星蓝花, C=绯红草, M=月光铃兰, S=暖金阳草, W=杂草, .=空地
const CHAR_TO_HERB := {
	".": HerbType.EMPTY,
	"B": HerbType.STARBLUE,
	"C": HerbType.CRIMSON_FLAME,
	"M": HerbType.MOONLIGHT_BELL,
	"S": HerbType.SUNLEAF_GOLD,
	"W": HerbType.WEED,
}

# 0=枯萎(WITHERED), 1=含苞(BUDDING), 2=绽放(BLOOMING)
const CHAR_TO_STATE := {
	"0": HerbState.WITHERED,
	"1": HerbState.BUDDING,
	"2": HerbState.BLOOMING,
}

const INITIAL_HERBS := [
	"WBBBBW",
	"BS..CB",
	"B.MM.B",
	"B.MM.B",
	"BC..SB",
	"WBBBBW",
]

const INITIAL_STATES := [
	"000000",
	"020020",
	"001100",
	"001100",
	"020020",
	"000000",
]

# ========== 2. 节点引用与状态 ==========
@onready var flower_garden_layer: TileMapLayer = $Tiles/FlowerGarden
@onready var fence: TileMapLayer = $Objects/Fence
@onready var herbs_root: Node2D = $Objects/Herbs
@onready var lumina: Lumina = $Objects/Lumina
@onready var star_gate: Node2D = $Objects/StarGate
@onready var stele_area: Area2D = $Areas/SteleArea
@onready var rune_area: Area2D = $Areas/RuneArea

@onready var watering_can: Node2D = $Objects/Props/WateringCan
@onready var watering_can_shape: CollisionShape2D = $Objects/Props/WateringCan/Base/CollisionShape2D

@onready var hint_banner: PanelContainer = $HUD/HintBanner
@onready var hint_label: Label = $HUD/HintBanner/HintLabel
@onready var lamp_panel: LampPanel = $HUD/LampPanel
@onready var stele_panel: StelePanel = $HUD/StelePanel
@onready var counts_label: Label = $HUD/FieldStatus/Contents/Counts
@onready var inspect_label: Label = $HUD/FieldStatus/Contents/Inspect

@onready var camera: Camera2D = $Camera2D 
var _camera_tween: Tween


var herbal_fields: Array = []
var in_rune_area: bool = false
var in_stele_area: bool = false
var stage_cleared: bool = false
var resolving := false
var request_id := 0
var applying := false
var leaving := false
var stage_def: Dictionary = {}
var stage_id: String = ""
var api_level: String = ""
var highlighted_cells: Array = []
var highlights := Node2D.new()
var highlight_color: Color = ACTION_COLORS[Action.WATER]
var inspected_cell := NO_CELL
var drag_start := NO_CELL
var selection := Rect2i()
var actions_bar := HBoxContainer.new()
var undo_board: Array[HerbCell] = []
var undo_button := Button.new()
var confirm_button := Button.new()
var pending_steps: Array = []
var pending_command := ""

class HerbCell:
	var herbal: HerbType
	var state: HerbState
	var sprite: Sprite2D

	func _init(h: HerbType = HerbType.STARBLUE, s: HerbState = HerbState.WITHERED) -> void:
		herbal = h
		state = s
		
func _slide_camera(target_x: float) -> void:
	if _camera_tween and _camera_tween.is_valid():
		_camera_tween.kill()
	_camera_tween = create_tween()
	_camera_tween.tween_property(camera, "offset:x", target_x, 0.35)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

# ========== 3. 初始化与信号连接 ==========
func _ready() -> void:
	stage_def = StageFlow.def_for_scene(scene_file_path)
	if stage_def.is_empty():
		push_error("flower_garden: 当前场景未在 StageFlow 中注册：%s" % scene_file_path)
	stage_id = str(stage_def.get("id", ""))
	api_level = str(stage_def.get("api_level", stage_id))
	init_fields()
	highlights.z_index = 1
	add_child(highlights)
	highlights.draw.connect(_draw_targets)
	var controls := lamp_panel.instruction.get_parent()
	for verb: String in ACTION_NAMES:
		var button := Button.new()
		button.text = verb
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.y = 13
		button.pressed.connect(_compose_action.bind(verb))
		actions_bar.add_child(button)
	controls.add_child(actions_bar)
	controls.move_child(actions_bar, lamp_panel.submit_button.get_index())
	actions_bar.hide()
	confirm_button.custom_minimum_size.y = 15
	confirm_button.pressed.connect(_confirm_steps)
	controls.add_child(confirm_button)
	confirm_button.hide()
	undo_button.text = "撤回上次施法"
	undo_button.custom_minimum_size.y = 13.0
	undo_button.pressed.connect(_undo_last_cast)
	controls.add_child(undo_button)
	undo_button.hide()
	lamp_panel.custom_minimum_size.x = 151
	lamp_panel.instruction.custom_minimum_size.y = 32
	lamp_panel.set_title("灯灵 · 空间指令")
	lamp_panel.set_placeholder("拖选田格后点动作，或输入指令")
	lamp_panel.instruction.text_changed.connect(_on_command_edited)
	lamp_panel.instruction_submitted.connect(_on_instruction_submitted)
	lamp_panel.editing_changed.connect(_on_lamp_editing_changed)
	lamp_panel.panel_closed.connect(_update_hint)
	stele_panel.panel_closed.connect(_update_hint)
	rune_area.body_entered.connect(_on_rune_area_entered)
	rune_area.body_exited.connect(_on_rune_area_exited)
	stele_area.body_entered.connect(_on_stele_area_entered)
	stele_area.body_exited.connect(_on_stele_area_exited)
	star_gate.exit_entered.connect(_on_star_gate_exit_entered)
	TaskBook.begin_stage(stage_id, str(stage_def.get("title", "")), OBJECTIVE_START)
	_refresh_field_status()


func _cell_at(screen_pos: Vector2) -> Vector2i:
	var local := flower_garden_layer.get_global_transform_with_canvas().affine_inverse() * screen_pos
	return flower_garden_layer.local_to_map(local) - GRID_ORIGIN


func _in_grid(pos: Vector2i) -> bool:
	return Rect2i(0, 0, GRID_SIZE, GRID_SIZE).has_point(pos)


func _process(_delta: float) -> void:
	var pos := _cell_at(get_viewport().get_mouse_position())
	if not _in_grid(pos):
		pos = NO_CELL
	if pos != inspected_cell:
		inspected_cell = pos
		_refresh_inspection()
		highlights.queue_redraw()


func _select_area(end: Vector2i) -> void:
	if not _in_grid(end):
		return
	var start := drag_start.min(end)
	selection = Rect2i(start, drag_start.max(end) - start + Vector2i.ONE)
	highlights.queue_redraw()


func _on_command_edited() -> void:
	_discard_offer()
	if selection.has_area():
		_clear_selection()


func _clear_selection() -> void:
	_discard_offer()
	drag_start = NO_CELL
	selection = Rect2i()
	actions_bar.hide()
	lamp_panel.set_submit_enabled(not (resolving or applying or stage_cleared))
	highlights.queue_redraw()


func _axis_text(first: int, last: int, axis: String) -> String:
	if first + 1 == last:
		return "第%d%s" % [last, axis]
	return "第%d到%d%s" % [first + 1, last, axis]


func _compose_action(verb: String) -> void:
	if resolving or applying or stage_cleared or not selection.has_area():
		return
	var rows := _axis_text(selection.position.y, selection.end.y, "行")
	var cols := _axis_text(selection.position.x, selection.end.x, "列")
	var editor := lamp_panel.instruction
	editor.text = rows + cols + verb
	editor.grab_focus()
	editor.set_caret_column(editor.text.length())
	lamp_panel.set_submit_enabled(true)
	lamp_panel.clear_preview()


func _refresh_inspection() -> void:
	if inspected_cell == NO_CELL:
		inspect_label.text = "指向田格查看药草"
		return
	var cell: HerbCell = herbal_fields[inspected_cell.y][inspected_cell.x]
	var name_text: String = HERB_NAMES[cell.herbal]
	if cell.herbal not in [HerbType.WEED, HerbType.EMPTY]:
		name_text += " · " + STATE_NAMES[cell.state]
	inspect_label.text = "%d 行 %d 列 · %s" % [inspected_cell.y + 1, inspected_cell.x + 1, name_text]


func _refresh_field_status() -> void:
	var growth := [0, 0, 0]
	var weeds := 0
	for row: Array in herbal_fields:
		for cell: HerbCell in row:
			if cell.herbal == HerbType.WEED:
				weeds += 1
			elif cell.herbal != HerbType.EMPTY:
				growth[cell.state] += 1
	counts_label.text = "枯萎 %d   含苞 %d\n绽放 %d   杂草 %d" % [growth[0], growth[1], growth[2], weeds]
	_refresh_inspection()

func init_fields() -> void:
	# 清空旧节点，防止重复初始化时重叠
	for child in herbs_root.get_children():
		child.queue_free()
	herbal_fields.clear()

	for r in GRID_SIZE:
		var row: Array = []
		for c in GRID_SIZE:
			var herb_type: HerbType = CHAR_TO_HERB[INITIAL_HERBS[r][c]]
			var init_state: HerbState = CHAR_TO_STATE[INITIAL_STATES[r][c]]
			var cell := HerbCell.new(herb_type, init_state)
			cell.sprite = _spawn_herb_sprite(r, c)
			_refresh_cell_sprite(cell)
			row.append(cell)
		herbal_fields.append(row)

func _spawn_herb_sprite(r: int, c: int) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.texture = HERB_TEXTURE
	sprite.hframes = 3
	sprite.vframes = 5
	# 把 TileMapLayer 的格子坐标 (12+c, 5+r) 转成精确像素中心
	sprite.position = flower_garden_layer.map_to_local(GRID_ORIGIN + Vector2i(c, r))
	# 图片高 24px、泥土高 16px，用 offset 向上提 6px，同时保留脚底在泥土中心以正确参与 Y-Sort
	sprite.offset = Vector2(0, -6)
	herbs_root.add_child(sprite)
	return sprite

func _refresh_cell_sprite(cell: HerbCell) -> void:
	if cell.sprite == null:
		return
	if cell.herbal == HerbType.EMPTY:
		cell.sprite.visible = false
		return
	cell.sprite.visible = true
	cell.sprite.frame_coords = Vector2i(cell.state, HERB_SPRITE_ROW[cell.herbal])

# ========== 4. 状态机与执行 ==========
func apply_action(target_cell: HerbCell, action: Action) -> void:
	if target_cell.herbal == HerbType.EMPTY:
		return

	# 杂草格：只能除草拔除变成空地，浇水/施肥无效果
	if target_cell.herbal == HerbType.WEED:
		if action == Action.WEED:
			target_cell.herbal = HerbType.EMPTY
			_refresh_cell_sprite(target_cell)
		return

	# 药草格：枯萎 + 浇水 -> 含苞；含苞 + 施肥 -> 绽放；其余误操作 -> 枯萎
	if target_cell.state == HerbState.WITHERED and action == Action.WATER:
		target_cell.state = HerbState.BUDDING
	elif target_cell.state == HerbState.BUDDING and action == Action.FERTILIZE:
		target_cell.state = HerbState.BLOOMING
	else:
		target_cell.state = HerbState.WITHERED
	_refresh_cell_sprite(target_cell)
	
func _cast_magic(cell_pos: Vector2, action: Action) -> void:
	#照蓝图克隆一个实例
	var bolt := MAGIC_BOLT_SCENE.instantiate()

	# 挂到场景树里
	$Objects.add_child(bolt)

	#调用它的方法开始飞
	var from_pos := lumina.position + Vector2(0, -10)
	if action == Action.FERTILIZE:
		await bolt.cast(from_pos, cell_pos, Color("#ffd966"), true)   # 暖金星光（上飘）
	else:
		await bolt.cast(from_pos, cell_pos, Color("#5ce67e"), false)  # 翠绿碎叶（下落）

func _draw_targets() -> void:
	var first := flower_garden_layer.map_to_local(GRID_ORIGIN)
	for index in GRID_SIZE:
		_draw_number(first + Vector2(index * 16, -15), index + 1)
		_draw_number(first + Vector2(-15, index * 16), index + 1)
	if selection.has_area():
		var area := Rect2(Vector2(selection.position) * 16 + first - Vector2(8, 8), Vector2(selection.size) * 16)
		highlights.draw_rect(area, Color(0.5, 0.95, 1, 0.2))
		highlights.draw_rect(area, Color("#95f6ff"), false)
	for pos: Array in highlighted_cells:
		var center := flower_garden_layer.map_to_local(GRID_ORIGIN + Vector2i(pos[1], pos[0]))
		highlights.draw_rect(Rect2(center - Vector2(7, 7), Vector2(14, 14)), highlight_color, false)
	if inspected_cell != NO_CELL:
		var center := flower_garden_layer.map_to_local(GRID_ORIGIN + inspected_cell)
		highlights.draw_rect(Rect2(center - Vector2(8, 8), Vector2(16, 16)), Color.WHITE, false)


func _draw_number(center: Vector2, value: int) -> void:
	var origin := center + Vector2(-6, 3)
	var font := ThemeDB.fallback_font
	highlights.draw_string_outline(font, origin, str(value), HORIZONTAL_ALIGNMENT_CENTER, 12, 8, 3, Color("#293331"))
	highlights.draw_string(font, origin, str(value), HORIZONTAL_ALIGNMENT_CENTER, 12, 8, Color("#f3edce"))


func _run_steps(steps: Array) -> PackedStringArray:
	var step_number := 0
	var report := PackedStringArray()
	for step: Dictionary in steps:
		step_number += 1
		var action_name: String = step.get("action", "")
		var act: Action = ACTION_MAP[action_name]
		highlight_color = ACTION_COLORS[act]
		highlighted_cells = step["cells"]
		highlights.queue_redraw()
		lamp_panel.show_question("第 %d / %d 步 · %s %d 格" % [
			step_number, steps.size(), ACTION_NAMES[act], highlighted_cells.size(),
		])
		await get_tree().create_timer(0.22, false).timeout
		var first: Array = highlighted_cells[0]
		var target := flower_garden_layer.map_to_local(GRID_ORIGIN + Vector2i(first[1], first[0]))
		if act == Action.WATER:
			AudioManager.play_sfx("bottle_shake")
			watering_can_shape.disabled = true
			await watering_can.water_at(target)
		else:
			AudioManager.play_sfx("spell_cast" if act == Action.FERTILIZE else "herb_misc")
			await _cast_magic(target, act)
		if act == Action.FERTILIZE:
			await _overgrow_blossoms()
		report.append(_apply_to_selection(act))
		_refresh_field_status()
	highlighted_cells = []
	highlights.queue_redraw()
	if watering_can.position != watering_can.home_position:
		await watering_can.return_home()
		watering_can_shape.disabled = false
	return report


func _overgrow_blossoms() -> void:
	var blooms: Array[Sprite2D] = []
	for pos: Array in highlighted_cells:
		var cell: HerbCell = herbal_fields[pos[0]][pos[1]]
		if cell.state == HerbState.BLOOMING and cell.herbal not in [HerbType.EMPTY, HerbType.WEED]:
			blooms.append(cell.sprite)
	if blooms.is_empty():
		return
	lamp_panel.show_question("肥料太多，花朵疯长了！")
	var growth := create_tween().set_parallel()
	for flower in blooms:
		growth.tween_property(flower, "scale", Vector2(1.9, 1.9), 0.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		growth.tween_property(flower, "scale", Vector2.ONE, 0.18).set_delay(0.75).from(Vector2(1.9, 1.9))
	await growth.finished


func _apply_to_selection(act: Action) -> String:
	var advanced := 0
	var damaged := 0
	var first_damage := ""
	for pos: Array in highlighted_cells:
		var cell: HerbCell = herbal_fields[pos[0]][pos[1]]
		var before := cell.state
		var was_weed := cell.herbal == HerbType.WEED
		apply_action(cell, act)
		if cell.state != before and cell.state == HerbState.WITHERED:
			damaged += 1
			if first_damage.is_empty():
				first_damage = "%d 行 %d 列的%s原本%s" % [pos[0] + 1, pos[1] + 1, HERB_NAMES[cell.herbal], STATE_NAMES[before]]
		elif cell.state != before or (was_weed and cell.herbal == HerbType.EMPTY):
			advanced += 1
	var result := "%s %d 格，%d 格%s" % [ACTION_NAMES[act], highlighted_cells.size(), advanced, ["转为含苞", "绽放", "拔除了杂草"][act]]
	if act == Action.FERTILIZE and advanced > 0:
		AudioManager.play_sfx("gem_slot", 1.05, -8.0)
	if damaged > 0:
		AudioManager.play_sfx("warn")
		var cause := "疯长后返枯" if act == Action.FERTILIZE else "返枯"
		result += "，%d 格%s（%s）" % [damaged, cause, first_damage]
	var unaffected := highlighted_cells.size() - advanced - damaged
	if unaffected > 0:
		result += "，%d 格无变化" % unaffected
	return result + "。"


func _snapshot() -> Array[HerbCell]:
	var captured: Array[HerbCell] = []
	for row: Array in herbal_fields:
		for cell: HerbCell in row:
			captured.append(HerbCell.new(cell.herbal, cell.state))
	return captured


func _undo_last_cast() -> void:
	if undo_board.is_empty() or applying or resolving or stage_cleared or not lamp_panel.visible or not in_rune_area:
		return
	_clear_selection()
	for r in GRID_SIZE:
		for c in GRID_SIZE:
			var saved := undo_board[r * GRID_SIZE + c]
			var cell: HerbCell = herbal_fields[r][c]
			cell.herbal = saved.herbal
			cell.state = saved.state
			_refresh_cell_sprite(cell)
	undo_board.clear()
	undo_button.hide()
	_refresh_field_status()
	lamp_panel.show_question("田格已恢复到上次施法前。可以修改原指令，重新选择范围。")
	
func is_all_blossom() -> bool:
	for row in herbal_fields:
		for cell: HerbCell in row:
			if cell.herbal == HerbType.EMPTY:
				continue
			if cell.herbal == HerbType.WEED or cell.state != HerbState.BLOOMING:
				return false
	return true

# ========== 5. HUD 与区域交互 ==========
func _lumina_screen_pos() -> Vector2:
	return lumina.get_global_transform_with_canvas().origin

func _handle_selection(event: InputEvent) -> void:
	if event is InputEventMouseMotion and drag_start != NO_CELL:
		_select_area(_cell_at(event.position))
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var pos := _cell_at(event.position)
		if event.pressed and _in_grid(pos) and not lamp_panel.get_global_rect().has_point(event.position):
			_discard_offer()
			lamp_panel.set_submit_enabled(false)
			drag_start = pos
			_select_area(pos)
		elif not event.pressed and drag_start != NO_CELL:
			_select_area(pos)
			drag_start = NO_CELL
			actions_bar.show()
			lamp_panel.show_question("已框选 %d 格。点动作替换输入框中的指令。" % selection.get_area())
		else:
			return
	else:
		return
	get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	# 放在 _input 中，确保光标在 TextEdit 输入框聚焦时按 ESC 也能立即关闭
	if lamp_panel.visible:
		if event.is_action_pressed("ui_cancel"):
			if not applying:
				_close_lamp()
			get_viewport().set_input_as_handled()
		elif in_rune_area and not resolving and not applying and not stage_cleared:
			_handle_selection(event)
		return
	if stele_panel.visible:
		if event.is_action_pressed("ui_cancel") or (event.is_action_pressed("read") and not event.is_echo()):
			stele_panel.close()
			get_viewport().set_input_as_handled()
		return

func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo() or lamp_panel.visible or stele_panel.visible:
		return
	if event.is_action_pressed("interact") and in_rune_area and not stage_cleared:
		stele_panel.close()
		hint_banner.hide()
		lumina.hide_prompt()
		var anchor := Vector2(get_viewport_rect().size.x - lamp_panel.custom_minimum_size.x - 26, _lumina_screen_pos().y)
		lamp_panel.open_near(anchor)
		_slide_camera(6.0)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("read") and in_stele_area:
		lumina.hide_prompt()
		stele_panel.open_near(_lumina_screen_pos(), STELE_TITLE, STELE_TEXT)
		TaskBook.add_clue("stele_garden", STELE_TITLE, STELE_TEXT)
		if not stage_cleared:
			TaskBook.set_objective(OBJECTIVE_READ)
		get_viewport().set_input_as_handled()

func _update_hint() -> void:
	if lamp_panel.visible or stele_panel.visible:
		lumina.hide_prompt()
		hint_banner.hide()
		return
	if stage_cleared:
		lumina.hide_prompt()
		hint_label.text = "星门开启 · 前往星灯藏书阁"
		hint_banner.show()
	elif in_rune_area:
		lumina.hide_prompt()
		hint_label.text = "按 E 召唤灯灵"
		hint_banner.show()
	elif in_stele_area:
		lumina.show_prompt("按 Space 查看石碑")
		hint_banner.hide()
	else:
		lumina.hide_prompt()
		hint_banner.hide()

func _on_rune_area_entered(body: Node2D) -> void:
	if body != lumina:
		return
	in_rune_area = true
	_update_hint()

func _on_rune_area_exited(body: Node2D) -> void:
	if body != lumina:
		return
	in_rune_area = false
	_close_lamp()
	_update_hint()

func _on_stele_area_entered(body: Node2D) -> void:
	if body != lumina:
		return
	in_stele_area = true
	_update_hint()

func _on_stele_area_exited(body: Node2D) -> void:
	if body != lumina:
		return
	in_stele_area = false
	stele_panel.close()
	_update_hint()

func _on_lamp_editing_changed(active: bool) -> void:
	lumina.movement_enabled = not active and not applying and not leaving

func _on_star_gate_exit_entered(body: Node2D) -> void:
	if body == lumina and stage_cleared and not leaving:
		leaving = true
		lumina.movement_enabled = false
		# 穿门由物理回调触发：切换场景必须延后到帧末，避免物理回调内移除碰撞体。
		_go_to_next.call_deferred()


func _go_to_next() -> void:
	if StageFlow.goto_next(self, stage_id):
		return
	# 切关失败：解除过渡锁与状态，保留已通关进度，玩家可再次穿门重试。
	leaving = false
	lumina.movement_enabled = true
	_update_hint()


func _close_lamp() -> void:
	if applying:
		return
	_clear_selection()
	request_id += 1
	resolving = false
	lamp_panel.set_submitting(false)
	undo_button.disabled = false
	lamp_panel.close()
	_slide_camera(0.0)

# ========== 6. 后端通信 ==========
func _export_grid() -> Array:
	var grid: Array = []
	for r in GRID_SIZE:
		for c in GRID_SIZE:
			var cell: HerbCell = herbal_fields[r][c]
			grid.append({
				"row_index": r,
				"col_index": c,
				"herb": HERB_NAMES[cell.herbal],
				"state": STATE_NAMES[cell.state],
			})
	return grid

func _on_instruction_submitted(instruction: String) -> void:
	if stage_cleared or resolving or applying or not in_rune_area or not lamp_panel.visible:
		return
	var command := instruction.strip_edges()
	if command.is_empty():
		lamp_panel.show_question("先说说你要对哪些格子做什么。")
		return

	if GardenLanguage.is_override(command):
		lamp_panel.show_question("只能按你的指令照料田里的药草。")
		return
	_clear_selection()
	var grid := _export_grid()
	# 以当前田格为准，在线、离线都先解释已完成的除草动作。
	if not GardenLanguage.has_weeds(grid) and ("草" in command or "拔" in command):
		var plan := GardenLanguage.parse(command, grid.duplicate(true))
		if plan.get("no_weeds", false):
			lamp_panel.set_title("灯灵 · 检查田格")
			pending_steps = _validated_steps({"intent": "operate", "steps": plan.get("optional_steps", [])})
			if not pending_steps.is_empty():
				pending_command = command
				confirm_button.text = "只执行前 %d 步" % pending_steps.size()
				confirm_button.show()
			lamp_panel.show_feedback(plan.question, lamp_panel.FEEDBACK_COLOR, 18)
			return
	resolving = true
	undo_button.disabled = true
	request_id += 1
	var current_id := request_id
	lamp_panel.set_submitting(true)
	lamp_panel.show_question("正在理解格子范围…")
	var data: Dictionary = {}
	if await ApiClient.is_backend_alive() and current_id == request_id:
		data = await ApiClient.parse_instruction(api_level, command, {"grid": grid})
	if current_id != request_id:
		return
	resolving = false
	var steps := _validated_steps(data)
	var question := _clarifying_question(data)
	if steps.is_empty() and question.is_empty():
		lamp_panel.set_title("灯灵 · 离线规则")
		data = GardenLanguage.parse(command, grid)
		steps = _validated_steps(data)
		question = _clarifying_question(data)
	else:
		lamp_panel.set_title("灯灵 · 在线模型")
	if steps.is_empty():
		lamp_panel.set_submitting(false)
		undo_button.disabled = false
		lamp_panel.show_question(question if not question.is_empty() else "请缩小格子范围，再试一次。")
		return

	await _execute_steps(steps)


func _discard_offer() -> void:
	pending_steps = []
	pending_command = ""
	confirm_button.hide()


func _confirm_steps() -> void:
	if pending_steps.is_empty() or applying or resolving or stage_cleared or not in_rune_area or not lamp_panel.visible:
		return
	if lamp_panel.instruction.text.strip_edges() != pending_command:
		_discard_offer()
		return
	var steps := pending_steps
	_discard_offer()
	lamp_panel.set_submitting(true)
	undo_button.disabled = true
	await _execute_steps(steps)


func _execute_steps(steps: Array) -> void:
	applying = true
	lumina.movement_enabled = false
	undo_board = _snapshot()
	var report := await _run_steps(steps)
	applying = false
	lumina.movement_enabled = not lamp_panel.instruction.has_focus() and not leaving
	lamp_panel.set_submitting(false)
	if is_all_blossom():
		_open_exit()
		undo_board.clear()
		undo_button.hide()
		lamp_panel.set_submit_enabled(false)
		lamp_panel.show_feedback("规则都办妥了。要是能直接读古籍，下次你就不用把规则一条条写给我啦。\n按 Esc 收起面板，穿过北边星门。", lamp_panel.FEEDBACK_COLOR, 37)
		_update_hint()
	else:
		undo_button.show()
		undo_button.disabled = false
		lamp_panel.show_feedback("\n".join(report), lamp_panel.FEEDBACK_COLOR, 50)


func _clarifying_question(data: Dictionary) -> String:
	var value: Variant = data.get("question")
	if data.get("intent") == "clarify" and value is String:
		return value.strip_edges()
	return ""


func _validated_steps(data: Dictionary) -> Array:
	var payload: Variant = data.get("steps")
	if data.get("intent") != "operate" or not payload is Array or payload.size() > 12:
		return []
	var steps: Array = []
	for step: Variant in payload:
		if not step is Dictionary or not ACTION_MAP.has(step.get("action")):
			return []
		var targets: Variant = step.get("cells")
		if not targets is Array or targets.is_empty() or targets.size() > GRID_SIZE * GRID_SIZE:
			return []
		var cells: Array = []
		for pos: Variant in targets:
			if not pos is Array or pos.size() != 2:
				return []
			for index: Variant in pos:
				if (not index is int and not index is float) or index < 0 or index >= GRID_SIZE or index != int(index):
					return []
			var cell := [int(pos[0]), int(pos[1])]
			if cell not in cells:
				cells.append(cell)
		steps.append({"action": step["action"], "cells": cells})
	return steps



func _open_exit() -> void:
	stage_cleared = true
	for cell in FENCE_GATE_CELLS:
		fence.erase_cell(cell)
	star_gate.open()
	TaskBook.set_objective(OBJECTIVE_CLEARED)
