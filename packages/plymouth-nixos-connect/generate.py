import math
import random
import sys
from itertools import pairwise
from pathlib import Path

from PIL import Image, ImageDraw
from svgelements import SVG, Close
from svgelements import Path as SvgPath

SUPERSAMPLE = 4
WHITE = (255, 255, 255)
LAVENDER = (180, 190, 254)
PENCIL = (226, 230, 250)

LOGO = 120
PAD = 4
MARGIN = 24
BULLET = 5
CARET_W = 2
CARET_H = 16

FPS = 25
PENCIL_W = 1.0
PENCIL_LEVEL = 205
INK_SOFT = 0.08
INK_BANDS = 6


def dist(a, b):
    return math.hypot(a[0] - b[0], a[1] - b[1])


def rotate(p, degrees):
    a = math.radians(degrees)
    c, s = math.cos(a), math.sin(a)
    return (p[0] * c - p[1] * s, p[0] * s + p[1] * c)


def lerp(a, b, k):
    return (a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k)


def clamp(x):
    return min(1.0, max(0.0, x))


def ease(x):
    x = clamp(x)
    return x * x * (3 - 2 * x)


def smoother(x):
    x = clamp(x)
    return x * x * x * (x * (6 * x - 15) + 10)


def settle(x):
    c1 = 0.6
    return 1 + (c1 + 1) * (x - 1) ** 3 + c1 * (x - 1) ** 2


def lock(x):
    return 1 - settle(clamp(x) ** 1.5)


def span(t, start, length):
    return clamp((t - start) / length)


def vertices(path):
    pts = []
    for seg in path:
        if isinstance(seg, Close):
            continue
        p = (seg.end.x, seg.end.y)
        if not pts or dist(p, pts[-1]) > 1e-6:
            pts.append(p)
    if dist(pts[0], pts[-1]) < 1e-6:
        pts.pop()
    return pts


def centroid(poly):
    return (
        sum(x for x, _ in poly) / len(poly),
        sum(y for _, y in poly) / len(poly),
    )


def lambdas(svg_path):
    polys = [
        vertices(e)
        for e in SVG.parse(svg_path).elements()
        if isinstance(e, SvgPath) and len(e) > 3
    ]
    polys = [p for p in polys if len(p) == 9]
    if len(polys) != 6:
        raise SystemExit(
            f"expected the six lambdas of the snowflake, found {len(polys)}"
        )
    pts = [p for poly in polys for p in poly]
    cx = sum(p[0] for p in pts) / len(pts)
    cy = sum(p[1] for p in pts) / len(pts)
    radius = max(dist(p, (cx, cy)) for p in pts)
    unit = [[((x - cx) / radius, (y - cy) / radius) for x, y in p] for p in polys]
    unit.sort(key=lambda p: math.atan2(*reversed(centroid(p))))
    return unit


def point_along(pts, t):
    left = clamp(t) * sum(dist(a, b) for a, b in pairwise(pts))
    for a, b in pairwise(pts):
        length = dist(a, b)
        if left <= length and length > 0:
            return lerp(a, b, left / length)
        left -= length
    return pts[-1]


def clip(poly, axis, origin, limit):
    def side(p):
        return (p[0] - origin[0]) * axis[0] + (p[1] - origin[1]) * axis[1] - limit

    out = []
    for a, b in pairwise([*poly, poly[0]]):
        sa, sb = side(a), side(b)
        if sa <= 0:
            out.append(a)
        if (sa <= 0) != (sb <= 0):
            out.append(lerp(a, b, sa / (sa - sb)))
    return out


class Stage:
    def __init__(self, u, margin=0):
        self.u = u
        self.side = (LOGO + 2 * (PAD + margin)) * u
        self.full = self.side * SUPERSAMPLE
        self.half = self.full / 2
        self.r = LOGO * u * SUPERSAMPLE / 2

    def at(self, p):
        return (self.half + p[0] * self.r, self.half + p[1] * self.r)

    def blank(self):
        return Image.new("L", (self.full, self.full), 0)

    def width(self, w):
        return w * self.u * SUPERSAMPLE

    def image(self, mask, colour=WHITE):
        alpha = mask.resize((self.side, self.side), Image.BOX)
        img = Image.new("RGBA", (self.side, self.side), (*colour, 0))
        img.putalpha(alpha)
        return img


def pencil(a, b, rng, faint):
    n = dist(a, b)
    d = ((b[0] - a[0]) / n, (b[1] - a[1]) / n)
    normal = (-d[1], d[0])
    o1 = rng.uniform(0.008, 0.035)
    o2 = rng.uniform(0.02, 0.055)
    e1 = rng.uniform(-0.006, 0.006)
    e2 = rng.uniform(-0.006, 0.006)
    bow = rng.uniform(-0.009, 0.009) * min(1.0, n * 2)
    start = (a[0] - d[0] * o1 + normal[0] * e1, a[1] - d[1] * o1 + normal[1] * e1)
    end = (b[0] + d[0] * o2 + normal[0] * e2, b[1] + d[1] * o2 + normal[1] * e2)
    pts = []
    for j in range(25):
        s = j / 24
        q = lerp(start, end, s)
        k = bow * 4 * s * (1 - s)
        pts.append((q[0] + normal[0] * k, q[1] + normal[1] * k))
    level = PENCIL_LEVEL * (0.5 if faint else 1)
    return pts, level, 0.05 + 0.4 * n**0.7


class Piece:
    def __init__(self, poly, twin, rng):
        self.poly = poly
        self.twin = twin
        c = centroid(poly)
        n = math.hypot(*c)
        self.out = (c[0] / n, c[1] / n)
        strokes = []
        for p, q in pairwise([*poly, poly[0]]):
            strokes.append(pencil(p, q, rng, False))
            if dist(p, q) > 0.3:
                strokes.append(pencil(p, q, rng, True))
        total = sum(d for _, _, d in strokes) + 0.02 * (len(strokes) - 1)
        self.strokes = []
        clock = 0.0
        for pts, level, d in strokes:
            self.strokes.append((pts, level, clock / total, (clock + d) / total))
            clock += d + 0.02

    def move(self, lift, spin):
        return lambda q: rotate(
            (q[0] + self.out[0] * lift, q[1] + self.out[1] * lift), spin
        )

    def ink(self, stage, mask, at, wipe, base, morph):
        poly = [lerp(p, q, morph) for p, q in zip(self.poly, self.twin, strict=True)]
        d = ImageDraw.Draw(mask)
        if base > 0:
            d.polygon([stage.at(at(q)) for q in poly], fill=round(255 * base))
        if wipe <= 0:
            return
        a, b = poly[0], poly[1]
        n = dist(a, b)
        axis = ((b[0] - a[0]) / n, (b[1] - a[1]) / n)
        reach = [(p[0] - a[0]) * axis[0] + (p[1] - a[1]) * axis[1] for p in poly]
        low, high = min(reach), max(reach)
        for i in range(INK_BANDS):
            k = wipe * (1 + INK_SOFT) - INK_SOFT * i / INK_BANDS
            part = clip(poly, axis, a, low + k * (high - low))
            if len(part) > 2:
                v = round(255 * (base + (1 - base) * (i + 1) / INK_BANDS))
                d.polygon([stage.at(at(q)) for q in part], fill=v)

    def sketch(self, stage, mask, at, progress, level):
        if progress <= 0 or level <= 0:
            return
        d = ImageDraw.Draw(mask)
        for pts, weight, start, end in self.strokes:
            if progress <= start:
                break
            upto = ease((progress - start) / (end - start))
            steps = max(1, round(upto * 24))
            for j in range(steps):
                s0, s1 = j / steps * upto, (j + 1) / steps * upto
                p = stage.at(at(point_along(pts, s0)))
                q = stage.at(at(point_along(pts, s1)))
                taper = min(1.0, s1 / 0.12, (1 - s0) / 0.25) * 0.55 + 0.45
                width = stage.width(PENCIL_W * (0.7 + 0.3 * taper))
                v = round(weight * taper * level)
                d.line([p, q], fill=v, width=max(1, round(width)))
                r = width / 2
                d.ellipse([q[0] - r, q[1] - r, q[0] + r, q[1] + r], fill=v)


def pieces(polys):
    rng = random.Random(7)
    return [
        Piece(p, [rotate(q, -60) for q in polys[(k + 1) % len(polys)]], rng)
        for k, p in enumerate(polys)
    ]


def rest(**changes):
    return {
        "lift": 0,
        "spin": 0,
        "pencil": 0,
        "lead": 0,
        "wipe": 1,
        "ink": 0,
        "morph": 0,
    } | changes


def intro(t, k):
    move = span(t, 0, 2.8)
    return rest(
        lift=0.24 * (1 - smoother(move)),
        spin=-40 * lock(move),
        pencil=span(t, 0.1, 2.3),
        lead=1 - ease(span(t, 3.4, 0.6)),
        wipe=ease(span(t, 2.9 + 0.08 * k, 0.5)),
    )


def loop(t, k):
    turn = span(t, 0.3, 1.7)
    return rest(
        lift=0.08 * math.sin(math.pi * smoother(turn)) ** 2,
        spin=60 * (1 - lock(turn)),
        morph=smoother(turn),
        pencil=1,
        lead=0.8 * ease(span(t, 0, 0.8)) * (1 - ease(span(t, 2.6, 0.5))),
        wipe=ease(span(t, 2.1 + 0.06 * k, 0.5)),
        ink=1 - ease(span(t, 0, 1.0)),
    )


def frames(u, parts, seconds, state):
    stage = Stage(u, margin=MARGIN)
    total = round(seconds * FPS)
    for i in range(total):
        t = i / FPS if i < total - 1 else seconds
        lead = stage.blank()
        ink = stage.blank()
        for k, piece in enumerate(parts):
            s = state(t, k)
            at = piece.move(s["lift"], s["spin"])
            piece.sketch(stage, lead, at, s["pencil"], s["lead"])
            piece.ink(stage, ink, at, s["wipe"], s["ink"], s["morph"])
        img = stage.image(lead, PENCIL)
        img.alpha_composite(stage.image(ink))
        yield img


def capsule(w, h, colour):
    mask = Image.new("L", (w * SUPERSAMPLE, h * SUPERSAMPLE), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, w * SUPERSAMPLE - 1, h * SUPERSAMPLE - 1],
        radius=min(w, h) * SUPERSAMPLE / 2,
        fill=255,
    )
    alpha = mask.resize((w, h), Image.BOX)
    img = Image.new("RGBA", (w, h), (*colour, 0))
    img.putalpha(alpha)
    return img


def main():
    svg, out = sys.argv[1], Path(sys.argv[2])
    polys = lambdas(svg)
    parts = pieces(polys)
    counts = {}
    for u in (1, 2):
        target = out / f"{u}x"
        target.mkdir(parents=True, exist_ok=True)
        stage = Stage(u)
        mask = stage.blank()
        for p in polys:
            ImageDraw.Draw(mask).polygon([stage.at(q) for q in p], fill=255)
        stage.image(mask).save(target / "logo.png", optimize=True)
        capsule(BULLET * u, BULLET * u, WHITE).save(
            target / "bullet.png", optimize=True
        )
        capsule(CARET_W * u, CARET_H * u, LAVENDER).save(
            target / "caret.png", optimize=True
        )
        for name, seconds, state in (("in", 4.1, intro), ("loop", 3.2, loop)):
            n = 0
            for n, img in enumerate(frames(u, parts, seconds, state), 1):
                img.save(target / f"{name}-{n - 1}.png", optimize=True)
            counts[name] = n
    (out / "intro-frames").write_text(str(counts["in"]))
    (out / "loop-frames").write_text(str(counts["loop"]))


main()
