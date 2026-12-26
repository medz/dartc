"""Times programs of three compilers and the official one in turns and keeps the least."""
import subprocess
SIDES = ('main', 'new', 'own', 'official')
best = {}
for round in range(3):
    for name in ('copy', 'data', 'lists', 'walk', 'text'):
        for side in SIDES:
            out = subprocess.run(['build/%s.%s' % (name, side)], capture_output=True, text=True).stdout
            for line in out.splitlines():
                key, _, value = line.rpartition(' ')
                try: value = float(value)
                except ValueError: continue
                row = best.setdefault(name + ' ' + key, {})
                row[side] = min(row.get(side, 1e18), value)
for name, v in best.items():
    if len(v) == 4: print('ROW', *('%.3f' % v[s] for s in SIDES), name)
