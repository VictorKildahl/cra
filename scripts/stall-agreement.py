#!/usr/bin/env python3
"""Do Cra's performance recorder and HitchMonitor agree about the stalls of 250 ms or more in one launch?

    stall-agreement.py <perf report.json> <hitch.log>   → "<recorder's> <HitchMonitor's> <disagree: 0 or 1>"

The two measure different things. The recorder times a whole pass of the run loop, HitchMonitor how long one ping
waits for the main thread. A pass that does three things of 150 ms each is one stall of 450 ms to the recorder and
three of 150 ms to HitchMonitor, so comparing the two counts failed remote-debugging-asks whenever the Mac was busy.
They are compared in time instead:
  - each stall the recorder has: HitchMonitor found the main thread busy for at least half of it;
  - each ping that waited 250 ms or more: the recorder has a stall over at least half of that wait.
Two that don't match are let go, or one in five: the edges of a pass and of a ping never line up exactly.
"""
import json
import sys
from datetime import datetime

LONG = 250.0


def overlap(span, others):
    """Seconds of `span` that `others` (which don't overlap each other) cover."""
    return sum(max(0.0, min(span[1], b) - max(span[0], a)) for a, b in others)


def unmatched(spans, others):
    return sum(1 for s in spans if overlap(s, others) < (s[1] - s[0]) / 2)


def agreement(report, hitch_lines):
    main, clock, pings = report["mainThread"], None, []
    for line in hitch_lines:
        p = line.split(" ", 2)
        if len(p) < 3:
            continue
        if p[1] == "clock":
            clock = float(p[2]) - float(p[0])
        elif p[1] == "stall":
            pings.append((float(p[0]) - float(p[2]) / 1000, float(p[0])))
    if clock is None:
        raise ValueError("the hitch log has no clock line")
    started = datetime.fromisoformat(report["session"]["startedAt"].replace("Z", "+00:00")).timestamp()
    # The recorder's stalls on HitchMonitor's clock.
    recent = [(started + s["at"] - s["ms"] / 1000 - clock, started + s["at"] - clock) for s in main["recent"]]
    long_pings = [p for p in pings if (p[1] - p[0]) * 1000 >= LONG]
    total = main["freezes"] + main["outsideFreezes"]
    checked_pings = long_pings
    if total > len(recent):  # the report keeps the last 40: pings from before those can't be checked
        first = min((s[0] for s in recent), default=float("inf"))
        checked_pings = [p for p in long_pings if p[0] >= first]
    # HitchMonitor starts a moment after the recorder: nothing to hold a stall from before its first line against.
    begins = min((p[0] for p in pings), default=float("inf"))
    checked = [s for s in recent if s[0] >= begins]
    disagree = (unmatched(checked, pings) > max(2, len(checked) // 5)
                or unmatched(checked_pings, recent) > max(2, len(checked_pings) // 5))
    return total, len(long_pings), int(disagree)


if __name__ == "__main__":
    with open(sys.argv[1]) as report, open(sys.argv[2]) as hitch:
        print(*agreement(json.load(report), hitch))
