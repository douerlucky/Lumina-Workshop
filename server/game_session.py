"""Serve the Godot session on loopback until the game's stdin pipe closes."""

import argparse
import logging
import os
import sys
import threading
import time
from pathlib import Path

from werkzeug.serving import WSGIRequestHandler, make_server

SERVER_DIR = Path(__file__).resolve().parent

# The Windows portable build includes the complete stage 2 snapshot.
# Set this before importing the stages so first use needs no network.
if Path(sys.executable).parent == SERVER_DIR / "runtime":
    os.environ.setdefault("HF_HUB_OFFLINE", "1")


class WindowsGameHandler(WSGIRequestHandler):
    """Let Godot finish reading a response before closing the loopback socket."""

    def finish(self) -> None:
        super().finish()
        # The Windows client can see a hangup and unread data in the same poll
        # (reproducible under Wine). Wait for the reader to close first. This
        # happens after flushing the response, in this request's worker only.
        self.connection.settimeout(0.5)
        try:
            self.connection.recv(1)
        except OSError:
            pass


def _announce_port(port: int) -> None:
    # Write bytes so Windows text mode cannot turn the handshake into CRLF.
    sys.stdout.buffer.write(f"LUMINA_PORT={port}\n".encode("ascii"))
    sys.stdout.buffer.flush()
    # Godot only reads the handshake. Further logs, including native library
    # warnings, could fill the pipes and block a request indefinitely.
    with open(os.devnull, "wb") as sink:
        os.dup2(sink.fileno(), sys.stdout.fileno())
        os.dup2(sink.fileno(), sys.stderr.fileno())


def _wait_for_disconnect() -> None:
    fd = sys.stdin.fileno()
    if sys.platform == "win32" and not sys.stdin.isatty():
        # A blocking CRT read can stall the first NumPy import. Check Godot's
        # pipe without changing its mode (some Windows handles reject PIPE_NOWAIT).
        import _winapi
        import msvcrt

        handle = msvcrt.get_osfhandle(fd)
        while True:
            try:
                available = _winapi.PeekNamedPipe(handle)[0]
            except BrokenPipeError:
                return
            if available:
                os.read(fd, available)
            time.sleep(0.3)
    else:
        while os.read(fd, 1):
            pass


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dynamic-port", action="store_true", help="Announce an OS-assigned port to Godot")
    parser.add_argument("--bundled", action="store_true", help="Use bundled resources and a dynamic port")
    parser.add_argument("--model-settings", type=Path, help="Absolute path to the game's model_settings.json")
    args = parser.parse_args()
    if args.model_settings is not None and not args.model_settings.is_absolute():
        parser.error("--model-settings requires an absolute path")
    if args.bundled:
        # Python -I excludes both the working directory and the script directory.
        sys.path.insert(0, str(SERVER_DIR))
        os.environ["LUMINA_BUNDLED"] = "1"
    import settings

    settings.MODEL_SETTINGS_PATH = args.model_settings
    from app import app

    # The launcher owns the pipe. Avoid accumulating per-request access logs in it.
    logging.getLogger("werkzeug").setLevel(logging.WARNING)
    dynamic = args.bundled or args.dynamic_port
    handler = WindowsGameHandler if settings.WINDOWS_BUNDLE else WSGIRequestHandler
    with make_server("127.0.0.1", 0 if dynamic else 5000, app,
                     threaded=True, request_handler=handler) as server:
        if dynamic:
            _announce_port(server.server_port)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            _wait_for_disconnect()
        finally:
            server.shutdown()
            worker.join()


if __name__ == "__main__":
    main()
