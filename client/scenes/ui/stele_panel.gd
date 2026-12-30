extends PanelContainer

signal panel_closed

@onready var title_label: Label = %Title
@onready var body_label: Label = %Body

var _panel_tween: Tween
var _closing: bool = false


func _ready() -> void:
	# 模态互斥：登记到 TaskBook（自动加入 modal_ui group，可见性变化即时同步）。
	TaskBook.register_modal(self)


# placement 支持 "right" / "left" / "bottom" / "top"
func open_near(anchor_screen_pos: Vector2, title_text: String, body_text: String, placement: String = "right") -> void:
	AudioManager.play_sfx("book_page")
	_closing = false
	title_label.text = title_text
	body_label.text = body_text
	# 先归零高度再重算，防止 autowrap 残留把卡片拉成超长条
	size = Vector2(custom_minimum_size.x, 0.0)
	show()
	reset_size()

	var viewport_size := get_viewport_rect().size
	var target_pos := _calc_near_position(anchor_screen_pos, size, viewport_size, placement)

	if _panel_tween and _panel_tween.is_valid():
		_panel_tween.kill()
	position = target_pos + Vector2(0.0, 6.0)
	modulate.a = 0.0

	_panel_tween = create_tween().set_parallel(true)
	_panel_tween.tween_property(self, "position:y", target_pos.y, 0.22)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_panel_tween.tween_property(self, "modulate:a", 1.0, 0.2)


func close() -> void:
	if not visible or _closing:
		return
	AudioManager.play_sfx("ui_click", 0.82)
	_closing = true
	if _panel_tween and _panel_tween.is_valid():
		_panel_tween.kill()
	_panel_tween = create_tween().set_parallel(true)
	_panel_tween.tween_property(self, "position:y", position.y + 6.0, 0.16)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_panel_tween.tween_property(self, "modulate:a", 0.0, 0.15)
	_panel_tween.chain().tween_callback(func() -> void:
		_closing = false
		hide()
		panel_closed.emit()
	)


static func _calc_near_position(anchor: Vector2, panel_size: Vector2, viewport_size: Vector2, placement: String) -> Vector2:
	var margin := 8.0
	var x := anchor.x + 18.0
	var y := anchor.y - panel_size.y * 0.65

	match placement:
		"left":
			x = anchor.x - panel_size.x - 18.0
		"bottom":
			x = anchor.x - panel_size.x * 0.5
			y = anchor.y + 10.0
		"top":
			x = anchor.x - panel_size.x * 0.5
			y = anchor.y - panel_size.y - 44.0
		_: # "right"
			if x + panel_size.x > viewport_size.x - margin:
				x = anchor.x - panel_size.x - 18.0

	x = clampf(x, margin, viewport_size.x - panel_size.x - margin)
	y = clampf(y, margin, viewport_size.y - panel_size.y - margin)
	return Vector2(x, y)
