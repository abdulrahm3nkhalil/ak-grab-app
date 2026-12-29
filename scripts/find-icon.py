"""Where the app's icon is, and where the card's two actions are, read off a frame.

The launcher's home screen exposes nothing to uiautomator for its icons - every node on it has an
empty text and an empty content-desc - so the first run long-pressed whatever the drawer had and got
the drawer's own App info menu instead of the shortcut menu. The icon is found by its colour
instead: the mark is the app's yellow on a dark disc, and there is one of them on the home screen.

The card's action row is inside a RemoteViews, and a shade dump does not always carry it, so its two
tap points are read off the card's own fill: the row sits at the bottom of the card, split in half.
"""
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pngframe import read_png, pixel

APP_YELLOW = (255, 210, 63)      # ak_yellow, the mark
CARD_FILL = (26, 32, 51)         # bg_ak_notif_card


def close(c, target, tol):
    return abs(c[0] - target[0]) <= tol and abs(c[1] - target[1]) <= tol and abs(c[2] - target[2]) <= tol


def find_icon(path):
    w, h, bpp, pixels = read_png(path)
    xs, ys = [], []
    for y in range(int(h * 0.55), h):
        for x in range(0, w, 2):
            c = pixel(pixels, bpp, w, x, y)
            if close(c, APP_YELLOW, 26):
                xs.append(x)
                ys.append(y)
    if len(xs) < 12:
        return None
    xs.sort()
    ys.sort()
    return xs[len(xs) // 2], ys[len(ys) // 2], len(xs)


def find_card_actions(path):
    w, h, bpp, pixels = read_png(path)
    xs, ys = [], []
    for y in range(0, int(h * 0.75)):
        for x in range(0, w, 2):
            c = pixel(pixels, bpp, w, x, y)
            if close(c, CARD_FILL, 6):
                xs.append(x)
                ys.append(y)
    if len(xs) < 200:
        return None
    x0, x1 = min(xs), max(xs)
    y1 = max(ys)
    return (
        x0 + (x1 - x0) // 4, y1 - 28,
        x0 + (x1 - x0) * 3 // 4, y1 - 28,
    )


if __name__ == "__main__":
    mode, path = sys.argv[1], sys.argv[2]
    if mode == "icon":
        found = find_icon(path)
        if found:
            print(found[0], found[1])
            sys.exit(0)
        sys.exit(1)
    if mode == "actions":
        found = find_card_actions(path)
        if found:
            print(*found)
            sys.exit(0)
        sys.exit(1)
    raise SystemExit("usage: find-icon.py icon|actions <png>")
