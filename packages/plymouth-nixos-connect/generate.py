import math
import sys
from itertools import pairwise
from pathlib import Path

from PIL import Image, ImageDraw
from svgelements import SVG, Close
from svgelements import Path as SvgPath

SUPERSAMPLE = 3
LOGO_SCALE = 0.42
STEP = 11
DRAW = 20
HOLD = 10
OUT_AT = 5 * STEP + DRAW + HOLD
PERIOD = OUT_AT + 6 * STEP
WHITE = 255
FAINT = 52
RING_FRAMES = 14


def lerp(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


def ease(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def dist(a, b):
    return math.hypot(a[0] - b[0], a[1] - b[1])


def intersect(p, d, q, e):
    den = d[0] * e[1] - d[1] * e[0]
    t = ((q[0] - p[0]) * e[1] - (q[1] - p[1]) * e[0]) / den
    return (p[0] + d[0] * t, p[1] + d[1] * t)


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


def skeleton(poly):
    top = lerp(poly[0], poly[8], 0.5)
    foot = lerp(poly[1], poly[2], 0.5)
    branch = lerp(poly[4], poly[5], 0.5)
    d_long = (foot[0] - top[0], foot[1] - top[1])
    d_short = (poly[7][0] - poly[6][0], poly[7][1] - poly[6][1])
    return top, intersect(top, d_long, branch, d_short), foot, branch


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
    skeletons = []
    for poly in polys:
        skel = [((x - cx) / radius, (y - cy) / radius) for x, y in skeleton(poly)]
        skeletons.append(skel)
    skeletons.sort(key=lambda s: math.atan2(s[1][1], s[1][0]))
    return skeletons


def point_at(nodes, t):
    lengths = [dist(a, b) for a, b in pairwise(nodes)]
    target = max(0.0, min(1.0, t)) * sum(lengths)
    acc = 0.0
    for i, ((a, b), length) in enumerate(zip(pairwise(nodes), lengths, strict=True)):
        if acc + length >= target:
            return i, lerp(a, b, (target - acc) / length if length else 0)
        acc += length
    return len(nodes) - 2, nodes[-1]


def span(nodes, t0, t1):
    if t1 <= t0:
        return []
    i0, p0 = point_at(nodes, t0)
    i1, p1 = point_at(nodes, t1)
    return [p0, *nodes[i0 + 1 : i1 + 1], p1]


def params(nodes):
    lengths = [dist(a, b) for a, b in pairwise(nodes)]
    total = sum(lengths)
    acc, res = 0.0, []
    for length in [0.0, *lengths]:
        acc += length
        res.append(min(1.0, acc / total))
    return res


def render(skeletons, size, frame):
    s = size * SUPERSAMPLE
    scale = s * LOGO_SCALE
    line_w = max(1, round(2.2 * SUPERSAMPLE * size / 300))
    node_r = 2.2 * SUPERSAMPLE * size / 300
    lit_r = 4.2 * SUPERSAMPLE * size / 300
    ring_r = 15 * SUPERSAMPLE * size / 300
    ring_w = max(1, round(1.4 * SUPERSAMPLE * size / 300))
    img = Image.new("L", (s, s), 0)
    d = ImageDraw.Draw(img)

    def px(p):
        return (s / 2 + p[0] * scale, s / 2 + p[1] * scale)

    def dot(n, r, level):
        d.ellipse([n[0] - r, n[1] - r, n[0] + r, n[1] + r], fill=level)

    for i, skel in enumerate(skeletons):
        top, joint, foot, branch = (px(p) for p in skel)
        long = [top, joint, lerp(joint, foot, 0.5), foot]
        long_params = params(long)
        ja = long_params[1]
        tin = (frame - i * STEP) % PERIOD
        tout = (frame - OUT_AT - i * STEP) % PERIOD
        drawing = tin < OUT_AT
        if drawing:
            head, tail = ease(tin / DRAW), 0.0
        elif tout < DRAW:
            head, tail = 1.0, ease(tout / DRAW)
        else:
            head, tail = 0.0, 0.0
        short_head = ease((head - ja) / (1 - ja)) if head > ja else 0.0
        short_tail = ease((tail - ja) / (1 - ja)) if tail > ja else 0.0
        seg = span(long, tail, head)
        if len(seg) > 1:
            d.line(seg, fill=WHITE, width=line_w, joint="curve")
        seg = span([joint, branch], short_tail, short_head)
        if len(seg) > 1:
            d.line(seg, fill=WHITE, width=line_w)
        nodes = [
            (n, at, head, tail, at * DRAW)
            for n, at in zip(long, long_params, strict=True)
        ]
        nodes.append((branch, 1.0, short_head, short_tail, DRAW))
        for n, at, h, t, lit_at in nodes:
            on = h > 0 and h >= at and not (t > 0 and t >= at)
            if on and drawing:
                age = tin - lit_at
                dot(n, node_r + (lit_r - node_r) * ease(age / 6), WHITE)
                if 0 <= age < RING_FRAMES:
                    k = age / RING_FRAMES
                    r = lit_r + (ring_r - lit_r) * ease(k)
                    level = int(WHITE * (1 - k) ** 1.5)
                    d.ellipse(
                        [n[0] - r, n[1] - r, n[0] + r, n[1] + r],
                        outline=level,
                        width=ring_w,
                    )
            elif on:
                dot(n, lit_r, WHITE)
            else:
                dot(n, node_r, FAINT)
    return img.resize((size, size), Image.LANCZOS)


def main():
    svg, out = sys.argv[1], Path(sys.argv[2])
    skeletons = lambdas(svg)
    for name, size in (("1x", int(sys.argv[3])), ("2x", int(sys.argv[3]) * 2)):
        target = out / name
        target.mkdir(parents=True, exist_ok=True)
        for f in range(PERIOD):
            render(skeletons, size, f).save(target / f"progress-{f}.png", optimize=True)
    (out / "frames").write_text(str(PERIOD))


main()
