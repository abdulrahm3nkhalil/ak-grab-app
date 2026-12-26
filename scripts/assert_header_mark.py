#!/usr/bin/env python3
"""The More screen's header: the app's own mark, and no red padlock.

The draft he installed opened the More tab on a 200dp red padlock with nothing under it - upstream's
ic_app_icon drawn where the app's mark belongs - and it read as an unlabelled error on the screen a
person opens to find their settings. A resource that no longer names that drawable is not a frame that
no longer draws it, so this reads the pixels of the top band of the More tab.

Standard library only, through pngframe: the runner has no Pillow, and a measurement that cannot start
is worse than no measurement.

Usage: assert_header_mark.py <png> [px-per-dp]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pngframe import read_png, pixel

# the padlock vector's own fill, #d43c3c, and the arrow drawn on it
PADLOCK = (0xd4, 0x3c, 0x3c)
# the mark's two colours: the yellow face and the orange shadow, from ak_mark.xml
MARK = [(0xff, 0xd2, 0x3f), (0xe8, 0x72, 0x2c)]
TOLERANCE = 24
MAX_PADLOCK_PX = 200      # anti-aliasing around a 36x25dp mark cannot produce this much red
MIN_MARK_PX = 40


def near(rgb, target, tol=TOLERANCE):
    return all(abs(a - b) <= tol for a, b in zip(rgb, target))


def main():
    path = sys.argv[1]
    w, h, bpp, px = read_png(path)
    # the header band: below the status bar, above the first row. The mark sits at the top centre.
    top = int(h * 0.06)
    bottom = int(h * 0.22)
    red = 0
    mark = 0
    for y in range(top, bottom, 2):
        for x in range(0, w, 2):
            r, g, b = pixel(px, bpp, w, x, y)[:3]
            if near((r, g, b), PADLOCK):
                red += 1
            elif any(near((r, g, b), m) for m in MARK):
                mark += 1
    print('HEADER red=%d mark=%d band=%d..%d of %dx%d' % (red, mark, top, bottom, w, h))
    if red > MAX_PADLOCK_PX:
        print('HEADER FAIL: the header still draws the red padlock')
        return 1
    if mark < MIN_MARK_PX:
        print('HEADER FAIL: the app mark is not in the header')
        return 1
    print('HEADER PASS: the mark is there and the padlock is gone')
    return 0


if __name__ == '__main__':
    sys.exit(main())
