#!/usr/bin/env python
"""Maintain per-language Jellyfin Collections and keep tags clean.

For every movie and series Jellyfin has indexed:
  * (#2) put it in ONE Collection named after its PRIMARY spoken language
    (from the NFO <language>) — e.g. "Malayalam", "Japanese" — so language is a
    top-level, browsable item on every client (incl. Android TV). Using only the
    primary language avoids dub-heavy titles (anime) landing in many collections.
  * (#3) strip noise tags, keeping only "Country: …" and a single
    "Language: <primary>". Combined with the TMDb ExcludeTags flag this enables,
    the Tags filter stays free of scraped keywords.

Authoritative + idempotent: it also REMOVES items from the wrong language
collection and DELETES managed language collections that end up empty. Only
collections whose name is a known language are ever touched.

Reads the Jellyfin API key from JELLYFIN_API in .env or ~/.env.
"""
import logging
import os
import re
import sys
from collections import defaultdict
from pathlib import Path

import requests
from dotenv import load_dotenv

load_dotenv(Path(__file__).parent / ".env")
load_dotenv(Path.home() / ".env")

import metadata  # noqa: E402  (for the known-language set)

J = os.environ.get("JELLYFIN_URL", "http://127.0.0.1:8096").rstrip("/")
KEY = os.environ.get("JELLYFIN_API") or os.environ.get("JELLYFIN_API_KEY") or ""
# Jellyfin 12 rejects the legacy X-Emby-Token header (EnableLegacyAuthorization=false).
H = {"Authorization": f'MediaBrowser Token="{KEY}"'}

# Jellyfin sees the media under /media (bind mount of ~/Homeshare); translate to
# the host path so we can read the NFO files.
MEDIA_CONTAINER_ROOT = os.environ.get("JELLYFIN_MEDIA_ROOT", "/media")
MEDIA_HOST_ROOT = str(Path(os.environ.get("DOWNLOAD_DIR", "~/Homeshare")).expanduser())

LANG_PREFIX = "Language: "
KNOWN_LANGUAGES = {name.title() for name in metadata._ISO639_2}

logging.basicConfig(format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
                    level=logging.INFO)
log = logging.getLogger("jf-collections")


def _get(path, **params):
    return requests.get(J + path, headers=H, params=params, timeout=30).json()


def _host_path(p: str) -> str:
    if p and p.startswith(MEDIA_CONTAINER_ROOT):
        return MEDIA_HOST_ROOT + p[len(MEDIA_CONTAINER_ROOT):]
    return p


def _primary_language(item: dict) -> str | None:
    """Primary spoken language: NFO <language>, else the first Language: tag."""
    host = _host_path(item.get("Path", ""))
    nfo = None
    if host:
        nfo = (os.path.join(host, "tvshow.nfo") if item.get("Type") == "Series"
               else os.path.splitext(host)[0] + ".nfo")
    if nfo and os.path.isfile(nfo):
        m = re.search(r"<language>([^<]+)</language>",
                      Path(nfo).read_text(encoding="utf-8", errors="ignore"))
        if m:
            return m.group(1).strip()
    for t in item.get("Tags", []) or []:
        if t.startswith(LANG_PREFIX):
            return t[len(LANG_PREFIX):]
    return None


def _ensure_exclude_tags():
    for p in _get("/Plugins"):
        if p.get("Name") == "TMDb":
            pid = p["Id"]
            cfg = _get(f"/Plugins/{pid}/Configuration")
            if not (cfg.get("ExcludeTagsMovies") and cfg.get("ExcludeTagsSeries")):
                cfg["ExcludeTagsMovies"] = True
                cfg["ExcludeTagsSeries"] = True
                requests.post(f"{J}/Plugins/{pid}/Configuration", headers=H,
                              json=cfg, timeout=15)
                log.info("Enabled TMDb ExcludeTags (no more keyword tags)")


def reconcile(dry_run: bool = False) -> None:
    if not KEY:
        log.error("No JELLYFIN_API key configured; skipping collections.")
        return
    uid = _get("/Users")[0]["Id"]
    _ensure_exclude_tags()

    # existing collections: name -> {id, kids}
    cols = {}
    for b in _get("/Items", IncludeItemTypes="BoxSet", Recursive="true").get("Items", []):
        # Movie,Series only: recursive also returns a series' seasons and
        # episodes, which are never `desired` and can't be removed.
        kids = _get("/Items", ParentId=b["Id"], Recursive="true",
                    IncludeItemTypes="Movie,Series").get("Items", [])
        cols[b["Name"]] = {"id": b["Id"], "kids": {k["Id"] for k in kids}}

    items = _get("/Items", IncludeItemTypes="Movie,Series", Recursive="true",
                 Fields="Tags,Path", userId=uid).get("Items", [])
    desired = defaultdict(set)   # language -> {item ids}
    stripped = 0
    for it in items:
        primary = _primary_language(it)
        # (#3) keep only Country tags + the single primary Language tag
        tags = it.get("Tags", []) or []
        clean = [t for t in tags if t.startswith("Country: ")]
        if primary:
            clean.append(f"{LANG_PREFIX}{primary}")
            desired[primary].add(it["Id"])
        if set(clean) != set(tags):
            stripped += 1
            if not dry_run:
                full = _get(f"/Users/{uid}/Items/{it['Id']}")
                full["Tags"] = clean
                requests.post(f"{J}/Items/{it['Id']}", headers=H, json=full, timeout=15)

    # (#2) reconcile each managed language collection to exactly `desired`
    added = removed = created = deleted = 0
    for lang in sorted(KNOWN_LANGUAGES | set(desired)):
        want = desired.get(lang, set())
        col = cols.get(lang)
        if not want:
            if col:                               # emptied managed collection -> delete
                deleted += 1
                if not dry_run:
                    requests.delete(f"{J}/Items/{col['id']}", headers=H, timeout=15)
                log.info("%sdeleted empty collection %r", "[dry] " if dry_run else "", lang)
            continue
        if col is None:
            created += 1
            log.info("%screate collection %r (%d)", "[dry] " if dry_run else "", lang, len(want))
            if not dry_run:
                seed = sorted(want)
                res = requests.post(f"{J}/Collections", headers=H,
                                    params={"Name": lang, "Ids": ",".join(seed)}, timeout=15).json()
                col = cols[lang] = {"id": res["Id"], "kids": set(seed)}
            else:
                continue
        add = want - col["kids"]
        rem = col["kids"] - want
        if add and not dry_run:
            requests.post(f"{J}/Collections/{col['id']}/Items", headers=H,
                          params={"Ids": ",".join(add)}, timeout=15)
        if rem and not dry_run:
            requests.delete(f"{J}/Collections/{col['id']}/Items", headers=H,
                            params={"Ids": ",".join(rem)}, timeout=15)
        added += len(add)
        removed += len(rem)

    # Any collection left holding nothing goes, whatever its name. This catches
    # the ones no language loop above can reach: "jpn" and "und" were raw ISO
    # codes from an older version of this script, sat empty forever, and showed
    # up on the TV as blank tiles. Note this deletes an empty collection made by
    # hand too — an empty collection is indistinguishable from an abandoned one.
    for b in _get("/Items", IncludeItemTypes="BoxSet", Recursive="true").get("Items", []):
        if _get("/Items", ParentId=b["Id"], Recursive="true").get("Items", []):
            continue
        deleted += 1
        log.info("%sdeleted empty collection %r", "[dry] " if dry_run else "", b["Name"])
        if not dry_run:
            requests.delete(f"{J}/Items/{b['Id']}", headers=H, timeout=15)

    log.info("Done: %d tag-cleaned | collections +%d items, -%d items, "
             "%d created, %d deleted | %d language collection(s).",
             stripped, added, removed, created, deleted,
             len([lang for lang in desired if desired[lang]]))


if __name__ == "__main__":
    reconcile(dry_run="--dry-run" in sys.argv)
