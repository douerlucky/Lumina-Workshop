"""Generate the small pixel props used by the Starlight Festival stage.

Run from the repository root:
    python client/assets/props/starlight_festival/make_props.py

Outputs (all in this directory):
    lamp_elder.png       32x32  暖金灯灵长老（基于 outdoor_shrine/lamp_spirit.png 换色 + 长老胡须/星杖）
    goose_captain.png    32x32  大鹅团长（基于 moonlit_swan_lake/sliced/goose_honk.png + 红金船长帽/领巾）
    note_manual_scrap.png 16x16 可靠手册残页（蓝星 + 条文）
    note_care_tip.png      16x16 可靠灯芯保养贴士（蓝底 + 火苗）
    note_gossip_note.png   16x16 小妖涂鸦便签（粉底 + 紫色小妖 + 红色乱画）
    bubble_talk.png       15x13 可对话 NPC 的对话气泡提示
    mark_done.png         10x10 已读/已问完成勾
    sparkle.png           11x11 未读便签的微光闪烁

Only PIL (Pillow) is required. Godot auto-generates the .import files on next import.
"""

from __future__ import annotations

import colorsys
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
PROPS = os.path.abspath(os.path.join(HERE, ".."))


def _rgba(r: int, g: int, b: int, a: int = 255) -> tuple[int, int, int, int]:
    return (r, g, b, a)


def _px(im: Image.Image, pts, col) -> None:
    for x, y in pts:
        if 0 <= x < im.width and 0 <= y < im.height:
            im.putpixel((x, y), col)


def _rect(im: Image.Image, x0: int, y0: int, x1: int, y1: int, col) -> None:
    _px(im, [(x, y) for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)], col)


def _recolor_warm(im: Image.Image) -> Image.Image:
    """Shift the cyan lamp spirit palette into a warm amber/gold elder palette."""
    out = Image.new("RGBA", im.size, (0, 0, 0, 0))
    src, dst = im.load(), out.load()
    for y in range(im.height):
        for x in range(im.width):
            r, g, b, a = src[x, y]
            if a == 0:
                continue
            h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
            nh = (36.0 + (h * 360.0 - 205.0) * 0.35) % 360.0
            ns = min(1.0, s * 1.05)
            nv = v * 0.82 if v < 0.86 else v
            nr, ng, nb = colorsys.hsv_to_rgb(nh / 360.0, ns, nv)
            dst[x, y] = (int(nr * 255), int(ng * 255), int(nb * 255), a)
    return out


def make_lamp_elder() -> Image.Image:
    spirit = Image.open(os.path.join(PROPS, "outdoor_shrine", "lamp_spirit.png")).convert("RGBA")
    warm = _recolor_warm(spirit)
    canvas = Image.new("RGBA", (32, 32), (0, 0, 0, 0))
    canvas.alpha_composite(warm, (4, 6))
    d = ImageDraw.Draw(canvas)
    # 星杖：木杆 + 顶端星芒
    for yy in range(13, 29):
        d.point((4, yy), fill=_rgba(90, 62, 38))
        d.point((5, yy), fill=_rgba(142, 98, 52))
    star = [
        (0, -3), (0, 3), (-3, 0), (3, 0),
        (-1, -1), (1, -1), (-1, 1), (1, 1),
        (0, -2), (0, 2), (-2, 0), (2, 0),
    ]
    for dx, dy in star:
        d.point((5 + dx, 10 + dy), fill=_rgba(255, 226, 140))
    for dx, dy in [(-1, -1), (1, 1), (-1, 1), (1, -1)]:
        d.point((5 + dx, 10 + dy), fill=_rgba(240, 180, 70))
    d.point((5, 10), fill=_rgba(255, 255, 235))
    # 长老白胡须
    beard = [
        (12, 25), (13, 25), (16, 25), (17, 25),
        (13, 26), (14, 26), (15, 26), (16, 26),
        (13, 27), (14, 27), (15, 27), (16, 27),
        (14, 28), (15, 28), (14, 29), (15, 29),
    ]
    for x, y in beard:
        d.point((x, y), fill=_rgba(250, 246, 232))
    for x, y in [(13, 27), (16, 27), (14, 29)]:
        d.point((x, y), fill=_rgba(214, 202, 182))
    return canvas


def make_goose_captain() -> Image.Image:
    goose = Image.open(os.path.join(PROPS, "moonlit_swan_lake", "sliced", "goose_honk.png")).convert("RGBA")
    canvas = Image.new("RGBA", (32, 32), (0, 0, 0, 0))
    canvas.alpha_composite(goose, (4, 8))
    d = ImageDraw.Draw(canvas)
    # 红领巾
    for x, y in [(11, 27), (12, 27), (13, 27), (14, 27), (15, 27), (16, 27),
                 (12, 28), (13, 28), (14, 28), (15, 28), (13, 29), (14, 29)]:
        d.point((x, y), fill=_rgba(206, 58, 74))
    for x, y in [(13, 27), (14, 27), (13, 28)]:
        d.point((x, y), fill=_rgba(246, 128, 128))
    for x, y in [(12, 29), (15, 29)]:
        d.point((x, y), fill=_rgba(150, 36, 52))
    # 红金船长帽
    for x in range(15, 23):
        for y in range(5, 9):
            d.point((x, y), fill=_rgba(198, 54, 70))
    for x in range(16, 22):
        d.point((x, 5), fill=_rgba(236, 96, 104))
    for x in range(15, 23):
        d.point((x, 8), fill=_rgba(244, 198, 92))
    for x in range(14, 25):
        d.point((x, 9), fill=_rgba(48, 46, 66))
    for dx, dy in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)]:
        d.point((18 + dx, 6 + dy), fill=_rgba(255, 232, 150))
    d.point((18, 6), fill=_rgba(255, 250, 220))
    # 白色羽饰
    for x, y in [(23, 4), (24, 3), (25, 3), (24, 4), (25, 4), (23, 5), (24, 5), (26, 2)]:
        d.point((x, y), fill=_rgba(246, 248, 236))
    for x, y in [(25, 2), (26, 3)]:
        d.point((x, y), fill=_rgba(210, 216, 210))
    return canvas


def make_note_manual_scrap() -> Image.Image:
    im = Image.new("RGBA", (16, 16), (0, 0, 0, 0))
    _px(im, [(x, 14) for x in range(4, 13)], _rgba(20, 24, 34, 90))
    _px(im, [(x, 13) for x in range(5, 14)], _rgba(20, 24, 34, 70))
    _rect(im, 3, 2, 12, 13, _rgba(78, 60, 42))
    _rect(im, 3, 1, 11, 1, _rgba(78, 60, 42))
    _rect(im, 2, 2, 2, 12, _rgba(78, 60, 42))
    _rect(im, 4, 2, 11, 12, _rgba(247, 236, 205))
    _px(im, [(11, 1), (12, 1), (12, 2)], _rgba(78, 60, 42))
    _px(im, [(11, 2), (11, 3), (12, 2)], _rgba(214, 198, 160))
    _rect(im, 4, 2, 10, 2, _rgba(252, 244, 220))
    star = [(6, 3), (5, 4), (6, 4), (7, 4), (6, 5)]
    _px(im, star, _rgba(86, 140, 214))
    _px(im, [(6, 4)], _rgba(190, 222, 255))
    _px(im, [(4, 7), (5, 7), (6, 7), (7, 7), (8, 7), (9, 7), (10, 7)], _rgba(112, 146, 190))
    _px(im, [(4, 9), (5, 9), (6, 9), (7, 9), (8, 9), (9, 9)], _rgba(112, 146, 190))
    _px(im, [(4, 11), (5, 11), (6, 11), (7, 11)], _rgba(150, 174, 204))
    _px(im, [(10, 11), (11, 11), (10, 12)], _rgba(232, 186, 92))
    return im


def make_note_care_tip() -> Image.Image:
    im = Image.new("RGBA", (16, 16), (0, 0, 0, 0))
    _px(im, [(x, 14) for x in range(4, 13)], _rgba(20, 24, 34, 90))
    _rect(im, 3, 1, 12, 13, _rgba(44, 76, 112))
    _rect(im, 2, 2, 2, 12, _rgba(44, 76, 112))
    _rect(im, 4, 2, 11, 12, _rgba(226, 242, 255))
    _rect(im, 4, 2, 11, 2, _rgba(245, 251, 255))
    _px(im, [(12, 12), (12, 13), (11, 13)], _rgba(44, 76, 112))
    _px(im, [(11, 12)], _rgba(168, 203, 230))
    flame = [
        (8, 4), (7, 5), (8, 5), (9, 5), (7, 6), (8, 6), (9, 6),
        (6, 7), (7, 7), (8, 7), (9, 7), (10, 7),
        (6, 8), (7, 8), (8, 8), (9, 8), (10, 8),
        (7, 9), (8, 9), (9, 9), (8, 10),
    ]
    _px(im, flame, _rgba(255, 150, 74))
    _px(im, [(8, 5), (8, 6), (8, 7), (8, 8)], _rgba(255, 206, 104))
    _px(im, [(8, 6), (8, 7), (8, 8)], _rgba(255, 244, 196))
    _px(im, [(7, 7), (9, 7), (8, 9)], _rgba(255, 170, 90))
    _px(im, [(4, 3), (4, 4), (3, 4), (5, 4)], _rgba(120, 170, 220))
    _px(im, [(11, 9), (10, 10), (12, 10)], _rgba(255, 220, 130))
    return im


def make_note_gossip_note() -> Image.Image:
    im = Image.new("RGBA", (16, 16), (0, 0, 0, 0))
    _px(im, [(x, 14) for x in range(4, 13)], _rgba(20, 24, 34, 90))
    _rect(im, 3, 2, 12, 13, _rgba(96, 52, 86))
    _rect(im, 3, 1, 11, 1, _rgba(96, 52, 86))
    _rect(im, 2, 2, 2, 12, _rgba(96, 52, 86))
    _rect(im, 4, 2, 11, 12, _rgba(246, 210, 228))
    _rect(im, 4, 2, 11, 2, _rgba(255, 230, 242))
    _px(im, [(11, 1), (12, 1), (12, 2)], _rgba(96, 52, 86))
    _px(im, [(11, 2)], _rgba(210, 168, 196))
    _px(im, [(4, 5), (5, 5), (6, 5)], _rgba(226, 186, 208))
    _px(im, [(9, 8), (10, 8), (10, 9)], _rgba(226, 186, 208))
    # 小妖涂鸦：紫角、黄眼、锯齿嘴
    _px(im, [(4, 3), (5, 3), (10, 3), (11, 3)], _rgba(118, 74, 152))
    head = [
        (5, 4), (6, 4), (7, 4), (8, 4), (9, 4), (10, 4),
        (5, 5), (6, 5), (7, 5), (8, 5), (9, 5), (10, 5),
        (5, 6), (6, 6), (7, 6), (8, 6), (9, 6), (10, 6),
        (6, 7), (7, 7), (8, 7), (9, 7),
    ]
    _px(im, head, _rgba(144, 96, 184))
    _px(im, [(6, 5), (9, 5)], _rgba(58, 36, 78))
    _px(im, [(6, 7), (7, 7), (8, 7), (9, 7)], _rgba(58, 36, 78))
    _px(im, [(6, 7), (8, 7)], _rgba(255, 214, 120))
    # 红色乱画
    _px(im, [(5, 10), (6, 10), (7, 10), (8, 10), (9, 10), (10, 10)], _rgba(214, 68, 82))
    _px(im, [(5, 11), (7, 11), (9, 11), (10, 11)], _rgba(214, 68, 82))
    _px(im, [(4, 11), (4, 12), (11, 11), (11, 12)], _rgba(214, 68, 82))
    return im


def make_bubble_talk() -> Image.Image:
    im = Image.new("RGBA", (15, 13), (0, 0, 0, 0))
    outline, fill, dot = _rgba(38, 52, 78), _rgba(247, 250, 255), _rgba(52, 72, 108)
    _rect(im, 4, 1, 10, 1, outline)
    _rect(im, 2, 3, 2, 7, outline)
    _rect(im, 12, 3, 12, 7, outline)
    _rect(im, 3, 2, 11, 2, outline)
    _rect(im, 3, 8, 11, 8, outline)
    _rect(im, 4, 9, 10, 9, outline)
    _px(im, [(6, 10), (7, 10), (8, 10)], outline)
    _px(im, [(7, 11), (8, 11)], outline)
    _px(im, [(7, 12)], outline)
    _rect(im, 3, 3, 11, 7, fill)
    _rect(im, 4, 2, 10, 2, fill)
    _rect(im, 4, 8, 10, 8, fill)
    _px(im, [(6, 9), (7, 9), (8, 9)], fill)
    _px(im, [(7, 10), (8, 10)], fill)
    _px(im, [(7, 11)], fill)
    _rect(im, 5, 5, 6, 5, dot)
    _rect(im, 7, 5, 8, 5, dot)
    _rect(im, 9, 5, 10, 5, dot)
    _px(im, [(5, 6), (7, 6), (9, 6)], _rgba(128, 146, 178))
    return im


def make_mark_done() -> Image.Image:
    im = Image.new("RGBA", (10, 10), (0, 0, 0, 0))
    bg, ring, chk = _rgba(32, 44, 66), _rgba(246, 200, 104), _rgba(255, 240, 190)
    ring_pts = [
        (3, 1), (4, 1), (5, 1), (6, 1), (2, 2), (7, 2), (1, 3), (8, 3),
        (1, 4), (8, 4), (1, 5), (8, 5), (2, 6), (7, 6), (3, 7), (4, 7),
        (5, 7), (6, 7), (3, 8), (4, 8), (5, 8), (6, 8),
    ]
    _px(im, ring_pts, ring)
    _rect(im, 3, 2, 6, 2, bg)
    _rect(im, 2, 3, 7, 6, bg)
    _rect(im, 3, 7, 6, 7, bg)
    _px(im, [(3, 5), (4, 6), (5, 6), (6, 5), (7, 4)], chk)
    _px(im, [(4, 4), (5, 5), (6, 4)], chk)
    return im


def make_sparkle() -> Image.Image:
    im = Image.new("RGBA", (11, 11), (0, 0, 0, 0))
    gold, white, soft = _rgba(255, 226, 150), _rgba(255, 252, 228), _rgba(255, 202, 110, 180)
    _px(im, [(5, y) for y in (1, 2, 3, 4, 5, 6, 7, 8, 9)], gold)
    _px(im, [(x, 5) for x in (1, 2, 3, 4, 6, 7, 8, 9)], gold)
    _px(im, [(5, 4), (5, 5), (5, 6), (4, 5), (6, 5)], white)
    _px(im, [(4, 4), (6, 4), (4, 6), (6, 6)], soft)
    _px(im, [(5, 2), (5, 8), (2, 5), (8, 5)], gold)
    return im


def main() -> None:
    outputs = {
        "lamp_elder.png": make_lamp_elder(),
        "goose_captain.png": make_goose_captain(),
        "note_manual_scrap.png": make_note_manual_scrap(),
        "note_care_tip.png": make_note_care_tip(),
        "note_gossip_note.png": make_note_gossip_note(),
        "bubble_talk.png": make_bubble_talk(),
        "mark_done.png": make_mark_done(),
        "sparkle.png": make_sparkle(),
    }
    for name, image in outputs.items():
        path = os.path.join(HERE, name)
        image.save(path)
        print(f"saved {name} {image.size}")


if __name__ == "__main__":
    main()
