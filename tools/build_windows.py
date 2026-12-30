"""Build a single Windows x64 EXE. The game loads online credentials only from user settings."""
import argparse
from datetime import datetime
from hashlib import sha256
from pathlib import Path
import os
import platform
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

from build_common import GODOT, NAME, ROOT, SERVER, copy_notices, copy_server, fetch, mac_editor, run

EMBED = "python-3.13.9-embed-amd64.zip"
EMBED_SHA256 = "91d828c2da3a029b41699e918674a0cb379c02cf20dab9c501306885f837402a"


def install_runtime(server, cache, redist):
    archive = cache / EMBED
    if not archive.exists():
        urllib.request.urlretrieve(f"https://www.python.org/ftp/python/3.13.9/{EMBED}", archive)
    if sha256(archive.read_bytes()).hexdigest() != EMBED_SHA256:
        raise ValueError(f"Unexpected Python runtime checksum: {archive}")
    runtime = server / "runtime"
    with zipfile.ZipFile(archive) as embed:
        embed.extractall(runtime)
    # _pth confines imports to the bundled library, wheels and server root.
    (runtime / "python313._pth").write_text("python313.zip\n.\n..\npackages\n", encoding="ascii")
    for dll in ["msvcp140.dll", "msvcp140_1.dll", "msvcp140_2.dll", "msvcp140_atomic_wait.dll",
                "vcruntime140.dll", "vcruntime140_1.dll", "concrt140.dll"]:
        shutil.copyfile(redist / dll, runtime / dll)
    licenses = redist.parent.parent / "info/licenses"
    if licenses.is_dir():
        shutil.copytree(licenses, runtime / "vc-runtime-licenses")
    wheels = cache / "wheels"
    pip = [sys.executable, "-m", "pip", "--disable-pip-version-check"]
    if not (wheels / ".complete").is_file():
        run(*pip, "wheel", "-r", SERVER / "requirements.txt", "--wheel-dir", wheels)
        (wheels / ".complete").touch()
    run(*pip, "install", "--no-index", "--find-links", wheels, "--no-compile",
        "--no-warn-script-location", "--target", runtime / "packages", "-r", SERVER / "requirements.txt")
    # pip's generated command line tools embed the developer's interpreter path.
    for exe in (runtime / "packages/bin").glob("*.exe"):
        exe.unlink()


def mac_tools(work, cache):
    root = cache / "windows"
    root.mkdir(exist_ok=True)
    template = fetch(root / "windows_release_x86_64.exe", GODOT + "_export_templates.tpz",
                     "582330ed96d4981bc408e6db5cf2c46033c5e46c43254f229a6ab1ee1711f9eb",
                     "1313683759-1351034594",
                     "fb10a7ce8db077dfc50e344eb49544dd1a40bfa62cca638813d3892a4f8b2fe1")
    archive = fetch(root / "go.tar.gz", "https://go.dev/dl/go1.27.5.darwin-arm64.tar.gz",
                    "fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0")
    run("/usr/bin/tar", "-xzf", archive, "-C", work)
    return mac_editor(work, cache), template, work / "go/bin/go"


def build_launcher(go, exe):
    env = dict(os.environ, GOOS="windows", GOARCH="amd64", CGO_ENABLED="0", GOTOOLCHAIN="local")
    subprocess.run([go, "build", "-buildvcs=false", "-trimpath", "-ldflags=-s -w -H=windowsgui",
                    "-o", exe, "."], env=env, cwd=ROOT / "tools/windows_launcher", check=True)


def export_game(work, game, godot, template, log):
    client = work / "client"
    shutil.copytree(ROOT / "client", client, ignore=shutil.ignore_patterns(
        ".godot", ".DS_Store", "*.env", "model_settings*.json", "__pycache__", "tests"))
    # Only the self-contained build should refuse external services or scripts.
    preset = client / "export_presets.cfg"
    text = preset.read_text(encoding="utf-8").replace('custom_features=""', 'custom_features="bundled_windows"', 1)
    if template:
        text = text.replace('custom_template/release=""', f'custom_template/release="{template.as_posix()}"', 1)
    if 'custom_features="bundled_windows"' not in text:
        raise RuntimeError("Missing bundled_windows export feature")
    preset.write_text(text, encoding="utf-8")
    cmd = [godot, "--headless", "--path", client]
    run(*cmd, "--import", stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
    exe = game / f"{NAME}.exe"
    with log.open("wb") as stream:
        run(*cmd, "--export-release", "Windows Desktop", exe, stdout=stream, stderr=subprocess.STDOUT)
    if not exe.is_file() or "ERROR:" in log.read_text(encoding="utf-8"):
        raise RuntimeError(f"Check the export log: {log}")
    copy_notices(game, godot, work, client)
    shutil.copyfile(ROOT / "tools/windows-readme.txt", game / "开始游戏.txt")


def is_private(name):
    name = name.lower()
    return (name.endswith((".env", "_key", ".pfx", ".pem", ".p12")) or
            name.startswith((".env.", "model_settings")) or name == "export_credentials.cfg")


def package_public(launcher, game):
    # zipfile records absolute member offsets after the PE prefix, as expected by Go.
    with zipfile.ZipFile(launcher, "a", compression=zipfile.ZIP_DEFLATED, compresslevel=5) as archive:
        for item in sorted(game.rglob("*")):
            if item.is_file():
                if is_private(item.name):
                    raise ValueError("Refusing private data in a public payload")
                archive.write(item, item.relative_to(game).as_posix())


def verify_package(exe):
    required = {f"{NAME}.exe", "server/runtime/python.exe", "server/runtime/python313.dll",
                "server/game_session.py", "server/runtime/packages/fastembed/__init__.py",
                "server/runtime/packages/onnxruntime/__init__.py", "Godot-LICENSE.txt"}
    with zipfile.ZipFile(exe) as archive:
        names = archive.namelist()
        if not required.issubset(names) or not any(name.endswith("/model_optimized.onnx") for name in names):
            raise ValueError("Incomplete Windows payload")
        if any(is_private(Path(name).name) for name in names):
            raise ValueError("Private configuration is not permitted in this payload")
        if archive.testzip():
            raise ValueError("Corrupt Windows payload")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mac = sys.platform == "darwin" and platform.machine() == "arm64"
    parser.add_argument("--godot", type=Path, help="Windows: Godot 4.8 with Windows templates")
    parser.add_argument("--redist", type=Path, help="Windows: VC 14 x64 CRT redist DLL directory")
    parser.add_argument("--runtime", type=Path, help="Reuse a trusted Windows server/runtime directory")
    parser.add_argument("--cache", type=Path, default=Path.home() / "Library/Caches/lumina-workshop"
                        if mac else ROOT / "builds/downloads")
    args = parser.parse_args()
    if mac:
        if not args.runtime:
            parser.error("Mac cross-builds require --runtime pointing to a Windows x64 server/runtime directory")
    elif sys.platform == "win32":
        if not args.godot or not shutil.which("go"):
            parser.error("Install Go 1.25+ and specify --godot")
        if not args.runtime and (not args.redist or sys.version_info[:2] != (3, 13) or struct.calcsize("P") != 8):
            parser.error("Use Windows x64 CPython 3.13 and --redist, or supply --runtime")
    else:
        parser.error("Build on Windows x64 or Apple Silicon macOS")
    if args.runtime and not (args.runtime / "python313._pth").is_file():
        parser.error("Expected the isolated Windows x64 CPython 3.13 game runtime")
    cache = args.cache.resolve()
    cache.mkdir(exist_ok=True, parents=True)
    stamp = datetime.now().strftime("Windows-x64-%Y%m%d-%H%M%S")
    out = ROOT / "builds" / stamp
    out.mkdir(parents=True)
    print("Output:", out, flush=True)
    with tempfile.TemporaryDirectory(prefix="tpg-") as temp:
        work = Path(temp)
        if mac:
            godot, template, go = mac_tools(work, cache)
        else:
            godot, template, go = args.godot.resolve(), None, shutil.which("go")
        game = work / "game"
        game.mkdir()
        server = game / "server"
        copy_server(server)
        if args.runtime:
            shutil.copytree(args.runtime, server / "runtime",
                            ignore=shutil.ignore_patterns("__pycache__", "*.pyc", ".DS_Store"))
        else:
            install_runtime(server, cache, args.redist)
        if not mac:
            run(server / "runtime/python.exe", "-B", "-X", "utf8", "-c",
                "import game_session, app; from stages.alchemy_table.parser import get_matcher; "
                "assert get_matcher().match('冰凉的蓝色药水')['best_id'] == 'cold'")
        export_game(work, game, godot, template, out / "export.log")
        launcher = work / "launcher.exe"
        build_launcher(go, launcher)
        package_public(launcher, game)
        verify_package(launcher)
        public = out / "The-Prompt-Game-Public.exe"
        shutil.move(str(launcher), public)
        print("Public:", public)


if __name__ == "__main__":
    main()
