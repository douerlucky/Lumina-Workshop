import math

STATES: tuple[str, ...] = ("B", "M", "E", "S")
NEG_INF: float = -1e18

# 合法状态转移集合：B 只能去 M/E；M 只能去 M/E；E 只能去 B/S；S 只能去 B/S
VALID_TRANS: dict[str, tuple[str, ...]] = {
    "B": ("M", "E"),
    "M": ("M", "E"),
    "E": ("B", "S"),
    "S": ("B", "S"),
}

# 小型领域标注训练语料（可直接复用给模型学出 π, A, B）
TRAIN_CORPUS: list[list[str]] = [
    ["呼唤", "白天鹅"],
    ["召唤", "白天鹅", "渡湖"],
    ["呼唤", "白色", "的", "天鹅"],
    ["唤醒", "天鹅湖"],
    ["给", "兰花", "浇水"],
    ["给", "兰花", "浇水", "拉开", "石门", "把手"],
    ["露米娜", "拉开", "石门", "把手"],
    ["露米娜", "唤醒", "天鹅湖"],
    ["露米娜", "给", "兰花", "浇水"],
    ["给", "工坊", "备", "胶水"],
    ["研究", "生命", "起源"],
    ["结合", "成", "分子"],
    ["乒乓球", "拍卖", "完了"],
    ["点亮", "星灯", "照料", "兰花"],
    ["星光", "照亮", "天鹅湖"],
    ["清晨", "给", "兰花", "浇水"],
    ["打开", "石门", "把手"],
]


def word_to_tags(word: str) -> list[str]:
    """把一个词转成 {B, M, E, S} 标签序列。"""
    if len(word) == 1:
        return ["S"]
    return ["B"] + ["M"] * (len(word) - 2) + ["E"]


class ViterbiHMM:
    """手写 4 状态 {B, M, E, S} 隐马尔可夫中文分词器（Viterbi 动态规划解码）。"""

    alpha: float
    start_logp: dict[str, float]
    trans_logp: dict[str, dict[str, float]]
    emit_logp: dict[str, dict[str, float]]
    default_emit_logp: dict[str, float]

    def __init__(self, alpha: float = 0.5) -> None:
        self.alpha = alpha
        self.start_logp = {}
        self.trans_logp = {}
        self.emit_logp = {}
        self.default_emit_logp = {}

    def fit(self, corpus: list[list[str]]) -> None:
        """基于极大似然 + Add-alpha 平滑，从已分词训练语料统计 π、A、B 对数概率。"""
        start_cnt: dict[str, int] = {s: 0 for s in STATES}
        trans_cnt: dict[str, dict[str, int]] = {s: {t: 0 for t in STATES} for s in STATES}
        emit_cnt: dict[str, dict[str, int]] = {s: {} for s in STATES}
        state_cnt: dict[str, int] = {s: 0 for s in STATES}
        char_vocab: set[str] = set()

        for words in corpus:
            chars: list[str] = []
            tags: list[str] = []
            for w in words:
                chars.extend(list(w))
                tags.extend(word_to_tags(w))
            if not tags:
                continue
            start_cnt[tags[0]] += 1
            for i in range(len(tags)):
                s: str = tags[i]
                ch: str = chars[i]
                char_vocab.add(ch)
                state_cnt[s] += 1
                emit_cnt[s][ch] = emit_cnt[s].get(ch, 0) + 1
                if i > 0:
                    trans_cnt[tags[i - 1]][s] += 1

        # 1) 初始概率 π（句首只能是 B 或 S）
        total_starts: int = sum(start_cnt.values())
        for s in STATES:
            if s in ("B", "S"):
                self.start_logp[s] = math.log((start_cnt[s] + self.alpha) / (total_starts + 2 * self.alpha))
            else:
                self.start_logp[s] = NEG_INF

        # 2) 状态转移矩阵 A（仅允许 VALID_TRANS 中的合法转移）
        for s in STATES:
            self.trans_logp[s] = {}
            valid_next: tuple[str, ...] = VALID_TRANS[s]
            row_total: int = sum(trans_cnt[s][t] for t in valid_next)
            for t in STATES:
                if t in valid_next:
                    self.trans_logp[s][t] = math.log(
                        (trans_cnt[s][t] + self.alpha) / (row_total + len(valid_next) * self.alpha)
                    )
                else:
                    self.trans_logp[s][t] = NEG_INF

        # 3) 发射概率矩阵 B（未知字使用 Add-alpha 平滑兜底）
        v_size: int = len(char_vocab) + 1
        for s in STATES:
            denom: float = state_cnt[s] + self.alpha * v_size
            self.emit_logp[s] = {
                ch: math.log((cnt + self.alpha) / denom) for ch, cnt in emit_cnt[s].items()
            }
            self.default_emit_logp[s] = math.log(self.alpha / denom)

    def _emit(self, state: str, ch: str) -> float:
        return self.emit_logp[state].get(ch, self.default_emit_logp[state])

    def viterbi_decode(self, sentence: str) -> list[str]:
        """Viterbi 动态规划：返回概率最大的 {B, M, E, S} 标签序列。"""
        n: int = len(sentence)
        if n == 0:
            return []

        # dp[t][s] = 走到第 t 个字且状态为 s 的最大对数概率
        # back[t][s] = 达到 dp[t][s] 时，第 t-1 个字的最佳状态
        dp: list[dict[str, float]] = [{} for _ in range(n)]
        back: list[dict[str, str]] = [{} for _ in range(n)]

        #（初始化 t = 0）：
        for s in STATES:
            dp[0][s] = self.start_logp[s] + self._emit(s, sentence[0])

        # 递推 t = 1 .. n - 1
        for t in range(1,n):
            for curr_s in STATES:
                best_score: float = NEG_INF
                best_prev: str = "S"
                for prev_s in VALID_TRANS:
                    if curr_s not in VALID_TRANS[prev_s]:
                        continue
                    score: float = dp[t - 1][prev_s] + self.trans_logp[prev_s][curr_s] + self._emit(curr_s, sentence[t])
                    if score > best_score:
                        best_score = score
                        best_prev = prev_s
                dp[t][curr_s] = best_score
                back[t][curr_s] = best_prev

        # 终点选优 + 回溯（放在 for 外面，兼容 n == 1 单字句）
        best_state: str = "E" if dp[n - 1]["E"] > dp[n - 1]["S"] else "S"
        tags: list[str] = [best_state]
        for t_back in range(n - 1, 0, -1):
            best_state = back[t_back][best_state]
            tags.append(best_state)
        tags.reverse()
        return tags

    def process(self, sentence: str) -> list[str]:
        """根据 Viterbi 解出的 {B, M, E, S} 标签把句子切成词列表。"""
        tags: list[str] = self.viterbi_decode(sentence)
        words: list[str] = []
        buf: str = ""
        for ch, tag in zip(sentence, tags):
            if tag == "S":
                if buf:
                    words.append(buf)
                    buf = ""
                words.append(ch)
            elif tag == "B":
                if buf:
                    words.append(buf)
                buf = ch
            elif tag == "M":
                buf += ch
            else:  # "E"
                buf += ch
                words.append(buf)
                buf = ""
        if buf:
            words.append(buf)
        return words


if __name__ == "__main__":
    hmm: ViterbiHMM = ViterbiHMM()
    hmm.fit(TRAIN_CORPUS)
    for text in ["呼唤白天鹅", "研究生命起源", "露米娜唤醒天鹅湖", "给兰花浇水拉开石门把手"]:
        print(f"{text} -> tags={hmm.viterbi_decode(text)} -> words={hmm.process(text)}")