extends Node2D

# ========== 1. 常量与场景资源 ==========
const WaterCollision = preload("res://assets/tilesets/swan_lake/swan_lake_water.tres")
const Orchid = preload("res://assets/props/moonlit_swan_lake/sliced/orchid_blooming.png")
const WiltedOrchid = preload("res://assets/props/moonlit_swan_lake/sliced/orchid_wilted.png")
const StageFlow = preload("res://scripts/stage_flow.gd")
const OBJECTIVE_SHORE := "到南岸码头按 E 唤灯灵，拼出能唤来天鹅的咒语。"
const OBJECTIVE_GOOSE := "先向下退回岸上，再向右引大鹅踩金盘。安抚后回码头重新拼词。"
const OBJECTIVE_GOOSE_SOOTHED := "大鹅已安抚。回码头拼「天鹅」或「白色的天鹅」，唤天鹅渡湖。"
const OBJECTIVE_MOORING := "天鹅已靠岸，按 E 登上天鹅，前往湖心岛。"
const OBJECTIVE_ISLAND := "在湖心岛的星核旁按 E 取出统计序列核，升起北岸木桥。"
const OBJECTIVE_NORTH := "到北岸：照料门前兰花，再拉开石门把手（北岸符文旁按 E 唤灯灵）。"
const OBJECTIVE_COMPLETE := "石门已开，向北穿过星门，前往微光炼金台。"
const SOUTH_STELE := "码头按 E 唤灯灵。天鹅能载你上岛，大白鹅能踩下东边的金盘。\n\n旧词典总挑最长的词。「白天鹅」和「天鹅」会叫来同一只鸟吗？"
const NORTH_STELE := "照料门前的兰花，再拉开石门把手。北岸符文旁的灯灵会帮忙。\n\n花牌上只剩 jiao shui。装上统计序列核后，灯灵会比较它和「兰花」的搭配。"
const PIER := Vector2(240, 213)
const ISLAND := Vector2(235, 123)  # 登岛落脚点，沿星核台左侧直通北岸木桥
const BRIDGE_CELLS := [Vector2i(14, 4), Vector2i(15, 4)]
const SWAN_MOORING := Vector2(206, 209)  # 天鹅停靠点：码头左侧水面，不压住码头和玩家
const SWAN_LANDING := Vector2(235, 142)  # 天鹅下客点：湖心岛南侧水面（岛岸南缘约 y=128）
const SWAN_SEAT := Vector2(-4, 2)
const SOUTH_BANK_Y := 224
const PIER_ENTRY := Vector2(240, 233)
const ORCHID_ROOT := Vector2(0, 9)
const SOOTHE_HINT := "大鹅已安抚 · 回码头改拼「白色的天鹅」"
const GOOSE_ROUTE := "按 Esc 收起字牌，先向下回岸上，再向右引大鹅踩金盘。"

const SOUTH_TILES: Array[String] = ["呼", "唤", "白", "色", "的", "天", "鹅", "渡", "湖"]
const NORTH_TILES: Array[String] = ["给", "兰", "花", "jiao shui", "拉", "开", "石", "门", "把", "手"]

enum Phase { SHORE, MOORING, ISLAND, NORTH_BANK, COMPLETE }

# ========== 2. 节点引用与状态 ==========
@onready var lumina = $Objects/Lumina
@onready var word_panel = $HUD/WordTilePanel
@onready var stele = $HUD/StelePanel
@onready var direction: PanelContainer = $HUD/Direction
@onready var gate = $Objects/StarGate
@onready var south_rune: Area2D = $Areas/RuneArea2
@onready var north_rune: Area2D = $Areas/RuneArea
@onready var flower_runes: Array[Area2D] = [$Areas/FlowerRune, $Areas/RightFlowerRune]
@onready var south_stele: Area2D = $Areas/SteleArea2
@onready var north_stele: Area2D = $Areas/SteleArea
@onready var core_area: Area2D = $Areas/CoreArea
@onready var swan: AnimatedSprite2D = $Objects/Swans/SwanGlide
@onready var goose: AnimatedSprite2D = $Objects/Swans/Goose
@onready var plate: Sprite2D = $GroundDecor/GoosePlate
@onready var glue_jar: Sprite2D = $Objects/Props/GlueJar
@onready var spills: Array[Sprite2D] = [$GroundDecor/Spills/Left, $GroundDecor/Spills/Right]
@onready var walk_speed: int = lumina.speed
@onready var run_bonus: int = lumina.speed_up
@onready var lighting: CanvasModulate = $Lighting
@onready var orchids: Array[Sprite2D] = [$Objects/Props/OrchidWilted, $Objects/Props/OrchidWilted2]

var phase := Phase.SHORE
var stage_def: Dictionary = {}
var stage_id: String = ""
var api_level: String = ""
var in_motion := false
var _request_id := 0
var goose_appeared := false
var goose_soothed := false
var handle_pulled := false
var flowers_watered := false
var changing_scene := false
var goose_time := 0.0
var whistle_target := Vector2.INF
var water_collision := TileMapLayer.new()
var light_tween: Tween   # 记住当前正在播的昼夜渐变，防止重复触发时打架
var bloom: Tween


# ========== 3. 初始化 ==========
func _ready() -> void:
	stage_def = StageFlow.def_for_scene(scene_file_path)
	if stage_def.is_empty():
		push_error("swan_lake: 当前场景未在 StageFlow 中注册：%s" % scene_file_path)
	stage_id = str(stage_def.get("id", ""))
	api_level = str(stage_def.get("api_level", stage_id))
	_add_water_collision()
	plate.draw.connect(_draw_plate)
	north_rune.get_node("RuneSprite").hide()
	# Props 有自己的局部偏移。胶水、交互区和花根共用世界坐标。
	for i in orchids.size():
		var base := orchids[i].global_position + ORCHID_ROOT
		spills[i].global_position = base
		flower_runes[i].global_position = base
		flower_runes[i].get_node("RuneSprite").hide()
	glue_jar.global_position = spills[1].global_position + Vector2(14, -7)

	word_panel.setup("灯灵 Lv.1 · FMM 词典核｜点字牌拼出咒语", SOUTH_TILES)
	word_panel.instruction_submitted.connect(_on_instruction)
	word_panel.panel_closed.connect(_on_panel_closed)
	stele.panel_closed.connect(_update_prompt)
	for area in [south_rune, north_rune, south_stele, north_stele, core_area] + flower_runes:
		area.body_entered.connect(_on_area_entered)
		area.body_exited.connect(_on_area_exited.bind(area))
	gate.exit_entered.connect(_on_gate_entered)
	swan.play(&"idle_float")
	TaskBook.begin_stage(stage_id, str(stage_def.get("title", "")), OBJECTIVE_SHORE)
	_update_prompt()


func _add_water_collision() -> void:
	var water: TileMapLayer = $Tiles/Lake
	var grass: TileMapLayer = $Tiles/Grass
	water_collision.tile_set = WaterCollision
	water_collision.hide()
	$Tiles.add_child(water_collision)
	for cell in water.get_used_cells():
		# 南岸码头始终可走。湖心岛北侧的桥在取核后才升起。
		var pier := cell.x in [14, 15] and cell.y == 13
		if not pier and grass.get_cell_source_id(cell) == -1:
			water_collision.set_cell(cell, 0, Vector2i.ZERO)


func _draw() -> void:
	if is_instance_valid(lighting) and lighting.color.r > 0.8:
		return
	for index in 12:
		var point := Vector2(235 + 5 * sin(index * 0.54), 136 + index * 6)
		draw_circle(point, 1.15, Color(0.68, 0.91, 1, 0.48))


# ========== 4. 输入与区域交互 ==========
func _input(event: InputEvent) -> void:
	if word_panel.visible:
		if event.is_action_pressed(&"ui_cancel"):
			word_panel.close()
			get_viewport().set_input_as_handled()
		return
	if stele.visible:
		if event.is_action_pressed(&"ui_cancel") or (event.is_action_pressed(&"read") and not event.is_echo()):
			stele.close()
			get_viewport().set_input_as_handled()
		return


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo() or in_motion or word_panel.visible or stele.visible:
		return
	if event.is_action_pressed(&"read"):
		if south_stele.overlaps_body(lumina):
			_show_stele("south_stele", "南岸航标", SOUTH_STELE)
		elif north_stele.overlaps_body(lumina):
			_show_stele("north_stele", "北岸碑文", NORTH_STELE)
		else:
			return
	elif not event.is_action_pressed(&"interact"):
		return
	elif _can_use_lamp():
		stele.close()
		lumina.hide_prompt()
		lumina.movement_enabled = false
		word_panel.open_near(_screen_pos())
		if phase == Phase.SHORE and goose_soothed:
			word_panel.show_result("大鹅已安抚。试着在「白」和「天鹅」之间加上「色的」。")
		elif phase == Phase.SHORE and goose_appeared:
			word_panel.show_result(GOOSE_ROUTE, true)
		_update_prompt()
	elif phase == Phase.SHORE and goose_appeared and not goose_soothed:
		whistle_target = lumina.position
		goose_time = 0.0
	elif phase == Phase.MOORING and south_rune.overlaps_body(lumina):
		_board_swan()
	elif phase == Phase.ISLAND and core_area.overlaps_body(lumina):
		_install_core()
	else:
		return
	get_viewport().set_input_as_handled()


func _can_use_lamp() -> bool:
	return (phase == Phase.SHORE and south_rune.overlaps_body(lumina)) or (
		phase == Phase.NORTH_BANK and (north_rune.overlaps_body(lumina)
		or flower_runes[0].overlaps_body(lumina) or flower_runes[1].overlaps_body(lumina))
	)


func _on_area_entered(body: Node2D) -> void:
	if body == lumina:
		_update_prompt()


func _on_area_exited(body: Node2D, area: Area2D) -> void:
	if body == lumina:
		if area == south_stele or area == north_stele:
			stele.close()
		if word_panel.visible and not _can_use_lamp():
			word_panel.close()
		_update_prompt()


func _on_panel_closed() -> void:
	_request_id += 1
	word_panel.set_submitting(false)
	lumina.movement_enabled = not in_motion
	_update_prompt()


func _update_prompt() -> void:
	direction.hide()
	if in_motion or word_panel.visible or stele.visible:
		lumina.hide_prompt()
	elif phase == Phase.MOORING and south_rune.overlaps_body(lumina):
		lumina.show_prompt("按 E 登上天鹅")
	elif phase == Phase.ISLAND and core_area.overlaps_body(lumina):
		lumina.show_prompt("按 E 取出统计序列核")
	elif _can_use_lamp() and phase == Phase.NORTH_BANK:
		lumina.hide_prompt()
		if glue_jar.visible:
			_show_direction("E 唤灯灵 · 给兰花浇水冲掉胶")
		elif flowers_watered:
			_show_direction("E 唤灯灵 · 拉开石门把手")
		elif handle_pulled:
			_show_direction("E 唤灯灵 · 给兰花浇水")
		else:
			_show_direction("E 唤灯灵 · 浇兰花，拉把手")
	elif _can_use_lamp() and phase == Phase.SHORE and goose_soothed:
		lumina.show_prompt("按 E 召唤灯灵")
		_show_direction(SOOTHE_HINT)
	elif _can_use_lamp() and goose_appeared:
		lumina.hide_prompt()
		_show_direction("先按 S 下码头，再按 D 向右引鹅踩金盘")
	elif _can_use_lamp():
		lumina.show_prompt("按 E 召唤灯灵")
	elif south_stele.overlaps_body(lumina) or north_stele.overlaps_body(lumina):
		lumina.show_prompt("按 Space 查看石碑")
	else:
		lumina.hide_prompt()
		if phase == Phase.SHORE:
			if goose_soothed:
				_show_direction(SOOTHE_HINT)
			elif goose_appeared:
				_show_direction("向右引鹅踩金盘 · E 吹口哨让它冲向你")
			else:
				_show_direction("WASD 走到码头 · E 唤灯灵")
		elif phase == Phase.ISLAND:
			_show_direction("靠近星核按 E · 升起北岸木桥")
		elif phase == Phase.NORTH_BANK:
			_show_direction("走到北岸符文旁，唤灯灵")
		elif phase == Phase.COMPLETE:
			_show_direction("星门开启 · 向北进入炼金台")


func _show_direction(message: String) -> void:
	$HUD/Direction/Label.text = message
	direction.reset_size()
	direction.show()


func _screen_pos() -> Vector2:
	return lumina.get_global_transform_with_canvas().origin


func _show_stele(clue_id: String, title: String, lines: String) -> void:
	stele.open_near(_screen_pos(), title, lines, "right")
	# 自动把手账归档已读碑文；此石碑属于模态面板，轻提示会等石碑关闭后再弹出。
	TaskBook.add_clue(clue_id, title, lines)
	_update_prompt()


# ========== 5. 核心逻辑：接真实后端 & 处理切词结果 ==========
func _on_instruction(text: String) -> void:
	if in_motion or word_panel.submit_btn.disabled or not word_panel.visible or not _can_use_lamp():
		return
	if text.strip_edges().is_empty():
		word_panel.show_result("先点击下方字牌拼出咒语哦。", true)
		return

	var mode: String = "fmm" if phase == Phase.SHORE else "hmm"
	_request_id += 1
	var current_id := _request_id
	word_panel.set_submitting(true)
	var connected: bool = await word_panel.service.check_connection()
	if current_id != _request_id or not word_panel.visible:
		return
	if not connected:
		word_panel.set_submitting(false)
		word_panel.show_disconnected()
		return
	var res: Dictionary = await ApiClient.parse_instruction(api_level, text, {"mode": mode})
	if current_id != _request_id:
		return
	word_panel.set_submitting(false)
	if not word_panel.visible:
		return
	if res.has("error"):
		if res.get("code") == "network":
			word_panel.show_disconnected()
		else:
			word_panel.show_result(str(res["error"]), true)
		return

	var tokens: Array = res.get("tokens", [])
	var actions: Array = res.get("actions", [])
	var decode_note: String = str(res.get("decode_note", ""))
	var trace: String = "切词：" + "｜".join(PackedStringArray(tokens))
	if not decode_note.is_empty():
		trace += "\n" + decode_note

	if phase == Phase.SHORE:
		if "day_goose" in actions:
			word_panel.clear_selected()
			if goose_soothed:
				word_panel.show_result(trace + "\n大鹅已经在金盘上被安抚啦。把『白天鹅』拆开试试，比如「白色的天鹅」。", true)
				return
			_show_daylight_goose()
			word_panel.show_result(trace + "\n大鹅追你啦！" + GOOSE_ROUTE, true)
		elif "cross" in actions:
			word_panel.clear_selected()
			# 闯祸分支：惊动大鹅后，必须先把它引到金盘上安抚，再回码头重拼。
			if goose_appeared and not goose_soothed:
				word_panel.show_result(trace + "\n大鹅还堵在码头！" + GOOSE_ROUTE, true)
				return
			word_panel.show_result(trace + "\n认出天鹅了，它正游向码头。")
			_summon_swan()
		else:
			word_panel.show_result(trace + "\n旧词典没认出你想唤醒谁，再看看南岸石碑吧。", true)
		return

	if "handle" in actions:
		_pull_gate_handle()
	if "water" in actions:
		_water_orchids()
	elif "glue" in actions:
		_show_glue_jar()
		word_panel.clear_selected()
		word_panel.show_result(trace + "\n缺少「兰花」搭配，掏出胶水罐啦！踩紫胶会减速，带上「兰花」再试 jiao shui。", true)
		return

	if not actions.is_empty():
		word_panel.clear_selected()

	if handle_pulled and flowers_watered:
		_complete_stage()
		word_panel.show_result("兰花绽放，石门已开启！按 Esc 收起字牌。\n" + trace)
	elif handle_pulled:
		word_panel.show_result(trace + "\n石门把手已拉开，还需要给兰花 jiao shui。")
	elif flowers_watered:
		word_panel.show_result(trace + "\n兰花已绽放，还需要拉开石门把手。")
	else:
		word_panel.show_result(trace + "\n试试拼出「给兰花 jiao shui」或「拉开石门把手」。", true)


# ========== 6. 关卡演出与机关动画（可直接调用） ==========
func _show_daylight_goose() -> void:
	_fade_lighting(true)
	goose_time = 0.0
	whistle_target = Vector2.INF
	goose.flip_h = true
	_play_animation(goose, &"honk_flap")
	goose.show()
	plate.show()
	$GroundDecor/GoosePlate/Hint.text = "引鹅踩金盘"
	goose_soothed = false
	goose_appeared = true
	TaskBook.set_objective(OBJECTIVE_GOOSE)
	_update_prompt()

func _fade_lighting(to_day: bool) -> void:
	# 如果上一次渐变还没播完，先掐掉它，防止两个动画互相抢颜色
	if light_tween and light_tween.is_valid():
		light_tween.kill()

	light_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	if to_day:
		# 两段串联：先 0.35 秒微亮成破晓暖橙，再 0.55 秒升到明亮白天
		light_tween.tween_property(lighting, "color", Color("#f4b68c"), 0.35)
		light_tween.tween_property(lighting, "color", Color("#fff0c9"), 0.55)
	else:
		# 0.8 秒平滑退回清冷月夜蓝
		light_tween.tween_property(lighting, "color", Color("#9fb4df"), 0.8)

	# 渐变结束后刷新一次湖面月光倒影（_draw）
	light_tween.tween_callback(queue_redraw)


func _play_animation(sprite: AnimatedSprite2D, animation_name: StringName) -> void:
	if sprite.animation != animation_name or not sprite.is_playing():
		sprite.play(animation_name)


func _physics_process(delta: float) -> void:
	if glue_jar.visible:
		var stuck := _on_glue(lumina.global_position)
		lumina.speed = roundi(walk_speed / 3.0) if stuck else walk_speed
		lumina.speed_up = 0 if stuck else run_bonus
	if not goose_appeared or phase != Phase.SHORE or in_motion or goose_soothed:
		return
	goose_time += delta
	plate.queue_redraw()
	# 吹口哨后向当时的站位冲刺，玩家可以提前闪开。
	var rushing := whistle_target != Vector2.INF
	var target: Vector2 = whistle_target if rushing else lumina.position
	var on_pier := target.y < SOUTH_BANK_Y
	var stop_distance := 25.0 if on_pier else 15.0
	var chasing: bool = not word_panel.visible and not stele.visible and (
		rushing or goose.position.distance_to(target) > stop_distance
	)
	if chasing:
		# 进出码头先拐过桥头，避免大鹅直线横穿水面。
		var step := target
		if on_pier and goose.position.y >= SOUTH_BANK_Y and absf(goose.position.x - PIER.x) > 5:
			step = PIER_ENTRY
		elif not on_pier and goose.position.y < SOUTH_BANK_Y and absf(target.x - PIER.x) > 5:
			step = PIER_ENTRY
		goose.flip_h = goose.position.x > step.x
		goose.position = goose.position.move_toward(step, (195.0 if rushing else 76.0) * delta)
		if goose.position == whistle_target:
			whistle_target = Vector2.INF
	var honking := not chasing and fmod(goose_time, 1.6) < 0.45
	if chasing or honking:
		_play_animation(goose, &"honk_flap" if honking else &"waddle_chase")
	else:
		goose.pause()
	$Objects/Swans/Goose/Honk.visible = honking
	goose.speed_scale = 1.5 if rushing else 1.0
	if goose.position.distance_to(plate.position) <= 20.0:
		_soothe_goose()


func _draw_plate() -> void:
	if goose_soothed:
		return
	for side: int in [-1, 1]:
		var pulse := sin(goose_time * 4.0) * side
		var point := Vector2(side * 11, -9 - roundf(pulse * 2))
		var light := Color(1.0, 0.98, 0.73, 0.7 + 0.3 * pulse)
		plate.draw_rect(Rect2(point - Vector2(1, 0), Vector2(3, 1)), light)
		plate.draw_rect(Rect2(point - Vector2(0, 2), Vector2(1, 5)), light)


func _on_glue(feet: Vector2) -> bool:
	for spill in spills:
		if spill.is_pixel_opaque(spill.to_local(feet)):
			return true
	return false


# 大鹅踩上金盘后不再升桥：让它停在盘上被安抚，玩家必须回码头把词拼对、乘白天鹅渡湖。
func _soothe_goose() -> void:
	AudioManager.play_sfx("coin_plate")
	goose_soothed = true
	whistle_target = Vector2.INF
	goose.position = plate.position
	goose.flip_h = true
	goose.speed_scale = 1.0
	_play_animation(goose, &"honk_flap")
	$Objects/Swans/Goose/Honk.hide()
	$GroundDecor/GoosePlate/Hint.text = "回码头拼对词"
	TaskBook.set_objective(OBJECTIVE_GOOSE_SOOTHED)
	_update_prompt()
	if not in_motion and not word_panel.visible and not stele.visible:
		_show_direction(SOOTHE_HINT)


func _summon_swan() -> void:
	in_motion = true
	lumina.movement_enabled = false
	lumina.hide_prompt()
	word_panel.set_submitting(true)
	goose.hide()
	plate.hide()
	goose_appeared = false
	goose_soothed = false
	_fade_lighting(false)
	swan.play(&"swim")
	var approach := create_tween().set_trans(Tween.TRANS_SINE)
	approach.tween_property(swan, "position", SWAN_MOORING, 0.8)
	await approach.finished
	swan.play(&"idle_float")
	word_panel.close()
	phase = Phase.MOORING
	in_motion = false
	lumina.movement_enabled = true
	word_panel.set_submitting(false)
	TaskBook.set_objective(OBJECTIVE_MOORING)
	_update_prompt()


func _board_swan() -> void:
	in_motion = true
	lumina.movement_enabled = false
	lumina.hide_prompt()
	$Objects/Lumina/FootShadow.hide()
	swan.play(&"swim")
	var boat := create_tween().set_trans(Tween.TRANS_SINE)
	boat.tween_property(lumina, "position", SWAN_MOORING + SWAN_SEAT, 0.25)
	boat.tween_property(swan, "position", SWAN_LANDING, 1.25)
	boat.parallel().tween_property(lumina, "position", SWAN_LANDING + SWAN_SEAT, 1.25)
	await boat.finished
	swan.play(&"idle_float")
	# 靠岸后再从天鹅背上迈到岛岸，避免玩家和天鹅叠在同一格。
	var step_ashore := create_tween().set_trans(Tween.TRANS_SINE)
	step_ashore.tween_property(lumina, "position", ISLAND, 0.2)
	await step_ashore.finished
	$Objects/Lumina/FootShadow.show()
	phase = Phase.ISLAND
	in_motion = false
	lumina.movement_enabled = true
	TaskBook.set_objective(OBJECTIVE_ISLAND)
	_update_prompt()


func _install_core() -> void:
	AudioManager.play_sfx("gem_core")
	phase = Phase.NORTH_BANK
	$GroundDecor/GoosePlate/Hint.hide()
	$Objects/StarCore/StarCoreActive.hide()
	$Objects/StarCore/StarCoreEmpty.show()
	$GroundDecor/Bridges/Footbridge.show()
	for cell in BRIDGE_CELLS:
		water_collision.erase_cell(cell)
	north_rune.get_node("RuneSprite").show()
	for rune in flower_runes:
		rune.get_node("RuneSprite").show()
	word_panel.setup("灯灵 Lv.2 · HMM 统计序列核｜点字牌拼出指令", NORTH_TILES)
	TaskBook.set_objective(OBJECTIVE_NORTH)
	_update_prompt()


func _pull_gate_handle() -> void:
	AudioManager.play_sfx("lock_click")
	handle_pulled = true
	$Objects/StarGate/GateClosed.self_modulate = Color("#ffe1a7")


func _water_orchids() -> void:
	if flowers_watered:
		return
	AudioManager.play_sfx("water_pour")
	flowers_watered = true
	glue_jar.hide()
	$GroundDecor/Spills.hide()
	for rune in flower_runes:
		rune.get_node("RuneSprite").hide()
	lumina.speed = walk_speed
	lumina.speed_up = run_bonus
	bloom = create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	for orchid in orchids:
		orchid.texture = Orchid
		orchid.self_modulate = Color(1.7, 1.65, 1.4)
		bloom.tween_property(orchid, "self_modulate", Color.WHITE, 0.48)


func _show_glue_jar() -> void:
	AudioManager.play_sfx("slime")
	flowers_watered = false
	if bloom and bloom.is_valid():
		bloom.kill()
	glue_jar.show()
	$GroundDecor/Spills.show()
	for rune in flower_runes:
		rune.get_node("RuneSprite").hide()
	for orchid in orchids:
		orchid.texture = WiltedOrchid
		orchid.self_modulate = Color(1.5, 0.88, 1.25)


func _complete_stage() -> void:
	phase = Phase.COMPLETE
	gate.open()
	TaskBook.set_objective(OBJECTIVE_COMPLETE)
	_update_prompt()


func _on_gate_entered(body: Node2D) -> void:
	if body == lumina and phase == Phase.COMPLETE and not changing_scene:
		changing_scene = true
		# 穿门由物理回调触发：切换场景必须延后到帧末，否则引擎会报
		# “Removing a CollisionObject node during a physics callback is not allowed”。
		_go_to_next.call_deferred()


func _go_to_next() -> void:
	if StageFlow.goto_next(self, stage_id):
		return
	# 切关失败：恢复状态且不丢已完成的关卡进度，玩家可再次穿门重试。
	changing_scene = false
	_update_prompt()
	_show_direction("星门暂时无法通行，请再试一次")
