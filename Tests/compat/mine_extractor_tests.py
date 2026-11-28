import ast, sys, json, pathlib
PER = int(sys.argv[2]) if len(sys.argv) > 2 else 1   # tests kept per extractor
root = pathlib.Path(sys.argv[1])
out = []
for p in sorted(root.glob('*.py')):
    try: tree = ast.parse(p.read_text())
    except Exception: continue
    for c in tree.body:
        if not isinstance(c, ast.ClassDef): continue
        attrs = {}
        for s in c.body:
            if isinstance(s, ast.Assign) and len(s.targets)==1 and isinstance(s.targets[0], ast.Name):
                attrs[s.targets[0].id] = s.value
        t = attrs.get('_TESTS') or attrs.get('_TEST')
        if t is None: continue
        try: tests = ast.literal_eval(t)
        except Exception: continue
        if isinstance(tests, dict): tests=[tests]
        name = None
        if 'IE_NAME' in attrs:
            try: name = ast.literal_eval(attrs['IE_NAME'])
            except Exception: pass
        name = name or c.name.removesuffix('IE')
        netrc = '_NETRC_MACHINE' in attrs
        kept = 0
        for x in tests:
            if not isinstance(x, dict) or 'url' not in x or x.get('only_matching') or x.get('skip'): continue
            info = x.get('info_dict', {})
            if not isinstance(info, dict): info = {}
            if 'playlist' in x or 'playlist_mincount' in x or 'playlist_count' in x: continue
            out.append({'extractor': name, 'file': p.name, 'url': x['url'], 'ext': info.get('ext'), 'title': str(info.get('title',''))[:80], 'live': info.get('live_status'), 'netrc': netrc, 'age': info.get('age_limit')})
            kept += 1
            if kept >= PER: break
json.dump(out, sys.stdout, indent=0)
