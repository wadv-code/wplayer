# -*- coding: utf-8 -*-
"""Generate Android adaptive-icon foreground/monochrome vectors for wPlayer.

The brand geometry lives in the 1024x1024 coordinate system (see
tool/render_brand_icons.py / assets/branding/wplayer_logo.svg).  Android's
VectorDrawable <path> parser does NOT support the SVG arc/relative commands
and its arc sweep-flag is inverted relative to SVG, so every path here is
emitted as explicit absolute M/L/C/Z commands already scaled into the 108dp
canvas coordinate system.  No <group> transforms, no A commands.

Run:  python tool/gen_adaptive_foreground.py
"""
from __future__ import annotations

import math
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res", "drawable")

# ---- placement in the 108dp adaptive-icon canvas -------------------------------
CANVAS = 108.0
SAFE = 66.0            # guaranteed visible safe zone (66dp), centered on (54,54)
SAFE_MIN = (CANVAS - SAFE) / 2.0   # 21.0
SAFE_MAX = (CANVAS + SAFE) / 2.0   # 87.0

# 1024 geometry bbox of the mark: disc r=320 -> 640 wide; wave arcs reach r=420+26=446
# -> 892 wide, centered on (512,512).  Scale so the whole 1024 box is 60dp:
# [24, 84]dp -> center (54,54), 3dp margin inside the 66dp safe zone, 6dp inside
# the 72dp visible circle, 24dp inside the 108dp foreground layer.
MARK_SIZE = 60.0
SCALE = MARK_SIZE / 1024.0                 # 0.05859375
OFFSET = (CANVAS - MARK_SIZE) / 2.0        # 24.0


def T(x: float, y: float) -> tuple[float, float]:
    """1024 coordinate -> 108dp canvas coordinate (uniform scale, centered)."""
    return (OFFSET + x * SCALE, OFFSET + y * SCALE)


def f(v: float) -> str:
    s = ("%.3f" % v).rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def xy(p: tuple[float, float]) -> str:
    return "%s,%s" % (f(p[0]), f(p[1]))


def circle_path(cx: float, cy: float, r: float, ccw: bool = False) -> str:
    """Full circle as 4 cubic Beziers (absolute M/C/Z), coordinates in 108dp."""
    k = 0.552284749831 * r
    pts = [(cx + r, cy), (cx, cy + r), (cx - r, cy), (cx, cy - r), (cx + r, cy)]
    ctrl = [
        ((cx + r, cy + k), (cx + k, cy + r)),
        ((cx - k, cy + r), (cx - r, cy + k)),
        ((cx - r, cy - k), (cx - k, cy - r)),
        ((cx + k, cy - r), (cx + r, cy - k)),
    ]
    if ccw:
        # reverse direction: A->D->C->B->A using the mirrored control points
        pts = [pts[0], pts[3], pts[2], pts[1], pts[0]]
        ctrl = [
            (ctrl[3][1], ctrl[3][0]),   # A -> D (D-side cp first)
            (ctrl[2][1], ctrl[2][0]),   # D -> C
            (ctrl[1][1], ctrl[1][0]),   # C -> B
            (ctrl[0][1], ctrl[0][0]),   # B -> A
        ]
    d = "M" + xy(pts[0])
    for i, ((c1x, c1y), (c2x, c2y)) in enumerate(ctrl):
        d += " C%s,%s %s,%s %s" % (f(c1x), f(c1y), f(c2x), f(c2y), xy(pts[i + 1]))
    return d + " Z"


def circle_1024(cx: float, cy: float, r: float, ccw: bool = False) -> str:
    sc = T(cx, cy)
    return circle_path(sc[0], sc[1], r * SCALE, ccw=ccw)


def arc_band(points: list[tuple[float, float]], half_w_dp: float) -> str:
    """Round-capped ribbon around a polyline, emitted as one closed filled outline.

    points are already in 108dp.  The outline walks the outer edge forward, sweeps a
    round cap around the last centre point, walks the inner edge backward and sweeps
    a round cap around the first centre point.  Caps are 180-degree arcs split into
    six small chords so the outline only uses absolute M/L/Z commands.
    """
    n = len(points)

    def unit_normal(i: int) -> tuple[float, float]:
        """Unit normal scaled by 1/cos(half turn) so the perpendicular offset keeps
        the band the same thickness around corners (plain bisector narrows by cos)."""
        if i == 0:
            dx, dy = points[1][0] - points[0][0], points[1][1] - points[0][1]
            ln = math.hypot(dx, dy) or 1.0
            return (-dy / ln, dx / ln)
        if i == n - 1:
            dx, dy = points[-1][0] - points[-2][0], points[-1][1] - points[-2][1]
            ln = math.hypot(dx, dy) or 1.0
            return (-dy / ln, dx / ln)
        d1x, d1y = points[i][0] - points[i - 1][0], points[i][1] - points[i - 1][1]
        d2x, d2y = points[i + 1][0] - points[i][0], points[i + 1][1] - points[i][1]
        l1 = math.hypot(d1x, d1y) or 1.0
        l2 = math.hypot(d2x, d2y) or 1.0
        n1x, n1y = -d1y / l1, d1x / l1
        n2x, n2y = -d2y / l2, d2x / l2
        nx, ny = n1x + n2x, n1y + n2y
        ln = math.hypot(nx, ny)
        if ln < 1e-9:
            return (n1x, n1y)
        nx, ny = nx / ln, ny / ln
        cos_half = max(0.25, nx * n1x + ny * n1y)
        return (nx / cos_half, ny / cos_half)

    outer, inner = [], []
    for i, (x, y) in enumerate(points):
        nx, ny = unit_normal(i)
        outer.append((x + nx * half_w_dp, y + ny * half_w_dp))
        inner.append((x - nx * half_w_dp, y - ny * half_w_dp))

    def cap(center: tuple[float, float], p_from: tuple[float, float], p_to: tuple[float, float],
            steps: int = 6, include_end: bool = True) -> list[tuple[float, float]]:
        a0 = math.atan2(p_from[1] - center[1], p_from[0] - center[0])
        a1 = math.atan2(p_to[1] - center[1], p_to[0] - center[0])
        da = a1 - a0
        while da > math.pi:
            da -= 2 * math.pi
        while da < -math.pi:
            da += 2 * math.pi
        r = math.hypot(p_from[0] - center[0], p_from[1] - center[1])
        out = []
        for k in range(1, steps + (1 if include_end else 0)):
            a = a0 + da * k / steps
            out.append((center[0] + r * math.cos(a), center[1] + r * math.sin(a)))
        return out

    ring = list(outer)
    ring += cap(points[-1], outer[-1], inner[-1])
    ring += list(reversed(inner))
    ring += cap(points[0], inner[0], outer[0], include_end=False)

    d = "M" + xy(ring[0])
    for p in ring[1:]:
        d += " L" + xy(p)
    return d + " Z"


def arc_points_dp(cx: float, cy: float, r: float, a0: float, a1: float, step_deg: float = 2.0):
    """Sample an arc in 1024 space (degrees, y down) and map to 108dp."""
    n = max(2, int(math.ceil(abs(a1 - a0) / step_deg)))
    out = []
    for i in range(n + 1):
        a = math.radians(a0 + (a1 - a0) * i / n)
        out.append(T(cx + r * math.cos(a), cy + r * math.sin(a)))
    return out


def poly_1024(points: list[tuple[float, float]]) -> str:
    d = "M" + xy(T(*points[0]))
    for p in points[1:]:
        d += " L" + xy(T(*p))
    return d + " Z"


def ellipse_1024(cx: float, cy: float, rx: float, ry: float, rot_deg: float, steps: int = 64) -> str:
    rot = math.radians(rot_deg)
    pts = []
    for i in range(steps):
        a = 2 * math.pi * i / steps
        ex, ey = rx * math.cos(a), ry * math.sin(a)
        pts.append((cx + ex * math.cos(rot) - ey * math.sin(rot),
                    cy + ex * math.sin(rot) + ey * math.cos(rot)))
    return poly_1024(pts)


# ---- geometry constants (must match tool/render_brand_icons.py) ----------------
DISC_C = (512, 512)
DISC_R = 320
LABEL_R = 150
LABEL_STOPS = [(0.0, "#9CF5FF"), (1.0, "#4DD0E1")]
GROOVES = [(286, 170, 330, 16, 0.95), (250, 170, 330, 12, 0.80), (214, 170, 330, 10, 0.62)]
WAVE_ARCS = [(512, 512, 420, 140, 220, 26), (512, 512, 420, -40, 40, 26)]

NOTE_HEADS = [(458, 556, 36), (572, 530, 36)]
NOTE_HEAD_RY_RATIO = 0.74
NOTE_HEAD_ROT = -18
NOTE_STEM_W = 19
NOTE_STEM_1_X = 478
NOTE_STEM_2_X = 592
NOTE_BEAM_TOP = 428
NOTE_BEAM_RISE = 26
NOTE_BEAM_H = 44
NOTE_STEM_BOTTOM = 542

NAVY = "#0B1A2A"
GROOVE = "#2E547A"
WHITE = "#FFFFFFFF"
LABEL_GRADIENT_ID = "@drawable/ic_launcher_foreground_label"   # optional, inline gradient is used below


def note_paths() -> list[str]:
    out = []
    for sx in (NOTE_STEM_1_X, NOTE_STEM_2_X):
        x0, x1 = sx - NOTE_STEM_W / 2, sx + NOTE_STEM_W / 2
        out.append(poly_1024([(x0, NOTE_BEAM_TOP), (x1, NOTE_BEAM_TOP), (x1, NOTE_STEM_BOTTOM), (x0, NOTE_STEM_BOTTOM)]))
    out.append(poly_1024([
        (NOTE_STEM_1_X - NOTE_STEM_W / 2, NOTE_BEAM_TOP),
        (NOTE_STEM_2_X + NOTE_STEM_W / 2, NOTE_BEAM_TOP - NOTE_BEAM_RISE),
        (NOTE_STEM_2_X + NOTE_STEM_W / 2, NOTE_BEAM_TOP - NOTE_BEAM_RISE + NOTE_BEAM_H),
        (NOTE_STEM_1_X - NOTE_STEM_W / 2, NOTE_BEAM_TOP + NOTE_BEAM_H),
    ]))
    for hx, hy, rx in NOTE_HEADS:
        out.append(ellipse_1024(hx, hy, rx, rx * NOTE_HEAD_RY_RATIO, NOTE_HEAD_ROT))
    return out


def wave_paths() -> list[str]:
    return [arc_band(arc_points_dp(cx, cy, r, a0, a1), hw * SCALE) for (cx, cy, r, a0, a1, hw) in WAVE_ARCS]


def groove_paths() -> list[str]:
    return [arc_band(arc_points_dp(512, 512, r, a0, a1), w / 2.0 * SCALE) for (r, a0, a1, w, _a) in GROOVES]


def write_foreground() -> str:
    L = []
    L.append('<?xml version="1.0" encoding="utf-8"?>')
    L.append('<!-- wPlayer 自适应图标前景（108dp 画布 / viewport 108，安全区 66dp 居中 [21,87]）。')
    L.append('     由 tool/gen_adaptive_foreground.py 生成，勿手改：1024 品牌几何（tool/render_brand_icons.py 同源）')
    L.append('     整体缩放 %.8f（1024 → 60dp），平移 (%.1f, %.1f)，图形外接 [24,84]dp，圆心 (54,54)，' % (SCALE, OFFSET, OFFSET))
    L.append('     距 66dp 安全区边 ≥3dp、距 72dp 圆形可见区 ≥6dp、距 108dp 前景层边 24dp。')
    L.append('     所有路径都是已换算到 108dp 坐标的绝对 M/L/C/Z 命令（Android VectorDrawable 不支持 SVG 的')
    L.append('     a/A 圆弧且 sweep 方向与 SVG 相反，旧版相对弧因此把唱片和唱片标画到了错误位置）；无 <group> 变换。')
    L.append('     仅含墨蓝图形（声波弧 + 黑胶唱片 + 纹路高光弧 + 唱片标渐变 + 音符），')
    L.append('     背景由 drawable/ic_launcher_background.xml 提供亮青蓝渐变。 -->')
    L.append('<vector xmlns:android="http://schemas.android.com/apk/res/android"')
    L.append('    xmlns:aapt="http://schemas.android.com/aapt"')
    L.append('    android:width="108dp"')
    L.append('    android:height="108dp"')
    L.append('    android:viewportWidth="108"')
    L.append('    android:viewportHeight="108">')
    L.append('')
    waves = wave_paths()
    for i, d in enumerate(waves):
        if i == 0:
            L.append('    <!-- 声波弧（左右各一条，圆头端点，填充轮廓） -->')
        L.append('    <path')
        L.append('        android:fillColor="%s"' % NAVY)
        L.append('        android:pathData="%s" />' % d)
    L.append('')
    L.append('    <!-- 黑胶唱片 r=320 -->')
    L.append('    <path')
    L.append('        android:fillColor="%s"' % NAVY)
    L.append('        android:pathData="%s" />' % circle_1024(*DISC_C, DISC_R))
    L.append('')
    L.append('    <!-- 唱片纹路高光弧（仅左上 170°->330°） -->')
    for d, (r, a0, a1, w, alpha) in zip(groove_paths(), GROOVES):
        L.append('    <path')
        L.append('        android:fillColor="%s"' % GROOVE)
        L.append('        android:fillAlpha="%s"' % f(alpha))
        L.append('        android:pathData="%s" />' % d)
    L.append('')
    L.append('    <!-- 唱片标 r=150（亮色对角渐变 #9CF5FF -> #4DD0E1，沿 45° 直径） -->')
    g0 = T(512 - LABEL_R / math.sqrt(2), 512 - LABEL_R / math.sqrt(2))
    g1 = T(512 + LABEL_R / math.sqrt(2), 512 + LABEL_R / math.sqrt(2))
    L.append('    <path')
    L.append('        android:pathData="%s">' % circle_1024(*DISC_C, LABEL_R))
    L.append('        <aapt:attr name="android:fillColor">')
    L.append('            <gradient')
    L.append('                android:type="linear"')
    L.append('                android:startX="%s"' % f(g0[0]))
    L.append('                android:startY="%s"' % f(g0[1]))
    L.append('                android:endX="%s"' % f(g1[0]))
    L.append('                android:endY="%s">' % f(g1[1]))
    L.append('                <item android:offset="0" android:color="%s" />' % LABEL_STOPS[0][1])
    L.append('                <item android:offset="1" android:color="%s" />' % LABEL_STOPS[1][1])
    L.append('            </gradient>')
    L.append('        </aapt:attr>')
    L.append('    </path>')
    L.append('')
    L.append('    <!-- 连梁八分音符（墨蓝）：左竖干、右竖干、连梁、左音头、右音头 -->')
    for d in note_paths():
        L.append('    <path')
        L.append('        android:fillColor="%s"' % NAVY)
        L.append('        android:pathData="%s" />' % d)
    L.append('</vector>')
    L.append('')
    return "\n".join(L)


def write_monochrome() -> str:
    L = []
    L.append('<?xml version="1.0" encoding="utf-8"?>')
    L.append('<!-- wPlayer Android 13+ 主题图标单色层（monochrome）：纯白单色矢量，与前景同一套几何/缩放/平移。')
    L.append('     由 tool/gen_adaptive_foreground.py 生成；白色声波弧 + 白色唱片挖空唱片标环（evenOdd，外圈顺时针、')
    L.append('     内圈逆时针）+ 白色音符。 -->')
    L.append('<vector xmlns:android="http://schemas.android.com/apk/res/android"')
    L.append('    android:width="108dp"')
    L.append('    android:height="108dp"')
    L.append('    android:viewportWidth="108"')
    L.append('    android:viewportHeight="108">')
    L.append('')
    for i, d in enumerate(wave_paths()):
        if i == 0:
            L.append('    <!-- 声波弧（填充轮廓） -->')
        L.append('    <path')
        L.append('        android:fillColor="%s"' % WHITE)
        L.append('        android:pathData="%s" />' % d)
    L.append('')
    L.append('    <!-- 唱片 + 挖空唱片标环：外圈顺时针，内圈逆时针（fillType=evenOdd） -->')
    L.append('    <path')
    L.append('        android:fillColor="%s"' % WHITE)
    L.append('        android:fillType="evenOdd"')
    L.append('        android:pathData="%s %s" />' % (
        circle_1024(*DISC_C, DISC_R), circle_1024(*DISC_C, LABEL_R, ccw=True)))
    L.append('')
    L.append('    <!-- 音符（白色，位于挖空唱片标内） -->')
    for d in note_paths():
        L.append('    <path')
        L.append('        android:fillColor="%s"' % WHITE)
        L.append('        android:pathData="%s" />' % d)
    L.append('</vector>')
    L.append('')
    return "\n".join(L)


def main():
    os.makedirs(RES, exist_ok=True)
    print("scale=%.8f offset=%.3f  mark bbox dp=[%.2f, %.2f]" % (
        SCALE, OFFSET, T(0, 0)[0], T(1024, 1024)[0]))
    fg = os.path.join(RES, "ic_launcher_foreground.xml")
    mo = os.path.join(RES, "ic_launcher_monochrome.xml")
    with open(fg, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(write_foreground())
    with open(mo, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(write_monochrome())
    print("wrote", os.path.relpath(fg, ROOT), os.path.getsize(fg))
    print("wrote", os.path.relpath(mo, ROOT), os.path.getsize(mo))


if __name__ == "__main__":
    main()
