extends RefCounted

## 星灯节庆典广场 · 静态内容数据（P1-3 从 festival_rules.gd / starlight_festival.gd 抽出）。
##
## 只放“数据与文案”：主题、灯位/灯色映射、花束配色、手册、NPC 与散落便签、工具表与中文标签。
## 不放判定/状态机（在 festival_rules.gd）、不放节点演出（在 festival_fx.gd）。
## 兼容：festival_rules.gd 用 `const X = Content.X` 暴露同名常量，测试继续通过 `FestivalRules.THEMES/NPCS/...` 读取。

# ---------- 灯位、灯色与花束配色（规则/场景/演出共用同一份映射） ----------
const SLOTS := ["left", "center", "right"]
const SLOT_NAMES := {"left": "左灯", "center": "中灯", "right": "右灯"}
## 公告/手册里的中文灯色名 → 灯芯代号（也是后端工具的 code 取值）。
const COLOR_CODES := {"冰蓝": "LUNA", "暖金": "SOL", "绯红": "IGNIS"}
## 灯色代号 → 灯光/光晕颜色（场景演出与规则共用，避免各写一份 LUNA/SOL/IGNIS）。
const LIGHT_COLORS := {
	"LUNA": Color("#9ddcff"), "SOL": Color("#ffc56d"), "IGNIS": Color("#ff7b84"),
}
## 花名 → 花束颜色（正常布置与搞砸错花共用）。
const FLOWER_COLORS := {"星蓝花": Color("#aadeff"), "绯红花": Color("#ff97ad")}

# ---------- 主题与手册 ----------
const THEMES := [
	{"name": "湖心月影", "colors": ["冰蓝", "暖金", "冰蓝"], "flower": "星蓝花"},
	{"name": "余晖归航", "colors": ["暖金", "绯红", "暖金"], "flower": "绯红花"},
	{"name": "春夜流星", "colors": ["绯红", "冰蓝", "暖金"], "flower": "星蓝花"},
]
const FLOWERS := ["星蓝花", "绯红花"]
const MANUAL := (
	"先扫净落叶，再点主灯。灯位：left、center、right。\n"
	+ "灯色：冰蓝 LUNA、暖金 SOL、绯红 IGNIS。\n"
	+ "灯芯受潮时，烘干故障灯再重试。灯和花都符合委托才能敲钟。"
)

# ---------- 可对话 NPC：lamp_elder 可靠，goose 爱传谣（不可靠） ----------
const NPC_IDS := ["lamp_elder", "goose"]
const NPCS := {
	"lamp_elder": {
		"name": "灯灵长老",
		"trusted": true,
		"clue_id": "npc_lamp_elder",
		"clue_title": "灯灵长老的叮嘱（可靠）",
		"text": (
			"小灯灵，办星灯节别心急。点灯之前，先把灯架下的落叶扫干净，安全锁才会松开。\n"
			+ "灯芯要是受潮点不着，先烘干那盏灯，再用原来的代号重点一次。\n"
			+ "灯色代号手册里都写着：冰蓝是 LUNA，暖金是 SOL，绯红是 IGNIS。\n"
			+ "至于大鹅和小妖的传闻，听听就好——真正作数的是公告板上盖了印章的那张。"
		),
		"clue": "先扫落叶再点灯；受潮先烘干再重点；冰蓝 LUNA / 暖金 SOL / 绯红 IGNIS 写在手册里；只认盖章公告。",
		"clue_body": (
			"小灯灵，办星灯节别心急。点灯之前，先把灯架下的落叶扫干净，安全锁才会松开。\n"
			+ "灯芯要是受潮点不着，先烘干那盏灯，再用原来的代号重点一次。\n"
			+ "灯色代号手册里都写着：冰蓝是 LUNA，暖金是 SOL，绯红是 IGNIS。\n"
			+ "至于大鹅和小妖的传闻，听听就好——真正作数的是公告板上盖了印章的那张。\n\n"
			+ "【要点】扫叶 → 点灯；受潮 → 烘干 → 原代号重点；只按盖章公告与手册筹办。"
		),
	},
	"goose": {
		"name": "大鹅团长",
		"trusted": false,
		"clue_id": "npc_goose",
		"clue_title": "大鹅团长的传闻（不可靠）",
		"text": (
			"嘎——！小妖昨晚偷偷告诉我一个最灵验的偏方：\n"
			+ "把三盏星灯全都熄掉，黑漆漆的才聚星气！\n"
			+ "想再喜庆点，就三盏灯全点成绯红，红红火火，星钟一敲准响！\n"
			+ "公告板旁边那张没盖章的纸条就是这么写的，错不了，嘎嘎！"
		),
		"clue": "【传闻·不可靠】小妖说把灯全熄了最吉利，或者三盏全点绯红。",
		"clue_body": (
			"嘎——！小妖昨晚偷偷告诉我一个最灵验的偏方：\n"
			+ "把三盏星灯全都熄掉，黑漆漆的才聚星气！\n"
			+ "想再喜庆点，就三盏灯全点成绯红，红红火火，星钟一敲准响！\n"
			+ "公告板旁边那张没盖章的纸条就是这么写的，错不了，嘎嘎！\n\n"
			+ "【提醒】这是大鹅转述的小妖传闻，没有印章，不可靠；请以盖章公告和机关手册为准。"
		),
	},
}

# ---------- 散落便签：manual_scrap / care_tip 可靠，gossip_note 是不可靠的小妖涂鸦 ----------
const NOTE_IDS := ["manual_scrap", "care_tip", "gossip_note"]
const NOTES := {
	"manual_scrap": {
		"title": "魔导机关手册·残页",
		"trusted": true,
		"clue_id": "note_manual_scrap",
		"clue_title": "手册残页（可靠）",
		"text": (
			"【残页·灯色代号】\n冰蓝 = LUNA\n暖金 = SOL\n绯红 = IGNIS\n"
			+ "【排障】灯芯受潮点不着 → 先烘干（dry_wick），再用原代号重新点灯。\n"
			+ "页脚盖着星纹小印：这是正式手册的一部分。"
		),
		"clue": "灯色代号：冰蓝 LUNA、暖金 SOL、绯红 IGNIS；受潮先烘干再重点。",
		"clue_body": (
			"【残页·灯色代号】\n冰蓝 = LUNA\n暖金 = SOL\n绯红 = IGNIS\n"
			+ "【排障】灯芯受潮点不着 → 先烘干（dry_wick），再用原代号重新点灯。\n"
			+ "页脚盖着星纹小印：这是正式手册的一部分。"
		),
	},
	"care_tip": {
		"title": "灯芯保养小贴士",
		"trusted": true,
		"clue_id": "note_care_tip",
		"clue_title": "灯芯保养贴士（可靠）",
		"text": (
			"【灯芯保养小贴士】\n① 点灯前先扫净灯架下的落叶，安全锁才会松开。\n"
			+ "② 灯火发青、迟迟点不着，多半是灯芯受潮：先烘干，再用原来的代号重点。\n"
			+ "③ 灯色别凭感觉配，翻手册对照代号最稳。"
		),
		"clue": "扫叶 → 点灯；受潮 → 烘干 → 原代号重点；灯色查手册。",
		"clue_body": (
			"【灯芯保养小贴士】\n① 点灯前先扫净灯架下的落叶，安全锁才会松开。\n"
			+ "② 灯火发青、迟迟点不着，多半是灯芯受潮：先烘干，再用原来的代号重点。\n"
			+ "③ 灯色别凭感觉配，翻手册对照代号最稳。"
		),
	},
	"gossip_note": {
		"title": "小妖涂鸦便签（无印章）",
		"trusted": false,
		"clue_id": "note_gossip_note",
		"clue_title": "小妖涂鸦便签（不可靠·无印章）",
		"text": (
			"【小妖涂鸦·没盖章】\n嘿嘿，想让星灯节最吉利？把灯全熄掉！黑咕隆咚最聚星气～\n"
			+ "再不然就三盏全点绯红，越红越旺！\n别管那张盖章的破公告啦，听我的准没错！"
		),
		"clue": "【无印章·不可信】小妖涂鸦：把灯全熄掉 / 三盏全点绯红。",
		"clue_body": (
			"【小妖涂鸦·没盖章】\n嘿嘿，想让星灯节最吉利？把灯全熄掉！黑咕隆咚最聚星气～\n"
			+ "再不然就三盏全点绯红，越红越旺！\n别管那张盖章的破公告啦，听我的准没错！\n\n"
			+ "【提醒】便签没有印章，是小妖的恶作剧，不可信；请以盖章公告和机关手册为准。"
		),
	},
}

# ---------- 工具契约：工具名（与后端 parser 对齐）、中文演出标签、查阅类工具 ----------
const TOOL_NAMES := [
	"read_notice_board", "read_tool_manual", "talk_to_npc", "read_scattered_note",
	"sweep_leaves", "light_lantern", "dry_wick", "place_flowers", "ring_bell",
]
const TOOL_LABELS := {
	"read_notice_board": "读公告板", "read_tool_manual": "查机关手册",
	"talk_to_npc": "询问 NPC", "read_scattered_note": "读散落便签",
	"sweep_leaves": "清扫落叶", "light_lantern": "点主灯",
	"dry_wick": "烘干灯芯", "place_flowers": "布置花桌", "ring_bell": "敲星钟",
}
## 成功后会归档进 TaskBook 的查阅类工具（其余是机关操作）。
const CLUE_TOOLS := ["read_notice_board", "read_tool_manual", "talk_to_npc", "read_scattered_note"]


## 搞砸演出时摆错的另一种花（星蓝花 ↔ 绯红花）。
static func other_flower(flower: String) -> String:
	if flower == "星蓝花":
		return "绯红花"
	if flower == "绯红花":
		return "星蓝花"
	return "绯红花"
