#!/usr/bin/env python3
"""Assert the tab indicator is really in the screenshot.

The log line that said the indicator was placed let it pass three runs while no pixel of it was on
the screen, so the frame is the test now: this reads the PNG itself and looks for a horizontal run of
the accent colour at least 25dp wide in the bottom strip. A tab label cannot produce that - "Home"
is about 15dp wide - and the bar is 33dp.
"""
import os, sys, zlib, struct

YELLOW = (255, 210, 63)
TOL = 26
STRIP_DP = 90.0


def read_png(path):
    if not os.path.exists(path):
        raise SystemExit('FRAME MISSING: %s was never written' % path)
    data = open(path, 'rb').read()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise SystemExit('not a png: %s' % path)
    pos, idat, w, h, depth, ctype = 8, b'', 0, 0, 0, 0
    while pos < len(data):
        (length,) = struct.unpack('>I', data[pos:pos + 4])
        ctype_tag = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        if ctype_tag == b'IHDR':
            w, h, depth, ctype = struct.unpack('>IIBB', chunk[:10])
        elif ctype_tag == b'IDAT':
            idat += chunk
        elif ctype_tag == b'IEND':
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
    path, px_per_dp = sys.argv[1], float(sys.argv[2])
    # A frame that was never taken and a frame with no band in it are different failures, and
    # they were reported as the same one: on 6074245 the assertion ran before the screenshot
    # existed and the run said "the tab indicator is not in the frame". The file is checked
    # first, and a missing or stunted frame exits 2 so the caller can say which it was.
    if not os.path.exists(path):
        print('FRAME MISSING: %s was never written' % path)
        return 2
    if os.path.getsize(path) < 1000:
        print('FRAME UNREADABLE: %s is %d bytes' % (path, os.path.getsize(path)))
        return 2
    w, h, bpp, buf = read_png(path)
    print('frame: %s %dx%d (%.0fdp tall)' % (path, w, h, h / px_per_dp))
    min_run = int(25 * px_per_dp)
    top = h - int(STRIP_DP * px_per_dp)
    best, best_y = 0, -1
    for y in range(max(0, top), h):
        run = 0
        row = y * w * bpp
        for x in range(w):
            o = row + x * bpp
            r, g, b = buf[o], buf[o + 1], buf[o + 2]
            if abs(r - YELLOW[0]) <= TOL and abs(g - YELLOW[1]) <= TOL and abs(b - YELLOW[2]) <= TOL:
                run += 1
                if run > best:
                    best, best_y = run, y
            else:
                run = 0
    print('longest accent run in the bottom strip: %.1fdp at y=%.1fdp' % (best / px_per_dp, best_y / px_per_dp))
    if best < min_run:
        print('INDICATOR MISSING: no accent run of %.0fdp or more in the bottom strip' % (min_run / px_per_dp))
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
