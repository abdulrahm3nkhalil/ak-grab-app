#!/usr/bin/env python3
"""Measure a card in a frame and compare it with the render's own numbers.

The renders give a card's width and height in dp; the device draws the same card at its own density.
This finds the panel-coloured block in the frame (ak_panel, across more than 30% of the rows and
some of the columns) and prints what it measured beside what the render says, so a mismatch is a
number and not an opinion.

    assert_card_frame.py <png> <px per dp> <expected width dp> <expected height dp> <tolerance dp>

Standard library only: the CI runner has no numpy, and a measurement that cannot run is worse than
no measurement at all - it reported two screens as mismatched when the truth was that the script
never started.
"""
import os
import struct
import sys
import zlib

PANEL = (0x17, 0x1D, 0x31)
TOL = 10


def read_png(path):
    data = open(path, 'rb').read()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise SystemExit('not a png: %s' % path)
    pos, idat, w, h, depth, ctype = 8, b'', 0, 0, 0, 0
    while pos < len(data):
        (length,) = struct.unpack('>I', data[pos:pos + 4])
        tag = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        if tag == b'IHDR':
            w, h, depth, ctype = struct.unpack('>IIBB', chunk[:10])
        elif tag == b'IDAT':
            idat += chunk
        elif tag == b'IEND':
            break
        pos += 12 + length
    if depth != 8 or ctype not in (2, 6):
        raise SystemExit('unsupported png: depth %d type %d' % (depth, ctype))
    bpp = 3 if ctype == 2 else 4
    raw = zlib.decompress(idat)
    stride = w * bpp
    out = bytearray(h * stride)
    prev = bytearray(stride)
    i = 0
    for y in range(h):
        f = raw[i]; i += 1
        line = bytearray(raw[i:i + stride]); i += stride
        if f == 1:
            for x in range(bpp, stride):
                line[x] = (line[x] + line[x - bpp]) & 0xFF
        elif f == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 0xFF
        elif f == 3:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                line[x] = (line[x] + ((a + prev[x]) >> 1)) & 0xFF
        elif f == 4:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                b = prev[x]
                c = prev[x - bpp] if x >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 0xFF
        out[y * stride:(y + 1) * stride] = line
        prev = line
    return w, h, bpp, out


def main():
    path, ppd, want_w, want_h, tol = (sys.argv[1], float(sys.argv[2]),
                                      float(sys.argv[3]), float(sys.argv[4]), float(sys.argv[5]))
    if not os.path.exists(path):
        print('FRAME MISSING: %s was never written' % path)
        return 2
    w, h, bpp, buf = read_png(path)
    row_hits = [0] * h
    col_hits = [0] * w
    for y in range(h):
        base = y * w * bpp
        for x in range(w):
            o = base + x * bpp
            if (abs(buf[o] - PANEL[0]) <= TOL and abs(buf[o + 1] - PANEL[1]) <= TOL
                    and abs(buf[o + 2] - PANEL[2]) <= TOL):
                row_hits[y] += 1
                col_hits[x] += 1
    rows = [y for y in range(h) if row_hits[y] > w * 0.3]
    cols = [x for x in range(w) if col_hits[x] > 30]
    if not rows or not cols:
        print('CARD MISSING: no panel-coloured block in %s' % path)
        return 1
    width = (max(cols) - min(cols) + 1) / ppd
    height = (max(rows) - min(rows) + 1) / ppd
    print('card: %.1f x %.1fdp at (%d,%d); render says %.1f x %.1fdp'
          % (width, height, min(cols), min(rows), want_w, want_h))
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
