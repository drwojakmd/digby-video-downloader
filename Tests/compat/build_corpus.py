#!/usr/bin/env python3
"""Builds Tests/compat/corpus.json: Digby's hand-picked pages (curated.json) plus one public test video per yt-dlp
extractor, taken from the extractor's own test list (mined by mine_extractor_tests.py from a yt-dlp source checkout).
Skips tests yt-dlp itself marks as skipped, login-only extractors, adult content and live streams.

  python3 -I mine_extractor_tests.py <yt-dlp>/yt_dlp/extractor 3 > mined.json   (yt-dlp 2026.11.23, up to 3 tests per extractor)
  python3 -I build_corpus.py mined.json > corpus.json
"""
import json, sys, re, pathlib
here = pathlib.Path(__file__).parent
CATS = [
 ('social', r'youtube|twitter|tiktok|instagram|facebook|reddit|tumblr|pinterest|linkedin|vk|weibo|douyin|kuaishou|threads|bluesky|mastodon|snapchat|likee|triller|imgur|9gag|gab|parler|rumble|odysee|lbry|bitchute|minds|truth|telegram|bilibili|niconico|xiaohongshu|ok\.ru|odnoklassniki'),
 ('video', r'vimeo|dailymotion|streamable|twitch|kick|peertube|veoh|vidio|vidlii|wistia|brightcove|jwplatform|kaltura|vidyard|loom|gfycat|redgifs|coub|medal|rutube|youku|iqiyi|tudou|acfun|naver|kakao|afreeca|sooplive|zoom|dropbox|google|archive|wimp'),
 ('news', r'bbc|cnn|nbc|cbs|abc|fox|reuters|apnews|guardian|nytimes|washingtonpost|bloomberg|cnbc|aljazeera|france24|dw|euronews|rtve|ard|zdf|orf|srf|nhk|cbc|ctv|globo|rai|nos|svt|nrk|yle|dr\b|tv2|tvp|ceskatelevize|rtl|lemonde|spiegel|welt|bild|tagesschau|sky|itv|channel4|telegraph|independent|news|times|tribune|post|herald|journal|press|rts|ndr|wdr|swr|br\b|mdr|hr\b|arte|tf1|m6|lci|bfm|radiocanada|tvo|abc\.net|nine|seven|sbs|stuff|tvnz|rnz|mediaset|lrt|err|tvn|rtp|sic|tvi|antena|digi|ert|skai|trt|ntv|cctv|cgtn|xinhua|kbs|mbc|sbs|jtbc|ytn|tvb|now|udn|ettoday'),
 ('sports', r'espn|nba|nfl|nhl|mlb|fifa|uefa|olympic|eurosport|dazn|fox ?sports|bein|sport|f1|motorsport|wwe|ufc|golf|tennis|cricket|rugby|cycling|redbull|ski|wrestl|boxing|athlet'),
 ('education', r'ted|khan|coursera|udemy|edx|lynda|linkedinlearning|mit|stanford|harvard|yale|berkeley|ocw|academic|lecture|videolectures|nasa|esa|smithsonian|nationalgeographic|natgeo|discovery|pbs|c-?span|parliament|senate|congress|gov|museum|library|univ|school|learn|edu|science|wiki'),
 ('audio', r'soundcloud|bandcamp|mixcloud|spotify|deezer|audiomack|audioboom|podcast|podbean|spreaker|anchor|buzzsprout|simplecast|libsyn|castbox|iheart|tunein|radio|npr|fm\b|music|audio|hearthis|jamendo|freesound|clyp|vocaroo|whyp|mx3|bbc sounds'),
 ('streaming-previews', r'trailer|imdb|apple ?trailers|rottentomatoes|crunchyroll|funimation|hulu|netflix|paramount|peacock|pluto|tubi|roku|crackle|vudu|max|hbo|disney|amazon|prime|showtime|starz|amc|ifc|mubi|criterion|kanopy|hoopla|curiosity|nebula|dropout|cinema|film|movie|tv\b|tvplayer|plus|play'),
]
def category(name):
    n = name.lower()
    for c, rx in CATS:
        if re.search(rx, n): return c
    return 'long-tail'
mined = json.load(open(sys.argv[1]))
out = json.load(open(here / 'curated.json'))
for c in out: c['source'] = 'curated'
seen = {c['url'] for c in out}
for m in mined:
    if m.get('netrc') or (m.get('age') or 0) >= 18 or m.get('live') in ('is_live', 'is_upcoming'): continue
    if m['url'] in seen or not m['url'].startswith('http'): continue
    seen.add(m['url'])
    out.append({'category': category(m['extractor']), 'name': m['extractor'], 'url': m['url'], 'source': 'yt-dlp-test'})
json.dump(out, sys.stdout, indent=1, ensure_ascii=False)
