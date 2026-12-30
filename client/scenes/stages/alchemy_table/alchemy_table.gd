extends Node2D

const Cauldron = preload("res://scenes/stages/alchemy_table/cauldron.gd")
const Lumina = preload("res://scenes/player/lumia.gd")
const LampSpirit = preload("res://scenes/props/lamp_spirit.gd")
const LampPanel = preload("res://scenes/ui/lamp_panel.gd")
const StelePanel = preload("res://scenes/ui/stele_panel.gd")
const StageFlow = preload("res://scripts/stage_flow.gd")
const OBJECTIVE_BASE := "和灯灵一起炼出星核，开启北面的星门。灯灵能按描述从高架取药，坩埚的火候由你掌握。"
const OBJECTIVE_SEAL := "基底已成。完成封炉，药液就会凝成星核。炼金书里记着封炉的条件。"
const OBJECTIVE_CORE := "星核已在坩埚中凝成，收取星核即可开启星门。"
const OBJECTIVE_CLEARED := "星门已开，门后是野外晶石阵。"

enum Ingredient { COLD, HEAT, SHADOW, HONEY, STOKE, FIRST_INGREDIENT }

# 炼金书只记载配方的条件。如何向灯灵描述药瓶、如何调温，由玩家判断。
const RECIPE_BASE := (
	"北面的星门需要一枚星核才能开启。\n调好基底，封炉后药液便会凝成星核。\n\n"
	+ "高架上的药瓶，只有灯灵够得着。\n看不懂瓶签，就向它描述药瓶的模样或药性。\n\n"
	+ "基底需要一寒一热两味药液，各一份。\n药液入锅会改变炉温，过冷结冰，过热沸腾。"
)
const RECIPE_SEAL := (
	"基底已成。封炉后，药液将凝成星核。\n收取星核，北面的星门就会开启。\n\n"
	+ "寒药、热药皆可作引，首尾须用同一味。\n两剂之间的醴饧，要借一阵旺火才能化开。\n\n"
	+ "封炉时，每过一道工序，灯灵对首剂的\n记忆就会淡一些。再次唤它，记忆也不会恢复。"
)
const SPIRIT_HOME := Vector2(280, 108)
const COLD := Ingredient.COLD
const HEAT := Ingredient.HEAT
const HONEY := Ingredient.HONEY
const SHADOW := Ingredient.SHADOW
const STOKE := Ingredient.STOKE
const BASE_INGREDIENTS := [COLD, HEAT]
const SEAL_ORDER := [COLD, HONEY, STOKE, Ingredient.FIRST_INGREDIENT]
const RUNE_LABELS := {COLD: "冱冽", HEAT: "熛熇", SHADOW: "黮翳", HONEY: "醴饧", STOKE: "扇火"}
const ID_TO_INGREDIENT := {"cold": COLD, "heat": HEAT, "shadow": SHADOW, "honey": HONEY, "stoke": STOKE}
const INGREDIENT_TO_ID := {COLD: "cold", HEAT: "heat", SHADOW: "shadow", HONEY: "honey", STOKE: "stoke"}
const LIQUID_COLORS := {
	COLD: Color("#7de6fa"), HEAT: Color("#ff7055"), SHADOW: Color("#b38bf2"),
	HONEY: Color("#ffd170"), STOKE: Color("#ffa267"),
}
const SPILLS := {
	COLD: Cauldron.Mishap.FROZEN, HEAT: Cauldron.Mishap.BOILING,
	SHADOW: Cauldron.Mishap.HAUNTED, HONEY: Cauldron.Mishap.STICKY,
}
const SUCCESS_COLOR := Color("#c4f7e0")
const WARNING_COLOR := Color("#ffc48c")

var _base_ingredients: Array[int] = []
var stage_def: Dictionary = {}
var stage_id: String = ""
var api_level: String = ""
var _seal_step := 0
var _first_seal := -1
var _seal_weights: Array = []
var _lost_first_dose := false
var _orders: Array[Dictionary] = []
var _delivery := -1
var _flight: Tween
var _match_label := ""
var _temperature := 0
var _rescue := -1
var _ghost_helped := false
var _submitting := false
var _request_id := 0
var service := preload("res://scenes/ui/service_button.gd").new()
var _cleared := false
var _transition_pending := false

@onready var lumina: Lumina = $Objects/Lumina
@onready var carried_bottle: Sprite2D = $Objects/Lumina/CarriedBottle
@onready var recipe: Area2D = $Objects/Recipe
@onready var station: Area2D = $Objects/Station
@onready var cauldron: Cauldron = $Objects/Station/Liquid
@onready var gate: Node2D = $Objects/StarGate
@onready var core: Sprite2D = $Objects/Station/AttentionCore
@onready var pickup: Area2D = $Objects/Station/Pickup
@onready var action: PanelContainer = $HUD/Action
@onready var recipe_title: Label = $Objects/Recipe/RecipeTitle
@onready var lamp: LampPanel = $HUD/LampPanel
@onready var stele: StelePanel = $HUD/StelePanel
@onready var status: Label = $HUD/Progress/Status
@onready var goal: Label = $HUD/RecipeCard/Lines/Goal
@onready var match_info: Label = $HUD/RecipeCard/Lines/Match
@onready var reading: Label = $HUD/Heat/Lines/Reading
@onready var gauge: HBoxContainer = $HUD/Heat/Lines/Gauge
@onready var spirit: LampSpirit = $Objects/Spirit
@onready var delivery_bottle: Sprite2D = $Objects/Spirit/Delivery
@onready var supplies := {
	COLD: $Objects/Supplies/Cold, HEAT: $Objects/Supplies/Heat,
	SHADOW: $Objects/Supplies/Shadow, HONEY: $Objects/Supplies/Honey,
}


func _ready() -> void:
	stage_def = StageFlow.def_for_scene(scene_file_path)
	if stage_def.is_empty():
		push_error("alchemy_table: 当前场景未在 StageFlow 中注册：%s" % scene_file_path)
	stage_id = str(stage_def.get("id", ""))
	api_level = str(stage_def.get("api_level", stage_id))
	carried_bottle.hide()
	lamp.custom_minimum_size.x = 186.0
	lamp.instruction.custom_minimum_size.y = 30.0
	lamp.instruction.add_theme_font_size_override(&"font_size", 9)
	lamp.feedback.add_theme_font_size_override(&"font_size", 8)
	lamp.submit_button.add_theme_font_size_override(&"font_size", 8)
	lamp.set_title("灯灵 Lv.3 · 语义向量核")
	lamp.set_placeholder("用自己的话描述想取的药瓶")
	lamp.submit_button.get_parent().add_child(service)
	lamp.submit_button.get_parent().move_child(service, lamp.submit_button.get_index())
	service.reconnected.connect(_service_ready)
	# 两页均按相同的行宽排版，首次打开时就按实际行数计算面板高度。
	stele.body_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	stele.custom_minimum_size.x = 210.0
	stele.title_label.add_theme_font_size_override(&"font_size", 11)
	stele.title_label.add_theme_color_override(&"font_color", Color("#ffdf99"))
	stele.body_label.add_theme_font_size_override(&"font_size", 9)

	lamp.instruction_submitted.connect(_submit)
	lamp.panel_closed.connect(_panel_closed)
	stele.panel_closed.connect(_panel_closed)
	var areas := [recipe, station, pickup]
	areas.append_array(supplies.values())
	for area: Area2D in areas:
		area.body_entered.connect(_interaction_changed)
		area.body_exited.connect(_interaction_changed)
	gate.exit_entered.connect(_exit_entered)
	for ingredient: int in supplies:
		var label: Label = supplies[ingredient].get_node("Name")
		label.text = RUNE_LABELS[ingredient]
		label.add_theme_font_size_override("font_size", 6)
	TaskBook.begin_stage(stage_id, str(stage_def.get("title", "")), OBJECTIVE_BASE)
	_refresh_prompt()


func _input(event: InputEvent) -> void:
	if lamp.visible:
		if event.is_action_pressed(&"ui_cancel"):
			# 立即使旧响应失效，淡出结束前仍禁用提交。
			_request_id += 1
			lamp.close()
			get_viewport().set_input_as_handled()
		return
	if stele.visible:
		if event.is_action_pressed(&"ui_cancel") or (event.is_action_pressed(&"read") and not event.is_echo()):
			stele.close()
			get_viewport().set_input_as_handled()
		return


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo() or lamp.visible or stele.visible or _cleared:
		return
	var at_pot := station.overlaps_body(lumina)
	if event.is_action_pressed(&"ui_cancel") and _delivery >= 0:
		_orders.clear()
		_put_away()
	elif at_pot and not _brew_ready() and (
		event.is_action_pressed(&"heat_up") or event.is_action_pressed(&"item_action")
	):
		# R（heat_up）扇火升温；Q（item_action）降温。
		_control_heat(event.is_action_pressed(&"heat_up"))
	elif event.is_action_pressed(&"read") and recipe.overlaps_body(lumina):
		var screen_position := lumina.get_global_transform_with_canvas().origin
		var base_ready := _base_ingredients.size() == BASE_INGREDIENTS.size()
		var title := "封炉配方" if base_ready else "基底配方"
		var body := RECIPE_SEAL if base_ready else RECIPE_BASE
		stele.open_near(screen_position, title, body)
		# 已读配方自动归档进魔女手账；轻提示会等配方石碑关闭后再弹出。
		TaskBook.add_clue("recipe_seal" if base_ready else "recipe_base", title, body)
		lumina.movement_enabled = false
	elif event.is_action_pressed(&"interact"):
		if at_pot or (_brew_ready() and pickup.overlaps_body(lumina)):
			_operate_cauldron()
		elif _nearby_bottle() >= 0:
			lumina.show_prompt("药架太高，只有灯灵够得着")
			get_viewport().set_input_as_handled()
			return
		else:
			return
	else:
		return
	_refresh_prompt()
	get_viewport().set_input_as_handled()


func _can_order() -> bool:
	return not _brew_ready() and _delivery < 0 and cauldron.mishap == Cauldron.Mishap.NONE and not _submitting


# 灯灵面板统一由「靠近坩埚按 E」打开；F 已让位给全局魔女手账（TaskBook）。
func _open_lamp() -> void:
	lamp.clear_preview()
	lamp.submit_button.text = "取药  Enter"
	lamp.open_near(Vector2(222, 170), "left")
	lamp.instruction.select_all()
	lamp.show_question("我记不清首剂了。你还记得它的样子吗？" if _lost_first_dose else "你要的药，是什么样的？")
	lumina.movement_enabled = false


func _service_ready() -> void:
	if lamp.visible and not _submitting:
		lamp.show_question("已连上灯灵，可以提交取药指令了。")
		lamp.instruction.grab_focus()


func _connection_failed() -> void:
	service.show_disconnected()
	lamp.show_feedback("还没连上灯灵。指令已保留，连接后再试。", WARNING_COLOR, 32)
	lamp.submit_button.text = "重试取药"


func _panel_closed() -> void:
	if _submitting:
		_request_id += 1
		_submitting = false
		lamp.set_submitting(false)
		lamp.clear_preview()
	lumina.movement_enabled = not _transition_pending
	_refresh_prompt()


func _interaction_changed(body: Node2D) -> void:
	if body == lumina:
		_refresh_prompt()


func _nearby_bottle() -> int:
	var bottle := -1
	var distance := INF
	for ingredient: int in supplies:
		var area: Area2D = supplies[ingredient]
		if area.overlaps_body(lumina):
			var current := lumina.global_position.distance_squared_to(area.global_position)
			if current < distance:
				bottle = ingredient
				distance = current
	return bottle


func _refresh_prompt() -> void:
	lumina.hide_prompt()
	action.hide()
	$HUD/Progress.hide()
	status.text = ""
	_update_gauge()
	_update_goal()
	var at_book := recipe.overlaps_body(lumina) and not _cleared and not stele.visible
	recipe_title.text = "空格  读炼金书" if at_book else "炼金书"
	recipe_title.position.y = -55 if at_book else 3
	if _cleared or stele.visible or lamp.visible:
		return
	if station.overlaps_body(lumina) or (_brew_ready() and pickup.overlaps_body(lumina)):
		_show_station_hint()
	elif at_book:
		if _base_ingredients.size() < BASE_INGREDIENTS.size():
			_message("和灯灵一起，在坩埚里炼出能开启星门的星核。")
		elif not _brew_ready():
			_message("炼金书翻到了「封炉配方」。")
	elif _nearby_bottle() >= 0:
		_message("药架太高，够不着。灯灵在坩埚旁等你描述想取的药瓶。")


func _cue(text: String) -> void:
	$HUD/Action/Label.text = text
	action.reset_size()
	# 站在锅后收星核时，把按键提示挪到锅下，避开人物和奖励。
	var behind := lumina.position.y < 130 and absf(lumina.position.x - station.position.x) < 42
	action.position = Vector2(roundf(station.position.x - action.size.x / 2), 167 if behind else 72)
	action.show()


func _update_goal() -> void:
	# 空闲时显示下次嘱托可用的首剂记忆，取药时显示这次解析的实际结果。
	match_info.text = _match_label
	if _match_label.is_empty() and _first_seal >= 0 and not _brew_ready() and _seal_step < _seal_weights.size():
		match_info.text = "首剂记忆  %d%%" % roundi(float(_seal_weights[_seal_step]) * 100.0)
	match_info.visible = not match_info.text.is_empty()
	match_info.modulate = WARNING_COLOR if _lost_first_dose else Color.WHITE
	if _cleared:
		goal.text = "星门开启"
	elif _brew_ready():
		goal.text = "星核成形 · 等待收取"
	elif _base_ingredients.size() < BASE_INGREDIENTS.size():
		goal.text = "炼出星核 · 基底 %d/%d" % [_base_ingredients.size(), BASE_INGREDIENTS.size()]
	else:
		goal.text = "炼出星核 · 封炉 %d/%d" % [_seal_step, SEAL_ORDER.size()]
	$HUD/RecipeCard.reset_size()


func _update_gauge() -> void:
	$HUD/Heat.visible = not _brew_ready()
	reading.text = ["低温", "温和", "旺火"][_temperature + 1]
	if cauldron.mishap == Cauldron.Mishap.FROZEN:
		reading.text = "结冰"
	elif cauldron.mishap == Cauldron.Mishap.BOILING:
		reading.text = "沸腾"
	for i in 3:
		gauge.get_child(i + 1).modulate.a = 1.0 if i == _temperature + 1 else 0.2


func _show_station_hint() -> void:
	match cauldron.mishap:
		Cauldron.Mishap.FROZEN:
			_cue("R  融冰")
			_message("炉温太低，药液结冰了。" if _rescue >= 0 else "药液结冰了，这味药没能融入配方。", true)
			return
		Cauldron.Mishap.BOILING:
			_cue("Q  降温")
			_message("炉温太高，药液沸腾了。" if _rescue >= 0 else "药液沸腾了，这味药没能融入配方。", true)
			return
		Cauldron.Mishap.HAUNTED:
			if _lost_first_dose:
				_cue("E  搅散影尘")
				_message("小幽灵从锅里探出头来。「这可不是你最初那瓶呀！」", true)
			else:
				_cue("E  搅拌" if _ghost_helped else "E  求助")
				_message("小幽灵睡着了，影尘还浮在锅里。" if _ghost_helped else "黮翳里钻出了一只小幽灵！", true)
			return
		Cauldron.Mishap.STICKY:
			_cue("E  搅拌")
			_message("醴饧粘在了锅底。", true)
			return
	if _brew_ready():
		_cue("E  收取星核")
	elif _delivery >= 0:
		var bottle: String = RUNE_LABELS[_delivery]
		if _flight:
			_cue("取药中")
			if _lost_first_dose:
				_message("灯灵在药架前转了一圈。「最初那瓶……是哪一瓶来着？」", true)
			else:
				_message("灯灵正飞去取「%s」。" % bottle)
		else:
			_cue("E  入锅")
			if _lost_first_dose:
				_message("灯灵忘了首剂，错拿了「%s」。　Esc 退回" % bottle, true)
			else:
				_message("灯灵带回了「%s」。　Esc 退回" % bottle)
	elif _needs_fire():
		_cue("E  照看炉火")
		_message("醴饧沉在锅底，还没化开。")
	else:
		_cue("E  唤灯灵")
		if _base_ingredients.is_empty():
			_message("炼出星核，才能开启北面的星门。炼金书里记着配方。")
		elif _base_ingredients.size() == BASE_INGREDIENTS.size() and _seal_step == 0:
			_message("基底已成，炼金书翻到了「封炉配方」。")


func _message(text: String, warning := false) -> void:
	status.text = text
	status.modulate = WARNING_COLOR if warning else SUCCESS_COLOR
	$HUD/Progress.show()


func _operate_cauldron() -> void:
	if _flight:
		return
	if _brew_ready():
		_collect_core()
	elif cauldron.mishap != Cauldron.Mishap.NONE:
		if cauldron.mishap in [Cauldron.Mishap.HAUNTED, Cauldron.Mishap.STICKY]:
			_recover_batch()
	elif _delivery >= 0:
		var ingredient := _delivery
		AudioManager.play_sfx("bottle_shake")
		_animate_pour(ingredient, delivery_bottle.global_position)
		_put_away()
		_mix(ingredient)
	elif _needs_fire():
		_control_heat(true)
	else:
		_open_lamp()


func _put_away() -> void:
	if _flight:
		_flight.kill()
		_flight = null
	spirit.recall()
	_match_label = ""
	_delivery = -1
	delivery_bottle.hide()


func _animate_pour(ingredient: int, origin: Vector2) -> void:
	var bottle := Sprite2D.new()
	bottle.texture = supplies[ingredient].get_node("Bottle").texture
	bottle.scale = Vector2(0.65, 0.65)
	bottle.z_index = 2
	add_child(bottle)
	bottle.global_position = origin
	var pour := create_tween().set_parallel()
	pour.tween_property(bottle, "global_position", cauldron.global_position, 0.24).set_ease(Tween.EASE_OUT)
	pour.tween_property(bottle, "rotation", 1.7, 0.24)
	pour.chain().tween_callback(bottle.queue_free)


func _needs_fire() -> bool:
	return (
		_base_ingredients.size() == BASE_INGREDIENTS.size()
		and _seal_step < SEAL_ORDER.size()
		and SEAL_ORDER[_seal_step] == STOKE
	)


func _brew_ready() -> bool:
	return _seal_step == SEAL_ORDER.size()


func _expects_ingredient(ingredient: int) -> bool:
	if _base_ingredients.size() < BASE_INGREDIENTS.size():
		return ingredient in BASE_INGREDIENTS and ingredient not in _base_ingredients
	if _seal_step == 0:
		return ingredient in BASE_INGREDIENTS
	return not _brew_ready() and ingredient == _next_ingredient()


func _next_ingredient() -> int:
	if _base_ingredients.is_empty():
		return COLD
	if _base_ingredients.size() == 1:
		return HEAT if COLD in _base_ingredients else COLD
	var step: int = SEAL_ORDER[_seal_step]
	return _first_seal if step == Ingredient.FIRST_INGREDIENT else step


func _control_heat(warm: bool) -> void:
	AudioManager.play_sfx("spell_fire" if warm else "spell_cool")
	if cauldron.mishap != Cauldron.Mishap.NONE:
		if (warm and cauldron.mishap == Cauldron.Mishap.FROZEN) or (not warm and cauldron.mishap == Cauldron.Mishap.BOILING):
			_recover_batch()
		return
	_temperature = 1 if warm else -1
	if warm and _needs_fire() and _delivery < 0:
		_advance(STOKE)
	elif warm:
		cauldron.stoke(LIQUID_COLORS[STOKE])
	else:
		cauldron.stir()


func _mix(ingredient: int) -> void:
	# 冷热药液会把炉温推过两格，调温能避免结冰或沸腾。
	var correct := _expects_ingredient(ingredient)
	var change := 0
	if ingredient == COLD:
		change = -2
	elif ingredient == HEAT:
		change = 2
	var result := _temperature + change
	_temperature = clampi(result, -1, 1)
	if not correct or abs(result) > 1:
		_rescue = ingredient if correct else -1
		if not correct:
			_orders.clear()
		AudioManager.play_sfx("slime", 0.85)
		cauldron.spill(SPILLS[ingredient])
		return
	_advance(ingredient)


func _recover_batch() -> void:
	AudioManager.play_sfx("bottle_shake")
	var haunted := cauldron.mishap == Cauldron.Mishap.HAUNTED
	cauldron.recover()
	cauldron.stir()
	_temperature = 0
	# 遗忘造成的误投只清掉影尘，保留进度，不消耗主动召唤小幽灵的求助机会。
	if haunted and not _ghost_helped and not _lost_first_dose:
		_ghost_helped = true
		_advance(_next_ingredient())
	elif _rescue >= 0:
		var saved := _rescue
		_rescue = -1
		_advance(saved)


func _advance(ingredient: int) -> void:
	if _base_ingredients.size() < BASE_INGREDIENTS.size():
		_base_ingredients.append(ingredient)
		if _base_ingredients.size() == BASE_INGREDIENTS.size():
			lamp.set_title("灯灵 Lv.3 · 封炉与记忆衰减")
			TaskBook.set_objective(OBJECTIVE_SEAL)
	else:
		if _seal_step == 0:
			_first_seal = ingredient
		_seal_step += 1
	if ingredient == STOKE:
		_temperature = 1
		cauldron.stoke(LIQUID_COLORS[STOKE])
	else:
		AudioManager.play_sfx("slime", 1.1, -8.0)
		cauldron.react(LIQUID_COLORS[ingredient])
		cauldron.stir()
	if _brew_ready():
		_orders.clear()
		_reveal_core()
	else:
		_dispatch_next()


func _format_scores(scores: Dictionary) -> String:
	if scores.is_empty():
		return ""
	var parts: Array[String] = []
	for id: String in ["cold", "heat", "shadow", "honey"]:
		if scores.has(id):
			var ing: int = ID_TO_INGREDIENT[id]
			parts.append("%s %.2f" % [RUNE_LABELS[ing], float(scores[id])])
	if parts.size() == 4:
		return "余弦　%s　%s\n　　　%s　%s" % parts
	return "余弦　" + "　".join(parts)


func _submit(raw_instruction: String) -> void:
	if not _can_order() or not lamp.visible or not station.overlaps_body(lumina):
		return
	var text := raw_instruction.strip_edges()
	if text.is_empty():
		lamp.show_question("想拿哪瓶？可以说颜色、味道、冷热或形状。")
		return

	_request_id += 1
	var current_id := _request_id
	_submitting = true
	lamp.set_submitting(true)
	lamp.submit_button.text = "取药  Enter"
	lamp.show_question("正在连接灯灵…")
	var connected: bool = await service.check_connection()
	if current_id != _request_id or not lamp.visible:
		return
	if not connected:
		_submitting = false
		lamp.set_submitting(false)
		_connection_failed()
		return
	lamp.show_feedback("正在辨认药瓶，首次加载可能较慢。\n按 Esc 取消，指令会保留。", lamp.FEEDBACK_COLOR, 34)

	# 只按已完成的封炉工序计数，含手动扇火。开关面板、退回错药和重试都不改变距离。
	var extra: Dictionary = {}
	if _first_seal >= 0 and INGREDIENT_TO_ID.has(_first_seal):
		extra["first_potion"] = INGREDIENT_TO_ID[_first_seal]
		extra["first_potion_distance"] = _seal_step

	var res: Dictionary = await ApiClient.parse_instruction(api_level, text, extra)
	if current_id != _request_id:
		return
	_submitting = false
	lamp.set_submitting(false)
	if not lamp.visible:
		return

	if res.has("error"):
		if res.get("code") == "network" and not res.get("timed_out", false):
			_connection_failed()
		else:
			lamp.show_feedback(str(res["error"]), WARNING_COLOR, 52)
		return

	# 显示四瓶药的匹配分数，不根据配方替玩家补全指令。
	if res.get("ambiguous", false):
		var msg := str(res.get("question", "可以描述一下颜色、味道或形状吗？"))
		var score_line := _format_scores(res.get("scores", {}))
		if not score_line.is_empty():
			msg += "\n" + score_line
		lamp.show_feedback(msg, WARNING_COLOR, 46)
		return

	var actions: Array = res.get("actions", [])
	var clauses: Array = res.get("clauses", [])
	var weights: Array = res.get("weights", [])
	var first_weights: Array = res.get("first_weights", [])
	var step_scores: Array = res.get("step_scores", [])
	var forgotten_steps := PackedInt32Array(res.get("forgotten_steps", []))
	if actions.is_empty():
		lamp.show_feedback("灯灵没听出具体动作，换个说法试试？", WARNING_COLOR, 40)
		return

	_seal_weights = res.get("seal_weights", [])
	_orders.clear()
	for i in actions.size():
		var act_id: String = str(actions[i])
		if not ID_TO_INGREDIENT.has(act_id):
			continue
		var ing: int = ID_TO_INGREDIENT[act_id]
		var phrase: String = str(clauses[i]) if i < clauses.size() else text
		var sim := -1.0
		if i < step_scores.size() and step_scores[i] is Dictionary and step_scores[i].has(act_id):
			sim = float(step_scores[i][act_id])
		var first_w: float = float(weights[0]) if not weights.is_empty() else 1.0
		if i < first_weights.size():
			first_w = float(first_weights[i])
		_orders.append({
			"ingredient": ing,
			"phrase": phrase,
			"similarity": sim,
			"forgotten": i in forgotten_steps,
			"first_weight": first_w,
		})

	lamp.clear_preview()
	lamp.instruction.clear()
	_dispatch_next()
	lamp.close()
	_refresh_prompt()


func _dispatch_next() -> void:
	if _orders.is_empty():
		return
	var action: Dictionary = _orders.pop_front()
	var ingredient: int = action["ingredient"]
	if ingredient == STOKE:
		if _needs_fire():
			_advance(STOKE)
		else:
			_control_heat(true)
			_dispatch_next()
		return
	var phrase: String = str(action["phrase"]).replace("\n", " ").replace("\r", " ")
	if phrase.length() > 9:
		phrase = phrase.left(8) + "…"
	_lost_first_dose = action.get("forgotten", false)
	if _lost_first_dose:
		var pct := roundi(float(action.get("first_weight", 0.0)) * 100.0)
		_match_label = "首剂记忆  %d%% · 已遗忘" % pct
	else:
		_match_label = "%s → %s" % [phrase, RUNE_LABELS[ingredient]]
		var sim := float(action.get("similarity", -1.0))
		if sim >= 0.0:
			_match_label += " · 余弦 %.2f" % sim
	_send_spirit(ingredient)


func _send_spirit(ingredient: int) -> void:
	spirit.begin_action()
	_delivery = ingredient
	var bottle: Sprite2D = supplies[ingredient].get_node("Bottle")
	delivery_bottle.texture = bottle.texture
	delivery_bottle.modulate = Color.WHITE
	var pickup := bottle.global_position - Vector2(0, 12)
	_flight = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_flight.tween_property(spirit, "position", pickup, 0.48)
	_flight.tween_callback(func() -> void:
		AudioManager.play_sfx("bottle_open")
		delivery_bottle.show()
	)
	_flight.tween_interval(0.12)
	_flight.tween_property(spirit, "position", SPIRIT_HOME, 0.54)
	_flight.finished.connect(_on_delivery_arrived)


func _on_delivery_arrived() -> void:
	_flight = null
	_refresh_prompt()


func _reveal_core() -> void:
	AudioManager.play_sfx("gem_core")
	cauldron.react(Color("#ffe19a"))
	core.show()
	var reveal := create_tween()
	reveal.tween_property(core, "position:y", core.position.y - 11.0, 0.48).set_trans(Tween.TRANS_SINE)
	lamp.set_submit_enabled(false)
	TaskBook.set_objective(OBJECTIVE_CORE)


func _collect_core() -> void:
	_cleared = true
	core.hide()
	carried_bottle.hide()
	gate.open()
	TaskBook.set_objective(OBJECTIVE_CLEARED)


func _exit_entered(body: Node2D) -> void:
	if body == lumina and _cleared and not _transition_pending:
		_transition_pending = true
		lumina.movement_enabled = false
		# 穿门由物理回调触发：切换场景必须延后到帧末，避免物理回调内移除碰撞体。
		_go_to_next.call_deferred()


func _go_to_next() -> void:
	if StageFlow.goto_next(self, stage_id):
		return
	# 切关失败：解除过渡锁并恢复提示，不丢关卡状态，玩家可再次穿门。
	_transition_pending = false
	lumina.movement_enabled = true
	_refresh_prompt()
