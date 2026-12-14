#!/usr/bin/env python3
"""Call-graph reachability over work/app.dis (approximate, offline only).

Function starts are approximated by jal/j/b target addresses; every
instruction is attributed to the nearest preceding start.  Enough to answer
'does fopen reach the surface lock / a blocking wait?'.
"""
import re, sys, bisect, collections

LINE = re.compile(r'^([0-9a-f]{8}): [0-9a-f ]{8,}?\t(\w+)\t(.*)$')

calls = []          # (site_addr, target)
starts = set()
for ln in open('work/app.dis', 'r', errors='replace'):
    m = LINE.match(ln)
    if not m:
        continue
    addr = int(m.group(1), 16)
    mn = m.group(2)
    ops = m.group(3)
    if mn not in ('jal', 'j', 'bal'):
        continue
    t = ops.split()[0]
    if not t.startswith('0x'):
        continue
    try:
        tgt = int(t, 16)
    except ValueError:
        continue
    if tgt < 0x80000000:
        tgt |= 0x08000000
    calls.append((addr, tgt))
    starts.add(tgt)
    if mn == 'j' and tgt < addr:
        starts.add(tgt)

calls.sort()
site_addrs = [c[0] for c in calls]
start_list = sorted(starts)


def owner(addr):
    """nearest start <= addr"""
    i = bisect.bisect_right(start_list, addr) - 1
    return start_list[i] if i >= 0 else 0


edges = collections.defaultdict(set)
for site, tgt in calls:
    edges[owner(site)].add(tgt)


def bfs(root, goals, maxdepth=30):
    seen = {root: (None, 0)}
    q = collections.deque([root])
    hits = {}
    while q:
        f = q.popleft()
        d = seen[f][1]
        for t in edges.get(f, ()):
            if t in seen:
                continue
            seen[t] = (f, d + 1)
            if t in goals:
                hits[t] = d + 1
            if d + 1 < maxdepth:
                q.append(t)
    return seen, hits


def path(seen, node):
    out = []
    while node is not None:
        out.append(node)
        node = seen[node][0]
    return list(reversed(out))


if __name__ == '__main__':
    root = int(sys.argv[1], 16)
    goals = {int(a, 16) for a in sys.argv[2:]}
    seen, hits = bfs(root, goals)
    print(f'reachable functions: {len(seen)}')
    for g, d in sorted(hits.items(), key=lambda kv: kv[1]):
        print(f'HIT {g:08x} depth {d}')
        print('  ' + ' -> '.join(f'{a:08x}' for a in path(seen, g)))
    for g in goals:
        if g not in hits:
            print(f'MISS {g:08x}')
