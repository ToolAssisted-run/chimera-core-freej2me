#!/usr/bin/env python3
"""The tempo the core plays a MIDI file at (chimera#730).

tempo.py SOUND [FROM_SECONDS]

SOUND is a runner's --aud-out: 16-bit stereo samples at 44100 a second.
It finds where each note of the tempo MIDlet's tune starts (the sound
rising out of silence) and prints, for the notes after FROM_SECONDS
(default 2), the time between one note and the next, then a line

    slow N MEDIAN fast N MEDIAN

with the middle gap (the median) of the notes 0.5 s apart (120 beats a
minute) and of those 0.3 s apart (200 beats a minute) as played. The gaps
fall in two groups, split half way between the shortest and the longest;
the median leaves out the gap across the loop's end, where the player
starts again.
SPDX-License-Identifier: MIT
"""
import struct
import sys

RATE = 44100
WINDOW = 441          # 10 ms


def main():
    data = open(sys.argv[1], "rb").read()
    start = float(sys.argv[2]) if len(sys.argv) > 2 else 2.0
    n = len(data) // 4
    samples = struct.unpack("<%dh" % (2 * n), data[: 4 * n])
    # the loudness of each 10 ms
    level = []
    for w in range(0, n - WINDOW, WINDOW):
        s = 0
        for i in range(w, w + WINDOW, 3):
            s += abs(samples[2 * i]) + abs(samples[2 * i + 1])
        level.append(s / (2 * WINDOW / 3))
    peak = max(level) if level else 0
    if peak < 200:
        print("silent")
        return 1
    on, quiet = 0.25 * peak, 0.05 * peak
    onsets, silent = [], True
    for i, v in enumerate(level):
        if silent and v > on:
            # the start: back to where it first rose out of the quiet
            j = i
            while j > 0 and level[j - 1] > quiet and level[j - 1] < level[j]:
                j -= 1
            onsets.append(j * WINDOW / RATE)
            silent = False
        elif v < quiet:
            silent = True
    onsets = [t for t in onsets if t >= start]
    gaps = [b - a for a, b in zip(onsets, onsets[1:])]
    if len(gaps) < 4:
        print("notes", len(onsets))
        return 1
    split = (min(gaps) + max(gaps)) / 2
    slow = sorted(g for g in gaps if g > split)
    fast = sorted(g for g in gaps if g <= split)
    print("notes", len(onsets), "gaps", " ".join("%.3f" % g for g in gaps))
    median = lambda v: v[len(v) // 2] if v else 0.0
    print("slow %d %.4f fast %d %.4f" % (len(slow), median(slow), len(fast), median(fast)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
