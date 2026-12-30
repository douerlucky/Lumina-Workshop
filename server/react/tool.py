"""魔导工具定义：封装工具描述、JSON Schema 导出与参数强校验。"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Callable


@dataclass
class Tool:
    """支持原生 OpenAI / DeepSeek Function Calling 的工具定义。"""

    name: str
    description: str
    parameters: dict[str, dict[str, Any]] = field(default_factory=dict)
    function: Callable[..., Any] | None = None

    def to_openai_schema(self) -> dict[str, Any]:
        """转换为 Chat Completions API 原生 tools 参数的 JSON Schema。"""
        return {
            "type": "function",
            "function": {
                "name": self.name,
                "description": self.description,
                "parameters": {
                    "type": "object",
                    "properties": self.parameters,
                    "required": list(self.parameters),
                    "additionalProperties": False,
                },
            },
        }

    def validate_args(self, args: Any) -> bool:
        """严格校验模型输出的参数名、类型、长度与枚举值。"""
        if not isinstance(args, dict) or args.keys() != self.parameters.keys():
            return False
        return all(
            isinstance(value, str)
            and len(value) <= 24
            and ("enum" not in self.parameters[key] or value in self.parameters[key]["enum"])
            for key, value in args.items()
        )
