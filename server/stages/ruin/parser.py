import random
import re

from llm_client import call_llm_json
from stages.ruin.prompt import SYSTEM_PROMPT
from validation import require_instruction


INITIAL_ORDER = ["G3", "R3", "B2", "G2", "B1", "R1"]
COLOR_IDS = {"红": "R", "蓝": "B", "绿": "G"}
COLOR = r"([红蓝绿])(?:色)?(?:的?(?:晶石|水晶|宝石)|的)?"
SEPARATOR = r"(?:->|[、,，/／>＞→-])?(?:然后|以及|接着|其次|最后|再|和|及)?(?:排|放|摆)?"
COLOR_SEQUENCE = re.compile(COLOR + SEPARATOR + COLOR + SEPARATOR + COLOR)
SIZE_WORD = re.compile(r"大|小|尺寸|体积|粗|细|升序|降序|递增|递减")
CLAUSE_BREAK = re.compile(r"[。！？!?；;，,\n]|而是")
NEGATION = re.compile(r"不要|不用|不想|不按|不从|不由|不是|不能|不许|别|请勿|禁止|无需|并非|不$")


def _size_pattern(first: str, last: str, order: str) -> re.Pattern:
    # 与客户端 crystal_sorting.gd 的前后、左右和优先顺序表述对齐。
    placement = r"(?:的|那颗|个头)?要?(?:[排放]在?|靠|占|在)"
    return re.compile(
        rf"最?{first}(?:到|至|往|排到|→)最?{last}|{order}"
        rf"|较?{first}{placement}[左前]|较?{last}{placement}[右后]"
        rf"|先{first}的?后{last}|{first}的?优先|{first}的先|先[放排摆]最?{first}的"
    )


SIZE_ASCENDING = _size_pattern("小", "大", "升序|递增")
SIZE_DESCENDING = _size_pattern("大", "小", "降序|递减")


def _affirmative_matches(pattern, instruction):
    for match in pattern.finditer(instruction):
        prefix = CLAUSE_BREAK.split(instruction[:match.start()])[-1]
        if not NEGATION.search(prefix):
            yield match


SHUFFLE = re.compile(r"随(?:便|意|机)(?=.{0,6}[摆放排试来弄挑选搞整]|[吧啦啊呀哦了。！!~～]*$)|任意排|乱排|打乱|洗牌|看着办|你决定|你来定|换个排法|自由发挥")
REVERSE = re.compile(r"倒过来|反过来|整(?:体|排)反转|逆序|倒着排")
GROUP = re.compile(r"(?:按|分|照)颜色|按色|同色(?:的)?(?:放|摆|排|归|聚)在?一起")
FIRST = re.compile(r"(?:先[放摆排]?|最左[边侧]?[放摆排]?)" + COLOR + r"|" + COLOR + r"(?:先|优先|(?:放|排|摆)?在?最?[前左]|打头|开头)")
LAST = re.compile(r"(?:最后|末尾|最右[边侧]?)[放摆排]?" + COLOR + r"|" + COLOR + r"(?:(?:放|排|摆)?在?最?[后右]|收尾|压轴)")
PAIR = re.compile(r"(?:先|按|排成|^)" + COLOR + SEPARATOR + COLOR)
SWAP = re.compile(r"交换|互换|对调|换一下位置|换位")
SINGLE_COLOR = re.compile(COLOR)


def preview_sort(color_order, size_ascending, current=INITIAL_ORDER):
    result = []
    for color in color_order:
        group = [stone for stone in current if stone.startswith(color)]
        if size_ascending is not None:
            group.sort(reverse=not size_ascending)
        result.extend(group)
    return result


def _current(data):
    order = data.get("current_order") if isinstance(data, dict) else None
    if isinstance(order, list) and len(order) == len(INITIAL_ORDER) and all(s in order for s in INITIAL_ORDER):
        return order
    return INITIAL_ORDER


def _trial(order):
    return {"intent": "sort", "preview_order": order, "source": "local"}


def _edit_colors(text, colors):
    # 没点名的颜色保留相对位置。「先红再蓝」意味着剩下的组排在后面。
    mentioned = list(dict.fromkeys(COLOR_IDS[m[1]] for m in _affirmative_matches(SINGLE_COLOR, text)))
    if len(mentioned) == 2 and next(_affirmative_matches(SWAP, text), None):
        a, b = mentioned
        return [{a: b, b: a}.get(c, c) for c in colors]
    if len(mentioned) == 2 and next(_affirmative_matches(PAIR, text), None):
        return mentioned + [c for c in colors if c not in mentioned]
    first = next(_affirmative_matches(FIRST, text), None)
    last = next(_affirmative_matches(LAST, text), None)
    if first or last:
        head = [COLOR_IDS[first[1] or first[2]]] if first else []
        tail = [COLOR_IDS[last[1] or last[2]]] if last else []
        if head != tail:
            return head + [c for c in colors if c not in head + tail] + tail
    return None


def handle(instruction, data=None):
    instruction = require_instruction("ruin", instruction)
    text = re.sub(r"[^\S\n]+", "", instruction).translate(str.maketrans("紅藍綠後從", "红蓝绿后从"))
    text = text.replace("能不能", "能否").replace("别忘了", "").replace("不要忘了", "")
    # 明确改口后保留新选择。没有改口标记的多种互斥顺序仍需确认。
    text = re.split(r"(?:不对|说错了)[，,。！!]*(?:改成|换成|还是)?|改成|换成", text)[-1] or text
    current = _current(data)
    colors = list(dict.fromkeys(s[0] for s in current))
    # 允许直接念出六个槽位的颜色，包括交错摆法。每色消耗两颗，不产生新晶石。
    slots = [COLOR_IDS[m[1]] for m in _affirmative_matches(SINGLE_COLOR, text)]
    if len(slots) == 6 and not SIZE_WORD.search(text) and all(slots.count(c) == 2 for c in colors):
        if not re.search(r"同时|或者|还是|既要|又要|也要|(?:在|放|摆|排)[^红蓝绿]*[左右前后]", text):
            groups = {c: iter([s for s in current if s.startswith(c)]) for c in colors}
            return _trial([next(groups[c]) for c in slots])
    explicit_orders = {
        tuple(COLOR_IDS[name] for name in match.groups())
        for match in _affirmative_matches(COLOR_SEQUENCE, text)
    }
    asc = next(_affirmative_matches(SIZE_ASCENDING, text), None) is not None
    desc = next(_affirmative_matches(SIZE_DESCENDING, text), None) is not None
    if asc and desc:
        return {"intent": "clarify", "question": "请确认同色晶石要从小到大还是从大到小。"}
    if len(explicit_orders) > 1 or any(len(set(order)) != 3 for order in explicit_orders):
        return {"intent": "clarify", "question": "请确认三种颜色只采用哪一种顺序。"}

    # 试排与追加指令不让模型补全未指定的条件，也不把目标排列交给模型。
    size = asc if asc or desc else None
    size_word = SIZE_WORD.search(text)
    color_count = len(set(slots))
    if not color_count:
        if size is not None or next(_affirmative_matches(GROUP, text), None):
            return _trial(preview_sort(colors, size, current))
        if next(_affirmative_matches(REVERSE, text), None):
            return _trial(current[::-1])
        if next(_affirmative_matches(SHUFFLE, text), None):
            order = current.copy()
            while order == current:
                random.shuffle(order)
            return _trial(order)
    elif explicit_orders and not size_word:
        return _trial(preview_sort(next(iter(explicit_orders)), None, current))
    elif not explicit_orders and color_count < 3:
        edited = _edit_colors(text, colors)
        if edited:
            return _trial(preview_sort(edited, size, current))

    if explicit_orders and size is not None and ("改成" in instruction or "不对" in instruction or "换成" in instruction):
        return _trial(preview_sort(next(iter(explicit_orders)), size, current))
    parsed = call_llm_json(SYSTEM_PROMPT, instruction)
    if parsed.get("intent") != "sort":
        return {"intent": "clarify", "question": parsed.get("question") or "灯灵只能帮你排列晶石哦。"}

    color_order = parsed.get("color_order")
    if color_order is None and not color_count:
        color_order = colors
    elif not isinstance(color_order, list) or len(color_order) != 3 or not all(c in color_order for c in colors):
        return {"intent": "clarify", "question": "请说清三种颜色的先后顺序。"}
    if explicit_orders and tuple(color_order) not in explicit_orders:
        return {"intent": "clarify", "question": "请确认三种颜色只采用哪一种顺序。"}

    ascending = parsed.get("size_ascending")
    if (ascending is not None and not isinstance(ascending, bool)
            or size is not None and ascending is not size
            or size_word and not next(_affirmative_matches(SIZE_WORD, text), None)):
        return {"intent": "clarify", "question": "请确认同色晶石要从小到大还是从大到小。"}
    if parsed.get("color_order") is None and ascending is None:
        return {"intent": "clarify", "question": "你想怎么摆这六颗晶石？"}
    return {"intent": "sort", "preview_order": preview_sort(color_order, ascending, current)}
