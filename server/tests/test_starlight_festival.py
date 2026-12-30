"""第 6 关 starlight_festival：9 工具校验、history>=18 边界、ReAct 消息与盲调基线（mock HTTP）。"""

import json
import unittest
from unittest.mock import patch

import requests

import llm_client
from stages.starlight_festival import parser as festival
from errors import BadRequestError
from llm_client import LLMError, LLMNotConfiguredError
from tests.support import patch_llm_env, patch_unconfigured_env

ALL_TOOLS = {
    "read_notice_board",
    "read_tool_manual",
    "talk_to_npc",
    "read_scattered_note",
    "sweep_leaves",
    "light_lantern",
    "dry_wick",
    "place_flowers",
    "ring_bell",
}
BLIND_TOOLS = {"sweep_leaves", "light_lantern", "dry_wick", "place_flowers", "ring_bell"}


class FakeResponse:
    def __init__(self, payload=None, http_error=None, json_error=None):
        self.payload = payload
        self.http_error = http_error
        self.json_error = json_error

    def raise_for_status(self):
        if self.http_error is not None:
            raise self.http_error

    def json(self):
        if self.json_error is not None:
            raise self.json_error
        return self.payload


def tool_response(name, args):
    return {
        "choices": [
            {
                "message": {
                    "tool_calls": [
                        {
                            "id": "call_test",
                            "type": "function",
                            "function": {
                                "name": name,
                                "arguments": json.dumps(args, ensure_ascii=False),
                            },
                        }
                    ]
                }
            }
        ]
    }


def raw_tool_response(name, raw_args, count=1):
    calls = [
        {
            "id": f"call_test_{i}",
            "type": "function",
            "function": {"name": name, "arguments": raw_args},
        }
        for i in range(count)
    ]
    return {"choices": [{"message": {"tool_calls": calls}}]}


def history_steps(count):
    steps = []
    for i in range(count):
        if i % 2 == 0:
            steps.append({"tool": "read_notice_board", "args": {}, "result": {"ok": True}})
        else:
            steps.append(
                {
                    "tool": "talk_to_npc",
                    "args": {"npc": "goose"},
                    "result": {"ok": True, "trusted": False, "text": "大鹅的传闻"},
                }
            )
    return steps


def blind_history_steps(count):
    steps = []
    for i in range(count):
        if i % 2 == 0:
            steps.append({"tool": "sweep_leaves", "args": {}, "result": {"ok": True}})
        else:
            steps.append(
                {
                    "tool": "light_lantern",
                    "args": {"slot": "left", "code": "LUNA"},
                    "result": {"ok": True, "message": "左灯已点亮"},
                }
            )
    return steps


_UNSET = object()


class FestivalTestBase(unittest.TestCase):
    def setUp(self):
        # 隔离真实 server/.env：统一通过 settings/环境变量提供测试用 LLM 配置。
        env_patcher = patch_llm_env()
        env_patcher.start()
        self.addCleanup(env_patcher.stop)

    def handle(self, instruction="灯灵，筹备星灯节。", data=_UNSET, response=None, post_side_effect=None):
        if data is _UNSET:
            data = {"tool_history": []}
        if post_side_effect is not None:
            post_kwargs = {"side_effect": post_side_effect}
        else:
            if response is not None and not hasattr(response, "raise_for_status"):
                response = FakeResponse(response)
            post_kwargs = {"return_value": response}
        with patch.object(llm_client.requests, "post", **post_kwargs) as post:
            result = festival.handle(instruction, data)
        return result, post


class ToolSchemaTests(unittest.TestCase):
    def test_tool_set_and_new_enums(self):
        self.assertEqual(set(festival.TOOLS), ALL_TOOLS)
        self.assertEqual(len(festival.TOOLS), 9)
        self.assertEqual(festival.TOOLS["talk_to_npc"][1], {"npc": {"type": "string", "enum": ["lamp_elder", "goose"]}})
        self.assertEqual(
            festival.TOOLS["read_scattered_note"][1],
            {"note": {"type": "string", "enum": ["manual_scrap", "gossip_note", "care_tip"]}},
        )
        self.assertEqual(festival.TOOLS["light_lantern"][1]["slot"]["enum"], ["left", "center", "right"])

    def test_functions_match_tools_and_schema(self):
        names = [item["function"]["name"] for item in festival.FUNCTIONS]
        self.assertEqual(set(names), ALL_TOOLS)
        self.assertEqual(len(names), 9)
        for item in festival.FUNCTIONS:
            function = item["function"]
            self.assertEqual(item["type"], "function")
            self.assertTrue(function["description"])
            parameters = function["parameters"]
            self.assertEqual(parameters["type"], "object")
            self.assertEqual(parameters["required"], list(parameters["properties"]))
            self.assertFalse(parameters["additionalProperties"])
            for spec in parameters["properties"].values():
                self.assertEqual(spec["type"], "string")

    def test_valid_calls(self):
        valid = [
            ("read_notice_board", {}),
            ("read_tool_manual", {}),
            ("talk_to_npc", {"npc": "lamp_elder"}),
            ("talk_to_npc", {"npc": "goose"}),
            ("read_scattered_note", {"note": "manual_scrap"}),
            ("read_scattered_note", {"note": "gossip_note"}),
            ("read_scattered_note", {"note": "care_tip"}),
            ("sweep_leaves", {}),
            ("light_lantern", {"slot": "left", "code": "LUNA"}),
            ("light_lantern", {"slot": "center", "code": "SOL"}),
            ("dry_wick", {"slot": "right"}),
            ("place_flowers", {"flower": "星蓝花"}),
            ("ring_bell", {}),
        ]
        for tool, args in valid:
            with self.subTest(tool=tool, args=args):
                self.assertTrue(festival._valid_call(tool, args))

    def test_invalid_calls(self):
        invalid = [
            ("unknown_tool", {}),
            (None, {}),
            ("talk_to_npc", {}),
            ("talk_to_npc", {"npc": "blacksmith"}),
            ("talk_to_npc", {"npc": "goose", "extra": "x"}),
            ("talk_to_npc", {"npc": 1}),
            ("talk_to_npc", {"npc": "x" * 25}),
            ("read_scattered_note", {}),
            ("read_scattered_note", {"note": "gossip"}),
            ("read_scattered_note", {"note": "manual_scrap", "extra": "x"}),
            ("light_lantern", {"slot": "top", "code": "LUNA"}),
            ("light_lantern", {"slot": "left"}),
            ("light_lantern", {"slot": "left", "code": "x" * 25}),
            ("light_lantern", {"slot": "left", "code": "LUNA", "extra": "x"}),
            ("dry_wick", {"slot": "top"}),
            ("place_flowers", {"flower": 5}),
            ("place_flowers", {"flower": "花" * 25}),
            ("read_notice_board", {"x": "y"}),
            ("ring_bell", []),
            ("ring_bell", "not a dict"),
        ]
        for tool, args in invalid:
            with self.subTest(tool=tool, args=args):
                self.assertFalse(festival._valid_call(tool, args))


class MessageBuildingTests(unittest.TestCase):
    def test_messages_include_system_user_and_tool_pairs(self):
        history = [
            {"tool": "read_notice_board", "args": {}, "result": {"ok": True, "notices": [{"sealed": True}]}},
            {"tool": "talk_to_npc", "args": {"npc": "lamp_elder"}, "result": {"ok": True, "trusted": True, "text": "先扫落叶"}},
        ]
        messages = festival._messages("筹办星灯节", history)
        self.assertEqual(len(messages), 6)
        self.assertEqual(messages[0], {"role": "system", "content": festival.SYSTEM})
        self.assertEqual(messages[1], {"role": "user", "content": "筹办星灯节"})
        self.assertEqual(messages[2]["role"], "assistant")
        self.assertEqual(messages[2]["tool_calls"][0]["id"], "call_festival_0")
        self.assertEqual(messages[2]["tool_calls"][0]["function"]["name"], "read_notice_board")
        self.assertEqual(messages[2]["tool_calls"][0]["function"]["arguments"], "{}")
        self.assertEqual(messages[3]["role"], "tool")
        self.assertEqual(messages[3]["tool_call_id"], "call_festival_0")
        self.assertEqual(json.loads(messages[3]["content"]), {"ok": True, "notices": [{"sealed": True}]})
        self.assertEqual(messages[4]["tool_calls"][0]["function"]["name"], "talk_to_npc")
        self.assertEqual(messages[4]["tool_calls"][0]["function"]["arguments"], '{"npc": "lamp_elder"}')
        self.assertEqual(messages[5]["tool_call_id"], "call_festival_1")

    def test_messages_reject_bad_history(self):
        bad_histories = [
            ["not a dict"],
            [{"tool": "unknown", "args": {}, "result": {}}],
            [{"tool": "talk_to_npc", "args": {"npc": "blacksmith"}, "result": {}}],
            [{"tool": "read_notice_board", "args": {"x": "y"}, "result": {}}],
            [{"tool": "read_notice_board", "args": {}, "result": "not dict"}],
            [{"tool": "read_notice_board", "args": {}, "result": {"text": "x" * 2001}}],
            [{"tool": "read_notice_board"}],
        ]
        for history in bad_histories:
            with self.subTest(history=str(history)[:60]):
                with self.assertRaises(ValueError):
                    festival._messages("筹办星灯节", history)

    def test_messages_allowed_tools_restriction(self):
        history = [{"tool": "read_notice_board", "args": {}, "result": {"ok": True}}]
        with self.assertRaises(ValueError):
            festival._messages("筹办", history, system=festival.BLIND_SYSTEM, allowed_tools=festival.BLIND_TOOLS)
        ok = festival._messages(
            "筹办",
            [{"tool": "sweep_leaves", "args": {}, "result": {"ok": True}}],
            system=festival.BLIND_SYSTEM,
            allowed_tools=festival.BLIND_TOOLS,
        )
        self.assertEqual(ok[0]["content"], festival.BLIND_SYSTEM)


class PromptContentTests(unittest.TestCase):
    def test_normal_prompt_mentions_new_tools_and_trust_rules(self):
        prompt = festival.SYSTEM
        for keyword in (
            "talk_to_npc",
            "read_scattered_note",
            "lamp_elder",
            "goose",
            "manual_scrap",
            "gossip_note",
            "care_tip",
            "sealed",
            "ring_bell",
            "dry_wick",
            "手册残页",
            "灯灵长老",
            "大鹅",
            "盖章公告",
            "场景数据",
        ):
            self.assertIn(keyword, prompt)
        self.assertNotIn("盲调", prompt)

    def test_blind_prompt_is_separate_and_mentions_only_blind_tools(self):
        prompt = festival.BLIND_SYSTEM
        self.assertNotEqual(prompt, festival.SYSTEM)
        self.assertIn("盲调", prompt)
        for tool in BLIND_TOOLS:
            self.assertIn(tool, prompt)
        for tool in ("read_notice_board", "read_tool_manual", "talk_to_npc", "read_scattered_note"):
            self.assertNotIn(tool, prompt)


class HandleValidationTests(FestivalTestBase):
    def test_missing_config_raises_not_configured_without_http(self):
        with patch_unconfigured_env(), patch.object(llm_client.requests, "post") as post:
            with self.assertRaises(LLMNotConfiguredError) as ctx:
                festival.handle("筹办星灯节", {"tool_history": []})
        post.assert_not_called()
        self.assertIn("未配置在线灯灵", str(ctx.exception))
        self.assertEqual(ctx.exception.reason, "not_configured")

    def test_placeholder_key_counts_as_not_configured(self):
        with patch_llm_env(LLM_API_KEY="your-api-key-here"), patch.object(
            llm_client.requests, "post"
        ) as post:
            with self.assertRaises(LLMNotConfiguredError):
                festival.handle("筹办星灯节", {"tool_history": []})
        post.assert_not_called()

    def test_instruction_validation(self):
        for instruction in ("", "   ", 123, None):
            with self.subTest(instruction=str(instruction)[:20]):
                with self.assertRaises(BadRequestError) as ctx:
                    self.handle(instruction=instruction, response=tool_response("sweep_leaves", {}))
                self.assertEqual(str(ctx.exception), "请输入灯灵指令。")

        with self.assertRaises(BadRequestError) as ctx:
            self.handle(instruction="字" * 501, response=tool_response("sweep_leaves", {}))
        self.assertEqual(str(ctx.exception), "指令过长，最多 500 字。")

        result, post = self.handle(instruction="字" * 500, response=tool_response("sweep_leaves", {}))
        self.assertEqual(result, {"tool": "sweep_leaves", "args": {}})
        post.assert_called_once()

    def test_history_must_be_list(self):
        for history in ("not a list", {"tool": "sweep_leaves"}, 5):
            with self.subTest(history=history):
                with self.assertRaises(BadRequestError) as ctx:
                    self.handle(
                        data={"tool_history": history}, response=tool_response("sweep_leaves", {})
                    )
                self.assertEqual(str(ctx.exception), "委托工具轮数超出范围。")

    def test_blind_must_be_bool(self):
        for blind in ("true", 1, 0, None, [True]):
            with self.subTest(blind=blind):
                with self.assertRaises(BadRequestError) as ctx:
                    self.handle(
                        data={"tool_history": [], "blind": blind},
                        response=tool_response("sweep_leaves", {}),
                    )
                self.assertEqual(str(ctx.exception), "盲调参数格式有误。")

    def test_none_data_is_tolerated(self):
        result, post = self.handle(
            instruction="筹办星灯节", data=None, response=tool_response("read_notice_board", {})
        )
        # handle 默认把 None 当空字典处理；instruction 有效时正常请求
        self.assertEqual(result, {"tool": "read_notice_board", "args": {}})
        post.assert_called_once()
        self.assertEqual(post.call_args.kwargs["json"]["messages"][1]["content"], "筹办星灯节")

    def test_history_limit_boundary_18(self):
        # 14 轮（旧上限）与 17 轮（新上限内）都应放行
        for count in (0, 14, 17):
            with self.subTest(count=count):
                result, post = self.handle(
                    data={"tool_history": history_steps(count)},
                    response=tool_response("read_tool_manual", {}),
                )
                self.assertEqual(result, {"tool": "read_tool_manual", "args": {}})
                post.assert_called_once()
                messages = post.call_args.kwargs["json"]["messages"]
                self.assertEqual(len(messages), 2 + count * 2)

        # 第 18 轮（history 已有 18 条）拒绝
        with self.assertRaises(BadRequestError) as ctx:
            self.handle(
                data={"tool_history": history_steps(18)},
                response=tool_response("read_tool_manual", {}),
            )
        self.assertEqual(str(ctx.exception), "委托工具轮数超出范围。")

    def test_bad_history_entries_return_error_without_http(self):
        bad_histories = [
            ["not a dict"],
            [{"tool": ["sweep_leaves"], "args": {}, "result": {}}],
            [{"tool": {"name": "sweep_leaves"}, "args": {}, "result": {}}],
            [{"tool": "talk_to_npc", "args": {"npc": "blacksmith"}, "result": {}}],
            [{"tool": "read_notice_board", "args": {"extra": "x"}, "result": {}}],
            [{"tool": "read_notice_board", "args": {}, "result": "bad"}],
            [{"tool": "read_notice_board", "args": {}, "result": {"text": "x" * 2001}}],
        ]
        for history in bad_histories:
            with self.subTest(history=str(history)[:60]):
                with patch.object(llm_client.requests, "post") as post:
                    with self.assertRaises(BadRequestError) as ctx:
                        festival.handle(
                            "灯灵，筹备星灯节。",
                            {"tool_history": history},
                        )
                self.assertEqual(str(ctx.exception), "委托工具记录格式有误。")
                post.assert_not_called()


class IntentTests(FestivalTestBase):
    def test_ask_then_read_uses_one_request_and_expands_all(self):
        from app import app

        instruction = "先问问广场的NPC，看看散落的书签"
        answer = {"intent": "investigate", "calls": [
            {"tool": "talk_to_npc", "args": {"npc": "all"}},
            {"tool": "read_scattered_note", "args": {"note": "all"}},
            {"tool": "talk_to_npc", "args": {"npc": "goose"}},
        ]}
        reply = FakeResponse({"choices": [{"message": {"content": json.dumps(answer)}}]})
        with patch.object(llm_client.requests, "post", return_value=reply) as post:
            response = app.test_client().post("/api/parse", json={
                "level_id": "starlight_festival", "instruction": instruction, "mode": "intent",
            })
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json, {"intent": "investigate", "calls": [
            {"tool": "talk_to_npc", "args": {"npc": "lamp_elder"}},
            {"tool": "talk_to_npc", "args": {"npc": "goose"}},
            {"tool": "read_scattered_note", "args": {"note": "manual_scrap"}},
            {"tool": "read_scattered_note", "args": {"note": "gossip_note"}},
            {"tool": "read_scattered_note", "args": {"note": "care_tip"}},
        ]})
        post.assert_called_once()
        payload = post.call_args.kwargs["json"]
        self.assertNotIn("tools", payload)
        self.assertEqual(payload["messages"][-1]["content"], instruction)

    def test_explicit_read_order_and_other_intents(self):
        calls = [
            {"tool": "read_notice_board", "args": {}},
            {"tool": "read_tool_manual", "args": {}},
            {"tool": "read_scattered_note", "args": {"note": "gossip_note"}},
        ]
        for text, answer in [
            ("先读正式公告和手册，再看看小妖写的纸条", {"intent": "investigate", "calls": calls}),
            ("按正式委托办吧", {"intent": "formal"}),
            ("按小妖说的办吧", {"intent": "misled"}),
            ("随便布置", {"intent": "freestyle"}),
            ("天气好吗", {"intent": "question"}),
        ]:
            with self.subTest(text=text), patch.object(llm_client, "call_llm_json", return_value=answer):
                self.assertEqual(festival.handle(text, {"mode": "intent"}), answer)

    def test_invalid_intent_never_executes_an_action(self):
        valid = {"tool": "read_tool_manual", "args": {}}
        answers = [
            {"intent": "formal", "calls": [valid]}, {"intent": []}, {"intent": "investigate", "calls": []},
        ]
        for bad_call in [
            {"tool": "ring_bell", "args": {}}, {"tool": "sweep_leaves", "args": {}},
            {"tool": "talk_to_npc", "args": {"npc": "all", "extra": True}},
            {"tool": "read_scattered_note", "args": {"note": "ghost"}},
            {"tool": [], "args": {}}, {"tool": "read_notice_board"}, None,
        ]:
            answers.append({"intent": "investigate", "calls": [valid, bad_call]})
        for answer in answers:
            with self.subTest(answer=answer), patch.object(llm_client, "call_llm_json", return_value=answer):
                with self.assertRaises(LLMError) as ctx:
                    festival.handle("问一问大鹅", {"mode": "intent"})
                self.assertEqual(ctx.exception.reason, "invalid_output")

    def test_reject_blind_mode_and_tool_history_before_request(self):
        for extra in ({"blind": True}, {"tool_history": history_steps(1)}):
            with patch.object(llm_client, "call_llm_json") as ask, self.assertRaises(BadRequestError):
                festival.handle("问长老", {"mode": "intent", **extra})
            ask.assert_not_called()


class HandleRequestTests(FestivalTestBase):
    def test_each_tool_can_be_selected(self):
        cases = [
            ("read_notice_board", {}),
            ("read_tool_manual", {}),
            ("talk_to_npc", {"npc": "lamp_elder"}),
            ("talk_to_npc", {"npc": "goose"}),
            ("read_scattered_note", {"note": "manual_scrap"}),
            ("read_scattered_note", {"note": "gossip_note"}),
            ("read_scattered_note", {"note": "care_tip"}),
            ("sweep_leaves", {}),
            ("light_lantern", {"slot": "center", "code": "SOL"}),
            ("dry_wick", {"slot": "center"}),
            ("place_flowers", {"flower": "星蓝花"}),
            ("ring_bell", {}),
        ]
        for tool, args in cases:
            with self.subTest(tool=tool, args=args):
                result, post = self.handle(response=tool_response(tool, args))
                self.assertEqual(result, {"tool": tool, "args": args})
                post.assert_called_once()

    def test_request_payload_shape(self):
        result, post = self.handle(
            instruction="先去问灯灵长老，再按公告筹办星灯节。",
            data={"tool_history": history_steps(2)},
            response=tool_response("talk_to_npc", {"npc": "lamp_elder"}),
        )
        self.assertEqual(result, {"tool": "talk_to_npc", "args": {"npc": "lamp_elder"}})
        args, kwargs = post.call_args
        self.assertEqual(args[0], "http://llm.invalid/chat/completions")
        self.assertEqual(kwargs["headers"]["Authorization"], "Bearer test-key")
        # 第 6 关有效超时 = min(全局 LLM_TIMEOUT 12s, 关卡上限 8s) = 8s。
        self.assertEqual(kwargs["timeout"], festival.LLM_TIMEOUT_SECONDS)
        self.assertEqual(kwargs["timeout"], 8.0)
        body = kwargs["json"]
        self.assertEqual(body["model"], "test-model")
        self.assertEqual(body["temperature"], 0)
        self.assertEqual(body["max_tokens"], 160)
        self.assertEqual(body["thinking"], {"type": "disabled"})
        self.assertEqual([item["function"]["name"] for item in body["tools"]], [item["function"]["name"] for item in festival.FUNCTIONS])
        self.assertEqual(len(body["messages"]), 6)
        self.assertEqual(body["messages"][0]["content"], festival.SYSTEM)
        self.assertEqual(body["messages"][1]["content"], "先去问灯灵长老，再按公告筹办星灯节。")
        self.assertEqual(body["messages"][3]["role"], "tool")
        self.assertEqual(body["messages"][5]["role"], "tool")

    def test_effective_timeout_follows_global_override_and_stays_below_client(self):
        # 全局 5s < 关卡上限 8s -> 用 5s；全局 20s 被 clamp，但关卡上限 8s 更小 -> 仍 8s。
        for global_timeout, expected in (("5", 5.0), ("20", 8.0), ("12", 8.0)):
            with self.subTest(global_timeout=global_timeout):
                with patch_llm_env(LLM_TIMEOUT=global_timeout):
                    result, post = self.handle(response=tool_response("sweep_leaves", {}))
                self.assertEqual(result, {"tool": "sweep_leaves", "args": {}})
                self.assertEqual(post.call_args.kwargs["timeout"], expected)
                self.assertLess(expected, 15.0)

    def test_arguments_as_dict_are_accepted(self):
        payload = {
            "choices": [
                {
                    "message": {
                        "tool_calls": [
                            {
                                "id": "call_x",
                                "type": "function",
                                "function": {"name": "talk_to_npc", "arguments": {"npc": "goose"}},
                            }
                        ]
                    }
                }
            ]
        }
        result, _ = self.handle(response=payload)
        self.assertEqual(result, {"tool": "talk_to_npc", "args": {"npc": "goose"}})

    def test_multiple_tool_calls_pick_first_valid(self):
        # 真实 DeepSeek 偶尔会一次并列返回多个工具调用（如同时读公告与手册）；
        # 后端每轮只执行一个，按顺序返回第一个合法调用，保持 ReAct 单步推进。
        payload = raw_tool_response("sweep_leaves", "{}", count=2)
        result, _ = self.handle(response=payload)
        self.assertEqual(result, {"tool": "sweep_leaves", "args": {}})

        payload = {
            "choices": [
                {
                    "message": {
                        "tool_calls": [
                            {
                                "id": "call_0",
                                "type": "function",
                                "function": {"name": "read_notice_board", "arguments": "{}"},
                            },
                            {
                                "id": "call_1",
                                "type": "function",
                                "function": {"name": "read_tool_manual", "arguments": "{}"},
                            },
                        ]
                    }
                }
            ]
        }
        result, _ = self.handle(response=payload)
        self.assertEqual(result, {"tool": "read_notice_board", "args": {}})

    def test_multiple_tool_calls_skip_invalid_until_first_valid(self):
        payload = {
            "choices": [
                {
                    "message": {
                        "tool_calls": [
                            {
                                "id": "call_0",
                                "type": "function",
                                "function": {"name": "talk_to_npc", "arguments": '{"npc": "blacksmith"}'},
                            },
                            {
                                "id": "call_1",
                                "type": "function",
                                "function": {"name": "read_notice_board", "arguments": "{}"},
                            },
                        ]
                    }
                }
            ]
        }
        result, _ = self.handle(response=payload)
        self.assertEqual(result, {"tool": "read_notice_board", "args": {}})

    def test_multiple_invalid_tool_calls_are_rejected(self):
        payload = {
            "choices": [
                {
                    "message": {
                        "tool_calls": [
                            {
                                "id": "call_0",
                                "type": "function",
                                "function": {"name": "talk_to_npc", "arguments": '{"npc": "blacksmith"}'},
                            },
                            {
                                "id": "call_1",
                                "type": "function",
                                "function": {"name": "unknown_tool", "arguments": "{}"},
                            },
                        ]
                    }
                }
            ]
        }
        with self.assertRaises(LLMError) as ctx:
            self.handle(response=payload)
        self.assertEqual(str(ctx.exception), "在线灯灵没有给出一个有效的工具调用。")
        self.assertEqual(ctx.exception.reason, "invalid_output")

    def test_missing_tool_calls_is_rejected(self):
        for payload in (
            {"choices": [{"message": {"content": "我直接布置吧"}}]},
            {"choices": [{"message": {"tool_calls": []}}]},
            {"choices": [{"message": {}}]},
        ):
            with self.subTest(payload=payload):
                with self.assertRaises(LLMError) as ctx:
                    self.handle(response=payload)
                self.assertEqual(str(ctx.exception), "在线灯灵没有给出一个有效的工具调用。")

    def test_malformed_arguments_do_not_hide_next_valid_tool_call(self):
        payload = raw_tool_response("talk_to_npc", "{not json")
        payload["choices"][0]["message"]["tool_calls"].extend([
            {"function": {"name": "read_notice_board", "arguments": "{}"}},
            {"function": {"name": "read_tool_manual", "arguments": "{}"}},
        ])
        result, post = self.handle(response=payload)
        self.assertEqual(result, {"tool": "read_notice_board", "args": {}})
        post.assert_called_once()

    def test_malformed_arguments_json_is_wrapped(self):
        with self.assertRaises(LLMError) as ctx:
            self.handle(response=raw_tool_response("talk_to_npc", "{not json"))
        self.assertEqual(str(ctx.exception), "在线灯灵暂时无法选择工具。")
        self.assertEqual(ctx.exception.reason, "invalid_output")

    def test_invalid_tool_or_args_from_model_is_rejected(self):
        cases = [
            tool_response("unknown_tool", {}),
            tool_response("talk_to_npc", {"npc": "blacksmith"}),
            tool_response("talk_to_npc", {}),
            tool_response("talk_to_npc", {"npc": "goose", "extra": "x"}),
            tool_response("read_scattered_note", {"note": "unknown"}),
            tool_response("light_lantern", {"slot": "top", "code": "LUNA"}),
            tool_response("light_lantern", {"slot": "left", "code": "x" * 25}),
        ]
        for payload in cases:
            with self.subTest(payload=str(payload)[:100]):
                with self.assertRaises(LLMError) as ctx:
                    self.handle(response=payload)
                self.assertEqual(str(ctx.exception), "在线灯灵没有给出一个有效的工具调用。")

    def test_http_error_and_request_exception_are_wrapped(self):
        with self.assertRaises(LLMError) as ctx:
            self.handle(response=FakeResponse(http_error=requests.HTTPError("500")))
        self.assertEqual(ctx.exception.reason, "http_error")
        self.assertIn("HTTPError", str(ctx.exception))
        self.assertNotIn("test-key", str(ctx.exception))

        with self.assertRaises(LLMError) as ctx:
            self.handle(post_side_effect=requests.Timeout("slow"))
        self.assertEqual(ctx.exception.reason, "timeout")
        self.assertIn("Timeout", str(ctx.exception))
        self.assertNotIn("test-key", str(ctx.exception))

    def test_non_json_http_body_and_malformed_tool_payload_are_wrapped(self):
        with self.assertRaises(LLMError) as ctx:
            self.handle(response=FakeResponse(json_error=ValueError("not json")))
        self.assertEqual(ctx.exception.reason, "invalid_response")

        for payload in ({}, {"choices": []}, {"choices": [{"message": []}]}):
            with self.subTest(payload=payload):
                with self.assertRaises(LLMError) as ctx:
                    self.handle(response=payload)
                self.assertEqual(ctx.exception.reason, "invalid_response")


class BlindModeTests(FestivalTestBase):
    def test_blind_mode_exposes_only_five_tools_and_blind_prompt(self):
        result, post = self.handle(
            instruction="直接布置星灯节。",
            data={"tool_history": [], "blind": True},
            response=tool_response("light_lantern", {"slot": "left", "code": "LUNA"}),
        )
        self.assertEqual(result, {"tool": "light_lantern", "args": {"slot": "left", "code": "LUNA"}})
        body = post.call_args.kwargs["json"]
        self.assertEqual({item["function"]["name"] for item in body["tools"]}, BLIND_TOOLS)
        self.assertEqual(len(body["tools"]), 5)
        self.assertEqual(body["messages"][0]["content"], festival.BLIND_SYSTEM)
        self.assertNotIn("read_notice_board", {item["function"]["name"] for item in body["tools"]})

    def test_normal_mode_remains_default(self):
        for data in ({"tool_history": []}, {"tool_history": [], "blind": False}):
            with self.subTest(data=data):
                result, post = self.handle(
                    data=data, response=tool_response("read_notice_board", {})
                )
                self.assertEqual(result, {"tool": "read_notice_board", "args": {}})
                body = post.call_args.kwargs["json"]
                self.assertEqual({item["function"]["name"] for item in body["tools"]}, ALL_TOOLS)
                self.assertEqual(body["messages"][0]["content"], festival.SYSTEM)

    def test_blind_mode_rejects_non_blind_tool_from_model(self):
        with patch.object(llm_client.requests, "post") as post:
            post.return_value = FakeResponse(tool_response("read_notice_board", {}))
            with self.assertRaises(LLMError) as ctx:
                festival.handle("灯灵，筹备星灯节。", {"tool_history": [], "blind": True})
        self.assertEqual(str(ctx.exception), "在线灯灵没有给出一个有效的工具调用。")
        self.assertEqual(
            {item["function"]["name"] for item in post.call_args.kwargs["json"]["tools"]},
            BLIND_TOOLS,
        )

    def test_blind_mode_skips_non_blind_call_and_uses_next_valid(self):
        payload = {
            "choices": [
                {
                    "message": {
                        "tool_calls": [
                            {
                                "id": "call_0",
                                "type": "function",
                                "function": {"name": "read_notice_board", "arguments": "{}"},
                            },
                            {
                                "id": "call_1",
                                "type": "function",
                                "function": {"name": "sweep_leaves", "arguments": "{}"},
                            },
                        ]
                    }
                }
            ]
        }
        result, _ = self.handle(data={"tool_history": [], "blind": True}, response=payload)
        self.assertEqual(result, {"tool": "sweep_leaves", "args": {}})

    def test_blind_mode_history_and_limits(self):
        # 盲调历史中混入非盲调工具 -> 记录格式错误
        with patch.object(llm_client.requests, "post") as post:
            with self.assertRaises(BadRequestError) as ctx:
                festival.handle(
                    "灯灵，筹备星灯节。",
                    {"tool_history": history_steps(1), "blind": True},
                )
        self.assertEqual(str(ctx.exception), "委托工具记录格式有误。")
        post.assert_not_called()

        # 盲调工具历史可用，且同样遵守 18 条上限
        result, post = self.handle(
            data={"tool_history": blind_history_steps(17), "blind": True},
            response=tool_response("ring_bell", {}),
        )
        self.assertEqual(result, {"tool": "ring_bell", "args": {}})
        post.assert_called_once()
        self.assertEqual(len(post.call_args.kwargs["json"]["messages"]), 2 + 17 * 2)

        with patch.object(llm_client.requests, "post") as post:
            with self.assertRaises(BadRequestError) as ctx:
                festival.handle(
                    "灯灵，筹备星灯节。",
                    {"tool_history": blind_history_steps(18), "blind": True},
                )
        self.assertEqual(str(ctx.exception), "委托工具轮数超出范围。")
        post.assert_not_called()

    def test_blind_mode_keeps_instruction_validation(self):
        with patch.object(llm_client.requests, "post") as post:
            with self.assertRaises(BadRequestError) as ctx:
                festival.handle("", {"tool_history": [], "blind": True})
        self.assertEqual(str(ctx.exception), "请输入灯灵指令。")
        post.assert_not_called()


class ReActAgentLoopTests(FestivalTestBase):
    def test_native_tool_react_agent_multi_step_run_loop(self):
        from react import ReActAgent, Tool

        state = {"swept": False, "rung": False}

        def do_sweep():
            state["swept"] = True
            return {"ok": True, "message": "已扫净落叶"}

        def do_ring():
            state["rung"] = True
            return {"ok": True, "message": "星钟已敲响"}

        agent = ReActAgent(
            system_prompt="test",
            tools=[
                Tool(name="sweep_leaves", description="清扫落叶", parameters={}, function=do_sweep),
                Tool(name="ring_bell", description="敲响星钟", parameters={}, function=do_ring),
            ],
            max_steps=4,
        )
        responses = [
            FakeResponse(tool_response("sweep_leaves", {})),
            FakeResponse(tool_response("ring_bell", {})),
        ]
        with patch.object(llm_client.requests, "post", side_effect=responses) as post:
            trace = agent.run("清扫落叶然后敲钟")

        self.assertEqual(post.call_count, 2)
        self.assertEqual([step["tool"] for step in trace], ["sweep_leaves", "ring_bell"])
        self.assertTrue(state["swept"] and state["rung"])
        # 第二轮请求必须携带上一轮原生 assistant(tool_calls) + tool(tool_call_id) 消息对
        second_msgs = post.call_args_list[1].kwargs["json"]["messages"]
        self.assertEqual([m["role"] for m in second_msgs], ["system", "user", "assistant", "tool"])
        self.assertEqual(second_msgs[2]["tool_calls"][0]["id"], second_msgs[3]["tool_call_id"])


if __name__ == "__main__":
    unittest.main()
