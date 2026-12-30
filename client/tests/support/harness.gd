extends RefCounted

## Shared helpers and PASS/FAIL/SKIP accounting for the headless QA suite.
##
## Modules receive an instance of this class (see run_all.gd) and call `check`,
## `eq`, `skip`, ... to record results. Timers/tweens inside the game run in
## simulated time, so the suite is launched with `--fixed-fps 60`.
##
## P1-7 retired the old PENDING scaffolding: every former PENDING branch is a
## hard `check()` now and `pending()` was removed from the harness. `skip()` is
## reserved for genuine run conditions (e.g. optional online/model checks) and
## is never expected in the offline suite (run_tests.ps1 -Strict rejects SKIPs).
## The summary still exposes a `pending` counter (always 0) for schema
## compatibility with older reports.

var tree: SceneTree
var strict := false
var results: Array[Dictionary] = []
var section_name := "general"
## Set by run_all.gd before each module; tagged onto every result recorded while
## the module runs so the JSON report can be grouped per module.
var module_name := ""
var _stages: Array[Node] = []


func setup(scene_tree: SceneTree, strict_mode: bool) -> void:
	tree = scene_tree
	strict = strict_mode


# ---------- result recording ----------

func section(title: String) -> void:
	section_name = title
	print("\n== %s ==" % title)


func check(assertion_name: String, condition: bool, detail: String = "") -> bool:
	if condition:
		_record("PASS", assertion_name, "")
	else:
		_record("FAIL", assertion_name, detail if not detail.is_empty() else "assertion failed")
	return condition


func eq(assertion_name: String, actual: Variant, expected: Variant) -> bool:
	var ok: bool = actual == expected
	return check(assertion_name, ok, "expected=%s actual=%s" % [str(expected), str(actual)])


func ne(assertion_name: String, actual: Variant, unexpected: Variant) -> bool:
	return check(assertion_name, actual != unexpected, "should differ from %s" % str(unexpected))


func contains(assertion_name: String, haystack: String, needle: String) -> bool:
	return check(assertion_name, haystack.contains(needle), "expected %s to contain %s" % [haystack, needle])


func contains_any(assertion_name: String, haystack: String, needles: Array) -> bool:
	for needle: String in needles:
		if haystack.contains(needle):
			return check(assertion_name, true)
	return check(assertion_name, false, "expected one of %s in %s" % [str(needles), haystack])


func pass_(assertion_name: String, detail: String = "") -> void:
	_record("PASS", assertion_name, detail)


## Environment-only skip (e.g. optional online test not requested in this run).
func skip(assertion_name: String, reason: String) -> void:
	_record("SKIP", assertion_name, reason)


func _record(status: String, assertion_name: String, detail: String) -> void:
	results.append({
		"module": module_name,
		"section": section_name,
		"status": status,
		"name": assertion_name,
		"detail": detail,
	})
	match status:
		"PASS":
			print("PASS: " + assertion_name)
		"FAIL":
			print("FAIL: " + assertion_name + ("" if detail.is_empty() else "  [" + detail + "]"))
		"SKIP":
			print("SKIP: " + assertion_name + "  [" + detail + "]")
		"PENDING":
			print("PENDING: " + assertion_name + "  [" + detail + "]")


func count_status(status: String) -> int:
	var total := 0
	for result: Dictionary in results:
		if result["status"] == status:
			total += 1
	return total


func failure_count() -> int:
	return count_status("FAIL") + (count_status("PENDING") if strict else 0)


## Builds the summary dictionary without printing anything (run_all.gd writes it
## into the JSON report before printing the human-readable block).
func build_summary() -> Dictionary:
	return {
		"strict": strict,
		"pass": count_status("PASS"),
		"fail": count_status("FAIL"),
		"pending": count_status("PENDING"),
		"skip": count_status("SKIP"),
		"effective_failures": failure_count(),
	}


func summary() -> Dictionary:
	var failed := failure_count()
	print("\n================ QA SUMMARY ================")
	print("strict=%s  PASS=%d  FAIL=%d  PENDING=%d  SKIP=%d  (effective failures=%d)" % [
		str(strict), count_status("PASS"), count_status("FAIL"),
		count_status("PENDING"), count_status("SKIP"), failed,
	])
	for status: String in ["FAIL", "PENDING", "SKIP"]:
		if count_status(status) == 0:
			continue
		var lines: Array[String] = []
		for result: Dictionary in results:
			if result["status"] == status:
				lines.append("  %s · %s — %s" % [result["section"], result["name"], result["detail"]])
		print("%s:" % status)
		for line in lines:
			print(line)
	print("RESULT: %s" % ("PASS" if failed == 0 else "FAIL"))
	return build_summary()


# ---------- scene / frame helpers ----------

## Instantiates a stage scene under the SceneTree root and waits until it is live.
## Returns null (and records nothing) when the scene cannot be loaded; the caller
## is responsible for asserting on the value.
func make_stage(scene_path: String, warm_frames: int = 3) -> Node:
	if not ResourceLoader.exists(scene_path):
		return null
	var packed: PackedScene = load(scene_path)
	if packed == null:
		return null
	var stage := packed.instantiate()
	tree.root.add_child(stage)
	for i in warm_frames:
		await tree.process_frame
	for i in 3:
		await tree.physics_frame
		if not is_instance_valid(stage):
			return null
	_stages.append(stage)
	return stage


func free_stage(stage: Node) -> void:
	if stage == null or not is_instance_valid(stage):
		return
	_stages.erase(stage)
	stage.queue_free()
	await tree.process_frame
	await tree.process_frame
	await tree.physics_frame


func free_remaining() -> void:
	for stage in _stages.duplicate():
		await free_stage(stage)
	_stages.clear()


func wait_frames(frames: int) -> void:
	for i in frames:
		await tree.process_frame


func wait_physics(frames: int = 3) -> void:
	for i in frames:
		await tree.physics_frame


## Polls `predicate` once per process frame until true or `max_frames` elapse.
## With `--fixed-fps 60` each frame is 1/60 simulated second and costs ~0 real ms.
func wait_until(predicate: Callable, max_frames: int = 600, label: String = "") -> bool:
	for i in max_frames:
		var value: Variant = predicate.call()
		if value is bool and value:
			return true
		await tree.process_frame
	if not label.is_empty():
		print("  (wait_until timed out after %d frames: %s)" % [max_frames, label])
	return false


func send_key(keycode: int) -> void:
	var down := InputEventKey.new()
	down.physical_keycode = keycode
	down.keycode = keycode
	down.pressed = true
	Input.parse_input_event(down)
	await wait_frames(2)
	var up := InputEventKey.new()
	up.physical_keycode = keycode
	up.keycode = keycode
	up.pressed = false
	Input.parse_input_event(up)
	await wait_frames(2)


func lumina_of(stage: Node) -> Node:
	return stage.get_node_or_null("Objects/Lumina")


## Teleports Lumina (white-box, avoids pathfinding in tests) and lets Area2D
## overlap signals settle. Returns true when the node was found.
func place_lumina(stage: Node, position: Vector2) -> bool:
	var lumina := lumina_of(stage)
	if lumina == null:
		return false
	lumina.position = position
	await wait_physics(4)
	await wait_frames(2)
	return true


func node_visible(stage: Node, node_path: String) -> bool:
	var node := stage.get_node_or_null(node_path)
	return node != null and node is CanvasItem and node.visible


func collect_text(node: Node) -> String:
	var parts: Array[String] = []
	_collect_text(node, parts)
	return "\n".join(parts)


func _collect_text(node: Node, parts: Array[String]) -> void:
	if node == null:
		return
	if node is Label:
		parts.append((node as Label).text)
	elif node is RichTextLabel:
		parts.append((node as RichTextLabel).get_parsed_text())
	elif node is Button:
		parts.append((node as Button).text)
	for child in node.get_children():
		_collect_text(child, parts)


func count_descendants(node: Node, script_class_or_type: String) -> int:
	var total := 0
	for child in node.get_children():
		if child.is_class(script_class_or_type) or child.get_class() == script_class_or_type:
			total += 1
		total += count_descendants(child, script_class_or_type)
	return total


func count_checkboxes(node: Node) -> int:
	var total := 0
	for child in node.get_children():
		if child is CheckBox:
			total += 1
		total += count_checkboxes(child)
	return total


func script_has_method(script: Script, method_name: String) -> bool:
	if script == null:
		return false
	for entry: Dictionary in script.get_script_method_list():
		if str(entry.get("name", "")) == method_name:
			return true
	return false


func call_or_null(target: Object, method_name: String, args: Array = []) -> Variant:
	if target == null or not target.has_method(method_name):
		return null
	return target.callv(method_name, args)


func get_prop(target: Object, property_name: String, fallback: Variant = null) -> Variant:
	if target == null:
		return fallback
	var value: Variant = target.get(property_name)
	return fallback if value == null else value


## Reads the first visible match from a list of candidate paths (robust to the
## small node renames that happen while stages are being redesigned).
func first_existing(stage: Node, paths: Array) -> Node:
	for path: String in paths:
		var node := stage.get_node_or_null(path)
		if node != null:
			return node
	return null
