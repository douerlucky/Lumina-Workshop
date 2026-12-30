try:
    from stages.swan_lake.bmm import BMM
    from stages.swan_lake.fmm import FMM
except ImportError:
    from bmm import BMM
    from fmm import FMM


# 双向最大匹配 (Bi-directional Maximum Matching)
class BiMM:
    fmm: FMM
    bmm: BMM

    def __init__(self, vocab: list[str]) -> None:
        self.fmm = FMM(vocab)
        self.bmm = BMM(vocab)

    def _count_single_chars(self, tokens: list[str]) -> int:
        count: int = 0
        for tok in tokens:
            if len(tok) == 1:
                count += 1
        return count

    def process(self, sentence: str) -> list[str]:
        fmm_res: list[str] = self.fmm.process(sentence)
        bmm_res: list[str] = self.bmm.process(sentence)

        # 规则 1：总词数不同 -> 选词数更少的（颗粒度更大）
        if len(fmm_res) < len(bmm_res):
            return fmm_res
        if len(bmm_res) < len(fmm_res):
            return bmm_res

        # 规则 2：词数相同且结果一致 -> 直接返回
        if fmm_res == bmm_res:
            return bmm_res

        # 规则 3：词数相同但结果不同 -> 选单字词更少的；一样多默认取 BMM
        fmm_singles: int = self._count_single_chars(fmm_res)
        bmm_singles: int = self._count_single_chars(bmm_res)
        if fmm_singles < bmm_singles:
            return fmm_res
        return bmm_res


if __name__ == "__main__":
    vocab: list[str] = [
        "呼唤", "白天", "白色", "天鹅", "天鹅湖", "唤醒",
        "研究", "研究生", "生命", "起源",
        "结合", "结合成", "合成", "分子",
        "乒乓球", "乒乓球拍", "拍卖", "完了",
    ]
    fmm: FMM = FMM(vocab)
    bmm: BMM = BMM(vocab)
    bimm: BiMM = BiMM(vocab)

    cases: list[str] = [
        "呼唤白天鹅",
        "研究生命起源",
        "结合成分子",
        "乒乓球拍卖完了",
        "露米娜唤醒天鹅湖",
    ]
    for text in cases:
        print(f"\n原句: {text}")
        print("  FMM :", fmm.process(text))
        print("  BMM :", bmm.process(text))
        print("  BiMM:", bimm.process(text))
