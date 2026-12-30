"""llm_client 健壮性测试：完全离线，mock requests.post，隔离真实 .env 配置。"""

from __future__ import annotations

import unittest
from unittest.mock import patch

import requests

import llm_client
import settings
from tests.support import patch_llm_env, patch_unconfigured_env


class FakeResponse:
    def __init__(self, payload=None, status_code=200, json_error=None, http_error=None):
        self.payload = payload
        self.status_code = status_code
        self._json_error = json_error
        self._http_error = http_error

    def raise_for_status(self):
        if self._http_error is not None:
            if isinstance(self._http_error, requests.HTTPError) and self._http_error.response is None:
                raise requests.HTTPError(str(self._http_error), response=self)
            raise self._http_error

    def json(self):
        if self._json_error is not None:
            raise self._json_error
        return self.payload


def _chat_payload(content):
    return {"choices": [{"message": {"role": "assistant", "content": content}}]}


class LlmClientConfigTests(unittest.TestCase):
    def test_is_configured_true_when_all_present(self):
        with patch_llm_env():
            self.assertTrue(llm_client.is_configured())

    def test_is_configured_false_when_any_missing(self):
        cases = [
            {"LLM_API_KEY": ""},
            {"LLM_BASE_URL": ""},
            {"LLM_MODEL": ""},
        ]
        for overrides in cases:
            with self.subTest(overrides=overrides):
                with patch_llm_env(**overrides):
                    self.assertFalse(llm_client.is_configured())

    def test_placeholder_key_counts_as_unconfigured(self):
        for placeholder in ("your-api-key-here", "<key>", "xxx", "changeme"):
            with self.subTest(placeholder=placeholder):
                with patch_llm_env(LLM_API_KEY=placeholder):
                    self.assertFalse(llm_client.is_configured())

    def test_not_configured_raises_without_network(self):
        with patch_unconfigured_env(), patch.object(llm_client.requests, "post") as post:
            with self.assertRaises(llm_client.LLMNotConfiguredError) as ctx:
                llm_client.call_llm_json("sys", "user")
            post.assert_not_called()
        self.assertTrue(issubclass(llm_client.LLMNotConfiguredError, llm_client.LLMError))
        self.assertEqual(ctx.exception.reason, "not_configured")

    def test_not_configured_covers_all_entrypoints(self):
        with patch_unconfigured_env(), patch.object(llm_client.requests, "post") as post:
            with self.assertRaises(llm_client.LLMNotConfiguredError):
                llm_client.post_chat([{"role": "user", "content": "hi"}])
            with self.assertRaises(llm_client.LLMNotConfiguredError):
                llm_client.call_llm_tools([{"role": "user", "content": "hi"}], [])
            post.assert_not_called()

    def test_error_is_both_runtime_and_value_error(self):
        # 兼容旧调用方 except ValueError / except RuntimeError 的写法。
        self.assertTrue(issubclass(llm_client.LLMError, ValueError))
        self.assertTrue(issubclass(llm_client.LLMError, RuntimeError))

    def test_compat_module_attributes_are_dynamic(self):
        with patch_llm_env(LLM_API_KEY="compat-key", LLM_MODEL="compat-model", LLM_TIMEOUT="7"):
            self.assertEqual(llm_client.API_KEY, "compat-key")
            self.assertEqual(llm_client.BASE_URL, "http://llm.invalid")
            self.assertEqual(llm_client.MODEL, "compat-model")
            self.assertEqual(llm_client.DEFAULT_TIMEOUT, 7.0)
        with patch_unconfigured_env():
            self.assertEqual(llm_client.API_KEY, "")
            self.assertFalse(llm_client.is_configured())
        with self.assertRaises(AttributeError):
            _ = llm_client.NOT_A_REAL_ATTRIBUTE  # type: ignore[attr-defined]


class LlmClientCallTests(unittest.TestCase):
    def setUp(self):
        patcher = patch_llm_env()
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_windows_bundle_uses_direct_transport_without_redirects(self):
        with patch.object(settings, "WINDOWS_BUNDLE", True), \
                patch.object(settings, "get_llm_config", return_value=settings.LLMConfig(
                    "ui-key", settings.DEEPSEEK_URL, settings.DEEPSEEK_FLASH, 12)), \
                patch.object(llm_client.requests, "Session") as factory:
            session = factory.return_value.__enter__.return_value
            session.post.return_value = FakeResponse(_chat_payload('{"ok": true}'))
            self.assertTrue(llm_client.call_llm_json("sys", "user")["ok"])
        self.assertFalse(session.trust_env)
        args, options = session.post.call_args
        self.assertEqual(args[0], "https://api.deepseek.com/chat/completions")
        self.assertEqual(options["headers"]["Authorization"], "Bearer ui-key")
        self.assertEqual(options["json"]["model"], "deepseek-flash")
        self.assertFalse(options["allow_redirects"])

    def test_happy_path_sends_openai_payload(self):
        response = FakeResponse(_chat_payload('{"intent": "sort"}'))
        with patch.object(llm_client.requests, "post", return_value=response) as post:
            result = llm_client.call_llm_json("system prompt", "user text")

        self.assertEqual(result, {"intent": "sort"})
        post.assert_called_once()
        args, kwargs = post.call_args
        self.assertEqual(args[0], "http://llm.invalid/chat/completions")
        self.assertEqual(kwargs["headers"]["Authorization"], "Bearer test-key")
        body = kwargs["json"]
        self.assertEqual(body["model"], "test-model")
        self.assertEqual(body["temperature"], 0)
        self.assertEqual(body["thinking"], {"type": "disabled"})
        self.assertEqual(
            body["messages"],
            [
                {"role": "system", "content": "system prompt"},
                {"role": "user", "content": "user text"},
            ],
        )
        self.assertEqual(kwargs["timeout"], settings.DEFAULT_LLM_TIMEOUT)
        self.assertNotIn("max_tokens", body)
        self.assertNotIn("tools", body)

    def test_timeout_and_max_tokens_overrides(self):
        response = FakeResponse(_chat_payload('{"ok": true}'))
        with patch.object(llm_client.requests, "post", return_value=response) as post:
            llm_client.call_llm_json("s", "u", timeout=3.5, max_tokens=99)
        kwargs = post.call_args.kwargs
        self.assertEqual(kwargs["timeout"], 3.5)
        self.assertEqual(kwargs["json"]["max_tokens"], 99)

    def test_effective_timeout_respects_global_stage_cap_and_hard_limit(self):
        response = FakeResponse(_chat_payload('{"ok": true}'))
        cases = [
            ({}, 8.0, 8.0),  # 关卡上限 8s
            ({"LLM_TIMEOUT": "6"}, 8.0, 6.0),  # 全局 6s 更小
            ({"LLM_TIMEOUT": "20"}, 8.0, 8.0),  # 全局 20s 被 clamp 到 14，但关卡上限 8 更小
            ({"LLM_TIMEOUT": "20"}, 10.0, 10.0),
            ({"LLM_TIMEOUT": "20"}, None, 14.0),  # 无关卡上限 -> clamp 14（< 客户端 15s）
            ({"LLM_TIMEOUT": "7"}, None, 7.0),
        ]
        for overrides, cap, expected in cases:
            with self.subTest(overrides=overrides, cap=cap):
                with patch_llm_env(**overrides), patch.object(
                    llm_client.requests, "post", return_value=response
                ) as post:
                    llm_client.call_llm_json("s", "u", timeout=cap)
                self.assertEqual(post.call_args.kwargs["timeout"], expected)

    def test_timeout_follows_patched_llm_config(self):
        # 测试可 patch settings.get_llm_config；超时取自该配置而非另行读取环境变量。
        custom = settings.LLMConfig(
            api_key="k", base_url="http://llm.invalid", model="m", timeout=5.0
        )
        response = FakeResponse(_chat_payload('{"ok": true}'))
        with patch.object(settings, "get_llm_config", return_value=custom), patch.object(
            llm_client.requests, "post", return_value=response
        ) as post:
            llm_client.call_llm_json("s", "u", timeout=8.0)
        self.assertEqual(post.call_args.kwargs["timeout"], 5.0)

    def test_post_chat_returns_full_completion_payload(self):
        payload = _chat_payload('{"a": 1}')
        with patch.object(llm_client.requests, "post", return_value=FakeResponse(payload)) as post:
            result = llm_client.post_chat([{"role": "user", "content": "hi"}])
        self.assertEqual(result, payload)
        self.assertEqual(post.call_args.kwargs["json"]["messages"], [{"role": "user", "content": "hi"}])

    def test_call_llm_tools_sends_tools_and_returns_message(self):
        message = {
            "role": "assistant",
            "content": "",
            "tool_calls": [
                {"id": "call_1", "type": "function", "function": {"name": "ring_bell", "arguments": "{}"}}
            ],
        }
        payload = {"choices": [{"message": message}]}
        tools = [{"type": "function", "function": {"name": "ring_bell", "parameters": {"type": "object"}}}]
        with patch.object(llm_client.requests, "post", return_value=FakeResponse(payload)) as post:
            result = llm_client.call_llm_tools(
                [{"role": "system", "content": "s"}, {"role": "user", "content": "u"}],
                tools,
                timeout=8.0,
                max_tokens=160,
            )
        self.assertEqual(result, message)
        kwargs = post.call_args.kwargs
        body = kwargs["json"]
        self.assertEqual(body["tools"], tools)
        self.assertEqual(body["max_tokens"], 160)
        self.assertEqual(body["thinking"], {"type": "disabled"})
        self.assertEqual(kwargs["timeout"], 8.0)

    def test_call_llm_tools_without_tool_calls_returns_message(self):
        payload = {"choices": [{"message": {"role": "assistant", "content": "我直接布置吧"}}]}
        with patch.object(llm_client.requests, "post", return_value=FakeResponse(payload)):
            message = llm_client.call_llm_tools([{"role": "user", "content": "hi"}], [])
        self.assertEqual(message, {"role": "assistant", "content": "我直接布置吧"})

    def test_json_fence_and_extra_prose_are_tolerated(self):
        cases = [
            '```json\n{"intent": "charge", "level": 6}\n```',
            '```\n{"intent": "charge", "level": 1}\n```',
            '解析结果如下：\n{"intent": "clarify", "question": "缺读数"}\n请查收。',
            '```json\n{"intent": "charge", "level": 6}\n```\n以上。',
        ]
        expected = [
            {"intent": "charge", "level": 6},
            {"intent": "charge", "level": 1},
            {"intent": "clarify", "question": "缺读数"},
            {"intent": "charge", "level": 6},
        ]
        for content, want in zip(cases, expected):
            with patch.object(
                llm_client.requests, "post", return_value=FakeResponse(_chat_payload(content))
            ):
                self.assertEqual(llm_client.call_llm_json("s", "u"), want)

    def test_http_error_is_wrapped_with_reason_status_and_hides_key(self):
        response = FakeResponse(status_code=500, http_error=requests.HTTPError("500 Server Error"))
        with patch.object(llm_client.requests, "post", return_value=response):
            with self.assertRaises(llm_client.LLMError) as ctx:
                llm_client.call_llm_json("s", "u")
        error = ctx.exception
        self.assertIn("HTTPError", str(error))
        self.assertIn("HTTP 500", str(error))
        self.assertEqual(error.reason, "http_error")
        self.assertEqual(error.http_status, 500)
        self.assertNotIn("test-key", str(error))

    def test_http_error_without_response_still_wrapped(self):
        response = FakeResponse(http_error=requests.HTTPError("503 Service Unavailable"))
        with patch.object(llm_client.requests, "post", return_value=response):
            with self.assertRaises(llm_client.LLMError) as ctx:
                llm_client.call_llm_json("s", "u")
        self.assertEqual(ctx.exception.reason, "http_error")
        self.assertIn("HTTPError", str(ctx.exception))

    def test_network_timeout_is_wrapped_with_reason(self):
        with patch.object(llm_client.requests, "post", side_effect=requests.Timeout("slow")):
            with self.assertRaises(llm_client.LLMError) as ctx:
                llm_client.call_llm_json("s", "u")
        self.assertIn("Timeout", str(ctx.exception))
        self.assertEqual(ctx.exception.reason, "timeout")
        self.assertNotIn("test-key", str(ctx.exception))

    def test_connection_error_is_wrapped_with_reason(self):
        with patch.object(
            llm_client.requests, "post", side_effect=requests.ConnectionError("refused")
        ):
            with self.assertRaises(llm_client.LLMError) as ctx:
                llm_client.call_llm_json("s", "u")
        self.assertEqual(ctx.exception.reason, "network")
        self.assertIn("ConnectionError", str(ctx.exception))

    def test_non_json_http_body_is_wrapped(self):
        response = FakeResponse(json_error=ValueError("not json"))
        with patch.object(llm_client.requests, "post", return_value=response):
            with self.assertRaises(llm_client.LLMError) as ctx:
                llm_client.call_llm_json("s", "u")
        self.assertEqual(ctx.exception.reason, "invalid_response")

    def test_non_dict_http_body_is_wrapped(self):
        response = FakeResponse(payload=["not", "a", "dict"])
        with patch.object(llm_client.requests, "post", return_value=response):
            with self.assertRaises(llm_client.LLMError) as ctx:
                llm_client.call_llm_json("s", "u")
        self.assertEqual(ctx.exception.reason, "invalid_response")

    def test_malformed_payload_is_wrapped(self):
        for payload in ({}, {"choices": []}, {"choices": [{}]}, {"choices": [{"message": {}}]}):
            with self.subTest(payload=payload):
                with patch.object(
                    llm_client.requests, "post", return_value=FakeResponse(payload)
                ):
                    with self.assertRaises(llm_client.LLMError):
                        llm_client.call_llm_json("s", "u")

    def test_malformed_tool_payload_is_wrapped(self):
        for payload in ({}, {"choices": []}, {"choices": [{}]}, {"choices": [{"message": []}]}, {"choices": "x"}):
            with self.subTest(payload=payload):
                with patch.object(
                    llm_client.requests, "post", return_value=FakeResponse(payload)
                ):
                    with self.assertRaises(llm_client.LLMError) as ctx:
                        llm_client.call_llm_tools([{"role": "user", "content": "hi"}], [])
                self.assertEqual(ctx.exception.reason, "invalid_response")

    def test_invalid_json_content_is_wrapped(self):
        for content in ("不是 JSON", "", "```json\n{bad}\n```", '["a list"]', None, 123):
            with self.subTest(content=content):
                with patch.object(
                    llm_client.requests, "post", return_value=FakeResponse(_chat_payload(content))
                ):
                    with self.assertRaises(llm_client.LLMError) as ctx:
                        llm_client.call_llm_json("s", "u")
                self.assertEqual(ctx.exception.reason, "invalid_json")

    def test_dict_content_is_accepted(self):
        content = {"intent": "sort", "color_order": ["R", "B", "G"]}
        with patch.object(
            llm_client.requests, "post", return_value=FakeResponse(_chat_payload(content))
        ):
            self.assertEqual(llm_client.call_llm_json("s", "u"), content)


if __name__ == "__main__":
    unittest.main()
