"""第 3 关 ruin：晶石排序条件校验（mock LLM，离线）。"""

import unittest
from unittest.mock import patch

from errors import BadRequestError
from stages.ruin import parser as ruin
from stages.ruin.prompt import SYSTEM_PROMPT


def parsed_sort(color_order=("R", "B", "G"), size_ascending=True):
    return {"intent": "sort", "color_order": list(color_order), "size_ascending": size_ascending}


class PreviewSortTests(unittest.TestCase):
    def test_ascending_preview(self):
        self.assertEqual(
            ruin.preview_sort(["R", "B", "G"], True),
            ["R1", "R3", "B1", "B2", "G2", "G3"],
        )

    def test_descending_preview(self):
        self.assertEqual(
            ruin.preview_sort(["R", "B", "G"], False),
            ["R3", "R1", "B2", "B1", "G3", "G2"],
        )

    def test_preview_contains_all_six_crystals(self):
        order = ruin.preview_sort(["G", "R", "B"], True)
        self.assertEqual(sorted(order), sorted(ruin.INITIAL_ORDER))


class RuinHandleTests(unittest.TestCase):
    def run_case(self, instruction, parsed):
        with patch.object(ruin, "call_llm_json", return_value=parsed) as call:
            result = ruin.handle(instruction)
        return result, call

    def test_valid_instruction_returns_sort(self):
        instruction = "先红、再蓝、最后绿。同色从小到大"
        result, call = self.run_case(instruction, parsed_sort())
        self.assertEqual(result["intent"], "sort")
        self.assertEqual(result["preview_order"], ["R1", "R3", "B1", "B2", "G2", "G3"])
        call.assert_called_once_with(SYSTEM_PROMPT, instruction)

    def test_valid_descending_instruction(self):
        result, _ = self.run_case("先红、再蓝、最后绿，同色从大到小", parsed_sort(size_ascending=False))
        self.assertEqual(result["intent"], "sort")
        self.assertEqual(result["preview_order"], ["R3", "R1", "B2", "B1", "G3", "G2"])

    def test_traditional_chinese_colors_are_normalized(self):
        result, _ = self.run_case("先紅、再藍、最後綠，同色從小到大", parsed_sort())
        self.assertEqual(result["intent"], "sort")

    def test_two_leading_colors_leave_last_group_at_end(self):
        result, _ = self.run_case("先红再蓝，同色从小到大", {})
        self.assertEqual(result["preview_order"], ruin.preview_sort("RBG", True))


    def test_bad_color_order_from_model_asks_for_three_colors(self):
        for bad_order in (["R", "B"], ["R", "B", "X"], ["R", "R", "B"], "RBG", None):
            parsed = {"intent": "sort", "color_order": bad_order, "size_ascending": True}
            result, _ = self.run_case("先红、再蓝、最后绿。同色从小到大", parsed)
            self.assertEqual(result["intent"], "clarify")
            self.assertEqual(result["question"], "请说清三种颜色的先后顺序。")

    def test_explicit_conflicting_order_asks_to_confirm(self):
        result, _ = self.run_case("先蓝、再红、最后绿，同色从小到大", parsed_sort())
        self.assertEqual(result["intent"], "clarify")
        self.assertEqual(result["question"], "请确认三种颜色只采用哪一种顺序。")

    def test_negated_conflicting_order_is_ignored(self):
        instruction = "别按蓝、红、绿，先红、再蓝、最后绿，同色从小到大"
        result, _ = self.run_case(instruction, parsed_sort())
        self.assertEqual(result["intent"], "sort")

    def test_incremental_instructions_preserve_unspecified_order(self):
        with patch.object(ruin, "call_llm_json") as call:
            for text in ("先红、再蓝、最后绿", "按照红色、蓝色、绿色晶石排列", "紅藍綠"):
                order = ruin.handle(text)["preview_order"]
                self.assertEqual(order, ["R3", "R1", "B2", "B1", "G3", "G2"])
                state = {"current_order": order}
                self.assertEqual(ruin.handle("小的放前面", state)["preview_order"], ruin.preview_sort("RBG", True))
                self.assertEqual(ruin.handle("倒过来", state)["preview_order"], order[::-1])
                self.assertEqual(ruin.handle("红蓝对调", state)["preview_order"], ruin.preview_sort("BRG", False))
            self.assertEqual(ruin.handle("按颜色排")["preview_order"], ruin.preview_sort("GRB", False))
            self.assertEqual(ruin.handle("同色先小后大")["preview_order"], ruin.preview_sort("GRB", True))
            mixed = ["G2", "B2", "R1", "B1", "R3", "G3"]
            self.assertEqual(ruin.handle("按蓝红绿排", {"current_order": mixed})["preview_order"],
                             ["B2", "B1", "R1", "R3", "G2", "G3"])
            call.assert_not_called()

    def test_slot_order_and_corrections(self):
        with patch.object(ruin, "call_llm_json") as call:
            self.assertEqual(ruin.handle("红蓝绿红蓝绿")["preview_order"], ["R3", "B2", "G3", "R1", "B1", "G2"])
            self.assertEqual(ruin.handle("蓝红绿，不对，换成红蓝绿")["preview_order"], ruin.preview_sort("RBG", False))
            self.assertEqual(ruin.handle("能不能最左放红色，最右放绿色")["preview_order"], ruin.preview_sort("RBG", False))
            call.assert_not_called()
        for text in ("随便聊聊", "不要随便排", "不要按红蓝绿排"):
            result, _ = self.run_case(text, {"intent": "clarify"})
            self.assertEqual(result["intent"], "clarify")

    def test_free_sort_uses_only_real_stones(self):
        with patch.object(ruin, "call_llm_json") as call:
            order = ruin.INITIAL_ORDER.copy()
            for text in ("随便排一下", "随便排列", "你看着办", "再打乱一次"):
                result = ruin.handle(text, {"current_order": order})
                self.assertEqual(result["intent"], "sort")
                self.assertCountEqual(result["preview_order"], ruin.INITIAL_ORDER)
                self.assertNotEqual(result["preview_order"], order)
                order = result["preview_order"]
            for invalid in ([], ["R1"] * 6, "RBG", [None] * 6):
                result = ruin.handle("红蓝绿", {"current_order": invalid})
                self.assertEqual(result["preview_order"], ruin.preview_sort("RBG", False))
            call.assert_not_called()

    def test_natural_model_phrasing_and_omitted_dimensions(self):
        result, _ = self.run_case("火焰、海洋、森林依次排开", parsed_sort(size_ascending=None))
        self.assertEqual(result["preview_order"], ruin.preview_sort("RBG", False))
        result, _ = self.run_case("让大个子殿后", {"intent": "sort", "color_order": None, "size_ascending": True})
        self.assertEqual(result["preview_order"], ruin.preview_sort("GRB", True))


    def test_size_ascending_must_be_bool(self):
        for bad_value in ("true", None, 1, 0):
            parsed = {"intent": "sort", "color_order": ["R", "B", "G"], "size_ascending": bad_value}
            result, _ = self.run_case("先红、再蓝、最后绿，同色从小到大", parsed)
            self.assertEqual(result["intent"], "clarify")

    def test_conflicting_size_directions_ask_to_confirm(self):
        instruction = "先红、再蓝、最后绿，同色从小到大再按从大到小"
        result, _ = self.run_case(instruction, parsed_sort())
        self.assertEqual(result["intent"], "clarify")
        self.assertEqual(result["question"], "请确认同色晶石要从小到大还是从大到小。")

    def test_model_contradicts_explicit_ascending_asks_to_confirm(self):
        # 回归：原文明确「从小到大」，模型却返回 size_ascending=False 时不能照单全收。
        result, _ = self.run_case("先红、再蓝、最后绿，同色从小到大", parsed_sort(size_ascending=False))
        self.assertEqual(result["intent"], "clarify")
        self.assertEqual(result["question"], "请确认同色晶石要从小到大还是从大到小。")

    def test_model_contradicts_explicit_descending_asks_to_confirm(self):
        result, _ = self.run_case("先红、再蓝、最后绿，同色从大到小", parsed_sort(size_ascending=True))
        self.assertEqual(result["intent"], "clarify")
        self.assertEqual(result["question"], "请确认同色晶石要从小到大还是从大到小。")

    def test_explicit_direction_must_agree_with_model(self):
        cases = {
            "大的靠前": False, "小的靠后": False, "从最大到最小": False, "递减": False,
            "小的靠前": True, "大的靠后": True, "从最小到最大": True, "递增": True,
            "大的在左": False, "小的放在左边": True, "大的优先": False, "先放最小的": True,
        }
        for direction, ascending in cases.items():
            with self.subTest(direction=direction):
                instruction = f"红蓝绿，同色{direction}"
                accepted, _ = self.run_case(instruction, parsed_sort(size_ascending=ascending))
                self.assertEqual(accepted["intent"], "sort")
                rejected, _ = self.run_case(instruction, parsed_sort(size_ascending=not ascending))
                self.assertEqual(rejected["intent"], "clarify")

    def test_negated_and_conflicting_relative_directions(self):
        for direction in ("不要大的靠前", "小的靠前，大的也从大到小", "并非从大到小"):
            with self.subTest(direction=direction):
                result, _ = self.run_case(f"红蓝绿，同色{direction}", parsed_sort())
                self.assertEqual(result["intent"], "clarify")
        for direction in ("不要大的靠前，小的靠前", "不是递减而是递增", "不能从最大到最小，改按升序"):
            with self.subTest(direction=direction):
                result, _ = self.run_case(f"红蓝绿，同色{direction}", parsed_sort())
                self.assertEqual(result["intent"], "sort")

    def test_negated_size_direction_is_ignored(self):
        instruction = "先红、再蓝、最后绿，不要从大到小，同色从小到大"
        result, _ = self.run_case(instruction, parsed_sort())
        # 说明：非目标方向前的否定不会阻止合法方向被识别，按合法升序执行。
        self.assertEqual(result["intent"], "sort")
        self.assertTrue(result["preview_order"][0].endswith("1"))

    def test_clarify_intent_from_model(self):
        result, _ = self.run_case("我没想好", {"intent": "clarify", "question": "请说清颜色顺序。"})
        self.assertEqual(result, {"intent": "clarify", "question": "请说清颜色顺序。"})

    def test_clarify_without_question_uses_default(self):
        result, _ = self.run_case("我没想好", {"intent": "clarify"})
        self.assertEqual(result, {"intent": "clarify", "question": "灯灵只能帮你排列晶石哦。"})

    def test_other_intent_is_clarify(self):
        result, _ = self.run_case("打开门", {"intent": "open"})
        self.assertEqual(result["intent"], "clarify")

    def test_empty_parsed_response_is_clarify(self):
        result, _ = self.run_case("别随便排", {})
        self.assertEqual(result["intent"], "clarify")
        self.assertEqual(result["question"], "灯灵只能帮你排列晶石哦。")

    def test_instruction_validation(self):
        for instruction in ("", "   ", None, 123):
            with self.subTest(instruction=instruction):
                with patch.object(ruin, "call_llm_json") as call:
                    with self.assertRaises(BadRequestError) as ctx:
                        ruin.handle(instruction)
                self.assertEqual(str(ctx.exception), "请输入灯灵指令。")
                call.assert_not_called()

        with patch.object(ruin, "call_llm_json") as call:
            with self.assertRaises(BadRequestError) as ctx:
                ruin.handle("晶" * 301)
        self.assertEqual(str(ctx.exception), "指令过长，最多 300 字。")
        call.assert_not_called()

    def test_instruction_is_stripped_before_llm_call(self):
        with patch.object(ruin, "call_llm_json", return_value=parsed_sort()) as call:
            result = ruin.handle("  先红、再蓝、最后绿。同色从小到大  ")
        self.assertEqual(result["intent"], "sort")
        call.assert_called_once_with(SYSTEM_PROMPT, "先红、再蓝、最后绿。同色从小到大")


if __name__ == "__main__":
    unittest.main()
