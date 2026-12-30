"""第 2 关药水瓶语义匹配：fastembed 向量余弦相似度。

环境变量（均可在 shell 中显式覆盖）：
- ``HF_ENDPOINT``：默认 ``https://huggingface.co``；仅当用户未显式设置时才写入默认值，
  显式设置（例如镜像地址）会被原样尊重。
- ``FASTEMBED_CACHE_DIR``（兼容 fastembed 原生的 ``FASTEMBED_CACHE_PATH``）：
  模型缓存目录；默认 ``server/.cache/fastembed``（持久缓存，不随系统临时目录清理）。
- ``FASTEMBED_MODEL``：可选，默认 ``BAAI/bge-small-zh-v1.5``。
- ``HF_HUB_OFFLINE``：1/true/yes/on 时进入离线模式（huggingface_hub 原生读取）。

以上配置统一由 ``settings.get_hf_config()`` 读取（``server/.env`` 只在 settings 中加载一次），
本模块只在设置默认 ``HF_ENDPOINT`` 前检查其是否已显式存在，import 顺序不再影响配置来源。

fastembed 只在 ``PotionMatcher`` 首次实例化时导入并加载/下载模型，因此
``import embedding`` / ``import app`` 不会触发模型加载；加载失败由调用方
（``alchemy_table.parser``）转成可读错误，不会拖垮其它关卡。
"""

from __future__ import annotations

import math
import os
from pathlib import Path

import settings

DEFAULT_MODEL_NAME = settings.DEFAULT_FASTEMBED_MODEL
MODEL_NAME: str = settings.get_hf_config().model
DEFAULT_HF_ENDPOINT = settings.DEFAULT_HF_ENDPOINT

# embedding.py -> alchemy_table -> stages -> server
SERVER_DIR = Path(__file__).resolve().parents[2]
DEFAULT_CACHE_DIR = settings.DEFAULT_FASTEMBED_CACHE_DIR

# 四瓶药水的「生僻古字标签 + 语义特征档案」及扇火动作
POTION_PROFILES: dict[str, str] = {
    "cold": "冱冽，菱形蓝色的冰水、冷液、冰凉寒冷霜雪、降温用的蓝瓶子",
    "heat": "熛熇，圆腹红色的火液、热液、滚烫炙热烈焰、升温用的红瓶子",
    "shadow": "黮翳，细长紫色的影尘、暗影粉末、幽暗神秘黑夜星尘、紫瓶子",
    "honey": "醴饧，金黄色的蜜糖、蜂蜜、香甜黏稠、琥珀黄色甜味圆罐子",
    "stoke": "扇风扇火、加大炉火、吹风助燃给坩埚加热",
}

RARE_NAMES: dict[str, str] = {
    "冱冽": "cold",
    "熛熇": "heat",
    "黮翳": "shadow",
    "醴饧": "honey",
}


def configure_environment() -> dict[str, str]:
    """在导入 fastembed / huggingface_hub 前解析 HF_ENDPOINT 与模型缓存目录。

    huggingface_hub 在 import 时读取 HF_ENDPOINT，因此必须在导入 fastembed 之前调用。
    配置来自 ``settings.get_hf_config()``；只有未显式设置 ``HF_ENDPOINT`` 时才写入默认值。
    """
    hf_config = settings.get_hf_config()
    endpoint = hf_config.endpoint
    if not os.getenv("HF_ENDPOINT", "").strip():
        os.environ["HF_ENDPOINT"] = endpoint
    return {"hf_endpoint": endpoint, "cache_dir": hf_config.cache_dir}


def resolve_cache_dir() -> str:
    """返回当前生效的模型缓存目录（供测试与诊断）。"""
    return configure_environment()["cache_dir"]


def _prepare_huggingface_cache() -> None:
    """规避 Windows 下 huggingface_hub 符号链接探测不稳定导致的首次下载失败。

    Windows 非管理员/未开开发者模式时，huggingface_hub 偶尔会误判支持符号链接，
    随后创建链接抛 WinError 1314 并触发整轮重试。这里在 Windows 上强制走
    ``_create_symlink`` 自带的“移动/复制”回退（不会额外复制大模型文件），并静默警告。
    仅在 huggingface_hub 提供该函数时生效，其它平台保持原样。
    """
    if os.name != "nt":
        return
    os.environ.setdefault("HF_HUB_DISABLE_SYMLINKS_WARNING", "1")
    try:
        from huggingface_hub import file_download
    except Exception:
        return
    if callable(getattr(file_download, "are_symlinks_supported", None)):
        file_download.are_symlinks_supported = lambda cache_dir=None: False


def cosine_similarity(vec_a: list[float], vec_b: list[float]) -> float:
    if len(vec_a) != len(vec_b):
        raise ValueError(f"向量维度不一致: {len(vec_a)} vs {len(vec_b)}")

    a_square_sum: float = 0.0
    b_square_sum: float = 0.0
    dot: float = 0.0

    for i in range(len(vec_a)):
        ai: float = vec_a[i]
        bi: float = vec_b[i]
        a_square_sum += ai * ai
        b_square_sum += bi * bi
        dot += ai * bi

    norm_a: float = math.sqrt(a_square_sum)
    norm_b: float = math.sqrt(b_square_sum)
    if norm_a == 0.0 or norm_b == 0.0:
        return 0.0
    return dot / (norm_a * norm_b)


class PotionMatcher:
    model: object
    potion_vectors: dict[str, list[float]]

    def __init__(
        self,
        profiles: dict[str, str],
        model_name: str | None = None,
        cache_dir: str | None = None,
    ):
        env = configure_environment()
        resolved_cache_dir = cache_dir or env["cache_dir"]
        # fastembed 会创建缺失的缓存目录。应用包是只读资源，损坏时不能写回或下载。
        if settings.BUNDLED and not Path(resolved_cache_dir).is_dir():
            raise FileNotFoundError("未找到随游戏提供的语义模型目录。")

        # 延迟导入：避免 import app 时加载 onnxruntime，也确保上面设置的 HF_ENDPOINT 生效。
        _prepare_huggingface_cache()
        from fastembed import TextEmbedding

        self.model = TextEmbedding(
            model_name=model_name or settings.get_hf_config().model,
            cache_dir=resolved_cache_dir,
        )
        self.potion_vectors = {}
        for pid, desc in profiles.items():
            self.potion_vectors[pid] = self.embed(desc)

    def embed(self, text: str) -> list[float]:
        vecs: list = list(self.model.embed([text]))
        return vecs[0].tolist()

    def _get_score(self, item: tuple[str, float]) -> float:
        return item[1]

    def match(self, query: str) -> dict:
        q_vec: list[float] = self.embed(query)
        scores: dict[str, float] = {}
        for pid, p_vec in self.potion_vectors.items():
            scores[pid] = round(cosine_similarity(q_vec, p_vec), 3)

        # 古字精确命中优先选瓶，仍保留模型的真实余弦供面板展示。
        for rare_word, pid in RARE_NAMES.items():
            if rare_word in query:
                return {
                    "best_id": pid,
                    "ambiguous": False,
                    "rare_hit": rare_word,
                    "scores": scores,
                }

        ranked: list[tuple[str, float]] = sorted(scores.items(), key=self._get_score, reverse=True)

        best_pid: str = ranked[0][0]      # 第1名的药水名
        top1_score: float = ranked[0][1]  # 第1名的分数
        top2_score: float = ranked[1][1]  # 第2名的分数

        is_ambiguous: bool = top1_score < 0.5 or (top1_score - top2_score) < 0.05

        return {
            "best_id": None if is_ambiguous else best_pid,
            "ambiguous": is_ambiguous,
            "scores": scores,
        }


if __name__ == "__main__":
    matcher: PotionMatcher = PotionMatcher(POTION_PROFILES)
    tests: list[str] = [
        "拿那瓶冰凉凉像雪一样的蓝瓶子",
        "给我一瓶滚烫的烈焰红液",
        "拿一瓶药水",
        "香甜金黄色的东西",
    ]
    for q in tests:
        print(q, "->", matcher.match(q))
