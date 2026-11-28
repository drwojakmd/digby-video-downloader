# Compatibility corpus and harness

A re-runnable check of how many public sites Digby can read, using the app's own engine path (`digby-dl probe`).

* `curated.json`: hand-picked pages (plain HTML5 `<video>` pages, direct files and streams, embeds, big platforms).
* `corpus.json`: `curated.json` plus up to 3 public test videos per yt-dlp extractor (1,334 links on 818 sites),
  taken from the extractor's own test list. Login-only, adult, live and already-skipped tests are left out.
  No DRM, paywalled or pirated content.
* `mine_extractor_tests.py`, `build_corpus.py`: rebuild the corpus from a yt-dlp source checkout of the engine version in use.
* `run_compat.py`: runs every link politely (2–3 at a time, 1.5–2.5 s apart), resumable, one JSON line per link:
  success, `route` (`engine`, `browser-sign-in`, `browser-look`, `page-scan`), formats, best height, plan, analysis time,
  time to first byte of the chosen stream (64 KB read), and the plain-English failure with the engine's words.
* `report.py`: success rate by category, failures by cause, routes and timings for one or two runs.

## Running

```bash
swift build --scratch-path "$TMPDIR/digby-dl-build" --product digby-dl
```

Use an isolated home with a copy of the app's engines; never the app's own settings or preferences:

```bash
mkdir -p "$SCRATCH/home" && cp -R ~/Library/Application\ Support/Digby\ Video\ Downloader/Tools "$SCRATCH/home/"
```

```bash
python3 -I Tests/compat/run_compat.py --dl "$TMPDIR/digby-dl-build/debug/digby-dl" --home "$SCRATCH/home" --out "$SCRATCH/run.jsonl"
```

```bash
python3 -I Tests/compat/report.py "$SCRATCH/before.jsonl" "$SCRATCH/run.jsonl"
```

Copy a rebuilt helper with `rm` then `cp`, never over the old file: macOS kills a re-signed binary copied in place.

Results depend heavily on the network (a VPN in China, for the 2026-11 runs) and on test videos the sites have since deleted;
compare runs made on the same network, close together.
