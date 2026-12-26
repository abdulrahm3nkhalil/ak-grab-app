#!/usr/bin/env python3
"""Draw the notification card at the width the platform allows, so it can be judged before it is built.

The shade gives a decorated custom view 311.2dp of a 379.4dp row on API 34 (measured on
12-notif-downloading.png; docs/BUILD-NOTES.md has the numbers), and the render's card is 377dp. This
draws the card inside that width with the real strings at the real size, at 1:1 in the device's own
2.625 px/dp, so a frame of the drawing and a frame of the phone can be compared pixel for pixel.

    python3 scripts/card-mockup.py /tmp/out-dir

PIL is needed. Nothing here is used by the app.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

S = 2.625          # px per dp on the emulator: 1080 wide over 411.4dp
W = 1080
INK = (0xE9, 0xED, 0xF9)
DIM = (0x87, 0x91, 0xB4)
YELL = (0xFF, 0xD2, 0x3F)
CARD = (0x1A, 0x20, 0x33)
SHADE = (26, 27, 33)
ROW = (47, 48, 54)

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PIXEL = os.path.join(HERE, "app/src/main/res/font/ak_pixel_regular.ttf")
SANS = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"

CARD_W_DP = 311.2
ROW_W_DP = 379.4
COLUMN_DP = 68.2   # what the decorated template keeps at the left of the row
RING_DP = 40.0     # the render's 48dp, given 8dp to the text column
TITLE = "Big_Buck_Bunny_1080_10s_30MB"
PATH = "Saving to Movies / AK Grab"
PCT = "42%"
PCT_VALUE = 0.42


def dp(v):
    return int(round(v * S))


def fit_end(d, text, font, maxw):
    """Cut the end: right for a name, where the beginning identifies it."""
    if d.textlength(text, font=font) <= maxw:
        return text
    lo, hi = 0, len(text)
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if d.textlength(text[:mid] + "\u2026", font=font) <= maxw:
            lo = mid
        else:
            hi = mid - 1
    return text[:lo] + "\u2026"


def fit_tail(d, text, font, maxw):
    """Cut the start: a path says where it is going at its end, so the destination survives."""
    if d.textlength(text, font=font) <= maxw:
        return text
    for sep in ("/", " "):
        parts = text.split(sep)
        for k in range(len(parts) - 1, 0, -1):
            cand = "\u2026" + sep.join(parts[k:])
            if d.textlength(cand, font=font) <= maxw:
                return cand
    lo, hi = 0, len(text)
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if d.textlength("\u2026" + text[len(text) - mid:], font=font) <= maxw:
            lo = mid
        else:
            hi = mid - 1
    return "\u2026" + text[len(text) - lo:]


def render(scale, out, note):
    f_lab = ImageFont.truetype(PIXEL, max(1, int(dp(9) * scale)))
    f_tit = ImageFont.truetype(SANS, int(dp(13) * scale))
    f_path = ImageFont.truetype(SANS, int(dp(11) * scale))
    f_pct = ImageFont.truetype(PIXEL, max(1, int(dp(13) * scale)))
    f_sys = ImageFont.truetype(SANS, int(dp(12)))
    f_act = ImageFont.truetype(SANS, int(dp(13)))
    f_note = ImageFont.truetype(SANS, int(dp(10)))

    card_w, pad, gap = dp(CARD_W_DP), dp(12), dp(10)
    ring = dp(RING_DP)
    text_w = card_w - pad * 2 - ring - gap

    lab_h = f_lab.getbbox("AK GRAB")[3] + dp(3)
    tit_h = f_tit.getbbox("Ag")[3] + dp(4)
    path_h = f_path.getbbox("Ag")[3] + dp(2)
    content = lab_h + tit_h + path_h + dp(4)
    card_h = max(dp(74), content + dp(16))          # 74dp is the floor, not the height
    row_h = dp(42) + card_h + dp(52)

    img = Image.new("RGB", (W, dp(20) * 2 + row_h + dp(46)), SHADE)
    d = ImageDraw.Draw(img)

    row_x0, row_x1 = dp(16), W - dp(16)
    d.rounded_rectangle([row_x0, dp(20), row_x1, dp(20) + row_h], radius=dp(16), fill=ROW)

    hx, hy = row_x0 + dp(12), dp(32)
    d.ellipse([hx, hy, hx + dp(20), hy + dp(20)], fill=(0x2A, 0x30, 0x46))
    d.text((hx + dp(5), hy + dp(4)), "AK", font=ImageFont.truetype(PIXEL, int(dp(8))), fill=YELL)
    d.text((hx + dp(28), hy + dp(4)), "AK Grab  \u00b7  now", font=f_sys, fill=DIM)

    cx0 = row_x0 + dp(COLUMN_DP)
    cy0 = dp(62)
    d.rounded_rectangle([cx0, cy0, cx0 + card_w, cy0 + card_h], radius=dp(22), fill=CARD)

    rx = cx0 + pad
    ry = cy0 + (card_h - ring) // 2
    d.ellipse([rx, ry, rx + ring, ry + ring], outline=(0x3A, 0x44, 0x66), width=dp(3))
    d.arc([rx, ry, rx + ring, ry + ring], start=-90, end=-90 + 360 * PCT_VALUE, fill=YELL, width=dp(3))
    d.text((rx + dp(11), ry + dp(11)), "AK", font=ImageFont.truetype(PIXEL, int(dp(12))), fill=YELL)

    tx = rx + ring + gap
    y = cy0 + (card_h - content) // 2
    d.text((tx, y), "AK GRAB", font=f_lab, fill=DIM)
    pw = d.textlength(PCT, font=f_pct)
    d.text((cx0 + card_w - pad - pw, y - dp(1)), PCT, font=f_pct, fill=YELL)
    y += lab_h
    d.text((tx, y), fit_end(d, TITLE, f_tit, text_w), font=f_tit, fill=INK)
    y += tit_h
    d.text((tx, y), fit_tail(d, PATH, f_path, text_w), font=f_path, fill=DIM)

    by = cy0 + card_h + dp(14)
    d.rounded_rectangle([row_x0 + dp(12), by, row_x1 - dp(12), by + dp(3)], radius=dp(2), fill=(0x5A, 0x62, 0x7A))
    filled = int((row_x1 - row_x0 - dp(24)) * PCT_VALUE)
    d.rounded_rectangle([row_x0 + dp(12), by, row_x0 + dp(12) + filled, by + dp(3)], radius=dp(2), fill=YELL)
    ay = by + dp(20)
    d.text((row_x0 + dp(16), ay), "Pause", font=f_act, fill=INK)
    d.text((row_x0 + dp(16) + dp(84), ay), "Cancel", font=f_act, fill=INK)

    d.text((dp(16), img.height - dp(24)), note, font=f_note, fill=(120, 128, 150))
    img.save(out)
    print(out, img.size, "card", round(card_w / S, 1), "x", round(card_h / S, 1), "dp")


def main():
    out_dir = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(out_dir, exist_ok=True)
    render(1.0, os.path.join(out_dir, "card-311-100.png"),
           "card 311.2dp in a 379.4dp row, text at 100%")
    render(2.0, os.path.join(out_dir, "card-311-200.png"),
           "the same card at 200% text: it grows to 99.4dp, the ring stays 40dp")


if __name__ == "__main__":
    main()
