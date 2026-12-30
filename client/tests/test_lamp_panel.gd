extends RefCounted

## LampPanel UI-level input contract (P1-7).
##
## Every Enter / Shift+Enter assertion drives a REAL key event into the focused
## instruction TextEdit and goes through `_on_instruction_gui_input` -> signal /
## stage handler paths — never a direct `_on_submit_pressed()` call.
##
## Covered:
##   * plain Enter and keypad Enter submit exactly the current text once;
##   * Shift+Enter inserts a newline without submitting (and the following Enter
##     then submits the multi-line text);
##   * Ctrl/Alt + Enter and echo Enter do not submit;
##   * focus is grabbed on open, releasing focus stops Enter submission,
##     re-focusing restores it, and `editing_changed` mirrors focus;
##   * disabled submit button / non-editable (`set_submitting`) block Enter;
##   * empty input emits `instruction_submitted("")` from the panel, and the real
##     ruin_shrine handler rejects that empty submission with a question;
##   * IME: the Godot 4.8 IME API surface and the `has_ime_text()` guard are
##     checked. Headless cannot create an OS composition: calling
##     `DisplayServer.ime_get_text()` prints "IME ... not supported by this
##     display server" and `TextEdit.has_ime_text()` is a non-virtual native
##     method (a GDScript override is never dispatched), so the guard is covered
##     by API checks + a source-contract check + modifier/echo behaviour; real
##     IME composition remains a manual desktop check.
##
## Note: `find_child`/`get_node` names follow `client/scenes/ui/lamp_panel.tscn`.

const PANEL_SCENE := "res://scenes/ui/lamp_panel.tscn"
const PANEL_SCRIPT := "res://scenes/ui/lamp_panel.gd"
const RUIN_SCENE := "res://scenes/stages/ruin_shrine/ruin_stage.tscn"
const RUIN_RUNE := Vector2(176, 150)
const RUIN_CORRECT := "先红、再蓝、最后绿。同色从小到大。"
const RUIN_CORRECT_ORDER := ["R1", "R3", "B1", "B2", "G2", "G3"]


func run(h, _runner: SceneTree) -> void:
	await _test_enter_shift_enter(h)
	await _test_focus_disabled_empty(h)
	await _test_ime_contract(h)
	await _test_stage_enter_path(h)


# ========== helpers ==========

func _make_panel(h) -> Node:
	var packed: PackedScene = load(PANEL_SCENE)
	if packed == null:
		return null
	var panel: Node = packed.instantiate()
	h.tree.root.add_child(panel)
	await h.wait_frames(2)
	return panel


func _free_panel(h, panel: Node) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	panel.queue_free()
	await h.wait_frames(3)


func _open_panel(h, panel: Node) -> Node:
	panel.call("open_near", Vector2(176, 140))
	await h.wait_frames(4)
	return panel.get("instruction")


## Presses a real key through the engine input pipeline (viewport GUI routing).
func _press_key(h, keycode: int, modifiers: Dictionary = {}, echo: bool = false) -> void:
	var down := InputEventKey.new()
	down.keycode = keycode
	down.physical_keycode = keycode
	down.pressed = true
	down.echo = echo
	down.shift_pressed = bool(modifiers.get("shift", false))
	down.ctrl_pressed = bool(modifiers.get("ctrl", false))
	down.alt_pressed = bool(modifiers.get("alt", false))
	Input.parse_input_event(down)
	await h.wait_frames(2)
	if not echo:
		var up := InputEventKey.new()
		up.keycode = keycode
		up.physical_keycode = keycode
		up.pressed = false
		up.shift_pressed = bool(modifiers.get("shift", false))
		up.ctrl_pressed = bool(modifiers.get("ctrl", false))
		up.alt_pressed = bool(modifiers.get("alt", false))
		Input.parse_input_event(up)
		await h.wait_frames(2)


func _set_caret_end(editor: TextEdit) -> void:
	var last_line: int = maxi(editor.get_line_count() - 1, 0)
	editor.set_caret_line(last_line)
	editor.set_caret_column(editor.get_line(last_line).length())


func _handler_body(source: String) -> String:
	var start := source.find("func _on_instruction_gui_input")
	if start < 0:
		return ""
	var rest := source.substr(start + 1)
	var next_func := rest.find("\nfunc ")
	if next_func < 0:
		return source.substr(start)
	return source.substr(start, next_func + 1)


# ========== 1. Enter / Shift+Enter through the real gui_input path ==========

func _test_enter_shift_enter(h) -> void:
	h.section("LampPanel · Enter / Shift+Enter via real key events")
	var panel: Node = await _make_panel(h)
	if panel == null:
		h.check("LampPanel scene loads", false, PANEL_SCENE)
		return
	var submitted: Array[String] = []
	var editing: Array[bool] = []
	panel.connect("instruction_submitted", func(text: String) -> void: submitted.append(text))
	panel.connect("editing_changed", func(active: bool) -> void: editing.append(active))

	var editor: TextEdit = await _open_panel(h, panel)
	var submit_button: Button = panel.get("submit_button")

	h.check("LampPanel is visible after open_near", panel.visible)
	h.check("instruction TextEdit exists", editor != null and editor is TextEdit)
	h.check("open grabs keyboard focus on the instruction field", editor.has_focus())
	h.check("editing_changed(true) emitted on open focus", true in editing)
	h.check("submit button starts enabled", submit_button.disabled == false)

	# --- plain Enter ---
	editor.text = RUIN_CORRECT
	await h.wait_frames(2)
	await _press_key(h, KEY_ENTER)
	h.eq("Enter emits instruction_submitted once", submitted.size(), 1)
	h.eq("Enter submits the exact current text", submitted[0] if not submitted.is_empty() else "", RUIN_CORRECT)
	h.eq("Enter does not insert a newline into the field", editor.text, RUIN_CORRECT)
	h.check("panel stays open after Enter (owner closes it)", panel.visible)
	h.check("focus stays on the instruction field after Enter", editor.has_focus())

	# --- keypad Enter ---
	submitted.clear()
	await _press_key(h, KEY_KP_ENTER)
	h.eq("keypad Enter submits once", submitted.size(), 1)
	h.eq("keypad Enter submits the current text", submitted[0] if not submitted.is_empty() else "", RUIN_CORRECT)
	h.eq("keypad Enter does not modify the text", editor.text, RUIN_CORRECT)

	# --- Shift+Enter inserts a newline, no submit ---
	submitted.clear()
	editor.text = "第一行"
	await h.wait_frames(2)
	_set_caret_end(editor)
	await h.wait_frames(2)
	await _press_key(h, KEY_ENTER, {"shift": true})
	h.eq("Shift+Enter does not submit", submitted.size(), 0)
	var after_shift: String = editor.text
	h.check("Shift+Enter inserts a newline", after_shift.contains("\n") and after_shift.replace("\n", "") == "第一行",
		"text=%s" % after_shift.c_escape())
	h.check("panel stays open after Shift+Enter", panel.visible)

	# A following plain Enter submits the multi-line text exactly as edited.
	await _press_key(h, KEY_ENTER)
	h.eq("Enter after Shift+Enter submits once", submitted.size(), 1)
	h.eq("Enter submits the multi-line text including the newline", submitted[0] if not submitted.is_empty() else "", after_shift)
	h.check("multi-line submission keeps the newline in the field", editor.text.contains("\n"))

	# --- Ctrl+Enter / Alt+Enter are not plain Enter ---
	for modifier: String in ["ctrl", "alt"]:
		submitted.clear()
		editor.text = "mod-" + modifier
		await h.wait_frames(2)
		_set_caret_end(editor)
		await h.wait_frames(2)
		await _press_key(h, KEY_ENTER, {modifier: true})
		h.eq("%s+Enter does not submit" % modifier.capitalize(), submitted.size(), 0)
		h.check("%s+Enter leaves the panel open" % modifier.capitalize(), panel.visible)

	# --- echo Enter (auto-repeat) does not submit ---
	submitted.clear()
	editor.text = "echo"
	await h.wait_frames(2)
	await _press_key(h, KEY_ENTER, {}, true)
	h.eq("echo Enter does not submit", submitted.size(), 0)
	h.eq("echo Enter does not modify the text", editor.text, "echo")
	h.check("echo Enter does not close the panel", panel.visible)

	await _free_panel(h, panel)


# ========== 2. focus / disabled / non-editable / empty input ==========

func _test_focus_disabled_empty(h) -> void:
	h.section("LampPanel · focus / disabled / non-editable / empty input")
	var panel: Node = await _make_panel(h)
	if panel == null:
		h.check("LampPanel scene loads for state test", false, PANEL_SCENE)
		return
	var submitted: Array[String] = []
	var editing: Array[bool] = []
	panel.connect("instruction_submitted", func(text: String) -> void: submitted.append(text))
	panel.connect("editing_changed", func(active: bool) -> void: editing.append(active))
	var editor: TextEdit = await _open_panel(h, panel)
	var submit_button: Button = panel.get("submit_button")

	# --- unfocused field ignores Enter ---
	editor.text = "focus-test"
	await h.wait_frames(2)
	editor.release_focus()
	await h.wait_frames(3)
	h.check("release_focus drops focus", not editor.has_focus())
	h.check("editing_changed(false) emitted on focus loss", editing.has(false))
	await _press_key(h, KEY_ENTER)
	h.eq("Enter without focus does not submit", submitted.size(), 0)
	h.check("unfocused Enter does not close the panel", panel.visible)

	# Refocusing restores Enter submission and emits editing_changed(true).
	editing.clear()
	editor.grab_focus()
	await h.wait_frames(3)
	h.check("grab_focus restores focus", editor.has_focus())
	h.check("editing_changed(true) emitted on refocus", editing.has(true))
	await _press_key(h, KEY_ENTER)
	h.eq("Enter submits again after refocus", submitted.size(), 1)
	h.eq("refocused Enter submits current text", submitted[0] if not submitted.is_empty() else "", "focus-test")

	# --- disabled submit button blocks Enter ---
	submitted.clear()
	panel.call("set_submit_enabled", false)
	await h.wait_frames(2)
	h.check("set_submit_enabled(false) disables the button", submit_button.disabled)
	await _press_key(h, KEY_ENTER)
	h.eq("Enter does not submit while the submit button is disabled", submitted.size(), 0)
	h.eq("disabled Enter leaves the text intact", editor.text, "focus-test")
	panel.call("set_submit_enabled", true)
	await h.wait_frames(2)
	await _press_key(h, KEY_ENTER)
	h.eq("Enter submits again after re-enabling the button", submitted.size(), 1)

	# --- set_submitting(true) disables editing + button ---
	submitted.clear()
	panel.call("set_submitting", true)
	await h.wait_frames(2)
	h.check("set_submitting(true) makes the field non-editable", editor.editable == false)
	h.check("set_submitting(true) disables the button", submit_button.disabled)
	await _press_key(h, KEY_ENTER)
	h.eq("Enter does not submit while submitting", submitted.size(), 0)
	panel.call("set_submitting", false)
	await h.wait_frames(2)
	h.check("set_submitting(false) restores editability", editor.editable == true and submit_button.disabled == false)
	await _press_key(h, KEY_ENTER)
	h.eq("Enter submits again after submitting ends", submitted.size(), 1)

	# --- empty input: the panel emits "", stage handlers own the rejection ---
	submitted.clear()
	editor.text = ""
	await h.wait_frames(2)
	_set_caret_end(editor)
	await _press_key(h, KEY_ENTER)
	h.eq("empty input Enter still emits one signal (panel contract)", submitted.size(), 1)
	h.eq("empty input Enter emits an empty string", submitted[0] if not submitted.is_empty() else "<none>", "")
	h.check("empty input Enter does not close the panel", panel.visible)

	# --- explicit close releases focus and emits panel_closed ---
	var closed: Array[bool] = []
	panel.connect("panel_closed", func() -> void: closed.append(true))
	panel.call("close")
	await h.wait_until(func() -> bool: return not panel.visible, 90, "panel closes")
	h.check("close() hides the panel and emits panel_closed", not panel.visible and not closed.is_empty())
	await _free_panel(h, panel)


# ========== 3. IME API + guard contract ==========

func _test_ime_contract(h) -> void:
	h.section("LampPanel · IME composition API + guard contract (headless limitation)")
	var panel: Node = await _make_panel(h)
	if panel == null:
		h.check("LampPanel scene loads for IME test", false, PANEL_SCENE)
		return
	var submitted: Array[String] = []
	panel.connect("instruction_submitted", func(text: String) -> void: submitted.append(text))
	var editor: TextEdit = await _open_panel(h, panel)
	editor.text = "输入法"
	await h.wait_frames(2)

	# Godot 4.8 TextEdit exposes the IME API. Headless has no composition, so
	# has_ime_text() is false and the composition-only calls are safe no-ops.
	h.check("TextEdit exposes has_ime_text()", editor.has_method("has_ime_text"))
	h.check("TextEdit exposes cancel_ime()", editor.has_method("cancel_ime"))
	h.check("TextEdit exposes apply_ime()", editor.has_method("apply_ime"))
	h.check("TextEdit exposes get_line_with_ime()", editor.has_method("get_line_with_ime"))
	h.check("no active IME composition in headless -> has_ime_text() == false", editor.has_ime_text() == false)
	h.eq("get_line_with_ime(0) returns the current line", editor.get_line_with_ime(0), "输入法")
	editor.cancel_ime()
	editor.apply_ime()
	await h.wait_frames(2)
	h.check("cancel_ime()/apply_ime() with no composition are safe no-ops",
		editor.has_ime_text() == false and editor.text == "输入法" and submitted.is_empty())

	# InputEventKey has no composition flag; Enter-while-composing is detectable
	# only through TextEdit.has_ime_text().
	var probe := InputEventKey.new()
	h.check("InputEventKey carries no is_composing flag (guard must use TextEdit)",
		probe.get("is_composing") == null and not probe.has_method("is_composing"))

	# The guard's modifier side: only plain Enter / keypad Enter match.
	var plain := InputEventKey.new()
	plain.keycode = KEY_ENTER
	plain.physical_keycode = KEY_ENTER
	plain.pressed = true
	h.eq("plain Enter keycode_with_modifiers() == KEY_ENTER", plain.get_keycode_with_modifiers(), KEY_ENTER)
	var kp := InputEventKey.new()
	kp.keycode = KEY_KP_ENTER
	kp.physical_keycode = KEY_KP_ENTER
	kp.pressed = true
	h.eq("keypad Enter keycode_with_modifiers() == KEY_KP_ENTER", kp.get_keycode_with_modifiers(), KEY_KP_ENTER)
	var shifted := InputEventKey.new()
	shifted.keycode = KEY_ENTER
	shifted.physical_keycode = KEY_ENTER
	shifted.pressed = true
	shifted.shift_pressed = true
	h.check("Shift+Enter keycode_with_modifiers() != KEY_ENTER (newline path)",
		shifted.get_keycode_with_modifiers() != KEY_ENTER and shifted.get_keycode_with_modifiers() != KEY_KP_ENTER)

	# Source contract: `_on_instruction_gui_input` must keep the IME guard and
	# evaluate it before emitting/forwarding the submission.
	var source := FileAccess.get_file_as_string(PANEL_SCRIPT)
	h.check("lamp_panel.gd source is readable", not source.is_empty())
	var body := _handler_body(source)
	h.check("Enter handler still routes through get_keycode_with_modifiers()", body.contains("get_keycode_with_modifiers()"))
	h.check("Enter handler keeps the instruction.has_ime_text() composition guard", body.contains("has_ime_text()"))
	var ime_index := body.find("has_ime_text()")
	var submit_index := body.find("_on_submit_pressed()")
	h.check("IME guard is evaluated before _on_submit_pressed()",
		ime_index >= 0 and submit_index >= 0 and ime_index < submit_index,
		"ime_index=%d submit_index=%d" % [ime_index, submit_index])

	# No composition is active, so a real Enter still submits.
	submitted.clear()
	await _press_key(h, KEY_ENTER)
	h.eq("Enter submits normally when has_ime_text() is false", submitted.size(), 1)
	h.eq("normal Enter submits the IME-config text", submitted[0] if not submitted.is_empty() else "", "输入法")
	await _free_panel(h, panel)


# ========== 4. Stage path: real Enter on a real stage ==========

func _test_stage_enter_path(h) -> void:
	h.section("LampPanel · Enter drives a real stage (ruin_shrine empty + correct submit)")
	var stage: Node = await h.make_stage(RUIN_SCENE)
	if stage == null:
		h.check("ruin_shrine loads for LampPanel Enter test", false)
		return
	await h.place_lumina(stage, RUIN_RUNE)
	await h.send_key(KEY_E)
	var opened: bool = await h.wait_until(func() -> bool: return h.node_visible(stage, "HUD/LampPanel"), 120, "ruin lamp opens")
	h.check("E at the rune opens LampPanel with focus on the field", opened)
	if not opened:
		await h.free_stage(stage)
		return
	var panel: Node = stage.get_node("HUD/LampPanel")
	var editor: TextEdit = panel.get("instruction")
	h.check("stage-opened LampPanel focuses the instruction field", editor.has_focus())

	# Empty input via real Enter: the panel emits "", the stage answers with a
	# question and does not submit / advance.
	editor.text = ""
	await h.wait_frames(2)
	_set_caret_end(editor)
	await _press_key(h, KEY_ENTER)
	await h.wait_frames(4)
	h.contains("empty Enter shows the stage's guidance question", str(panel.get("feedback").text), "先写下")
	h.check("empty Enter does not open the gate", stage.get("gate_open") == false)
	h.check("empty Enter leaves the altar empty", (stage.get("altar_order") as Array).is_empty())
	h.check("empty Enter does not leave a pending submission", stage.get("submission_pending") == false)
	h.check("panel stays open after empty Enter", h.node_visible(stage, "HUD/LampPanel"))

	# Correct instruction via real Enter: panel signal -> stage -> backend stub
	# (offline rule) -> gate opens.
	editor.text = RUIN_CORRECT
	await h.wait_frames(2)
	_set_caret_end(editor)
	await _press_key(h, KEY_ENTER)
	var solved: bool = await h.wait_until(
		func() -> bool:
			return stage.get("gate_open") == true and not h.node_visible(stage, "HUD/LampPanel"),
		480, "Enter submit solves ruin_shrine")
	h.check("real Enter submission solves the stage and closes the panel", solved)
	h.eq("real Enter submission lands the stele order on the altar", stage.get("altar_order"), RUIN_CORRECT_ORDER)
	h.check("StarGate/GateOpened visible after real Enter submit", h.node_visible(stage, "Objects/StarGate/GateOpened"))
	await h.free_stage(stage)
