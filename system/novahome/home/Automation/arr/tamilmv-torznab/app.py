"""Torznab bridge for 1TamilMV, so Prowlarr/Sonarr/Radarr can search it.

TamilMV is an Invision forum: one topic per title, holding one magnet per
quality. Prowlarr's Cardigann YAML can only return one release per topic, so this
returns one Torznab item per magnet, using the magnet's own dn= name and xl= size.
Pages go through FlareSolverr only when Cloudflare challenges a plain request.
"""
import html
import json
import os
import re
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from email.utils import formatdate
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from xml.sax.saxutils import escape

BASE = os.environ.get("TAMILMV_URL", "https://www.1tamilmv.io").rstrip("/")
FLARESOLVERR = os.environ.get("FLARESOLVERR_URL", "")
MAX_TOPICS = int(os.environ.get("MAX_TOPICS", "12"))
# The per-language "WEB-SERIES / TV SHOWS" forums: the TV feed for empty (RSS) queries,
# because the homepage's latest topics are nearly all movies.
# Must include the slug: a bare forum/19/ serves the homepage instead.
TV_FORUMS = os.environ.get("TV_FORUMS", ",".join(
    f"{n}-web-series-tv-shows" for n in (19, 33, 44, 55, 66, 77))).split(",")
RSS_PER_FORUM = 5
UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Safari/537.36"
TTL = 1800
_cache: dict[str, tuple[float, str]] = {}

TOPIC_RE = re.compile(r"ipsStreamItem_title.*?<a href='([^']+)'", re.S)
TIME_RE = re.compile(r"<time datetime='([^']+)'")
HOME_TOPIC_RE = re.compile(r"""href=["'](https?://[^"']+/index\.php\?/forums/topic/\d+[^"'#&]*)""")
MAGNET_RE = re.compile(r"""href=["'](magnet:\?[^"']+)""")
TV_RE = re.compile(r"\bS\d{1,2}\b|\bS\d{1,2}E\d|\bEP\s*\(?\d|\bSeason\b", re.I)
SITE_PREFIX_RE = re.compile(r"^\s*www\.1tamilmv\.[a-z]+\s*-\s*", re.I)
CHALLENGE = ("cf-chl", "Just a moment...", "challenge-platform")


def fetch(url: str, ttl: int = TTL) -> str:
    hit = _cache.get(url)
    if hit and time.time() - hit[0] < ttl:
        return hit[1]
    body = ""
    try:
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=30) as r:
            body = r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        if e.code not in (403, 503) or not FLARESOLVERR:
            raise
    if (not body or any(c in body for c in CHALLENGE)) and FLARESOLVERR:
        req = urllib.request.Request(FLARESOLVERR, method="POST",
            data=json.dumps({"cmd": "request.get", "url": url, "maxTimeout": 60000}).encode(),
            headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=90) as r:
            body = json.load(r)["solution"]["response"]
    _cache[url] = (time.time(), body)
    return body


def parse_magnets(page: str) -> list[dict]:
    """One release per magnet on a topic page; name and size come from the magnet itself."""
    out, seen = [], set()
    for raw in MAGNET_RE.findall(page):
        magnet = html.unescape(raw)
        qs = urllib.parse.parse_qs(urllib.parse.urlparse(magnet).query)
        btih = next((x.split(":")[-1].lower() for x in qs.get("xt", []) if "btih" in x), None)
        name = qs.get("dn", [""])[0]
        if not btih or not name or btih in seen:
            continue
        seen.add(btih)
        title = re.sub(r"\.(mkv|mp4|avi)$", "", SITE_PREFIX_RE.sub("", name), flags=re.I)
        out.append({"title": title, "magnet": magnet, "hash": btih,
                    "size": int(qs.get("xl", ["0"])[0] or 0),
                    "cat": 5000 if TV_RE.search(title) else 2000})
    return out


def _topic_links(page: str) -> list[str]:
    # topic/183-0 is a dead pinned link present on every listing page
    return [u for u in dict.fromkeys(HOME_TOPIC_RE.findall(page)) if not re.search(r"/topic/\d+-0/?$", u)]


def topics(q: str, want_tv: bool, want_movies: bool) -> list[tuple[str, str]]:
    """(topic url, ISO date) for a query. Empty query (RSS): latest topics from the
    homepage for movies and from the web-series forums for TV."""
    if q:
        page = fetch(f"{BASE}/index.php?/search/&q={urllib.parse.quote(q)}&type=forums_topic"
                     "&search_and_or=and&sortby=newest", ttl=300)
        items = []
        for block in page.split("ipsStreamItem_container")[1:]:
            m, t = TOPIC_RE.search(block), TIME_RE.search(block)
            if m:
                items.append((html.unescape(m.group(1)).split("&do=")[0], t.group(1) if t else ""))
        return items[:MAX_TOPICS]
    items = []
    if want_tv:
        for f in TV_FORUMS:
            page = _safe_fetch(f"{BASE}/index.php?/forums/forum/{f}/", ttl=300)
            items += [(u, "") for u in _topic_links(page)[:RSS_PER_FORUM]]
    if want_movies:
        items += [(u, "") for u in _topic_links(fetch(BASE + "/", ttl=300))[:MAX_TOPICS]]
    return list(dict.fromkeys(items))


def search(q: str, cats: set[int] | None = None) -> list[dict]:
    """cats: requested Torznab categories (None = all); 5000-5999 TV, 2000-2999 movies."""
    want_tv = cats is None or any(5000 <= c < 6000 for c in cats)
    want_movies = cats is None or any(2000 <= c < 3000 for c in cats)
    found = topics(q, want_tv, want_movies)
    with ThreadPoolExecutor(6) as pool:
        pages = list(pool.map(lambda t: _safe_fetch(t[0]), found))
    results = []
    for (url, date), page in zip(found, pages):
        for rel in parse_magnets(page):
            if (rel["cat"] == 5000 and want_tv) or (rel["cat"] == 2000 and want_movies):
                rel.update(details=url, date=date)
                results.append(rel)
    return results


def _safe_fetch(url: str, ttl: int = TTL) -> str:
    try:
        return fetch(url, ttl)
    except Exception as e:  # one dead topic must not fail the whole search
        print("fetch failed", url, e, flush=True)
        return ""


def _pubdate(iso: str) -> str:
    try:
        ts = time.mktime(time.strptime(iso, "%Y-%m-%dT%H:%M:%SZ")) - time.timezone
    except ValueError:
        ts = time.time()
    return formatdate(ts, usegmt=True)


CAPS = """<?xml version="1.0" encoding="UTF-8"?>
<caps><server title="TamilMV bridge"/><limits max="100" default="100"/>
<searching><search available="yes" supportedParams="q"/>
<tv-search available="yes" supportedParams="q,season,ep"/>
<movie-search available="yes" supportedParams="q"/></searching>
<categories><category id="2000" name="Movies"/><category id="5000" name="TV"/></categories></caps>"""


def torznab(results: list[dict]) -> str:
    items = []
    for r in results:
        m = escape(r["magnet"])
        items.append(
            f"<item><title>{escape(r['title'])}</title><guid>{r['hash']}</guid>"
            f"<link>{m}</link><comments>{escape(r['details'])}</comments>"
            f"<pubDate>{_pubdate(r['date'])}</pubDate><size>{r['size']}</size>"
            f'<enclosure url="{m}" length="{r["size"]}" type="application/x-bittorrent"/>'
            f'<torznab:attr name="category" value="{r["cat"]}"/>'
            f'<torznab:attr name="size" value="{r["size"]}"/>'
            f'<torznab:attr name="infohash" value="{r["hash"]}"/>'
            f'<torznab:attr name="magneturl" value="{m}"/>'
            # shortcut: TamilMV shows no swarm stats; 1 keeps arr's min-seeders filter from dropping everything
            f'<torznab:attr name="seeders" value="1"/><torznab:attr name="peers" value="1"/></item>')
    return ('<?xml version="1.0" encoding="UTF-8"?><rss version="2.0" '
            'xmlns:torznab="http://torznab.com/schemas/2015/feed"><channel><title>TamilMV</title>'
            + "".join(items) + "</channel></rss>")


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        p = urllib.parse.urlparse(self.path)
        qs = {k: v[0] for k, v in urllib.parse.parse_qs(p.query).items()}
        if p.path.rstrip("/") not in ("/api", "/api/v1/api"):
            return self._send(404, "text/plain", "not found")
        t = qs.get("t", "search")
        if t == "caps":
            return self._send(200, "application/xml", CAPS)
        try:
            cats = {int(c) for c in qs.get("cat", "").split(",") if c.strip().isdigit()} or None
            if t == "tvsearch" and cats is None:
                cats = {5000}
            elif t == "movie" and cats is None:
                cats = {2000}
            body = torznab(search(qs.get("q", "").strip(), cats))
        except Exception as e:
            print("search failed:", e, flush=True)
            return self._send(502, "text/plain", f"TamilMV unreachable: {e}")
        self._send(200, "application/rss+xml", body)

    def _send(self, code, ctype, body):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
