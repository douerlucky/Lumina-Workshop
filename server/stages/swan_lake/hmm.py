import re

import jieba

try:
    from stages.swan_lake.bigram_lm import SWAN_LAKE_CORPUS, BigramLM
except ImportError:
    from bigram_lm import SWAN_LAKE_CORPUS, BigramLM

# 北岸统计序列核：拼音 jiao shui 匹配模式与基于 BigramLM（Add-alpha 平滑）的真实概率表
JIAO_SHUI_PATTERN: re.Pattern[str] = re.compile(r"jiao\s*shui", re.IGNORECASE)
CANDIDATES: tuple[str, str] = ("胶水", "浇水")


def _build_default_lm() -> BigramLM:
    lm: BigramLM = BigramLM(alpha=0.5)
    lm.fit(SWAN_LAKE_CORPUS)
    return lm


def _normalize_pair(raw_scores: dict[str, float]) -> dict[str, float]:
    total: float = sum(raw_scores.values())
    if total <= 0.0:
        return {k: 0.5 for k in raw_scores}
    return {k: round(v / total, 4) for k, v in raw_scores.items()}


DEFAULT_BIGRAM_LM: BigramLM = _build_default_lm()
DEFAULT_UNIGRAM_PRIOR: dict[str, float] = _normalize_pair(
    {word: DEFAULT_BIGRAM_LM.unigram_prob(word) for word in CANDIDATES}
)
DEFAULT_BIGRAM_WITH_ORCHID: dict[str, float] = _normalize_pair(
    {word: DEFAULT_BIGRAM_LM.prob(word, "兰花") for word in CANDIDATES}
)


class HMMDecoder:
    """北岸统计序列核：结合 Add-alpha 平滑 BigramLM 拼音消歧与 jieba HMM 分词。"""

    lm: BigramLM
    unigram_prior: dict[str, float]
    bigram_with_orchid: dict[str, float]

    def __init__(
        self,
        unigram_prior: dict[str, float] | None = None,
        bigram_with_orchid: dict[str, float] | None = None,
        lm: BigramLM | None = None,
    ) -> None:
        self.lm = lm if lm is not None else DEFAULT_BIGRAM_LM
        if unigram_prior is not None:
            self.unigram_prior = dict(unigram_prior)
        else:
            self.unigram_prior = _normalize_pair(
                {word: self.lm.unigram_prob(word) for word in CANDIDATES}
            )
        if bigram_with_orchid is not None:
            self.bigram_with_orchid = dict(bigram_with_orchid)
        else:
            self.bigram_with_orchid = _normalize_pair(
                {word: self.lm.prob(word, "兰花") for word in CANDIDATES}
            )

    def decode_pinyin(self, text: str) -> tuple[str, str]:
        """根据是否出现「兰花」上下文，对拼音 jiao shui 做 BigramLM / 先验消歧。"""
        if not JIAO_SHUI_PATTERN.search(text):
            return text, ""

        p_water: float
        p_glue: float
        chosen: str
        note: str
        if "兰花" in text:
            p_water = self.bigram_with_orchid["浇水"]
            p_glue = self.bigram_with_orchid["胶水"]
            chosen = "浇水" if p_water >= p_glue else "胶水"
            op: str = ">=" if p_water == p_glue else (">" if p_water > p_glue else "<")
            note = f"拼音消歧：P(浇水|兰花)={p_water:.2f} {op} P(胶水|兰花)={p_glue:.2f} → {chosen}"
        else:
            p_glue = self.unigram_prior["胶水"]
            p_water = self.unigram_prior["浇水"]
            chosen = "胶水" if p_glue >= p_water else "浇水"
            op = ">=" if p_glue == p_water else (">" if p_glue > p_water else "<")
            note = f"无上下文先验：P(胶水)={p_glue:.2f} {op} P(浇水)={p_water:.2f} → {chosen}"

        decoded: str = JIAO_SHUI_PATTERN.sub(chosen, text)
        return decoded, note

    def process(self, sentence: str) -> tuple[list[str], str]:
        """先做拼音消歧，再用 jieba HMM 分词，返回 (词列表, 消歧说明)。"""
        decoded_text: str
        decode_note: str
        decoded_text, decode_note = self.decode_pinyin(sentence)
        tokens: list[str] = jieba.lcut(decoded_text, HMM=True)
        return tokens, decode_note


if __name__ == "__main__":
    decoder: HMMDecoder = HMMDecoder()
    print("BigramLM 先验表:", decoder.unigram_prior)
    print("BigramLM 兰花条件表:", decoder.bigram_with_orchid)
    print("1. 无上下文先验:", decoder.process("给 jiao shui"))
    print("2. 兰花上下文消歧:", decoder.process("给兰花 jiao shui 拉开石门把手"))
    print("3. 未登录词 HMM:", decoder.process("露米娜拉开石门把手"))
