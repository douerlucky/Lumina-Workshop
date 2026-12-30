extends RefCounted

#初始的编号
const INITIAL_ORDER: Array[String] = ["G3", "R3", "B2", "G2", "B1", "R1"]
#正确的编号
const CORRECT_ORDER: Array[String] = ["R1", "R3", "B1", "B2", "G2", "G3"]

const COLOR_IDS := {"红": "R", "蓝": "B", "绿": "G"}
const COLOR := "([红蓝绿])色?(?:的?(?:晶石|水晶|宝石)|的)?"
const COLOR_SEPARATOR := "(?:->|以及|[，,、/／>＞→和及-])?"
const COLOR_LIST := COLOR + COLOR_SEPARATOR + COLOR + COLOR_SEPARATOR + COLOR
const LIST_END := "(?=$|[，,。！？!?；;（(]|依次(?:排|放)|(?:的|这个)?顺序|排|放)"
const COLOR_PATTERNS := [
	"(?:首先|先)(?:是|排|放)?" + COLOR
		+ "[，,、]?(?:然后|接着|其次|再)(?:是|排|放)?" + COLOR
		+ "[，,、]?(?:最后|然后|接着|再)(?:是|排|放)?" + COLOR,
	"(?:按(?:照)?|依(?:照)?|颜色顺序(?:是|为|改成)?|排序(?:为|是))[:：]?"
		+ COLOR_LIST + LIST_END,
	"(?:^|[，,。！？!?；;：:]|排成|摆成|就用|试试|先用|来个|给我|就按|排个|摆个|来一组)" + COLOR_LIST,
]
const COLOR_ORDERS := [
	["R", "B", "G"], ["R", "G", "B"], ["B", "R", "G"],
	["B", "G", "R"], ["G", "R", "B"], ["G", "B", "R"],
]
const COLOR_NOUN := "(?<color>[红蓝绿])色?(?:的?(?:晶石|水晶|宝石)|的)?"
const GROUP := "(?:(?:这|那)?一?组)?"
const PLACE := "(?<place>最?左(?:边|侧)?|最?右(?:边|侧)?|最前|最后|正?中间|中央|第一组|第二组|第三组)"
const PLACEMENT := "(?:全|都)?(?:放|摆|排|夹|留给|留|在|占|靠|位于)(?:在|到)?"
const POSITION_PATTERNS := [
	PLACE + GROUP + "(?:" + PLACEMENT + ")?" + COLOR_NOUN,
	COLOR_NOUN + GROUP + PLACEMENT + "(?:两组)?" + PLACE,
	COLOR_NOUN + GROUP + PLACE + "(?=$|[，,。！？!?；;、])",
]
const RELATIVE_ORDER := COLOR + GROUP + "(?:全|都)?(?:摆|放|排)?在" + COLOR + "(?:之|的)?(前|后|左|右)(?:边|面|侧)?"
const SIZE_ASCENDING := (
	"先小的?后大|升序|递增|最?小(?:到|至|往|排到|→)最?大|小的?(?:(?:排|放)在?|在)前|小的?优先|小的先(?:排|放)?"
	+ "|大的?(?:(?:排|放)在?|在)后|(?:同色|大小|尺寸)(?:晶石)?的?按?(?:升序|递增)"
	+ "|(?:较?小(?:的|那颗|个头)?(?:要)?(?:靠|占|在)(?:左|前)|大(?:的|那颗|个头)?(?:要)?(?:靠|占|在)(?:右|后))"
	+ "|先(?:放|排|摆)最?小的"
)
const SIZE_DESCENDING := (
	"先大的?后小|降序|递减|最?大(?:到|至|往|排到|→)最?小|大的?(?:(?:排|放)在?|在)前|大的?优先|大的先(?:排|放)?"
	+ "|小的?(?:(?:排|放)在?|在)后|(?:同色|大小|尺寸)(?:晶石)?的?按?(?:降序|递减)"
	+ "|(?:较?大(?:的|那颗|个头)?(?:要)?(?:靠|占|在)(?:左|前)|小(?:的|那颗|个头)?(?:要)?(?:靠|占|在)(?:右|后))"
	+ "|先(?:放|排|摆)最?大的"
)
const NEGATED_CLAUSE_PREFIX := (
	"(?:不要|不用|不想|不按|不从|不由|不是|不能|不许|别|请勿|禁止|无需|并非)"
	+ "[^，,。！？!?；;]*$|不$"
)
const SHUFFLE := "随(?:便|意|机)(?=.{0,6}[摆放排试来弄挑选搞整]|[吧啦啊呀哦了。！!~～]*$)|任意排|乱排|打乱|洗牌|看着办|你决定|你来定|换个排法|自由发挥"
const REVERSE := "倒过来|反过来|整(?:体|排)反转|逆序|倒着排"
const GROUP_COLORS := "(?:按|分|照)颜色|按色|同色(?:的)?(?:放|摆|排|归|聚)在?一起"
const FIRST := "(?:先[放摆排]?|最左[边侧]?[放摆排]?)" + COLOR + "|" + COLOR + "(?:先|优先|(?:放|排|摆)?在?最?[前左]|打头|开头)"
const LAST := "(?:最后|末尾|最右[边侧]?)[放摆排]?" + COLOR + "|" + COLOR + "(?:(?:放|排|摆)?在?最?[后右]|收尾|压轴)"
const PAIR := "(?:先|按|排成|^)" + COLOR + COLOR_SEPARATOR + "(?:再|然后|接着)?[放摆排]?" + COLOR
const SWAP := "交换|互换|对调|换一下位置|换位"


static func parse_instruction(instruction: String, current: Array = []) -> Dictionary:
	var text := instruction.replace(" ", "").replace("　", "").replace("\t", "")
	text = text.replace("\r", "").replace("\n", "，").replace("紅", "红").replace("藍", "蓝").replace("綠", "绿").replace("後", "后")
	text = text.replace("能不能", "能否").replace("不要忘了", "").replace("别忘了", "")
	var corrections := RegEx.create_from_string("(?:不对|说错了)[，,。！!]*(?:改成|换成|还是)?|改成|换成").search_all(text)
	if not corrections.is_empty() and corrections.back().get_end() < text.length():
		text = text.substr(corrections.back().get_end())
	var ascending := _has_affirmative_match(text, SIZE_ASCENDING)
	var descending := _has_affirmative_match(text, SIZE_DESCENDING)
	if ascending and descending:
		return {"question": "大小的方向冲突了，想让哪颗在前？"}

	var stones: Array[String] = []
	stones.assign(current if is_valid_order(current) else INITIAL_ORDER)
	# 补充指令只调整指定部分。按最初遇到各颜色的先后分组，组内稳定保序。
	var colors: Array[String] = []
	for stone in stones:
		if stone.left(1) not in colors:
			colors.append(stone.left(1))
	var slots: Array[String] = []
	var mentioned: Array[String] = []
	for hit in RegEx.create_from_string(COLOR).search_all(text):
		var color: String = COLOR_IDS[hit.get_string(1)]
		if _is_negated(text, hit.get_start()):
			continue
		slots.append(color)
		if color not in mentioned:
			mentioned.append(color)

	# 也可以直接报六个槽的颜色，交错排列同样是一次有效尝试。
	if slots.size() == 6 and colors.all(func(c): return slots.count(c) == 2):
		var other_rules := "大|小|尺寸|体积|粗|细|升序|降序|递增|递减|同时|或者|还是|既要|又要|也要|(?:在|放|摆|排)[^红蓝绿]*[左右前后]"
		if RegEx.create_from_string(other_rules).search(text) == null:
			var exact: Array[String] = []
			for color in slots:
				for stone in stones:
					if stone.begins_with(color) and stone not in exact:
						exact.append(stone)
						break
			return {"preview_order": exact}

	if mentioned.size() == 3:
		colors = _parse_color_order(text)
		if colors.is_empty():
			return {"question": "三组的位置没听明白，想怎么摆？"}
	elif not mentioned.is_empty():
		if not _edit_colors(text, mentioned, colors):
			return {"question": "想把这组晶石摆在哪里？"}
	elif not ascending and not descending and not _has_affirmative_match(text, GROUP_COLORS):
		if _has_affirmative_match(text, REVERSE):
			stones.reverse()
		elif _has_affirmative_match(text, SHUFFLE):
			var previous := stones.duplicate()
			while stones == previous:
				stones.shuffle()
		else:
			return {"question": "想让我怎么摆这些晶石？"}
		return {"preview_order": stones}
	if ascending or descending:
		return {"color_order": colors, "size_ascending": ascending}
	var preview: Array[String] = []
	for color in colors:
		for stone in stones:
			if stone.begins_with(color):
				preview.append(stone)
	return {"preview_order": preview}


static func _edit_colors(text: String, mentioned: Array[String], colors: Array[String]) -> bool:
	if mentioned.size() == 2:
		var a := colors.find(mentioned[0])
		var b := colors.find(mentioned[1])
		if _has_affirmative_match(text, SWAP):
			colors[a] = mentioned[1]
			colors[b] = mentioned[0]
			return true
		if _has_affirmative_match(text, PAIR):
			colors.erase(mentioned[0])
			colors.erase(mentioned[1])
			colors.push_front(mentioned[1])
			colors.push_front(mentioned[0])
			return true
	var first := _position_color(text, FIRST)
	var last := _position_color(text, LAST)
	if first == last:
		return false
	if first != "":
		colors.erase(first)
		colors.push_front(first)
	if last != "":
		colors.erase(last)
		colors.append(last)
	return true


static func _position_color(text: String, pattern: String) -> String:
	for hit in RegEx.create_from_string(pattern).search_all(text):
		if not _is_negated(text, hit.get_start()):
			return COLOR_IDS[hit.get_string(1) + hit.get_string(2)]
	return ""


static func build_preview(parameters: Dictionary) -> Array[String]:
	if parameters.has("preview_order"):
		var order: Array[String] = []
		if is_valid_order(parameters.preview_order):
			order.assign(parameters.preview_order)
		return order
	var color_order: Variant = parameters.get("color_order")
	var size_ascending: Variant = parameters.get("size_ascending")
	if not color_order is Array or color_order.size() != 3 or not size_ascending is bool:
		return []
	if "R" not in color_order or "B" not in color_order or "G" not in color_order:
		return []

	var preview: Array[String] = []
	for color in color_order:
		var group: Array[String] = []
		for crystal in INITIAL_ORDER:
			if crystal.begins_with(color):
				group.append(crystal)
		group.sort()
		if not size_ascending:
			group.reverse()
		preview.append_array(group)
	return preview


static func is_valid_order(order: Variant) -> bool:
	if not order is Array or order.size() != INITIAL_ORDER.size():
		return false
	for crystal_id in INITIAL_ORDER:
		if crystal_id not in order:
			return false
	return true


static func first_incorrect_slot(order: Array[String]) -> int:
	for slot in CORRECT_ORDER.size():
		if slot >= order.size() or order[slot] != CORRECT_ORDER[slot]:
			return slot
	return -1 if order.size() == CORRECT_ORDER.size() else CORRECT_ORDER.size()


# 返回所有与目标顺序不符的槽位下标（空数组 = 全对）
static func incorrect_slots(order: Array[String]) -> Array[int]:
	var wrong: Array[int] = []
	for slot in CORRECT_ORDER.size():
		if slot >= order.size() or order[slot] != CORRECT_ORDER[slot]:
			wrong.append(slot)
	return wrong


static func _parse_color_order(instruction: String) -> Array[String]:
	for name: String in COLOR_IDS:
		if name not in instruction:
			return []
	var candidates: Array = COLOR_ORDERS.duplicate()
	for pattern in COLOR_PATTERNS:
		for candidate in RegEx.create_from_string(pattern).search_all(instruction):
			if _is_negated(instruction, candidate.get_start(1)):
				continue
			var order: Array[String] = [
				COLOR_IDS[candidate.get_string(1)],
				COLOR_IDS[candidate.get_string(2)],
				COLOR_IDS[candidate.get_string(3)],
			]
			if order not in candidates:
				return []
			candidates = [order]

	var relative := RegEx.create_from_string(RELATIVE_ORDER)
	# “红在蓝的左边”描述两个颜色的关系，并未把蓝色放进左槽。
	var placements := relative.sub(instruction, "·", true)
	for pattern in POSITION_PATTERNS:
		for hit in RegEx.create_from_string(pattern).search_all(placements):
			if _is_negated(placements, hit.get_start()):
				continue
			var place := hit.get_string("place")
			var slot := 1
			if "左" in place or place in ["最前", "第一组"]:
				slot = 0
			elif "右" in place or place in ["最后", "第三组"]:
				slot = 2
			var color: String = COLOR_IDS[hit.get_string("color")]
			candidates = candidates.filter(func(order: Array) -> bool: return order[slot] == color)

	for hit in relative.search_all(instruction):
		if _is_negated(instruction, hit.get_start()):
			continue
		var first: String = COLOR_IDS[hit.get_string(1)]
		var second: String = COLOR_IDS[hit.get_string(2)]
		var before := hit.get_string(3) in ["前", "左"]
		candidates = candidates.filter(func(order: Array) -> bool:
			if first == second:
				return false
			return (order.find(first) < order.find(second)) == before
		)
	var result: Array[String] = []
	if candidates.size() == 1:
		result.assign(candidates[0])
	return result


static func _has_affirmative_match(instruction: String, pattern: String) -> bool:
	for candidate in RegEx.create_from_string(pattern).search_all(instruction):
		if not _is_negated(instruction, candidate.get_start()):
			return true
	return false


static func _is_negated(instruction: String, start: int) -> bool:
	return RegEx.create_from_string(NEGATED_CLAUSE_PREFIX).search(instruction.left(start)) != null
