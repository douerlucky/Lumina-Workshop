"""settings.py 配置单点测试：.env 只加载一次、动态读取、占位 key、超时表与校验上限。"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import settings

SERVER_DIR = Path(__file__).resolve().parent.parent
RUIN_DATASET = Path(__file__).resolve().parent / "fixtures" / "ruin.jsonl"

_LLM_KEYS = {
    "LLM_API_KEY",
    "DEEPSEEK_API_KEY",
    "LLM_BASE_URL",
    "DEEPSEEK_BASE_URL",
    "LLM_MODEL",
    "DEEPSEEK_MODEL",
    "LLM_TIMEOUT",
}
_HF_KEYS = {"HF_ENDPOINT", "FASTEMBED_CACHE_DIR", "FASTEMBED_CACHE_PATH", "FASTEMBED_MODEL", "HF_HUB_OFFLINE"}


def env_for(keys_to_drop, **overrides: str) -> dict[str, str]:
    """构造只保留无关环境变量、去掉指定配置键的干净环境。"""
    env = {key: value for key, value in os.environ.items() if key not in keys_to_drop}
    env.update({key: str(value) for key, value in overrides.items()})
    return env


def subprocess_env(**overrides: str) -> dict[str, str]:
    """给子进程的干净环境：去掉本机 .env 可能提供/干扰的配置键。"""
    env = os.environ.copy()
    for key in list(env):
        if key in _LLM_KEYS or key in _HF_KEYS or key in {
            "PORT", "LUMINA_BUNDLED"
        }:
            env.pop(key, None)
    env.update({"PYTHONIOENCODING": "utf-8"})
    env.update(overrides)
    return env


def run_probe(script: str, env: dict[str, str]) -> dict:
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
    if result.returncode != 0:
        raise AssertionError(f"probe failed:\nSTDOUT:\n{result.stdout[-2000:]}\nSTDERR:\n{result.stderr[-2000:]}")
    lines = [line for line in result.stdout.strip().splitlines() if line.startswith("{")]
    return json.loads(lines[-1])


class ConfigSourceTests(unittest.TestCase):
    def test_bundle_reads_user_config_but_keeps_builtin_model_offline(self):
        with tempfile.TemporaryDirectory() as home:
            config_dir = Path(home) / "Library" / "Application Support" / "The Prompt Game"
            config_dir.mkdir(parents=True)
            (config_dir / ".env").write_text("LLM_MODEL=user-model\nFASTEMBED_MODEL=other\n", encoding="utf-8")
            env = subprocess_env(
                LUMINA_BUNDLED="1", HOME=home, USERPROFILE=home, HF_HUB_OFFLINE="0", FASTEMBED_CACHE_DIR=home
            )
            payload = run_probe(
                "import json, os, sys, dotenv\n"
                "sys.platform = 'darwin'\n"
                "import settings\n"
                "hf = settings.get_hf_config()\n"
                "print(json.dumps({'llm': settings.get_llm_config().model, 'model': hf.model, "
                "'cache': hf.cache_dir, 'offline': hf.offline, 'flag': os.environ['HF_HUB_OFFLINE']}))\n",
                env,
            )
        self.assertEqual(payload["llm"], "user-model")
        self.assertEqual(payload["model"], settings.DEFAULT_FASTEMBED_MODEL)
        self.assertEqual(payload["cache"], str(settings.DEFAULT_FASTEMBED_CACHE_DIR))
        self.assertTrue(payload["offline"])
        self.assertEqual(payload["flag"], "1")

    def test_windows_bundle_ignores_host_model_credentials(self):
        script = """
import json, os, sys, dotenv
sys.platform = "win32"
import settings
config = settings.get_llm_config()
print(json.dumps({
    "enabled": config.configured,
    "default_host": config.base_url == "https://api.deepseek.com",
    "default_model": config.model == "deepseek-flash",
    "default_timeout": config.timeout == settings.DEFAULT_LLM_TIMEOUT,
    "no_dotenv": not settings.DOTENV_LOADED,
    "offline_bge": settings.get_hf_config().offline,
}))
"""
        env = subprocess_env(
            LUMINA_BUNDLED="1", LLM_TIMEOUT="4", LLM_API_KEY="host-fixture",
            LLM_BASE_URL="https://host.invalid", LLM_MODEL="host-model",
        )
        payload = run_probe(script, env)
        self.assertFalse(payload.pop("enabled"))
        self.assertTrue(all(payload.values()), payload)

    def test_llm_config_defaults_are_unconfigured_when_env_empty(self):
        env = env_for(_LLM_KEYS)
        with patch.dict(os.environ, env, clear=True):
            config = settings.get_llm_config()
        self.assertFalse(config.configured)
        self.assertEqual(config.api_key, "")
        self.assertEqual(config.base_url, "")
        self.assertEqual(config.model, "")
        self.assertEqual(config.timeout, settings.DEFAULT_LLM_TIMEOUT)

    def test_deepseek_aliases_are_supported(self):
        env = env_for(
            _LLM_KEYS,
            DEEPSEEK_API_KEY="ds-key",
            DEEPSEEK_BASE_URL="https://ds.example/v1/",
            DEEPSEEK_MODEL="deepseek-chat",
        )
        with patch.dict(os.environ, env, clear=True):
            config = settings.get_llm_config()
        self.assertTrue(config.configured)
        self.assertEqual(config.api_key, "ds-key")
        self.assertEqual(config.base_url, "https://ds.example/v1")  # 末尾斜杠被去掉
        self.assertEqual(config.model, "deepseek-chat")

    def test_generic_aliases_take_priority_over_deepseek(self):
        env = env_for(
            _LLM_KEYS,
            LLM_API_KEY="generic-key",
            LLM_BASE_URL="https://generic.example",
            LLM_MODEL="generic-model",
            DEEPSEEK_API_KEY="ds-key",
            DEEPSEEK_BASE_URL="https://ds.example",
            DEEPSEEK_MODEL="ds-model",
        )
        with patch.dict(os.environ, env, clear=True):
            config = settings.get_llm_config()
        self.assertEqual(config.api_key, "generic-key")
        self.assertEqual(config.base_url, "https://generic.example")
        self.assertEqual(config.model, "generic-model")

    def test_placeholder_key_is_treated_as_unconfigured_and_falls_back(self):
        for placeholder in (
            "",
            "   ",
            "your-api-key-here",
            "your-api-key",
            "your_api_key",
            "replace-me",
            "changeme",
            "placeholder",
            "todo",
            "<your-key>",
            "xxx",
            "xxxxx",
            "sk-xxxx",
        ):
            with self.subTest(placeholder=placeholder):
                env = env_for(
                    _LLM_KEYS,
                    LLM_API_KEY=placeholder,
                    LLM_BASE_URL="https://api.example",
                    LLM_MODEL="m",
                )
                with patch.dict(os.environ, env, clear=True):
                    self.assertFalse(settings.get_llm_config().configured)
                    self.assertTrue(settings.is_placeholder(placeholder))

    def test_placeholder_generic_key_falls_back_to_real_deepseek_key(self):
        env = env_for(
            _LLM_KEYS,
            LLM_API_KEY="your-api-key-here",
            LLM_BASE_URL="https://api.example",
            LLM_MODEL="m",
            DEEPSEEK_API_KEY="sk-realish-key",
        )
        with patch.dict(os.environ, env, clear=True):
            config = settings.get_llm_config()
        self.assertTrue(config.configured)
        self.assertEqual(config.api_key, "sk-realish-key")

    def test_real_looking_test_keys_are_configured(self):
        for key in ("k", "test-key", "test-secret-key", "sk-abc123def456"):
            with self.subTest(key=key):
                env = env_for(
                    _LLM_KEYS,
                    LLM_API_KEY=key,
                    LLM_BASE_URL="http://localhost:1",
                    LLM_MODEL="m",
                )
                with patch.dict(os.environ, env, clear=True):
                    self.assertTrue(settings.get_llm_config().configured)

    def test_dotenv_is_loaded_exactly_once_even_with_many_imports(self):
        script = (
            "import json, dotenv\n"
            "calls = []\n"
            "original = dotenv.load_dotenv\n"
            "def spy(*args, **kwargs):\n"
            "    calls.append(1)\n"
            "    return original(*args, **kwargs)\n"
            "dotenv.load_dotenv = spy\n"
            "import settings, llm_client, app\n"
            "from stages.alchemy_table import embedding\n"
            "from stages.context_archive import parser as archive\n"
            "from stages.starlight_festival import parser as festival\n"
            "from stages.flower_garden import parser as flower\n"
            "from stages.alchemy_table import parser as alchemy\n"
            "print(json.dumps({'load_dotenv_calls': len(calls), 'env_path': str(settings.ENV_PATH)}))\n"
        )
        payload = run_probe(script, subprocess_env())
        self.assertEqual(payload["load_dotenv_calls"], 1)
        self.assertTrue(payload["env_path"].endswith(".env"))

    def test_import_order_does_not_affect_config_and_explicit_env_wins(self):
        """先 import app 再 import embedding/llm_client：.env 在 settings 中加载一次，
        且显式环境变量优先于 .env（override=False），配置动态可见。"""
        script = (
            "import json, os\n"
            "import app\n"
            "import llm_client, settings\n"
            "from stages.alchemy_table import embedding\n"
            "print(json.dumps({\n"
            "    'api_key': llm_client.API_KEY,\n"
            "    'base_url': llm_client.BASE_URL,\n"
            "    'model': llm_client.MODEL,\n"
            "    'default_timeout': llm_client.DEFAULT_TIMEOUT,\n"
            "    'starlight_timeout': settings.effective_llm_timeout(settings.STAGE_LLM_TIMEOUT_CAPS['starlight_festival']),\n"
            "    'context_timeout': settings.effective_llm_timeout(settings.STAGE_LLM_TIMEOUT_CAPS['context_archive']),\n"
            "    'port': settings.get_port(),\n"
            "    'hf': embedding.configure_environment(),\n"
            "    'hf_model': settings.get_hf_config().model,\n"
            "    'hf_offline': settings.get_hf_config().offline,\n"
            "    'hf_endpoint_env': os.environ.get('HF_ENDPOINT'),\n"
            "}))\n"
        )
        env = subprocess_env(
            DEEPSEEK_API_KEY="probe-key-123",
            DEEPSEEK_BASE_URL="https://probe.invalid/v1/",
            DEEPSEEK_MODEL="explicit-model",
            LLM_TIMEOUT="6",
            PORT="5123",
            HF_ENDPOINT="https://mirror.invalid",
            FASTEMBED_CACHE_DIR="/tmp/probe-cache",
            FASTEMBED_MODEL="probe/model",
            HF_HUB_OFFLINE="1",
        )
        payload = run_probe(script, env)
        self.assertEqual(payload["api_key"], "probe-key-123")
        self.assertEqual(payload["base_url"], "https://probe.invalid/v1")
        self.assertEqual(payload["model"], "explicit-model")  # 显式环境变量覆盖了真实 .env
        self.assertEqual(payload["default_timeout"], 6.0)
        self.assertEqual(payload["starlight_timeout"], 6.0)  # min(6, 8)
        self.assertEqual(payload["context_timeout"], 6.0)  # min(6, 10)
        self.assertEqual(payload["port"], 5123)
        self.assertEqual(
            payload["hf"],
            {"hf_endpoint": "https://mirror.invalid", "cache_dir": "/tmp/probe-cache"},
        )
        self.assertEqual(payload["hf_model"], "probe/model")
        self.assertTrue(payload["hf_offline"])
        self.assertEqual(payload["hf_endpoint_env"], "https://mirror.invalid")


class GameModelConfigTests(unittest.TestCase):
    def setUp(self):
        home = self.enterContext(tempfile.TemporaryDirectory())
        self.path = Path(home) / "model_settings.json"
        self.enterContext(patch.object(settings, "MODEL_SETTINGS_PATH", self.path))
        env = env_for(_LLM_KEYS, LLM_API_KEY="env-key", LLM_MODEL="env-model",
                      LLM_BASE_URL="https://env.invalid", LLM_TIMEOUT="7")
        self.enterContext(patch.dict(os.environ, env, clear=True))

    def read_config(self, **changes):
        data = dict(base_url="https://EXAMPLE.invalid/v1/chat/completions/", api_key="ui-key", model="ui-model")
        data.update(changes)
        self.path.write_text(json.dumps(data), encoding="utf-8")
        return settings.get_llm_config()

    def test_hot_reload_and_clear(self):
        self.assertEqual(settings.get_llm_config().model, "env-model")
        config = self.read_config()
        self.assertTrue(config.configured)
        self.assertEqual(config.base_url, "https://example.invalid/v1")
        self.assertEqual(config.model, "ui-model")
        self.assertEqual(config.api_key, "ui-key")
        self.assertNotIn("ui-key", repr(config))
        self.assertEqual(config.timeout, 7.0)
        self.assertFalse(config.send_thinking)
        self.assertTrue(self.read_config(base_url="https://api.deepseek.com").send_thinking)
        self.assertEqual(self.read_config(model="switch").model, "switch")
        self.assertFalse(self.read_config(offline=True).configured)
        self.assertEqual(os.environ["LLM_API_KEY"], "env-key")

    def test_missing_fields_and_corruption_never_fall_back_to_env(self):
        for contents in (b"[]", b"{", b"\xff", b'{"offline":true}', b'{"model":"m"}'):
            self.path.write_bytes(contents)
            self.assertFalse(settings.get_llm_config().configured)
        for changes in ({"model": None}, {"model": "m\t"}, {"api_key": "bad\nkey"},
                        {"api_key": "your-api-key-here"}, {"api_key": "密钥"}, {"api_key": ""}):
            with self.subTest(field=next(iter(changes))):
                self.assertFalse(self.read_config(**changes).configured)

    def test_model_endpoints(self):
        for host in ("localhost", "127.0.0.1", "[::1]"):
            url = f"http://{host}:8080/v1"
            self.assertEqual(self.read_config(base_url=url).base_url, url)
        for url in ("http://outside.invalid", "http://localhost.invalid", "file:///tmp",
                    "https://user:pwd@example.invalid", "https://example.invalid/a?",
                    "https://example.invalid?a=b", "https://example.invalid#x", "https://",
                    "https://bad\\host", "https://bad\nhost", "http://[::1",
                    "https://-example.invalid", "https://example..invalid", "https://.",
                    "https://localhost:bad", "https://localhost:0", "https://localhost:99999"):
            with self.subTest(url=url):
                self.assertFalse(self.read_config(base_url=url).configured)

    def test_deepseek_labels_only_apply_to_the_official_endpoint(self):
        for host in ("deepseek.com", "https://deepseek.com", "https://api.deepseek.com"):
            config = self.read_config(base_url=host, model="DeepSeek Flash")
            self.assertEqual((config.base_url, config.model), ("https://api.deepseek.com", "deepseek-flash"))
        self.assertEqual(self.read_config(model="DeepSeek Flash").model, "DeepSeek Flash")

    def test_windows_requires_player_settings(self):
        self.enterContext(patch.object(settings, "WINDOWS_BUNDLE", True))
        self.assertFalse(settings.get_llm_config().configured)
        self.assertFalse(self.read_config(api_key="").configured)
        self.assertEqual(self.read_config().api_key, "ui-key")
        self.assertFalse(self.read_config(offline=True).configured)
        self.path.write_text("{", encoding="utf-8")
        self.assertFalse(settings.get_llm_config().configured)
        self.path.unlink()
        self.assertFalse(settings.get_llm_config().configured)


class TimeoutTests(unittest.TestCase):
    def test_global_timeout_default_and_valid_values(self):
        cases = {None: 12.0, "": 12.0, "5": 5.0, "3.5": 3.5, "14": 14.0, "0.5": 0.5}
        for raw, expected in cases.items():
            with self.subTest(raw=raw):
                env = env_for(_LLM_KEYS)
                if raw is not None:
                    env["LLM_TIMEOUT"] = raw
                with patch.dict(os.environ, env, clear=True):
                    self.assertEqual(settings.get_llm_timeout(), expected)

    def test_global_timeout_is_clamped_and_invalid_falls_back(self):
        cases = {"20": 14.0, "100": 14.0, "14.1": 14.0, "0": 12.0, "-3": 12.0, "abc": 12.0, "nan": 12.0, "inf": 12.0}
        for raw, expected in cases.items():
            with self.subTest(raw=raw):
                env = env_for(_LLM_KEYS, LLM_TIMEOUT=raw)
                with patch.dict(os.environ, env, clear=True):
                    self.assertEqual(settings.get_llm_timeout(), expected)
        self.assertLess(settings.MAX_LLM_TIMEOUT, settings.CLIENT_PARSE_TIMEOUT)

    def test_effective_timeout_is_min_of_global_stage_cap_and_hard_limit(self):
        cases = [
            ("12", None, 12.0),
            ("12", 10.0, 10.0),
            ("12", 8.0, 8.0),
            ("20", None, 14.0),
            ("20", 10.0, 10.0),
            ("20", 8.0, 8.0),
            ("6", 10.0, 6.0),
            ("6", 8.0, 6.0),
            ("12", 3.5, 3.5),
        ]
        for raw, cap, expected in cases:
            with self.subTest(raw=raw, cap=cap):
                env = env_for(_LLM_KEYS, LLM_TIMEOUT=raw)
                with patch.dict(os.environ, env, clear=True):
                    self.assertEqual(settings.effective_llm_timeout(cap), expected)

    def test_stage_timeout_table(self):
        self.assertEqual(settings.STAGE_LLM_TIMEOUT_CAPS["context_archive"], 10.0)
        self.assertEqual(settings.STAGE_LLM_TIMEOUT_CAPS["starlight_festival"], 8.0)
        self.assertNotIn("ruin", settings.STAGE_LLM_TIMEOUT_CAPS)
        self.assertNotIn("flower_garden", settings.STAGE_LLM_TIMEOUT_CAPS)

    def test_effective_timeout_accepts_explicit_global_config(self):
        # llm_client.post_chat 传入 get_llm_config().timeout；patch get_llm_config 时超时也生效。
        self.assertEqual(settings.effective_llm_timeout(10.0, global_timeout=6.0), 6.0)
        self.assertEqual(settings.effective_llm_timeout(10.0, global_timeout=20.0), 10.0)
        self.assertEqual(settings.effective_llm_timeout(None, global_timeout=20.0), 14.0)
        self.assertEqual(settings.effective_llm_timeout(None, global_timeout=0), 12.0)
        self.assertEqual(settings.effective_llm_timeout(None, global_timeout=7.5), 7.5)


class PortAndHfConfigTests(unittest.TestCase):
    def test_port_parsing(self):
        cases = {None: 5000, "": 5000, "5000": 5000, "5123": 5123, "abc": 5000, "0": 5000, "70000": 5000, "-1": 5000}
        for raw, expected in cases.items():
            with self.subTest(raw=raw):
                env = env_for({"PORT"})
                if raw is not None:
                    env["PORT"] = raw
                with patch.dict(os.environ, env, clear=True):
                    self.assertEqual(settings.get_port(), expected)

    def test_hf_defaults(self):
        env = env_for(_HF_KEYS)
        with patch.dict(os.environ, env, clear=True):
            config = settings.get_hf_config()
        self.assertEqual(config.endpoint, "https://huggingface.co")
        self.assertEqual(config.cache_dir, str(SERVER_DIR / ".cache" / "fastembed"))
        self.assertEqual(config.model, "BAAI/bge-small-zh-v1.5")
        self.assertFalse(config.offline)

    def test_hf_overrides_and_priority(self):
        env = env_for(
            _HF_KEYS,
            HF_ENDPOINT="https://hf-mirror.com",
            FASTEMBED_CACHE_DIR="/tmp/primary",
            FASTEMBED_CACHE_PATH="/tmp/native",
            FASTEMBED_MODEL="custom/model",
            HF_HUB_OFFLINE="true",
        )
        with patch.dict(os.environ, env, clear=True):
            config = settings.get_hf_config()
        self.assertEqual(config.endpoint, "https://hf-mirror.com")
        self.assertEqual(config.cache_dir, "/tmp/primary")
        self.assertEqual(config.model, "custom/model")
        self.assertTrue(config.offline)

        env = env_for(_HF_KEYS, FASTEMBED_CACHE_PATH="/tmp/native")
        with patch.dict(os.environ, env, clear=True):
            self.assertEqual(settings.get_hf_config().cache_dir, "/tmp/native")

        for offline in ("1", "true", "yes", "on", "TRUE"):
            env = env_for(_HF_KEYS, HF_HUB_OFFLINE=offline)
            with patch.dict(os.environ, env, clear=True):
                self.assertTrue(settings.get_hf_config().offline, offline)
        for offline in ("0", "false", "no", "off", ""):
            env = env_for(_HF_KEYS, HF_HUB_OFFLINE=offline)
            with patch.dict(os.environ, env, clear=True):
                self.assertFalse(settings.get_hf_config().offline, offline)


class ValidationLimitTests(unittest.TestCase):
    def test_instruction_limit_table(self):
        self.assertEqual(settings.GLOBAL_INSTRUCTION_MAX_CHARS, 1000)
        self.assertEqual(
            settings.INSTRUCTION_MAX_CHARS,
            {
                "swan_lake": 200,
                "alchemy_table": 200,
                "ruin": 300,
                "flower_garden": 500,
                "context_archive": 200,
                "starlight_festival": 500,
            },
        )
        for level_id, limit in settings.INSTRUCTION_MAX_CHARS.items():
            with self.subTest(level_id=level_id):
                self.assertLessEqual(limit, settings.GLOBAL_INSTRUCTION_MAX_CHARS)

    def test_ruin_dataset_instructions_fit_the_limit(self):
        if not RUIN_DATASET.exists():
            self.skipTest("ruin 数据集不存在")
        instructions = [
            json.loads(line).get("instruction", "")
            for line in RUIN_DATASET.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        self.assertTrue(instructions)
        longest = max(len(text.strip()) for text in instructions)
        self.assertLessEqual(longest, settings.INSTRUCTION_MAX_CHARS["ruin"])


if __name__ == "__main__":
    unittest.main()
