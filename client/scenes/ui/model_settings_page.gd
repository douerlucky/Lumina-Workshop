extends VBoxContainer

## 只在「设置」中打开此页时创建。已保存的密钥永不回填到输入框。
signal back_pressed

const MenuStyle = preload("res://scenes/ui/menu_style.gd")

var _url: LineEdit
var _model: LineEdit
var _key: LineEdit
var _status: Label
var _clear: Button
var _confirm_button: Button


func _ready() -> void:
	name = "ModelSettingsPage"
	add_theme_constant_override(&"separation", 7)
	var header := HBoxContainer.new()
	var title := MenuStyle.make_label("在线模型", MenuStyle.FONT_HEADING, MenuStyle.COLOR_GOLD_BRIGHT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var subtitle := "OpenAI 兼容接口"
	header.add_child(MenuStyle.make_label(subtitle, MenuStyle.FONT_BODY, MenuStyle.COLOR_SKY))
	add_child(header)
	add_child(MenuStyle.make_divider())

	_url = _add_field("ModelBaseURL", "接口地址", "例如 https://api.deepseek.com")
	_model = _add_field("ModelName", "模型名", "填写服务商提供的模型 ID")
	_key = _add_field("ModelAPIKey", "API Key", "")
	_key.secret = true
	_key.drag_and_drop_selection_enabled = false
	_key.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_PASSWORD

	var notice := "自填密钥以明文保存在本机，请勿分享配置文件。"
	var note := MenuStyle.make_label(
		"第 3～6 关会将指令和关卡上下文发给服务商，可能产生费用。\n" + notice,
		MenuStyle.FONT_BODY, MenuStyle.COLOR_MUTED, false)
	add_child(note)
	_status = MenuStyle.make_label("", MenuStyle.FONT_BODY + 1, MenuStyle.COLOR_MUTED, false)
	_status.name = "ModelStatus"
	_status.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_status)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override(&"separation", 8)
	add_child(footer)
	_clear = MenuStyle.make_button("清除并离线", "secondary", MenuStyle.FONT_BODY, Vector2(76, 24))
	_clear.name = "ClearModelButton"
	_clear.pressed.connect(_on_clear)
	footer.add_child(_clear)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(spacer)
	var back := MenuStyle.make_button("返回", "secondary", MenuStyle.FONT_BODY, Vector2(62, 24))
	back.name = "ModelBackButton"
	back.pressed.connect(back_pressed.emit)
	footer.add_child(back)
	var save := MenuStyle.make_button("保存并启用", "primary", MenuStyle.FONT_BODY + 1, Vector2(78, 24))
	save.name = "SaveModelButton"
	save.pressed.connect(_on_save)
	footer.add_child(save)

	# 回车依次前进，最后一个输入框只聚焦保存按钮，不直接提交。
	_url.text_submitted.connect(func(_text: String): _model.grab_focus())
	_model.text_submitted.connect(func(_text: String): _key.grab_focus())
	_key.text_submitted.connect(func(_text: String): save.grab_focus())
	# Tab 先到保存，避免在密钥框后误选清除。方向键仍按按钮的实际位置导航。
	var order: Array[Control] = [_url, _model, _key, save, back, _clear]
	for i in order.size():
		order[i].focus_next = order[i].get_path_to(order[(i + 1) % order.size()])
		order[i].focus_previous = order[i].get_path_to(order[i - 1])
	_load_fields()
	_url.grab_focus()


func _add_field(node_name: String, caption: String, hint: String) -> LineEdit:
	var row := HBoxContainer.new()
	var label := MenuStyle.make_label(caption, MenuStyle.FONT_BUTTON)
	label.custom_minimum_size.x = 60
	row.add_child(label)
	var field := LineEdit.new()
	field.name = node_name
	field.placeholder_text = hint
	field.custom_minimum_size.y = 25
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_font_size_override(&"font_size", MenuStyle.FONT_BUTTON)
	field.add_theme_color_override(&"font_color", MenuStyle.COLOR_IVORY)
	field.add_theme_color_override(&"font_placeholder_color", MenuStyle.COLOR_MUTED)
	field.add_theme_stylebox_override(&"normal", MenuStyle._box(Color("#10192c"), Color("#344567")))
	field.add_theme_stylebox_override(&"focus", MenuStyle._box(Color.TRANSPARENT, MenuStyle.COLOR_GOLD))
	field.text_changed.connect(_on_edited)
	row.add_child(field)
	add_child(row)
	return field


func _load_fields() -> void:
	var saved := GameSettings.get_model_settings()
	_url.text = saved.base_url
	_model.text = saved.model
	_key.text = ""
	_key.placeholder_text = "留空保留原密钥，换地址需重新填写" if saved.has_key else "粘贴服务商提供的密钥"
	if saved.has_key:
		_set_status("本机已保存密钥。", MenuStyle.COLOR_MINT)
	elif saved.offline:
		_set_status("已关闭在线模型，当前使用离线规则。")
	else:
		_set_status("填写 API Key 即可启用。也可直接离线游玩。")


func _set_status(message: String, color: Color = MenuStyle.COLOR_MUTED) -> void:
	_confirm_button = null
	_clear.text = "清除并离线"
	_status.text = message
	_status.add_theme_color_override(&"font_color", color)


func _on_edited(_text: String) -> void:
	_set_status("修改尚未保存，返回将放弃本次修改。", MenuStyle.COLOR_AMBER)


func _on_save() -> void:
	AudioManager.play_sfx("ui_click")
	var error := GameSettings.save_model_settings(_url.text, _model.text, _key.text)
	if not error.is_empty():
		_set_status(error, MenuStyle.COLOR_CORAL)
		return
	_load_fields()
	_set_status("已保存，下次指令将使用新配置。", MenuStyle.COLOR_MINT)


func _on_clear() -> void:
	AudioManager.play_sfx("ui_click")
	if _confirm_button != _clear:
		_set_status("再次点击将清除本机配置并切换到离线规则。", MenuStyle.COLOR_AMBER)
		_confirm_button = _clear
		_clear.text = "确认清除"
		return
	var error := GameSettings.clear_model_settings()
	if not error.is_empty():
		_set_status(error, MenuStyle.COLOR_CORAL)
		return
	_load_fields()
