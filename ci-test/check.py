#!/usr/bin/env python3
"""check.py LOG CRUNCHERS [DEFAULT LIMIT [OTHER_LOG OTHER_CRUNCHERS]]
Works out from the TEST lines what the client should ask for and compares:
6 hours at (units sent since the first update + units waiting) / time, at least
the default, at most the limit, minus what is in the in-buffer. The default
until 4 packets per cruncher are finished. "hours" uses the real speed from the
Completed lines, not the client's own calculation."""
import re
import sys

text = open(sys.argv[1], errors="replace").read()
crunchers = int(sys.argv[2])
floor = (int(sys.argv[3]) if len(sys.argv) > 3 else 24) * crunchers
limit = int(sys.argv[4]) if len(sys.argv) > 4 else 200000


def speed_of(log, count):
    rates = [int(r.replace(",", "")) for r in
             re.findall(r"Completed [^\[]*\[([\d,]+) keys/s", log)]
    return count * sum(rates) / len(rates) if rates else 0


speed = speed_of(text, crunchers)
if len(sys.argv) > 6:
    speed += speed_of(open(sys.argv[5], errors="replace").read(), int(sys.argv[6]))
print("speed %.0f Mkeys/s, 6 hours = %d units" % (speed / 1e6, speed * 21600 / 2**32))
start = None
packets = units = bad = found = 0
event = re.compile(r"TEST update: now (\d+) finished (-?\d+) packets\s+(\d+) units\s+in-buffer\s+(\d+)\s+"
                   r"asks\s+for\s+(\d+)|TEST send: (failed|\d+ of \d+ packets|\d+ packets)|(dnetc v2\.)")
last = None
for m in event.finditer(text):
    if m.group(7):              # the client was started again
        start = None
        packets = units = 0
    elif m.group(6):
        if " of " in m.group(6):    # only part was sent, 1-unit packets
            if start is not None:
                packets += int(m.group(6).split()[0])
                units += int(m.group(6).split()[0])
        elif m.group(6) != "failed":
            if start is None:
                start = max(last[0], 1)
            else:
                packets += last[1]
                units += last[2]
    else:
        now, p, u, inbuf, asked = map(int, m.groups()[:5])
        last = (now, p, u)
        # with nothing to send there is no send line, but the out-buffer is empty
        first = start is None and p <= 0
        found += 1
        want = floor
        known = start is not None and packets + p >= 4 * crunchers and now > start
        if known:
            want = max(want, (units + u) * 21600 // (now - start))
        want = min(want, limit)
        # the client keeps whole seconds, so allow one second either way
        slack = max(1, want * 2 // max(now - (start or 0), 1)) if known else 0
        ok = (asked == 0 and inbuf >= want - slack) or abs(asked + inbuf - want) <= slack \
            or (inbuf >= want and asked <= crunchers)
        bad += not ok
        if first:
            start = max(now, 1)
        print("%s now %4d finished %3d packets %4d units, in-buffer %5d, asks %6d, rule %6d = %.1f hours"
              % ("ok " if ok else "BAD", now, p, u, inbuf, asked, want,
                 (asked + inbuf) * 2**32 / speed / 3600 if speed else 0))
print("%d updates, %d do not follow the rule" % (found, bad))
sys.exit(1 if bad or not found else 0)
