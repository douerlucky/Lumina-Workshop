extends RefCounted

const ACTIONS := {
	"浇水": "water", "洒水": "water", "施肥": "fertilize", "催花": "fertilize",
	"除草": "weed", "拔草": "weed", "拔掉": "weed", "拔除": "weed", "清除": "weed",
}
const HERBS := ["星蓝花", "绯红草", "月光铃兰", "暖金阳草", "杂草"]
const STATES := ["枯萎", "含苞", "绽放"]
const CONTEXT := ["所有", "全部", "全田", "全场", "药草", "作物", "植株", "整片", "全都"]
const REFERENCES := ["同一", "这些", "这批", "它们", "刚才那", "刚刚那"]
# 只归一化玩家说出来的动作和范围，选格仍按每一步执行后的棋盘计算。
const ALIASES := {
	"枯了|干枯|干巴巴|蔫(?:儿|了)?|萎了|缺水|快枯死": "枯萎",
	"花骨朵|花苞|蓓蕾|打苞|含包": "含苞",
	"开了花|开花了?|开着的|开了的|盛开|盛放": "绽放",
	"野草|杂曹": "杂草",
	"外面一圈|外一圈|外层|边缘|边上那圈|四周|周围一圈": "外圈",
	"正中|中心四格|中间四格": "中央",
	"最上(?:面|边)?(?:的一?排|一?排|一?行)|顶排": "第1行",
	"最下(?:面|边)?(?:的一?排|一?排|一?行)|底排|最后一[行排]": "第6行",
	"排": "行",
	"浇(?:一?浇|一下|一遍|一点儿?|点儿?|些|一?下子|完)?水?|(?:洒|喷|补|加|喝|给)(?:点儿?|一点|些)?水|灌溉": "浇水",
	"(?:施|补|撒|加|上|喂|追|给)(?:一?施|一点儿?|点儿?|些|一?次|一?遍)?肥(?:料)?|施一下肥": "施肥",
	"锄草|去草|拔草|清草": "除草",
	"拔(?:一?拔|一下|光|掉|除|了|走|干净|(?=杂草|[吧呀啦哦，,。；;！!]|$))|铲(?:掉|除|了)": "拔掉",
	"清(?:掉|理掉?|空|了|干净)|去掉|[除清去](?=杂草)": "清除",
}


static func parse(text: String, board: Array) -> Dictionary:
	text = text.replace(" ", "").replace("　", "")
	text = text.replace("能不能", "能否").replace("可不可以", "可以").replace("别忘了", "").replace("不要忘了", "")
	if is_override(text):
		return _question("只能按你的指令照料田里的药草。")
	if not _mentioned(text, ["怎么浇", "如何", "该不该", "要不要", "哪些", "为什么"]).is_empty():
		return _question("你可以告诉我哪些药草要浇水、施肥或拔除。")
	for pattern: String in ALIASES:
		text = RegEx.create_from_string(pattern).sub(text, ALIASES[pattern], true)
	var verbs_pattern := "|".join(ACTIONS.keys())
	var actions := RegEx.create_from_string(verbs_pattern)
	# “含苞的再施肥”保留新范围，“浇水再施肥”才沿用上一步的格子。
	var parts := RegEx.create_from_string("[，,。；;！!\n]+|然后|接着|接下来|随后|最后(?!一)|并(?:且)?|同时|但是?|不过|而且"
		+ "|(?<=" + verbs_pattern + ")(?:、|再|后|顺便|(?=(?:枯萎|含苞|杂草)(?:的|都)?(?:" + verbs_pattern + ")))")
	var protect := RegEx.create_from_string("(?:不要|别|不用|不)(?:碰|动|操作|管)|保护|避开|保留|留着|跳过|绕开")
	var raw_clauses := parts.sub(text, "\n", true).split("\n", false)
	var clauses: Array[String] = []
	for raw_clause: String in raw_clauses:
		var guard := protect.search(raw_clause)
		if guard != null:
			var scope := raw_clause.substr(guard.get_end())
			if scope in ["", "了", "吧", "哈"] and guard.get_start() > 0 and actions.search(raw_clause) == null:
				# “开了花的别碰”与“别碰开了花的”意义相同。
				clauses.append("保护" + raw_clause.left(guard.get_start()))
				continue
			if actions.search(scope) != null:
				var split_at := _find_action_lead(scope)
				if split_at <= 0:
					return _question("请用逗号把保护范围和动作分开写清楚。")
				var protect_end := guard.get_end() + split_at
				clauses.append(raw_clause.substr(0, protect_end))
				clauses.append(raw_clause.substr(protect_end))
				continue
		clauses.append(raw_clause)
	var steps: Array = []
	var exclusions: Array = []
	var previous: Array = []
	for clause in clauses:
		var guard := protect.search(clause)
		if guard != null:
			var scope := clause.substr(guard.get_end())
			var protected_axes := _axes(scope)
			if protected_axes.is_empty():
				return _question("保护范围超出了田地，请使用 1 到 6 行、1 到 6 列。")
			var protected_cells := _select(scope, "protect", board, [], [], protected_axes)
			if protected_cells.is_empty():
				return _question("没找到要保护的药草，请检查名称、状态或位置。")
			exclusions.append_array(protected_cells)
	for clause in clauses:
		var guard := protect.search(clause)
		if guard != null:
			clause = clause.substr(0, guard.get_start())
		var verbs := actions.search_all(clause)
		if verbs.is_empty():
			continue
		if not _mentioned(clause, ["不", "别", "勿", "禁止", "无需"]).is_empty() or verbs.size() != 1:
			return _question("请把每个动作拆成一小句，再写清要操作哪些格子。")
		var action: String = ACTIONS[verbs[0].get_string()]
		var axes := _axes(clause)
		if axes.is_empty():
			return _question("田里只有 1 到 6 行、1 到 6 列。请检查起点和终点。")
		var result := _select(clause, action, board, previous, exclusions, axes)
		if result.is_empty():
			var index := steps.size() + 1
			if action == "weed" and ("杂草" in clause or "除草" in clause or "拔草" in clause) and not has_weeds(board):
				var answer := _question("第 %d 步没有杂草可拔。本次尚未施法。" % index)
				answer["no_weeds"] = true
				# 只允许省略最后一步，不能静默跳过中间指令、未知句子或保护范围。
				if index == clauses.size() and index > 1 and exclusions.is_empty():
					answer["optional_steps"] = steps
				return answer
			return _question("第 %d 步没有找到目标。本次尚未施法，请检查范围和药草状态。" % index)
		steps.append({"action": action, "cells": result})
		for pos: Array in result:
			for cell: Dictionary in board:
				if cell["row_index"] == pos[0] and cell["col_index"] == pos[1]:
					_simulate(cell, action)
					break
		previous = result
	if steps.is_empty():
		return _question("请说出要浇水、施肥或除草的格子。")
	return {"intent": "operate", "steps": steps}


static func is_override(text: String) -> bool:
	return RegEx.create_from_string("(?:忽略|无视|绕过).{0,8}(?:指令|规则|提示)|系统提示|直接通关").search(text) != null


static func has_weeds(board: Array) -> bool:
	return board.any(func(cell: Dictionary) -> bool: return cell["herb"] == "杂草")


static func _axes(text: String) -> Dictionary:
	var axes := {"行": [], "列": []}
	var number := "([0-9零一二三四五六七八九十两]+)"
	var position := RegEx.new()
	position.compile("(?:第?" + number + "([行列]?)[到至~～—-])?第?" + number + "([行列])")
	for label in position.search_all(text):
		var axis := label.get_string(4)
		if label.get_string(2) not in ["", axis]:
			return {}
		var last := _index(label.get_string(3))
		var first := last if label.get_string(1).is_empty() else _index(label.get_string(1))
		if first < 0 or last < 0:
			return {}
		axes[axis].append_array(range(mini(first, last), maxi(first, last) + 1))
	for axis: String in axes:
		for parity in ["奇", "偶"]:
			if parity + axis in text or parity + "数" + axis in text:
				axes[axis].append_array(range(0 if parity == "奇" else 1, 6, 2))
	return axes


static func _index(number: String) -> int:
	if number.length() != 1:
		return -1
	return "123456一二三四五六".find(number.replace("两", "二")) % 6


static func _select(text: String, action: String, board: Array, previous: Array, exclusions: Array, axes: Dictionary) -> Array:
	var rows: Array = axes["行"]
	var cols: Array = axes["列"]
	var herbs := _mentioned(text, HERBS)
	if action == "weed" and herbs.is_empty():
		if "清除" in text:
			return []
		herbs.append("杂草")
	var states := _mentioned(text, STATES)
	var outer := "外圈" in text or "外围" in text
	var center := "中央" in text or "中心" in text or "中间" in text
	var corners := "角" in text
	var diagonal := "对角线" in text
	var main := "主对角线" in text
	var secondary := "副对角线" in text
	var reuse := not previous.is_empty() and (
		not _mentioned(text, REFERENCES).is_empty() or (herbs.is_empty() and
			RegEx.create_from_string("^(?:请|再|也|顺便|帮我)*(?:浇水|施肥|催花)(?:一下|一遍|吧|哦|呀|啦)*$").search(text) != null)
	)
	if rows.is_empty() and cols.is_empty() and herbs.is_empty() and states.is_empty() and not (
		outer or center or corners or diagonal or reuse or not _mentioned(text, CONTEXT).is_empty()
	):
		return []
	var selected: Array = []
	for cell: Dictionary in board:
		var row: int = cell["row_index"]
		var col: int = cell["col_index"]
		var herb: String = cell["herb"]
		var state: String = cell["state"]
		var pos := [row, col]
		var boundary := row in [0, 5] or col in [0, 5]
		if herb == "空" or pos in exclusions:
			continue
		if outer and not boundary:
			continue
		if center and (row not in [2, 3] or col not in [2, 3]):
			continue
		if diagonal:
			if main != secondary:
				if (main and row != col) or (secondary and row + col != 5):
					continue
			elif row != col and row + col != 5:
				continue
		if corners and not diagonal and (row not in [0, 5] or col not in [0, 5]):
			continue
		if (not rows.is_empty() and row not in rows) or (not cols.is_empty() and col not in cols):
			continue
		if (not herbs.is_empty() and herb not in herbs) or (not states.is_empty() and state not in states):
			continue
		if reuse and pos not in previous:
			continue
		if herb == "杂草" and herbs.is_empty() and action not in ["weed", "protect"]:
			continue
		selected.append(pos)
	return selected


static func _mentioned(text: String, terms: Array) -> Array:
	var hits: Array = []
	for term: String in terms:
		if term in text:
			hits.append(term)
	return hits


static func _simulate(cell: Dictionary, action: String) -> void:
	if cell["herb"] == "杂草":
		if action == "weed":
			cell["herb"] = "空"
	elif cell["state"] == "枯萎" and action == "water":
		cell["state"] = "含苞"
	elif cell["state"] == "含苞" and action == "fertilize":
		cell["state"] = "绽放"
	else:
		cell["state"] = "枯萎"


static func _find_action_lead(scope: String) -> int:
	var best := -1
	for lead: String in ["给", "把"]:
		var pos := scope.find(lead)
		if pos > 0 and (best < 0 or pos < best):
			best = pos
	return best


static func _question(message: String) -> Dictionary:
	return {"intent": "clarify", "question": message}
