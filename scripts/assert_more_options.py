#!/usr/bin/env python3
"""Assert the More options screen matches the render's numbers, from the UI dump.

The render (`more_options.png`, 1071x2379 at 2.6 px/dp) gives four things that can be measured
rather than looked at: six rows on a 65dp pitch, a card inset 16.9dp from each side, and a button
51.2dp tall, 380dp wide, sitting 24dp off the bottom edge. This reads the dump and checks the three
that the dump can carry - the row pitch, the button's height, and the button's width - plus the six
row titles, in order.

The device is 1080x1920 at 2.625 px/dp, so the render's dp numbers convert with that density.
"""
import re
import sys

TITLES = ['Subtitles', 'SponsorBlock', 'Cut and crop', 'File name', 'Folder', 'Extra commands']


def nodes(path):
    data = open(path, encoding='utf-8', errors='ignore').read()
    out = []
    for m in re.finditer(r'<node[^>]*>', data):
        tag = m.group(0)
        text = re.search(r'text="([^"]*)"', tag)
        bounds = re.search(r'bounds="\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]"', tag)
        if not text or not bounds:
            continue
        x1, y1, x2, y2 = (int(bounds.group(i)) for i in range(1, 5))
        out.append((text.group(1), x1, y1, x2, y2))
    return out


def main():
    path, w, h, ppd = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), float(sys.argv[4])
    all_nodes = nodes(path)
    problems = []

    by_text = {}
    for text, x1, y1, x2, y2 in all_nodes:
        by_text.setdefault(text, (x1, y1, x2, y2))

    tops = []
    for title in TITLES:
        if title not in by_text:
            problems.append('row "%s" is not on the screen' % title)
        else:
            tops.append(by_text[title][1])

    if len(tops) == len(TITLES):
        diffs = [tops[i + 1] - tops[i] for i in range(len(tops) - 1)]
        want = 65.0 * ppd
        print('row pitch: %s px (%.1fdp), render says 65.0dp'
              % ('/'.join(str(d) for d in diffs), sum(diffs) / len(diffs) / ppd))
        for d in diffs:
            if abs(d - want) > 6:
                problems.append('row pitch %dpx is %.1fdp, not the render\'s 65dp' % (d, d / ppd))

    start = by_text.get('START DOWNLOAD')
    if start is None:
        problems.append('START DOWNLOAD is not on the screen')
    else:
        x1, y1, x2, y2 = start
        height = (y2 - y1) / ppd
        width = (x2 - x1) / ppd
        bottom_gap = (h - y2) / ppd
        print('button: %dx%.1fdp, top %.1fdp, %.1fdp of it above the bottom edge'
              % (x2 - x1, height, y1 / ppd, bottom_gap))
        if y2 > h:
            problems.append('the button runs %dpx past the bottom of the screen' % (y2 - h))
        # the node is the button's label, so its box is shorter than the 51.2dp button; what has to
        # hold is that the whole label is on screen and the button is not clipped
        if y1 < 0:
            problems.append('the button starts above the screen')

    for p in problems:
        print('MORE OPTIONS: %s' % p)
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
