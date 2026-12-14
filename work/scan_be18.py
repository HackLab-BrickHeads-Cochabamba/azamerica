import collections

lui = {}
addr_of = {}
stores = []

for ln in open('work/app.dis', errors='replace'):
    parts = ln.split('\t')
    if len(parts) < 3:
        continue
    try:
        a = int(parts[0].split(':')[0], 16)
    except ValueError:
        continue
    mn = parts[1].strip()
    ops = parts[2].split(' <')[0].strip()
    regs = [x.strip() for x in ops.split(',')]
    if mn == 'lui' and len(regs) == 2 and regs[1].lower().startswith('0xbe'):
        lui[regs[0]] = int(regs[1], 16) << 16
    elif mn == 'ori' and len(regs) == 3 and regs[1] in lui:
        addr_of[regs[0]] = lui[regs[1]] + int(regs[2], 16)
    elif mn in ('sw', 'sh', 'sb') and len(regs) == 2:
        mem = regs[1]
        if '(' in mem and mem.endswith(')'):
            off_s, base = mem.split('(', 1)
            base = base[:-1]
            try:
                off = int(off_s, 16)
            except ValueError:
                continue
            t = addr_of.get(base)
            if t is not None:
                stores.append((t + off, mn, regs[0], a))

print('stores', len(stores))
c = collections.Counter(t for t, _, _, _ in stores)
offs = sorted((t - 0xbe180000, n) for t, n in c.items()
              if 0xbe180000 <= t < 0xbe190000)
print('be18 registers written:', len(offs))
for o, n in offs:
    print('%04x x%d' % (o, n))
