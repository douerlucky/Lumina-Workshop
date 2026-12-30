"""测试辅助：隔离本机 ``server/.env`` 的真实配置。

单元测试不应依赖、也不应泄露本机真实密钥；需要在线灯灵配置的测试统一用这里的环境变量
patch（``clear=True`` 会清掉 ``.env`` 加载进 ``os.environ`` 的值），未配置/占位 key 场景用
``patch_unconfigured_env`` / ``LLM_API_KEY=""``。
"""

from __future__ import annotations

import os
from unittest.mock import patch

_LLM_ENV_KEYS = {
    "LLM_API_KEY",
    "DEEPSEEK_API_KEY",
    "LLM_BASE_URL",
    "DEEPSEEK_BASE_URL",
    "LLM_MODEL",
    "DEEPSEEK_MODEL",
    "LLM_TIMEOUT",
}


def clean_llm_env(**overrides: str) -> dict[str, str]:
    """返回一份隔离了真实 LLM 配置的环境变量字典（默认指向测试用假配置）。"""
    env = {key: value for key, value in os.environ.items() if key not in _LLM_ENV_KEYS}
    env.update(
        {
            "LLM_API_KEY": "test-key",
            "LLM_BASE_URL": "http://llm.invalid",
            "LLM_MODEL": "test-model",
        }
    )
    env.update({key: str(value) for key, value in overrides.items()})
    return env


def patch_llm_env(**overrides: str):
    """隔离真实配置并设置测试用 LLM 环境变量（默认已配置）。"""
    return patch.dict(os.environ, clean_llm_env(**overrides), clear=True)


def patch_unconfigured_env(**overrides: str):
    """隔离真实配置并让在线灯灵处于未配置状态（缺 key）。"""
    env = clean_llm_env(**overrides)
    env["LLM_API_KEY"] = ""
    env.pop("DEEPSEEK_API_KEY", None)
    return patch.dict(os.environ, env, clear=True)
