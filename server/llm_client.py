"""在线灯灵（OpenAI 兼容 Chat Completions）单一客户端。

配置由 ``settings.py`` 提供。游戏内配置优先，Windows 单文件版不读取下列开发环境变量。
- ``LLM_API_KEY``（或 ``DEEPSEEK_API_KEY``）
- ``LLM_BASE_URL``（或 ``DEEPSEEK_BASE_URL``）
- ``LLM_MODEL``（或 ``DEEPSEEK_MODEL``）
- 可选 ``LLM_TIMEOUT``：全局上限，默认 12s；有效超时 = min(全局, 关卡上限, 14s)。
占位 key（如 ``your-api-key-here``）视为未配置。

统一入口（只有这一条 HTTP / 错误 / 响应解析路径）：
- ``post_chat(messages, tools=..., timeout=..., max_tokens=...)``：发请求并返回 chat completion JSON。
- ``call_llm_json(system_prompt, user_text, *, timeout=..., max_tokens=...)``：要求模型返回 JSON 对象。
- ``call_llm_tools(messages, tools, *, timeout=..., max_tokens=...)``：返回助手消息（含 ``tool_calls``）。

约定：
- **单次尝试，不重试**：超时/网络/HTTP 失败直接抛 ``LLMError``，由上层转成 503 或语义降级。
- ``LLMError`` 带 ``reason``（not_configured / timeout / http_error / network / invalid_response /
  invalid_json / invalid_output）与可选 ``http_status``；错误信息不包含 API 密钥。
- 兼容旧脚本：``API_KEY`` / ``BASE_URL`` / ``MODEL`` / ``DEFAULT_TIMEOUT`` 仍可作为模块属性读取
  （动态取自 ``settings``，只读别名）；测试请 patch ``os.environ`` 或 ``settings.get_llm_config``。
"""

from __future__ import annotations

import json
import re
from typing import Any

import requests

import settings
from settings import LLMConfig

_FENCE_RE = re.compile(r"```(?:json)?\s*(.*?)```", re.DOTALL | re.IGNORECASE)


class LLMError(RuntimeError, ValueError):
    """在线灯灵调用的可预期错误（配置缺失、请求失败、响应异常、模型输出非法）。

    同时继承 ``RuntimeError`` 与 ``ValueError``，兼容旧的异常捕获写法。
    ``str(error)`` 是可读中文原因，不包含密钥；``reason`` / ``http_status`` 供日志与测试判别。
    """

    def __init__(self, message: str, *, reason: str = "error", http_status: int | None = None) -> None:
        super().__init__(message)
        self.reason = reason
        self.http_status = http_status


class LLMNotConfiguredError(LLMError):
    """未配置在线灯灵所需的地址 / 密钥 / 模型（占位 key 也算未配置）。"""

    def __init__(self, message: str = "未配置在线灯灵，请在游戏设置中填写接口地址、模型名和 API Key。") -> None:
        super().__init__(message, reason="not_configured")


# 兼容旧实验/联调脚本读取的模块属性；不缓存 snapshot，始终反映当前配置。
_COMPAT_ATTRS = ("API_KEY", "BASE_URL", "MODEL", "DEFAULT_TIMEOUT")


def __getattr__(name: str) -> Any:
    if name == "API_KEY":
        return settings.get_llm_config().api_key
    if name == "BASE_URL":
        return settings.get_llm_config().base_url
    if name == "MODEL":
        return settings.get_llm_config().model
    if name == "DEFAULT_TIMEOUT":
        return settings.get_llm_timeout()
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")


def __dir__() -> list[str]:
    return sorted(set(globals()) | set(_COMPAT_ATTRS))


def is_configured() -> bool:
    """当前进程是否具备在线灯灵配置（不发起任何网络请求；占位 key 视为未配置）。"""
    return settings.get_llm_config().configured


def _extract_json_object(content: object) -> dict:
    """从模型返回内容中提取 JSON 对象（容忍 ```json 围栏与前后少量说明文字）。"""
    if isinstance(content, dict):
        return content
    if not isinstance(content, str):
        raise LLMError("在线灯灵返回的内容不是文本 JSON。", reason="invalid_json")
    text = content.strip()
    if not text:
        raise LLMError("在线灯灵返回了空内容。", reason="invalid_json")

    candidates: list[str] = []
    for match in _FENCE_RE.finditer(text):
        candidate = match.group(1).strip()
        if candidate:
            candidates.append(candidate)
    candidates.append(text)

    # 处理不成对的围栏（例如只有开头 ```json 或结尾 ```）
    stripped = text
    if stripped.lower().startswith("```"):
        stripped = stripped[3:]
        if stripped.lower().startswith("json"):
            stripped = stripped[4:]
        stripped = stripped.strip()
        if stripped.endswith("```"):
            stripped = stripped[:-3].strip()
        if stripped:
            candidates.append(stripped)

    for candidate in candidates:
        try:
            value = json.loads(candidate)
        except (json.JSONDecodeError, ValueError):
            continue
        if isinstance(value, dict):
            return value
        raise LLMError("在线灯灵返回的 JSON 不是对象。", reason="invalid_json")

    # 最后尝试截取第一个 { 到最后一个 }，容忍 JSON 前后夹杂说明文字。
    start, end = text.find("{"), text.rfind("}")
    if 0 <= start < end:
        try:
            value = json.loads(text[start : end + 1])
        except (json.JSONDecodeError, ValueError):
            value = None
        if isinstance(value, dict):
            return value
    raise LLMError("在线灯灵返回的内容无法解析为 JSON 对象。", reason="invalid_json")


# ========== 1. 单一 HTTP 调用路径 ==========
def _post(url: str, **options: Any) -> requests.Response:
    if not settings.WINDOWS_BUNDLE:
        return requests.post(url, **options)
    # Keep the game independent of a developer's proxies, .netrc and CA overrides.
    with requests.Session() as session:
        session.trust_env = False
        return session.post(url, **options)


def post_chat(
    messages: list[dict[str, Any]],
    *,
    tools: list[dict[str, Any]] | None = None,
    timeout: float | None = None,
    max_tokens: int | None = None,
    temperature: float = 0,
    tool_choice: str | dict[str, Any] | None = None,
) -> dict[str, Any]:
    """向在线灯灵发一次 chat completion 请求并返回解析后的响应 JSON。

    - 配置来自 ``settings.get_llm_config()``；未配置（含占位 key）抛 ``LLMNotConfiguredError``。
    - ``timeout`` 是调用方关卡上限（None 表示仅用全局 ``LLM_TIMEOUT``）；有效值由
      ``settings.effective_llm_timeout`` 统一计算并 clamp 到 14s 以下。
    - 只尝试一次，不重试；所有 requests/HTTP/JSON 异常都归一化为 ``LLMError``。
    """
    config: LLMConfig = settings.get_llm_config()
    if not config.configured:
        raise LLMNotConfiguredError()

    effective_timeout = settings.effective_llm_timeout(timeout, global_timeout=config.timeout)
    payload: dict[str, Any] = {
        "model": config.model,
        "temperature": temperature,
        "messages": messages,
    }
    if config.send_thinking:
        payload["thinking"] = {"type": "disabled"}
    if tools is not None:
        payload["tools"] = tools
    if tool_choice is not None:
        payload["tool_choice"] = tool_choice
    if max_tokens is not None:
        payload["max_tokens"] = int(max_tokens)

    try:
        response = _post(
            f"{config.base_url}/chat/completions",
            headers={"Authorization": f"Bearer {config.api_key}"},
            json=payload,
            timeout=effective_timeout,
            allow_redirects=False,
        )
        response.raise_for_status()
    except requests.Timeout as exc:
        raise LLMError(
            f"在线灯灵请求超时（{type(exc).__name__}，{effective_timeout:g}s）。",
            reason="timeout",
        ) from exc
    except requests.HTTPError as exc:
        status = getattr(getattr(exc, "response", None), "status_code", None)
        suffix = f"，HTTP {status}" if status is not None else ""
        raise LLMError(
            f"在线灯灵服务返回错误（{type(exc).__name__}{suffix}）。",
            reason="http_error",
            http_status=status,
        ) from exc
    except requests.RequestException as exc:
        raise LLMError(f"在线灯灵请求失败（{type(exc).__name__}）。", reason="network") from exc

    try:
        data = response.json()
    except ValueError as exc:
        raise LLMError("在线灯灵返回了非 JSON 响应。", reason="invalid_response") from exc
    if not isinstance(data, dict):
        raise LLMError("在线灯灵响应结构异常。", reason="invalid_response")
    return data


def _extract_message(data: dict[str, Any]) -> dict[str, Any]:
    """从 chat completion 响应中取出 ``choices[0].message``。"""
    try:
        message = data["choices"][0]["message"]
    except (KeyError, IndexError, TypeError) as exc:
        raise LLMError(
            "在线灯灵响应结构异常：缺少 choices[0].message。",
            reason="invalid_response",
        ) from exc
    if not isinstance(message, dict):
        raise LLMError(
            "在线灯灵响应结构异常：choices[0].message 不是对象。",
            reason="invalid_response",
        )
    return message


# ========== 2. 要求模型输出 JSON 对象 ==========
def call_llm_json(
    system_prompt: str,
    user_text: str,
    *,
    timeout: float | None = None,
    max_tokens: int | None = None,
) -> dict:
    """请求在线灯灵并返回解析后的 JSON 对象。

    失败时抛出 ``LLMError``（未配置时抛出其子类 ``LLMNotConfiguredError``）。
    """
    data = post_chat(
        [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_text},
        ],
        timeout=timeout,
        max_tokens=max_tokens,
    )
    message = _extract_message(data)
    return _extract_json_object(message.get("content"))


# ========== 3. 工具调用（ReAct 单步） ==========
def call_llm_tools(
    messages: list[dict[str, Any]],
    tools: list[dict[str, Any]],
    *,
    timeout: float | None = None,
    max_tokens: int | None = None,
    tool_choice: str | dict[str, Any] | None = None,
) -> dict[str, Any]:
    """请求在线灯灵并返回助手消息 dict（含 ``content`` / ``tool_calls``）。

    工具协议校验（挑选第一个合法调用、拒绝非法 args 等）留在调用方 parser 中；
    本函数只负责统一的 HTTP / 错误 / 响应结构解析。
    """
    data = post_chat(
        messages,
        tools=tools,
        timeout=timeout,
        max_tokens=max_tokens,
        tool_choice=tool_choice,
    )
    return _extract_message(data)


__all__ = [
    "LLMError",
    "LLMNotConfiguredError",
    "call_llm_json",
    "call_llm_tools",
    "is_configured",
    "post_chat",
]
