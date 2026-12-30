"""桌面会话协议测试：端口经管道回传，关闭管道后后端自动退出。"""

import json
import os
import queue
import subprocess
import sys
import tempfile
import threading
import unittest
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "game_session.py"


class LocalChatHandler(BaseHTTPRequestHandler):
    """只接收测试用假令牌，不记录请求正文和请求头。"""
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.calls.append((self.path, self.headers.get("Authorization") == "Bearer ui-key",
                                  body["model"], "thinking" in body))
        self.send_response(200)
        self.end_headers()
        result = {"intent": "clarify", "question": "stub"}
        self.wfile.write(json.dumps({"choices": [{"message": {"content": json.dumps(result)}}]}).encode())

    def log_message(self, *args):
        pass


class GameSessionTests(unittest.TestCase):
    def parse(self, port):
        conn = HTTPConnection("127.0.0.1", port, timeout=5)
        try:
            conn.request("POST", "/api/parse", json.dumps({"level_id": "ruin", "instruction": "test"}),
                         {"Content-Type": "application/json"})
            response = conn.getresponse()
            return response.status, json.load(response)
        finally:
            conn.close()

    def check_game_settings(self, port, path):
        with HTTPServer(("127.0.0.1", 0), LocalChatHandler) as provider:
            provider.calls = []
            worker = threading.Thread(target=provider.serve_forever, daemon=True)
            worker.start()
            try:
                url = f"http://127.0.0.1:{provider.server_port}/v1"
                for model in ("one", "two"):
                    data = {"base_url": url, "model": model, "api_key": "ui-key"}
                    path.write_text(json.dumps(data), encoding="utf-8")
                    self.assertEqual(self.parse(port), (200, {"intent": "clarify", "question": "stub"}))
                path.write_text('{"offline":true}', encoding="utf-8")
                self.assertEqual(self.parse(port)[0], 503)
                self.assertEqual(provider.calls, [
                    ("/v1/chat/completions", True, "one", False),
                    ("/v1/chat/completions", True, "two", False),
                ])
            finally:
                provider.shutdown()
                worker.join()

    def test_bundled_and_source_sessions(self):
        for flag in ("--bundled", "--dynamic-port"):
            with self.subTest(flag=flag), tempfile.TemporaryDirectory() as home:
                command = [sys.executable, "-B", "-X", "utf8"]
                if flag == "--bundled":
                    command.append("-I")
                path = Path(home) / "model_settings.json"
                env = {"HOME": home, "USERPROFILE": home, "PATH": os.defpath,
                       "PYTHON_DOTENV_DISABLED": "1", "NO_PROXY": "*"}
                if os.name == "nt":
                    env.update(SystemRoot=os.environ["SystemRoot"], TEMP=home, TMP=home)
                with subprocess.Popen(
                    [*command, SCRIPT, flag, "--model-settings", path],
                    cwd=home,
                    env=env,
                    stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                ) as process:
                    try:
                        # Windows select() works only on sockets, not anonymous pipes.
                        result = queue.Queue()
                        reader = threading.Thread(target=lambda: result.put(process.stdout.readline()), daemon=True)
                        reader.start()
                        line = result.get(timeout=20)
                        self.assertRegex(line, rb"^LUMINA_PORT=[1-9][0-9]*\n$")
                        port = int(line.split(b"=")[1])
                        conn = HTTPConnection("127.0.0.1", port, timeout=5)
                        try:
                            conn.request("GET", "/health")
                            self.assertEqual(json.load(conn.getresponse()), {"ok": True})
                        finally:
                            conn.close()
                        self.check_game_settings(port, path)
                        process.stdin.close()
                        self.assertEqual(process.wait(timeout=5), 0)
                    finally:
                        if process.poll() is None:
                            process.kill()
