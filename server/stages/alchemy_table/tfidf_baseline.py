"""第 2 关传统字面基线：纯 Python 字符 N-gram TF-IDF + 余弦相似度。

用于与 BAAI/bge-small-zh-v1.5 稠密语义向量做对照实验（对应课程 Lec 8）：
展示传统稀疏字面统计（One-hot / TF-IDF）在面对无字面重叠的同义描述或生僻古字时
存在明显的“词汇鸿沟（Vocabulary Gap）”，而稠密语义向量能跨词面泛化。
"""

from __future__ import annotations

import math


def _char_ngrams(text: str) -> list[str]:
    """抽取中文字符 1-gram 与 2-gram（忽略标点与空白）。"""
    cleaned: str = "".join(ch for ch in text if "\u4e00" <= ch <= "\u9fff" or ch.isalnum())
    grams: list[str] = list(cleaned)
    for i in range(len(cleaned) - 1):
        grams.append(cleaned[i : i + 2])
    return grams


class TfidfMatcher:
    """基于字符 1/2-gram TF-IDF 与余弦相似度的稀疏字面匹配基线。"""

    profiles: dict[str, str]
    idf: dict[str, float]
    doc_vectors: dict[str, dict[str, float]]

    def __init__(self, profiles: dict[str, str]) -> None:
        self.profiles = dict(profiles)
        self.idf = {}
        self.doc_vectors = {}
        self._fit()

    def _fit(self) -> None:
        """统计每篇文档的 df，计算平滑 IDF，并向量化所有档案文档。"""
        n_docs: int = len(self.profiles)      # 文档总数 N（本关共 5 份药水/动作档案）
        df: dict[str, int] = {}               # df[term] = 包含该词项的文档篇数
        tokenized: dict[str, list[str]] = {}  # 缓存每篇文档切出的 1-gram/2-gram 列表

        # 1. 遍历所有药水档案，统计文档频率 DF
        for doc_id, text in self.profiles.items():
            grams: list[str] = _char_ngrams(text)
            tokenized[doc_id] = grams
            # 用 set(grams) 去重：同一个词在单篇文档里出现再多次，DF 也只计 1 次
            for term in set(grams):
                df[term] = df.get(term, 0) + 1

        # 2. 计算平滑 IDF = ln((N + 1) / (df + 1)) + 1（越稀有的词区分度越高，权重越大）
        for term, freq in df.items():
            self.idf[term] = math.log((n_docs + 1.0) / (freq + 1.0)) + 1.0

        # 3. 预先把每篇档案编码成稀疏 TF-IDF 向量，查询时直接算余弦即可
        for doc_id, grams in tokenized.items():
            self.doc_vectors[doc_id] = self._vectorize(grams)

    def _vectorize(self, grams: list[str]) -> dict[str, float]:
        """把词列表转成稀疏 TF-IDF 字典：{term: tf * idf}。"""
        if not grams:
            return {}
        tf: dict[str, int] = {}
        vec: dict[str, float] = {}
        # 1. 统计当前输入中每个词项的出现次数
        for gram in grams:
            tf[gram] = tf.get(gram, 0) + 1
        # 2. TF = 出现次数 / 总词数；乘以 IDF 得到稀疏权重（词表外词项直接忽略）
        total: float = float(len(grams))
        for term, cnt in tf.items():
            if term in self.idf:
                vec[term] = (cnt / total) * self.idf[term]
        return vec

    @staticmethod
    def _sparse_cosine(vec_a: dict[str, float], vec_b: dict[str, float]) -> float:
        """计算两个稀疏字典向量的余弦相似度：dot(a, b) / (||a|| * ||b||)。"""
        if not vec_a or not vec_b:
            return 0.0
        # 1. 稀疏点积：只累加两个向量共同拥有的非零维度
        dot: float = 0.0
        for k, v in vec_a.items():
            if k in vec_b:
                dot += v * vec_b[k]
        # 2. 计算两个向量的 L2 模长，零向量直接返回 0.0 避免除零
        norm_a: float = math.sqrt(sum(v * v for v in vec_a.values()))
        norm_b: float = math.sqrt(sum(v * v for v in vec_b.values()))
        if norm_a == 0.0 or norm_b == 0.0:
            return 0.0
        return dot / (norm_a * norm_b)

    def match(self, query: str, min_score: float = 0.08, min_margin: float = 0.03) -> dict:
        q_vec: dict[str, float] = self._vectorize(_char_ngrams(query))
        scores: dict[str, float] = {
            doc_id: round(self._sparse_cosine(q_vec, d_vec), 3)
            for doc_id, d_vec in self.doc_vectors.items()
        }
        ranked: list[tuple[str, float]] = sorted(scores.items(), key=lambda kv: kv[1], reverse=True)
        best_id: str = ranked[0][0]
        best_score: float = ranked[0][1]
        second_score: float = ranked[1][1] if len(ranked) > 1 else 0.0
        ambiguous: bool = best_score < min_score or (best_score - second_score) < min_margin
        return {
            "best_id": best_id,
            "best_score": best_score,
            "ambiguous": ambiguous,
            "scores": scores,
        }


if __name__ == "__main__":
    import sys
    from pathlib import Path

    server_dir: Path = Path(__file__).resolve().parents[2]
    if str(server_dir) not in sys.path:
        sys.path.insert(0, str(server_dir))
    from stages.alchemy_table.embedding import POTION_PROFILES

    bm: TfidfMatcher = TfidfMatcher(POTION_PROFILES)
    for q in ["拿冰凉的蓝瓶子", "像岩浆般发烫灼手的赤晶", "深邃漆黑如午夜迷雾的细沙", "拿金黄色的蜜糖"]:
        print(q, "->", bm.match(q))
