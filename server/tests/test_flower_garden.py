"""第 4 关 flower_garden：棋盘压缩、grid 校验、LLM 输出校验与路由（mock LLM，离线）。"""

from __future__ import annotations

import unittest
from unittest.mock import patch

from errors import BadRequestError
from llm_client import LLMError
from stages.flower_garden import parser as flower
from stages.flower_garden.prompt import SYSTEM_PROMPT


def sample_grid():
    """仅用于 build_garden_prompt 单元测试的局部棋盘（不经过 handle 校验）。"""
    return [
        {"row_index": 0, "col_index": 0, "herb": "星蓝花", "state": "枯萎"},
        {"row_index": 0, "col_index": 1, "herb": "杂草", "state": "野生"},
        {"row_index": 2, "col_index": 3, "herb": "月光铃兰", "state": "含苞"},
    ]


def full_grid(herb="星蓝花", state="枯萎"):
    """客户端 _export_grid() 同款的完整 6×6 棋盘（36 格，row-major）。"""
    return [
        {"row_index": row, "col_index": col, "herb": herb, "state": state}
        for row in range(6)
        for col in range(6)
    ]


def operate_result(steps=None):
    return {
        "intent": "operate",
        "steps": steps if steps is not None else [{"action": "water", "cells": [[0, 0], [0, 1]]}],
    }


class BuildGardenPromptTests(unittest.TestCase):
    def test_compacts_rows_in_order(self):
        text = flower.build_garden_prompt(sample_grid())
        self.assertEqual(
            text,
            "第0行: (0,0)星蓝花-枯萎 (0,1)杂草-野生\n第2行: (2,3)月光铃兰-含苞",
        )

    def test_empty_grid(self):
        self.assertEqual(flower.build_garden_prompt([]), "")

    def test_unordered_cells_grouped_by_row(self):
        grid = [
            {"row_index": 1, "col_index": 2, "herb": "A", "state": "s"},
            {"row_index": 0, "col_index": 5, "herb": "B", "state": "s"},
            {"row_index": 1, "col_index": 0, "herb": "C", "state": "s"},
        ]
        self.assertEqual(
            flower.build_garden_prompt(grid),
            "第0行: (0,5)B-s\n第1行: (1,2)A-s (1,0)C-s",
        )

    def test_full_grid_builds_six_rows(self):
        text = flower.build_garden_prompt(full_grid())
        lines = text.splitlines()
        self.assertEqual(len(lines), 6)
        self.assertTrue(lines[0].startswith("第0行: "))
        self.assertTrue(lines[5].startswith("第5行: "))
        self.assertIn("(5,5)星蓝花-枯萎", lines[5])


class GridValidationTests(unittest.TestCase):
    def assert_bad_grid(self, grid, expected_fragment="grid"):
        with patch.object(flower, "call_llm_json") as call:
            with self.assertRaises(BadRequestError) as ctx:
                flower.handle("给第1行浇水", {"grid": grid})
        call.assert_not_called()
        self.assertIn(expected_fragment, str(ctx.exception))
        self.assertIn("grid", str(ctx.exception))
        return ctx.exception

    def test_missing_or_non_list_grid_is_rejected(self):
        for grid in (None, "not a list", {"row_index": 0}, 36):
            with self.subTest(grid=grid):
                self.assert_bad_grid(grid, "6×6")

        with patch.object(flower, "call_llm_json") as call:
            for data in (None, {}, {"grid": None}):
                with self.subTest(data=data):
                    with self.assertRaises(BadRequestError):
                        flower.handle("给第1行浇水", data)
        call.assert_not_called()

    def test_wrong_cell_count_is_rejected(self):
        for grid in ([], full_grid()[:35], full_grid() + [full_grid()[0]]):
            with self.subTest(count=len(grid)):
                self.assert_bad_grid(grid, "36 格")

    def test_malformed_cells_are_rejected(self):
        bad_cells = [
            "not a dict",
            {"row_index": 0, "col_index": 0, "herb": "星蓝花"},  # 缺 state
            {"row_index": 0, "col_index": 0, "state": "枯萎"},  # 缺 herb
            {"row_index": 0, "col_index": 0, "herb": "", "state": "枯萎"},
            {"row_index": 0, "col_index": 0, "herb": "   ", "state": "枯萎"},
            {"row_index": 0, "col_index": 0, "herb": 5, "state": "枯萎"},
            {"row_index": 0, "col_index": 0, "herb": "花" * 25, "state": "枯萎"},
            {"row_index": 0, "col_index": 0, "herb": "星蓝花", "state": 7},
        ]
        for bad in bad_cells:
            with self.subTest(bad=bad):
                grid = full_grid()
                grid[0] = bad
                self.assert_bad_grid(grid, "第 1 格")

    def test_out_of_range_or_non_integral_coordinates_are_rejected(self):
        for bad_coord in (-1, 6, "0", None, True, 1.5, [0]):
            with self.subTest(coord=bad_coord):
                grid = full_grid()
                grid[0]["row_index"] = bad_coord
                self.assert_bad_grid(grid, "坐标")

    def test_duplicate_coordinates_are_rejected(self):
        grid = full_grid()
        grid[1]["col_index"] = 0  # 与 (0,0) 重复，且缺 (0,1)
        self.assert_bad_grid(grid, "重复")

    def test_integral_float_coordinates_are_accepted(self):
        grid = full_grid()
        for cell in grid:
            cell["row_index"] = float(cell["row_index"])
            cell["col_index"] = float(cell["col_index"])
        with patch.object(flower, "call_llm_json", return_value=operate_result()) as call:
            result = flower.handle("给第1行浇水", {"grid": grid})
        self.assertEqual(result, operate_result())
        call.assert_called_once()

    def test_extra_keys_and_whitespace_are_tolerated(self):
        grid = full_grid()
        grid[0]["extra"] = "ignored"
        grid[0]["herb"] = "  星蓝花  "
        grid[0]["state"] = " 枯萎 "
        with patch.object(flower, "call_llm_json", return_value=operate_result()) as call:
            result = flower.handle("给第1行浇水", {"grid": grid})
        self.assertEqual(result, operate_result())
        user_text = call.call_args.args[1]
        self.assertIn("(0,0)星蓝花-枯萎", user_text)


class FlowerHandleTests(unittest.TestCase):
    def test_handle_injects_grid_and_instruction(self):
        expected = operate_result(
            [{"action": "water", "cells": [[0, 0], [0, 1]]}]
        )
        with patch.object(flower, "call_llm_json", return_value=expected) as call:
            result = flower.handle("给第1行浇水", {"grid": full_grid()})

        self.assertEqual(result, expected)
        call.assert_called_once()
        system_prompt, user_text = call.call_args.args
        self.assertEqual(system_prompt, SYSTEM_PROMPT)
        self.assertIn("当前 6x6 药草田：", user_text)
        self.assertIn("第0行: ", user_text)
        self.assertIn("(0,0)星蓝花-枯萎", user_text)
        self.assertIn("(5,5)星蓝花-枯萎", user_text)
        self.assertIn("玩家指令：给第1行浇水", user_text)

    def test_instruction_validation(self):
        with patch.object(flower, "call_llm_json") as call:
            for instruction in ("", "   ", 123, None):
                with self.subTest(instruction=instruction):
                    with self.assertRaises(BadRequestError) as ctx:
                        flower.handle(instruction, {"grid": full_grid()})
                    self.assertEqual(str(ctx.exception), "请输入灯灵指令。")
            with self.assertRaises(BadRequestError) as ctx:
                flower.handle("字" * 501, {"grid": full_grid()})
            self.assertEqual(str(ctx.exception), "指令过长，最多 500 字。")
            call.assert_not_called()

        with patch.object(flower, "call_llm_json", return_value=operate_result()):
            result = flower.handle("字" * 500, {"grid": full_grid()})
        self.assertEqual(result, operate_result())

    def test_valid_operate_result_is_normalized(self):
        raw = {
            "intent": "operate",
            "steps": [
                {
                    "action": "water",
                    "cells": [[0, 0], [0.0, 0.0], [1, 2], [0, 0]],
                    "extra": "drop me",
                }
            ],
            "extra": "drop me too",
        }
        with patch.object(flower, "call_llm_json", return_value=raw):
            result = flower.handle("给第1行浇水", {"grid": full_grid()})
        self.assertEqual(
            result,
            {"intent": "operate", "steps": [{"action": "water", "cells": [[0, 0], [1, 2]]}]},
        )

    def test_valid_clarify_result_is_passed_through(self):
        response = {"intent": "clarify", "question": "坐标越界了，请重新说明范围。"}
        with patch.object(flower, "call_llm_json", return_value=response):
            self.assertEqual(flower.handle("浇第9行", {"grid": full_grid()}), response)

        with patch.object(flower, "call_llm_json", return_value={"intent": "clarify", "question": "问" * 500}):
            result = flower.handle("浇第9行", {"grid": full_grid()})
        self.assertEqual(result["intent"], "clarify")
        self.assertEqual(len(result["question"]), flower.MAX_QUESTION_CHARS)
        self.assertTrue(result["question"].endswith("…"))

    def test_invalid_llm_results_raise_llm_error(self):
        cases = [
            None,
            [],
            "operate",
            {},
            {"intent": "sort", "steps": []},
            {"intent": "operate"},
            {"intent": "operate", "steps": []},
            {"intent": "operate", "steps": "not a list"},
            {"intent": "operate", "steps": [{"action": "water", "cells": [[0, 0]]}] * 13},
            {"intent": "operate", "steps": ["not a dict"]},
            {"intent": "operate", "steps": [{"action": "dance", "cells": [[0, 0]]}]},
            {"intent": "operate", "steps": [{"action": "water", "cells": []}]},
            {"intent": "operate", "steps": [{"action": "water", "cells": [[0, 0]] * 37}]},
            {"intent": "operate", "steps": [{"action": "water", "cells": [[0]]}]},
            {"intent": "operate", "steps": [{"action": "water", "cells": [[0, 6]]}]},
            {"intent": "operate", "steps": [{"action": "water", "cells": [[0, 1.5]]}]},
            {"intent": "operate", "steps": [{"action": "water", "cells": [[True, 0]]}]},
            {"intent": "operate", "steps": [{"action": "water", "cells": ["0,0"]}]},
            {"intent": "clarify"},
            {"intent": "clarify", "question": ""},
            {"intent": "clarify", "question": 5},
        ]
        for response in cases:
            with self.subTest(response=repr(response)[:80]):
                with patch.object(flower, "call_llm_json", return_value=response):
                    with self.assertRaises(LLMError) as ctx:
                        flower.handle("给第1行浇水", {"grid": full_grid()})
                self.assertEqual(ctx.exception.reason, "invalid_output")

    def test_llm_error_propagates_to_app_error_handler(self):
        with patch.object(flower, "call_llm_json", side_effect=LLMError("在线灯灵请求失败。")):
            with self.assertRaises(LLMError):
                flower.handle("给第1行浇水", {"grid": full_grid()})


if __name__ == "__main__":
    unittest.main()
