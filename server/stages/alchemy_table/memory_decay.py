import re

# 「再」后既可以跟动词，也可以直接跟药的特征。保留「把炉火再扇大一点」这样的句内修饰。
NEXT_STEP = (
    r"拿|加(?!大一?点)|倒|取|放|补|滴|扇火|扇风|把|给|用|要|选|来(?!一[次遍])"
    r"|[蓝红紫黄金冷热寒冰凉烫甜蜜糖]|冱冽|熛熇|黮翳|醴饧|最初|第一|首剂"
)
STEP_BREAK = re.compile(
    rf"[，,、]+|然后|接着|接下来|随后|最后|再(?={NEXT_STEP})|(?<=[冷热寒冰凉烫蓝红紫黄的色瓶液])后(?={NEXT_STEP})"
    r"|(?<=[的色瓶罐液药糖蜜水子])(?=不对|说错了|换成|改成)"
    r"|(?:(?<=[水液瓶罐糖蜜粉尘的])|(?<=[瓶罐]子))\s*(?:和|跟|还有|以及)"
    r"|(?:(?<=[蓝红紫黄])|(?<=[蓝红紫黄]色))\s*(?:和|跟)\s*(?=[蓝红紫黄])"
    r"|(?<=一[冷热寒冰凉烫蓝红紫黄])(?=一[冷热寒冰凉烫蓝红紫黄])"
    r"|(?<=[冷热寒冰凉烫蓝红紫黄])(?=[冷热寒冰凉烫蓝红紫黄]各)"
)
COURTESY = re.compile(r"(?:小?灯灵|请问|麻烦你?了?|拜托你?了?|谢谢你?|多谢|好的|嗯+|呃+)[呀啊啦哦哈~～]*")


class MemoryDecay:
    gamma: float = 0.55      # 每隔一步的记忆衰减率
    threshold: float = 0.25  # 遗忘阈值

    def __init__(self, gamma: float = 0.55, threshold: float = 0.25):
        self.gamma = gamma
        self.threshold = threshold

    def split_sentences(self, text: str) -> list[list[str]]:
        """句号、分号与换行开启新的短句，逗号和动作连接词只分步。"""
        sentences: list[list[str]] = []
        for sentence in re.split(r"[。！？.!?；;\r\n]+", text):
            parts = STEP_BREAK.split(sentence)
            clauses = [part.strip().removeprefix("再").strip() for part in parts]
            clauses = [clause for clause in clauses if clause and not COURTESY.fullmatch(clause)]
            if clauses:
                sentences.append(clauses)
        return sentences

    def split_clauses(self, sentence: str) -> list[str]:
        return [clause for group in self.split_sentences(sentence) for clause in group]

    def weight(self, distance: int) -> float:
        return round(self.gamma ** distance, 3)

    def compute_weights(self, n: int) -> list[float]:
        """
        计算每个子句相对于句末的剩余记忆权重，模拟 RNN 隐状态指数衰减。
        """
        return [self.weight(n - 1 - i) for i in range(n)]


if __name__ == "__main__":
    md: MemoryDecay = MemoryDecay()
    s: str = "先拿冰凉的蓝瓶子，然后加金黄蜜糖，接着把炉火再扇大一点，最后再拿最初那瓶"
    cs: list[str] = md.split_clauses(s)
    print("拆分子句:", cs)
    print("记忆权重:", md.compute_weights(len(cs)))
