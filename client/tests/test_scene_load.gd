extends RefCounted

## In-process scene smoke: each of the six stage scenes instantiates, exposes its
## key nodes and starts in a clean "not yet cleared" state.
## The companion PowerShell step also launches every scene in a fresh headless
## process and fails on any SCRIPT ERROR / ERROR line in the engine log.
##
## P1-7: the old TaskBook PENDING branch is a hard check now; autoloads,
## DebugHooks, InputMap actions and modal registration (`modal_ui` group added
## by TaskBook.register_modal) are asserted here.

const EXPECTED_ACTIONS := {
	"left": KEY_A,
	"right": KEY_D,
	"up": KEY_W,
	"down": KEY_S,
	"interact": KEY_E,
	"read": KEY_SPACE,
	"speed_up": KEY_SHIFT,
	"toggle_book": KEY_F,
	"item_action": KEY_Q,
	"heat_up": KEY_R,
}
const P1_ACTIONS := ["toggle_book", "item_action", "heat_up"]

const SCENES := [
	{
		"id": "swan_lake",
		"path": "res://scenes/stages/swan_lake/swan_lake.tscn",
		"nodes": [
			"Objects/Lumina", "Objects/StarGate", "HUD/WordTilePanel", "HUD/StelePanel",
			"HUD/Direction", "Areas/RuneArea", "Areas/RuneArea2", "Areas/SteleArea",
			"Areas/SteleArea2", "Tiles/Lake", "Tiles/Grass", "Objects/Swans/SwanGlide",
		],
		"hidden_panels": ["HUD/WordTilePanel", "HUD/StelePanel"],
	},
	{
		"id": "alchemy_table",
		"path": "res://scenes/stages/alchemy_table/alchemy_table.tscn",
		"nodes": [
			"Objects/Lumina", "Objects/StarGate", "HUD/LampPanel", "HUD/StelePanel",
			"HUD/RecipeCard", "HUD/Heat", "HUD/Progress", "Objects/Station", "Objects/Recipe",
			"Objects/Supplies/Cold", "Objects/Supplies/Heat", "Objects/Supplies/Shadow",
			"Objects/Supplies/Honey", "Objects/Spirit",
		],
		"hidden_panels": ["HUD/LampPanel", "HUD/StelePanel"],
	},
	{
		"id": "ruin_shrine",
		"path": "res://scenes/stages/ruin_shrine/ruin_stage.tscn",
		"nodes": [
			"Objects/Lumina", "Objects/StarGate", "HUD/LampPanel", "HUD/SteleMessage",
			"Objects/Altar/Crystals", "Objects/Pillars", "Areas/RuneArea", "Areas/SteleArea",
			"HUD/Journal/Contents/Objective",
		],
		"hidden_panels": ["HUD/LampPanel", "HUD/SteleMessage"],
	},
	{
		"id": "flower_garden",
		"path": "res://scenes/stages/flower_garden/flower_garden.tscn",
		"nodes": [
			"Objects/Lumina", "Objects/StarGate", "HUD/LampPanel", "HUD/StelePanel",
			"HUD/FieldStatus/Contents/Counts", "HUD/FieldStatus/Contents/Inspect",
			"Objects/Herbs", "Areas/RuneArea", "Areas/SteleArea", "Tiles/FlowerGarden",
		],
		"hidden_panels": ["HUD/LampPanel", "HUD/StelePanel"],
	},
	{
		"id": "context_archive",
		"path": "res://scenes/stages/context_archive/context_archive.tscn",
		"nodes": [
			"Objects/Lumina", "Objects/StarGate", "HUD/LampPanel", "HUD/PagePanel",
			"HUD/Objective", "Room", "Floor",
		],
		"hidden_panels": ["HUD/LampPanel", "HUD/PagePanel"],
	},
	{
		"id": "starlight_festival",
		"path": "res://scenes/stages/starlight_festival/starlight_festival.tscn",
		"nodes": [
			"Objects/Lumina", "Objects/Spirit", "Objects/Notice", "Objects/Manual",
			"Objects/Left", "Objects/Center", "Objects/Right", "Objects/FlowerTable",
			"Objects/Bell", "Objects/LeafPile", "Rune", "HUD/LampPanel", "HUD/StelePanel",
			"HUD/Finale", "HUD/Status/Label", "Dusk", "Fireflies",
		],
		"hidden_panels": ["HUD/LampPanel", "HUD/StelePanel", "HUD/Finale"],
	},
]


func run(h, _runner: SceneTree) -> void:
	h.section("Autoloads")
	h.check("ApiClient autoload exists", h.tree.root.get_node_or_null("ApiClient") != null)
	h.check("offline ApiClient stub is active", await _offline_stub_active(h),
		"run_all.gd must replace ApiClient with the offline stub")
	h.check("TaskBook autoload exists", h.tree.root.get_node_or_null("TaskBook") != null)
	h.check("DebugHooks autoload exists", h.tree.root.get_node_or_null("DebugHooks") != null)
	_test_debug_hooks(h)
	_test_input_map(h)

	h.section("Six stage scenes load in-process")
	for spec: Dictionary in SCENES:
		var scene_id: String = spec["id"]
		var stage: Node = await h.make_stage(spec["path"])
		if stage == null:
			h.check("%s scene loads" % scene_id, false, "could not load %s" % spec["path"])
			continue
		h.pass_("%s scene loads" % scene_id)
		var missing: Array[String] = []
		for node_path: String in spec["nodes"]:
			if stage.get_node_or_null(node_path) == null:
				missing.append(node_path)
		h.check("%s key nodes exist (%d)" % [scene_id, spec["nodes"].size()], missing.is_empty(),
			"missing: " + ", ".join(missing))
		var visible_panels: Array[String] = []
		for panel_path: String in spec["hidden_panels"]:
			if h.node_visible(stage, panel_path):
				visible_panels.append(panel_path)
		h.check("%s starts with panels hidden" % scene_id, visible_panels.is_empty(),
			"unexpectedly visible: " + ", ".join(visible_panels))
		var unregistered: Array[String] = []
		for panel_path: String in spec["hidden_panels"]:
			var panel: Node = stage.get_node_or_null(panel_path)
			if panel == null or not panel.is_in_group("modal_ui"):
				unregistered.append(panel_path)
		h.check("%s modal panels are registered in modal_ui group" % scene_id, unregistered.is_empty(),
			"not in modal_ui: " + ", ".join(unregistered))
		var taskbook: Node = h.tree.root.get_node_or_null("TaskBook")
		if taskbook != null:
			h.check("%s starts without a blocking modal in TaskBook" % scene_id,
				taskbook.has_blocking_modal() == false)
		# Per-stage structural invariants that are stable across the 2.0 redesign.
		match scene_id:
			"alchemy_table":
				_check_static_objects(h, stage, {
					"ivy shelf back": Vector2(42, 67), "potion rack back": Vector2(356, 67),
				})
			"ruin_shrine":
				h.eq("ruin_shrine has 6 pillars", stage.get_node("Objects/Pillars").get_child_count(), 6)
				h.eq("ruin_shrine has 6 altar slots", stage.get_node("Objects/Altar/Crystals").get_child_count(), 6)
			"flower_garden":
				h.eq("flower_garden board is 6x6", _board_size(stage), 36)
				h.check("flower_garden starts with all blossoms false", stage.is_all_blossom() == false)
			"context_archive":
				_check_static_objects(h, stage, {
					"lavender pot": Vector2(42, 147), "spellbooks": Vector2(424, 178),
				})
				h.check("context_archive exposes ArchiveMemory rules", stage.get_script() != null)
			"starlight_festival":
				_check_static_objects(h, stage, {
					"west fence": Vector2(130, 56), "east fence": Vector2(350, 56),
					"bell arch posts": Vector2(223, 71), "center lantern": Vector2(240, 104),
					"fountain": Vector2(158, 201), "bench": Vector2(334, 183),
				})
				h.check("starlight_festival starts with festival not opened",
					stage.get("festival") != null and stage.get("festival").opened == false)
		await h.free_stage(stage)


func _check_static_objects(h, stage: Node, points: Dictionary) -> void:
	var player := stage.get_node("Objects/Lumina") as CharacterBody2D
	var space := player.get_world_2d().direct_space_state
	var point := PhysicsPointQueryParameters2D.new()
	point.collision_mask = player.collision_mask
	for label in points:
		point.position = points[label]
		var hits := space.intersect_point(point)
		h.check("%s blocks the player at %s" % [label, point.position],
			hits.any(func(hit): return hit.collider is StaticBody2D))


func _test_debug_hooks(h) -> void:
	var hooks: Node = h.tree.root.get_node_or_null("DebugHooks")
	if hooks == null:
		h.check("DebugHooks exposes the test-hook API", false, "autoload missing")
		return
	h.check("test binary is a debug build (DebugHooks hooks are active)", OS.is_debug_build())
	h.check("DebugHooks.is_enabled() mirrors OS.is_debug_build()", hooks.is_enabled() == OS.is_debug_build())
	h.check("DebugHooks defaults to fast_animations=false", hooks.fast_animations == false and hooks.is_fast() == false)
	h.check("DebugHooks defaults to backend_disabled=false",
		hooks.backend_disabled == false and hooks.is_backend_disabled() == false)
	hooks.fast_animations = true
	hooks.backend_disabled = true
	h.check("DebugHooks.fast_animations can be enabled", hooks.fast_animations == true and hooks.is_fast() == true)
	h.check("DebugHooks.backend_disabled can be enabled",
		hooks.backend_disabled == true and hooks.is_backend_disabled() == true)
	hooks.reset()
	h.check("DebugHooks.reset() restores both switches to false",
		hooks.fast_animations == false and hooks.backend_disabled == false)
	# Stage5/6 no longer own fast_mode/backend_enabled switches; stage 5 uses
	# DebugHooks for its FX/backend switches (stage 6 does not need them).
	var context_source := FileAccess.get_file_as_string("res://scenes/stages/context_archive/context_archive.gd")
	h.check("context_archive.gd uses DebugHooks and has no private fast_mode/backend_enabled",
		context_source.contains("DebugHooks") and not context_source.contains("var fast_mode") and not context_source.contains("var backend_enabled"))
	var festival_source := FileAccess.get_file_as_string("res://scenes/stages/starlight_festival/starlight_festival.gd")
	h.check("starlight_festival.gd has no legacy fast_mode/backend_enabled/force_offline switches",
		not festival_source.contains("var fast_mode") and not festival_source.contains("var backend_enabled") and not festival_source.contains("force_offline"))


func _test_input_map(h) -> void:
	h.section("InputMap actions (toggle_book=F, item_action=Q, heat_up=R, legacy actions)")
	for action: String in EXPECTED_ACTIONS:
		var expected_key: int = EXPECTED_ACTIONS[action]
		h.check("InputMap has action '%s'" % action, InputMap.has_action(action))
		if not InputMap.has_action(action):
			continue
		var keys := _action_physical_keys(action)
		h.check("action '%s' is bound to physical key %s" % [action, OS.get_keycode_string(expected_key)],
			expected_key in keys, "physical keys=%s" % str(keys))
	for action: String in P1_ACTIONS:
		h.check("P1 action '%s' exists in project settings" % action, InputMap.has_action(action))
	# F belongs to the notebook; no other custom action may steal it.
	var f_actions: Array[String] = []
	for action: String in EXPECTED_ACTIONS:
		if KEY_F in _action_physical_keys(action):
			f_actions.append(action)
	h.eq("only toggle_book is bound to physical F", f_actions, ["toggle_book"])
	# Legacy actions are unchanged.
	h.check("interact stays E and read stays Space",
		KEY_E in _action_physical_keys("interact") and KEY_SPACE in _action_physical_keys("read"))
	if InputMap.has_action("interact"):
		h.check("physical E accepts any keyboard device", InputMap.action_get_events("interact").any(
			func(event: InputEvent) -> bool:
				return event is InputEventKey and event.physical_keycode == KEY_E and event.device == -1
		))
	h.check("speed_up stays Shift", KEY_SHIFT in _action_physical_keys("speed_up"))


func _action_physical_keys(action: String) -> Array:
	var keys: Array = []
	if not InputMap.has_action(action):
		return keys
	for event: InputEvent in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key_event := event as InputEventKey
			var keycode: int = key_event.physical_keycode if key_event.physical_keycode != KEY_NONE else key_event.keycode
			if keycode != KEY_NONE and keycode not in keys:
				keys.append(keycode)
	return keys


func _offline_stub_active(h) -> bool:
	var api: Node = h.tree.root.get_node_or_null("ApiClient")
	if api == null:
		return false
	return (await api.is_backend_alive()) == false


func _board_size(stage: Node) -> int:
	var fields: Variant = stage.get("herbal_fields")
	if not fields is Array or (fields as Array).is_empty():
		return 0
	var rows: Array = fields
	return rows.size() * (rows[0] as Array).size()
