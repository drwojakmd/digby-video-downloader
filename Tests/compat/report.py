#!/usr/bin/env python3
"""Summarises one or two result files: success rate by category and failures by cause.
  python3 -I Tests/compat/report.py before.jsonl [after.jsonl]"""
import json, sys, collections, statistics
def load(p): 
    d = {}
    for l in open(p):
        r = json.loads(l); d[r['url']] = r
    return d
runs = [load(p) for p in sys.argv[1:]]
cats = sorted({r['category'] for run in runs for r in run.values()})
print('category'.ljust(20) + ''.join(f'{"run"+str(i+1):>16}' for i in range(len(runs))))
for c in cats + ['ALL']:
    row = c.ljust(20)
    for run in runs:
        rs = [r for r in run.values() if c == 'ALL' or r['category'] == c]
        ok = sum(1 for r in rs if r.get('ok'))
        row += f'{ok:>5}/{len(rs):<4}{(100*ok/max(1,len(rs))):5.1f}%'
    print(row)
for i, run in enumerate(runs):
    print(f'\nrun{i+1} failures by kind:', dict(collections.Counter((r.get('error') or {}).get('kind', '?') for r in run.values() if not r.get('ok')).most_common()))
    print(f'run{i+1} routes:', dict(collections.Counter(r.get('route', '-') for r in run.values() if r.get('ok'))))
    a = [r['analyseSeconds'] for r in run.values() if r.get('ok') and 'analyseSeconds' in r]
    t = [r['ttfbMs'] for r in run.values() if r.get('ttfbMs')]
    if a: print(f'run{i+1} analyse median {statistics.median(a):.1f}s p90 {sorted(a)[int(.9*len(a))]:.1f}s; ttfb median {statistics.median(t) if t else 0:.0f} ms')
