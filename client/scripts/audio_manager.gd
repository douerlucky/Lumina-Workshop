extends Node

const BGM_NIGHT := "res://assets/audio/bgm/lvl_0_the_tutorial.ogg"
const BGM_WORKSHOP := "res://assets/audio/bgm/lvl_2_the_village.ogg"
const BGM_MEADOW := "res://assets/audio/bgm/lvl_3_the_grassland.ogg"

const BGM_VOLUME_DB := -12.0
const SILENT_DB := -40.0
const FADE_SEC := 0.6

const SFX_DIR := "res://assets/audio/sfx/"
const SFX_POOL_SIZE := 8
const SFX_DEFAULT_DB := -6.0

## 场景路径 -> BGM 路径映射表
const SCENE_BGM: Dictionary = {
	"res://scenes/ui/main_menu.tscn": BGM_NIGHT,
	"res://scenes/stages/swan_lake/swan_lake.tscn": BGM_NIGHT,
	"res://scenes/stages/alchemy_table/alchemy_table.tscn": BGM_WORKSHOP,
	"res://scenes/stages/ruin_shrine/ruin_stage.tscn": BGM_MEADOW,
	"res://scenes/stages/flower_garden/flower_garden.tscn": BGM_WORKSHOP,
	"res://scenes/stages/context_archive/context_archive.tscn": BGM_NIGHT,
	"res://scenes/stages/starlight_festival/starlight_festival.tscn": BGM_MEADOW,
}

## 语义 key -> 文件名数组（数组多于 1 个时自动随机抽一条）
const SFX_FILES: Dictionary = {
	"ui_click": ["wood_01.ogg"],
	"book_page": ["book_01.ogg", "book_02.ogg"],
	"toast": ["item_coins_01.ogg"],
	"spell_cast": ["spell_01.ogg", "spell_02.ogg"],
	"spell_light": ["spell_02.ogg"],
	"spell_fire": ["spell_fire_01.ogg"],
	"spell_cool": ["spell_fire_02.ogg"],
	"spell_overload": ["spell_fire_07.ogg"],
	"gate_stone": ["stones_01.ogg"],
	"gate_chime": ["item_gem_04.ogg"],
	"warn": ["wood_03.ogg", "lock_03.ogg"],
	"coin_plate": ["item_coins_02.ogg"],
	"gem_core": ["item_gem_02.ogg"],
	"gem_slot": ["item_gem_01.ogg", "item_gem_02.ogg", "item_gem_03.ogg"],
	"lock_click": ["lock_01.ogg"],
	"slime": ["creature_slime_01.ogg", "creature_slime_02.ogg"],
	"water_pour": ["bottle-shake-02.wav"],
	"bottle_open": ["bottle-open-01.wav", "bottle-open-02.wav", "bottle-open-03.wav"],
	"bottle_shake": ["bottle-shake-05.wav", "bottle-shake-06.wav"],
	"herb_misc": ["item_misc_01.ogg"],
	"star_bell": ["metal_01.ogg"],
}

var _players: Array[AudioStreamPlayer] = []
var _active_index: int = 0          # 当前正在播的 BGM 播放器下标（0 或 1）
var _current_bgm_path: String = ""
var _fade_tween: Tween

var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_cache: Dictionary = {}     # 缓存已 load() 的 AudioStream，避免重复读盘
var _bgm_enabled: bool = true
var _sfx_enabled: bool = true
var _quitting := false


func _ready() -> void:
	for i in 2:
		var player := AudioStreamPlayer.new()
		player.volume_db = SILENT_DB
		add_child(player)
		_players.append(player)

	for i in SFX_POOL_SIZE:
		var sfx_player := AudioStreamPlayer.new()
		add_child(sfx_player)
		_sfx_players.append(sfx_player)

	var settings := get_node_or_null("/root/GameSettings")
	if settings != null:
		_sync_from_settings(settings)
		if settings.has_signal("settings_changed"):
			settings.settings_changed.connect(_sync_from_settings.bind(settings))

	get_tree().scene_changed.connect(_on_scene_changed)
	if DisplayServer.get_name() != "headless":
		get_tree().auto_accept_quit = false
		get_tree().root.close_requested.connect(quit_game)
	_on_scene_changed.call_deferred()


## 关窗与标题页退出共用同一流程，给音频线程留出处理 stop 的时间。
func quit_game() -> void:
	if _quitting:
		return
	_quitting = true
	set_bgm_enabled(false)
	set_sfx_enabled(false)
	for player in _sfx_players:
		player.stop()
	await get_tree().create_timer(0.10, true, false, true).timeout
	get_tree().quit()


func _sync_from_settings(settings: Node) -> void:
	if "bgm_enabled" in settings:
		set_bgm_enabled(bool(settings.bgm_enabled))
	if "sfx_enabled" in settings:
		set_sfx_enabled(bool(settings.sfx_enabled))


func set_bgm_enabled(enabled: bool) -> void:
	if _bgm_enabled == enabled:
		return
	_bgm_enabled = enabled
	if DisplayServer.get_name() == "headless":
		return
	if not _bgm_enabled:
		if _fade_tween and _fade_tween.is_valid():
			_fade_tween.kill()
		for p: AudioStreamPlayer in _players:
			if p.playing:
				p.stop()
		_current_bgm_path = ""
	else:
		_on_scene_changed()


func set_sfx_enabled(enabled: bool) -> void:
	_sfx_enabled = enabled


func play_sfx(key: String, pitch_scale: float = 1.0, volume_db: float = SFX_DEFAULT_DB) -> void:
	if DisplayServer.get_name() == "headless" or not _sfx_enabled:
		return
	var files: Array = SFX_FILES.get(key, [])
	if files.is_empty():
		return
	var path: String = SFX_DIR + str(files.pick_random())
	if not _sfx_cache.has(path):
		_sfx_cache[path] = load(path)
	var stream := _sfx_cache[path] as AudioStream
	if stream == null:
		return

	var idle_player: AudioStreamPlayer = _acquire_sfx_player()
	idle_player.stream = stream
	idle_player.pitch_scale = pitch_scale
	idle_player.volume_db = volume_db
	idle_player.play()


## 星门开启组合音效：石门隆隆 + 星光闪耀叠放
func play_star_gate() -> void:
	play_sfx("gate_stone", 1.0, -5.0)
	play_sfx("gate_chime", 1.0, -6.0)


func _acquire_sfx_player() -> AudioStreamPlayer:
	for p: AudioStreamPlayer in _sfx_players:
		if not p.playing:
			return p
	return _sfx_players[0]


func _on_scene_changed() -> void:
	if DisplayServer.get_name() == "headless" or not _bgm_enabled:
		return
	var scene := get_tree().current_scene
	if scene == null:
		return
	var path: String = SCENE_BGM.get(scene.scene_file_path, "")
	if not path.is_empty():
		play_bgm(path)


func play_bgm(path: String) -> void:
	if DisplayServer.get_name() == "headless" or not _bgm_enabled:
		return
	if path.is_empty() or path == _current_bgm_path:
		return
	var stream := load(path) as AudioStream
	if stream == null:
		return
	if stream is AudioStreamOggVorbis:
		stream.loop = true

	var old_player: AudioStreamPlayer = _players[_active_index]
	var next_index: int = 1 - _active_index
	var new_player: AudioStreamPlayer = _players[next_index]

	new_player.stream = stream
	new_player.volume_db = SILENT_DB
	new_player.play()

	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween().set_parallel(true)
	_fade_tween.tween_property(new_player, "volume_db", BGM_VOLUME_DB, FADE_SEC)
	if old_player.playing:
		_fade_tween.tween_property(old_player, "volume_db", SILENT_DB, FADE_SEC)
		_fade_tween.chain().tween_callback(old_player.stop)

	_active_index = next_index
	_current_bgm_path = path
