extends RefCounted

## Reopen a panel before its previous /api/parse reply arrives.
func run(h, _runner: SceneTree) -> void:
	var api: Node = h.tree.root.get_node("ApiClient")
	await _retry_offline(h, api)
	api.alive = true
	api.scripted = {
		"白天鹅": {"actions": ["day_goose"]},
		"扇火": {"actions": ["stoke"]},
		"蓝瓶": {"actions": ["cold"]},
	}
	api.response_frames = 60
	await _swan(h)
	await _alchemy(h)
	api.response_frames = 1
	api.scripted = {}
	api.alive = false


func _retry_offline(h, api: Node) -> void:
	h.section("First two stages · retain input while reconnecting")
	api.alive = false
	api.calls.clear()
	var stage: Variant = await h.make_stage("res://scenes/stages/swan_lake/swan_lake.tscn")
	await h.place_lumina(stage, Vector2(240, 213))
	await h.send_key(KEY_E)
	var panel: Node = stage.word_panel
	for ch in ["白", "天"]:
		for tile in panel.pool_flow.get_children():
			if tile.text == ch:
				tile.pressed.emit()
	panel.submit_btn.pressed.emit()
	await h.wait_frames(10)
	h.check("offline word panel offers reconnection", panel.service.visible and not panel.submit_btn.disabled)
	h.eq("word tiles survive a failed connection", panel.selected_flow.get_child_count(), 2)
	h.check("connection warning stays on screen", panel.get_viewport_rect().encloses(panel.get_global_rect()))
	h.check("unreachable service skips parse", api.calls.is_empty())
	api.alive = true
	api.scripted = {"白天": {"tokens": ["白天"], "actions": []}}
	panel.submit_btn.pressed.emit()
	await h.wait_frames(8)
	h.contains("retry sends the original spell", panel.result_label.text, "切词：白天")
	h.check("connection control hides after recovery", not panel.service.visible)
	await h.free_stage(stage)

	api.alive = false
	api.calls.clear()
	stage = await h.make_stage("res://scenes/stages/alchemy_table/alchemy_table.tscn")
	await h.place_lumina(stage, Vector2(240, 148))
	await h.send_key(KEY_E)
	panel = stage.lamp
	panel.instruction.text = "拿药水"
	await h.send_key(KEY_ENTER)
	h.check("no cold model load while disconnected", api.calls.is_empty() and stage.service.visible)
	h.eq("reconnect retains the potion description", panel.instruction.text, "拿药水")
	api.alive = true
	api.scripted = {"拿药水": {"ambiguous": true, "scores": {"cold": 0.41, "heat": 0.45, "shadow": 0.32, "honey": 0.36}}}
	stage.service.pressed.emit()
	await h.wait_frames(5)
	await h.send_key(KEY_ENTER)
	await h.wait_frames(10)
	h.contains_any("ambiguous order asks for distinguishing features", panel.feedback.text, ["颜色", "特征", "描述"])
	h.check("retry leaves the potion choice to the player", not panel.feedback.text.contains("蓝瓶")
		and not panel.feedback.text.contains("例如"))
	h.contains("retry retains the similarity scores", panel.feedback.text, "余弦")
	h.contains("all four scores include the last bottle", panel.feedback.text, "醴饧 0.36")
	h.check("all four scores fit without scrolling", panel.feedback.size.y <= panel.feedback_scroll.size.y)
	panel.instruction.text = "拿红色的黄瓶"
	var question := "两种颜色指向不同药瓶，想拿哪一种？"
	api.scripted = {panel.instruction.text: {"ambiguous": true, "question": question,
		"scores": {"cold": 0.41, "heat": 0.55, "shadow": 0.32, "honey": 0.56}}}
	await h.send_key(KEY_ENTER)
	await h.wait_frames(10)
	h.contains("show the actual conflict even with scores", panel.feedback.text, question)
	h.contains("keep evidence alongside the question", panel.feedback.text, "醴饧 0.56")
	await h.free_stage(stage)


func _swan(h) -> void:
	h.section("Stage 1 · delayed reply after closing the word panel")
	var stage: Variant = await h.make_stage("res://scenes/stages/swan_lake/swan_lake.tscn")
	await h.place_lumina(stage, Vector2(239, 208))
	await h.send_key(KEY_E)
	var panel: Node = stage.word_panel
	panel.instruction_submitted.emit("白天鹅")
	h.check("FMM request in flight", panel.submit_btn.disabled)
	await h.send_key(KEY_ESCAPE)
	await h.send_key(KEY_E)
	h.check("word panel accepts a fresh spell immediately", panel.visible and not panel.submit_btn.disabled)
	for tile in panel.pool_flow.get_children():
		if tile.text == "天":
			tile.pressed.emit()
	await h.wait_frames(65)
	h.check("old FMM reply cannot summon a goose", not stage.goose_appeared)
	h.eq("old FMM reply preserves new tiles", panel.selected_flow.get_child_count(), 1)
	await h.free_stage(stage)


func _alchemy(h) -> void:
	h.section("Stage 2 · old stoke reply during a new potion request")
	var stage: Variant = await h.make_stage("res://scenes/stages/alchemy_table/alchemy_table.tscn")
	await h.place_lumina(stage, Vector2(240, 148))
	await h.send_key(KEY_E)
	var panel: Node = stage.lamp
	panel.instruction.text = "扇火"
	await h.send_key(KEY_ENTER)
	h.check("stoke request in flight", panel.submit_button.disabled)
	await h.send_key(KEY_ESCAPE)
	await h.wait_frames(20)
	await h.send_key(KEY_E)
	h.check("reopened lamp accepts new input", panel.visible and panel.instruction.editable)
	panel.instruction.text = "蓝瓶"
	await h.send_key(KEY_ENTER)
	await h.wait_frames(35)
	h.check("old reply cannot unlock or close the new order", panel.visible and panel.submit_button.disabled)
	h.eq("cancelled stoke leaves the temperature unchanged", stage.reading.text, "温和")
	await h.wait_frames(110)
	h.check("new order still delivers the cold bottle", stage.delivery_bottle.visible and not panel.visible)
	h.contains("new order shows the cold label", stage.status.text, "冱冽")
	await h.free_stage(stage)
