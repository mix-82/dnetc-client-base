#!/usr/bin/env python3
# Table of the offline Apple GPU builds made by run.sh: per kernel and GPU family group (families that get
# byte-identical code are listed together), the size of the code and, where the applegpu disassembler can
# read it (M1/M2 families), the instruction counts. usage: summarize.py out-dir
import collections, glob, os, re, sys

out = sys.argv[1]
V = ['cur', 'lit', 'tpg', 'enc', 'ton', 'm1', 'm2', 'm3']
NAMES = {'cur': 'current', 'lit': 'muladd, literal 1 (control)', 'tpg': 'muladd, all two-input adds',
         'enc': 'muladd, encryption adds only', 'ton': 'muladd, t = S + L only',
         'm1': 'mask: negate 32-bit, mask 16', 'm2': 'mask: negate and mask 16-bit', 'm3': 'mask: mask 8-bit'}
for p in (1, 2, 4):
    data = {}
    for v in V:
        f = '%s/slices-%dp-%s.txt' % (out, p, v)
        if not os.path.exists(f):
            continue
        cur = None
        for l in open(f):
            m = re.search(r'slice applegpu-(\S+) subtype', l)
            if m:
                cur = m.group(1)
                continue
            m = re.search(r'main body (\d+) bytes, sha (\w+)', l)
            if m and cur:
                data[(v, cur)] = {'size': int(m.group(1)), 'sha': m.group(2)}
    targets = sorted(set(t for (v, t) in data))
    groups = collections.OrderedDict()
    for t in targets:
        key = tuple(data.get((v, t), {}).get('sha') for v in V)
        groups.setdefault(key, []).append(t)
    print('=== %d-pipe kernel' % p)
    for key, ts in groups.items():
        print('GPU targets: %s' % ' '.join(ts))
        base = None
        for v in V:
            d = data.get((v, ts[0]))
            if not d:
                print('  %-30s no code' % NAMES[v])
                continue
            hist = None
            for t in ts:
                a = '%s/%dp-%s-applegpu-%s.agx' % (out, p, v, t)
                if os.path.exists(a):
                    txt = open(a).read()
                    lines = [l for l in txt.splitlines() if l[:1] == ' ' or l[:1].isdigit()]
                    if lines and 'disassembly failed' not in txt:
                        hist = collections.Counter(l.split()[2] for l in lines if len(l.split()) > 2)
                    break
            same = ''
            if v == 'cur':
                base = d['sha']
            elif d['sha'] == base:
                same = '  SAME CODE AS current'
            line = '  %-30s %6d bytes  %s%s' % (NAMES[v], d['size'], d['sha'], same)
            print(line)
            if hist:
                tot = sum(hist.values())
                print('      %d instructions (%.1f per key): %s' % (tot, tot / p, ', '.join('%s %d' % kv for kv in hist.most_common())))
    print()
