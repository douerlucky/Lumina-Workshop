#正向匹配
class FMM:
    vocab:list
    max_len:int

    def __init__(self,vocab:list):
        self.vocab = vocab
        self.max_len = 0
        for vo in vocab:
            if self.max_len < len(vo):
                self.max_len = len(vo)

    def process(self,sentence:str) -> list[str]:
        cur_index:int = 0
        all_index:int = len(sentence)
        res:list = []
        while cur_index < all_index:
            cur_len:int = self.max_len
            matched:bool = False
            while cur_len >= 1:
                if cur_len + cur_index <= all_index and sentence[cur_index:cur_index+cur_len] in self.vocab:
                    res.append(sentence[cur_index:cur_index+cur_len])
                    matched = True
                    break
                else:
                    cur_len-=1
            if matched:
                cur_index = cur_index + cur_len
            else:
                res.append(sentence[cur_index])
                cur_index+=1

        return res

if __name__ == "__main__":
    fmm = FMM(["月光", "天鹅", "天鹅湖", "唤醒", "研究", "研究生", "生命", "起源"])
    print("正常句:", fmm.process("唤醒天鹅湖"))
    print("歧义句:", fmm.process("研究生命起源"))
    print("未登录词:", fmm.process("露米娜唤醒天鹅湖"))