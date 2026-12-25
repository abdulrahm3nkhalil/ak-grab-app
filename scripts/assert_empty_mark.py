#!/usr/bin/env python3
"""Assert the empty library really shows the AK mark, in the frame.

The state this replaces was the upstream sad face: near-white ink on the dark background. So a
frame cannot be judged by "something is drawn there" - it has to be the mark's own colours. The
middle band of the screen is scanned for the mark's dim ink (ak_dim) and for the walking block's
accent (ak_yellow). The bottom strip is excluded on purpose, because the selected tab's label and
its indicator are accent-coloured too and would pass this on their own.

A missing frame and a frame without the mark are different failures, so the file is checked first
and a missing or stunted frame exits 2.
"""
import os, sys, zlib, struct

DIM = (0x87, 0x91, 0xB4)
YELLOW = (0xFF, 0xD2, 0x3F)
TOL = 24
BAND_TOP = 0.30
BAND_BOTTOM = 0.72


def read_png(path):
    if not os.path.exists(path):
        raise SystemExit('FRAME MISSING: %s was never written' % path)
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


def near(r, g, b, target):
    return abs(r - target[0]) <= TOL and abs(g - target[1]) <= TOL and abs(b - target[2]) <= TOL


def main():
    path, px_per_dp = sys.argv[1], float(sys.argv[2])
    if not os.path.exists(path):
        print('FRAME MISSING: %s was never written' % path)
        return 2
    if os.path.getsize(path) < 1000:
        print('FRAME UNREADABLE: %s is %d bytes' % (path, os.path.getsize(path)))
        return 2
    w, h, bpp, buf = read_png(path)
    print('frame: %s %dx%d' % (path, w, h))
    top, bottom = int(h * BAND_TOP), int(h * BAND_BOTTOM)
    dim = yellow = 0
    for y in range(top, bottom):
        row = y * w * bpp
        for x in range(w):
            o = row + x * bpp
            r, g, b = buf[o], buf[o + 1], buf[o + 2]
            if near(r, g, b, DIM):
                dim += 1
            elif near(r, g, b, YELLOW):
                yellow += 1
    print('mark ink in the middle band: %.1fdp2 of dim, %.1fdp2 of accent'
          % (dim / (px_per_dp ** 2), yellow / (px_per_dp ** 2)))
    if dim < int(200 * px_per_dp * px_per_dp):
        print('MARK MISSING: the middle band holds %.0f px of the mark\'s ink, less than 200dp2'
              % dim)
        return 1
    if yellow < 20:
        print('WALKER MISSING: no accent pixel in the middle band, so the loop is not drawn')
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
