"""ReAct 决策输出数据结构：Action（待调用工具）与 AgentResponse（思考决策结果）。"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any


@dataclass
class Action:
    name: str
    arguments: dict[str, Any]
    call_id: str = ""


@dataclass
class AgentResponse:
    is_final: bool
    thought: str = ""
    answer: str | None = None
    action: Action | None = None
