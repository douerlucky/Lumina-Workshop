extends Node

## 第 5 关 HUD 层（星炉记忆面板 / 炉况面板 / 目标栏 / Toast / 灯灵面板上下文 / 交互提示文案）。
## 只负责呈现与文案，不判定规则、不改游戏状态；规则数值从 ArchiveMemory 读取。
## 由 context_archive.gd 在 _ready 中实例化为子节点并调用 setup()。

const ArchiveMemory = preload("res://scenes/stages/context_archive/archive_memory.gd")

const LAMP_TITLE := "灯灵 · 星炉控温"
const LAMP_TITLE_OVERLOAD := "灯灵 · 记忆超载"
const LAMP_TITLE_IMP := "小妖 · 借我熄个灯！"
const SUCCESS_COLOR := Color("#c4f7e0")
const FEEDBACK_COLOR := Color("#b9e6ff")
const WARNING_COLOR := Color("#ffc889")
const DANGER_COLOR := Color("#ff8f7a")
const PHASE_COLORS: Array[Color] = [Color("#b4dbff"), Color("#ffd3a4"), Color("#d6f0ac")]

var _lamp_panel: Node
var _objective: Label
var _stage_title: Label
var _toast: Label
var _toast_tween: Tween
var _mem_panel_style: StyleBoxFlat
var _mem_fill_style: StyleBoxFlat
var _memory_panel: PanelContainer
var _memory_count: Label
var _memory_bar: ProgressBar
var _memory_chips: Dictionary = {}
var _memory_hint: Label
var _phase_panel: PanelContainer
var _furnace_status: Label
var _phase_pips: Array[ColorRect] = []
var _phase_progress: Label

var _clock := 0.0
var _overloaded := false
var _pips_on := 0


func setup(
	hud_layer: CanvasLayer,
	lamp_panel: Node,
	page_panel: Node,
	objective_label: Label,
	stage_title_label: Label,
	toast_label: Label,
	stage_title_text: String = ""
) -> void:
	_lamp_panel = lamp_panel
	_objective = objective_label
	_stage_title = stage_title_label
	_toast = toast_label
	if _stage_title != null and not stage_title_text.is_empty():
		_stage_title.text = stage_title_text
	_setup_panels(lamp_panel, page_panel)
	_build_hud_panels(hud_layer)


func _setup_panels(lamp_panel: Node, page_panel: Node) -> void:
	var style: StyleBoxFlat = lamp_panel.get_theme_stylebox("panel").duplicate()
	style.bg_color = Color(0.055, 0.065, 0.12, 0.95)
	lamp_panel.add_theme_stylebox_override("panel", style)
	lamp_panel.custom_minimum_size.x = 196.0
	lamp_panel.title.add_theme_font_size_override(&"font_size", 8)
	lamp_panel.instruction.custom_minimum_size.y = 30.0
	lamp_panel.instruction.add_theme_font_size_override(&"font_size", 9)
	lamp_panel.feedback.add_theme_font_size_override(&"font_size", 8)
	lamp_panel.submit_button.add_theme_font_size_override(&"font_size", 8)
	lamp_panel.set_title(LAMP_TITLE)
	lamp_panel.set_placeholder("用自己的话委托灯灵（最多 %d 字）" % ArchiveMemory.MAX_CHARACTERS)
	lamp_panel.clear_preview()

	var paper: StyleBoxFlat = page_panel.get_theme_stylebox("panel").duplicate()
	paper.bg_color = Color("#151429f7")
	paper.border_color = Color("#998361")
	paper.content_margin_left = 5
	paper.content_margin_right = 5
	paper.content_margin_top = 4
	paper.content_margin_bottom = 4
	page_panel.add_theme_stylebox_override("panel", paper)
	page_panel.custom_minimum_size.x = 212.0
	page_panel.body_label.custom_minimum_size.x = 192.0
	page_panel.title_label.add_theme_color_override(&"font_color", Color("#ffe1a0"))
	page_panel.title_label.add_theme_font_size_override(&"font_size", 8)
	page_panel.body_label.add_theme_font_size_override(&"font_size", 9)


func _build_hud_panels(hud_layer: CanvasLayer) -> void:
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.05, 0.055, 0.105, 0.87)
	panel_style.border_color = Color(0.56, 0.53, 0.86, 0.5)
	panel_style.set_border_width_all(1)
	panel_style.set_corner_radius_all(6)
	panel_style.content_margin_left = 7.0
	panel_style.content_margin_top = 5.0
	panel_style.content_margin_right = 7.0
	panel_style.content_margin_bottom = 5.0
	panel_style.shadow_color = Color(0, 0, 0, 0.35)
	panel_style.shadow_size = 3
	panel_style.shadow_offset = Vector2(0, 2)
	_mem_panel_style = panel_style.duplicate()

	# ---- 记忆 HUD（左上）：Token 计数 + 进度条 + 5 卷挂载状态 + 警示/提示 ----
	_memory_panel = PanelContainer.new()
	_memory_panel.name = "MemoryPanel"
	_memory_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_memory_panel.add_theme_stylebox_override(&"panel", _mem_panel_style)
	_memory_panel.position = Vector2(8, 22)
	hud_layer.add_child(_memory_panel)
	hud_layer.move_child(_memory_panel, 1)

	var mv := VBoxContainer.new()
	mv.add_theme_constant_override(&"separation", 3)
	mv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_memory_panel.add_child(mv)

	var mh := HBoxContainer.new()
	mh.add_theme_constant_override(&"separation", 6)
	mh.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mv.add_child(mh)
	var mtitle := Label.new()
	mtitle.text = "星炉记忆"
	mtitle.add_theme_font_size_override(&"font_size", 8)
	mtitle.add_theme_color_override(&"font_color", Color("#cfc9ee"))
	mtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mh.add_child(mtitle)
	var mspacer := Control.new()
	mspacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mspacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mh.add_child(mspacer)
	_memory_count = Label.new()
	_memory_count.text = "0 / 40 Token"
	_memory_count.add_theme_font_size_override(&"font_size", 8)
	_memory_count.add_theme_color_override(&"font_color", Color("#b9e6ff"))
	_memory_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mh.add_child(_memory_count)

	_memory_bar = ProgressBar.new()
	_memory_bar.max_value = float(ArchiveMemory.CAPACITY)
	_memory_bar.show_percentage = false
	_memory_bar.custom_minimum_size = Vector2(0, 5)
	_memory_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar_bg := StyleBoxFlat.new()
	bar_bg.bg_color = Color(0.075, 0.08, 0.15, 0.95)
	bar_bg.border_color = Color(0.32, 0.3, 0.52, 0.8)
	bar_bg.set_border_width_all(1)
	bar_bg.set_corner_radius_all(3)
	_mem_fill_style = StyleBoxFlat.new()
	_mem_fill_style.bg_color = Color("#8fb6ff")
	_mem_fill_style.set_corner_radius_all(3)
	_memory_bar.add_theme_stylebox_override(&"background", bar_bg)
	_memory_bar.add_theme_stylebox_override(&"fill", _mem_fill_style)
	mv.add_child(_memory_bar)

	var chips := HBoxContainer.new()
	chips.name = "Chips"
	chips.add_theme_constant_override(&"separation", 2)
	chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mv.add_child(chips)
	for key in ArchiveMemory.PAGE_KEYS:
		var page: Dictionary = ArchiveMemory.PAGES[key]
		var chip := PanelContainer.new()
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_theme_stylebox_override(&"panel", _make_chip_style(page["color"], false, false))
		var label := Label.new()
		label.text = str(page["short"])
		label.add_theme_font_size_override(&"font_size", 7)
		label.add_theme_color_override(&"font_color", Color("#8a86a8"))
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(label)
		chips.add_child(chip)
		_memory_chips[key] = {"panel": chip, "label": label, "page": page}

	_memory_hint = Label.new()
	_memory_hint.add_theme_font_size_override(&"font_size", 7)
	_memory_hint.add_theme_color_override(&"font_color", Color("#9c98bb"))
	_memory_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mv.add_child(_memory_hint)

	# ---- 炉况 HUD（右上）：当前炉况 + 6 格充能条 + 校准进度 ----
	_phase_panel = PanelContainer.new()
	_phase_panel.name = "PhasePanel"
	_phase_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_phase_panel.add_theme_stylebox_override(&"panel", panel_style)
	_phase_panel.position = Vector2(336, 22)
	_phase_panel.custom_minimum_size.x = 132.0
	hud_layer.add_child(_phase_panel)
	hud_layer.move_child(_phase_panel, 2)

	var pv := VBoxContainer.new()
	pv.add_theme_constant_override(&"separation", 3)
	pv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_phase_panel.add_child(pv)
	var ph := HBoxContainer.new()
	ph.add_theme_constant_override(&"separation", 6)
	ph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(ph)
	var ptitle := Label.new()
	ptitle.text = "星炉校准"
	ptitle.add_theme_font_size_override(&"font_size", 8)
	ptitle.add_theme_color_override(&"font_color", Color("#cfc9ee"))
	ptitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ph.add_child(ptitle)
	var pspacer := Control.new()
	pspacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pspacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ph.add_child(pspacer)
	_furnace_status = Label.new()
	_furnace_status.name = "FurnaceStatus"
	_furnace_status.text = "极寒冰封"
	_furnace_status.add_theme_font_size_override(&"font_size", 8)
	_furnace_status.add_theme_color_override(&"font_color", PHASE_COLORS[0])
	_furnace_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ph.add_child(_furnace_status)

	var pips_row := HBoxContainer.new()
	pips_row.add_theme_constant_override(&"separation", 2)
	pips_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(pips_row)
	for i in 6:
		var pip := ColorRect.new()
		pip.custom_minimum_size = Vector2(9, 5)
		pip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pip.color = Color("#2b2748")
		pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pips_row.add_child(pip)
		_phase_pips.append(pip)

	_phase_progress = Label.new()
	_phase_progress.add_theme_font_size_override(&"font_size", 7)
	_phase_progress.add_theme_color_override(&"font_color", Color("#d3cfea"))
	_phase_progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_phase_progress.text = "当前充能 0 格 · 校准 0 / 2"
	pv.add_child(_phase_progress)


func _make_chip_style(base: Color, active: bool, is_carried: bool) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.content_margin_left = 3.0
	s.content_margin_right = 3.0
	s.content_margin_top = 1.0
	s.content_margin_bottom = 1.0
	s.set_corner_radius_all(3)
	s.set_border_width_all(1)
	if active:
		s.bg_color = Color(base.r, base.g, base.b, 0.34)
		s.border_color = Color(base.r, base.g, base.b, 0.95)
	elif is_carried:
		s.bg_color = Color(0.27, 0.21, 0.12, 0.8)
		s.border_color = Color("#ffd27a")
	else:
		s.bg_color = Color(0.09, 0.095, 0.17, 0.85)
		s.border_color = Color(0.25, 0.24, 0.4, 0.8)
	return s


func _process(delta: float) -> void:
	_clock += delta
	if _memory_hint == null:
		return
	if _overloaded:
		_memory_hint.modulate.a = 0.65 + 0.35 * sin(_clock * 6.5)
	else:
		_memory_hint.modulate.a = 1.0


# ===========================================================================
# 刷新接口（由 controller 在状态变化 / 每帧调用）
# ===========================================================================
## 刷新记忆面板、炉况面板与充能格（mounted/carried/phase 变化时）。
func refresh(mounted: Array, carried: String, phase: int, charge: float, recharging: bool) -> void:
	if _memory_count == null:
		return
	var cost := ArchiveMemory.loaded_cost(mounted)
	var over := cost > ArchiveMemory.CAPACITY
	_overloaded = over
	_memory_count.text = "%d / %d Token" % [cost, ArchiveMemory.CAPACITY]
	_memory_count.add_theme_color_override(&"font_color", DANGER_COLOR if over else Color("#b9e6ff"))
	_memory_bar.value = cost
	_mem_fill_style.bg_color = Color("#ff7a68") if over else Color("#8fb6ff")
	_mem_panel_style.border_color = Color("#ff8f7a") if over else Color(0.56, 0.53, 0.86, 0.5)
	for key in ArchiveMemory.PAGE_KEYS:
		var entry: Dictionary = _memory_chips[key]
		var page: Dictionary = entry["page"]
		var chip: PanelContainer = entry["panel"]
		var label: Label = entry["label"]
		var is_mounted := key in mounted
		var is_carried := key == carried
		chip.add_theme_stylebox_override(&"panel", _make_chip_style(page["color"], is_mounted, is_carried))
		if is_mounted:
			label.add_theme_color_override(&"font_color", page["color"].lightened(0.45))
		elif is_carried:
			label.add_theme_color_override(&"font_color", Color("#ffe3b0"))
		else:
			label.add_theme_color_override(&"font_color", Color("#8a86a8"))
	if over:
		_memory_hint.text = "记忆超载"
		_memory_hint.add_theme_color_override(&"font_color", DANGER_COLOR)
	elif carried != "":
		_memory_hint.text = "手中 · %s" % ArchiveMemory.PAGES[carried]["short"]
		_memory_hint.add_theme_color_override(&"font_color", WARNING_COLOR)
	else:
		_memory_hint.text = "尚未放入卷页" if mounted.is_empty() else "已挂载 %d 卷" % mounted.size()
		_memory_hint.add_theme_color_override(&"font_color", Color("#d3cfea"))
	var ph := clampi(phase, 0, 2)
	_furnace_status.text = ArchiveMemory.phase_name(phase) if phase < ArchiveMemory.PHASES.size() else "校准完成"
	_furnace_status.add_theme_color_override(&"font_color", PHASE_COLORS[ph])
	if phase >= ArchiveMemory.PHASES.size():
		_lamp_panel.submit_button.text = "校准完成 · Esc 收起"
		_lamp_panel.instruction.editable = false
	else:
		_lamp_panel.submit_button.text = "提交第一轮" if phase == 0 else "提交第二轮"
	refresh_pips(phase, charge, recharging)


## 刷新 6 格充能条与校准进度（演出中每帧调用：recharging 时跟随 room.charge）。
func refresh_pips(phase: int, charge: float, recharging: bool) -> void:
	if _phase_pips.is_empty():
		return
	var ph := clampi(phase, 0, 2)
	var shown := int(round(charge)) if recharging else ArchiveMemory.expected_charge(phase)
	for i in _phase_pips.size():
		var pip: ColorRect = _phase_pips[i]
		pip.color = PHASE_COLORS[ph].darkened(0.12) if i < shown else Color("#2b2748")
	_pips_on = clampi(shown, 0, 6)
	if _phase_progress:
		_phase_progress.text = "当前充能 %d 格 · 校准 %d / 2" % [_pips_on, mini(phase, 2)]


## 关卡目标只收进手账。开门时才在场景里显示结果。
func refresh_status(phase: int) -> String:
	_objective.visible = phase >= ArchiveMemory.PHASES.size()
	if _objective.visible:
		_objective.text = "星炉已稳定 · 通往庆典广场的星门已开启"
	elif phase == 1:
		_objective.text = "冰层消融，炉壁显出暗裂。星炉还需一次校准。"
	else:
		_objective.text = "挑选可靠的卷页，委托灯灵校准星炉，让星门重开。"
	return _objective.text


## 场景切换失败等异常时的目标栏提示（下次 refresh_status 会覆盖）。
func show_objective_error(text: String) -> void:
	if _objective != null:
		_objective.text = text
		_objective.show()


## 刷新灯灵面板的上下文说明（记忆预算、已挂载卷页、手中未挂载提示）。
func refresh_lamp_context(mounted: Array, carried: String) -> void:
	if not _lamp_panel.visible:
		return
	var names := PackedStringArray()
	for key in mounted:
		names.append(str(ArchiveMemory.PAGES[key]["short"]))
	var context := "无" if names.is_empty() else "、".join(names)
	var text := "记忆 %d / %d Token · 已挂载：%s" % [ArchiveMemory.loaded_cost(mounted), ArchiveMemory.CAPACITY, context]
	if carried != "":
		text += "\n手中的《%s》还不在法阵里。" % ArchiveMemory.PAGES[carried]["short"]
	_lamp_panel.set_title(LAMP_TITLE)
	_lamp_panel.show_feedback(text, FEEDBACK_COLOR, 32)


func refresh_submit_enabled(phase: int, request_pending: bool, recharging: bool) -> void:
	if _lamp_panel != null:
		_lamp_panel.set_submit_enabled(not request_pending and not recharging and phase < ArchiveMemory.PHASES.size())


## 交互提示文案（靠近目标时显示在露米娜头顶）。
func prompt_text_for(target: Dictionary, carried: String) -> String:
	match str(target.get("kind", "")):
		"stele":
			return "空格 阅读石碑"
		"rune":
			return "E 召唤灯灵" if carried == "" else "Q 放入记忆槽 · E 召唤灯灵"
		"page", "mounted":
			var short_name: String = ArchiveMemory.PAGES[target.key]["short"]
			if carried != "":
				return "空格 阅读「%s」" % short_name
			var action := "拿起" if target.kind == "page" else "取回"
			return "空格阅读 · E %s「%s」" % [action, short_name]
		"home":
			return "E 放回原处"
	return ""


## Toast 轻提示（自动淡出）。
func show_toast(text: String, color: Color = WARNING_COLOR) -> void:
	if _toast == null:
		return
	if _toast_tween and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast.text = text
	_toast.add_theme_color_override(&"font_color", color)
	_toast.modulate.a = 1.0
	_toast.show()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.7)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.35)
	_toast_tween.tween_callback(func() -> void: _toast.hide())


# ===========================================================================
# 只读快照（供 get_debug_state / 测试断言）
# ===========================================================================
func get_debug_state() -> Dictionary:
	return {
		"memory_count_text": memory_count_text(),
		"memory_hint_text": memory_hint_text(),
		"memory_panel_visible": memory_panel_visible(),
		"furnace_status_text": furnace_status_text(),
		"phase_progress_text": phase_progress_text(),
		"phase_pips_on": _pips_on,
		"objective_text": objective_text(),
		"stage_title_text": stage_title_text(),
		"toast_text": toast_text(),
		"toast_visible": toast_visible(),
		"lamp_title_text": lamp_title_text(),
		"lamp_feedback_text": lamp_feedback_text(),
		"lamp_submit_disabled": lamp_submit_disabled(),
	}


func memory_count_text() -> String:
	return _memory_count.text if _memory_count != null else ""


func memory_hint_text() -> String:
	return _memory_hint.text if _memory_hint != null else ""


func memory_panel_visible() -> bool:
	return _memory_panel != null and _memory_panel.visible


func furnace_status_text() -> String:
	return _furnace_status.text if _furnace_status != null else ""


func phase_progress_text() -> String:
	return _phase_progress.text if _phase_progress != null else ""


func objective_text() -> String:
	return _objective.text if _objective != null else ""


func stage_title_text() -> String:
	return _stage_title.text if _stage_title != null else ""


func toast_text() -> String:
	return _toast.text if _toast != null else ""


func toast_visible() -> bool:
	return _toast != null and _toast.visible


func lamp_title_text() -> String:
	var title: Label = _lamp_panel.get("title") if _lamp_panel != null else null
	return title.text if title != null else ""


func lamp_feedback_text() -> String:
	var feedback: Label = _lamp_panel.get("feedback") if _lamp_panel != null else null
	return feedback.text if feedback != null else ""


func lamp_submit_disabled() -> bool:
	var button: Button = _lamp_panel.get("submit_button") if _lamp_panel != null else null
	return button.disabled if button != null else true
