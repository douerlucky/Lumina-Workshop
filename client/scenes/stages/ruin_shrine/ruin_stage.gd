extends Node2D

# ========== 1. 常量、状态变量与节点引用 ==========
const Sorting = preload("res://scripts/crystal_sorting.gd")
const Lumina = preload("res://scenes/player/lumia.gd")
const LampPanel = preload("res://scenes/ui/lamp_panel.gd")
const StelePanel = preload("res://scenes/ui/stele_panel.gd")
const StageFlow = preload("res://scripts/stage_flow.gd")
const OBJECTIVE_START := "去西侧石碑查看石台铭文，再到石台南侧符文按 E 召唤灯灵。"
const OBJECTIVE_READ := "已抄下石台铭文：先红、再蓝、最后绿；同色从小到大。到石台南侧符文按 E 召唤灯灵。"
const OBJECTIVE_CLEARED := "六槽共鸣完成，穿过北侧星门，前往魔药对称花园。"
const STELE_TITLE := "石台铭文"
const COLOR_CLUE := "从左到右，先红、再蓝、最后绿"
const SIZE_CLUE := "同色晶石从小到大"
const STELE_TEXT := COLOR_CLUE + "。\n" + SIZE_CLUE + "。\n\n走到石台南侧的符文，告诉灯灵该怎样摆放。"
const TUNED := Color("#a5f1d5")
const WRONG_COLOR := Color("#ff9b90")
const WRONG_SIZE := Color("#ffcf72")
const MIRROR_LIGHT := Color("#bce9ff")
const CRYSTAL_TEXTURES = {
	"R1": preload("res://assets/props/outdoor_shrine/crystals/r1.png"),
	"R3": preload("res://assets/props/outdoor_shrine/crystals/r3.png"),
	"B1": preload("res://assets/props/outdoor_shrine/crystals/b1.png"),
	"B2": preload("res://assets/props/outdoor_shrine/crystals/b2.png"),
	"G2": preload("res://assets/props/outdoor_shrine/crystals/g2.png"),
	"G3": preload("res://assets/props/outdoor_shrine/crystals/g3.png"),
}

var gate_open: bool = false              # 星门是否已通关开启
var stage_def: Dictionary = {}
var stage_id: String = ""
var api_level: String = ""
var stele_read: bool = false             # 是否读过左侧石碑
var altar_slot_pos: Array[Vector2] = []  # 石台 6 个槽位的固定世界坐标
var altar_order: Array[String] = []      # 当前石台上摆着的晶石（空 = 还在石柱上）
var mirror_order := Sorting.CORRECT_ORDER.duplicate()
var mirror_button := Button.new()
var fly_tween: Tween                     # 控制晶石飞行动画（防止连点打架）
var submission_pending := false
var submission_id := 0
var leaving := false

@onready var lumina: Lumina = $Objects/Lumina
@onready var rune_area: Area2D = $Areas/RuneArea
@onready var stele_area: Area2D = $Areas/SteleArea
@onready var lamp_panel: LampPanel = $HUD/LampPanel
@onready var stele_message: StelePanel = $HUD/SteleMessage
@onready var slot_marks: Node2D = $Objects/Altar/SlotMarks
@onready var objective: Label = $HUD/Journal/Contents/Objective


# ========== 2. 初始化与按键交互 ==========
func _ready() -> void:
	stage_def = StageFlow.def_for_scene(scene_file_path)
	if stage_def.is_empty():
		push_error("ruin_shrine: 当前场景未在 StageFlow 中注册：%s" % scene_file_path)
	stage_id = str(stage_def.get("id", ""))
	api_level = str(stage_def.get("api_level", stage_id))
	# 给 6 根石柱贴上初始晶石
	for index in Sorting.INITIAL_ORDER.size():
		var crystal: Sprite2D = $Objects/Pillars.get_child(index).get_node("Crystal")
		crystal.texture = CRYSTAL_TEXTURES[Sorting.INITIAL_ORDER[index]]

	# 记下石台 6 个槽位的固定世界坐标
	for slot: Sprite2D in $Objects/Altar/Crystals.get_children():
		altar_slot_pos.append(slot.global_position)
		slot.hide()

	mirror_order.reverse()
	mirror_button.text = "翻转镜阵"
	mirror_button.custom_minimum_size.y = 13
	mirror_button.hide()
	mirror_button.pressed.connect(_flip_mirror)
	lamp_panel.instruction.get_parent().add_child(mirror_button)
	lamp_panel.instruction.text_changed.connect(mirror_button.hide)
	lamp_panel.panel_closed.connect(_update_instructions)
	stele_message.panel_closed.connect(_update_instructions)
	slot_marks.draw.connect(_draw_slot_marks)
	lamp_panel.set_title("灯灵 Lv.4 · 自注意力")
	lamp_panel.set_placeholder("想怎么摆？可以分几次告诉我。")
	TaskBook.begin_stage(stage_id, str(stage_def.get("title", "")), OBJECTIVE_START)


func _lumina_screen_pos() -> Vector2:
	return lumina.get_global_transform_with_canvas().origin


func _input(event: InputEvent) -> void:
	if lamp_panel.visible:
		if event.is_action_pressed(&"ui_cancel"):
			_close_lamp_panel()
			get_viewport().set_input_as_handled()
		return
	if stele_message.visible:
		if event.is_action_pressed(&"ui_cancel") or (event.is_action_pressed(&"read") and not event.is_echo()):
			stele_message.close()
			get_viewport().set_input_as_handled()
		return


func _unhandled_input(event: InputEvent) -> void:
	if gate_open or event.is_echo() or lamp_panel.visible or stele_message.visible:
		return
	if event.is_action_pressed(&"interact") and rune_area.overlaps_body(lumina):
		stele_message.close()
		lumina.hide_prompt()
		lamp_panel.set_submitting(false)
		lamp_panel.open_near(_lumina_screen_pos(), "bottom")
	elif event.is_action_pressed(&"read") and stele_area.overlaps_body(lumina):
		stele_read = true
		objective.text = "已抄下铭文\n%s\n%s" % [COLOR_CLUE, SIZE_CLUE]
		lumina.hide_prompt()
		stele_message.open_near(_lumina_screen_pos(), STELE_TITLE, STELE_TEXT, "right")
		TaskBook.add_clue("stele_ruin", STELE_TITLE, STELE_TEXT)
		TaskBook.set_objective(OBJECTIVE_READ)
	else:
		return
	_update_instructions()
	get_viewport().set_input_as_handled()


func _on_interaction_body_entered(body: Node2D) -> void:
	if body == lumina:
		_update_instructions()


func _on_rune_body_exited(body: Node2D) -> void:
	if body == lumina and lamp_panel.is_inside_tree():
		_close_lamp_panel()
		_update_instructions()


func _close_lamp_panel() -> void:
	submission_id += 1
	submission_pending = false
	mirror_button.hide()
	lamp_panel.set_submitting(true)
	lamp_panel.close()
	lamp_panel.clear_preview()
	if not gate_open:
		_return_to_pillars()


func _on_stele_body_exited(body: Node2D) -> void:
	if body == lumina:
		stele_message.close()
		_update_instructions()


func _update_instructions() -> void:
	if gate_open or lamp_panel.visible or stele_message.visible:
		lumina.hide_prompt()
	elif rune_area.overlaps_body(lumina):
		lumina.show_prompt("按 E 召唤灯灵")
	elif stele_area.overlaps_body(lumina):
		lumina.show_prompt("按 Space 查看石碑")
	else:
		lumina.hide_prompt()


# ========== 3. 在线解析与离线规则 ==========
func _on_instruction_submitted(instruction: String) -> void:
	if gate_open or lamp_panel.submit_button.disabled or not lamp_panel.visible or not rune_area.overlaps_body(lumina):
		return
	mirror_button.hide()
	var text := instruction.strip_edges()
	if text.is_empty():
		lamp_panel.show_question("先写下你想让灯灵怎么排列晶石。")
		return

	submission_pending = true
	submission_id += 1
	var request_id := submission_id
	lamp_panel.set_submitting(true)
	lamp_panel.set_title("灯灵")
	lamp_panel.show_question("正在理解指令…")

	var backend_alive := await ApiClient.is_backend_alive()
	if request_id != submission_id:
		return
	var data: Dictionary = {}
	if backend_alive:
		# 场景 id（ruin_shrine）与后端契约的 level_id 不同，统一由 StageFlow 的 api_level 提供。
		data = await ApiClient.parse_instruction(api_level, text, {"current_order": altar_order.duplicate()})
		if request_id != submission_id:
			return

	submission_pending = false
	lamp_panel.set_submitting(false)

	var preview: Variant = data.get("preview_order")
	var question: Variant = data.get("question")
	if data.get("intent") == "sort" and Sorting.is_valid_order(preview):
		lamp_panel.set_title("灯灵 · 试排" if data.get("source") == "local" else "灯灵 · 在线模型")
		var order: Array[String] = []
		order.assign(preview)
		_execute_sort_result(order)
	elif data.get("intent") == "clarify" and question is String and not question.strip_edges().is_empty():
		lamp_panel.set_title("灯灵 · 在线模型")
		lamp_panel.show_question(question)
	else:
		lamp_panel.set_title("灯灵 · 离线规则")
		var parsed := Sorting.parse_instruction(text, altar_order)
		if parsed.has("question"):
			lamp_panel.show_question(parsed["question"])
		else:
			_execute_sort_result(Sorting.build_preview(parsed))


# ========== 4. 核心执行流水线：展示结果 -> 飞上石台 -> 校验通过即开门 ==========
func _execute_sort_result(order: Array[String]) -> void:
	var wrong_slots := Sorting.incorrect_slots(order)
	lamp_panel.show_preview(order, CRYSTAL_TEXTURES, wrong_slots)
	mirror_button.visible = order == mirror_order
	if mirror_button.visible:
		mirror_button.disabled = true
		lamp_panel.show_feedback("镜阵亮了！从右往左读，六颗晶石恰好全对。", MIRROR_LIGHT, 25)
	elif not wrong_slots.is_empty():
		lamp_panel.show_feedback(_describe_alignment(order), lamp_panel.WARNING_COLOR, 36)
	_fly_to_altar(order)

	# 如果全对，等晶石飞落石台后自动开启星门
	if wrong_slots.is_empty():
		gate_open = true
		lamp_panel.set_submit_enabled(false)
		await fly_tween.finished
		$Objects/StarGate.open()
		objective.text = "六槽共鸣 · 穿过北侧星门"
		TaskBook.set_objective(OBJECTIVE_CLEARED)
		lamp_panel.close()
		_update_instructions()


func _flip_mirror() -> void:
	if mirror_button.disabled or not mirror_button.is_visible_in_tree() or altar_order != mirror_order:
		return
	if gate_open or submission_pending or not rune_area.overlaps_body(lumina):
		return
	AudioManager.play_sfx("spell_cast")
	var flipped := altar_order.duplicate()
	flipped.reverse()
	_execute_sort_result(flipped)


# 组内的大小顺序独立计分，即使整组放错位置也能得到反馈。
func _describe_alignment(order: Array[String]) -> String:
	var correct_colors := 0
	var previous_sizes := {}
	var reversed_groups := PackedStringArray()
	for index in order.size():
		var crystal := order[index]
		var color := crystal.left(1)
		var crystal_size := crystal.substr(1).to_int()
		if color == Sorting.CORRECT_ORDER[index].left(1):
			correct_colors += 1
		if crystal_size < previous_sizes.get(color, 0):
			reversed_groups.append(Sorting.COLOR_IDS.find_key(color))
		previous_sizes[color] = crystal_size

	var parts := PackedStringArray()
	if correct_colors < order.size():
		parts.append("× 颜色对了 %d/6 槽。" % correct_colors)
	else:
		parts.append("六槽颜色就位。")
	if reversed_groups.is_empty():
		parts.append("三组的大小方向都对了。")
	else:
		parts.append("＝ %s组的大小顺序反了。" % "、".join(reversed_groups))
	return "\n".join(parts)


func _draw_slot_marks() -> void:
	var mirrored := altar_order == mirror_order
	if mirrored:
		slot_marks.draw_line(Vector2(0, -18), Vector2(0, 10), MIRROR_LIGHT, 1.5)
	for index in altar_order.size():
		var center := slot_marks.to_local(altar_slot_pos[index]) + Vector2(0, 11)
		var crystal := altar_order[index]
		var target := Sorting.CORRECT_ORDER[index]
		slot_marks.draw_circle(center, 4.5, Color("#242536"))
		if mirrored:
			slot_marks.draw_line(center - Vector2(3, 0), center + Vector2(3, 0), MIRROR_LIGHT, 1.5)
			slot_marks.draw_line(center - Vector2(0, 3), center + Vector2(0, 3), MIRROR_LIGHT, 1.5)
		elif crystal == target:
			slot_marks.draw_circle(center, 2.0, TUNED)
		elif crystal.left(1) != target.left(1):
			slot_marks.draw_line(center - Vector2(2, 2), center + Vector2(2, 2), WRONG_COLOR, 1.3)
			slot_marks.draw_line(center + Vector2(-2, 2), center + Vector2(2, -2), WRONG_COLOR, 1.3)
		else:
			slot_marks.draw_line(center + Vector2(-2, -1.5), center + Vector2(2, -1.5), WRONG_SIZE, 1.3)
			slot_marks.draw_line(center + Vector2(-2, 1.5), center + Vector2(2, 1.5), WRONG_SIZE, 1.3)


# ========== 5. 晶石飞行动画（石柱上台 / 内部互换 / 离场归位） ==========
func _fly_to_altar(target_order: Array[String]) -> void:
	slot_marks.hide()
	if fly_tween and fly_tween.is_running():
		fly_tween.kill()
	fly_tween = create_tween().set_parallel(true)

	# 连续提交时从晶石的飞行位置续接，避免先瞬移到上次的目标槽。
	var previous_positions: Array[Vector2] = []
	for slot: Sprite2D in $Objects/Altar/Crystals.get_children():
		previous_positions.append(slot.global_position)

	for index in target_order.size():
		var crystal_id := target_order[index]
		var altar_crystal: Sprite2D = $Objects/Altar/Crystals.get_child(index)
		var start_pos: Vector2

		if altar_order.is_empty():
			var pillar_idx := Sorting.INITIAL_ORDER.find(crystal_id)
			var pillar_crystal: Sprite2D = $Objects/Pillars.get_child(pillar_idx).get_node("Crystal")
			start_pos = pillar_crystal.global_position + pillar_crystal.offset
			pillar_crystal.hide()
		else:
			var old_slot_idx := altar_order.find(crystal_id)
			start_pos = previous_positions[old_slot_idx]

		altar_crystal.show()
		altar_crystal.texture = CRYSTAL_TEXTURES[crystal_id]
		altar_crystal.global_position = start_pos
		fly_tween.tween_property(altar_crystal, "global_position", altar_slot_pos[index], 0.45) \
			.set_delay(index * 0.06) \
			.set_trans(Tween.TRANS_CUBIC) \
			.set_ease(Tween.EASE_OUT)
		var slot_pitch := 0.95 + index * 0.04
		fly_tween.tween_callback(func() -> void:
			AudioManager.play_sfx("gem_slot", slot_pitch, -7.0)
		).set_delay(index * 0.06 + 0.36)

	altar_order = target_order.duplicate()
	fly_tween.chain().tween_callback(func() -> void:
		slot_marks.show()
		slot_marks.queue_redraw()
		if mirror_button.visible:
			mirror_button.disabled = false
	)


func _return_to_pillars() -> void:
	slot_marks.hide()
	if altar_order.is_empty():
		return
	if fly_tween and fly_tween.is_running():
		fly_tween.kill()

	var current_order: Array[String] = altar_order.duplicate()
	altar_order.clear()
	fly_tween = create_tween().set_parallel(true)

	for index in current_order.size():
		var crystal_id: String = current_order[index]
		var pillar_idx := Sorting.INITIAL_ORDER.find(crystal_id)
		var pillar_crystal: Sprite2D = $Objects/Pillars.get_child(pillar_idx).get_node("Crystal")
		var altar_crystal: Sprite2D = $Objects/Altar/Crystals.get_child(index)
		var target_pos := pillar_crystal.global_position + pillar_crystal.offset

		fly_tween.tween_property(altar_crystal, "global_position", target_pos, 0.35) \
			.set_delay(index * 0.04) \
			.set_trans(Tween.TRANS_CUBIC) \
			.set_ease(Tween.EASE_OUT)

	fly_tween.chain().tween_callback(func() -> void:
		for index in Sorting.INITIAL_ORDER.size():
			var altar_crystal: Sprite2D = $Objects/Altar/Crystals.get_child(index)
			altar_crystal.hide()
			altar_crystal.global_position = altar_slot_pos[index]
			var pillar_crystal: Sprite2D = $Objects/Pillars.get_child(index).get_node("Crystal")
			pillar_crystal.show()
	)


# ========== 6. 前往下一处遗迹 ==========
func _on_editing_changed(active: bool) -> void:
	lumina.movement_enabled = not active and not leaving


func _on_exit_body_entered(body: Node2D) -> void:
	if body == lumina and gate_open and not leaving:
		leaving = true
		lumina.hide_prompt()
		lumina.movement_enabled = false
		# 穿门由物理回调触发：切换场景必须延后到帧末，避免物理回调内移除碰撞体。
		_go_to_next.call_deferred()


func _go_to_next() -> void:
	if StageFlow.goto_next(self, stage_id):
		return
	# 切关失败：解除过渡态与移动锁，保留已开门/已通关状态，玩家可再次穿门重试。
	leaving = false
	lumina.movement_enabled = true
	_update_instructions()
