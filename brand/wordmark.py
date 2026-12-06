"""The EARTHSHINE wordmark, drawn with straightedge and compass.

Run `python3 brand/wordmark.py` from the repository root to rewrite the
wordmark and the mark (wordmark-*.svg, mark-*.svg) beside this file.

Construction (units: the stroke is 18 wide; stroke centres run from the cap
line y=0 to the baseline y=100, so the letters span -9..109):

- Every letter fills a box 100 wide and 118 high; boxes stand 24 apart.
  Strokes are drawn past their box and cut by it, so every horizontal end
  and every outer side edge lies on the box.
- Straight strokes only, and arcs of circles. A rounded corner is the arc
  tangent to both of its sides.
- E and R round their left corners with radius 25; R's bowl and S's turns
  are half circles of radius 25.
- A's legs rise from the box corners at 0.14 across per unit up; its top is
  the arc tangent to both legs that just reaches the cap line. Its bar
  grows from the left leg on the middle line and stops short of the right
  one, cut off by a slice parallel to it.
- I carries bars on the cap line and the baseline to fill its box.
- N's stems turn into its diagonal through arcs of radius 12 whose outer
  edges touch the cap line and the baseline; the diagonal is their common
  tangent through the letter's centre, so its slope follows from the radius.
"""

import math
from pathlib import Path
import subprocess

STROKE = 18
HALF = STROKE / 2
BOX = 100
GAP = 24
CORNER = 25
N_CORNER = 12  # N's turns; past about 20 it reads as a mirrored S
A_SLOPE = 0.14
OVER = 40  # how far strokes run past their box before the cut
WORD = "EARTHSHINE"


def fmt(v):
    return f"{v:.2f}".rstrip("0").rstrip(".")


class Pen:
    def __init__(self):
        self.parts = []
        self.cuts = []  # (clip polygon, path): a stroke cut by its own edge

    def line(self, *pts):
        """A polyline; a point (x, y, r) rounds that corner with radius r."""
        out = [f"M{fmt(pts[0][0])} {fmt(pts[0][1])}"]
        for i in range(1, len(pts)):
            p = pts[i]
            if len(p) == 3 and p[2] > 0:
                a, b, r = pts[i - 1], pts[i + 1], p[2]
                u = (a[0] - p[0], a[1] - p[1])
                v = (b[0] - p[0], b[1] - p[1])
                lu, lv = math.hypot(*u), math.hypot(*v)
                u, v = (u[0] / lu, u[1] / lu), (v[0] / lv, v[1] / lv)
                t = r / math.tan(math.acos(u[0] * v[0] + u[1] * v[1]) / 2)
                p1 = (p[0] + u[0] * t, p[1] + u[1] * t)
                p2 = (p[0] + v[0] * t, p[1] + v[1] * t)
                sweep = 1 if -u[0] * v[1] + u[1] * v[0] > 0 else 0
                out.append(f"L{fmt(p1[0])} {fmt(p1[1])}A{fmt(r)} {fmt(r)} 0 0 {sweep} {fmt(p2[0])} {fmt(p2[1])}")
            else:
                out.append(f"L{fmt(p[0])} {fmt(p[1])}")
        self.parts.append("".join(out))

    def arc(self, x1, y1, r, sweep, x2, y2):
        self.parts.append(f"M{fmt(x1)} {fmt(y1)}A{r} {r} 0 0 {sweep} {fmt(x2)} {fmt(y2)}")


def beyond(p, q, by=OVER):
    d = math.hypot(q[0] - p[0], q[1] - p[1])
    return (q[0] + (q[0] - p[0]) / d * by, q[1] + (q[1] - p[1]) / d * by)


def E(pen, l, r):
    x = l + HALF
    pen.line((r + OVER, 0), (x, 0, CORNER), (x, 100, CORNER), (r + OVER, 100))
    pen.line((x, 50), (r + OVER, 50))


def A(pen, l, r):
    mid = (l + r) / 2
    tilt = math.atan(A_SLOPE)
    foot = l + HALF / math.cos(tilt)  # the left leg's centre on the bottom edge (y=109)
    apex = 109 - (mid - foot) / A_SLOPE
    radius = -apex / (1 / math.sin(tilt) - 1)
    pen.line(beyond((mid, apex), (foot, 109)), (mid, apex, radius), beyond((mid, apex), (2 * mid - foot, 109)))
    # The bar is cut square to nothing: its right end is a slice parallel to
    # the right leg, where the old round end reached.
    end = mid + 16
    cut = lambda y: end + A_SLOPE * (y - 50)
    clip = [(l, 30), (cut(30), 30), (cut(70), 70), (l, 70)]
    # It starts a little inside the leg, so its round start stays hidden.
    pen.cuts.append((clip, f"M{fmt(foot + A_SLOPE * 59 + 4)} 50H{fmt(end + 20)}"))


def R(pen, l, r):
    x, bowl = l + HALF, r - CORNER - HALF
    pen.line((x, 109 + OVER), (x, 0, CORNER), (bowl, 0))
    pen.arc(bowl, 0, CORNER, 1, bowl, 50)
    pen.line((bowl, 50), (x, 50))
    foot = r - HALF  # the leg's centre where its outer edge meets the bottom corner
    for _ in range(30):
        foot = r - HALF / math.cos(math.atan2(foot - bowl, 59))
    pen.line((bowl, 50), beyond((bowl, 50), (foot, 109)))


def T(pen, l, r):
    mid = (l + r) / 2
    pen.line((l - OVER, 0), (r + OVER, 0))
    pen.line((mid, 0), (mid, 109 + OVER))


def H(pen, l, r):
    pen.line((l + HALF, -OVER), (l + HALF, 109 + OVER))
    pen.line((r - HALF, -OVER), (r - HALF, 109 + OVER))
    pen.line((l + HALF, 50), (r - HALF, 50))


def S(pen, l, r):
    top, bottom = l + CORNER + HALF, r - CORNER - HALF
    pen.line((r + OVER, 0), (top, 0))
    pen.arc(top, 0, CORNER, 0, top, 50)
    pen.line((top, 50), (bottom, 50))
    pen.arc(bottom, 50, CORNER, 1, bottom, 100)
    pen.line((bottom, 100), (l - OVER, 100))


def I(pen, l, r):
    mid = (l + r) / 2
    pen.line((l - OVER, 0), (r + OVER, 0))
    pen.line((l - OVER, 100), (r + OVER, 100))
    pen.line((mid, 0), (mid, 100))


def N(pen, l, r):
    # Each stem turns into the diagonal through an arc of radius N_CORNER
    # whose outer edge touches the cap line (or the baseline). The diagonal
    # is the line tangent to both arcs: it runs through the letter's centre,
    # so its slope follows from the radius.
    a, b, rad = l + HALF, r - HALF, N_CORNER
    centre, mid = (a + rad, rad), ((l + r) / 2, 50)
    to_mid = math.atan2(mid[1] - centre[1], mid[0] - centre[0])
    off = math.acos(rad / math.hypot(mid[0] - centre[0], mid[1] - centre[1]))
    for angle in (to_mid + off, to_mid - off):
        point = (centre[0] + rad * math.cos(angle), centre[1] + rad * math.sin(angle))
        # Leaving clockwise, the arc must head for the centre.
        if -math.sin(angle) * (mid[0] - point[0]) + math.cos(angle) * (mid[1] - point[1]) > 0:
            top = point
    bottom = (2 * mid[0] - top[0], 100 - top[1])
    pen.parts.append(
        f"M{fmt(a)} {fmt(109 + OVER)}L{fmt(a)} {fmt(rad)}A{rad} {rad} 0 0 1 {fmt(top[0])} {fmt(top[1])}"
        f"L{fmt(bottom[0])} {fmt(bottom[1])}A{rad} {rad} 0 0 0 {fmt(b)} {fmt(100 - rad)}L{fmt(b)} {fmt(-OVER)}"
    )


GLYPHS = {"E": E, "A": A, "R": R, "T": T, "H": H, "S": S, "I": I, "N": N}


def mark(ring, moon):
    """The app icon's mark without its tile (desktop/pwa/icon-full-bleed.svg, cropped to the ring)."""
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="189 189 646 646" role="img" aria-label="Earthshine">'
        f'<path d="M765.22 424.81 A267.82 267.82 0 1 1 599.19 258.78" fill="none" stroke="{ring}" stroke-width="110.28"/>'
        f'<circle cx="701.05" cy="322.95" r="70.89" fill="{moon}"/></svg>'
    )


def wordmark(ink, prefix="es-wm"):
    """The wordmark as one SVG element; `prefix` keeps its clip ids unique in a page."""
    width = len(WORD) * BOX + (len(WORD) - 1) * GAP
    clips, paths = [], []
    for i, letter in enumerate(WORD):
        l = i * (BOX + GAP)
        pen = Pen()
        GLYPHS[letter](pen, l, l + BOX)
        clips.append(f'<clipPath id="{prefix}{i}"><rect x="{l}" y="-9" width="{BOX}" height="118"/></clipPath>')
        paths.append(f'<path clip-path="url(#{prefix}{i})" d="{" ".join(pen.parts)}"/>')
        for j, (polygon, d) in enumerate(pen.cuts):
            points = " ".join(f"{fmt(x)},{fmt(y)}" for x, y in polygon)
            clips.append(f'<clipPath id="{prefix}{i}c{j}"><polygon points="{points}"/></clipPath>')
            paths.append(f'<path clip-path="url(#{prefix}{i}c{j})" d="{d}"/>')
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 -9 {width} 118" role="img" aria-label="Earthshine">'
        f'<defs>{"".join(clips)}</defs>'
        f'<g fill="none" stroke="{ink}" stroke-width="{STROKE}" stroke-linecap="round" stroke-miterlimit="20">'
        f'{"".join(paths)}</g></svg>'
    )


def lockup(ring, moon, ink, mark_size=36, gap=14, word_height=18):
    """The mark and the wordmark side by side, as the sign-in mail's header shows them."""
    width = len(WORD) * BOX + (len(WORD) - 1) * GAP
    word_width = word_height * width / 118
    total = mark_size + gap + word_width
    inner = lambda svg: svg.split(">", 1)[1].rsplit("</svg>", 1)[0]
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{fmt(total)}" height="{mark_size}" '
        f'viewBox="0 0 {fmt(total)} {mark_size}" role="img" aria-label="Earthshine">'
        f'<svg x="0" y="0" width="{mark_size}" height="{mark_size}" viewBox="189 189 646 646">{inner(mark(ring, moon))}</svg>'
        f'<svg x="{mark_size + gap}" y="{fmt((mark_size - word_height) / 2)}" width="{fmt(word_width)}" height="{word_height}" '
        f'viewBox="0 -9 {width} 118">{inner(wordmark(ink, "es-lk"))}</svg></svg>'
    )


if __name__ == "__main__":
    here = Path(__file__).parent
    (here / "wordmark-light.svg").write_text(wordmark("#121114") + "\n")
    (here / "wordmark-dark.svg").write_text(wordmark("#f4f1ec") + "\n")
    # On paper the moon takes a deeper magenta, where the icon's pink reads faint.
    (here / "mark-light.svg").write_text(mark("#121114", "#b5179e") + "\n")
    (here / "mark-dark.svg").write_text(mark("#f4f1ec", "#e98ad6") + "\n")
    # The sign-in mail's header as images (relay/src/mail.ts): Gmail, Outlook
    # and 163 drop inline SVG. Rendered at 3x for sharp displays; needs
    # rsvg-convert (librsvg).
    for scheme, colours in (("light", ("#121114", "#b5179e")), ("dark", ("#f4f1ec", "#e98ad6"))):
        svg = here / f"lockup-{scheme}.svg"
        svg.write_text(lockup(colours[0], colours[1], colours[0]) + "\n")
        subprocess.run(["rsvg-convert", "--zoom", "3", "--output", str(here / f"lockup-{scheme}.png"), str(svg)], check=True)
