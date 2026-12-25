#!/usr/bin/env python3
"""The last row of a scrolling screen stays clear of the nav bar.

The 200% frame showed a queue card running under the bar with no gap, so the three scrolling tabs got
a 72dp bottom inset. A layout attribute is not a proof: the screen has to have content in it, be
scrolled to its end, and the frame has to show the gap. This measures the gap on the frame.

Usage: assert_bottom_inset.py <png> <px-per-dp> [min-gap-dp]
Exit 0 when the lowest content above the bar clears it by at least the minimum.
"""
import sys
from PIL import Image

MIN_GAP_DP = 8.0        # the nav's own 64dp plus the 8dp of air the layout adds
BAR_COLOUR = (15, 20, 36)
BG_COLOUR = (11, 14, 23)
TOLERANCE = 8


def near(pixel, target, tolerance=TOLERANCE):
    return all(abs(pixel[i] - target[i]) <= tolerance for i in range(3))


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    path, ppd = argv[1], float(argv[2])
    min_gap = float(argv[3]) if len(argv) > 3 else MIN_GAP_DP

    image = Image.open(path).convert("RGB")
    width, height = image.size
    pixels = image.load()

    # the bar is the run of its own colour at the bottom of the frame
    bar_top = None
    for y in range(height - 1, 0, -1):
        row = [pixels[x, y] for x in range(0, width, 7)]
        if sum(1 for p in row if near(p, BAR_COLOUR)) / len(row) < 0.5:
            bar_top = y + 1
            break
    if bar_top is None or bar_top >= height:
        print("BOTTOM INSET FAIL: no nav bar found in %s" % path)
        return 1

    lowest = 0
    for y in range(bar_top - 1, 0, -1):
        row = [pixels[x, y] for x in range(0, width, 3)]
        ink = sum(1 for p in row if not near(p, BG_COLOUR, 8))
        if ink > 3:
            lowest = y
            break

    gap = (bar_top - lowest) / ppd
    print("BOTTOM INSET: %s barTop=%d lowestContent=%d gap=%.1f dp (min %.1f)"
          % (path, bar_top, lowest, gap, min_gap))
    if lowest == 0:
        print("BOTTOM INSET FAIL: nothing above the bar to measure")
        return 1
    if gap + 0.6 < min_gap:      # half a pixel of anti-aliasing is not a defect
        print("BOTTOM INSET FAIL: the last row does not clear the bar")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
