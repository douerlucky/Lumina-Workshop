"""Build and smoke-test a self-contained Apple Silicon .app and its distributable ZIP."""

import argparse
from datetime import datetime
from hashlib import sha256
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile

from build_common import GODOT, MODEL, NAME, ROOT, SERVER, copy_notices, copy_server, fetch, mac_editor, run

CACHE = Path.home() / "Library/Caches/lumina-workshop"
PYTHON = ("https://github.com/astral-sh/python-build-standalone/releases/download/20261215/"
          "cpython-3.13.18%2B20261215-aarch64-apple-darwin-install_only_stripped.tar.gz")


def export_client(work, cache, output):
    godot = mac_editor(work, cache)
    template = fetch(cache / "macos-4.8.zip", GODOT + "_export_templates.tpz",
                     "f96640cbbf5c126cd32f021459a08635e184aa04a7d98aabf10cbaec97946197",
                     "848789161-967003618",
                     "394e3f83dd92f04ab2d14dba66b5c8b2a06b1af71a2a0183209ed06f3f1f938b")
    # Keep platform caches and absolute paths out of the synced project.
    client = work / "client"
    shutil.copytree(ROOT / "client", client, ignore=shutil.ignore_patterns(
        ".godot", ".DS_Store", ".env", "model_settings*.json", "__pycache__", "tests"))
    preset = client / "export_presets.cfg"
    common, mac = preset.read_text(encoding="utf-8").split("[preset.1.options]")
    mac = mac.replace('custom_template/release=""', f'custom_template/release="{template}"')
    preset.write_text(common + "[preset.1.options]" + mac, encoding="utf-8")
    cmd = [godot, "--headless", "--path", client]
    # The project font UID is resolved only after the first asset import.
    run(*cmd, "--import", stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
    app = work / f"{NAME}.app"
    log = output / "export.log"
    with log.open("wb") as stream:
        run(*cmd, "--export-release", "macOS", app, stdout=stream, stderr=subprocess.STDOUT)
    if "ERROR:" in log.read_text(encoding="utf-8") or not (app / "Contents/MacOS" / NAME).is_file():
        raise RuntimeError(f"Godot export failed. Check {log}")
    return app, godot, client


def install_runtime(work, cache, resources):
    archive = fetch(cache / "python-arm64.tar.gz", PYTHON,
                    "d48c41b0e03bb060c3a87e18b00e4b1947671fb0286fa6c9066e1637f40c82c8")
    run("/usr/bin/tar", "-xzf", archive, "-C", work)
    runtime = work / "python"
    python = runtime / "bin/python3"
    requirements = SERVER / "requirements.txt"
    wheels = cache / ("wheels-313-" + sha256(requirements.read_bytes()).hexdigest()[:12])
    pip = [python, "-I", "-B", "-m", "pip", "--disable-pip-version-check"]
    if not (wheels / ".complete").is_file():
        run(*pip, "wheel", "-r", requirements, "--wheel-dir", wheels)
        (wheels / ".complete").touch()
    run(*pip, "install", "--quiet", "--no-index", "--find-links", wheels,
        "--no-compile", "-r", requirements)
    model = SERVER / MODEL
    if not (model / "files_metadata.json").is_file():
        # Fresh checkouts do not track server/.cache. Download outside the repo.
        model = cache / MODEL.name
        if not (model / "files_metadata.json").is_file():
            run(python, "-I", "-B", "-c", "from fastembed import TextEmbedding; import sys; "
                "TextEmbedding(model_name='BAAI/bge-small-zh-v1.5', cache_dir=sys.argv[1])", cache)
    server = resources / "server"
    copy_server(server, model)
    # Do not ship pip or command scripts with absolute interpreter paths.
    dest = server / "runtime"
    (dest / "bin").mkdir(parents=True)
    shutil.copy(python, dest / "bin/python3")
    shutil.copytree(runtime / "lib", dest / "lib", ignore=shutil.ignore_patterns(
        "__pycache__", "*.pyc", "pip", "pip-*.dist-info", "pkgconfig", "ensurepip"))
    for binary in [dest / "bin/python3", *dest.rglob("*.so"), *dest.rglob("*.dylib")]:
        run("/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", binary,
            stderr=subprocess.PIPE)


def smoke_test(app, work, output):
    """Use an empty HOME without online credentials, developer tools or existing saves."""
    home = work / "home"
    home.mkdir()
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin", "PYTHON_DOTENV_DISABLED": "1",
           "NO_PROXY": "*", "TMPDIR": str(home)}
    log = output / "startup.log"
    with log.open("wb") as stream:
        run(app / "Contents/MacOS" / NAME, "--headless", "--verbose", "--max-fps", "60",
            "--quit-after", "600", env=env, stdout=stream, stderr=subprocess.STDOUT, timeout=60)
    text = log.read_text(encoding="utf-8")
    if "ERROR:" in text or not re.search(r"Local backend ready at 127\.0\.0\.1:\d+", text):
        raise RuntimeError(f"Game did not connect to the bundled server. Check {log}")
    server = app / "Contents/Resources/server"
    run(server / "runtime/bin/python3", "-I", "-B", "-X", "utf8", "-c", """
import os, sys
sys.path.insert(0, sys.argv[1])
os.environ['LUMINA_BUNDLED'] = '1'
from app import app
client = app.test_client()
def parse(level, text):
    return client.post('/api/parse', json=dict(level_id=level, instruction=text)).json
assert parse('swan_lake', '呼唤白色的天鹅')['actions'] == ['cross']
assert parse('alchemy_table', '冰凉的蓝色药水')['actions'] == ['cold']
""", server, env=env, timeout=90)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, default=CACHE)
    parser.add_argument("--output", type=Path, default=ROOT / "builds")
    args = parser.parse_args()
    if sys.platform != "darwin" or platform.machine() != "arm64":
        parser.error("Run natively on an Apple Silicon Mac")
    cache = args.cache.resolve()
    cache.mkdir(exist_ok=True, parents=True)
    output = args.output.resolve() / datetime.now().strftime("macOS-arm64-%Y%m%d-%H%M%S")
    output.mkdir(parents=True)
    print("Output:", output, flush=True)
    with tempfile.TemporaryDirectory(prefix="lumina-") as temp:
        work = Path(temp)
        app, godot, client = export_client(work, cache, output)
        print("Installing the local server and model", flush=True)
        install_runtime(work, cache, app / "Contents/Resources")
        copy_notices(app / "Contents/Resources", godot, work, client)
        run("/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", app)
        print("Checking the game, local connection and offline model", flush=True)
        smoke_test(app, work, output)
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
        archive = output / "The-Prompt-Game-macOS-arm64.zip"
        run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", app, archive)
        shutil.move(str(app), output / app.name)
        print(output / app.name, archive, sep="\n")


if __name__ == "__main__":
    main()
