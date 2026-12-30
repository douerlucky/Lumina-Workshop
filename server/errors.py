"""统一 API 错误类型（由 ``app.py`` 映射为 JSON 错误信封）。

契约（传输/服务级错误）::

    {"error": "可读中文", "code": "bad_request" | "unavailable" | "internal_error"}

- ``BadRequestError`` -> HTTP 400 + ``bad_request``：请求体/字段/领域校验失败。
- ``UnavailableError`` -> HTTP 503 + ``unavailable``：模型、语义匹配器等依赖暂不可用。
- 其它未捕获异常 -> HTTP 500 + ``internal_error``（``app.py`` 兜底，不泄露内部细节）。

语义结果（排序、模糊、澄清、工具选择、第 5 关 ``unavailable`` 等）仍返回 HTTP 200，
不使用本模块的错误信封。
"""

from __future__ import annotations


class ApiError(Exception):
    """可映射为统一 JSON 错误信封的服务端错误基类。"""

    status: int = 500
    code: str = "internal_error"

    def __init__(self, message: str, *, status: int | None = None, code: str | None = None) -> None:
        super().__init__(message)
        if status is not None:
            self.status = status
        if code is not None:
            self.code = code


class BadRequestError(ApiError):
    """请求/输入/领域校验失败（HTTP 400）。"""

    status = 400
    code = "bad_request"


class UnavailableError(ApiError):
    """模型/匹配器等依赖暂不可用（HTTP 503）。"""

    status = 503
    code = "unavailable"


__all__ = ["ApiError", "BadRequestError", "UnavailableError"]
