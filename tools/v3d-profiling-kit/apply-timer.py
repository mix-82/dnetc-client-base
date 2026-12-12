#!/usr/bin/env python3
"""Test only: add the V3D timer resolution line to a Mesa source tree.
usage: apply-timer.py <mesa source dir>
Fails if the place it edits does not look as expected."""
import sys, os

root = sys.argv[1]
rel = "src/gallium/drivers/v3d/v3d_screen.c"
anchor = """        caps->query_timestamp =
        caps->query_time_elapsed = screen->has_cpu_queue && screen->has_multisync;
"""
new = "        caps->timer_resolution = 1;\n"

path = os.path.join(root, rel)
src = open(path).read()
if "timer_resolution" in src:
    sys.exit("%s: already sets timer_resolution" % rel)
if src.count(anchor) != 1:
    sys.exit("%s: expected exactly one match of the anchor, found %d" % (rel, src.count(anchor)))
open(path + ".orig", "w").write(src)
open(path, "w").write(src.replace(anchor, anchor + new))
print("edited", rel)
