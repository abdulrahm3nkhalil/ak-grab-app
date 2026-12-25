#!/usr/bin/env python3
"""Measure a card in a frame and compare it with the render's own numbers.

The renders give a card's width and height in dp; the device draws the same card at its own density.
This finds the panel-coloured block in the frame (ak_panel, more than 30% of the rows/columns) and
prints what it measured beside what the render says, so a mismatch is a number and not an opinion.

    assert_card_frame.py <png> <px per dp> <expected width dp> <expected height dp> <tolerance dp>
"""
import sys
import numpy as np
from PIL import Image

PANEL = (0x17, 0x1D, 0x31)
TOL = 10


def main():
    path, ppd, want_w, want_h, tol = (sys.argv[1], float(sys.argv[2]),
                                      float(sys.argv[3]), float(sys.argv[4]), float(sys.argv[5]))
    a = np.array(Image.open(path).convert('RGB')).astype(int)
    h, w, _ = a.shape
    m = ((np.abs(a[:, :, 0] - PANEL[0]) <= TOL) &
         (np.abs(a[:, :, 1] - PANEL[1]) <= TOL) &
         (np.abs(a[:, :, 2] - PANEL[2]) <= TOL))
    rows = np.where(m.sum(axis=1) > w * 0.3)[0]
    cols = np.where(m.sum(axis=0) > 30)[0]
    if not len(rows) or not len(cols):
        print('CARD MISSING: no panel-coloured block in %s' % path)
        return 1
    width = (cols.max() - cols.min() + 1) / ppd
    height = (rows.max() - rows.min() + 1) / ppd
    print('card: %.1f x %.1fdp at (%d,%d); render says %.1f x %.1fdp'
          % (width, height, cols.min(), rows.min(), want_w, want_h))
    bad = False
    if abs(width - want_w) > tol:
        print('CARD WIDTH: %.1fdp against the render\'s %.1fdp (tolerance %.1f)' % (width, want_w, tol))
        bad = True
    if abs(height - want_h) > tol:
        print('CARD HEIGHT: %.1fdp against the render\'s %.1fdp (tolerance %.1f)' % (height, want_h, tol))
        bad = True
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
