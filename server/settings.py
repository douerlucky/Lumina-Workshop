"""后端配置单点（源码目录或 macOS 用户目录的 ``.env`` 只在这里加载一次）。

语义（快照 vs 动态读取）
------------------------
- ``load_dotenv(ENV_PATH, override=False)`` 只在本模块首次 import 时执行一次：``.env`` 的值写入
  ``os.environ``，但**不会覆盖**进程里已显式设置的环境变量。因此 ``import app`` / ``import
  llm_client`` / ``import embedding`` 的顺序不再影响配置。
- 游戏会话传入配置文件路径时，每次请求优先读取游戏设置。Windows 单文件发行版不读取
  ``.env`` 或通用模型环境变量，用户可在游戏设置中启用在线模式。
- 之后所有 ``get_*`` 函数都**动态读取** ``os.environ``（每次调用重新取值），不缓存 snapshot；
  所以测试可以用 ``patch.dict(os.environ, ..., clear=True)`` 或 ``patch.object(settings,
  "get_llm_config", ...)`` 覆盖配置，不需要 reload 子模块。
- 占位值（如 ``LLM_API_KEY=your-api-key-here``）视为未配置；本模块只读取，不打印密钥。

超时语义
--------
- ``LLM_TIMEOUT`` 是**全局上限**（默认 12s，非法/非正数回退 12s，最大值硬 clamp 到 14s，始终低于
  客户端 ``ApiClient.PARSE_TIMEOUT`` 的 15s）。
- 各关上限见 ``STAGE_LLM_TIMEOUT_CAPS``：``context_archive=10s``、``starlight_festival=8s``；
  第 3/4 关不设关卡上限，直接使用全局值。
- 有效超时 = ``min(全局 LLM_TIMEOUT, 关卡上限, MAX_LLM_TIMEOUT)``；单次请求只尝试一次，不重试。
"""

from __future__ import annotations

import json
import math
import os
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urlsplit

from dotenv import load_dotenv

# ========== 0. 路径与 .env 加载（全进程唯一一次） ==========
SERVER_DIR = Path(__file__).resolve().parent
MODEL_SETTINGS_PATH: Path | None = None
BUNDLED = os.getenv("LUMINA_BUNDLED") == "1"
WINDOWS_BUNDLE = BUNDLED and sys.platform == "win32"
ENV_PATH = (
    Path.home() / "Library" / "Application Support" / "The Prompt Game" / ".env"
    if BUNDLED else SERVER_DIR / ".env"
)

DOTENV_LOADED = not WINDOWS_BUNDLE
if DOTENV_LOADED:
    load_dotenv(ENV_PATH, override=False)
if BUNDLED:
    # fastembed 和 huggingface_hub 在导入时读取环境，随包模型只离线使用。
    os.environ["HF_HUB_OFFLINE"] = "1"

# ========== 1. 服务与超时 ==========
DEFAULT_PORT = 5000
DEFAULT_LLM_TIMEOUT = 12.0
DEEPSEEK_URL = "https://api.deepseek.com"
DEEPSEEK_FLASH = "deepseek-flash"
# 客户端 ApiClient.PARSE_TIMEOUT 为 15s；服务端单次超时始终低于它，给客户端留出回退/兜底时间。
CLIENT_PARSE_TIMEOUT = 15.0
MAX_LLM_TIMEOUT = 14.0
STAGE_LLM_TIMEOUT_CAPS: dict[str, float] = {
    "context_archive": 10.0,
    "starlight_festival": 8.0,
}

# ========== 2. 输入校验上限 ==========
# app.py 边缘的硬上限（防滥用）；各关更严格的域上限见 INSTRUCTION_MAX_CHARS。
GLOBAL_INSTRUCTION_MAX_CHARS = 1000
# 各关指令上限。第 5 关超长时仍返回 200 clarify。
INSTRUCTION_MAX_CHARS: dict[str, int] = {
    "swan_lake": 200,
    "alchemy_table": 200,
    "ruin": 300,
    "flower_garden": 500,
    "context_archive": 200,
    "starlight_festival": 500,
}

# ========== 3. 第 2 关 fastembed / HuggingFace ==========
DEFAULT_HF_ENDPOINT = "https://huggingface.co"
DEFAULT_FASTEMBED_MODEL = "BAAI/bge-small-zh-v1.5"
DEFAULT_FASTEMBED_CACHE_DIR = SERVER_DIR / ".cache" / "fastembed"

# ========== 4. 占位值识别 ==========
_PLACEHOLDER_EXACT = {
    "",
    "none",
    "null",
    "todo",
    "placeholder",
    "changeme",
    "change-me",
    "your-api-key-here",
    "your-base-url",
    "your-model",
}
_PLACEHOLDER_PREFIXES = (
    "your-",
    "your_",
    "replace-",
    "replace_",
    "change-me",
    "changeme",
    "placeholder",
    "todo",
)
_PLACEHOLDER_RE = re.compile(r"^(?:<.*>|x{3,}|\*{3,}|sk-x{3,}.*)$", re.IGNORECASE)


def is_placeholder(value: object) -> bool:
    """是否为示例/占位值（空串、your-*、<...>、xxx 等）。"""
    if not isinstance(value, str):
        return True
    text = value.strip()
    if text.lower() in _PLACEHOLDER_EXACT:
        return True
    lowered = text.lower()
    if lowered.startswith(_PLACEHOLDER_PREFIXES):
        return True
    return bool(_PLACEHOLDER_RE.match(lowered))


def _read_first(*names: str) -> str:
    """按顺序读取别名环境变量；空白或占位值会被跳过，继续尝试下一个别名。"""
    for name in names:
        value = os.getenv(name, "").strip()
        if value and not is_placeholder(value):
            return value
    return ""


def _env_flag(name: str) -> bool:
    return os.getenv(name, "").strip().lower() in {"1", "true", "yes", "on"}


# ========== 5. LLM 配置 ==========
@dataclass(frozen=True)
class LLMConfig:
    """一次读取得到的在线灯灵配置（不可变值对象）。"""

    api_key: str = field(repr=False)
    base_url: str
    model: str
    timeout: float
    # 旧 .env 工作流保留原有行为。游戏内新增的兼容接口只向 DeepSeek 发送专用参数。
    send_thinking: bool = True

    @property
    def configured(self) -> bool:
        """是否具备发起在线请求的最小配置（占位值已在读取时过滤）。"""
        return bool(self.api_key and self.base_url and self.model)


def get_llm_timeout() -> float:
    """全局 ``LLM_TIMEOUT``：默认 12s，非法/非正数回退 12s，硬 clamp 到 ≤14s。"""
    if WINDOWS_BUNDLE:
        return DEFAULT_LLM_TIMEOUT
    raw = os.getenv("LLM_TIMEOUT", "").strip()
    if not raw:
        return DEFAULT_LLM_TIMEOUT
    return _normalize_timeout(raw)


def _normalize_timeout(value: object, default: float = DEFAULT_LLM_TIMEOUT) -> float:
    """把任意超时值规范化为 (0, MAX_LLM_TIMEOUT]；非法值回退 ``default``。"""
    try:
        parsed = float(value)  # type: ignore[arg-type]
    except (TypeError, ValueError):
        return default
    if not math.isfinite(parsed) or parsed <= 0:
        return default
    return min(parsed, MAX_LLM_TIMEOUT)


def effective_llm_timeout(timeout_cap: float | None = None, *, global_timeout: float | None = None) -> float:
    """计算单次 LLM 请求的有效超时：min(全局上限, 关卡上限, MAX_LLM_TIMEOUT)。

    ``timeout_cap`` 为关卡上限（如第 5 关 10s、第 6 关 8s）；缺省表示该关不设额外上限。
    ``global_timeout`` 缺省时读取当前 ``LLM_TIMEOUT``；``llm_client.post_chat`` 会传入
    ``get_llm_config().timeout``，保证 patch ``get_llm_config`` 时超时也随配置生效。
    不做重试：一次请求只尝试一次。
    """
    limit = get_llm_timeout() if global_timeout is None else _normalize_timeout(global_timeout)
    if timeout_cap is not None:
        limit = min(limit, _normalize_timeout(timeout_cap, default=limit))
    return min(limit, MAX_LLM_TIMEOUT)


def _game_model_config(path: Path) -> LLMConfig | None:
    """仅缺失配置时返回 None。损坏或清除的配置一律离线，不混用其他来源的密钥。"""
    offline = LLMConfig("", "", "", get_llm_timeout())
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return None
    except (OSError, ValueError, RecursionError):
        return offline
    if not isinstance(data, dict) or data.get("offline", False) is not False:
        return offline
    key, model, url = (data.get(name) for name in ("api_key", "model", "base_url"))
    if any(is_placeholder(value) or not value.isprintable() for value in (key, model, url)):
        return offline
    if not key.isascii() or " " in key or re.search(r"[\s?#\\]", url):
        return offline
    if url.rstrip("/").lower() in {"deepseek.com", "api.deepseek.com"}:
        url = DEEPSEEK_URL
    try:
        parts = urlsplit(url)
        host, port = parts.hostname, parts.port
    except ValueError:
        return offline
    if not host or port == 0 or "%" in host:
        return offline
    if ":" not in host and any(
        not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label)
        for label in host.split(".")
    ):
        return offline
    # 只接受主机和可选端口。拒绝 URL 中的用户名、密码和不完整的 IPv6 地址。
    authority = f"[{host}]" if ":" in host else host
    if port is not None:
        authority += f":{port}"
    if parts.netloc.lower() != authority:
        return offline
    local_http = parts.scheme == "http" and host in {"localhost", "127.0.0.1", "::1"}
    if parts.scheme != "https" and not local_http:
        return offline
    prefix = parts.path.rstrip("/").removesuffix("/chat/completions").rstrip("/")
    if host == "deepseek.com" and port is None:
        authority = "api.deepseek.com"
    model = model.strip()
    if authority == "api.deepseek.com" and model.casefold() == "deepseek flash":
        model = DEEPSEEK_FLASH
    return LLMConfig(
        api_key=key,
        base_url=f"{parts.scheme}://{authority}{prefix}",
        model=model,
        timeout=offline.timeout,
        send_thinking=host == "deepseek.com" or host.endswith(".deepseek.com"),
    )


def get_llm_config() -> LLMConfig:
    """优先读取游戏设置。Windows 单文件版在用户配置前默认离线。"""
    if MODEL_SETTINGS_PATH is not None:
        config = _game_model_config(MODEL_SETTINGS_PATH)
        if config is not None:
            return config
    if WINDOWS_BUNDLE:
        return LLMConfig("", DEEPSEEK_URL, DEEPSEEK_FLASH, DEFAULT_LLM_TIMEOUT)
    return LLMConfig(
        api_key=_read_first("LLM_API_KEY", "DEEPSEEK_API_KEY"),
        base_url=_read_first("LLM_BASE_URL", "DEEPSEEK_BASE_URL").rstrip("/"),
        model=_read_first("LLM_MODEL", "DEEPSEEK_MODEL"),
        timeout=get_llm_timeout(),
    )


# ========== 6. Flask 服务 ==========
def get_port(default: int = DEFAULT_PORT) -> int:
    """读取 ``PORT``；非法或越界时回退默认 5000。"""
    raw = os.getenv("PORT", "").strip()
    if not raw:
        return default
    try:
        value = int(raw)
    except ValueError:
        return default
    return value if 1 <= value <= 65535 else default


# ========== 7. 第 2 关嵌入模型配置 ==========
@dataclass(frozen=True)
class HFConfig:
    endpoint: str
    cache_dir: str
    model: str
    offline: bool


def get_hf_config() -> HFConfig:
    """动态读取 HuggingFace / fastembed 配置。

    - ``HF_ENDPOINT``：缺省 ``https://huggingface.co``；显式设置（如镜像）原样尊重。
    - 缓存目录：``FASTEMBED_CACHE_DIR`` > ``FASTEMBED_CACHE_PATH`` > ``server/.cache/fastembed``。
    - 模型：``FASTEMBED_MODEL``，缺省 ``BAAI/bge-small-zh-v1.5``。
    - ``HF_HUB_OFFLINE``：1/true/yes/on 视为离线模式。
    """
    if BUNDLED:
        return HFConfig(DEFAULT_HF_ENDPOINT, str(DEFAULT_FASTEMBED_CACHE_DIR), DEFAULT_FASTEMBED_MODEL, True)
    endpoint = os.getenv("HF_ENDPOINT", "").strip() or DEFAULT_HF_ENDPOINT
    cache_dir = (
        os.getenv("FASTEMBED_CACHE_DIR", "").strip()
        or os.getenv("FASTEMBED_CACHE_PATH", "").strip()
        or str(DEFAULT_FASTEMBED_CACHE_DIR)
    )
    model = os.getenv("FASTEMBED_MODEL", "").strip() or DEFAULT_FASTEMBED_MODEL
    return HFConfig(endpoint=endpoint, cache_dir=cache_dir, model=model, offline=_env_flag("HF_HUB_OFFLINE"))


__all__ = [
    "BUNDLED",
    "CLIENT_PARSE_TIMEOUT",
    "DEFAULT_FASTEMBED_CACHE_DIR",
    "DEFAULT_FASTEMBED_MODEL",
    "DEFAULT_HF_ENDPOINT",
    "DEFAULT_LLM_TIMEOUT",
    "DEFAULT_PORT",
    "DOTENV_LOADED",
    "ENV_PATH",
    "GLOBAL_INSTRUCTION_MAX_CHARS",
    "HFConfig",
    "INSTRUCTION_MAX_CHARS",
    "LLMConfig",
    "MAX_LLM_TIMEOUT",
    "MODEL_SETTINGS_PATH",
    "SERVER_DIR",
    "STAGE_LLM_TIMEOUT_CAPS",
    "WINDOWS_BUNDLE",
    "effective_llm_timeout",
    "get_hf_config",
    "get_llm_config",
    "get_llm_timeout",
    "get_port",
    "is_placeholder",
]
