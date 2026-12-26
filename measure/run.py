"""Times programs of dartc and the official compiler in turns and keeps the least."""
import json, os, subprocess, sys, time
MICRO = ['keys', 'walk', 'async', 'lists', 'text', 'data', 'mc']
WHOLE = [('sha', '16'), ('nbody', '2000000'), ('md', 'CHANGELOG.md', '20'), ('yaml', 'pubspec.lock', '100'),
         ('json', 'in.json', '60'), ('strings', 'CHANGELOG.md', '40'), ('re', '20000', 'use'), ('sieve',), ('trees',), ('kept',),
         ('record_list',), ('record_map',), ('record_set',), ('class_types',), ('dartc', 'build', 'bench/gate/medium.dart', '-o', 'build/m.out')]
best = {}
def keep(name, side, value):
    best.setdefault(name, {}); best[name][side] = min(best[name].get(side, 1e18), value)
json.dump([{'id': i, 'name': 'item %d' % i, 'tags': ['a', 'b\n', i * 1.5], 'on': i % 3 == 0} for i in range(6000)], open('in.json', 'w'))
for round in range(4):
    for side in ('ours', 'official'):
        for name in MICRO:
            out = subprocess.run(['build/%s.%s' % (name, side)], capture_output=True, text=True).stdout
            for line in out.splitlines():
                key, _, value = line.rpartition(' ')
                try: keep(name + ' ' + key, side, float(value))
                except ValueError: pass
        for name, *args in WHOLE:
            for _ in range(2):
                start = time.perf_counter()
                subprocess.run(['build/%s.%s' % (name, side), *args], stdout=subprocess.DEVNULL, env={**os.environ, 'DARTC_CACHE': ''})
                keep('whole ' + name, side, (time.perf_counter() - start) * 1000)
for name, v in best.items():
    if len(v) == 2: print('ROW %.3f %.3f %.3f %s' % (v['ours'] / max(v['official'], .001), v['ours'], v['official'], name))
