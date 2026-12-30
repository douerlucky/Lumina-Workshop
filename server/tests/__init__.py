"""后端离线测试包。

确保无论从 ``server/`` 还是仓库根目录运行 unittest，``stages`` / ``llm_client`` / ``app`` 都可导入。
运行方式（推荐在 server 目录）::

    python -m unittest discover -s tests -v
"""

import logging
import sys
from pathlib import Path

SERVER_DIR = Path(__file__).resolve().parent.parent
if str(SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(SERVER_DIR))

# 测试会故意触发模型加载失败/LLM 异常路径；挂 NullHandler 避免预期日志的 traceback 干扰测试输出。
for _logger_name in ("stages", "app"):
    logging.getLogger(_logger_name).addHandler(logging.NullHandler())
