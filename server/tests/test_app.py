"""Flask 路由、启动健壮性与跨关卡隔离测试（离线）。"""

import json
import logging
import os
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

# 本文件会故意触发模型加载失败/LLM 错误路径；避免预期日志干扰 unittest 输出。
for _logger_name in ("stages", "app"):
    logging.getLogger(_logger_name).addHandler(logging.NullHandler())

import llm_client
import app as app_module
from stages.alchemy_table import parser as alchemy_parser
from tests.support import patch_llm_env

SERVER_DIR = Path(__file__).resolve().parent.parent
GRAPH_PAGE = {
    "key": "graph",
    "title": "星炉知识图谱",
    "text": "现行馆印。\n〈极寒冰封，需要，满载六格〉\n〈炉壁暗裂，需要，低温一格〉\n把观测到的星象接到这两个三元组上，就能查出安全能量。",
}
SENSOR_PAGE = {
    "key": "sensor",
    "title": "实时星象传感器",
    "text": "现行馆印。链接后实时报告炉壁星象。炉况变化时，读数也会随之更新。\n此刻观测：极寒冰封。",
}


class FakeToolResponse:
    def __init__(self, tool, args):
        self.tool = tool
        self.args = args

    def raise_for_status(self):
        return None

    def json(self):
        return {
            "choices": [
                {
                    "message": {
                        "tool_calls": [
                            {
                                "id": "call_test",
                                "type": "function",
                                "function": {
                                    "name": self.tool,
                                    "arguments": json.dumps(self.args, ensure_ascii=False),
                                },
                            }
                        ]
                    }
                }
            ]
        }


class AppRouteTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = app_module.app.test_client()

    def test_health(self):
        response = self.client.get("/health")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.get_json(), {"ok": True})

    def test_parse_requires_json_object(self):
        for kwargs in (
            {"data": "not json", "content_type": "text/plain"},
            {"json": ["a", "list"]},
            {"json": "just a string"},
        ):
            response = self.client.post("/api/parse", **kwargs)
            self.assertEqual(response.status_code, 400)
            self.assertIn("error", response.get_json())
            self.assertEqual(response.get_json()["code"], "bad_request")

    def test_parse_rejects_unknown_level(self):
        response = self.client.post("/api/parse", json={"level_id": "nope", "instruction": "x"})
        self.assertEqual(response.status_code, 400)
        self.assertEqual(response.get_json()["error"], "未知关卡。")
        self.assertEqual(response.get_json()["code"], "bad_request")

        response = self.client.post("/api/parse", json={"level_id": 3, "instruction": "x"})
        self.assertEqual(response.status_code, 400)

    def test_parse_rejects_missing_or_blank_instruction(self):
        for payload in (
            {"level_id": "swan_lake"},
            {"level_id": "swan_lake", "instruction": "   "},
            {"level_id": "swan_lake", "instruction": 123},
        ):
            response = self.client.post("/api/parse", json=payload)
            self.assertEqual(response.status_code, 400)
            self.assertEqual(response.get_json()["error"], "请输入灯灵指令。")

    def test_default_level_is_ruin(self):
        fake = Mock(return_value={"intent": "clarify", "question": "?"})
        with patch.dict(app_module.STAGES, {"ruin": fake}):
            response = self.client.post("/api/parse", json={"instruction": "按颜色排"})
        self.assertEqual(response.status_code, 200)
        fake.assert_called_once()
        self.assertEqual(fake.call_args.args[0], "按颜色排")
        self.assertIsInstance(fake.call_args.args[1], dict)

    def test_routes_each_level_to_its_handler(self):
        for level_id in (
            "ruin",
            "flower_garden",
            "context_archive",
            "starlight_festival",
            "swan_lake",
            "alchemy_table",
        ):
            fake = Mock(return_value={"ok": True, "level": level_id})
            with patch.dict(app_module.STAGES, {level_id: fake}):
                response = self.client.post(
                    "/api/parse",
                    json={"level_id": level_id, "instruction": "测试指令", "extra": 1},
                )
            self.assertEqual(response.status_code, 200, level_id)
            self.assertEqual(response.get_json(), {"ok": True, "level": level_id})
            fake.assert_called_once()
            self.assertEqual(fake.call_args.args[0], "测试指令")
            self.assertEqual(fake.call_args.args[1]["extra"], 1)

    def test_swan_lake_end_to_end_without_network(self):
        response = self.client.post(
            "/api/parse",
            json={"level_id": "swan_lake", "instruction": "呼唤白天鹅", "mode": "fmm"},
        )
        self.assertEqual(response.status_code, 200)
        body = response.get_json()
        self.assertEqual(body["actions"], ["day_goose"])
        self.assertIn("白天", body["tokens"])

        response = self.client.post(
            "/api/parse",
            json={
                "level_id": "swan_lake",
                "instruction": "给兰花jiao shui拉开石门把手",
                "mode": "hmm",
            },
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.get_json()["actions"], ["handle", "water"])

    def test_context_archive_end_to_end_contract(self):
        with patch.object(llm_client, "is_configured", return_value=True), patch.object(
            llm_client,
            "call_llm_json",
            return_value={"intent": "charge", "level": 6, "reason": "极寒冰封需满载六格"},
        ) as call:
            response = self.client.post(
                "/api/parse",
                json={
                    "level_id": "context_archive",
                    "instruction": "能充多少充多少",
                    "pages": [GRAPH_PAGE, SENSOR_PAGE],
                    "phase": 0,
                },
            )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.get_json(),
            {"intent": "charge", "level": 6, "reason": "极寒冰封需满载六格"},
        )
        self.assertTrue(call.called)
        payload = call.call_args.args[1]
        self.assertIn("能充多少充多少", payload)
        self.assertIn("此刻观测：极寒冰封", payload)

    def test_starlight_festival_end_to_end_new_tool(self):
        with patch_llm_env(LLM_API_KEY="k", LLM_MODEL="m"), patch.object(
            llm_client.requests,
            "post",
            return_value=FakeToolResponse("talk_to_npc", {"npc": "lamp_elder"}),
        ) as post:
            response = self.client.post(
                "/api/parse",
                json={
                    "level_id": "starlight_festival",
                    "instruction": "先问问灯灵长老怎么筹办星灯节",
                    "tool_history": [],
                },
            )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.get_json(), {"tool": "talk_to_npc", "args": {"npc": "lamp_elder"}}
        )
        body = post.call_args.kwargs["json"]
        self.assertEqual(len(body["tools"]), 9)
        self.assertIn("talk_to_npc", {item["function"]["name"] for item in body["tools"]})
        self.assertEqual(post.call_args.kwargs["timeout"], 8.0)

    def test_llm_error_becomes_json_503(self):
        def boom(instruction, data):
            raise llm_client.LLMError("在线灯灵请求失败（Timeout）。")

        with patch.dict(app_module.STAGES, {"ruin": boom}):
            response = self.client.post("/api/parse", json={"level_id": "ruin", "instruction": "x"})
        self.assertEqual(response.status_code, 503)
        self.assertEqual(
            response.get_json(),
            {"error": "在线灯灵请求失败（Timeout）。", "code": "unavailable"},
        )

    def test_alchemy_model_failure_does_not_break_health_or_other_stages(self):
        with patch.object(alchemy_parser, "matcher", None), patch.object(
            alchemy_parser, "PotionMatcher", side_effect=RuntimeError("model unavailable")
        ):
            response = self.client.post(
                "/api/parse",
                json={"level_id": "alchemy_table", "instruction": "拿那瓶冰凉的蓝瓶子"},
            )
            # 第 2 关 matcher 不可用 -> 统一 503 JSON（不再 200+error）。
            self.assertEqual(response.status_code, 503)
            body = response.get_json()
            self.assertIn("error", body)
            self.assertIn("语义模型", body["error"])
            self.assertEqual(body["code"], "unavailable")

            # 模型加载失败后 /health 与其它关卡仍应正常
            self.assertEqual(self.client.get("/health").status_code, 200)
            swan = self.client.post(
                "/api/parse",
                json={"level_id": "swan_lake", "instruction": "呼唤白色的天鹅", "mode": "fmm"},
            )
            self.assertEqual(swan.status_code, 200)
            self.assertEqual(swan.get_json()["actions"], ["cross"])

            # 检查失败时未缓存对象。退出 patch 后可能会还原先前已加载的真实模型。
            self.assertIsNone(alchemy_parser.matcher)


class FreshImportTests(unittest.TestCase):
    def test_import_app_does_not_load_embedding_model(self):
        """干净进程里 import app 必须成功且不触发 fastembed 模型加载。"""
        script = (
            "import json, app\n"
            "from stages.alchemy_table import parser as a\n"
            "c = app.app.test_client()\n"
            "print(json.dumps({'matcher_loaded': a.matcher is not None, "
            "'health': c.get('/health').status_code}))\n"
        )
        env = os.environ.copy()
        env["PYTHONIOENCODING"] = "utf-8"
        result = subprocess.run(
            [sys.executable, "-c", script],
            cwd=str(SERVER_DIR),
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=90,
            env=env,
        )
        self.assertEqual(result.returncode, 0, result.stderr[-2000:])
        last_line = [line for line in result.stdout.strip().splitlines() if line.startswith("{")][-1]
        payload = json.loads(last_line)
        self.assertFalse(payload["matcher_loaded"])
        self.assertEqual(payload["health"], 200)


if __name__ == "__main__":
    unittest.main()
