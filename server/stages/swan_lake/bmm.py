# 逆向最大匹配
class BMM:
    vocab: list[str]
    max_len: int # 尺子的最大刻度 最长的词有几个字

    def __init__(self, vocab: list[str]) -> None:
        self.vocab = vocab
        self.max_len = 0
        for vo in vocab:
            if self.max_len < len(vo):
                self.max_len = len(vo)

    def process(self, sentence: str) -> list[str]:
        cur_index: int = len(sentence)
        res: list[str] = []
        # 照着你的FMM镜像改写：
        while cur_index > 0:
            cur_len:int = self.max_len
            matched:bool = False
            while cur_len >= 1:
                if  cur_index - cur_len >= 0 and sentence[cur_index-cur_len:cur_index] in self.vocab:
                    res.append(sentence[cur_index-cur_len:cur_index])
                    matched = True
                    break
                else:
                    cur_len-=1
            if matched:
                cur_index = cur_index - cur_len
            else:
                res.append(sentence[cur_index - 1])
                cur_index-=1
        res.reverse()
        return res


if __name__ == "__main__":
    vocab: list[str] = [
        "呼唤", "白天", "白色", "天鹅", "天鹅湖", "唤醒",
        "研究", "研究生", "生命", "起源",
        "结合", "结合成", "合成", "分子",
        "乒乓球", "乒乓球拍", "拍卖", "完了",
    ]
    bmm: BMM = BMM(vocab)
    print("天鹅湖歧义:", bmm.process("呼唤白天鹅"))
    print("经典歧义1:", bmm.process("研究生命起源"))
    print("经典歧义2:", bmm.process("结合成分子"))
    print("经典歧义3:", bmm.process("乒乓球拍卖完了"))
    print("未登录词:", bmm.process("露米娜唤醒天鹅湖"))
