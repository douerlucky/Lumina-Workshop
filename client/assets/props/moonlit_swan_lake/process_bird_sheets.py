"""把 4 列 × 2 行的鸟类精灵表规范成 4×2 个 32×32 单元格（128×64）的标准图集。

用法（在任意目录运行均可）：
    py process_bird_sheets.py

约定：
- swan_sheet.png  第 1 行 idle_float，第 2 行 swim
- goose_sheet.png 第 1 行 waddle_chase，第 2 行 honk_flap
- 两张源图都严格等分为 4 列 × 2 行，朝右、透明背景。

像素规范：
1. 用 alpha 通道裁掉每个单元格四周的透明边；
2. 整张表共用同一个缩放比例，默认保持 1:1，不放大（保留像素颗粒，也保留
   天鹅与大鹅之间的相对大小）；只有源单元格放不下 32×32 时才用最近邻缩小；
3. 每一帧水平居中、底部对齐，放进 32×32 的透明单元格；
4. 只读取源图，输出 swan_sheet_32.png 与 goose_sheet_32.png，不覆盖源图。
"""

from pathlib import Path
import sys

from PIL import Image

COLS = 4
ROWS = 2
CELL = 32

SHEETS = {
    "swan_sheet.png": {
        "output": "swan_sheet_32.png",
        "row_animations": ["idle_float", "swim"],
    },
    "goose_sheet.png": {
        "output": "goose_sheet_32.png",
        "row_animations": ["waddle_chase", "honk_flap"],
    },
}


def _alpha_bbox(cell: Image.Image):
    """返回 alpha 非零内容的包围盒；整格全透明时返回 None。"""
    return cell.getchannel("A").getbbox()


def normalize_sheet(source: Path, target: Path, row_animations: list[str]) -> None:
    """读取一张 4×2 精灵表，重新排版为 4×2 个 32×32 单元格并保存。"""
    with Image.open(source) as raw:
        sheet = raw.convert("RGBA")

    if sheet.width % COLS != 0 or sheet.height % ROWS != 0:
        raise ValueError(
            f"{source.name} 尺寸为 {sheet.width}×{sheet.height}，无法严格等分为 {COLS} 列 × {ROWS} 行"
        )

    cell_w = sheet.width // COLS
    cell_h = sheet.height // ROWS

    # 1. 严格按 4×2 网格切分，并裁掉每一帧的透明边。
    sprites: list[list[Image.Image | None]] = []
    max_w = 1
    max_h = 1
    for row in range(ROWS):
        row_sprites: list[Image.Image | None] = []
        for col in range(COLS):
            box = (
                col * cell_w,
                row * cell_h,
                (col + 1) * cell_w,
                (row + 1) * cell_h,
            )
            cell = sheet.crop(box)
            bbox = _alpha_bbox(cell)
            if bbox is None:
                row_sprites.append(None)
                continue
            sprite = cell.crop(bbox)
            max_w = max(max_w, sprite.width)
            max_h = max(max_h, sprite.height)
            row_sprites.append(sprite)
        sprites.append(row_sprites)

    # 2. 整张表共用一个比例：不放大；只有超出 32×32 时才用最近邻缩小。
    scale = min(1.0, CELL / max_w, CELL / max_h)

    # 3. 每帧居中 + 底部对齐，重新拼成 128×64 的透明底图集。
    atlas = Image.new("RGBA", (COLS * CELL, ROWS * CELL), (0, 0, 0, 0))
    for row in range(ROWS):
        for col in range(COLS):
            sprite = sprites[row][col]
            if sprite is None:
                print(
                    f"  ! {source.name} 第 {row + 1} 行第 {col + 1} 帧为空，已留透明格",
                    file=sys.stderr,
                )
                continue
            new_w = max(1, round(sprite.width * scale))
            new_h = max(1, round(sprite.height * scale))
            # 即使比例为 1:1 也走这条最近邻路径，绝不使用双线性/双三次插值。
            scaled = sprite.resize((new_w, new_h), Image.Resampling.NEAREST)
            x = col * CELL + (CELL - new_w) // 2
            y = row * CELL + CELL - new_h
            atlas.alpha_composite(scaled, (x, y))

    # 4. 清掉全透明像素里残留的隐藏 RGB，让透明背景保持干净。
    pixels = atlas.load()
    for y in range(atlas.height):
        for x in range(atlas.width):
            r, g, b, a = pixels[x, y]
            if a == 0:
                pixels[x, y] = (0, 0, 0, 0)

    atlas.save(target, format="PNG")

    print(
        f"{source.name} ({sheet.width}×{sheet.height}) -> {target.name} "
        f"({atlas.width}×{atlas.height}, {COLS}×{ROWS} 格 × {CELL}px, 缩放 {scale:g})"
    )
    for row, animation in enumerate(row_animations):
        print(f"  第 {row + 1} 行: {animation}")


def main() -> None:
    base_dir = Path(__file__).resolve().parent
    for source_name, info in SHEETS.items():
        normalize_sheet(
            base_dir / source_name,
            base_dir / info["output"],
            info["row_animations"],
        )
    print("处理完成。")


if __name__ == "__main__":
    main()
