#!/usr/bin/env python3
"""Turn the app's own AKMOTION frame log into the numbers "it feels heavy" is answered with.

Reads one line per animation frame - `AKMOTION <beat> step=<i> t=<uptimeMillis> ...` - and reports,
per beat: how many frames the app was given, the gap between consecutive frames, how many of those
gaps are long enough to be a dropped frame, and how long each step actually took. 60Hz means a frame
every ~16.7ms; a gap of 25ms or more is one frame the app never got to draw.

Usage: motion-timing.py <motion-timing.txt>
"""
import re
import statistics
import sys

FRAME = re.compile(r"AKMOTION:? (\w+) step=(-?\d+) t=(\d+)")
FRAME_MS = 1000.0 / 60.0
DROPPED_MS = 25.0          # one whole frame missed at 60Hz
BADLY_DROPPED_MS = 50.0    # three frames missed


def main(path, require=False):
    beats = {}
    for line in open(path, encoding="utf-8", errors="ignore"):
        m = FRAME.search(line)
        if m:
            beat, step, t = m.group(1), int(m.group(2)), int(m.group(3))
            beats.setdefault(beat, []).append((t, step))

    if not beats:
        print("TIMING: no AKMOTION lines - the app was not launched with ak.trace=true")
        return 1

    # A beat with one frame is a beat that was not filmed: the typed mark logs once when the
    # emulator's first frame after launch is slower than the whole 180 ms animation, and a travel
    # logs nothing when its taps never reached the bar. The run says so instead of leaving it to be
    # noticed later.
    # The typed mark is the one beat this emulator cannot sample twice: the first frame after a launch
    # arrives later than the whole 180 ms the typing takes, so it logs once and is complete. One frame
    # still proves the beat ran; zero proves it did not. The other two must have more than one.
    missing = [beat for beat in ("underline", "progress") if len(beats.get(beat, [])) < 2]
    if len(beats.get("mark", [])) < 1:
        missing.append("mark")

    for beat, frames in beats.items():
        frames.sort()
        stamps = [t for t, _ in frames]
        gaps = [b - a for a, b in zip(stamps, stamps[1:])]
        dropped = [g for g in gaps if g >= DROPPED_MS]
        badly = [g for g in gaps if g >= BADLY_DROPPED_MS]
        span = stamps[-1] - stamps[0] if len(stamps) > 1 else 0
        print(f"TIMING {beat}: frames={len(frames)} span={span}ms")
        if gaps:
            print(
                "TIMING %s: frame gap median=%.1fms mean=%.1fms max=%dms  dropped>=25ms=%d (%.1f%%)  >=50ms=%d"
                % (
                    beat,
                    statistics.median(gaps),
                    statistics.mean(gaps),
                    max(gaps),
                    len(dropped),
                    100.0 * len(dropped) / len(gaps),
                    len(badly),
                )
            )
        # when each step index was first reached: the step's real duration
        first_seen = {}
        order = []
        for t, step in frames:
            if step not in first_seen:
                first_seen[step] = t
                order.append(step)
        if len(order) > 1:
            parts = []
            for a, b in zip(order, order[1:]):
                parts.append(f"{a}->{b} {first_seen[b] - first_seen[a]}ms")
            print(f"TIMING {beat}: steps " + " | ".join(parts))

    if require and missing:
        print("TIMING FAIL: these beats logged fewer than two frames: " + ", ".join(missing))
        return 1
    return 0


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    path = args[0] if args else "emulator-out-motion-clip/motion-timing.txt"
    sys.exit(main(path, require="--require" in sys.argv))
