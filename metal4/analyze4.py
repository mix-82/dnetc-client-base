#!/usr/bin/env python3
# Compare the offline Apple GPU code of every target that metal-tt produced (files
# <variant>-applegpu-<target>-main.bin written by metal/metal_slices.py; variant = <pipes>p-<setting>-<pattern>,
# pattern "cur" = no multiply-adds). Prints:
#   1. code families: targets whose code is byte-identical for every variant
#   2. per family and variant: size, bytes added against "cur" of the same setting, same-as-cur flag, and for
#      the families the applegpu disassembler reads (M1/M2) the instruction counts
#   3. bytes per converted add, with the number of conversions taken from the M1 disassembly (imadd count)
#   4. how cur -> all changes the code inside each family (edit blocks and their sizes) and whether the
#      inserted bytes are the same in different families
#   5. byte similarity of the "cur" code between families
# usage: analyze4.py out-dir
import collections, difflib, glob, hashlib, os, re, sys

out = sys.argv[1]
files = glob.glob(os.path.join(out, '*-applegpu-*-main.bin'))
code = {}
for f in files:
    m = re.match(r'^(?P<v>.+)-applegpu-(?P<t>[^-]+)-main\.bin$', os.path.basename(f))
    code[(m.group('v'), m.group('t'))] = open(f, 'rb').read()
variants = sorted(set(v for v, t in code), key=lambda v: (v.split('-')[0], v))
targets = sorted(set(t for v, t in code))
sha = {k: hashlib.sha1(b).hexdigest()[:12] for k, b in code.items()}

def base_of(v):
    return v.rsplit('-', 1)[0] + '-cur'

def insn_hist(v):
    for a in glob.glob(os.path.join(out, '%s-applegpu-*.agx' % v)):
        txt = open(a).read()
        lines = [l for l in txt.splitlines() if l[:1] == ' ' or l[:1].isdigit()]
        if lines and 'disassembly failed' not in txt:
            return collections.Counter(l.split()[2] for l in lines if len(l.split()) > 2)
    return None

print('targets (Mach-O subtypes): %s' % ' '.join(targets))
print('variants: %s' % ' '.join(variants))
print()

# 1. families
fam = collections.OrderedDict()
for t in targets:
    fam.setdefault(tuple(sha.get((v, t)) for v in variants), []).append(t)
names = {}
print('=== 1. code families (byte-identical code for every variant)')
for i, (key, ts) in enumerate(fam.items()):
    names[key] = 'F%d' % (i + 1)
    cur1 = [v for v in variants if v.startswith('1p') and v.endswith('-cur')]
    print('F%d: %s   (code of %s: %s bytes)' % (i + 1, ' '.join(ts), cur1[0] if cur1 else '-', len(code.get((cur1[0], ts[0]), b'')) if cur1 else 0))
sizekey = collections.OrderedDict()
for key, ts in fam.items():
    sizekey.setdefault(tuple(len(code.get((v, ts[0]), b'')) for v in variants), []).append(names[key])
print('families with the same size for every variant (same instruction lengths, maybe other opcodes/registers):')
for k, fs in sizekey.items():
    print('  %s' % ' '.join(fs))
print()

# 2. per family table
imadds = {}
print('=== 2. per family: size, bytes against cur of the same setting, M1/M2 instruction counts')
for key, ts in fam.items():
    t0 = ts[0]
    print('%s (%s)' % (names[key], ' '.join(ts)))
    for v in variants:
        if (v, t0) not in code:
            print('  %-20s no code' % v)
            continue
        b = base_of(v)
        d = len(code[(v, t0)]) - len(code[(b, t0)]) if (b, t0) in code else 0
        same = '  SAME AS %s' % b if (b != v and (b, t0) in code and sha[(v, t0)] == sha[(b, t0)]) else ''
        line = '  %-20s %6d bytes  %+6d  %s%s' % (v, len(code[(v, t0)]), d, sha[(v, t0)], same)
        h = insn_hist(v) if t0 in ('m1', 'm1pro') or any(x in ('m1', 'm1pro') for x in ts) else None
        if h:
            line += '  | %d instr, imadd %d, iadd %d' % (sum(h.values()), h.get('imadd', 0), h.get('iadd', 0))
            imadds[v] = h.get('imadd', 0)
        print(line)
    print()

# 3. bytes per converted add
print('=== 3. bytes added per converted add (conversions = imadd count in the M1 code of the same variant)')
for key, ts in fam.items():
    t0 = ts[0]
    parts = []
    for v in variants:
        b = base_of(v)
        if v == b or v not in imadds or imadds[v] == 0 or (v, t0) not in code or (b, t0) not in code:
            continue
        parts.append('%s %.2f' % (v, (len(code[(v, t0)]) - len(code[(b, t0)])) / imadds[v]))
    print('%s: %s' % (names[key], ', '.join(parts)))
print()

# 4. edit pattern cur -> all inside each family
print('=== 4. cur -> all (ADD2) inside each family: edit blocks (kind a-bytes -> b-bytes: count)')
inserted = {}
for v in variants:
    if not (v.endswith('-all') or v.endswith('-tpg')):
        continue
    b = base_of(v)
    print('-- %s vs %s' % (v, b))
    for key, ts in fam.items():
        t0 = ts[0]
        if (v, t0) not in code or (b, t0) not in code:
            continue
        A, B = code[(b, t0)], code[(v, t0)]
        sm = difflib.SequenceMatcher(None, A, B, autojunk=False)
        blocks = collections.Counter()
        ins = []
        for op, i1, i2, j1, j2 in sm.get_opcodes():
            if op != 'equal':
                blocks[(op, i2 - i1, j2 - j1)] += 1
                ins.append(B[j1:j2])
        inserted[(v, names[key])] = collections.Counter(ins)
        top = ', '.join('%s %d->%d: %d' % (k[0], k[1], k[2], n) for k, n in blocks.most_common(6))
        print('  %-4s %d edit blocks, %d bytes unchanged of %d; %s' % (names[key], sum(blocks.values()),
              sum(x.size for x in sm.get_matching_blocks()), len(A), top))
    # do different families insert the same byte strings?
    fs = [k for k in inserted if k[0] == v]
    for i in range(len(fs)):
        for j in range(i + 1, len(fs)):
            a, c = inserted[fs[i]], inserted[fs[j]]
            common = sum((a & c).values())
            print('  %s and %s: %d of %d / %d inserted chunks are the same bytes' % (fs[i][1], fs[j][1], common,
                  sum(a.values()), sum(c.values())))
print()

# 5. similarity of the cur code between families
print('=== 5. byte similarity of the cur code between families (difflib ratio, 1-pipe and 2-pipe r1)')
for v in variants:
    if not v.endswith('-cur') or not (v.startswith('1p') or v.startswith('2p-r1')):
        continue
    ks = [k for k in fam if (v, fam[k][0]) in code]
    print('-- %s' % v)
    for i in range(len(ks)):
        row = []
        for j in range(len(ks)):
            r = difflib.SequenceMatcher(None, code[(v, fam[ks[i]][0])], code[(v, fam[ks[j]][0])], autojunk=False).ratio()
            row.append('%.2f' % r)
        print('  %-4s %s' % (names[ks[i]], ' '.join(row)))
