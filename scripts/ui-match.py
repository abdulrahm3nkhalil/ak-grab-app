#!/usr/bin/env python3
"""Find the centre of the one node whose label matches, and say how it matched.

    python3 scripts/ui-match.py DUMP PATTERN

Prints "x y" for the best match. An exact label always wins over a label that merely contains the
words, because "Audio" is inside "Video with audio, best available" - a tap that took the first
containing match pressed the AUTO row, downloaded the whole file, and the case reported the audio row
working. When only a containing match exists it is used and a NOTE naming both the pattern and the
label goes to stderr, so a near-miss is visible in the log instead of being indistinguishable from a
clean hit.

Exit status 1 when nothing matched, so a caller can tell "no such row" from "tapped the wrong one".
"""
import re
import sys


def labels(data):
    for node in re.finditer(r"<node[^>]*>", data):
        tag = node.group(0)
        text = re.search(r'text="([^"]*)"', tag)
        desc = re.search(r'content-desc="([^"]*)"', tag)
        label = ((text.group(1) if text else "") + " " + (desc.group(1) if desc else "")).strip()
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        yield label, (x1 + x2) // 2, (y1 + y2) // 2


def main():
    if len(sys.argv) < 3:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    try:
        data = open(sys.argv[1], encoding="utf-8", errors="ignore").read()
    except OSError:
        return 1
    want = sys.argv[2].strip().lower()
    exact = None
    contains = None
    contains_label = ""
    for label, x, y in labels(data):
        low = label.lower()
        if low == want and exact is None:
            exact = (x, y)
        elif want in low and contains is None:
            contains = (x, y)
            contains_label = label
    if exact is not None:
        print("%d %d" % exact)
        return 0
    if contains is not None:
        print("%d %d" % contains)
        print(
            "NOTE: matched %r by substring, not exactly: %r" % (sys.argv[2], contains_label),
            file=sys.stderr,
        )
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
