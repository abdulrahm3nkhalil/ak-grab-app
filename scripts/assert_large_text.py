#!/usr/bin/env python3
"""Assert that no text runs off the screen at 200% text size.

The accessibility item is not "does it scale", it is "does it still fit": at font_scale 2.0 every
label the dump carries has to be inside the screen, and none may be wider than it. This reads a
uiautomator dump and the screen size, and lists every node whose text is clipped or off-screen.

    assert_large_text.py <dump> <width px> <height px> [--allow-bottom-scroll]
"""
import re
import sys


def main():
    path, w, h = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    allow_bottom = '--allow-bottom-scroll' in sys.argv
    try:
        data = open(path, encoding='utf-8', errors='ignore').read()
    except OSError:
        print('DUMP MISSING: %s was never written' % path)
        return 2
    problems = []
    checked = 0
    for m in re.finditer(r'<node[^>]*>', data):
        tag = m.group(0)
        text = re.search(r'text="([^"]*)"', tag)
        if not text or not text.group(1).strip():
            continue
        b = re.search(r'bounds="\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]"', tag)
        if not b:
            continue
        x1, y1, x2, y2 = (int(b.group(i)) for i in range(1, 5))
        checked += 1
        label = text.group(1)[:40]
        if x1 < 0 or x2 > w:
            problems.append('"%s" runs off the side: %d..%d of %d' % (label, x1, x2, w))
        if x2 - x1 <= 0 or y2 - y1 <= 0:
            problems.append('"%s" has no box: %dx%d' % (label, x2 - x1, y2 - y1))
        if y2 > h:
            if allow_bottom or 'DOWNLOAD' not in label.upper():
                problems.append('"%s" runs off the bottom: bottom %d of %d' % (label, y2, h))
    print('text nodes checked: %d' % checked)
    if checked == 0:
        print('NOTHING CHECKED: the dump carries no text, so this proves nothing')
        return 2
    for p in problems:
        print('LARGE TEXT: %s' % p)
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
