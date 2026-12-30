"""第 2 关 alchemy_table：分句/遗忘、语义匹配与懒加载容错（默认 mock，真实模型可选）。"""

import logging
import os
import unittest
from pathlib import Path
from unittest.mock import patch

# 本文件会故意触发模型加载/推理失败路径；避免预期 traceback 日志干扰 unittest 输出。
logging.getLogger("stages").addHandler(logging.NullHandler())

from errors import BadRequestError, UnavailableError
from stages.alchemy_table import embedding
from stages.alchemy_table import parser as alchemy
from stages.alchemy_table.embedding import POTION_PROFILES, RARE_NAMES, PotionMatcher, cosine_similarity
from stages.alchemy_table.memory_decay import MemoryDecay

LONG_SENTENCE = "第一瓶先拿冰凉的蓝瓶子，然后加金黄蜜糖，接着把炉火再扇大一点，最后再拿最初那瓶"
SHELF_DESCRIPTIONS = {
    "cold": ("要蓝色的那个瓶子", "给我菱形的那瓶", "拿冰冰凉凉的", "最左边那瓶"),
    "heat": ("要红色的那个瓶子", "圆腹的药瓶", "滚烫的那个", "左起第二瓶", "左边的第二瓶", "加火液"),
    "shadow": ("要紫色的那个瓶子", "那根细长的试管", "从右数第2瓶", "从右往左数第2号"),
    "honey": (
        "甜甜的瓶子", "要甜甜的那个瓶子", "要黄色的那个瓶子", "要椭圆形的黄色瓶子",
        "拿金色的那瓶", "琥珀色的瓶子", "甜味的药水", "最右边那一瓶", "拿第4瓶", "要第四个",
    ),
}


class FakeMatcher:
    """按关键词做确定性匹配，避免离线单测加载真实 embedding 模型。"""

    def __init__(self, profiles=None, error=None):
        self.profiles = profiles
        self.error = error

    def match(self, query):
        if self.error is not None:
            raise self.error
        if "扇" in query or "炉火" in query:
            return {"best_id": "stoke", "ambiguous": False, "scores": {"stoke": 0.86}}
        if "药水" in query:
            return {
                "best_id": None,
                "ambiguous": True,
                "scores": {"cold": 0.42, "heat": 0.4, "shadow": 0.2, "honey": 0.3, "stoke": 0.1},
            }
        if "冰" in query or "蓝" in query:
            return {"best_id": "cold", "ambiguous": False, "scores": {"cold": 0.91, "heat": 0.2}}
        if "蜜" in query or "甜" in query or "金黄" in query:
            return {"best_id": "honey", "ambiguous": False, "scores": {"honey": 0.88, "cold": 0.2}}
        if "火" in query or "红" in query or "热" in query:
            return {"best_id": "heat", "ambiguous": False, "scores": {"heat": 0.89, "cold": 0.3}}
        if "影" in query or "暗" in query or "紫" in query:
            return {"best_id": "shadow", "ambiguous": False, "scores": {"shadow": 0.9}}
        return {"best_id": None, "ambiguous": True, "scores": {"cold": 0.3}}


class MemoryDecayTests(unittest.TestCase):
    def test_split_clauses_keeps_inner_zai(self):
        md = MemoryDecay()
        self.assertEqual(
            md.split_clauses(LONG_SENTENCE),
            ["第一瓶先拿冰凉的蓝瓶子", "加金黄蜜糖", "把炉火再扇大一点", "拿最初那瓶"],
        )
        self.assertEqual(
            md.split_clauses("那冰凉的蓝瓶子，然后拿最初那瓶"),
            ["那冰凉的蓝瓶子", "拿最初那瓶"],
        )

    def test_split_clauses_drops_empty_parts_and_leading_zai(self):
        md = MemoryDecay()
        self.assertEqual(md.split_clauses("，再拿冰凉的蓝瓶子。"), ["拿冰凉的蓝瓶子"])
        self.assertEqual(md.split_clauses(""), [])
        self.assertEqual(md.split_clauses("   ，。；"), [])

    def test_split_examples_preserves_descriptors_and_sentence_boundaries(self):
        md = MemoryDecay()
        self.assertEqual(
            md.split_sentences("先拿蓝瓶再加金黄甜罐。\r\n倒进冰水和火红药水"),
            [["先拿蓝瓶", "加金黄甜罐"], ["倒进冰水", "火红药水"]],
        )
        self.assertEqual(md.split_clauses("拿蓝色和冰凉的那瓶"), ["拿蓝色和冰凉的那瓶"])
        self.assertEqual(md.split_clauses("拿蓝色的瓶子和红色的瓶子"), ["拿蓝色的瓶子", "红色的瓶子"])

    def test_compute_weights_exponential_decay(self):
        md = MemoryDecay()
        self.assertEqual(md.compute_weights(4), [0.166, 0.303, 0.55, 1.0])
        self.assertEqual(md.compute_weights(1), [1.0])
        self.assertEqual(md.compute_weights(0), [])
        weights = md.compute_weights(4)
        self.assertLess(weights[0], md.threshold)
        self.assertGreaterEqual(weights[-1], md.threshold)


class AlchemyHandleTests(unittest.TestCase):
    def setUp(self):
        self.fake = FakeMatcher()
        patcher = patch.object(alchemy, "matcher", self.fake)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_single_clear_bottle(self):
        result = alchemy.handle("拿那瓶冰凉的蓝瓶子")
        self.assertFalse(result["ambiguous"])
        self.assertEqual(result["actions"], ["cold"])
        self.assertEqual(result["first_potion"], "cold")
        self.assertFalse(result["is_forgotten"])
        self.assertEqual(result["forgotten_steps"], [])
        self.assertEqual(result["clauses"], ["拿那瓶冰凉的蓝瓶子"])
        self.assertEqual(result["weights"], [1.0])
        self.assertEqual(result["scores"], {"cold": 0.91, "heat": 0.2})
        self.assertEqual(result["step_scores"], [{"cold": 0.91, "heat": 0.2}])

    def test_stoke_does_not_become_first_potion(self):
        result = alchemy.handle("拿冰凉的蓝瓶子，然后扇大炉火")
        self.assertEqual(result["actions"], ["cold", "stoke"])
        self.assertEqual(result["first_potion"], "cold")

    def test_stoke_only_keeps_first_potion_none(self):
        result = alchemy.handle("把炉火再扇大一点")
        self.assertEqual(result["actions"], ["stoke"])
        self.assertIsNone(result["first_potion"])

    def test_ambiguous_description_returns_question(self):
        result = alchemy.handle("拿一瓶药水")
        self.assertTrue(result["ambiguous"])
        self.assertIn("指代太模糊", result["question"])
        self.assertIn("拿一瓶药水", result["question"])
        self.assertEqual(result["scores"]["cold"], 0.42)
        self.assertNotIn("actions", result)

    def test_shelf_descriptions_resolve_tied_scores_without_changing_them(self):
        scores = {"cold": 0.592, "heat": 0.599, "shadow": 0.430, "honey": 0.591, "stoke": 0.327}
        tied = {"best_id": None, "ambiguous": True, "scores": scores}
        with patch.object(self.fake, "match", return_value=tied):
            for expected, descriptions in SHELF_DESCRIPTIONS.items():
                for text in descriptions:
                    with self.subTest(text=text):
                        data = {"first_potion": "heat", "first_potion_distance": 1}
                        result = alchemy.handle(text, data)
                        self.assertEqual(result["actions"], [expected])
                        self.assertEqual(result["first_potion"], "heat")
                        self.assertEqual(result["first_weights"], [0.55])
                        self.assertEqual(result["step_scores"], [scores])
            for text in ("拿那个瓶子", "拿普通药水", "今天很冷", "蓝天白云"):
                with self.subTest(text=text):
                    self.assertTrue(alchemy.handle(text)["ambiguous"])

    def test_shared_shape_and_incompatible_clues_override_confident_guess(self):
        guess = {"best_id": "heat", "ambiguous": False, "scores": {"heat": 0.85, "honey": 0.52}}
        with patch.object(self.fake, "match", return_value=guess):
            for text in ("要圆圆的瓶子", "椭圆形的那瓶"):
                with self.subTest(text=text):
                    result = alchemy.handle(text)
                    self.assertTrue(result["ambiguous"])
                    self.assertIn("红瓶和黄罐", result["question"])
                    self.assertNotIn("actions", result)
            for text in ("甜甜的蓝瓶子", "要红色还是黄色的药", "冱冽或醴饧", "先拿红瓶，再拿最右边的紫瓶"):
                with self.subTest(text=text):
                    result = alchemy.handle(text)
                    self.assertTrue(result["ambiguous"])
                    self.assertIn("不同", result["question"])
                    self.assertNotIn("actions", result)
            self.assertEqual(alchemy.handle("要椭圆形的黄色瓶子")["actions"], ["honey"])
            self.assertEqual(alchemy.handle("要圆圆的红瓶")["actions"], ["heat"])
            self.assertEqual(alchemy.handle("要蓝色的瓶子和红色的瓶子")["actions"], ["cold", "heat"])
            self.assertTrue(alchemy.handle("蓝色的，还是红色的？")["ambiguous"])

    def test_negation_requests_clarification_before_any_action(self):
        with patch.object(alchemy, "get_matcher") as get_matcher:
            for text in (
                "不要冷液，要蓝的", "别扇火", "先拿蓝瓶，勿加蜜糖", "禁止拿冱冽", "不要最初那瓶",
                "不要甜甜的瓶子", "拿没甜味的那瓶", "别拿黄色的那个瓶子", "拿无糖的",
                "别拿蓝瓶和红瓶", "不要热的，要红的还是黄的", "拿红瓶，不对", "不要蓝的，不要红的",
            ):
                with self.subTest(text=text):
                    result = alchemy.handle(text, {"first_potion": "cold"})
                    self.assertTrue(result["ambiguous"])
                    self.assertIn("否定", result["question"])
                    self.assertNotIn("actions", result)
            get_matcher.assert_not_called()
        self.assertEqual(alchemy.handle("能不能拿特别冰凉的蓝瓶子")["actions"], ["cold"])
        self.assertEqual(alchemy.handle("可不可以扇火")["actions"], ["stoke"])
        self.assertEqual(alchemy.handle("分别拿冷冰水和热液")["actions"], ["cold", "heat"])

    def test_corrections_only_score_and_count_the_final_choice(self):
        for text, expected in (
            ("不要冷液，要热液", "heat"), ("不是蓝的是黄色的", "honey"),
            ("别拿红瓶，给我长长的那支吧", "shadow"), ("要黄的，不对，换成蓝的", "cold"),
            ("先拿紫色的说错了我要甜的", "honey"), ("蓝色的，嗯，还是红色的吧", "heat"),
            ("把蓝瓶换成紫的", "shadow"),
        ):
            with self.subTest(text=text), patch.object(self.fake, "match", wraps=self.fake.match) as match:
                result = alchemy.handle(text, {"first_potion": "heat", "first_potion_distance": 2})
                self.assertEqual(result["actions"], [expected])
                self.assertEqual(result["first_weights"], [0.303])
                match.assert_called_once_with(result["clauses"][0])

    def test_spoken_shortcuts_and_step_boundaries_with_tied_scores(self):
        tied = {"best_id": None, "ambiguous": True, "scores": {"cold": 0.42, "heat": 0.42}}
        with patch.object(self.fake, "match", return_value=tied):
            for text, expected in (
                ("来个金黄的吧", ["honey"]), ("要第２号", ["heat"]), ("那个长长的", ["shadow"]),
                ("蓝的和红的", ["cold", "heat"]), ("先冷再热", ["cold", "heat"]),
                ("蓝色 和 红色", ["cold", "heat"]), ("把炉火再加大一点", ["stoke"]),
                ("一寒一热", ["cold", "heat"]), ("先热后冷", ["heat", "cold"]),
                ("灯灵，先来个冰冰的再来个热乎的，谢谢", ["cold", "heat"]),
                ("先红再黄然后火大一点最后加一开始那瓶", ["heat", "honey", "stoke", "shadow"]),
            ):
                with self.subTest(text=text):
                    result = alchemy.handle(text)
                    self.assertEqual(result["actions"], expected)
                    self.assertEqual(result["step_scores"][0], tied["scores"])
            self.assertEqual(result["forgotten_steps"], [3])

    def test_empty_instruction_asks_for_bottle(self):
        for instruction in ("", "   ", "，。", None):
            result = alchemy.handle(instruction)
            self.assertTrue(result["ambiguous"])
            self.assertEqual(result["question"], "请告诉灯灵要拿哪瓶药水。")

    def test_first_potion_accepts_all_known_ids_and_none(self):
        for potion_id in ("cold", "heat", "shadow", "honey", "stoke"):
            with self.subTest(potion_id=potion_id):
                result = alchemy.handle("拿最初那瓶", {"first_potion": potion_id})
                self.assertFalse(result["ambiguous"])
                self.assertEqual(result["actions"], [potion_id])
                self.assertEqual(result["first_potion"], potion_id)

        # 缺省或显式 None 视为未提供首剂；回指时给出追问。
        for data in (None, {}, {"first_potion": None}):
            with self.subTest(data=data):
                result = alchemy.handle("拿最初那瓶", data)
                self.assertTrue(result["ambiguous"])
                self.assertEqual(result["question"], "你还没告诉我最初那瓶是什么药水呢。")

    def test_invalid_first_potion_is_rejected_before_matcher(self):
        bad_values = ["mystery", "毒药", "", " cold", "COLD", 123, ["cold"], {"id": "cold"}, True]
        for bad in bad_values:
            with self.subTest(bad=bad):
                with patch.object(alchemy, "matcher", None), patch.object(
                    alchemy, "PotionMatcher"
                ) as matcher_cls:
                    with self.assertRaises(BadRequestError) as ctx:
                        alchemy.handle("拿最初那瓶", {"first_potion": bad})
                self.assertEqual(str(ctx.exception), "first_potion 不是合法的药水 id。")
                matcher_cls.assert_not_called()

        # 空指令 + 非法 first_potion 也先报 400，而不是静默走语义分支。
        with patch.object(alchemy, "matcher", None):
            with self.assertRaises(BadRequestError):
                alchemy.handle("", {"first_potion": "mystery"})

    def test_instruction_length_limit(self):
        with patch.object(alchemy, "matcher", None), patch.object(
            alchemy, "PotionMatcher"
        ) as matcher_cls:
            with self.assertRaises(BadRequestError) as ctx:
                alchemy.handle("拿" * 201, {"first_potion": "cold"})
        self.assertEqual(str(ctx.exception), "指令过长，最多 200 字。")
        matcher_cls.assert_not_called()

        result = alchemy.handle("拿最初那瓶", {"first_potion": "cold"})
        self.assertEqual(result["actions"], ["cold"])

    def test_back_ref_uses_first_potion(self):
        result = alchemy.handle("拿最初那瓶", {"first_potion": "cold"})
        self.assertFalse(result["ambiguous"])
        self.assertEqual(result["actions"], ["cold"])
        self.assertFalse(result["is_forgotten"])
        self.assertEqual(result["step_scores"], [{}])
        self.assertEqual(result["first_weights"], [1.0])

    def test_separate_request_remembers_only_while_above_threshold(self):
        for first in ("cold", "heat"):
            for distance, weight in enumerate((1.0, 0.55, 0.303, 0.166)):
                with self.subTest(first=first, distance=distance):
                    data = {"first_potion": first, "first_potion_distance": distance}
                    result = alchemy.handle("拿最初的", data)
                    forgotten = distance == 3
                    self.assertEqual(result["first_weights"], [weight])
                    self.assertEqual(result["seal_weights"][distance], weight)
                    self.assertEqual(result["first_potion"], first)
                    self.assertEqual(result["actions"], ["shadow" if forgotten else first])
                    self.assertEqual(result["is_forgotten"], forgotten)
                    self.assertEqual(result["forgotten_steps"], [0] if forgotten else [])

    def test_seal_distance_continues_across_clauses_until_sentence_boundary(self):
        data = {"first_potion": "heat", "first_potion_distance": 1}
        result = alchemy.handle("加金黄甜罐，扇火，拿最初的", data)
        self.assertEqual(result["first_weights"], [0.55, 0.303, 0.166])
        self.assertEqual(result["actions"], ["honey", "stoke", "shadow"])
        self.assertEqual(result["forgotten_steps"], [2])

        split = alchemy.handle("加金黄甜罐。扇火，拿最初的", data)
        self.assertEqual(split["first_weights"], [0.55, 1.0, 0.55])
        self.assertEqual(split["actions"], ["honey", "stoke", "heat"])
        self.assertEqual(split["forgotten_steps"], [])

    def test_explicit_description_still_works_after_forgetting(self):
        data = {"first_potion": "cold", "first_potion_distance": 3}
        for phrase, expected in (
            ("拿蓝瓶", "cold"), ("最初的蓝瓶", "cold"), ("原先那瓶红色的", "heat"),
            ("最初那瓶菱形的", "cold"), ("原先那个金色的罐子", "honey"), ("从右数第一瓶", "honey"),
        ):
            with self.subTest(phrase=phrase):
                result = alchemy.handle(phrase, data)
                self.assertEqual(result["actions"], [expected])
                self.assertFalse(result["is_forgotten"])
                self.assertEqual(result["forgotten_steps"], [])

    def test_invalid_first_potion_distance_is_rejected_before_matcher(self):
        with patch.object(alchemy, "get_matcher") as get_matcher:
            for distance in (-1, 4, True, False, 1.5, "3", None, []):
                with self.subTest(distance=distance), self.assertRaises(BadRequestError):
                    alchemy.handle("拿最初的", {"first_potion": "cold", "first_potion_distance": distance})
            with self.assertRaises(BadRequestError):
                alchemy.handle("拿最初的", {"first_potion_distance": 1})
            get_matcher.assert_not_called()

    def test_seal_distance_reaches_parser_over_http(self):
        from app import app

        client = app.test_client()
        data = {"level_id": "alchemy_table", "instruction": "拿最初的", "first_potion": "cold"}
        response = client.post("/api/parse", json={**data, "first_potion_distance": 3})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json["actions"], ["shadow"])
        self.assertEqual(response.json["first_weights"], [0.166])
        invalid = client.post("/api/parse", json={**data, "first_potion_distance": True})
        self.assertEqual(invalid.status_code, 400)
        self.assertEqual(invalid.json["code"], "bad_request")

    def test_back_ref_without_first_potion_asks(self):
        for instruction in ("拿最初那瓶", "刚才那瓶", "原先那瓶"):
            result = alchemy.handle(instruction)
            self.assertTrue(result["ambiguous"])
            self.assertEqual(result["question"], "你还没告诉我最初那瓶是什么药水呢。")

    def test_first_bottle_position_word_is_not_back_ref(self):
        result = alchemy.handle("第一瓶先拿冰凉的蓝瓶子")
        self.assertFalse(result["ambiguous"])
        self.assertEqual(result["actions"], ["cold"])
        self.assertEqual(result["first_potion"], "cold")

        result = alchemy.handle("开头先拿冰凉的蓝瓶子")
        self.assertFalse(result["ambiguous"])
        self.assertEqual(result["actions"], ["cold"])

    def test_position_word_at_later_step_is_back_ref(self):
        result = alchemy.handle("拿冰凉的蓝瓶子，然后第一瓶再来一次")
        self.assertEqual(result["actions"], ["cold", "cold"])
        self.assertFalse(result["is_forgotten"])

    def test_shelf_number_is_distinct_from_remembering_a_first_dose(self):
        data = {"first_potion": "heat", "first_potion_distance": 3}
        self.assertEqual(alchemy.handle("拿第一瓶")["actions"], ["cold"])
        self.assertEqual(alchemy.handle("第一瓶拿红液")["actions"], ["heat"])
        self.assertEqual(alchemy.handle("拿第一瓶", data)["actions"], ["shadow"])
        self.assertEqual(alchemy.handle("拿从左数第一瓶", data)["actions"], ["cold"])
        self.assertEqual(alchemy.handle("拿右边的瓶子", data)["actions"], ["honey"])

    def test_short_sentence_back_ref_not_forgotten(self):
        result = alchemy.handle("那冰凉的蓝瓶子，然后拿最初那瓶")
        self.assertEqual(result["actions"], ["cold", "cold"])
        self.assertFalse(result["is_forgotten"])
        self.assertEqual(result["forgotten_steps"], [])
        self.assertEqual(result["weights"], [0.55, 1.0])

    def test_long_sentence_forgets_first_bottle(self):
        result = alchemy.handle(LONG_SENTENCE)
        self.assertFalse(result["ambiguous"])
        self.assertEqual(result["actions"], ["cold", "honey", "stoke", "shadow"])
        self.assertTrue(result["is_forgotten"])
        self.assertEqual(result["forgotten_steps"], [3])
        self.assertEqual(result["first_potion"], "cold")
        self.assertEqual(result["weights"], [0.166, 0.303, 0.55, 1.0])
        self.assertEqual(result["first_weights"], [1.0, 0.55, 0.303, 0.166])
        self.assertEqual(result["clauses"][3], "拿最初那瓶")

    def test_short_sentences_keep_first_potion_and_reset_distance(self):
        for boundary in ("。", "\n", "；"):
            with self.subTest(boundary=boundary):
                result = alchemy.handle(f"拿蓝瓶，加金黄甜罐{boundary}扇火，拿最初那瓶")
                self.assertEqual(result["actions"], ["cold", "honey", "stoke", "cold"])
                self.assertEqual(result["weights"], [0.55, 1.0, 0.55, 1.0])
                self.assertEqual(result["first_weights"], [1.0, 0.55, 1.0, 0.55])
                self.assertEqual(result["forgotten_steps"], [])

    def test_back_reference_only_depends_on_elapsed_steps_since_first_potion(self):
        result = alchemy.handle("扇火，拿蓝瓶，拿最初那瓶，再拿最初那瓶，再拿最初那瓶")
        self.assertEqual(result["actions"], ["stoke", "cold", "cold", "cold", "shadow"])
        self.assertEqual(result["first_weights"], [1.0, 1.0, 0.55, 0.303, 0.166])
        self.assertEqual(result["forgotten_steps"], [4])

    def test_matcher_exception_raises_unavailable(self):
        with patch.object(alchemy, "matcher", FakeMatcher(error=RuntimeError("inference failed"))):
            with self.assertRaises(UnavailableError) as ctx:
                alchemy.handle("拿那瓶冰凉的蓝瓶子")
        self.assertEqual(str(ctx.exception), alchemy.MATCHER_ERROR)
        self.assertEqual(ctx.exception.status, 503)
        self.assertEqual(ctx.exception.code, "unavailable")

    def test_malformed_matcher_result_raises_unavailable(self):
        class BadMatcher:
            def match(self, query):
                return {"best_id": "cold"}  # 缺少 ambiguous 字段

        with patch.object(alchemy, "matcher", BadMatcher()):
            with self.assertRaises(UnavailableError) as ctx:
                alchemy.handle("拿冰凉的蓝瓶子")
        self.assertEqual(str(ctx.exception), alchemy.MATCHER_ERROR)

        class UnknownPotionMatcher:
            def match(self, query):
                return {"best_id": "mystery", "ambiguous": False, "scores": {}}

        with patch.object(alchemy, "matcher", UnknownPotionMatcher()):
            with self.assertRaises(UnavailableError) as ctx:
                alchemy.handle("拿冰凉的蓝瓶子")
        self.assertEqual(str(ctx.exception), alchemy.MATCHER_ERROR)


class AlchemyLazyLoadTests(unittest.TestCase):
    def test_model_is_loaded_lazily_and_cached(self):
        with patch.object(alchemy, "matcher", None), patch.object(
            alchemy, "PotionMatcher", wraps=FakeMatcher
        ) as fake_cls:
            self.assertIsNone(alchemy.matcher)
            result = alchemy.handle("拿那瓶冰凉的蓝瓶子")
            self.assertEqual(result["actions"], ["cold"])
            self.assertIsInstance(alchemy.matcher, FakeMatcher)
            self.assertIs(alchemy.matcher.profiles, POTION_PROFILES)
            fake_cls.assert_called_once_with(POTION_PROFILES)

            alchemy.handle("给我一瓶滚烫的烈焰红液")
            fake_cls.assert_called_once()  # 第二次复用已加载的 matcher

    def test_model_load_failure_raises_unavailable_and_stays_unloaded(self):
        with patch.object(alchemy, "matcher", None), patch.object(
            alchemy, "PotionMatcher", side_effect=RuntimeError("download failed")
        ):
            with self.assertRaises(UnavailableError) as ctx:
                alchemy.handle("拿那瓶冰凉的蓝瓶子")
            self.assertEqual(str(ctx.exception), alchemy.MATCHER_ERROR)
            self.assertIsNone(alchemy.matcher)

            # 失败后仍可重试，且不缓存失败状态
            with patch.object(alchemy, "PotionMatcher", FakeMatcher):
                retry = alchemy.handle("拿那瓶冰凉的蓝瓶子")
            self.assertEqual(retry["actions"], ["cold"])


class EmbeddingUnitTests(unittest.TestCase):
    def test_cosine_similarity(self):
        self.assertAlmostEqual(cosine_similarity([1.0, 0.0], [1.0, 0.0]), 1.0)
        self.assertAlmostEqual(cosine_similarity([1.0, 0.0], [0.0, 1.0]), 0.0)
        self.assertAlmostEqual(cosine_similarity([1.0, 0.0], [-1.0, 0.0]), -1.0)
        self.assertEqual(cosine_similarity([0.0, 0.0], [1.0, 0.0]), 0.0)
        with self.assertRaises(ValueError):
            cosine_similarity([1.0], [1.0, 2.0])

    def test_rare_names_cover_four_potions(self):
        self.assertEqual(
            RARE_NAMES,
            {"冱冽": "cold", "熛熇": "heat", "黮翳": "shadow", "醴饧": "honey"},
        )
        for rare in RARE_NAMES:
            self.assertIn(rare, POTION_PROFILES[RARE_NAMES[rare]])

    def test_rare_hit_shortcut_without_model(self):
        matcher = object.__new__(PotionMatcher)
        matcher.potion_vectors = {"cold": [1.0, 0.0], "heat": [0.0, 1.0]}
        matcher.embed = lambda text: [0.0, 1.0]
        result = matcher.match("帮我拿冱冽")
        self.assertEqual(result["best_id"], "cold")
        self.assertFalse(result["ambiguous"])
        self.assertEqual(result["rare_hit"], "冱冽")
        self.assertEqual(result["scores"], {"cold": 0.0, "heat": 1.0})

    def test_match_thresholds_without_model(self):
        matcher = object.__new__(PotionMatcher)
        matcher.potion_vectors = {
            "cold": [1.0, 0.0],
            "heat": [0.0, 1.0],
            "shadow": [-1.0, 0.0],
            "honey": [0.0, -1.0],
        }
        matcher.embed = lambda text: [1.0, 0.0]
        clear = matcher.match("冷的")
        self.assertEqual(clear["best_id"], "cold")
        self.assertFalse(clear["ambiguous"])
        self.assertEqual(clear["scores"]["cold"], 1.0)

        matcher.potion_vectors = {
            "cold": [1.0, 0.0],
            "heat": [1.0, 0.0],
            "shadow": [1.0, 0.0],
            "honey": [1.0, 0.0],
        }
        close = matcher.match("随便")
        self.assertIsNone(close["best_id"])
        self.assertTrue(close["ambiguous"])

        matcher.potion_vectors = {
            "cold": [0.4, 0.9],
            "heat": [-1.0, 0.0],
            "shadow": [0.0, -1.0],
            "honey": [0.0, -1.0],
        }
        low = matcher.match("普通")
        self.assertIsNone(low["best_id"])
        self.assertTrue(low["ambiguous"])


class EmbeddingEnvironmentTests(unittest.TestCase):
    def _clean_env(self, extra=None):
        env = {
            key: value
            for key, value in os.environ.items()
            if key not in ("HF_ENDPOINT", "FASTEMBED_CACHE_DIR", "FASTEMBED_CACHE_PATH", "FASTEMBED_MODEL")
        }
        if extra:
            env.update(extra)
        return patch.dict(os.environ, env, clear=True)

    def test_defaults_set_huggingface_and_persistent_cache(self):
        with self._clean_env():
            info = embedding.configure_environment()
            self.assertEqual(info["hf_endpoint"], "https://huggingface.co")
            self.assertEqual(os.environ["HF_ENDPOINT"], "https://huggingface.co")
            expected = str(Path(embedding.__file__).resolve().parents[2] / ".cache" / "fastembed")
            self.assertEqual(info["cache_dir"], expected)
            self.assertEqual(embedding.resolve_cache_dir(), expected)

    def test_explicit_hf_endpoint_is_respected(self):
        with self._clean_env({"HF_ENDPOINT": "https://hf-mirror.com"}):
            info = embedding.configure_environment()
            self.assertEqual(info["hf_endpoint"], "https://hf-mirror.com")
            self.assertEqual(os.environ["HF_ENDPOINT"], "https://hf-mirror.com")

    def test_cache_dir_overrides(self):
        with self._clean_env({"FASTEMBED_CACHE_DIR": "/tmp/lumina-cache"}):
            self.assertEqual(embedding.resolve_cache_dir(), "/tmp/lumina-cache")
        with self._clean_env({"FASTEMBED_CACHE_PATH": "/tmp/native-cache"}):
            self.assertEqual(embedding.resolve_cache_dir(), "/tmp/native-cache")
        with self._clean_env(
            {"FASTEMBED_CACHE_DIR": "/tmp/primary", "FASTEMBED_CACHE_PATH": "/tmp/native"}
        ):
            self.assertEqual(embedding.resolve_cache_dir(), "/tmp/primary")


@unittest.skipUnless(
    os.getenv("RUN_ALCHEMY_MODEL_TEST") == "1",
    "设置 RUN_ALCHEMY_MODEL_TEST=1 后运行真实 fastembed 模型测试（首次需联网下载模型）",
)
class AlchemyRealModelTests(unittest.TestCase):
    """可选真实模型测试：验证 BAAI/bge-small-zh-v1.5 的语义匹配与长句遗忘。"""

    @classmethod
    def setUpClass(cls):
        patcher = patch.object(alchemy, "matcher", None)
        patcher.start()
        cls.addClassCleanup(patcher.stop)

    def test_real_model_instruction_examples(self):
        cases = {
            "先拿蓝瓶再加金黄甜罐": ["cold", "honey"],
            "不是紫的，帮我拿甜的吧": ["honey"],
            "麻烦了，蓝的再来红的，谢谢": ["cold", "heat"],
            "一寒一热": ["cold", "heat"],
            "倒进冰水和火红药水": ["cold", "heat"],
            "冷液。金黄甜罐。扇火。最初那瓶。": ["cold", "honey", "stoke", "cold"],
            "冷液\n金黄甜罐\n扇火\n最初那瓶": ["cold", "honey", "stoke", "cold"],
        }
        for query, expected in cases.items():
            with self.subTest(query=query):
                self.assertEqual(alchemy.handle(query).get("actions"), expected)

    def test_real_model_matching(self):
        cases = {
            "拿那瓶冰凉凉像雪一样的蓝瓶子": "cold",
            "给我一瓶滚烫的烈焰红液": "heat",
            "香甜金黄色的东西": "honey",
            "幽暗神秘的紫色粉末": "shadow",
            "把炉火扇大一点": "stoke",
        }
        for query, expected in cases.items():
            result = alchemy.handle(query)
            self.assertFalse(result.get("ambiguous"), query)
            self.assertEqual(result.get("actions"), [expected], query)

    def test_real_model_shelf_descriptions_during_seal_over_http(self):
        from app import app

        client = app.test_client()
        data = {"level_id": "alchemy_table", "first_potion": "cold", "first_potion_distance": 1}
        matcher = alchemy.get_matcher()
        for expected, descriptions in SHELF_DESCRIPTIONS.items():
            for text in descriptions:
                with self.subTest(text=text):
                    response = client.post("/api/parse", json={**data, "instruction": text})
                    self.assertEqual(response.status_code, 200)
                    self.assertEqual(response.json.get("actions"), [expected])
                    self.assertEqual(response.json["first_weights"], [0.55])
                    self.assertEqual(response.json["step_scores"], [matcher.match(text)["scores"]])

    def test_real_model_ambiguous_and_rare(self):
        result = alchemy.handle("拿一瓶药水")
        self.assertTrue(result["ambiguous"])
        rare = alchemy.handle("拿冱冽")
        self.assertEqual(rare["actions"], ["cold"])
        matcher = alchemy.get_matcher()
        cosine = cosine_similarity(matcher.embed("拿冱冽"), matcher.potion_vectors["cold"])
        self.assertAlmostEqual(rare["step_scores"][0]["cold"], cosine, places=3)

    def test_real_model_long_sentence_forgetting(self):
        result = alchemy.handle(LONG_SENTENCE)
        self.assertEqual(result["actions"], ["cold", "honey", "stoke", "shadow"])
        self.assertTrue(result["is_forgotten"])
        self.assertEqual(result["forgotten_steps"], [3])

    def test_real_model_short_back_ref(self):
        result = alchemy.handle("拿最初那瓶", {"first_potion": "cold"})
        self.assertEqual(result["actions"], ["cold"])
        self.assertFalse(result["is_forgotten"])


if __name__ == "__main__":
    unittest.main()
