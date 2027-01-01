#!/usr/bin/env python3
# TEST USE ONLY: set the started packets in a saved buff-in.r72 to almost done, so they finish in seconds
import struct, sys
f = sys.argv[1]
d = bytearray(open(f, "rb").read())
n = 0
for o in range(0, len(d), 168):
    done = struct.unpack_from(">2I", d, o + 36)
    units = struct.unpack_from(">I", d, o + 44)[0]
    if done != (0, 0):
        struct.pack_into(">2I", d, o + 36, units - 1, 0xF0000000)
        n += 1
open(f, "wb").write(d)
print("%d packets set to almost done" % n)
