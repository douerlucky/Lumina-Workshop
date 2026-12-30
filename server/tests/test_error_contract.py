"""统一错误契约与输入校验的路由级测试（Flask test client，完全离线）。

覆盖：400 JSON（通用/各关域校验）、503 JSON（第 2/3/4/6 关模型或匹配器不可用）、
500 JSON（未知异常不再 HTML）、404/405 JSON、中文不转义、第 5 关语义 200 降级。
"""

from __future__ import annotations

import json
import logging
import unittest
from unittest.mock import patch

import requests

import app as app_module
import llm_client
from stages.alchemy_table import parser as alchemy_parser
from tests.support import patch_llm_env, patch_unconfigured_env

# 本文件会故意触发异常路径；避免预期日志干扰 unittest 输出（assertLogs 仍可捕获）。
for _logger_name in ("app", "stages"):
    logging.getLogger(_logger_name).addHandler(logging.NullHandler())


class FakeResponse:
    def __init__(self, payload=None, status_code=200, http_error=None, json_error=None):
        self.payload = payload
        self.status_code = status_code
        self.http_error = http_error
        self.json_error = json_error

    def raise_for_status(self):
        if self.http_error is not None:
            if isinstance(self.http_error, requests.HTTPError) and self.http_error.response is None:
                raise requests.HTTPError(str(self.http_error), response=self)
            raise self.http_error

    def json(self):
        if self.json_error is not None:
            raise self.json_error
        return self.payload


def full_grid():
    return [
        {"row_index": row, "col_index": col, "herb": "星蓝花", "state": "枯萎"}
        for row in range(6)
        for col in range(6)
    ]


def chat_content(content):
    return {"choices": [{"message": {"role": "assistant", "content": content}}]}


class ErrorContractBase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = app_module.app.test_client()

    def post(self, payload):
        return self.client.post("/api/parse", json=payload)

    def assert_error(self, response, status, code, fragment=None):
        self.assertEqual(response.status_code, status, response.get_data(as_text=True))
        self.assertTrue(response.is_json, response.get_data(as_text=True))
        body = response.get_json()
        self.assertIsInstance(body, dict)
        self.assertEqual(set(body), {"error", "code"})
        self.assertEqual(body["code"], code)
        self.assertIsInstance(body["error"], str)
        self.assertTrue(body["error"].strip())
        if fragment is not None:
            self.assertIn(fragment, body["error"])
        return body


class RequestValidationTests(ErrorContractBase):
    def test_bad_body_is_400_json(self):
        for kwargs in (
            {"data": "not json", "content_type": "text/plain"},
            {"json": ["a", "list"]},
            {"json": "just a string"},
            {"json": 123},
        ):
            with self.subTest(kwargs=kwargs):
                response = self.client.post("/api/parse", **kwargs)
                self.assert_error(response, 400, "bad_request", "JSON 对象")

    def test_unknown_level_is_400_json(self):
        for level_id in ("nope", 3, None, ["swan_lake"]):
            with self.subTest(level_id=level_id):
                response = self.post({"level_id": level_id, "instruction": "x"})
                self.assert_error(response, 400, "bad_request", "未知关卡")

    def test_missing_or_blank_instruction_is_400_json(self):
        for payload in (
            {"level_id": "swan_lake"},
            {"level_id": "swan_lake", "instruction": "   "},
            {"level_id": "swan_lake", "instruction": 123},
            {"level_id": "swan_lake", "instruction": None},
        ):
            with self.subTest(payload=payload):
                response = self.post(payload)
                self.assert_error(response, 400, "bad_request", "请输入灯灵指令")

    def test_app_hard_instruction_limit(self):
        response = self.post({"level_id": "swan_lake", "instruction": "字" * 1001, "mode": "fmm"})
        self.assert_error(response, 400, "bad_request", "1000")

        fake = lambda instruction, data: {"ok": True}  # noqa: E731
        with patch.dict(app_module.STAGES, {"swan_lake": fake}):
            response = self.post({"level_id": "swan_lake", "instruction": "字" * 1000})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.get_json(), {"ok": True})

    def test_per_stage_instruction_limits(self):
        cases = [
            ("swan_lake", 200, {"mode": "fmm"}),
            ("alchemy_table", 200, {}),
            ("ruin", 300, {}),
            ("flower_garden", 500, {"grid": full_grid()}),
            ("starlight_festival", 500, {"tool_history": []}),
        ]
        for level_id, limit, extra in cases:
            with self.subTest(level_id=level_id):
                payload = {"level_id": level_id, "instruction": "字" * (limit + 1), **extra}
                response = self.post(payload)
                self.assert_error(response, 400, "bad_request", f"最多 {limit} 字")

    def test_context_archive_keeps_semantic_200_for_invalid_input(self):
        # 第 5 关的输入非法是语义追问（200 clarify），不是 400 错误信封。
        cases = [
            {"level_id": "context_archive", "instruction": "充" * 201, "pages": [], "phase": 0},
            {"level_id": "context_archive", "instruction": "能充多少充多少", "pages": "bad", "phase": 0},
            {"level_id": "context_archive", "instruction": "能充多少充多少", "pages": [], "phase": 2},
        ]
        for payload in cases:
            with self.subTest(payload=str(payload)[:60]):
                response = self.post(payload)
                self.assertEqual(response.status_code, 200)
                body = response.get_json()
                self.assertEqual(body["intent"], "clarify")
                self.assertTrue(body["question"])
                self.assertNotIn("code", body)
                self.assertNotIn("error", body)

    def test_unknown_route_and_method_return_json(self):
        response = self.client.get("/api/nope")
        self.assert_error(response, 404, "bad_request")
        self.assertNotIn("<html", response.get_data(as_text=True).lower())

        response = self.client.get("/api/parse")
        self.assert_error(response, 405, "bad_request")
        self.assertNotIn("<html", response.get_data(as_text=True).lower())

    def test_chinese_is_not_ascii_escaped(self):
        response = self.post({"level_id": "nope", "instruction": "x"})
        text = response.get_data(as_text=True)
        self.assertIn("未知关卡。", text)
        self.assertNotIn("\\u672a", text)


class DomainValidationRouteTests(ErrorContractBase):
    def test_swan_invalid_mode_is_400(self):
        response = self.post({"level_id": "swan_lake", "instruction": "呼唤白天鹅", "mode": "bogus"})
        self.assert_error(response, 400, "bad_request", "mode")

    def test_alchemy_invalid_first_potion_is_400_without_loading_model(self):
        with patch.object(alchemy_parser, "matcher", None), patch.object(
            alchemy_parser, "PotionMatcher"
        ) as matcher_cls:
            response = self.post(
                {
                    "level_id": "alchemy_table",
                    "instruction": "拿最初那瓶",
                    "first_potion": "mystery",
                }
            )
        self.assert_error(response, 400, "bad_request", "first_potion")
        matcher_cls.assert_not_called()

    def test_flower_malformed_grid_is_400_not_500(self):
        bad_grids = [
            "not a list",
            {"grid": True},
            [{"row_index": 0, "col_index": 0, "herb": "星蓝花", "state": "枯萎"}],
            [{"row_index": 0, "col_index": 0, "herb": "星蓝花", "state": "枯萎"}] * 36,
            full_grid()[:35],
            [{"row_index": 0, "col_index": 0}] + full_grid()[1:],
            [{"row_index": 9, "col_index": 0, "herb": "星蓝花", "state": "枯萎"}] + full_grid()[1:],
        ]
        with patch.object(llm_client.requests, "post") as post:
            for grid in bad_grids:
                with self.subTest(grid=str(grid)[:60]):
                    response = self.post(
                        {"level_id": "flower_garden", "instruction": "给第1行浇水", "grid": grid}
                    )
                    self.assert_error(response, 400, "bad_request", "grid")
                    self.assertNotIn("<html", response.get_data(as_text=True).lower())
        post.assert_not_called()

    def test_starlight_malformed_history_or_blind_is_400(self):
        cases = [
            {"tool_history": "bad"},
            {"tool_history": {"tool": "sweep_leaves"}},
            {"tool_history": [{"tool": "unknown", "args": {}, "result": {}}]},
            {"tool_history": [{"tool": ["sweep_leaves"], "args": {}, "result": {}}]},
            {"tool_history": [{"tool": {"name": "sweep_leaves"}, "args": {}, "result": {}}]},
            {"tool_history": [], "blind": "true"},
        ]
        with patch.object(llm_client.requests, "post") as post:
            for extra in cases:
                with self.subTest(extra=str(extra)[:60]):
                    response = self.post(
                        {"level_id": "starlight_festival", "instruction": "筹办星灯节", **extra}
                    )
                    self.assert_error(response, 400, "bad_request")
        post.assert_not_called()


class ServiceUnavailableTests(ErrorContractBase):
    def test_llm_error_and_unavailable_error_return_503_json(self):
        from errors import UnavailableError
        from llm_client import LLMError

        cases = [
            (LLMError("在线灯灵请求超时（Timeout，12s）。", reason="timeout"), "超时"),
            (LLMError("在线灯灵服务返回错误（HTTPError，HTTP 500）。", reason="http_error"), "HTTP 500"),
            (UnavailableError("第 2 关的语义模型暂时不可用。"), "语义模型"),
        ]
        for error, fragment in cases:
            with self.subTest(error=type(error).__name__):
                def boom(instruction, data, _error=error):
                    raise _error

                with patch.dict(app_module.STAGES, {"ruin": boom}):
                    response = self.post({"level_id": "ruin", "instruction": "x"})
                self.assert_error(response, 503, "unavailable", fragment)

    def test_alchemy_matcher_unavailable_returns_503_json(self):
        with patch.object(alchemy_parser, "matcher", None), patch.object(
            alchemy_parser, "PotionMatcher", side_effect=RuntimeError("model unavailable")
        ):
            response = self.post(
                {"level_id": "alchemy_table", "instruction": "拿那瓶冰凉的蓝瓶子"}
            )
        body = self.assert_error(response, 503, "unavailable", "语义模型")
        self.assertEqual(body["error"], alchemy_parser.MATCHER_ERROR)

    def test_ruin_llm_failure_returns_503_json(self):
        with patch_llm_env(), patch.object(
            llm_client.requests, "post", side_effect=requests.Timeout("slow")
        ) as post:
            response = self.post(
                {"level_id": "ruin", "instruction": "先红、再蓝、最后绿。同色从小到大"}
            )
        post.assert_called_once()
        body = self.assert_error(response, 503, "unavailable", "超时")
        self.assertIn("Timeout", body["error"])
        self.assertNotIn("test-key", body["error"])

    def test_flower_llm_http_failure_and_invalid_steps_return_503_json(self):
        grid = full_grid()
        with patch_llm_env(), patch.object(
            llm_client.requests, "post",
            return_value=FakeResponse(status_code=500, http_error=requests.HTTPError("500")),
        ):
            response = self.post(
                {"level_id": "flower_garden", "instruction": "给第1行浇水", "grid": grid}
            )
        self.assert_error(response, 503, "unavailable", "HTTP 500")

        bad_model_output = json.dumps(
            {"intent": "operate", "steps": [{"action": "dance", "cells": [[0, 0]]}]},
            ensure_ascii=False,
        )
        with patch_llm_env(), patch.object(
            llm_client.requests, "post", return_value=FakeResponse(chat_content(bad_model_output))
        ):
            response = self.post(
                {"level_id": "flower_garden", "instruction": "给第1行浇水", "grid": grid}
            )
        self.assert_error(response, 503, "unavailable", "动作")

    def test_starlight_unconfigured_returns_503_json_without_http(self):
        with patch_unconfigured_env(), patch.object(llm_client.requests, "post") as post:
            response = self.post(
                {
                    "level_id": "starlight_festival",
                    "instruction": "筹办星灯节",
                    "tool_history": [],
                }
            )
        post.assert_not_called()
        body = self.assert_error(response, 503, "unavailable", "未配置在线灯灵")
        self.assertNotIn("test-key", body["error"])

    def test_starlight_timeout_returns_503_json(self):
        with patch_llm_env(), patch.object(
            llm_client.requests, "post", side_effect=requests.Timeout("slow")
        ) as post:
            response = self.post(
                {
                    "level_id": "starlight_festival",
                    "instruction": "筹办星灯节",
                    "tool_history": [],
                }
            )
        post.assert_called_once()
        self.assertEqual(post.call_args.kwargs["timeout"], 8.0)
        body = self.assert_error(response, 503, "unavailable")
        self.assertIn("Timeout", body["error"])

    def test_starlight_invalid_tool_output_returns_503_json(self):
        for payload in (
            {"choices": [{"message": {"content": "我直接布置吧"}}]},
            {"choices": [{"message": {"tool_calls": []}}]},
            {"choices": [{"message": {"tool_calls": [{"function": {"name": "talk_to_npc", "arguments": "{bad"}}]}}]},
            {"choices": [{"message": {"tool_calls": [{"function": {"name": "unknown_tool", "arguments": "{}"}}]}}]},
        ):
            with self.subTest(payload=str(payload)[:80]):
                with patch_llm_env(), patch.object(
                    llm_client.requests, "post", return_value=FakeResponse(payload)
                ):
                    response = self.post(
                        {
                            "level_id": "starlight_festival",
                            "instruction": "筹办星灯节",
                            "tool_history": [],
                        }
                    )
                self.assert_error(response, 503, "unavailable", "在线灯灵")

    def test_starlight_valid_tool_returns_200(self):
        payload = {
            "choices": [
                {
                    "message": {
                        "tool_calls": [
                            {
                                "id": "call_1",
                                "type": "function",
                                "function": {"name": "ring_bell", "arguments": "{}"},
                            }
                        ]
                    }
                }
            ]
        }
        with patch_llm_env(), patch.object(
            llm_client.requests, "post", return_value=FakeResponse(payload)
        ):
            response = self.post(
                {
                    "level_id": "starlight_festival",
                    "instruction": "筹办星灯节",
                    "tool_history": [],
                }
            )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.get_json(), {"tool": "ring_bell", "args": {}})


class UnexpectedErrorTests(ErrorContractBase):
    def test_unexpected_exception_returns_500_json_and_logs(self):
        def boom(instruction, data):
            raise RuntimeError("secret internal detail")

        with patch.dict(app_module.STAGES, {"ruin": boom}):
            with self.assertLogs("app", level="ERROR") as logs:
                response = self.post({"level_id": "ruin", "instruction": "x"})
        text = response.get_data(as_text=True)
        body = self.assert_error(response, 500, "internal_error")
        self.assertEqual(body["error"], app_module.INTERNAL_ERROR_MESSAGE)
        self.assertNotIn("secret internal detail", text)
        self.assertNotIn("<html", text.lower())
        self.assertTrue(any("RuntimeError" in message for message in logs.output))

    def test_llm_errors_log_without_secret(self):
        from llm_client import LLMError

        def boom(instruction, data):
            raise LLMError("在线灯灵请求失败（HTTPError）。", reason="http_error")

        with patch.dict(app_module.STAGES, {"ruin": boom}):
            with self.assertLogs("app", level="WARNING") as logs:
                response = self.post({"level_id": "ruin", "instruction": "x"})
        self.assertEqual(response.status_code, 503)
        self.assertTrue(any("http_error" in message for message in logs.output))

    def test_health_contract_unchanged(self):
        response = self.client.get("/health")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.get_json(), {"ok": True})


if __name__ == "__main__":
    unittest.main()
