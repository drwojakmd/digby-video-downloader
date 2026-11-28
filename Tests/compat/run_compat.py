#!/usr/bin/env python3
"""Headless compatibility run: reads every corpus link with the app's own engine path (`digby-dl probe`), politely.

  python3 -I Tests/compat/run_compat.py --dl <digby-dl> --home <isolated DIGBY_DL_HOME> --out results.jsonl [--workers 2] [--delay 2]

Resumable: links already in --out are skipped. Each line of --out is the probe's JSON plus category/name/source.
Use an isolated DIGBY_DL_HOME (copy the app's Tools folder into it); never the app's own settings.
"""
import argparse, json, os, subprocess, sys, time, threading, pathlib, random
from concurrent.futures import ThreadPoolExecutor
ap = argparse.ArgumentParser()
ap.add_argument('--corpus', default=str(pathlib.Path(__file__).parent / 'corpus.json'))
ap.add_argument('--dl', required=True); ap.add_argument('--home', required=True); ap.add_argument('--out', required=True)
ap.add_argument('--workers', type=int, default=2); ap.add_argument('--delay', type=float, default=2.0)
ap.add_argument('--timeout', type=int, default=150); ap.add_argument('--only', help='comma-separated categories')
a = ap.parse_args()
corpus = json.load(open(a.corpus))
if a.only: corpus = [c for c in corpus if c['category'] in a.only.split(',')]
done = set()
if os.path.exists(a.out):
    for line in open(a.out):
        try: done.add(json.loads(line)['url'])
        except Exception: pass
todo = [c for c in corpus if c['url'] not in done]
lock = threading.Lock()
env = dict(os.environ, DIGBY_DL_HOME=a.home, DIGBY_DL_DOWNLOADS=os.path.join(a.home, 'Downloads'))
def run(c):
    time.sleep(a.delay + random.random())
    t = time.time()
    try:
        p = subprocess.run([a.dl, 'probe', c['url']], capture_output=True, text=True, timeout=a.timeout, env=env)
        r = json.loads(p.stdout.strip().splitlines()[-1]) if p.stdout.strip() else {'ok': False, 'error': {'kind': 'crash', 'title': p.stderr[-300:]}}
    except subprocess.TimeoutExpired:
        r = {'ok': False, 'error': {'kind': 'timeout', 'title': f'no answer in {a.timeout} s'}, 'totalSeconds': a.timeout}
    except Exception as e:
        r = {'ok': False, 'error': {'kind': 'crash', 'title': str(e)[:300]}}
    r.update(url=c['url'], category=c['category'], name=c['name'], source=c.get('source'), wall=time.time() - t)
    with lock:
        with open(a.out, 'a') as f: f.write(json.dumps(r, ensure_ascii=False) + '\n')
        print(('OK  ' if r.get('ok') else 'FAIL'), c['category'], c['name'], (r.get('error') or {}).get('kind', ''), flush=True)
# Sanity check: a helper that can't start (unsigned, wrong architecture) would mark every link as failed.
chk = subprocess.run([a.dl, 'version'], capture_output=True, text=True, env=env)
if chk.returncode != 0: sys.exit(f'digby-dl does not run (exit {chk.returncode}); rebuild it, and copy with rm+cp, not over the old file')
print(f'{len(todo)} to run, {len(done)} already done', flush=True)
with ThreadPoolExecutor(a.workers) as ex: list(ex.map(run, todo))
