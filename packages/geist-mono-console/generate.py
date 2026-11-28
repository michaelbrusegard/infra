import struct
import sys
import unicodedata

from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont

source, output, width, height, size = sys.argv[1], sys.argv[2], *map(int, sys.argv[3:6])
threshold = 100

ranges = [
    (0x20, 0x7E),
    (0xA0, 0xFF),
    (0x2010, 0x2027),
    (0x2190, 0x2193),
    (0x2500, 0x259F),
    (0x25A0, 0x25CF),
]
font = ImageFont.truetype(source, size)
ascent, descent = font.getmetrics()
baseline = (height - (ascent + descent)) // 2 + ascent


def lines(codepoint):
    """Arms of a plain box-drawing character as {direction: weight}, or None."""
    words = unicodedata.name(chr(codepoint), "").split()
    if (
        words[:2] != ["BOX", "DRAWINGS"]
        or len(words) < 4
        or words[2] not in ("LIGHT", "HEAVY", "DOUBLE")
    ):
        return None
    weight, rest = words[2], [w for w in words[3:] if w not in ("AND", "ARC")]
    directions = {
        "UP": ["up"],
        "DOWN": ["down"],
        "LEFT": ["left"],
        "RIGHT": ["right"],
        "VERTICAL": ["up", "down"],
        "HORIZONTAL": ["left", "right"],
    }
    if not rest or any(w not in directions for w in rest):
        return None
    return {d: weight for w in rest for d in directions[w]}


def draw_lines(arms):
    image = Image.new("L", (width, height), 0)
    draw = ImageDraw.Draw(image)
    cx, cy, gap = width // 2, height // 2, 3
    thick = {"LIGHT": 2, "HEAVY": 4}
    for direction, weight in arms.items():
        horizontal = direction in ("left", "right")
        if weight == "DOUBLE":
            centre, length = (cx, width) if horizontal else (cy, height)
            opposite = {"left": "right", "right": "left", "up": "down", "down": "up"}[
                direction
            ]
            for side in (-1, 1):
                across = (cy if horizontal else cx) + side * gap
                same = (
                    ("up" if side < 0 else "down")
                    if horizontal
                    else ("left" if side < 0 else "right")
                )
                other = (
                    ("down" if side < 0 else "up")
                    if horizontal
                    else ("right" if side < 0 else "left")
                )
                if same in arms:
                    reach = -gap
                elif opposite in arms:
                    reach = 0
                elif other in arms:
                    reach = gap
                else:
                    reach = 0
                a, b = (
                    (0, centre + reach)
                    if direction in ("left", "up")
                    else (centre - reach, length)
                )
                box = (
                    (a, across - 1, b, across)
                    if horizontal
                    else (across - 1, a, across, b)
                )
                draw.rectangle(box, fill=255)
        else:
            t = thick[weight]
            if horizontal:
                x0, x1 = (
                    (0, cx + t // 2 - 1)
                    if direction == "left"
                    else (cx - t // 2, width)
                )
                draw.rectangle((x0, cy - t // 2, x1, cy + t // 2 - 1), fill=255)
            else:
                y0, y1 = (
                    (0, cy + t // 2 - 1) if direction == "up" else (cy - t // 2, height)
                )
                draw.rectangle((cx - t // 2, y0, cx + t // 2 - 1, y1), fill=255)
    return image


def block(codepoint):
    image = Image.new("L", (width, height), 0)
    draw = ImageDraw.Draw(image)
    eighths = {
        0x2580: (0, 0, width, height // 2),
        0x2584: (0, height // 2, width, height),
        0x2588: (0, 0, width, height),
        0x258C: (0, 0, width // 2, height),
        0x2590: (width // 2, 0, width, height),
    }
    shades = {0x2591: 4, 0x2592: 2, 0x2593: 1}
    if codepoint in eighths:
        x0, y0, x1, y1 = eighths[codepoint]
        draw.rectangle((x0, y0, x1 - 1, y1 - 1), fill=255)
        return image
    if codepoint in shades:
        step = shades[codepoint]
        for y in range(height):
            for x in range(width):
                on = (
                    (x + y) % 2 == 0
                    if step == 2
                    else (
                        (x % 2 == 0 and y % 2 == 0)
                        if step == 4
                        else not (x % 2 == 1 and y % 2 == 1)
                    )
                )
                if on:
                    image.putpixel((x, y), 255)
        return image
    return None


characters_in_font = TTFont(source).getBestCmap()


def covered(codepoint):
    return (
        codepoint in characters_in_font
        or lines(codepoint) is not None
        or block(codepoint) is not None
    )


def render(codepoint):
    char = chr(codepoint)
    image = Image.new("L", (width, height), 0)
    arms = lines(codepoint)
    if arms:
        image = draw_lines(arms)
    elif block(codepoint):
        image = block(codepoint)
    else:
        advance = font.getlength(char)
        ImageDraw.Draw(image).text(
            ((width - advance) / 2, baseline), char, font=font, fill=255, anchor="ls"
        )
    pixels = image.load()
    rows = []
    for y in range(height):
        bits = 0
        for x in range(width):
            bits = bits << 1 | (pixels[x, y] >= threshold)
        rows.append(bits.to_bytes((width + 7) // 8, "big"))
    return b"".join(rows)


codepoints = [c for start, end in ranges for c in range(start, end + 1) if covered(c)]
glyphs = [render(c) for c in codepoints]
table = b"".join(chr(c).encode() + b"\xff" for c in codepoints)
header = struct.pack(
    "<IIIIIIII", 0x864AB572, 0, 32, 1, len(glyphs), len(glyphs[0]), height, width
)
with open(output, "wb") as f:
    f.write(header + b"".join(glyphs) + table)
print(f"{len(glyphs)} glyphs, {width}x{height}")
