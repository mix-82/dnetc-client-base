#!/usr/bin/env python3
"""mkbuffer.py - write a buff-in.r72 of fresh RC5-72 packets for testing.

TEST USE ONLY. Writes the buffer format of the public dnetc source
(WorkRecord in common/problem.h, written by common/buffpub.cpp) as a
little-endian client writes it. A client built from the public source can
load the file; it has no code to send results anywhere.

Each packet is new: no keys done, no check data, and the owner id
"rc5@distributed.net" that the client treats as "not started by anyone".
Keys are taken from the subspace the client uses for its own random
packets (common/problem.cpp, __gen_random_work), aligned to the packet size.

usage: mkbuffer.py [-o FILE] [--seed N] [--subspace N] [--id ID] COUNTxUNITS ...

  mkbuffer.py 32x64          32 packets of 64 work units each
  mkbuffer.py 32x64 8x256    a mixed buffer, in the order given
"""
import argparse
import os
import random
import struct
import sys

RECORD_SIZE = 168          # sizeof(WorkRecord)
RC5_72 = 5                 # project id, common/projdata.h
RESULT_WORKING = 0         # common/ccoreio.h
MAX_UNITS = 1024           # PREFERREDBLOCKSIZE_MAX, common/client.h

# common/rsadata.h
RC572_IV = (0xF6F57A00, 0x4C97D541)        # hi, lo
RC572_PLAIN = (0x6E6B6E75, 0x20656854)
RC572_CYPHER = (0xA6EC745F, 0xBEFCAFE7)


def record(key_hi, key_mid, units, owner):
    # ContestWork.bigcrypto: 18 words in network byte order, padded to 80 bytes
    work = struct.pack(">18I",
                       key_hi, key_mid, 0,            # key hi, mid, lo
                       RC572_IV[0], RC572_IV[1],
                       RC572_PLAIN[0], RC572_PLAIN[1],
                       RC572_CYPHER[0], RC572_CYPHER[1],
                       0, 0,                          # keysdone hi, lo
                       units, 0,                      # iterations hi, lo
                       0xFFFF,                        # randomsubspace: none
                       0, 0, 0, 0)                    # check count, hi, mid, lo
    work += bytes(80 - len(work))
    ident = owner.encode("ascii")[:63].ljust(64, b"\0")
    # resultcode, then contest, cpu, os, build, core: host order, zero = unset
    rec = work + struct.pack("<I", RESULT_WORKING) + ident
    rec += struct.pack("<5I", RC5_72, 0, 0, 0, 0)
    assert len(rec) == RECORD_SIZE
    return rec


def main():
    ap = argparse.ArgumentParser(description="write a test buff-in.r72")
    ap.add_argument("spec", nargs="+", metavar="COUNTxUNITS")
    ap.add_argument("-o", "--output", default="buff-in.r72")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--subspace", type=int, default=1343)
    ap.add_argument("--id", default="rc5@distributed.net")
    args = ap.parse_args()

    sizes = []
    for item in args.spec:
        try:
            count, units = (int(x) for x in item.lower().split("x"))
        except ValueError:
            sys.exit("bad spec '%s', expected COUNTxUNITS, for example 32x64" % item)
        if count < 1 or not 1 <= units <= MAX_UNITS:
            sys.exit("bad spec '%s': units must be 1 to %d" % (item, MAX_UNITS))
        sizes += [units] * count

    if os.path.exists(args.output):
        sys.exit("%s exists, not overwriting it" % args.output)

    key_hi = (args.subspace >> 4) & 0xFF
    top = (args.subspace & 0x0F) << 28
    align = 1
    while align < max(sizes):
        align *= 2
    slots = (1 << 28) // align
    rng = random.Random(args.seed)
    starts = rng.sample(range(slots), len(sizes))

    with open(args.output, "xb") as f:
        for slot, units in zip(starts, sizes):
            f.write(record(key_hi, top | (slot * align), units, args.id))

    print("%s: %d packets, %d work units, %d bytes"
          % (args.output, len(sizes), sum(sizes), len(sizes) * RECORD_SIZE))


if __name__ == "__main__":
    main()
