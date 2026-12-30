import json
from pathlib import Path
from PIL import Image


def main() -> None:
    base_dir: Path = Path(__file__).resolve().parent
    atlas_path: Path = base_dir / "swan_lake_props.atlas.json"
    out_dir: Path = base_dir / "sliced"
    out_dir.mkdir(exist_ok=True)

    cfg: dict = json.loads(atlas_path.read_text(encoding="utf-8"))
    sheet: Image.Image = Image.open(base_dir / cfg["image"])

    for name, info in cfg["sprites"].items():
        x, y, w, h = info["region"]
        crop: Image.Image = sheet.crop((x, y, x + w, y + h))
        crop.save(out_dir / f"{name}.png")

    print(f"切图完成：共 {len(cfg['sprites'])} 张，已保存到 {out_dir}")


if __name__ == "__main__":
    main()
