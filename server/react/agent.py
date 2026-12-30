"""原生 Tool-Calling 版手搓 ReAct 智能体核心循环（think / act / observe / run）。"""

from __future__ import annotations

import json
from typing import Any

import llm_client
from llm_client import LLMError
from react.message import Message
from react.response import Action, AgentResponse
from react.tool import Tool


class ReActAgent:
    """同时支持单步决策（游戏服务端）与多轮闭环（本地执行器）的 ReAct 智能体。"""

    messages: list[Message]
    tools: dict[str, Tool]
    max_steps: int
    timeout: float
    max_tokens: int

    def __init__(
        self,
        system_prompt: str,
        tools: list[Tool],
        max_steps: int = 18,
        timeout: float = 14.0,
        max_tokens: int = 160,
    ) -> None:
        self.messages = [Message(role="system", content=system_prompt)]
        self.tools = {}
        self.max_steps = max_steps
        self.timeout = timeout
        self.max_tokens = max_tokens
        self._register_tools(tools)

    def _register_tools(self, tools: list[Tool]) -> None:
        for tool in tools:
            self.tools[tool.name] = tool

    def add_user_message(self, content: str) -> None:
        self.messages.append(Message(role="user", content=content))

    def tool_schemas(self) -> list[dict[str, Any]]:
        """导出全部已注册工具的原生 OpenAI JSON Schema 列表。"""
        return [tool.to_openai_schema() for tool in self.tools.values()]

    def payload_messages(self) -> list[dict[str, Any]]:
        """将内部 Message 对象序列转换为原生 API 字典列表。"""
        return [msg.to_dict() for msg in self.messages]

    def record_tool_turn(self, call_id: str, action: Action, result: dict[str, Any]) -> None:
        """按原生协议成对写入：assistant(tool_calls) + tool(tool_call_id, Observation)。"""
        serialized_result: str = json.dumps(result, ensure_ascii=False)
        if len(serialized_result) > 2000:
            raise ValueError("Feedback too large")
        self.messages.append(
            Message(
                role="assistant",
                content="",
                tool_calls=[
                    {
                        "id": call_id,
                        "type": "function",
                        "function": {
                            "name": action.name,
                            "arguments": json.dumps(action.arguments, ensure_ascii=False),
                        },
                    }
                ],
            )
        )
        self.observe(call_id, serialized_result)

    def observe(self, call_id: str, serialized_result: str) -> None:
        """观察阶段：以 role='tool' + 匹配 call_id 把工具执行结果写回上下文。"""
        self.messages.append(
            Message(
                role="tool",
                tool_call_id=call_id,
                content=serialized_result,
            )
        )

    def observe_history(self, history: list[dict[str, Any]]) -> None:
        """从客户端发来的多轮历史记录还原 ReAct 对话上下文。"""
        for index, step in enumerate(history):
            if not isinstance(step, dict):
                raise ValueError("Bad step")
            tool_name: Any = step.get("tool")
            args: Any = step.get("args")
            result: Any = step.get("result")
            if not isinstance(tool_name, str) or tool_name not in self.tools:
                raise ValueError("Bad tool call")
            if not self.tools[tool_name].validate_args(args) or not isinstance(result, dict):
                raise ValueError("Bad tool call")
            try:
                json.dumps(result, ensure_ascii=False)
            except (TypeError, ValueError) as exc:
                raise ValueError("Feedback not serializable") from exc
            call_id: str = f"call_festival_{index}"
            self.record_tool_turn(call_id, Action(name=tool_name, arguments=args, call_id=call_id), result)

    def parse_tool_message(self, message: dict[str, Any]) -> AgentResponse:
        """从原生 API 返回的 message.tool_calls 解析出首个合法 Action。"""
        calls: Any = message.get("tool_calls") or []
        if isinstance(calls, dict):
            calls = [calls]
        if not isinstance(calls, list):
            calls = []

        thought: str = str(message.get("content") or "")
        malformed_args: Exception | None = None
        for idx, call in enumerate(calls):
            if not isinstance(call, dict):
                continue
            function: Any = call.get("function")
            if not isinstance(function, dict):
                continue
            tool_name: Any = function.get("name")
            raw_args: Any = function.get("arguments", "{}")
            if isinstance(raw_args, dict):
                args: Any = raw_args
            elif isinstance(raw_args, str):
                try:
                    args = json.loads(raw_args)
                except ValueError as exc:
                    malformed_args = exc
                    continue
            else:
                continue

            if isinstance(tool_name, str) and tool_name in self.tools and self.tools[tool_name].validate_args(args):
                call_id: str = str(call.get("id") or f"call_step_{idx}")
                return AgentResponse(
                    is_final=False,
                    thought=thought,
                    action=Action(name=tool_name, arguments=args, call_id=call_id),
                )

        if malformed_args is not None:
            raise LLMError("在线灯灵暂时无法选择工具。", reason="invalid_output") from malformed_args
        raise LLMError("在线灯灵没有给出一个有效的工具调用。", reason="invalid_output")

    def think(self) -> AgentResponse:
        """思考与决策阶段：携带原生 tools Schema 调用 LLM，返回下一步 Action。"""
        raw_message: dict[str, Any] = llm_client.call_llm_tools(
            self.payload_messages(),
            self.tool_schemas(),
            timeout=self.timeout,
            max_tokens=self.max_tokens,
        )
        return self.parse_tool_message(raw_message)

    def act(self, action: Action) -> dict[str, Any]:
        """行动阶段（本地闭环模式）：调用绑定在 Tool 上的 Python 函数并返回观测结果。"""
        tool: Tool | None = self.tools.get(action.name)
        if tool is None or tool.function is None:
            raise ValueError(f"工具 {action.name} 未绑定本地执行函数")
        raw_result: Any = tool.function(**action.arguments)
        return raw_result if isinstance(raw_result, dict) else {"result": raw_result}

    def run(self, question: str, stop_tools: tuple[str, ...] = ("ring_bell",)) -> list[dict[str, Any]]:
        """完整多轮 ReAct 闭环：think -> act -> observe，直至触发终止工具或达最大步数。"""
        self.add_user_message(question)
        trace: list[dict[str, Any]] = []
        for step_index in range(self.max_steps):
            decision: AgentResponse = self.think()
            if decision.is_final or decision.action is None:
                break
            action: Action = decision.action
            result: dict[str, Any] = self.act(action)
            call_id: str = action.call_id or f"call_local_{step_index}"
            self.record_tool_turn(call_id, action, result)
            trace.append({"tool": action.name, "args": action.arguments, "result": result})
            if action.name in stop_tools and result.get("ok", True):
                break
        return trace
