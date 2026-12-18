#!/usr/bin/env python3
"""Writes the hand-tuned small app icons (data/icons/{16,24,32,48,64}.svg).

The 128px master (data/icons/128.svg) is drawn by hand. Scaling it down makes mush, so each
small size drops detail, snaps to the pixel grid and trades the soft shadow for a hairline edge,
as the elementary icon guidelines ask. Same paper sheet as Quill and Cellmere, in Lectern's red.
"""
import os

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "icons")
RED, DARK, TINT, GREY = "#cf4033", "#8f2a22", "#f3b9b2", "#c9b6b3"


def sheet(x, y, w, h, r, fold, edge):
    d = (f"M{x+r} {y}h{w-r-fold}l{fold} {fold}v{h-fold-r}a{r} {r} 0 0 1-{r} {r}H{x+r}"
         f"a{r} {r} 0 0 1-{r}-{r}V{y+r}a{r} {r} 0 0 1 {r}-{r}z")
    return (f'  <path d="{d}" fill="#fbf3f2" stroke="#000" stroke-opacity="{edge}" stroke-width="1" paint-order="stroke"/>\n'
            f'  <path d="M{x+w-fold} {y}v{fold-1}a1 1 0 0 0 1 1h{fold-1}z" fill="#ead0cd"/>')


def rect(x, y, w, h, fill, rx=0, stroke=None):
    outline = f' stroke="{stroke}" stroke-width="1" paint-order="stroke"' if stroke else ""
    return f'  <rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}"{outline}/>'


def card(x, y, w, h, bar_w, bar_h, lines=()):
    """The 16:9 slide: a white card with a red title bar and optional grey text lines."""
    parts = [rect(x, y, w, h, "#fff", 1, "#e0b4af"), rect(x + 3, y + 3, bar_w, bar_h, RED, 0.5)]
    parts += [rect(x + 3, y + oy, lw, 1, GREY) for oy, lw in lines]
    return parts


def badge(cx, cy, r, tri):
    """Red play badge with a white ring, overlapping the sheet's corner."""
    t = tri
    return [f'  <circle cx="{cx}" cy="{cy}" r="{r}" fill="{RED}" stroke="#fff" stroke-width="1"/>',
            f'  <path d="M{cx-t*0.4} {cy-t*0.6}l{t} {t*0.6}l-{t} {t*0.6}z" fill="#fff"/>']


ICONS = {
    64: [sheet(11, 5, 41, 54, 3, 13, 0.25), *card(15, 20, 33, 19, 13, 3, [(9, 17), (13, 12)]),
         rect(16, 44, 26, 2, GREY), rect(16, 49, 18, 2, GREY), *badge(46, 48, 11, 12)],
    48: [sheet(8, 4, 31, 40, 2.5, 10, 0.25), *card(11, 15, 25, 14, 10, 3, [(8, 13)]),
         rect(12, 33, 18, 2, GREY), *badge(34, 36, 8, 9)],
    32: [sheet(6, 2.5, 20, 27, 2, 7, 0.3), *card(8, 10, 16, 9, 6, 2),
         rect(9, 22, 10, 1, GREY), *badge(22, 23, 6, 6)],
    24: [sheet(4.5, 1.5, 15, 21, 1.5, 5, 0.3), rect(6.5, 8.5, 11, 6, "#fff", 0.5, "#e0b4af"),
         rect(8, 10, 5, 2, RED), *badge(17, 17.5, 4.5, 4)],
    16: [sheet(3.5, 1.5, 9, 13, 1, 3, 0.35), rect(5, 6, 6, 3, RED), *badge(11.5, 11.5, 3.5, 3)],
}

for size, parts in ICONS.items():
    body = "\n".join(parts)
    with open(os.path.join(OUT, f"{size}.svg"), "w") as f:
        f.write(f'<?xml version="1.0" encoding="UTF-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" '
                f'width="{size}" height="{size}" viewBox="0 0 {size} {size}">\n{body}\n</svg>\n')
    print("wrote", size)
