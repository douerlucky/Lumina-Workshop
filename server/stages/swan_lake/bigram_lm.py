import math

BOS: str = "<BOS>"
EOS: str = "<EOS>"

# 小型领域语料：日常“胶水”先验略高于“浇水”，但在“兰花”后“浇水”占绝对优势
SWAN_LAKE_CORPUS: list[list[str]] = [
    ["给", "兰花", "浇水"],
    ["每天", "给", "兰花", "浇水"],
    ["清晨", "给", "兰花", "浇水"],
    ["露米娜", "给", "兰花", "浇水"],
    ["细心", "照料", "兰花", "浇水"],
    ["园丁", "给", "兰花", "浇水"],
    ["用", "清水", "给", "兰花", "浇水"],
    ["花坛", "里", "的", "兰花", "浇水"],
    ["给", "花草", "浇水"],
    ["买", "胶水"],
    ["拿", "胶水"],
    ["倒", "胶水"],
    ["涂", "胶水"],
    ["挤", "胶水"],
    ["一瓶", "胶水"],
    ["紫色", "胶水"],
    ["黏稠", "胶水"],
    ["给", "工坊", "备", "胶水"],
    ["给", "信封", "涂", "胶水"],
    ["给", "木板", "粘", "胶水"],
    ["给", "破损", "书页", "用", "胶水"],
    ["拉开", "石门", "把手"],
    ["呼唤", "白色", "的", "天鹅"],
]


class BigramLM:
    """带 Add-alpha 平滑的二元语言模型（支持条件概率与困惑度 PPL 计算）。"""

    alpha: float
    unigram_counts: dict[str, int]
    bigram_counts: dict[tuple[str, str], int]
    vocab: set[str]
    total_tokens: int

    def __init__(self, alpha: float = 0.5) -> None:
        self.alpha = alpha
        self.unigram_counts = {}
        self.bigram_counts = {}
        self.vocab = set()
        self.total_tokens = 0

    def fit(self, corpus: list[list[str]]) -> None:
        """从已分词的语料列表统计 Unigram / Bigram 频次与词表。"""
        # 遍历 corpus 里的每一句 tokens：
        for tokens in corpus:
            #构造带起止符的序列
            seq:list[str] = [BOS] + tokens + [EOS]
            #遍历 seq 里的每个词 w：
            for w in seq:
                self.vocab.add(w)
                self.unigram_counts[w] = self.unigram_counts.get(w, 0) + 1
                if w != BOS:
                    self.total_tokens += 1
            for i in range(len(seq) - 1):
                # 遍历相邻词对（包含最后一个词 -> <EOS>）
                self.bigram_counts[(seq[i], seq[i + 1])] = self.bigram_counts.get((seq[i], seq[i + 1]), 0) + 1
        

    def unigram_prob(self, word: str) -> float:
        """Add-alpha 平滑的一元先验概率 P(word)。"""
        v_size: int = len(self.vocab)
        count: int = self.unigram_counts.get(word, 0)
        return (count + self.alpha) / (self.total_tokens + self.alpha * v_size)

    def prob(self, w2: str, w1: str) -> float:
        """Add-alpha 平滑的二元条件概率 P(w2 | w1)。"""
        fenzi: float = self.bigram_counts.get((w1, w2), 0) + self.alpha
        fenmu: float = self.unigram_counts.get(w1, 0) + self.alpha * len(self.vocab)
        if fenmu == 0:
            raise ValueError(f"词 {w1} 未在语料中出现过，无法计算条件概率。")
        return fenzi / fenmu

    def perplexity(self, tokens: list[str]) -> float:
        """计算整句的困惑度 PPL（越低越通顺）。"""
        seq: list[str] = [BOS] + tokens + [EOS]
        n: int = len(seq) - 1
        log_prob_sum: float = 0.0
        for i in range(n):
            p: float = self.prob(seq[i + 1], seq[i])
            log_prob_sum += math.log(p)
        return math.exp(-log_prob_sum / n)


if __name__ == "__main__":
    lm: BigramLM = BigramLM(alpha=0.5)
    lm.fit(SWAN_LAKE_CORPUS)

    print(f"先验 P(胶水) = {lm.unigram_prob('胶水'):.4f}, P(浇水) = {lm.unigram_prob('浇水'):.4f}")
    print(f"条件 P(浇水|兰花) = {lm.prob('浇水', '兰花'):.4f}, P(胶水|兰花) = {lm.prob('胶水', '兰花'):.4f}")
    print(f"PPL(['给', '兰花', '浇水']) = {lm.perplexity(['给', '兰花', '浇水']):.2f}")
    print(f"PPL(['给', '兰花', '胶水']) = {lm.perplexity(['给', '兰花', '胶水']):.2f}")