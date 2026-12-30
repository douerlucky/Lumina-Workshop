"""Shared server payload and licenses for desktop releases."""
from hashlib import sha256
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / "server"
MODEL = Path(".cache/fastembed/models--Qdrant--bge-small-zh-v1.5")
NAME = "The Prompt Game"
GODOT = "https://github.com/godotengine/godot-builds/releases/download/4.8-stable/Godot_v4.8-stable"


def run(*cmd, **options):
    subprocess.run(cmd, check=True, cwd=ROOT,
                   creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), **options)


def copy_server(server, model_source=SERVER / MODEL):
    # Allow-list the application and exact model files. Never copy a venv, .env or a HF home.
    server.mkdir()
    for module in ["app", "errors", "game_session", "llm_client", "settings", "validation"]:
        shutil.copyfile(SERVER / f"{module}.py", server / f"{module}.py")
    for package in ("stages", "react"):
        for source in (SERVER / package).rglob("*.py"):
            target = server / source.relative_to(SERVER)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
    revision = (model_source / "refs/main").read_text(encoding="ascii").strip()
    if len(revision) != 40 or any(c not in "0123456789abcdef" for c in revision):
        raise ValueError("Invalid local HF snapshot revision")
    files = ["config.json", "model_optimized.onnx", "special_tokens_map.json",
             "tokenizer.json", "tokenizer_config.json"]
    paths = [f"snapshots/{revision}/{name}" for name in files]
    for item in ["refs/main", *paths]:
        target = server / MODEL / item
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(model_source / item, target)
    # Windows and macOS may share a model cache. Keep only shipped files and
    # write paths in a form fastembed can resolve on either platform.
    metadata = json.loads((model_source / "files_metadata.json").read_text(encoding="utf-8"))
    metadata = {key.replace("\\", "/"): value for key, value in metadata.items()}
    (server / MODEL / "files_metadata.json").write_text(
        json.dumps({key: metadata[key] for key in paths}), encoding="utf-8")


def copy_notices(game, godot, cache, client=ROOT / "client"):
    notices = cache / "notices.gd"
    notices.write_text('''extends SceneTree
func _initialize():
    var file := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
    file.store_string(Engine.get_license_text() + "\\n")
    file.store_string(JSON.stringify(Engine.get_copyright_info(), "  ") + "\\n")
    file.store_string(JSON.stringify(Engine.get_license_info(), "  "))
    file.close()
    quit()
''', encoding="utf-8")
    run(godot, "--headless", "--path", client, "--script", notices,
        "--", game / "Godot-LICENSE.txt")
    shutil.copyfile(ROOT / "docs/CREDITS.md", game / "CREDITS.md")
    shutil.copyfile(ROOT / "docs/THIRD-PARTY-NOTICES.txt", game / "THIRD-PARTY-NOTICES.txt")
    shutil.copyfile(ROOT / "client/assets/fonts/OFL.txt", game / "OFL.txt")
    for name in ["SOURCES.txt", "bgm/ATTRIBUTION.txt", "bgm/license_cc_by_4.0.txt"]:
        shutil.copy(ROOT / "client/assets/audio" / name, game)
    if (any(game.rglob("*.env")) or any(game.rglob("model_settings*.json"))
            or not (game / "Godot-LICENSE.txt").is_file()):
        raise ValueError("Unexpected local configuration or missing Godot notices")


def fetch(path, url, digest, byte_range=None, compressed_sha256=None):
    """Cache complete, verified archives only."""
    if path.is_file() and sha256(path.read_bytes()).hexdigest() == digest:
        return path
    print("Downloading", path.name, flush=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        part = Path(tmp) / "download"
        options = ["--range", byte_range, "--max-filesize", "120000000"] if byte_range else []
        run("/usr/bin/curl", "-fsSL", "--retry", "3", "--connect-timeout", "20",
            "--max-time", "900", *options, url, "-o", part)
        if byte_range:
            # Exact DEFLATE stream of the template in Godot 4.8 stable.
            # Skip over 1 GB of templates for unrelated platforms.
            compressed = part.read_bytes()
            if sha256(compressed).hexdigest() != compressed_sha256:
                raise ValueError("Unexpected Godot template range. Check your download proxy.")
            part.write_bytes(zlib.decompress(compressed, -15))
        if sha256(part.read_bytes()).hexdigest() != digest:
            raise ValueError(f"Checksum mismatch: {path.name}")
        part.replace(path)
    return path


def mac_editor(work, cache):
    editor = fetch(cache / "godot48.zip", GODOT + "_macos.arm64.zip",
                   "dfeed8673bc0795672fd895cec7ec0b0a7fe11185b1bff75cfe9883af6f1868a")
    run("/usr/bin/ditto", "-xk", editor, work)
    return work / "Godot.app/Contents/MacOS/Godot"
