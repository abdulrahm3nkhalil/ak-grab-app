#!/usr/bin/env python3
"""The app's two sounds, generated rather than downloaded.

Eight-bit is a shape, not a genre: a square wave with a hard attack and a short decay. These are
written as plain WAVs at 22050 Hz so they stay small and stay the same file every time this runs -
a sound that comes from a sample library is a licensing question nobody needs at release.

The pair matches the two moments in the app that actually mean something:
  ak_key.wav    the press that queues a download - 45 ms, one square blip, gone before the tap ends
  ak_stamp.wav  a download finishing - two rising notes, 200 ms, the same "stamped" feeling as the
                check that lands on a finished row

Usage: make-sounds.py [repo-root]
"""
import math
import os
import struct
import sys
import wave

RATE = 22050


def square(freq, ms, volume=0.32, decay=True):
    frames = int(RATE * ms / 1000.0)
    out = []
    for i in range(frames):
        t = i / float(RATE)
        wave_value = 1.0 if math.sin(2 * math.pi * freq * t) >= 0 else -1.0
        envelope = (1.0 - i / float(frames)) if decay else 1.0
        # 4 ms fade in so the attack does not click the speaker
        if i < RATE * 0.004:
            envelope *= i / (RATE * 0.004)
        out.append(int(max(-1.0, min(1.0, wave_value * envelope * volume)) * 32767))
    return out


def write(path, frames):
    with wave.open(path, "w") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(RATE)
        handle.writeframes(b"".join(struct.pack("<h", f) for f in frames))


def main(argv):
    root = argv[1] if len(argv) > 1 else "."
    raw = os.path.join(root, "app", "src", "main", "res", "raw")
    os.makedirs(raw, exist_ok=True)

    key = square(880, 45)
    write(os.path.join(raw, "ak_key.wav"), key)

    stamp = square(660, 90) + square(990, 110)
    write(os.path.join(raw, "ak_stamp.wav"), stamp)

    for name in ("ak_key.wav", "ak_stamp.wav"):
        path = os.path.join(raw, name)
        print("%s %d bytes" % (path, os.path.getsize(path)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
