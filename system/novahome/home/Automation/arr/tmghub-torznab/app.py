"""Torznab proxy in front of TmGHuB's own Torznab API, fixing year-titled series.

Sonarr names a series as TVDB does, e.g. "Eyes (2026)". That breaks TmGHuB twice:
- Sonarr searches "Eyes 2026"; TmGHuB names releases "Eyes.S01..." so it finds nothing.
  Fix: a search with a trailing year that returns nothing is retried without the year.
- Sonarr can't map "Eyes.S01..." to "Eyes (2026)" (Unknown Series), in search and RSS.
  Fix: titles starting with such a series' bare name plus an S01/Season marker get the
  year inserted ("Eyes.2026.S01..."), using Sonarr's own series list.
Everything else (caps, apikey, download links) passes through unchanged.
"""
import html
import json
import os
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

UPSTREAM = os.environ.get("TMGHUB_URL", "https://tmghub.org").rstrip("/") + "/tmgu/torznab.php"
SONARR = os.environ.get("SONARR_URL", "http://sonarr:8989").rstrip("/")
SONARR_KEY = os.environ.get("SONARR_API_KEY", "")
# Cloudflare answers the default Python-urllib agent with 403 "error code: 1010".
UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Safari/537.36"
SERIES_TTL = 600
_series: tuple[float, dict[str, str]] = (0.0, {})

YEAR_RE = re.compile(r"\s*\(?((?:19|20)\d{2})\)?\s*$")
TITLE_RE = re.compile(r"<title>(.*?)</title>", re.S)
# Name part ends where the episode/season marker starts.
MARKER_RE = re.compile(r"[ ._-]+(?=S\d{1,2}(?:E\d|\b|[ ._-])|Season\b)", re.I)


def norm(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", s.lower())


def year_map(titles: list[str]) -> dict[str, str]:
    """{normalised bare name: year} for "Name (YYYY)" titles; names with 2+ years dropped."""
    out: dict[str, str] = {}
    seen: set[str] = set()
    for t in titles:
        m = YEAR_RE.search(t)
        if not m or not t.rstrip().endswith(")"):
            continue
        k = norm(t[:m.start()])
        if k in seen:
            out.pop(k, None)  # ambiguous: e.g. two shows both called "Eyes"
        else:
            out[k] = m.group(1)
        seen.add(k)
    return out


def add_year(title: str, years: dict[str, str]) -> str:
    m = MARKER_RE.search(title)
    if not m:
        return title
    year = years.get(norm(title[:m.start()]))
    return f"{title[:m.start()]}.{year}{title[m.start():]}" if year else title


def rewrite(xml: str, years: dict[str, str]) -> str:
    def sub(m):
        t = html.unescape(m.group(1))
        new = add_year(t, years)
        return m.group(0) if new == t else f"<title>{html.escape(new, quote=False)}</title>"
    return TITLE_RE.sub(sub, xml)


def sonarr_years() -> dict[str, str]:
    global _series
    if time.time() - _series[0] < SERIES_TTL or not SONARR_KEY:
        return _series[1]
    try:
        req = urllib.request.Request(f"{SONARR}/api/v3/series", headers={"X-Api-Key": SONARR_KEY})
        with urllib.request.urlopen(req, timeout=15) as r:
            _series = (time.time(), year_map([s["title"] for s in json.load(r)]))
    except Exception as e:  # keep serving with the last list; titles just stay unchanged
        print("sonarr series fetch failed:", e, flush=True)
        _series = (time.time(), _series[1])
    return _series[1]


def upstream(qs: dict[str, str]) -> tuple[int, str, str]:
    url = UPSTREAM + "?" + urllib.parse.urlencode(qs)
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": UA}), timeout=60) as r:
            return r.status, r.headers.get("Content-Type", "application/xml"), r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get("Content-Type", "text/plain"), e.read().decode("utf-8", "replace")


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        qs = {k: v[0] for k, v in urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query).items()}
        try:
            code, ctype, body = upstream(qs)
            q = qs.get("q", "")
            if code == 200 and qs.get("t") != "caps" and "<item>" not in body and YEAR_RE.search(q):
                code, ctype, body = upstream(dict(qs, q=YEAR_RE.sub("", q)))
            if code == 200 and qs.get("t") != "caps":
                body = rewrite(body, sonarr_years())
        except Exception as e:
            print("upstream failed:", e, flush=True)
            code, ctype, body = 502, "text/plain", f"TmGHuB unreachable: {e}"
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, fmt, *args):  # default log line holds the apikey from the URL
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
