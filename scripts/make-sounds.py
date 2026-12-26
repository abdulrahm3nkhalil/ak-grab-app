#!/usr/bin/env python3
"""The app's four sounds, generated rather than downloaded.

Eight-bit is a shape, not a genre. These are square waves with a rounded edge - a square mixed with a
little sine so the top of the wave is not a razor - a soft attack and an exponential decay, written as
plain 16-bit WAVs at 22050 Hz so they stay small, stay the same file every time this runs, and come
from no sample library that would need a licence at release.

What each one is for:
  ak_tap.wav    moving between screens - 22 ms, quiet, the smallest thing that still reads as a press
  ak_key.wav    the press that queues a download - 45 ms, one blip, gone before the tap ends
  ak_stamp.wav  a download finishing - two rising notes, the same "stamped" feeling as the check
  ak_error.wav  something refused or failed - two falling notes, low, short, not a klaxon

The first version of this file wrote a hard square with a linear fade, which is why the sounds were
described as thin: a square at 880 Hz with no body is a click. Each note here is two voices a fifth
apart with the second at a third of the level, which gives it weight without making it louder.

Usage: make-sounds.py [repo-root]
"""
import math
import os
import struct
import sys
import wave

RATE = 22050
ATTACK_MS = 6.0


def voice(freq, seconds, volume, decay_power=2.0):
    """One note: a square rounded with a sine, an attack that does not click, and an exponential tail."""
    frames = int(RATE * seconds)
    out = []
    for i in range(frames):
        t = i / float(RATE)
        phase = 2.0 * math.pi * freq * t
        square = 1.0 if math.sin(phase) >= 0 else -1.0
        # 30% sine under the square: the wave keeps its corners but stops being a buzz
        sample = 0.7 * square + 0.3 * math.sin(phase)
        progress = i / float(frames)
        envelope = (1.0 - progress) ** decay_power
        attack = RATE * ATTACK_MS / 1000.0
        if i < attack:
            envelope *= i / attack
        out.append(sample * envelope * volume)
    return out


def note(freq, ms, volume=0.30, decay_power=2.0, fifth=0.33):
    main = voice(freq, ms / 1000.0, volume, decay_power)
    # a fifth above at a third of the level: body, not brightness
    upper = voice(freq * 1.5, ms / 1000.0, volume * fifth, decay_power)
    return [a + b for a, b in zip(main, upper)]


def silence(ms):
    return [0.0] * int(RATE * ms / 1000.0)


def mix(*parts):
    length = max(len(p) for p in parts)
    out = [0.0] * length
    for part in parts:
        for i, value in enumerate(part):
            out[i] += value
    return out


def write(path, samples):
    peak = max(1e-9, max(abs(s) for s in samples))
    # normalise to 0.89 of full scale: loud enough to hear on a phone speaker, never clipping
    gain = 0.89 / peak if peak > 0.89 else 1.0
    frames = b"".join(struct.pack("<h", int(max(-1.0, min(1.0, s * gain)) * 32767)) for s in samples)
    with wave.open(path, "w") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(RATE)
        handle.writeframes(frames)


def main(argv):
    root = argv[1] if len(argv) > 1 else "."
    raw = os.path.join(root, "app", "src", "main", "res", "raw")
    os.makedirs(raw, exist_ok=True)

    tap = note(1180, 22, volume=0.16, decay_power=3.0)
    key = note(880, 45, volume=0.26, decay_power=2.2)
    stamp = note(660, 90, volume=0.30) + note(990, 120, volume=0.30)
    error = note(330, 90, volume=0.28, decay_power=1.8) + note(247, 130, volume=0.28, decay_power=1.8)

    for name, samples in (("ak_tap.wav", tap), ("ak_key.wav", key),
                          ("ak_stamp.wav", stamp), ("ak_error.wav", error)):
        path = os.path.join(raw, name)
        write(path, samples)
        print("%s %d bytes %d ms" % (path, os.path.getsize(path), len(samples) * 1000 // RATE))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
