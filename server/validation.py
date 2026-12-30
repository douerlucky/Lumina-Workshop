"""输入校验的共享小工具（配合 ``errors.BadRequestError`` 与 ``settings`` 的上限表）。

各关的领域校验（``first_potion``、``grid``、``mode``、``tool_history`` 等）保留在各自
parser 中；这里只放跨关通用、语义一致的指令校验，保证错误消息与状态码统一。
"""

from __future__ import annotations

import settings
from errors import BadRequestError


def instruction_length_limit(level_id: str) -> int:
    """返回该关的指令长度上限（未登记时回退全局硬上限）。"""
    return settings.INSTRUCTION_MAX_CHARS.get(level_id, settings.GLOBAL_INSTRUCTION_MAX_CHARS)


def require_instruction(level_id: str, instruction: object) -> str:
    """校验指令为非空字符串且不超过该关上限，返回去首尾空白后的文本。

    失败抛 ``BadRequestError``（HTTP 400 + ``bad_request``）。
    """
    if not isinstance(instruction, str) or not instruction.strip():
        raise BadRequestError("请输入灯灵指令。")
    text = instruction.strip()
    limit = instruction_length_limit(level_id)
    if len(text) > limit:
        raise BadRequestError(f"指令过长，最多 {limit} 字。")
    return text


__all__ = ["instruction_length_limit", "require_instruction"]
