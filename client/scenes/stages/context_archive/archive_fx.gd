extends Node

## 第 5 关演出层：闪光 / 震屏 / 灯灵状态 / 小妖劫持 / 卷页随行 / 星炉充能与搞砸演出序列。
## 只负责画面与时序（时长受 DebugHooks.fast_animations 加速），不判定规则、不改游戏状态；
## 由 context_archive.gd 在 _ready 中实例化为子节点并 await 这些 async 演出方法。

const ArchiveMemory = preload("res://scenes/stages/context_archive/archive_memory.gd")
const ArchiveDraw = preload("res://scenes/stages/context_archive/archive_draw.gd")

const LampSpirit = preload("res://scenes/props/lamp_spirit.gd")
const IMP_HOME := Vector2(322, 206)
const FAST_SCALE := 0.12

var _room: Node2D
var _lamp_spirit: LampSpirit
var _imp: Sprite2D
var _carried_page: Sprite2D
var _carried_glow: Sprite2D
var _camera: Camera2D
var _flash: ColorRect

## 当前灯灵演出状态：idle / thinking / casting / happy / hurt / hijacked
var spirit_mode := "idle"

var _clock := 0.0
var _spirit_tween: Tween
var _imp_tween: Tween
var _flash_tween: Tween
var _shake_tween: Tween


func setup(
	room: Node2D,
	lamp_spirit: LampSpirit,
	imp: Sprite2D,
	carried_page: Sprite2D,
	carried_glow: Sprite2D,
	camera: Camera2D,
	flash: ColorRect
) -> void:
	_room = room
	_lamp_spirit = lamp_spirit
	_imp = imp
	_carried_page = carried_page
	_carried_glow = carried_glow
	_camera = camera
	_flash = flash


func _dur(seconds: float) -> float:
	return seconds * (FAST_SCALE if DebugHooks.fast_animations else 1.0)


## 灯灵自己的待机动画由共用场景驱动。
func tick(delta: float) -> void:
	_clock += delta
	_update_carried_bob()


# ===========================================================================
# 状态同步（由 controller 在状态变化时调用）
# ===========================================================================
func sync_carried(carried: String) -> void:
	var show_carried := carried != ""
	_carried_page.visible = show_carried
	_carried_glow.visible = show_carried
	if show_carried:
		var page: Dictionary = ArchiveMemory.PAGES[carried]
		_carried_page.texture = ArchiveDraw.PAGE_TEX[carried]
		_carried_glow.modulate = Color(page["color"].lightened(0.2), 0.6)


func sync_imp(mounted: Array) -> void:
	if mounted.has("imp"):
		if not _imp.visible:
			if _imp_tween and _imp_tween.is_valid():
				_imp_tween.kill()
			_imp.position = IMP_HOME + Vector2(0, -10)
			_imp.rotation = 0.0
			_imp.show()
			_imp_tween = create_tween()
			_imp_tween.tween_property(_imp, "position", IMP_HOME, _dur(0.35)).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	else:
		if _imp_tween and _imp_tween.is_valid():
			_imp_tween.kill()
		_imp.hide()
		_imp.position = IMP_HOME
		_imp.rotation = 0.0


# ===========================================================================
# 灯灵状态与待机动画
# ===========================================================================
func set_spirit_state(mode: String) -> void:
	if mode == "idle" or mode == "thinking":
		reset_spirit_idle()
		spirit_mode = mode
		return
	# 关面板后，异步结算仍可完成，但不应把已经收回的灯灵重新召出来。
	if not _lamp_spirit.panel.visible or _lamp_spirit.state == LampSpirit.State.RECALLING:
		return
	if _spirit_tween and _spirit_tween.is_valid():
		_spirit_tween.kill()
	spirit_mode = mode
	_lamp_spirit.begin_action()
	var home := _lamp_spirit.position
	_lamp_spirit.rotation = 0.0
	match mode:
		"casting":
			_lamp_spirit.modulate = Color.WHITE
			_spirit_tween = create_tween().set_parallel(true)
			_spirit_tween.tween_property(_lamp_spirit, "position", Vector2(238, 150), _dur(0.28)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
			_spirit_tween.tween_property(_lamp_spirit, "scale", Vector2(1.22, 1.22), _dur(0.28))
			_spirit_tween.tween_property(_lamp_spirit, "modulate", Color(2.0, 1.85, 1.35), _dur(0.28))
		"happy":
			_lamp_spirit.modulate = Color(2.0, 1.85, 1.3)
			_spirit_tween = create_tween()
			_spirit_tween.tween_property(_lamp_spirit, "position", home + Vector2(0, -12), _dur(0.24)).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			_spirit_tween.tween_property(_lamp_spirit, "position", home, _dur(0.32)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			_spirit_tween.parallel().tween_property(_lamp_spirit, "rotation", TAU, _dur(0.56))
			_spirit_tween.tween_callback(func() -> void: reset_spirit_idle.call_deferred())
		"hurt":
			_lamp_spirit.modulate = Color(2.3, 0.82, 0.72)
			_spirit_tween = create_tween()
			for i in 5:
				var off := Vector2(4.0 if i % 2 == 0 else -4.0, -2.0 if i % 2 == 0 else 1.0)
				_spirit_tween.tween_property(_lamp_spirit, "position", home + off, _dur(0.07))
			_spirit_tween.tween_property(_lamp_spirit, "position", home, _dur(0.08))
			_spirit_tween.parallel().tween_property(_lamp_spirit, "rotation", -0.5, _dur(0.4))
			_spirit_tween.tween_callback(func() -> void: reset_spirit_idle.call_deferred())
		"hijacked":
			_lamp_spirit.modulate = Color(1.9, 0.72, 2.2)
			_spirit_tween = create_tween()
			_spirit_tween.tween_property(_lamp_spirit, "position", Vector2(230, 160), _dur(0.24)).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			_spirit_tween.parallel().tween_property(_lamp_spirit, "rotation", TAU * 1.5, _dur(0.8))
			_spirit_tween.parallel().tween_property(_lamp_spirit, "modulate", Color(1.9, 0.72, 2.2), _dur(0.3))
		_:
			reset_spirit_idle()


func reset_spirit_idle() -> void:
	if _spirit_tween and _spirit_tween.is_valid():
		_spirit_tween.kill()
	spirit_mode = "idle"
	_lamp_spirit.rotation = 0.0
	_lamp_spirit.modulate = Color.WHITE
	_lamp_spirit.resume_hover()


## 打断正在进行的表情演出，再从当前位置飞回法杖。
func on_panel_closed() -> void:
	if spirit_mode != "idle":
		reset_spirit_idle()


func _update_carried_bob() -> void:
	if _carried_page.visible:
		_carried_page.position = Vector2(18.0, -28.0 + sin(_clock * 3.0) * 1.6)
		_carried_page.rotation = sin(_clock * 2.1) * 0.08
		_carried_glow.position = _carried_page.position


# ===========================================================================
# 演出序列（controller await；顺序与原实现逐帧一致）
# ===========================================================================
## 五类确定性搞砸的演出（overload / imp / freeze / overheat）。
func play_mishap(branch: String, effect: String, wrong_level: int, expected: int) -> void:
	match branch:
		ArchiveMemory.BRANCH_OVERLOAD:
			set_spirit_state("hurt")
			_flash_screen(Color(1.0, 0.22, 0.16), 0.34)
			_shake_camera(4.0, _dur(0.5))
			await _room.play_effect(ArchiveMemory.EFFECT_OVERLOAD, _dur(1.1))
		ArchiveMemory.BRANCH_IMP:
			set_spirit_state("hijacked")
			_imp_hijack_performance()
			_flash_screen(Color(0.58, 0.28, 0.95), 0.36)
			_shake_camera(3.0, _dur(0.42))
			await _room.animate_charge(0.0, _dur(0.45))
			await _room.play_effect(ArchiveMemory.EFFECT_IMP, _dur(1.0))
			await _room.animate_charge(float(expected), _dur(0.4))
			reset_spirit_idle()
		_:
			var wrong := wrong_level if wrong_level >= 0 else expected
			set_spirit_state("hurt")
			_shake_camera(2.4, _dur(0.36))
			if effect == ArchiveMemory.EFFECT_FREEZE:
				_flash_screen(Color(0.55, 0.82, 1.0), 0.3)
				await _room.animate_charge(float(wrong), _dur(0.5))
				await _room.play_effect(ArchiveMemory.EFFECT_FREEZE, _dur(0.95))
			else:
				_flash_screen(Color(1.0, 0.5, 0.24), 0.28)
				await _room.animate_charge(float(wrong), _dur(0.5))
				await _room.play_effect(ArchiveMemory.EFFECT_OVERHEAT, _dur(0.95))
			await _room.animate_charge(float(expected), _dur(0.35))


## 在线模型给出错误档位时的演出（过载/结冰取决于是否超过安全档位）。
func play_wrong_level(level: int, safe: int, expected: int) -> void:
	set_spirit_state("hurt")
	_shake_camera(2.6, _dur(0.36))
	var over := level > safe
	if over:
		_flash_screen(Color(1.0, 0.5, 0.24), 0.28)
	else:
		_flash_screen(Color(0.55, 0.82, 1.0), 0.3)
	await _room.animate_charge(float(level), _dur(0.5))
	await _room.play_effect(ArchiveMemory.EFFECT_OVERHEAT if over else ArchiveMemory.EFFECT_FREEZE, _dur(0.95))
	await _room.animate_charge(float(expected), _dur(0.35))


## 充能成功演出：充到目标档位 → 金闪 → 成功爆发（阶段推进由 controller 处理）。
func play_success(level: int) -> void:
	await _room.animate_charge(float(level), _dur(0.7))
	_flash_screen(Color(1.0, 0.9, 0.62), 0.24)
	await _room.play_effect(ArchiveMemory.EFFECT_SUCCESS, _dur(0.55))


func _flash_screen(color: Color, alpha: float) -> void:
	if _flash_tween and _flash_tween.is_valid():
		_flash_tween.kill()
	_flash.color = Color(color.r, color.g, color.b, 0.0)
	_flash_tween = create_tween()
	_flash_tween.tween_property(_flash, "color:a", alpha, _dur(0.08))
	_flash_tween.tween_property(_flash, "color:a", 0.0, _dur(0.42))


func _shake_camera(strength: float, duration: float) -> void:
	if _shake_tween and _shake_tween.is_valid():
		_shake_tween.kill()
	_camera.offset = Vector2.ZERO
	if DebugHooks.fast_animations:
		return
	_shake_tween = create_tween()
	var steps := 6
	for i in steps:
		var k := 1.0 - float(i) / float(steps)
		var off := Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * strength * k
		_shake_tween.tween_property(_camera, "offset", off, duration / float(steps))
	_shake_tween.tween_property(_camera, "offset", Vector2.ZERO, 0.08)


func _imp_hijack_performance() -> void:
	if _imp_tween and _imp_tween.is_valid():
		_imp_tween.kill()
	_imp.show()
	_imp_tween = create_tween()
	_imp_tween.tween_property(_imp, "position", Vector2(228, 166), _dur(0.28)).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_imp_tween.parallel().tween_property(_imp, "rotation", TAU, _dur(0.42))
	_imp_tween.tween_interval(_dur(0.85))
	_imp_tween.tween_property(_imp, "position", IMP_HOME, _dur(0.35)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_imp_tween.parallel().tween_property(_imp, "rotation", TAU * 2.0, _dur(0.35))
	_imp_tween.tween_callback(func() -> void: _imp.rotation = 0.0)


# ===========================================================================
# 只读快照（供 get_debug_state / 测试断言）
# ===========================================================================
func get_debug_state() -> Dictionary:
	return {
		"spirit_mode": spirit_mode,
		"spirit_position": _lamp_spirit.position,
		"imp_visible": _imp.visible,
		"carried_visible": _carried_page.visible,
		"carried_texture": _carried_page.texture.resource_path if _carried_page.texture != null else "",
		"flash_alpha": _flash.color.a,
		"camera_offset": _camera.offset,
	}
