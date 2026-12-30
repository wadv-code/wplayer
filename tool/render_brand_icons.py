# -*- coding: utf-8 -*-
"""wPlayer 品牌图标栅格化脚本（可重复运行）。

唯一设计源：assets/branding/wplayer_logo.svg（1024x1024 自绘矢量）。
脚本不依赖 cairosvg，而是用 Pillow 以 4x 超采样手绘同一套几何（坐标与 SVG 一一对应），
生成：

  assets/branding/wplayer_logo.png                1024x1024  完整圆角方形（亮青蓝渐变底 + 墨蓝黑胶唱片 + 亮色唱片标 + 墨蓝音符）
  assets/branding/wplayer_mark.png                512x512    透明底仅图形 mark（黑胶唱片 + 唱片标 + 音符，无背景）
  assets/branding/ic_stat_wplayer.png             24x24      纯白 + 透明（历史产物，仍写入 assets/branding 备用）
  res/drawable-nodpi/wplayer_mark.png             384x384    启动页/默认图标用彩色 mark（@drawable/wplayer_mark）
  res/mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher.png 48/72/96/144/192 旧版圆角启动图标（API 24/25）

注意：通知栏 StatusBar 小图标已改用矢量 res/drawable/ic_stat_wplayer.xml（24dp 纯白单色，
几何与 ic_launcher_monochrome.xml 同源），不再生成 res/drawable-nodpi/ic_stat_wplayer.png——
release 曾因 AGP 9 资源收缩器丢弃该 PNG 导致前台通知崩溃（详见 docs/analysis/design.md 第 9 节）。

用法（任意目录执行均可）：
  python tool/render_brand_icons.py

设计几何（1024 坐标系，SVG 与脚本保持一致）：
  * 画布 1024x1024，圆角方形 r=224，底色为亮青蓝对角渐变
    #1EA8F5（左上）-> #29B6F6 -> #4DD0E1（右下），左上角叠加一层极淡白色柔光。
  * 黑胶唱片：圆心 (512,512)，半径 320，墨蓝 #0B1A2A，带柔和投影（dy=26, blur=40, 墨蓝 38% 透明）。
  * 唱片纹路：3 条同心高光弧（半径 286/250/214，线宽 16/12/10，颜色 #2E547A，仅画左上 170°->330°）。
  * 唱片标：圆心 (512,512)，半径 150，亮色对角渐变 #9CF5FF（左上）-> #4DD0E1（右下）。
  * 音符：墨蓝 #0B1A2A 的「连梁八分音符」，位于唱片标内：
      左音头圆心 (458,556) rx=36 ry≈27 旋转 -18°，右音头圆心 (572,530) rx=36；
      两根竖干（宽 19，x 中心 478 / 592，顶 428），顶部连梁（高 44，随右音符上扬 26）。
  * 声波：唱片左右各一条圆头弧（圆心 (512,512)，半径 420，线宽 52 即半径 26，角度 140°->220° 与 -40°->40°）。
  * 单色版（通知图标 / Android 13+ 主题图标 monochrome 层）：同样几何的纯白 #FFFFFF 透明底，
    唱片标挖空、音符保持白色（对应 ic_launcher_monochrome.xml 的 evenOdd 填充路径）。
"""

from __future__ import annotations

import math
import os
import sys

try:
    from PIL import Image, ImageChops, ImageDraw, ImageFilter
except ImportError:  # pragma: no cover
    sys.stderr.write("需要 Pillow：python -m pip install pillow\n")
    raise

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")
BRANDING = os.path.join(ROOT, "assets", "branding")

CANVAS = 1024

# ---- 配色（1024 坐标系，必须与 wplayer_logo.svg 一致） ----------------------------------
BG_STOPS = [
    (0.00, (0x1E, 0xA8, 0xF5)),  # #1EA8F5
    (0.48, (0x29, 0xB6, 0xF6)),  # #29B6F6
    (1.00, (0x4D, 0xD0, 0xE1)),  # #4DD0E1
]
BG_ANGLE = 45.0  # 左上 -> 右下
NAVY = (0x0B, 0x1A, 0x2A)       # #0B1A2A 墨蓝（图形）
LABEL_STOPS = [
    (0.00, (0x9C, 0xF5, 0xFF)),  # #9CF5FF
    (1.00, (0x4D, 0xD0, 0xE1)),  # #4DD0E1
]
GROOVE = (0x2E, 0x54, 0x7A)     # #2E547A 唱片纹路高光

CORNER_RADIUS = 224

# ---- 几何（1024 坐标系，必须与 wplayer_logo.svg 一致） ----------------------------------
DISC_C = (512, 512)
DISC_R = 320
DISC_SHADOW = (26, 40)  # dy, blur（高斯模糊半径，像素）
GROOVES = [
    # (半径, 线宽, 不透明度)
    (286, 16, 0.95),
    (250, 12, 0.80),
    (214, 10, 0.62),
]
GROOVE_ARC = (170, 330)  # 仅左上高光弧（度，SVG 坐标）
LABEL_R = 150

# 音符（连梁八分音符，墨蓝）
NOTE_HEAD_1 = (458, 556, 36)  # cx, cy, rx
NOTE_HEAD_2 = (572, 530, 36)
NOTE_HEAD_RY_RATIO = 0.74
NOTE_HEAD_ROT = -18
NOTE_STEM_W = 19
NOTE_STEM_1_X = 478
NOTE_STEM_2_X = 592
NOTE_BEAM_TOP = 428
NOTE_BEAM_RISE = 26   # 右端比左端上扬
NOTE_BEAM_H = 44
NOTE_STEM_BOTTOM = 542

# 声波弧：(圆心 x, 圆心 y, 半径, 起始角, 结束角, 半径/半线宽)
WAVE_ARCS = [
    (512, 512, 420, 140, 220, 26),
    (512, 512, 420, -40, 40, 26),
]


def _stops_at(stops, t):
    t = max(0.0, min(1.0, t))
    for i in range(len(stops) - 1):
        t0, c0 = stops[i]
        t1, c1 = stops[i + 1]
        if t <= t1:
            k = 0.0 if t1 == t0 else (t - t0) / (t1 - t0)
            return tuple(int(round(c0[j] + (c1[j] - c0[j]) * k)) for j in range(3))
    return stops[-1][1]


def _gradient(size, stops, angle_deg=45.0):
    """线性渐变（angle 0 = 左->右，45 = 左上->右下），返回 RGBA 图。"""
    img = Image.new("RGBA", (size, size))
    px = img.load()
    a = math.radians(angle_deg)
    dx, dy = math.cos(a), math.sin(a)
    proj = [x * dx + y * dy for (x, y) in ((0, 0), (1, 0), (0, 1), (1, 1))]
    pmin, pmax = min(proj), max(proj)
    for y in range(size):
        fy = (y + 0.5) / size
        for x in range(size):
            fx = (x + 0.5) / size
            t = (fx * dx + fy * dy - pmin) / (pmax - pmin)
            r, g, b = _stops_at(stops, t)
            px[x, y] = (r, g, b, 255)
    return img


def _rounded_mask(size, radius):
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=radius, fill=255)
    return mask


def _arc_points(cx, cy, r, a0, a1, steps=120):
    return [
        (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
        for a in (a0 + (a1 - a0) * i / steps for i in range(steps + 1))
    ]


def _draw_arc(draw, cx, cy, r, a0, a1, half_w, fill, scale=1.0, ox=0.0, oy=0.0):
    """圆头弧带（SVG stroke-linecap="round"）：沿法线偏移成多边形 + 两端圆头。"""
    pts = _arc_points(cx, cy, r, a0, a1)
    outer, inner = [], []
    for (px, py) in pts:
        nx, ny = (px - cx) / r, (py - cy) / r
        outer.append((ox + (px + nx * half_w) * scale, oy + (py + ny * half_w) * scale))
        inner.append((ox + (px - nx * half_w) * scale, oy + (py - ny * half_w) * scale))
    draw.polygon(outer + inner[::-1], fill=fill)
    for (px, py) in (pts[0], pts[-1]):
        # 圆头端点：以弧带中线端点为圆心补圆（与 SVG stroke-linecap="round" 一致）
        ex, ey = ox + px * scale, oy + py * scale
        hw = half_w * scale
        draw.ellipse([ex - hw, ey - hw, ex + hw, ey + hw], fill=fill)


def _draw_note(draw, scale, ox=0.0, oy=0.0, color=255):
    """连梁八分音符（竖干两矩形 + 斜连梁平行四边形 + 两个倾斜椭圆音头）。"""
    def T(x, y):
        return ox + x * scale, oy + y * scale

    # 竖干
    for sx in (NOTE_STEM_1_X, NOTE_STEM_2_X):
        draw.polygon(
            [
                T(sx - NOTE_STEM_W / 2, NOTE_BEAM_TOP),
                T(sx + NOTE_STEM_W / 2, NOTE_BEAM_TOP),
                T(sx + NOTE_STEM_W / 2, NOTE_STEM_BOTTOM),
                T(sx - NOTE_STEM_W / 2, NOTE_STEM_BOTTOM),
            ],
            fill=color,
        )
    # 连梁（随右端上扬）
    draw.polygon(
        [
            T(NOTE_STEM_1_X - NOTE_STEM_W / 2, NOTE_BEAM_TOP),
            T(NOTE_STEM_2_X + NOTE_STEM_W / 2, NOTE_BEAM_TOP - NOTE_BEAM_RISE),
            T(NOTE_STEM_2_X + NOTE_STEM_W / 2, NOTE_BEAM_TOP - NOTE_BEAM_RISE + NOTE_BEAM_H),
            T(NOTE_STEM_1_X - NOTE_STEM_W / 2, NOTE_BEAM_TOP + NOTE_BEAM_H),
        ],
        fill=color,
    )
    # 音头（倾斜椭圆）
    rot = math.radians(NOTE_HEAD_ROT)
    for (hx, hy, rx) in (NOTE_HEAD_1, NOTE_HEAD_2):
        ry = rx * NOTE_HEAD_RY_RATIO
        pts = []
        for i in range(96):
            a = 2 * math.pi * i / 96
            ex, ey = rx * math.cos(a), ry * math.sin(a)
            pts.append(T(ex * math.cos(rot) - ey * math.sin(rot) + hx,
                         ex * math.sin(rot) + ey * math.cos(rot) + hy))
        draw.polygon(pts, fill=color)


def _disc_bbox(cx, cy, r):
    return [cx - r, cy - r, cx + r, cy + r]


def _note_head_mask(big, s, ox, oy):
    """音符整体遮罩（用于单色版把音符从唱片标的挖空中保留出来）。"""
    mask = Image.new("L", (big, big), 0)
    _draw_note(ImageDraw.Draw(mask), s, ox, oy, 255)
    return mask


def _compose_mark(big, scale, white, waves=True, disc_only=False):
    """在 big x big 画布上画透明底 mark（彩色或纯白），无圆角裁剪。"""
    span = big * scale
    s = span / CANVAS
    ox = (big - span) / 2
    oy = ox
    cx, cy = ox + DISC_C[0] * s, oy + DISC_C[1] * s
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))

    # 1. 声波弧（最底层）
    if waves:
        wd = ImageDraw.Draw(img)
        for (wx, wy, wr, a0, a1, hw) in WAVE_ARCS:
            _draw_arc(wd, wx, wy, wr, a0, a1, hw,
                      (255, 255, 255, 255) if white else NAVY + (255,), s, ox, oy)

    # 2. 唱片圆
    disc_mask = Image.new("L", (big, big), 0)
    ImageDraw.Draw(disc_mask).ellipse(_disc_bbox(cx, cy, DISC_R * s), fill=255)

    if disc_only:
        # 单色主题图标 / 通知图标：白色唱片 + 透明唱片标环 + 白色音符
        img.paste(Image.new("RGBA", (big, big), (255, 255, 255, 255)), (0, 0), disc_mask)
        label_mask = Image.new("L", (big, big), 0)
        ImageDraw.Draw(label_mask).ellipse(_disc_bbox(cx, cy, LABEL_R * s), fill=255)
        note_mask = _note_head_mask(big, s, ox, oy)
        ring = ImageChops.subtract(label_mask, note_mask)
        img.putalpha(ImageChops.multiply(img.getchannel("A"), ImageChops.subtract(
            Image.new("L", (big, big), 255), ring)))
        return img

    img.paste(Image.new("RGBA", (big, big), NAVY + (255,)), (0, 0), disc_mask)

    # 3. 唱片纹路高光弧（仅左上）
    for (gr, gw, alpha) in GROOVES:
        ring = Image.new("L", (big, big), 0)
        ImageDraw.Draw(ring).arc(
            _disc_bbox(cx, cy, gr * s), start=GROOVE_ARC[0], end=GROOVE_ARC[1],
            fill=255, width=max(1, int(round(gw * s))),
        )
        ring = ring.point(lambda v, a=alpha: int(v * a))
        layer = Image.new("RGBA", (big, big), GROOVE + (255,))
        layer.putalpha(ring)
        img = Image.alpha_composite(img, layer)

    # 4. 唱片标（亮色渐变圆）
    lm = Image.new("L", (big, big), 0)
    ImageDraw.Draw(lm).ellipse(_disc_bbox(cx, cy, LABEL_R * s), fill=255)
    lab = _gradient(big, LABEL_STOPS, BG_ANGLE)
    img = Image.alpha_composite(img, Image.composite(lab, Image.new("RGBA", (big, big), (0, 0, 0, 0)), lm))

    # 5. 墨蓝音符
    note = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    _draw_note(ImageDraw.Draw(note), s, ox, oy, NAVY + (255,))
    img = Image.alpha_composite(img, note)
    return img


def render_mark(size, monochrome=False, scale=1.0, ss=4):
    """透明底 mark（1024 坐标系整体缩放到画布的 `scale`）：
    monochrome=True -> 纯白单色（通知栏小图标 / 单色层预览）；否则彩色（墨蓝唱片 + 亮标 + 墨蓝音符）。"""
    big = size * ss
    img = _compose_mark(big, scale, white=monochrome, waves=True, disc_only=monochrome)
    return img.resize((size, size), Image.LANCZOS)


def _shadow_layer(big, scale, offset=(0.0, 0.0)):
    """黑胶唱片柔和投影（dy=26, blur=40, 墨蓝 38%），SVG 里对应 feGaussianBlur + feOffset。"""
    span = big * scale
    s = span / CANVAS
    ox = (big - span) / 2 + offset[0] * big
    oy = (big - span) / 2 + offset[1] * big
    cx, cy = ox + DISC_C[0] * s, oy + DISC_C[1] * s
    shadow = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).ellipse(
        _disc_bbox(cx, cy + DISC_SHADOW[0] * s, DISC_R * s), fill=NAVY + (int(255 * 0.38),)
    )
    return shadow.filter(ImageFilter.GaussianBlur(DISC_SHADOW[1] * 0.5 * s))


def render_full_logo(size, ss=3):
    """完整圆角方形启动图标：亮青蓝渐变底 + 左上柔光 + 黑胶唱片阴影 + 唱片/标/音符/声波，圆角裁剪。"""
    big = size * ss
    s = big / CANVAS

    bg = _gradient(big, BG_STOPS, BG_ANGLE)
    # ?????SVG ? radialGradient??? 14% -> 0????????????????? + ????
    glow = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    for i in range(10, 0, -1):
        k = i / 10.0
        alpha = int(round(0.14 * 255 * (1.0 - k) ** 1.4))
        gd.ellipse(
            [big * 0.5 - big * 0.72 * k, big * 0.05 - big * 0.72 * k, big * 0.5 + big * 0.72 * k, big * 0.05 + big * 0.72 * k],
            fill=(255, 255, 255, alpha),
        )
    glow = glow.filter(ImageFilter.GaussianBlur(big * 0.06))
    bg = Image.alpha_composite(bg, glow)

    bg = Image.alpha_composite(bg, _shadow_layer(big, 1.0))
    bg = Image.alpha_composite(bg, _compose_mark(big, 1.0, white=False, waves=True))

    rounded = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    rounded.paste(bg, (0, 0), _rounded_mask(big, CORNER_RADIUS * s))
    return rounded.resize((size, size), Image.LANCZOS)


def save_png(img, *parts):
    path = os.path.join(*parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, "PNG", optimize=True)
    return path


def main():
    written = []

    # 1. 应用内品牌素材（与 assets/branding/wplayer_logo.svg 同源）
    written.append(save_png(render_full_logo(1024, ss=2), BRANDING, "wplayer_logo.png"))
    written.append(save_png(render_mark(512, ss=2), BRANDING, "wplayer_mark.png"))
    written.append(save_png(render_mark(24, monochrome=True, ss=8), BRANDING, "ic_stat_wplayer.png"))

    # 2. Android 启动页：居中放彩色 mark PNG（通知栏小图标已改矢量 ic_stat_wplayer.xml，
    #    不再生成 drawable-nodpi/ic_stat_wplayer.png）
    nodpi = os.path.join(RES, "drawable-nodpi")
    written.append(save_png(render_mark(384, ss=3), nodpi, "wplayer_mark.png"))

    # 3. 旧版启动图标（API 24/25）：亮色圆角方形
    densities = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    for folder, px in densities.items():
        written.append(save_png(render_full_logo(px), RES, folder, "ic_launcher.png"))

    for path in written:
        print("wrote", os.path.relpath(path, ROOT))


if __name__ == "__main__":
    main()
