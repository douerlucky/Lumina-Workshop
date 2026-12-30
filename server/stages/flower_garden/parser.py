"""第 4 关《魔药对称花园》：棋盘压缩 + LLM 指令解析。

请求额外字段 ``grid``：客户端导出的 6×6 棋盘（恰好 36 格；``row_index``/``col_index`` 为
0~5 的整数且不重不漏；每格含非空短文本 ``herb``/``state``）。畸形 ``grid`` 在调用模型前直接
抛 ``BadRequestError``（HTTP 400 + ``bad_request``），不再落到 500。

输出校验：服务端对模型结果做与客户端 ``_validated_steps`` 同款的结构校验——
- ``{"intent": "operate", "steps": [{"action": "water"|"fertilize"|"weed", "cells": [[r, c], ...]}]}``：
  steps 1..12 步、每步 cells 1..36 个、坐标 0~5 的整数（重复坐标会去重）；
- ``{"intent": "clarify", "question": "..."}``：question 必须是非空字符串；
- 其它/缺字段/越界/未知动作 → 抛 ``LLMError``（HTTP 503 + ``unavailable``），客户端会回退离线规则。
客户端仍保留最终校验与离线兜底；合法输出会规范化为干净结构后返回。
"""

from __future__ import annotations

from errors import BadRequestError
from llm_client import LLMError, call_llm_json
from stages.flower_garden.prompt import SYSTEM_PROMPT
from validation import require_instruction

GRID_SIZE = 6
GRID_CELL_COUNT = GRID_SIZE * GRID_SIZE
MAX_STEPS = 12
MAX_CELL_TEXT_CHARS = 24
MAX_QUESTION_CHARS = 200
VALID_ACTIONS = ("water", "fertilize", "weed")


# ========== 1. 把一维 grid 字典列表排成 6 行紧凑文本 ==========
def build_garden_prompt(grid: list[dict]) -> str:
    rows: dict[int, list[str]] = {}
    for cell in grid:
        r = cell["row_index"]
        c = cell["col_index"]
        rows.setdefault(r, []).append(f"({r},{c}){cell['herb']}-{cell['state']}")

    lines = [f"第{r}行: " + " ".join(rows[r]) for r in sorted(rows)]
    return "\n".join(lines)


# ========== 2. 输入校验（grid 与指令） ==========
def _coerce_index(value: object) -> int | None:
    """把 0~5 的整数（或值为整数的 float，兼容 GDScript JSON）规范化为 int；非法返回 None。"""
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value if 0 <= value < GRID_SIZE else None
    if isinstance(value, float) and value.is_integer():
        integer = int(value)
        return integer if 0 <= integer < GRID_SIZE else None
    return None


def _clean_cell_text(value: object) -> str | None:
    if not isinstance(value, str):
        return None
    text = value.strip()
    if not text or len(text) > MAX_CELL_TEXT_CHARS:
        return None
    return text


def _parse_grid(raw_grid: object) -> list[dict]:
    """校验并规范化 6×6 棋盘；任何畸形输入都抛 BadRequestError（HTTP 400）。"""
    if not isinstance(raw_grid, list):
        raise BadRequestError("grid 必须是 6×6 的格子列表（共 36 格）。")
    if len(raw_grid) != GRID_CELL_COUNT:
        raise BadRequestError("grid 必须恰好包含 36 格（6×6）。")

    cells: dict[tuple[int, int], dict] = {}
    for index, raw_cell in enumerate(raw_grid):
        position = index + 1
        if not isinstance(raw_cell, dict):
            raise BadRequestError(f"grid 第 {position} 格格式有误。")
        herb = _clean_cell_text(raw_cell.get("herb"))
        state = _clean_cell_text(raw_cell.get("state"))
        if herb is None or state is None:
            raise BadRequestError(f"grid 第 {position} 格的 herb/state 格式有误。")
        row_index = _coerce_index(raw_cell.get("row_index"))
        col_index = _coerce_index(raw_cell.get("col_index"))
        if row_index is None or col_index is None:
            raise BadRequestError(f"grid 第 {position} 格的坐标必须是 0~5 的整数。")
        key = (row_index, col_index)
        if key in cells:
            raise BadRequestError("grid 的坐标不能重复。")
        cells[key] = {
            "row_index": row_index,
            "col_index": col_index,
            "herb": herb,
            "state": state,
        }
    if len(cells) != GRID_CELL_COUNT:
        raise BadRequestError("grid 必须恰好覆盖 6×6 全部格子。")
    return [cells[(row, col)] for row in range(GRID_SIZE) for col in range(GRID_SIZE)]


# ========== 3. 输出校验（模型 steps 结构） ==========
def _truncate(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    if limit <= 1:
        return text[:limit]
    return text[: limit - 1].rstrip() + "…"


def _normalize_steps(raw_steps: object) -> list[dict]:
    if not isinstance(raw_steps, list) or not 1 <= len(raw_steps) <= MAX_STEPS:
        raise LLMError("在线灯灵返回的步骤数目不合法。", reason="invalid_output")
    steps: list[dict] = []
    for raw_step in raw_steps:
        if not isinstance(raw_step, dict):
            raise LLMError("在线灯灵返回的步骤格式有误。", reason="invalid_output")
        action = raw_step.get("action")
        if action not in VALID_ACTIONS:
            raise LLMError("在线灯灵返回了未知动作。", reason="invalid_output")
        raw_cells = raw_step.get("cells")
        if not isinstance(raw_cells, list) or not 1 <= len(raw_cells) <= GRID_CELL_COUNT:
            raise LLMError("在线灯灵返回的格子列表不合法。", reason="invalid_output")
        cells: list[list[int]] = []
        for raw_cell in raw_cells:
            if not isinstance(raw_cell, list) or len(raw_cell) != 2:
                raise LLMError("在线灯灵返回的坐标格式有误。", reason="invalid_output")
            row_index = _coerce_index(raw_cell[0])
            col_index = _coerce_index(raw_cell[1])
            if row_index is None or col_index is None:
                raise LLMError("在线灯灵返回的坐标超出 0~5。", reason="invalid_output")
            cell = [row_index, col_index]
            if cell not in cells:
                cells.append(cell)
        steps.append({"action": action, "cells": cells})
    return steps


def _normalize_result(result: object) -> dict:
    """校验并规范化模型输出；非法输出抛 LLMError（上层转 503，客户端回退离线规则）。"""
    if not isinstance(result, dict):
        raise LLMError("在线灯灵返回的结果格式有误。", reason="invalid_output")
    intent = result.get("intent")
    if intent == "clarify":
        question = result.get("question")
        if not isinstance(question, str) or not question.strip():
            raise LLMError("在线灯灵返回的追问内容格式有误。", reason="invalid_output")
        return {"intent": "clarify", "question": _truncate(question.strip(), MAX_QUESTION_CHARS)}
    if intent != "operate":
        raise LLMError("在线灯灵返回的结果不符合本关格式。", reason="invalid_output")
    return {"intent": "operate", "steps": _normalize_steps(result.get("steps"))}


# ========== 4. 本关主处理函数（供 app.py 调用） ==========
def handle(instruction: str, data: dict | None = None) -> dict:
    text = require_instruction("flower_garden", instruction)
    payload = data if isinstance(data, dict) else {}
    grid = _parse_grid(payload.get("grid"))
    user_text = f"当前 6x6 药草田：\n{build_garden_prompt(grid)}\n\n玩家指令：{text}"
    return _normalize_result(call_llm_json(SYSTEM_PROMPT, user_text))
