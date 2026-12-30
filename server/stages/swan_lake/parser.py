import settings
from errors import BadRequestError
from stages.swan_lake.fmm import FMM
from stages.swan_lake.hmm import (
    DEFAULT_BIGRAM_WITH_ORCHID as BIGRAM_WITH_ORCHID,
    DEFAULT_UNIGRAM_PRIOR as UNIGRAM_PRIOR,
    HMMDecoder,
    JIAO_SHUI_PATTERN,
)

VALID_MODES = ("fmm", "hmm")
MAX_INSTRUCTION_CHARS = settings.INSTRUCTION_MAX_CHARS["swan_lake"]

# 南岸旧词典：故意收录「白天」和「天鹅」，不收「白天鹅」，触发 FMM 贪心歧义
SOUTH_VOCAB: list[str] = ["呼唤", "召唤", "唤醒", "白天", "白色", "天鹅", "渡湖"]
south_fmm: FMM = FMM(SOUTH_VOCAB)

# 北岸统计序列核：Bigram 拼音上下文消歧 + jieba HMM 分词
north_hmm: HMMDecoder = HMMDecoder()


def _decode_pinyin(text: str) -> tuple[str, str]:
    """兼容旧单测入口，转发至北岸统计序列核的拼音消歧方法。"""
    return north_hmm.decode_pinyin(text)


def handle(instruction: str, data: dict | None = None) -> dict:
    payload: dict = data if isinstance(data, dict) else {}
    text: str = instruction.strip() if isinstance(instruction, str) else ""
    if len(text) > MAX_INSTRUCTION_CHARS:
        raise BadRequestError(f"指令过长，最多 {MAX_INSTRUCTION_CHARS} 字。")

    mode_raw = payload.get("mode", "fmm")
    if not isinstance(mode_raw, str) or mode_raw not in VALID_MODES:
        raise BadRequestError("mode 只能是 fmm 或 hmm。")
    mode: str = mode_raw

    tokens: list[str] = []
    actions: list[str] = []
    decode_note: str = ""

    if mode == "fmm":
        # 南岸：FMM 正向最大匹配分词器
        tokens = south_fmm.process(text)
        if "白天" in tokens and "鹅" in tokens:
            actions.append("day_goose")   # 闯祸分支：切成 白天|鹅 -> 天亮招来大鹅！
        elif "天鹅" in tokens:
            actions.append("cross")       # 正确切出 天鹅 -> 白天鹅靠岸
    else:
        # 北岸：统计序列核（拼音上下文消歧 + jieba HMM 分词）
        tokens, decode_note = north_hmm.process(text)
        # 字牌可以省略「石」或「把手」，jieba 还可能把「开门」「门把手」切成一个词。
        words = set(tokens)
        has_pull = words.intersection({"拉", "拉开", "拉下", "开", "打开"})
        has_door = words.intersection({"门", "石门", "把门", "门把手", "把手"})
        if words.intersection({"开门", "拉门"}) or (has_pull and has_door):
            actions.append("handle")
        if "兰花" in tokens and "浇水" in tokens:
            actions.append("water")
        elif "胶水" in tokens:
            actions.append("glue")        # 无「兰花」上下文解码出胶水 -> 泼紫胶！

    return {
        "mode": mode,
        "tokens": tokens,
        "actions": actions,
        "decode_note": decode_note,
    }


if __name__ == "__main__":
    print("南岸翻车:", handle("呼唤白天鹅", {"mode": "fmm"}))
    print("南岸成功:", handle("呼唤白色的天鹅", {"mode": "fmm"}))
    print("北岸无上下文翻车:", handle("给 jiao shui", {"mode": "hmm"}))
    print("北岸有上下文成功:", handle("给兰花jiao shui拉开石门把手", {"mode": "hmm"}))
