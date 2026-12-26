#!/usr/bin/env python3
"""The nav bar's unselected ink, read off the frame instead of trusted from the code.

The glass shipped with #B9C2DE written into its drawables and the frame still showed #CAC4D0, because
the platform was tinting the glyphs with Material's default and the labels were still using the old
dim colour. A resource that says the right thing is not a bar that draws the right thing, so this
reads the pixels: the bar's strip must carry the ink colour, and must not still carry a label's worth
of the old one.

Standard library only - the runner has no Pillow, and the first version of this script imported it and
produced no output at all, which the run then reported as the app failing.

Usage: assert_nav_ink.py <png> <px-per-dp> [expected-hex] [old-hex]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pngframe import read_png, pixel

BAR_DP = 92.0          # the strip cropped for the bar, tall enough to hold the glyphs and labels
TOLERANCE = 12         # per channel, for anti-aliasing
MIN_INK_PX = 500       # the labels and three glyphs, comfortably above this at 2.625 px/dp
# A label's worth of the old colour was 1078 px on the frame that shipped; the 194 px left on the
# fixed one are the anti-aliased edges between the new ink and the bar body, which pass through it.
# The test is that the old ink is no longer a label, not that no pixel of it exists.
MAX_OLD_PX = 400


def hex_rgb(value):
    value = value.lstrip('#')
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def count(px, bpp, width, height, target, tolerance, top=0):
    n = 0
    for y in range(top, height):
        for x in range(width):
            r, g, b = pixel(px, bpp, width, x, y)
            if abs(r - target[0]) <= tolerance and abs(g - target[1]) <= tolerance and abs(b - target[2]) <= tolerance:
                n += 1
    return n


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    path, ppd = argv[1], float(argv[2])
    wanted = hex_rgb(argv[3] if len(argv) > 3 else "#B9C2DE")
    old = hex_rgb(argv[4] if len(argv) > 4 else "#8791B4")
    if not os.path.exists(path):
        print("NAV INK FAIL: %s was never written" % path)
        return 2

    width, height, bpp, px = read_png(path)
    top = max(0, int(height - BAR_DP * ppd))

    ink = count(px, bpp, width, height, wanted, TOLERANCE, top=top)
    # the strip starts at row `top`, so count against a view that begins there
    stale = 0
    for y in range(top, height):
        for x in range(width):
            r, g, b = pixel(px, bpp, width, x, y)
            if abs(r - old[0]) <= TOLERANCE and abs(g - old[1]) <= TOLERANCE and abs(b - old[2]) <= TOLERANCE:
                stale += 1

    print("NAV INK: %s ink=#%02X%02X%02X pixels=%d (%.0f dp2)  old=#%02X%02X%02X pixels=%d"
          % (path, wanted[0], wanted[1], wanted[2], ink, ink / (ppd * ppd), old[0], old[1], old[2], stale))

    if ink < MIN_INK_PX:
        print("NAV INK FAIL: the bar does not carry the ink colour on the frame")
        return 1
    if stale > MAX_OLD_PX:
        print("NAV INK FAIL: the old dim ink is still on the bar")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
