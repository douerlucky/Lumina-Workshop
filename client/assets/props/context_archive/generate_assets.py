"""第 5 关「星灯藏书阁」专属小尺寸像素素材生成脚本。

用法（仓库根目录）:
    python client/assets/props/context_archive/generate_assets.py

生成（全部 <= 96px 的小图，透明底 RGBA）：
    page_graph.png / page_sensor.png / page_tea.png / page_old.png / page_imp.png
       5 卷卷页，28x28；同一卷轴底型 + 各自主色/图标/书签缎带。
    star_furnace.png   星炉本体，84x86，底部锚点；6 格能量槽的凹槽烘焙在图里，由代码叠加发光。
    ritual_circle.png  记忆阵地面法阵，156x96，中心 (78,48)，椭圆 rx=68 / ry=40。
    rune_pad.png       卷页下方的记忆符文垫，36x18。
    glow_soft.png      通用柔光晕，64x64。
其余场景家具全部复用 `glimmer_alchemy_props.png` 图集与花园灯笼等既有素材，不在此重复生成。
"""
from __future__ import annotations

import math
import os
from PIL import Image, ImageDraw, ImageFilter

OUT_DIR = os.path.dirname(os.path.abspath(__file__))

# 页面主色（与 archive_memory.gd 中 PAGES[key]["color"] 对应）
PAGE_COLORS = {
    "graph": "#aab2ff",
    "sensor": "#8be0da",
    "tea": "#f6c287",
    "old": "#ce9ca2",
    "imp": "#efa8ce",
}

# 通用色板
INK = "#3a2a38"
INK_DARK = "#241a26"
PARCHMENT = "#f4e8cf"
PARCHMENT_HI = "#fff7e3"
PARCHMENT_SHADE = "#dcc79c"
PARCHMENT_DEEP = "#c2a875"
ROLL = "#e9d6b0"
ROLL_SHADE = "#c9ae79"

FURNACE_PALETTE = {
    "outline": "#120f22",
    "stone_dark": "#231f3e",
    "stone": "#302a52",
    "stone_mid": "#3d3664",
    "stone_light": "#554b86",
    "stone_hi": "#7467ad",
    "metal_dark": "#262142",
    "metal": "#3b3462",
    "metal_mid": "#4c437a",
    "metal_light": "#665a9c",
    "brass_dark": "#7c5230",
    "brass": "#b98246",
    "brass_light": "#e7b568",
    "brass_hi": "#ffe3a4",
    "crystal_dark": "#2f7f9a",
    "crystal": "#6fd3e0",
    "crystal_light": "#b6f1f5",
    "crystal_hi": "#f0ffff",
    "gold_dark": "#8a6228",
    "gold": "#d9a94c",
    "gold_light": "#ffd87e",
    "gold_hi": "#fff2c4",
    "void": "#141126",
    "glow": "#ffe6a8",
}


def hex_rgba(value: str, alpha: int = 255) -> tuple[int, int, int, int]:
    value = value.lstrip("#")
    return (int(value[0:2], 16), int(value[2:4], 16), int(value[4:6], 16), alpha)


def blend(a: tuple[int, int, int, int], b: tuple[int, int, int, int], t: float) -> tuple[int, int, int, int]:
    """a -> b 线性插值（保持 alpha）。"""
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(4))  # type: ignore[return-value]


def darken(color: tuple[int, int, int, int], amount: float) -> tuple[int, int, int, int]:
    return (int(color[0] * (1 - amount)), int(color[1] * (1 - amount)), int(color[2] * (1 - amount)), color[3])


def lighten(color: tuple[int, int, int, int], amount: float) -> tuple[int, int, int, int]:
    return tuple(int(c + (255 - c) * amount) for c in color[:3]) + (color[3],)  # type: ignore[return-value]


# ---------------------------------------------------------------------------
# 卷页（28x28）
# ---------------------------------------------------------------------------
def draw_page_icon(draw: ImageDraw.ImageDraw, key: str, ink: tuple[int, int, int, int], accent: tuple[int, int, int, int]) -> None:
    """在卷页中央 11x9 区域画区分图标。"""
    dark = darken(ink, 0.05)
    if key == "graph":
        # 三元组 / 知识图谱：三个节点 + 连线
        draw.line([(9, 17), (13, 12)], fill=dark)
        draw.line([(13, 12), (17, 17)], fill=dark)
        draw.line([(9, 17), (17, 17)], fill=dark)
        for x, y in [(8, 16), (12, 11), (16, 16)]:
            draw.rectangle([x, y, x + 2, y + 2], fill=accent, outline=dark)
    elif key == "sensor":
        # 实时星象传感器：眼睛 + 观测弧
        draw.polygon([(7, 15), (10, 12), (14, 12), (17, 15), (14, 18), (10, 18)], fill=accent, outline=dark)
        draw.rectangle([11, 14, 13, 16], fill=dark)
        draw.point((12, 15), fill=lighten(accent, 0.7))
        draw.arc([8, 8, 17, 17], 200, 340, fill=dark)
        draw.point((18, 11), fill=dark)
        draw.point((19, 12), fill=dark)
    elif key == "tea":
        # 下午茶：茶杯 + 热气
        draw.rectangle([9, 13, 15, 18], fill=accent, outline=dark)
        draw.rectangle([10, 14, 14, 15], fill=lighten(accent, 0.45))
        draw.arc([14, 14, 18, 17], 270, 90, fill=dark)
        draw.line([(7, 19), (17, 19)], fill=dark)
        draw.point((10, 10), fill=dark)
        draw.point((11, 9), fill=dark)
        draw.point((13, 10), fill=dark)
        draw.point((14, 11), fill=dark)
    elif key == "old":
        # 作废旧规：裂开的旧石板 + 叉号
        draw.rectangle([8, 11, 17, 19], fill=darken(accent, 0.32), outline=dark)
        draw.line([(12, 11), (13, 14), (11, 15), (12, 18), (11, 19)], fill=dark)
        draw.line([(14, 12), (16, 14)], fill=lighten(accent, 0.55))
        draw.line([(14, 15), (16, 17)], fill=lighten(accent, 0.55))
        draw.point((15, 13), fill=dark)
        draw.point((13, 17), fill=dark)
    else:
        # 捣蛋小妖书签：小恶魔脸 + 角
        draw.polygon([(9, 11), (10, 13), (9, 14)], fill=dark)
        draw.polygon([(16, 11), (15, 13), (16, 14)], fill=dark)
        draw.rectangle([9, 13, 16, 18], fill=accent, outline=dark)
        draw.point((11, 15), fill=dark)
        draw.point((12, 15), fill=dark)
        draw.point((14, 15), fill=dark)
        draw.point((15, 15), fill=dark)
        draw.line([(11, 17), (12, 18), (13, 18), (14, 17)], fill=dark)
        draw.point((11, 16), fill=lighten(accent, 0.6))
        draw.point((15, 16), fill=lighten(accent, 0.6))


def make_page(key: str) -> Image.Image:
    accent = hex_rgba(PAGE_COLORS[key])
    accent_dark = darken(accent, 0.38)
    accent_hi = lighten(accent, 0.5)
    img = Image.new("RGBA", (28, 28), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    # 底部投影
    d.ellipse([4, 23, 23, 27], fill=(12, 9, 22, 90))

    # 卷轴上下卷边
    for y in (2, 20):
        d.rounded_rectangle([2, y, 25, y + 5], radius=2, fill=hex_rgba(ROLL), outline=hex_rgba(INK_DARK))
        d.line([(4, y + 1), (23, y + 1)], fill=hex_rgba(PARCHMENT_HI))
        d.line([(4, y + 4), (23, y + 4)], fill=hex_rgba(ROLL_SHADE))
        d.rectangle([2, y + 1, 3, y + 4], fill=hex_rgba(ROLL_SHADE), outline=hex_rgba(INK_DARK))
        d.rectangle([24, y + 1, 25, y + 4], fill=hex_rgba(ROLL_SHADE), outline=hex_rgba(INK_DARK))
        d.point((3, y + 2), fill=hex_rgba(INK_DARK))
        d.point((24, y + 2), fill=hex_rgba(INK_DARK))

    # 纸面
    d.rectangle([4, 6, 23, 21], fill=hex_rgba(PARCHMENT), outline=hex_rgba(INK_DARK))
    d.line([(5, 7), (5, 20)], fill=hex_rgba(PARCHMENT_HI))
    d.line([(22, 7), (22, 20)], fill=hex_rgba(PARCHMENT_SHADE))
    d.line([(7, 8), (18, 8)], fill=hex_rgba(PARCHMENT_SHADE))
    d.line([(7, 20), (18, 20)], fill=hex_rgba(PARCHMENT_SHADE))

    # 顶部封印（主色菱形）
    d.polygon([(10, 8), (13, 6), (16, 8), (13, 10)], fill=accent, outline=hex_rgba(INK_DARK))
    d.point((12, 7), fill=accent_hi)
    d.point((10, 9), fill=accent_dark)

    # 图标
    draw_page_icon(d, key, hex_rgba(INK), accent_dark)

    # 右侧书签缎带（垂到卷轴外）
    d.rectangle([19, 6, 22, 26], fill=accent, outline=hex_rgba(INK_DARK))
    d.line([(20, 7), (20, 24)], fill=accent_hi)
    d.line([(22, 7), (22, 24)], fill=accent_dark)
    d.polygon([(19, 26), (21, 24), (22, 26)], fill=(0, 0, 0, 0))
    d.point((21, 25), fill=hex_rgba(INK_DARK))
    d.point((19, 25), fill=accent_dark)
    d.point((22, 26), fill=accent_dark)

    # 角落小星
    d.point((6, 10), fill=accent_dark)
    d.point((7, 11), fill=accent)
    d.point((24, 5), fill=accent_hi)

    return img


# ---------------------------------------------------------------------------
# 符文垫（36x18）
# ---------------------------------------------------------------------------
def make_rune_pad() -> Image.Image:
    w, h = 36, 18
    cx, cy = 18, 9
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    gold = hex_rgba("#e2bd7a")
    gold_dim = hex_rgba("#9b7c4c")
    violet = hex_rgba("#8f86e8")
    # 柔和底光
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([2, 2, 33, 16], fill=(190, 160, 255, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(2.2))
    img.alpha_composite(glow)
    d = ImageDraw.Draw(img)
    # 外圈 + 内圈
    d.ellipse([3, 3, 32, 15], outline=gold_dim)
    d.ellipse([5, 4, 30, 14], outline=gold)
    d.ellipse([9, 6, 26, 12], outline=violet)
    # 四角小菱形
    for x, y in [(5, 9), (30, 9), (18, 3), (18, 14)]:
        d.polygon([(x, y - 2), (x + 2, y), (x, y + 2), (x - 2, y)], fill=gold)
        d.point((x, y), fill=hex_rgba("#fff2c4"))
    # 中心星
    d.polygon([(18, 5), (20, 8), (18, 12), (16, 8)], outline=gold)
    d.line([(12, 9), (24, 9)], fill=violet)
    d.point((18, 8), fill=gold)
    return img


# ---------------------------------------------------------------------------
# 记忆阵地面法阵（156x96，中心 78,48，rx=68，ry=40）
# ---------------------------------------------------------------------------
def ellipse_points(cx: float, cy: float, rx: float, ry: float, start: float = 0.0, end: float = 360.0, steps: int = 96) -> list[tuple[float, float]]:
    pts = []
    for i in range(steps + 1):
        a = math.radians(start + (end - start) * i / steps)
        pts.append((cx + rx * math.cos(a), cy + ry * math.sin(a)))
    return pts


def make_ritual_circle() -> Image.Image:
    w, h = 156, 96
    cx, cy = 78, 48
    rx, ry = 68, 40
    gold = (226, 189, 122)
    gold_dim = (150, 124, 82)
    violet = (143, 134, 232)
    cyan = (139, 224, 218)

    def rgba(rgb: tuple[int, int, int], a: int) -> tuple[int, int, int, int]:
        return (rgb[0], rgb[1], rgb[2], a)

    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    crisp = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(crisp)

    # 外圈双线
    d.line(ellipse_points(cx, cy, rx, ry), fill=rgba(gold, 228), width=2)
    d.line(ellipse_points(cx, cy, rx - 4, ry - 3), fill=rgba(violet, 170), width=1)
    d.line(ellipse_points(cx, cy, rx - 11, ry - 7), fill=rgba(gold_dim, 190), width=1)
    d.line(ellipse_points(cx, cy, 10, 7), fill=rgba(gold, 220), width=1)

    # 八芒星线（外圈法阵）
    for phase in (0, 22.5):
        pts = []
        for i in range(8):
            a = math.radians(phase + i * 45)
            pts.append((cx + (rx - 14) * math.cos(a), cy + (ry - 9) * math.sin(a)))
        for i in range(0, 8, 2):
            d.line([pts[i], pts[(i + 3) % 8]], fill=rgba(violet, 95 if phase == 0 else 60))
            d.line([pts[i], pts[(i + 5) % 8]], fill=rgba(violet, 95 if phase == 0 else 60))
    # 内圈四芒星 + 小环（干净的中心纹章）
    d.ellipse([cx - 12, cy - 8, cx + 12, cy + 8], outline=rgba(gold, 180))
    d.line([(cx, cy - 9), (cx, cy + 9)], fill=rgba(violet, 150))
    d.line([(cx - 9, cy), (cx + 9, cy)], fill=rgba(violet, 150))
    four_star = [
        (cx, cy - 11), (cx + 3, cy - 3), (cx + 9, cy), (cx + 3, cy + 3),
        (cx, cy + 11), (cx - 3, cy + 3), (cx - 9, cy), (cx - 3, cy - 3),
    ]
    d.polygon(four_star, outline=rgba(gold, 225))
    d.polygon([(cx, cy - 5), (cx + 2, cy), (cx, cy + 5), (cx - 2, cy)], fill=rgba(gold, 190))

    # 环上符文刻记（每 22.5° 一个小记号）
    for i in range(16):
        a = math.radians(i * 22.5)
        x = cx + (rx - 7) * math.cos(a)
        y = cy + (ry - 5) * math.sin(a)
        if i % 2 == 0:
            d.polygon([(x, y - 2), (x + 2, y), (x, y + 2), (x - 2, y)], fill=rgba(gold, 210))
        else:
            d.point((x, y), fill=rgba(cyan, 210))
            d.point((x + 1, y), fill=rgba(cyan, 170))
            d.point((x - 1, y), fill=rgba(cyan, 170))
            d.point((x, y + 1), fill=rgba(cyan, 170))
            d.point((x, y - 1), fill=rgba(cyan, 170))

    # 环外四角星点
    for a in (45, 135, 225, 315):
        rad = math.radians(a)
        x = cx + (rx + 2) * math.cos(rad)
        y = cy + (ry + 2) * math.sin(rad)
        d.point((x, y), fill=rgba(gold, 200))
        d.point((x + 1, y), fill=rgba(gold, 140))
        d.point((x - 1, y), fill=rgba(gold, 140))
        d.point((x, y + 1), fill=rgba(gold, 140))
        d.point((x, y - 1), fill=rgba(gold, 140))

    # 柔光层：模糊的环与内光
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([cx - rx, cy - ry, cx + rx, cy + ry], outline=rgba(cyan, 90), width=6)
    gd.ellipse([cx - rx + 8, cy - ry + 6, cx + rx - 8, cy + ry - 6], fill=rgba(violet, 38))
    glow = glow.filter(ImageFilter.GaussianBlur(3.4))

    img.alpha_composite(glow)
    img.alpha_composite(crisp)
    return img


# ---------------------------------------------------------------------------
# 星炉（84x86，底部锚点 42,86）
# ---------------------------------------------------------------------------
def make_star_furnace() -> Image.Image:
    P = {k: hex_rgba(v) for k, v in FURNACE_PALETTE.items()}
    w, h = 84, 86
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    O = P["outline"]

    # ---- 地面投影 ----
    shadow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.ellipse([4, 76, 80, 86], fill=(8, 6, 18, 170))
    shadow = shadow.filter(ImageFilter.GaussianBlur(1.6))
    img.alpha_composite(shadow)
    d = ImageDraw.Draw(img)

    # ---- 顶部星冠（在炉体之后画，先画背光）----
    # 侧翼装饰
    for sx in (12, 72):
        d.rectangle([sx - 4, 24, sx + 4, 32], fill=P["metal"], outline=O)
        d.rectangle([sx - 3, 22, sx + 3, 26], fill=P["brass"], outline=O)
        d.point((sx - 1, 23), fill=P["brass_hi"])
    # 中央星饰
    star_pts = []
    for i in range(16):
        a = math.radians(-90 + i * 22.5)
        r = 9.0 if i % 2 == 0 else 4.0
        star_pts.append((42 + r * math.cos(a), 14 + r * math.sin(a)))
    d.polygon([(x + 1, y + 1) for x, y in star_pts], fill=P["gold_dark"])
    d.polygon(star_pts, fill=P["gold"], outline=O)
    d.polygon([(42, 7), (45, 14), (42, 19), (39, 14)], fill=P["gold_light"])
    d.point((42, 11), fill=P["gold_hi"])
    d.point((42, 13), fill=P["gold_hi"])
    # 星冠底座
    d.rectangle([34, 20, 50, 26], fill=P["brass"], outline=O)
    d.rectangle([36, 21, 48, 23], fill=P["brass_light"])
    d.point((38, 24), fill=P["brass_hi"])
    d.point((46, 24), fill=P["brass_hi"])

    # ---- 炉顶檐口 ----
    d.polygon([(22, 22), (62, 22), (68, 30), (16, 30)], fill=P["stone_mid"], outline=O)
    d.line([(24, 23), (60, 23)], fill=P["stone_hi"])
    d.line([(19, 29), (65, 29)], fill=P["metal_dark"])
    d.rectangle([16, 26, 68, 30], fill=P["metal"], outline=O)
    d.line([(18, 27), (66, 27)], fill=P["metal_light"])
    for x in range(22, 66, 6):
        d.point((x, 28), fill=P["brass_light"])

    # ---- 两侧立柱 ----
    for sx, flip in ((10, False), (64, True)):
        d.rectangle([sx, 38, sx + 10, 74], fill=P["stone"], outline=O)
        d.rectangle([sx + 1, 39, sx + 3, 73], fill=P["stone_light"])
        d.rectangle([sx + 7, 39, sx + 9, 73], fill=P["stone_dark"])
        # 柱头 / 柱础
        d.rectangle([sx - 1, 36, sx + 11, 41], fill=P["brass"], outline=O)
        d.rectangle([sx + 1, 37, sx + 9, 38], fill=P["brass_hi"])
        d.rectangle([sx - 1, 71, sx + 11, 76], fill=P["brass"], outline=O)
        d.rectangle([sx + 1, 72, sx + 9, 73], fill=P["brass_light"])
        # 柱身宝石
        gx = sx + 5
        d.polygon([(gx, 48), (gx + 3, 53), (gx, 58), (gx - 3, 53)], fill=P["crystal"], outline=O)
        d.polygon([(gx, 50), (gx + 1, 53), (gx, 56), (gx - 1, 53)], fill=P["crystal_hi"])
        # 侧管
        px = 4 if not flip else 74
        d.rectangle([px, 58, px + 6, 62], fill=P["brass"], outline=O)
        d.rectangle([px + 1, 59, px + 5, 60], fill=P["brass_light"])
        d.rectangle([px, 62, px + 6, 66], fill=P["metal"], outline=O)

    # ---- 炉体主腔 ----
    body = [(18, 30), (66, 30), (70, 36), (70, 68), (64, 74), (20, 74), (14, 68), (14, 36)]
    d.polygon(body, fill=P["stone"], outline=O)
    # 垂直明暗
    d.rectangle([16, 36, 22, 72], fill=P["stone_mid"])
    d.rectangle([16, 36, 17, 72], fill=P["stone_light"])
    d.rectangle([23, 34, 27, 73], fill=P["metal_mid"])
    d.rectangle([59, 34, 64, 73], fill=P["metal"])
    d.rectangle([65, 36, 68, 72], fill=P["metal_dark"])
    # 顶部横向高光
    d.line([(20, 31), (64, 31)], fill=P["stone_hi"])
    d.line([(19, 33), (65, 33)], fill=P["stone_mid"])

    # 铜箍
    for y in (30, 66):
        d.rectangle([14, y, 70, y + 5], fill=P["brass"], outline=O)
        d.line([(16, y + 1), (68, y + 1)], fill=P["brass_hi"])
        d.line([(16, y + 4), (68, y + 4)], fill=P["brass_dark"])
        for x in range(18, 68, 8):
            d.point((x, y + 2), fill=P["brass_hi"])
            d.point((x + 1, y + 3), fill=P["brass_dark"])

    # 炉心拱窗
    win = [(28, 38), (56, 38), (60, 42), (60, 64), (56, 68), (28, 68), (24, 64), (24, 42)]
    d.polygon(win, fill=P["void"], outline=O)
    d.line([(29, 39), (55, 39)], fill=P["stone_light"])
    # 内框铜边
    d.line([(27, 41), (27, 64)], fill=P["brass_dark"], width=2)
    d.line([(57, 41), (57, 64)], fill=P["brass_dark"], width=2)
    d.line([(29, 67), (55, 67)], fill=P["brass_dark"], width=2)
    # 核心光晕
    core_glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    cgd = ImageDraw.Draw(core_glow)
    cgd.ellipse([28, 38, 56, 66], fill=(*P["crystal"][:3], 150))
    cgd.ellipse([34, 44, 50, 60], fill=(*P["crystal_hi"][:3], 170))
    core_glow = core_glow.filter(ImageFilter.GaussianBlur(3.0))
    img.alpha_composite(core_glow)
    d = ImageDraw.Draw(img)
    # 核心晶石（菱形）+ 星芒
    d.polygon([(42, 38), (52, 51), (42, 66), (32, 51)], fill=P["crystal_dark"], outline=O)
    d.polygon([(42, 41), (49, 51), (42, 62), (35, 51)], fill=P["crystal"])
    d.polygon([(42, 44), (46, 51), (42, 58), (38, 51)], fill=P["crystal_light"])
    d.polygon([(42, 47), (44, 51), (42, 55), (40, 51)], fill=P["crystal_hi"])
    d.line([(42, 41), (42, 47)], fill=P["crystal_hi"])
    d.line([(36, 51), (40, 51)], fill=P["crystal_hi"])
    d.line([(44, 51), (48, 51)], fill=P["crystal_hi"])
    # 核心四周小星点
    for x, y in [(30, 44), (54, 44), (30, 58), (54, 58), (42, 36), (42, 68)]:
        d.point((x, y), fill=P["gold_light"])
    # 核心底部小托座
    d.polygon([(32, 66), (52, 66), (48, 71), (36, 71)], fill=P["brass_dark"], outline=O)
    d.line([(36, 68), (48, 68)], fill=P["brass"])
    d.point((42, 69), fill=P["gold_light"])

    # 炉体侧面装饰小星
    for x, y in [(21, 46), (63, 46), (21, 58), (63, 58)]:
        d.polygon([(x, y - 2), (x + 2, y), (x, y + 2), (x - 2, y)], fill=P["gold"], outline=O)
        d.point((x, y), fill=P["gold_light"])

    # ---- 底座台阶 ----
    # 上层台阶
    d.polygon([(12, 72), (72, 72), (74, 78), (10, 78)], fill=P["stone_mid"], outline=O)
    d.line([(14, 73), (70, 73)], fill=P["stone_hi"])
    d.rectangle([10, 77, 74, 79], fill=P["brass"], outline=O)
    d.line([(12, 78), (72, 78)], fill=P["brass_hi"])
    # 底层大底座
    d.polygon([(4, 78), (80, 78), (82, 86), (2, 86)], fill=P["stone"], outline=O)
    d.rectangle([4, 79, 80, 82], fill=P["stone_mid"])
    d.line([(6, 79), (78, 79)], fill=P["stone_hi"])
    d.line([(6, 83), (78, 83)], fill=P["stone_dark"])
    # 底座金币饰
    for x in (10, 74):
        d.rectangle([x - 3, 82, x + 3, 85], fill=P["brass_dark"], outline=O)
        d.point((x, 83), fill=P["brass_hi"])
    # 能量槽凹槽（代码在此叠加 6 格充能）
    d.rectangle([20, 79, 64, 84], fill=(10, 8, 22, 235), outline=P["brass_dark"])
    d.line([(21, 79), (63, 79)], fill=P["brass"])
    # 底座星纹
    for x in (14, 70):
        d.polygon([(x, 81), (x + 2, 83), (x, 85), (x - 2, 83)], fill=P["gold"], outline=O)

    return img


# ---------------------------------------------------------------------------
# 柔光晕（64x64）
# ---------------------------------------------------------------------------
def make_glow() -> Image.Image:
    size = 64
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = img.load()
    c = (size - 1) / 2
    for y in range(size):
        for x in range(size):
            dist = math.hypot(x - c, y - c) / c
            if dist >= 1.0:
                continue
            a = (1.0 - dist) ** 2.2
            px[x, y] = (255, 255, 255, int(round(a * 255)))
    return img


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    for key in PAGE_COLORS:
        make_page(key).save(os.path.join(OUT_DIR, f"page_{key}.png"))
    make_star_furnace().save(os.path.join(OUT_DIR, "star_furnace.png"))
    make_ritual_circle().save(os.path.join(OUT_DIR, "ritual_circle.png"))
    make_rune_pad().save(os.path.join(OUT_DIR, "rune_pad.png"))
    make_glow().save(os.path.join(OUT_DIR, "glow_soft.png"))
    print("generated assets in", OUT_DIR)


if __name__ == "__main__":
    main()
