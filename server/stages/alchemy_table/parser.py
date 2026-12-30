import logging
import re
import threading

import settings
from errors import BadRequestError, UnavailableError
from stages.alchemy_table.embedding import POTION_PROFILES, RARE_NAMES, PotionMatcher
from stages.alchemy_table.memory_decay import MemoryDecay

logger = logging.getLogger(__name__)

# 语义模型懒加载：import app 时不加载模型；首次处理第 2 关请求时才加载。
# 加载/推理失败只影响第 2 关的本次请求（抛 UnavailableError -> HTTP 503 JSON），不会拖垮 /health 与其它关卡。
matcher: PotionMatcher | None = None
_matcher_lock = threading.Lock()
MATCHER_ERROR = (
    "第 2 关的本地模型暂时不可用，请重试或重新解压完整的应用。"
    if settings.BUNDLED else "第 2 关的语义模型暂时不可用，请稍后重试或检查网络与依赖安装。"
)
MAX_INSTRUCTION_CHARS = settings.INSTRUCTION_MAX_CHARS["alchemy_table"]
# 兼容旧调用方传入的所有已知 id。实际封炉以寒药或热药为引。
VALID_FIRST_POTIONS = frozenset(POTION_PROFILES)
MAX_SEAL_DISTANCE = 3  # 收尾时，首剂、醴饧、扇火三次操作已完成。

decay: MemoryDecay = MemoryDecay()

STRICT_BACK_WORDS: list[str] = ["最初", "刚才", "原先", "最早", "首剂", "一开始", "最开始", "头一瓶", "头一剂"]
POSITION_BACK_WORDS: list[str] = ["第一", "第1", "开头"]

# 与药架从左到右的顺序一致。只列能区分瓶子的特征，通用的「瓶子」「药水」交给 BGE。
SHELF = ("cold", "heat", "shadow", "honey")
POTION_FEATURES = {
    "cold": r"蓝|青色|菱形|钻石形|冰|冷|凉|寒|冻手|霜雪|降温|像雪|低温|温度很?低",
    "heat": r"红|赤色|圆腹|[大圆]肚|烫|(?<!加)热|热[液药水瓶的]|火液|烈焰|灼手|升温用|高温|温度很?高",
    "shadow": r"紫|细长|修长|细细|长长|又细又长|长条|试管|影尘|暗影|星尘|粉末",
    "honey": r"黄|金色|金灿灿|琥珀|橙色|橘色|甜|蜜|糖|[黏粘浓]稠|圆罐|宽口|矮胖",
}
SHELF_NUMBER = str.maketrans("一二三四１２３４", "12341234")
STOKE = re.compile(
    r"[扇煽](?:一?扇|一下)?[风火]|助燃|[升生点]火|[加添]把?火(?!液|红)"
    r"|火[力势]?再?[更调加扇]?[旺大]|[旺大]炉?火|加热(?![液药水瓶的])"
)
NEGATION = re.compile(r"[不别勿没无]|禁止|莫要|排除|除了")
REJECTION = r"(?:不要|不想要|不是|(?<![分特])别|不用|不拿|不加)"
REJECTED = re.compile(rf"^(?:请|先|我|麻烦你|灯灵)*{REJECTION}")
REPLACE = re.compile(r"而是|(?=换成|改成|我要)|(?<=[的色瓶罐液药糖蜜水子蓝红紫黄冰冷热甜])(?=是|要|拿|给我)")
UNCLEAR_CORRECTION = "这句否定或改口有点含糊，最后想取哪瓶或做什么？"


def _described_potions(clause: str) -> set[str]:
    """找出同一步中独立的指瓶线索，不从封炉配方反推玩家意图。"""
    matches = {pid for name, pid in RARE_NAMES.items() if name in clause}
    short = re.sub(r"(?:吧|啊|呀|啦|哦|呢|呗|行吗|好吗|可以吗|就好|就行|谢谢|~|～)+$", "", clause)
    # 只在指瓶语境里用短词纠偏，避免把「今天很冷」「蓝天白云」当作指令。
    if re.search(
        r"[瓶罐药液剂]|试管|[那这][个种支款]|[冰冷热]水|[的色蜜糖]$|甜味|像雪一样|影尘|粉末|菱形|细长"
        r"|(?:^|[先要拿取用选加来给换是]|给我|来点|来个|换成|改成|一)[蓝红紫黄冷热寒冰凉烫甜]+(?:各一份)?$",
        short,
    ):
        matches.update(pid for pid, pattern in POTION_FEATURES.items() if re.search(pattern, short))
    if STOKE.search(short):
        matches.add("stoke")
    # 明说方向时按药架数。「第一瓶先拿红液」中的序号则只表示操作顺序。
    position = clause.translate(SHELF_NUMBER)
    numbered = re.findall(r"([左右])(?:手?[边侧])?(?:[往到][左右])?[起数]?的?第?([1-4])(?!\d)", position)
    for side, number in numbered:
        matches.add(SHELF[int(number) - 1] if side == "左" else SHELF[-int(number)])
    if not numbered:
        matches.update(SHELF[int(n) - 1] for n in re.findall(r"(?<!\d)([1-4])号", position))
        if re.search(r"最左|左手?[边侧]", clause):
            matches.add(SHELF[0])
        if re.search(r"最右|右手?[边侧]", clause):
            matches.add(SHELF[-1])
    return matches


def _correct_steps(steps: list[str]) -> list[str] | None:
    """明确改口只计最终动作。纯否定、否定范围不清或又选回被排除的药都要追问。"""
    result: list[str] = []
    excluded: set[str] | None = None
    for clause in steps:
        # 「蓝的，还是红的吧」是改口，「蓝的，还是红的？」则没有最终选择。
        undecided = clause.startswith("还是") and not clause.endswith(("吧", "就好", "就行"))
        if result and (clause.startswith("或") or undecided):
            return None
        replace_last = bool(result) and excluded is None and clause.startswith(("改成", "换成", "还是"))
        if clause.startswith(("不对", "说错了")) or replace_last:
            if not result or excluded is not None:
                return None
            result.pop()
            excluded = set()
            clause = clause.removeprefix("不对").removeprefix("说错了").strip()
            if not clause:
                continue

        rejected = REJECTED.match(clause)
        if rejected:
            if excluded is not None:
                return None
            old, *replacement = REPLACE.split(clause[rejected.end():], maxsplit=1)
            excluded = _described_potions(old)
            if len(excluded) != 1 or NEGATION.search(old):
                return None
            if not replacement:
                continue
            clause = replacement[0].strip()

        intent = re.sub(r"能不能|可不可以|有没有|行不行|好不好|特别|分别", "", clause)
        if NEGATION.search(intent):
            return None
        if excluded is not None:
            chosen = _described_potions(clause)
            if len(chosen) != 1 or chosen & excluded:
                return None
            excluded = None
        result.append(clause)
    return result if excluded is None else None


def get_matcher() -> PotionMatcher:
    """返回语义匹配器；首次调用时加载 fastembed 模型（线程安全）。"""
    global matcher
    if matcher is not None:
        return matcher
    with _matcher_lock:
        if matcher is None:
            matcher = PotionMatcher(POTION_PROFILES)
    return matcher


def _is_back_ref(clause: str, step_index: int, first_potion: str | None) -> bool:
    for word in STRICT_BACK_WORDS:
        if word in clause:
            return True
    # 「第一瓶拿蓝水」「开头先拿红液」出现在第 0 步且尚无前置药水时，是在声明首瓶而非回指
    if step_index > 0 or first_potion is not None:
        for word in POSITION_BACK_WORDS:
            if word in clause:
                return True
    return False


def _match_clause(active_matcher: PotionMatcher, clause: str, candidates: set[str]) -> dict:
    """调用匹配器并把异常/异常返回值收敛成 ``UnavailableError``（HTTP 503）。"""
    try:
        res: dict = active_matcher.match(clause)
    except Exception as exc:
        logger.exception("PotionMatcher.match failed")
        raise UnavailableError(MATCHER_ERROR) from exc
    if not isinstance(res, dict) or "ambiguous" not in res:
        logger.error("PotionMatcher.match returned malformed result: %r", type(res))
        raise UnavailableError(MATCHER_ERROR)
    if not res["ambiguous"] and res.get("best_id") not in POTION_PROFILES:
        logger.error("PotionMatcher returned unknown best_id: %r", res.get("best_id"))
        raise UnavailableError(MATCHER_ERROR)
    normalized = dict(res)
    if not isinstance(normalized.get("scores"), dict):
        normalized["scores"] = {}
    # 先判回指，再把没有其他线索的「第几瓶」当作从左到右的瓶号。
    if not candidates:
        position = clause.translate(SHELF_NUMBER)
        candidates = {SHELF[int(n) - 1] for n in re.findall(r"第([1-4])[个瓶罐]", position)}

    # 整句的「那个瓶子」可能比颜色或味道更影响向量。只修正取药决定，保留真实余弦。
    if len(candidates) == 1:
        normalized.update(best_id=next(iter(candidates)), ambiguous=False)
    elif candidates:
        normalized.update(best_id=None, ambiguous=True, question="特征指向不同的药瓶，请一次描述一瓶。")
    elif "圆" in clause:
        # 红瓶和黄罐都有圆形轮廓。已有明确颜色、口味等线索时不重复追问。
        normalized.update(best_id=None, ambiguous=True, question="红瓶和黄罐都是圆的，你要哪一个？")
    return normalized


def handle(instruction: str, data: dict | None = None) -> dict:
    payload = data if isinstance(data, dict) else {}
    text: str = instruction if isinstance(instruction, str) else ""
    if len(text.strip()) > MAX_INSTRUCTION_CHARS:
        raise BadRequestError(f"指令过长，最多 {MAX_INSTRUCTION_CHARS} 字。")

    # first_potion 只允许已知药水/动作 id（缺省或 None 视为未提供）；非法值不能进入 actions。
    raw_first_potion = payload.get("first_potion")
    first_potion: str | None
    if raw_first_potion is None:
        first_potion = None
    elif isinstance(raw_first_potion, str) and raw_first_potion in VALID_FIRST_POTIONS:
        first_potion = raw_first_potion
    else:
        raise BadRequestError("first_potion 不是合法的药水 id。")

    distance = payload.get("first_potion_distance", 0)
    if type(distance) is not int or not 0 <= distance <= MAX_SEAL_DISTANCE:
        raise BadRequestError("first_potion_distance 必须是 0 到 3 之间的整数。")
    if distance and first_potion is None:
        raise BadRequestError("非零 first_potion_distance 需要提供 first_potion。")

    # 「别拿蓝瓶和红瓶」中两瓶都在否定范围内，不能先分步再把红瓶当成改口。
    if re.search(rf"{REJECTION}[^，,。；;！？!?\n]*(?:和|跟|还有|以及|、)", text):
        return {"ambiguous": True, "question": UNCLEAR_CORRECTION}
    sentences = decay.split_sentences(text)
    if not sentences:
        return {"ambiguous": True, "question": "请告诉灯灵要拿哪瓶药水。"}

    # 先确认整条指令再执行。被改掉的药和口头纠正不占用首剂的记忆步数。
    for index, sentence in enumerate(sentences):
        corrected = _correct_steps(sentence)
        if corrected is None:
            return {"ambiguous": True, "question": UNCLEAR_CORRECTION}
        sentences[index] = corrected

    try:
        active_matcher = get_matcher()
    except Exception as exc:
        logger.exception("Failed to load alchemy embedding model")
        raise UnavailableError(MATCHER_ERROR) from exc

    weights = [weight for sentence in sentences for weight in decay.compute_weights(len(sentence))]
    first_weights: list[float] = []
    clauses: list[str] = []
    actions: list[str] = []
    step_scores: list[dict[str, float]] = []
    forgotten_steps: list[int] = []
    last_scores: dict[str, float] = {}
    forgotten: bool = False

    steps = ((offset, clause) for sentence in sentences for offset, clause in enumerate(sentence))
    for i, (offset, clause) in enumerate(steps):
        clauses.append(clause)
        # 第一小句继承实际封炉进度。只有同次嘱托里的显式断句才重置距离。
        if first_potion is None or (i > 0 and offset == 0):
            distance = 0
        elif i > 0:
            distance += 1
        first_weights.append(decay.weight(distance))

        candidates = _described_potions(clause)
        if not candidates and _is_back_ref(clause, i, first_potion):
            if first_potion is None:
                return {"ambiguous": True, "question": "你还没告诉我最初那瓶是什么药水呢。"}
            # 连续指令和分次取药使用同一遗忘阈值。
            if first_weights[i] < decay.threshold:
                forgotten = True
                forgotten_steps.append(i)
                action: str = "shadow"
            else:
                action = first_potion
            actions.append(action)
            step_scores.append({})
        else:
            res: dict = _match_clause(active_matcher, clause, candidates)
            last_scores = res.get("scores") or {}
            if res["ambiguous"]:
                return {
                    "ambiguous": True,
                    "question": res.get("question") or f"「{clause}」指代太模糊啦，想要哪种颜色或味道？",
                    "scores": last_scores,
                }
            action = res["best_id"]
            actions.append(action)
            step_scores.append(last_scores)
            if first_potion is None and action != "stoke":
                first_potion = action

    return {
        "ambiguous": False,
        "actions": actions,
        "is_forgotten": forgotten,
        "forgotten_steps": forgotten_steps,
        "first_potion": first_potion,
        "clauses": clauses,
        "weights": weights,
        "first_weights": first_weights,
        # 客户端手动扇火不会发请求。提供同一条曲线，供它按封炉进度展示。
        "seal_weights": [decay.weight(d) for d in range(MAX_SEAL_DISTANCE + 1)],
        "scores": last_scores,
        "step_scores": step_scores,
    }


if __name__ == "__main__":
    print("1. 模糊测试:", handle("帮我拿一瓶药水"))
    print("2. 长句遗忘:", handle("第一瓶先拿冰凉的蓝瓶子，然后加金黄蜜糖，接着把炉火再扇大一点，最后再拿最初那瓶"))
    print("3. 短句记忆:", handle("拿最初那瓶", {"first_potion": "cold"}))
