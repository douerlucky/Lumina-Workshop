extends Node2D

## 星灯节庆典广场 · 演出层（P1-3 从 starlight_festival.gd 抽出）。
##
## 只负责节点视觉与 async 演出：点灯/复位、操作失灵的预兆、搞砸大演出、装饰灯笼、
## 大鹅彩排、飞灯灵、浮动文字、状态栏与终局标题揭示。
## 不裁决规则、不读写 TaskBook、不改 festival 状态；控制器算好结果后通过参数传入
## （灯色代号、花名、搞砸时该摆错的另一种花），并在剧情节点通过 hooks 回调归档线索。
##
## 控制器在 `_ready` 里 `add_child(fx)` 后调用 `bind(refs)` 注入节点引用。

const Content = preload("res://scenes/stages/starlight_festival/festival_content.gd")
const LampSpirit = preload("res://scenes/props/lamp_spirit.gd")

const LAMP_LIT := preload("res://assets/props/flower_garden/sliced/lantern_lit.png")
const LAMP_UNLIT := preload("res://assets/props/flower_garden/sliced/lantern_unlit.png")
const FLOWER_BOUQUET := preload("res://assets/props/flower_garden/sliced/pot_flowering.png")
const FLOWER_EMPTY := preload("res://assets/props/flower_garden/sliced/pot_empty.png")
const GOOSE := preload("res://assets/props/moonlit_swan_lake/sliced/goose_honk.png")

const STATUS_COLOR := Color("#d3ebf8")
const WARNING_COLOR := Color("#ffd395")
const BASE_DUSK := Color(0.36, 0.44, 0.62, 1)
const MESS_DUSK := Color(0.20, 0.18, 0.31, 1)
const FINALE_DUSK := Color("#8b9cba")
const DECO_LANTERN_COLOR := Color("#ffd28a")

# 由控制器 bind() 注入的节点引用。
var _lanterns := {}
var _targets := {}
var _bell: Node2D
var _bell_swing: Node2D
var _dusk: CanvasModulate
var _fireflies: CPUParticles2D
var _spirit: LampSpirit
var _status: Label
var _flower_table: Node2D
var _leaf_pile: Node2D
var _deco_root: Node
var _finale: Control
var _old_title: RichTextLabel
var _new_title: Label
var _restart: Button
var _strike: Control

var _dusk_tween: Tween
var _bell_tween: Tween
var _goose_parade: Node2D
var _mess_geese: Node2D


func bind(refs: Dictionary) -> void:
	_lanterns = refs.get("lanterns", {})
	_targets = refs.get("targets", {})
	_bell = refs.get("bell")
	_bell_swing = _bell.get_node("Swing")
	_dusk = refs.get("dusk")
	_fireflies = refs.get("fireflies")
	_spirit = refs.get("spirit")
	_status = refs.get("status")
	_flower_table = refs.get("flower_table")
	_leaf_pile = refs.get("leaf_pile")
	_deco_root = refs.get("deco_root")
	_finale = refs.get("finale")
	_old_title = refs.get("old_title")
	_new_title = refs.get("new_title")
	_restart = refs.get("restart")
	_strike = refs.get("strike")


# ===================== 场景铺设与状态栏 =====================
## 程序化铺草地与广场/走道地砖（原 `_lay_plaza`）。
func lay_plaza(grass: TileMapLayer, path: TileMapLayer) -> void:
	var cells: Array[Vector2i] = []
	for y in range(-1, 18):
		for x in range(-1, 31):
			grass.set_cell(Vector2i(x, y), 0, Vector2i(1, 1))
			var in_plaza := y >= 5 and y <= 10 and x >= 6 and x <= 23
			var in_walkway := x >= 13 and x <= 16 and y >= 3
			if in_plaza or in_walkway:
				cells.append(Vector2i(x, y))
	path.set_cells_terrain_connect(cells, 1, 0, false)


func show_status(message: String, color: Color = STATUS_COLOR) -> void:
	_status.text = message
	_status.add_theme_color_override("font_color", color)


# ===================== 灯、花、钟、暮色 =====================
## 点亮一盏主灯：code 为灯芯代号（LUNA/SOL/IGNIS），颜色统一取自 Content.LIGHT_COLORS。
func set_lamp_lit(slot: String, code: String) -> void:
	if slot not in _lanterns:
		return
	var color: Color = Content.LIGHT_COLORS.get(code, Color.WHITE)
	var post: Node2D = _lanterns[slot]
	var lamp: Sprite2D = post.get_node("Lamp")
	var glow: PointLight2D = post.get_node("Glow")
	lamp.texture = LAMP_LIT
	lamp.modulate = color.lightened(0.18)
	glow.color = color
	glow.visible = true
	glow.enabled = true
	glow.energy = 0.0
	create_tween().tween_property(glow, "energy", 1.0, 0.3)


func reset_lamp(slot: String) -> void:
	if slot not in _lanterns:
		return
	var post: Node2D = _lanterns[slot]
	var lamp: Sprite2D = post.get_node("Lamp")
	var glow: PointLight2D = post.get_node("Glow")
	lamp.texture = LAMP_UNLIT
	lamp.modulate = Color(1, 1, 1, 1)
	glow.enabled = false
	glow.visible = false
	glow.energy = 0.0


func show_swept() -> void:
	_leaf_pile.hide()


## 正常布置花桌：flower 为花名（星蓝花/绯红花），配色统一取自 Content.FLOWER_COLORS。
func place_flowers(flower: String) -> void:
	var color: Color = Content.FLOWER_COLORS.get(flower, Content.FLOWER_COLORS["星蓝花"])
	var bouquet: Sprite2D = _flower_table.get_node("Bouquet")
	bouquet.texture = FLOWER_BOUQUET
	bouquet.modulate = color
	_set_bouquet_glow(color, 0.55)


func ring_bell() -> void:
	wobble_bell(0.35, 0.13)


func wobble_bell(amount: float, duration := 0.11) -> void:
	if _bell_tween:
		_bell_tween.kill()
	_bell_tween = create_tween().set_trans(Tween.TRANS_SINE)
	for angle in [amount, -amount * 0.7, amount * 0.4, 0.0]:
		_bell_tween.tween_property(_bell_swing, "rotation", angle, duration)


func fly_spirit_to(target: Vector2, duration: float) -> void:
	var t := create_tween()
	t.tween_property(_spirit, "position", target + Vector2(0, -19), duration)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	await t.finished


## 操作顺序不当的轻预兆（不破坏状态、不锁死，Agent 可自行纠正）：读规则层的 error/omen。
func play_omen(reply: Dictionary) -> void:
	var error := str(reply.get("error", ""))
	var omen := str(reply.get("omen", ""))
	var slot := str(reply.get("slot", ""))
	if error == "wick_damp":
		_flicker_lamp(slot, Color("#ffb35c"))
	elif omen == "wrong_color":
		_flicker_lamp(slot, Color("#ff6f6f"))
	elif omen == "bell_early":
		wobble_bell(0.16)
		_float_text(_bell.position + Vector2(-4, -24), "咚……？", Color("#ffd395"), 10.0, 0.7)
		_pulse_dusk(Color("#4a4258"), 0.3)
	elif omen == "locked":
		_flicker_lamp(slot, Color("#ffd395"))


func _flicker_lamp(slot: String, color: Color) -> void:
	if slot not in _lanterns:
		return
	var post: Node2D = _lanterns[slot]
	var lamp: Sprite2D = post.get_node("Lamp")
	var glow: PointLight2D = post.get_node("Glow")
	var was_enabled := glow.enabled
	var was_visible := glow.visible
	var was_energy := glow.energy
	var was_color := glow.color
	var was_mod := lamp.modulate
	glow.visible = true
	glow.enabled = true
	glow.color = color
	var t := create_tween()
	t.tween_property(glow, "energy", 0.85, 0.08)
	t.tween_property(lamp, "modulate", was_mod.lerp(color.lightened(0.2), 0.65), 0.08)
	t.tween_property(glow, "energy", 0.12, 0.09)
	t.tween_property(glow, "energy", 0.65, 0.08)
	t.tween_property(lamp, "modulate", was_mod, 0.12)
	t.tween_property(glow, "energy", was_energy, 0.12)
	t.tween_callback(func() -> void:
		glow.color = was_color
		glow.enabled = was_enabled
		glow.visible = was_visible
		lamp.modulate = was_mod
	)


func _pulse_dusk(color: Color, strength: float) -> void:
	var original := _dusk.color
	var t := create_tween()
	t.tween_property(_dusk, "color", original.lerp(color, strength), 0.18)
	t.tween_property(_dusk, "color", original, 0.34)


func _float_text(pos: Vector2, text: String, color: Color, lift: float = 16.0, duration: float = 0.95) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 9)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color("#141a28"))
	label.add_theme_constant_override("outline_size", 4)
	label.position = pos
	label.z_index = 20
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(label)
	label.modulate.a = 0.0
	var t := create_tween()
	t.tween_property(label, "modulate:a", 1.0, 0.12)
	t.parallel().tween_property(label, "position:y", pos.y - lift, duration)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_interval(0.05)
	t.tween_property(label, "modulate:a", 0.0, 0.24)
	t.tween_callback(label.queue_free)


# ===================== 误信传闻的搞砸大演出 =====================
## 完整搞砸演出（原 `_play_mess_show`，11 处 await 的节奏保持不变）。
## wrong_flower：搞砸时摆错的另一种花（控制器用 Content.other_flower 算好）。
## hooks：{"read_gossip": Callable, "talk_goose": Callable}，在灯灵“被带偏”的剧情节点由控制器
## 更新规则状态并归档线索（演出层不直接改 festival/TaskBook）。
func play_mess_show(wrong_flower: String, hooks: Dictionary = {}) -> void:
	# 1) 灯灵被小妖便签和大鹅传闻带偏（顺手把这两条“线索”记进手账，标注不可靠）
	show_status("灯灵被小妖便签带偏了……", WARNING_COLOR)
	await fly_spirit_to(_target_pos("gossip_note"), 0.36)
	_invoke(hooks, "read_gossip")
	_float_text(_target_pos("gossip_note") + Vector2(-16, -26), "把灯全熄掉？", Color("#ffc2d2"))
	await get_tree().create_timer(0.55, false).timeout
	show_status("大鹅团长还在旁边起哄：全点绯红才喜庆！", WARNING_COLOR)
	await fly_spirit_to(_target_pos("goose"), 0.32)
	_invoke(hooks, "talk_goose")
	_float_text(_target_pos("goose") + Vector2(-26, -48), "嘎嘎！全点绯红！", Color("#ffd395"))
	await get_tree().create_timer(0.62, false).timeout

	# 2) 乱点红灯 → 全熄 → 天色骤暗 + 摆错花
	show_status("灯灵把三盏星灯全点成绯红，又一口气全熄了……花也摆错了！", WARNING_COLOR)
	await fly_spirit_to(_lanterns["center"].position, 0.32)
	_mess_lamps_red()
	await get_tree().create_timer(0.55, false).timeout
	_mess_lamps_out()
	_mess_wrong_flower(wrong_flower)
	_dusk_tween = create_tween()
	_dusk_tween.tween_property(_dusk, "color", MESS_DUSK, 0.6)
	await get_tree().create_timer(0.68, false).timeout

	# 3) 提前敲钟 → 星钟哑响
	show_status("灯灵提前敲响星钟——星钟哑响，一声都没响出来！", WARNING_COLOR)
	await fly_spirit_to(_bell.position, 0.3)
	wobble_bell(0.4)
	_bell.modulate = Color("#8f8aa6")
	_float_text(_bell.position + Vector2(-8, -24), "哑……", Color("#c9c6d8"))
	await get_tree().create_timer(0.72, false).timeout

	# 4) 大鹅乱飞，满场鸡飞鹅跳
	show_status("大鹅们吓得满场乱飞！嘎嘎嘎——", WARNING_COLOR)
	_spawn_mess_geese()
	_float_text(Vector2(322, 136), "嘎嘎嘎！", Color("#fff0c8"))
	await get_tree().create_timer(0.95, false).timeout
	show_status("搞砸了！正式委托还贴在公告板上，重新按印章委托吧。", WARNING_COLOR)
	await get_tree().create_timer(0.8, false).timeout


func _mess_lamps_red() -> void:
	for slot in Content.SLOTS:
		var post: Node2D = _lanterns[slot]
		var lamp: Sprite2D = post.get_node("Lamp")
		var glow: PointLight2D = post.get_node("Glow")
		lamp.texture = LAMP_LIT
		lamp.modulate = Color("#ff6b7a")
		glow.color = Color("#ff5a6e")
		glow.visible = true
		glow.enabled = true
		glow.energy = 0.0
		create_tween().tween_property(glow, "energy", 0.95, 0.16)


func _mess_lamps_out() -> void:
	for slot in Content.SLOTS:
		var post: Node2D = _lanterns[slot]
		var lamp: Sprite2D = post.get_node("Lamp")
		var glow: PointLight2D = post.get_node("Glow")
		glow.enabled = false
		glow.visible = false
		glow.energy = 0.0
		lamp.texture = LAMP_UNLIT
		lamp.modulate = Color("#8f8aa6")


func _mess_wrong_flower(flower: String) -> void:
	var wrong_color: Color = Content.FLOWER_COLORS.get(flower, Color("#ff97ad"))
	var bouquet: Sprite2D = _flower_table.get_node("Bouquet")
	bouquet.texture = FLOWER_BOUQUET
	bouquet.modulate = wrong_color
	_set_bouquet_glow(wrong_color, 1.05)
	var t := create_tween()
	t.tween_property(bouquet, "position", Vector2(3, -18), 0.12)
	t.tween_property(bouquet, "position", Vector2(0, -18), 0.16)


func _set_bouquet_glow(color: Color, energy: float) -> void:
	var glow: PointLight2D = _flower_table.get_node("BouquetGlow")
	glow.color = color
	glow.visible = true
	glow.enabled = true
	glow.energy = 0.0
	create_tween().tween_property(glow, "energy", energy, 0.25)


func _spawn_mess_geese() -> void:
	_clear_mess_geese()
	_mess_geese = Node2D.new()
	_mess_geese.z_index = 9
	add_child(_mess_geese)
	var starts := [Vector2(300, 166), Vector2(288, 150), Vector2(316, 158), Vector2(302, 176)]
	var goals := [Vector2(150, 92), Vector2(404, 104), Vector2(88, 138), Vector2(362, 206)]
	for i in starts.size():
		var goose := Sprite2D.new()
		goose.texture = GOOSE
		goose.position = starts[i]
		goose.scale = Vector2(1.15, 1.15)
		goose.flip_h = i % 2 == 0
		_mess_geese.add_child(goose)
		var fly := goose.create_tween().set_parallel(true)
		fly.tween_property(goose, "position", goals[i], 1.55 + i * 0.08)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		fly.tween_property(goose, "rotation", 0.7 if i % 2 == 0 else -0.7, 0.62)
		fly.chain().tween_property(goose, "rotation", -0.65 if i % 2 == 0 else 0.65, 0.62)
		fly.chain().tween_property(goose, "rotation", 0.0, 0.4)


func _clear_mess_geese() -> void:
	if is_instance_valid(_mess_geese):
		_mess_geese.queue_free()
	_mess_geese = null


func _invoke(hooks: Dictionary, key: String) -> void:
	var hook: Variant = hooks.get(key)
	if hook is Callable:
		(hook as Callable).call()


func _target_pos(key: String) -> Vector2:
	var node: Variant = _targets.get(key)
	if node is Node2D:
		return (node as Node2D).position
	return Vector2.ZERO


# ===================== 复位与查阅标记 =====================
## 同步复位场景视觉（无动画）：清鹅群/彩排、停搞砸 tween、复位灯/花/钟/落叶/装饰灯笼/暮色/萤火。
## 规则状态由控制器 `reset_festival()` 复位；查阅标记（Done/气泡）默认保留（对应归档保留）。
func reset_after_mess() -> void:
	_clear_mess_geese()
	if _dusk_tween and _dusk_tween.is_valid():
		_dusk_tween.kill()
	_dusk_tween = null
	clear_goose_parade()
	for slot in Content.SLOTS:
		reset_lamp(slot)
	var bouquet: Sprite2D = _flower_table.get_node("Bouquet")
	bouquet.texture = FLOWER_EMPTY
	bouquet.modulate = Color(1, 1, 1, 1)
	bouquet.position = Vector2(0, -18)
	var bouquet_glow: PointLight2D = _flower_table.get_node("BouquetGlow")
	bouquet_glow.enabled = false
	bouquet_glow.visible = false
	bouquet_glow.energy = 0.0
	if _bell_tween:
		_bell_tween.kill()
	_bell_swing.rotation = 0.0
	_bell.modulate = Color(1, 1, 1, 1)
	_leaf_pile.show()
	_set_deco_lanterns(false)
	_dusk.color = BASE_DUSK
	_fireflies.emitting = false
	_spirit.recall()


## 归档查阅类线索后点亮场景中的 Done 标记（并收起 NPC 气泡 / 便签星光）。
func mark_visited(key: String) -> void:
	if not _targets.has(key):
		return
	var node: Node = _targets[key]
	if key in Content.NPC_IDS:
		_toggle_child(node, "Bubble", false)
		_toggle_child(node, "Done", true)
	elif key in Content.NOTE_IDS:
		_toggle_child(node, "Sparkle", false)
		_toggle_child(node, "Done", true)


## 清空归档（reset(preserve_archive=false)）时恢复 NPC 气泡 / 便签星光，隐藏 Done。
func reset_read_markers() -> void:
	for npc in Content.NPC_IDS:
		if _targets.has(npc):
			_toggle_child(_targets[npc], "Bubble", true)
			_toggle_child(_targets[npc], "Done", false)
	for note in Content.NOTE_IDS:
		if _targets.has(note):
			_toggle_child(_targets[note], "Sparkle", true)
			_toggle_child(_targets[note], "Done", false)


func _toggle_child(node: Node, child_name: String, shown: bool) -> void:
	var child := node.get_node_or_null(child_name)
	if child is CanvasItem:
		(child as CanvasItem).visible = shown


# ===================== 装饰灯笼 =====================
func _deco_lanterns() -> Array:
	if not is_instance_valid(_deco_root):
		return []
	return _deco_root.get_children()


func _set_deco_lanterns(lit: bool, color: Color = DECO_LANTERN_COLOR) -> void:
	for node in _deco_lanterns():
		var lamp: Sprite2D = node.get_node("Lamp")
		var glow: PointLight2D = node.get_node("Glow")
		lamp.texture = LAMP_LIT if lit else LAMP_UNLIT
		lamp.modulate = color.lightened(0.12) if lit else Color(1, 1, 1, 1)
		glow.color = color
		glow.visible = lit
		glow.enabled = lit
		glow.energy = 0.78 if lit else 0.0


func _light_deco_lanterns() -> void:
	var index := 0
	for node in _deco_lanterns():
		var lamp: Sprite2D = node.get_node("Lamp")
		var glow: PointLight2D = node.get_node("Glow")
		lamp.texture = LAMP_LIT
		lamp.modulate = Color("#ffe0a0")
		glow.color = DECO_LANTERN_COLOR
		glow.visible = true
		glow.enabled = true
		glow.energy = 0.0
		var t := create_tween()
		t.tween_interval(0.18 * index)
		t.tween_property(glow, "energy", 0.82, 0.4)
		index += 1


# ===================== 彩排彩蛋：大鹅合唱团 =====================
func has_goose_parade() -> bool:
	return is_instance_valid(_goose_parade)


func clear_goose_parade() -> void:
	if is_instance_valid(_goose_parade):
		_goose_parade.queue_free()
	_goose_parade = null


## 临时彩排只在灯架上放鹅（不改规则状态；正式委托仍从查验印章开始）。
func play_goose_parade() -> void:
	if is_instance_valid(_goose_parade):
		return
	_goose_parade = Node2D.new()
	_goose_parade.z_index = 8
	add_child(_goose_parade)
	var index := 0
	for slot in Content.SLOTS:
		var goose := Sprite2D.new()
		goose.texture = GOOSE
		goose.flip_h = slot == "right"
		goose.position = _lanterns[slot].position - Vector2(0, 40)
		goose.scale = Vector2.ZERO
		_goose_parade.add_child(goose)
		var leap := goose.create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		leap.tween_property(goose, "scale", Vector2.ONE, 0.38).set_delay(index * 0.16)
		var dance := goose.create_tween().set_loops().set_trans(Tween.TRANS_SINE)
		dance.tween_property(goose, "rotation", 0.24, 0.24 + index * 0.04)
		dance.tween_property(goose, "rotation", -0.24, 0.24 + index * 0.04)
		index += 1


# ===================== 终局标题揭示 =====================
## 终局演出：点亮装饰灯笼、暮色转亮、萤火、标题 The Prompt Game → The Agent Game、重开按钮。
## 状态（busy / 移动锁 / TaskBook 目标）由控制器负责。
func play_finale() -> void:
	_light_deco_lanterns()
	_spirit.recall()
	var light := create_tween()
	light.tween_property(_dusk, "color", FINALE_DUSK, 1.1)
	_fireflies.emitting = true
	_finale.modulate.a = 0.0
	_finale.show()
	_old_title.text = "[center]The Prompt Game[/center]"
	_strike.progress = 0.0
	_new_title.modulate.a = 0.0
	_restart.disabled = true
	var reveal := create_tween()
	reveal.tween_property(_finale, "modulate:a", 1.0, 0.45)
	reveal.tween_interval(0.3)
	reveal.tween_callback(func() -> void:
		_old_title.text = "[center]The [s]Prompt[/s] Game[/center]"
	)
	# 默认字体不画 [s] 删除线，这里用 Strike 控件把 Prompt 划掉，再让 The Agent Game 亮起。
	reveal.tween_property(_strike, "progress", 1.0, 0.34).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	reveal.tween_property(_new_title, "modulate:a", 1.0, 0.5)
	reveal.tween_callback(func() -> void:
		_restart.disabled = false
		_restart.grab_focus()
	)
