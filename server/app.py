"""Lumina's Workshop 后端入口：路由、通用输入校验与统一错误契约。

错误契约（传输/服务级错误；语义结果仍 200）
--------------------------------------------
所有错误都返回 JSON，不再返回 Flask 默认 HTML::

    {"error": "可读中文", "code": "bad_request" | "unavailable" | "internal_error"}

- 400 ``bad_request``：请求/输入/领域校验失败（由 ``errors.BadRequestError`` 抛出）。
- 503 ``unavailable``：模型/匹配器暂不可用（``errors.UnavailableError`` 或 ``llm_client.LLMError``）。
- 500 ``internal_error``：未捕获异常（记录日志，不把内部细节/密钥返回给客户端）。
- 404/405/413 等 HTTP 异常也返回 JSON，保留原 HTTP 状态码并标记 ``bad_request``。

通用校验（边缘）：JSON body 必须是 object、``level_id`` 必须已知、``instruction`` 必须是非空
字符串且不超过 ``settings.GLOBAL_INSTRUCTION_MAX_CHARS``（1000 字）；各关的指令上限与领域
校验（``mode`` / ``first_potion`` / ``grid`` / ``tool_history`` / ``blind`` 等）在各自 parser
内完成，非法时同样抛 ``BadRequestError``。
"""

from __future__ import annotations

from flask import Flask, jsonify, request
from flask.json.provider import DefaultJSONProvider
from werkzeug.exceptions import HTTPException

import settings
from errors import ApiError, BadRequestError
from llm_client import LLMError
from stages.alchemy_table import parser as alchemy_table
from stages.context_archive import parser as context_archive
from stages.flower_garden import parser as flower_garden
from stages.ruin import parser as ruin
from stages.starlight_festival import parser as starlight_festival
from stages.swan_lake import parser as swan_lake

# ========== 1. 初始化 Flask 与关卡表 ==========
app = Flask(__name__)
# Flask 3 的 app.json 类型是 JSONProvider；只在默认 provider 上关闭 ASCII 转义（中文原样输出）。
_json_provider = app.json
if isinstance(_json_provider, DefaultJSONProvider):
    _json_provider.ensure_ascii = False

STAGES = {
    "ruin": ruin.handle,
    "flower_garden": flower_garden.handle,
    "context_archive": context_archive.handle,
    "starlight_festival": starlight_festival.handle,
    "swan_lake": swan_lake.handle,
    "alchemy_table": alchemy_table.handle,
}

_HTTP_ERROR_MESSAGES = {
    400: "请求格式有误。",
    404: "接口不存在。",
    405: "请求方法不被支持。",
    413: "请求体过大。",
    415: "不支持的 Content-Type。",
}
INTERNAL_ERROR_MESSAGE = "服务器内部错误，请稍后重试。"


def _error_response(message: str, code: str, status: int):
    """构造统一错误信封响应。"""
    body = {"error": message, "code": code}
    return jsonify(body), status


# ========== 2. 接口路由 ==========
@app.get("/health")
def health():
    return jsonify({"ok": True})


@app.post("/api/parse")
def parse():
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        raise BadRequestError("请求需要 JSON 对象。")

    level_id = data.get("level_id", "ruin")
    if not isinstance(level_id, str) or level_id not in STAGES:
        raise BadRequestError("未知关卡。")

    instruction = data.get("instruction", "")
    if not isinstance(instruction, str) or not instruction.strip():
        raise BadRequestError("请输入灯灵指令。")
    if len(instruction) > settings.GLOBAL_INSTRUCTION_MAX_CHARS:
        raise BadRequestError(f"指令过长，最多 {settings.GLOBAL_INSTRUCTION_MAX_CHARS} 字。")

    # 各关领域校验在 handler 内完成，失败抛 BadRequestError；模型故障抛 LLMError/ApiError。
    return jsonify(STAGES[level_id](instruction, data))


# ========== 3. 统一错误处理（全部返回 JSON） ==========
@app.errorhandler(ApiError)
def handle_api_error(error: ApiError):
    """请求校验失败（400）/ 依赖不可用（503）等已知服务端错误。"""
    status = int(error.status)
    message = str(error) or ("服务暂时不可用，请稍后重试。" if status >= 500 else "请求有误。")
    if status >= 500:
        app.logger.warning("服务暂不可用（%s）：%s", error.code, message)
    else:
        app.logger.info("请求被拒绝（%s）：%s", error.code, message)
    return _error_response(message, error.code, status)


@app.errorhandler(LLMError)
def handle_llm_error(error: LLMError):
    """第 3/4/6 关在线灯灵故障：统一 503 JSON，客户端可回退离线规则。"""
    app.logger.warning(
        "在线灯灵调用失败（%s）：%s",
        getattr(error, "reason", "error"),
        error,
    )
    return _error_response(str(error) or "在线灯灵暂时不可用。", "unavailable", 503)


@app.errorhandler(HTTPException)
def handle_http_exception(error: HTTPException):
    """404/405/413 等路由/HTTP 异常：返回 JSON 而不是 HTML。"""
    status = int(error.code or 500)
    if status >= 500:
        app.logger.error("HTTP %s：%s", status, error.description)
        return _error_response(INTERNAL_ERROR_MESSAGE, "internal_error", status)
    message = _HTTP_ERROR_MESSAGES.get(status, "请求有误。")
    return _error_response(message, "bad_request", status)


@app.errorhandler(Exception)
def handle_unexpected_error(error: Exception):
    """未知异常兜底：记录完整堆栈，只向客户端返回通用的 500 JSON。"""
    app.logger.exception("未处理的服务器异常：%s", type(error).__name__)
    return _error_response(INTERNAL_ERROR_MESSAGE, "internal_error", 500)


# ========== 4. 启动服务 ==========
if __name__ == "__main__":
    app.run(host="127.0.0.1", port=settings.get_port())
