extends RefCounted

## Stage 1 (swan_lake) 回归：FMM 把「白天鹅」切成「白天｜鹅」惊动大鹅后，
## 玩家必须先引大鹅踩金盘安抚，再回码头重拼「白色的天鹅」；只重拼不引鹅不应渡湖。
## 使用 scripted 离线桩模拟南岸 FMM 切词和北岸 HMM 的胶水、浇水与开门分支。
## P1-7: 额外断言 StageFlow 注册（TaskBook id/title）、WordTilePanel 模态登记，
## 以及离线桩收到 registry api_level（swan_lake / mode=fmm）。

const STAGE_PATH := "res://scenes/stages/swan_lake/swan_lake.tscn"
const SOUTH_RUNE := Vector2(239, 218)


func run(h, _runner: SceneTree) -> void:
	h.section("Stage 1 · 白天鹅乌龙：先安抚大鹅，再拼对渡湖")
	var api: Node = h.tree.root.get_node_or_null("ApiClient")
	if api == null or not ("scripted" in api):
		h.check("offline ApiClient stub supports scripted responses", false, "ApiClient/scripted 缺失")
		return

	api.set("alive", true)
	api.set("scripted", {
		"白天鹅": {"tokens": ["呼唤", "白天", "鹅"], "actions": ["day_goose"], "decode_note": ""},
		"白色的天鹅": {"tokens": ["呼唤", "白色", "的", "天鹅"], "actions": ["cross"], "decode_note": ""},
	})
	var calls: Array = api.get("calls") if api.get("calls") is Array else []
	calls.clear()
	var tb: Node = h.tree.root.get_node_or_null("TaskBook")
	if tb != null:
		tb.reset()
	var stage: Variant = await h.make_stage(STAGE_PATH)
	if stage == null:
		h.check("swan_lake loads for goose regression", false)
		api.set("scripted", {})
		api.set("alive", false)
		return
	if tb != null:
		h.eq("swan_lake registers TaskBook stage id", tb.get_current_stage_id(), "swan_lake")
		h.eq("swan_lake registers TaskBook title from StageFlow", str(tb.get_current_stage().get("title", "")), "月光天鹅湖")

	var panel: Control = stage.get_node("HUD/WordTilePanel")
	await h.place_lumina(stage, SOUTH_RUNE)
	await h.send_key(KEY_E)
	h.check("E at the south rune opens the word tile panel", panel.visible)
	h.check("word tiles summon the companion too", h.node_visible(stage, "Objects/LampSpirit"))
	await h.wait_frames(3)
	h.check("first word tray fits the screen", panel.get_viewport_rect().encloses(panel.get_global_rect()))
	h.check("WordTilePanel is registered in modal_ui group", panel.is_in_group("modal_ui"))
	if tb != null:
		h.check("visible WordTilePanel blocks TaskBook as a registered modal", tb.has_blocking_modal() == true)

	# 1) 「呼唤白天鹅」→ FMM 切成 白天｜鹅，大鹅出现。
	stage.call("_on_instruction", "白天鹅")
	var goose_appeared: bool = await h.wait_until(
		func() -> bool: return bool(stage.get("goose_appeared")), 120, "goose appears")
	h.check("FMM 白天|鹅 triggers the daytime goose", goose_appeared)
	h.check("goose is visible after the mishap", h.node_visible(stage, "Objects/Swans/Goose"))
	await h.wait_frames(6)
	h.contains("the route starts by walking down off the dock", panel.result_label.text, "先向下")
	h.check("goose feedback stays within the play area", panel.get_viewport_rect().encloses(panel.get_global_rect()))
	var first_call: Dictionary = calls[0] if not calls.is_empty() else {}
	h.eq("FMM request uses registry api_level swan_lake", str(first_call.get("level_id", "")), "swan_lake")
	var first_extra: Dictionary = first_call.get("extra", {}) if first_call.get("extra") is Dictionary else {}
	h.eq("shore FMM request carries mode=fmm", str(first_extra.get("mode", "")), "fmm")

	# 2) 未安抚就重拼「白色的天鹅」→ 必须被拦下，不能直接渡湖。
	stage.call("_on_instruction", "白色的天鹅")
	await h.wait_frames(10)
	h.check("rephrasing without soothing does NOT summon the swan",
		stage.get("in_motion") == false and int(stage.get("phase")) == 0,
		"phase=%s in_motion=%s" % [str(stage.get("phase")), str(stage.get("in_motion"))])
	h.check("blocked rephrase keeps the goose on the loose",
		bool(stage.get("goose_appeared")) and not bool(stage.get("goose_soothed")))
	h.contains("blocked rephrase explains the goose requirement", h.collect_text(panel), "大鹅还堵在码头")

	# 3) 收起面板，把大鹅引到金盘上 → 安抚成功。
	calls.clear()
	panel.close()
	await h.wait_frames(3)
	if tb != null:
		h.check("closing WordTilePanel clears the blocking modal", tb.has_blocking_modal() == false)
	h.check("both walkers have contact shadows on the bank",
		h.node_visible(stage, "Objects/Lumina/FootShadow")
		and h.node_visible(stage, "Objects/Swans/Goose/FootShadow"))
	var grounded := true
	for frame in 14:
		await h.wait_physics(1)
		var feet: Vector2 = stage.goose.position
		var bird: AnimatedSprite2D = stage.goose
		var texture := bird.sprite_frames.get_frame_texture(bird.animation, bird.frame)
		grounded = grounded and is_zero_approx(bird.offset.y + texture.get_height() * 0.5)
		grounded = grounded and (feet.y >= 224 or absf(feet.x - 240) <= 8)
	h.check("goose feet stay anchored while approaching the pier on land", grounded)
	Input.action_press("down")
	await h.wait_physics(24)
	Input.action_release("down")
	Input.action_press("right")
	await h.wait_physics(60)
	Input.action_release("right")
	var soothed: bool = await h.wait_until(
		func() -> bool: return bool(stage.get("goose_soothed")), 120, "goose soothed")
	h.check("luring the goose onto the golden plate soothes it", soothed)
	h.check("closing the tray recalls the companion while Lumina moves", not h.node_visible(stage, "Objects/LampSpirit"))

	# 4) 回码头重拼「白色的天鹅」→ 这次可以唤起天鹅并靠岸。
	await h.place_lumina(stage, SOUTH_RUNE)
	await h.send_key(KEY_E)
	h.check("E reopens the word tile panel after soothing", panel.visible)
	h.contains("no stale chase instructions after returning", panel.result_label.text, "已安抚")
	stage.call("_on_instruction", "白色的天鹅")
	var moored: bool = await h.wait_until(
		func() -> bool: return int(stage.get("phase")) == 1 and stage.get("in_motion") == false,
		300, "swan moors after soothing")
	h.check("rephrasing after soothing summons the swan", moored)
	h.check("summoning the swan hides the soothed goose", not h.node_visible(stage, "Objects/Swans/Goose"))
	var final_call: Dictionary = calls[calls.size() - 1] if not calls.is_empty() else {}
	h.eq("soothed rephrase still calls api_level swan_lake", str(final_call.get("level_id", "")), "swan_lake")
	var final_extra: Dictionary = final_call.get("extra", {}) if final_call.get("extra") is Dictionary else {}
	h.eq("soothed rephrase is a shore FMM request (mode=fmm)", str(final_extra.get("mode", "")), "fmm")

	# 不传送，直接检查落脚点、取核前的湖水阻挡和升桥后的连续通路。
	await h.send_key(KEY_E)
	await h.wait_physics(30)
	h.check("Lumina rides on the swan without a ground shadow",
		not h.node_visible(stage, "Objects/Lumina/FootShadow")
		and stage.lumina.position.distance_to(stage.swan.position + stage.SWAN_SEAT) < 1.0)
	var landed: bool = await h.wait_until(
		func() -> bool: return int(stage.phase) == 2 and not stage.in_motion,
		180, "swan reaches the island")
	await h.wait_physics(3)
	h.check("the landing spot is in range of the core", landed and stage.core_area.overlaps_body(stage.lumina))
	h.check("contact shadow returns on the island", h.node_visible(stage, "Objects/Lumina/FootShadow"))
	Input.action_press("up")
	await h.wait_physics(40)
	Input.action_release("up")
	h.check("water stops the player before the bridge is raised",
		stage.lumina.position.y >= 80 and not h.node_visible(stage, "GroundDecor/Bridges/Footbridge"))
	Input.action_press("down")
	await h.wait_physics(24)
	Input.action_release("down")
	await h.send_key(KEY_E)
	await h.wait_physics(4)
	h.check("taking the core raises the bridge and leaves a solid empty pedestal",
		int(stage.phase) == 3 and h.node_visible(stage, "GroundDecor/Bridges/Footbridge")
		and h.node_visible(stage, "Objects/StarCore/StarCoreEmpty")
		and not stage.get_node("Objects/StarCore/CollisionShape2D").disabled)
	Input.action_press("up")
	await h.wait_physics(82)
	Input.action_release("up")
	h.check("walking straight from the island reaches the north rune",
		stage.north_rune.overlaps_body(stage.lumina))
	Input.action_press("up")
	await h.wait_physics(48)
	Input.action_release("up")
	h.check("reaching the north bank does not bypass the closed star gate",
		stage.lumina.position.y > stage.gate.position.y and not stage.changing_scene)

	await _test_north_bank(h, stage, api)
	api.set("scripted", {})
	api.set("alive", false)
	await h.free_stage(stage)


func _test_north_bank(h, stage, api: Node) -> void:
	h.section("Stage 1 · 北岸兰花：踩胶、冲洗与开门")
	api.set("scripted", {
		"给jiao shui": {"actions": ["glue"]},
		"给兰花jiao shui": {"actions": ["water"]},
		"拉开石门把手": {"actions": ["handle"]},
	})
	var player = stage.lumina
	var normal := [player.speed, player.speed_up]
	var sticky := [roundi(player.speed / 3.0), 0]
	await h.place_lumina(stage, stage.north_rune.global_position)
	await h.send_key(KEY_E)
	await stage._on_instruction("给jiao shui")
	h.check("ambiguous pinyin spills glue without watering the orchids",
		stage.glue_jar.visible and not stage.flowers_watered)
	stage.word_panel.close()

	# 用兰花的世界坐标测花根，避免 Props 的偏移再次把胶水判定移到桥头。
	h.eq("both orchid beds are present", stage.orchids.size(), 2)
	if stage.orchids.size() != 2:
		return
	for orchid in stage.orchids:
		await h.place_lumina(stage, orchid.global_position + Vector2(0, 9))
		h.eq("glue slows walking and cancels sprint at %s" % orchid.name, [player.speed, player.speed_up], sticky)
		h.check("glue keeps %s on the pixel grid" % orchid.name, is_zero_approx(orchid.rotation))
		h.check("transparent corner of the spill at %s remains dry" % orchid.name,
			not stage._on_glue(orchid.global_position + Vector2(17, 2)))
	for point in [Vector2(242, 1), Vector2(240, 52)]:
		await h.place_lumina(stage, point)
		h.eq("dry path at %s allows walking and sprinting" % point, [player.speed, player.speed_up], normal)

	await h.place_lumina(stage, stage.orchids[1].global_position + Vector2(0, 9))
	await h.send_key(KEY_E)
	h.check("E at the right orchid opens the word tile panel", stage.word_panel.visible)
	await stage._on_instruction("给兰花jiao shui")
	await h.wait_physics(3)
	h.check("watering washes off glue but does not open the gate",
		stage.flowers_watered and not stage.glue_jar.visible and int(stage.phase) == 3)
	h.eq("washing restores movement while still on the flower bed", [player.speed, player.speed_up], normal)
	await stage._on_instruction("给jiao shui")
	await h.wait_physics(3)
	h.eq("a second spill slows movement again", [player.speed, player.speed_up], sticky)
	for orchid in stage.orchids:
		h.check("another spill wilts %s again" % orchid.name,
			orchid.texture.resource_path.ends_with("/orchid_wilted.png") and is_zero_approx(orchid.rotation))
	await stage._on_instruction("给兰花jiao shui")
	await stage._on_instruction("拉开石门把手")
	await h.wait_physics(3)
	h.eq("second wash clears the slowdown", [player.speed, player.speed_up], normal)
	for orchid in stage.orchids:
		h.check("%s blooms after washing" % orchid.name, orchid.texture.resource_path.ends_with("/orchid_blooming.png"))
	h.check("washing and pulling the handle open the gate and clear its collision",
		int(stage.phase) == 4 and h.node_visible(stage, "Objects/StarGate/GateOpened")
		and stage.get_node("Objects/StarGate/Blocker/CollisionShape2D").disabled)
