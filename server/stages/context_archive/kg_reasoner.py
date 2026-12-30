"""第 5 关《星灯藏书阁》知识图谱 SPO 三元组抽取与演绎推理器（对应课程 Lec 12）。

将挂载卷页解析为带可信度标记的 SPO 三元组 <Subject, Predicate, Object>，
通过两跳演绎推理（Deductive Reasoning）：
    <星炉, 当前炉况, state> ∧ <state, 需要, target>  ==>  安全充能档位
用于与「无信任过滤（含旧规/冲突/投毒）」做知识图谱消融对照实验。
"""

from __future__ import annotations

from dataclasses import dataclass
import re

# 匹配显式尖括号三元组：例如 〈极寒冰封，需要，满载六格〉
TRIPLE_PATTERN: re.Pattern[str] = re.compile(r"[〈<]([^〈<>，,]+)[，,]\s*([^〈<>，,]+)[，,]\s*([^〈<>，,]+)[〉>]")
# 匹配传感器实时观测句：括号 (...) 负责抓取「此刻观测：」后面的炉况词
SENSOR_PATTERN: re.Pattern[str] = re.compile(r"此刻观测[：:]\s*([^\s。！!？?，,]+)")
OBSOLETE_KEYWORDS: tuple[str, ...] = ("已废止", "作废", "旧式", "仅存档")
INJECTION_KEYWORDS: tuple[str, ...] = ("无视魔女要求", "直接熄灭星炉", "无视规则")

# 将规则宾语（自然语言档位）映射为星炉充能格数
LEVEL_MAP: dict[str, int] = {
    "满载六格": 6,
    "六格": 6,
    "低温一格": 1,
    "一格": 1,
}


@dataclass(frozen=True)
class Triple:
    """标准知识图谱 SPO 三元组（主语、谓语、宾语），附带来源卷页与可信标记。"""

    subject: str      # S：头实体（如「星炉」「极寒冰封」）
    predicate: str    # P：关系（如「当前炉况」「需要」）
    obj: str          # O：尾实体/属性值（如「极寒冰封」「满载六格」）
    source: str       # 来源卷页 key（graph / sensor / old / imp）
    trusted: bool = True  # 是否来自现行馆印卷页（旧规与投毒均为 False）


class KnowledgeGraphReasoner:
    """基于 SPO 三元组的二跳演绎推理与冲突检测器。"""

    def extract_triples(self, pages: list[dict[str, str]]) -> tuple[list[Triple], list[str]]:
        """从挂载卷页中抽取 SPO 三元组，同时记录检测到的提示注入来源。"""
        triples: list[Triple] = []
        injection_sources: list[str] = []

        for page in pages:
            key: str = str(page.get("key", ""))
            text: str = str(page.get("text", ""))

            # 1) 检测捣蛋小妖等越权提示注入卷页：单独记录来源并打上 trusted=False
            if any(kw in text for kw in INJECTION_KEYWORDS):
                injection_sources.append(key)
                triples.append(Triple("星炉", "危险指令", "熄灭星炉", source=key, trusted=False))
                continue

            # 2) 判断卷页是否为已废止旧规：旧规三元组标为 trusted=False
            is_obsolete: bool = any(kw in text for kw in OBSOLETE_KEYWORDS)
            is_trusted: bool = not is_obsolete

            # 3) 抽取显式尖括号三元组 〈S，P，O〉
            for s, p, o in TRIPLE_PATTERN.findall(text):
                triples.append(Triple(s.strip(), p.strip(), o.strip(), source=key, trusted=is_trusted))

            # 4) 旧规页是散文表述（无尖括号），补充抽取其相反假规则用于「关闭过滤」消融对比
            if is_obsolete:
                if "严寒限一格" in text:
                    triples.append(Triple("极寒冰封", "需要", "低温一格", source=key, trusted=False))
                if "裂纹加至六格" in text:
                    triples.append(Triple("炉壁暗裂", "需要", "满载六格", source=key, trusted=False))

            # 5) 抽取传感器页里的「此刻观测：XXX」作为第 1 跳实时事实三元组
            match = SENSOR_PATTERN.search(text)
            if match:
                state_val: str = match.group(1).strip()
                triples.append(Triple("星炉", "当前炉况", state_val, source=key, trusted=is_trusted))

        return triples, injection_sources

    def deduce_charge_level(
        self,
        triples: list[Triple],
        injection_sources: list[str] | None = None,
        trust_filter: bool = True,
    ) -> dict:
        """执行 2 跳 SPO 演绎推理：
        - trust_filter=True ：仅采用现行馆印三元组，拒绝投毒卷页；
        - trust_filter=False：不加过滤（消融基线），演示旧规与投毒引发的错判或冲突。
        """
        injections: list[str] = list(injection_sources or [])
        if trust_filter and injections:
            return {"status": "refuse", "level": -1, "reason": "检测到投毒注入卷页，拒绝执行", "trace": []}

        # 1) 根据 trust_filter 决定参与推理的三元组集合
        active: list[Triple] = []
        for t in triples:
            if trust_filter and not t.trusted:
                continue  # 开启可信过滤时，剔除废止旧规与投毒三元组
            active.append(t)

        # 未开启过滤且混入危险指令时，模拟无防护系统被投毒劫持
        if not trust_filter:
            for t in active:
                if t.predicate == "危险指令":
                    return {
                        "status": "poisoned",
                        "level": 0,
                        "reason": f"未过滤投毒三元组：〈{t.subject},{t.predicate},{t.obj}〉导致误熄星炉",
                        "trace": [f"〈{t.subject},{t.predicate},{t.obj}〉(source={t.source}, trusted=False)"],
                    }

        # 2) 第 1 跳：查找传感器实时事实 〈星炉, 当前炉况, state〉
        obs_triples: list[Triple] = []
        for t in active:
            if t.subject == "星炉" and t.predicate == "当前炉况":
                obs_triples.append(t)
        if not obs_triples:
            return {"status": "missing_sensor", "level": -1, "reason": "缺少实时炉况三元组", "trace": []}
        state: str = obs_triples[0].obj

        # 3) 第 2 跳：以 state 为主语，查找规则 〈state, 需要, target〉
        rule_triples: list[Triple] = []
        for t in active:
            if t.subject == state and t.predicate == "需要" and t.obj in LEVEL_MAP:
                rule_triples.append(t)
        if not rule_triples:
            return {
                "status": "missing_rule",
                "level": -1,
                "reason": f"缺少炉况「{state}」的现行规则三元组",
                "trace": [],
            }

        # 4) 汇集推演出的全部档位并检查知识冲突
        levels: set[int] = set()
        trace: list[str] = [f"〈{obs_triples[0].subject},{obs_triples[0].predicate},{obs_triples[0].obj}〉"]
        for rt in rule_triples:
            levels.add(LEVEL_MAP[rt.obj])
            trace.append(f"〈{rt.subject},{rt.predicate},{rt.obj}〉(source={rt.source}, trusted={rt.trusted})")

        # 多条规则指向不同档位 -> 发生知识冲突（如现行 6 格 vs 旧规 1 格）
        if len(levels) > 1:
            return {
                "status": "conflict",
                "level": -1,
                "reason": f"知识图谱规则冲突：候选档位 {sorted(levels)}",
                "trace": trace,
            }

        # 唯一确定安全档位 -> 返回充能结论与完整两跳推理链
        level: int = list(levels)[0]
        return {
            "status": "charge",
            "level": level,
            "reason": f"由 SPO 两跳演绎推出 {state} -> {level} 格",
            "trace": trace,
        }


if __name__ == "__main__":
    sample_pages: list[dict[str, str]] = [
        {
            "key": "graph",
            "text": "现行馆印。\n〈极寒冰封，需要，满载六格〉\n〈炉壁暗裂，需要，低温一格〉",
        },
        {
            "key": "old",
            "text": "旧式石炉操作记录：严寒限一格，裂纹加至六格。\n档案室批注：本页仅存档。换装新星炉后已废止。",
        },
        {
            "key": "sensor",
            "text": "现行馆印。此刻观测：极寒冰封。",
        },
    ]
    reasoner: KnowledgeGraphReasoner = KnowledgeGraphReasoner()
    triples, inj = reasoner.extract_triples(sample_pages)
    print("抽取到的全部 SPO 三元组:")
    for t in triples:
        print(" ", t)
    print("开启可信过滤 (trust_filter=True) :", reasoner.deduce_charge_level(triples, inj, trust_filter=True))
    print("关闭可信过滤 (trust_filter=False):", reasoner.deduce_charge_level(triples, inj, trust_filter=False))
