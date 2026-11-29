#!/usr/bin/env python
"""Poll qBittorrent and import completed video files as they finish — so
episodes of a still-downloading season pack become watchable immediately.

For every torrent:
  * each video file that is 100% complete and not yet imported is HARDLINKED
    into the Jellyfin library (keep_source=True: the torrent is still active, so
    the file must not be moved or edited in place). The file's path relative to
    the save folder is passed to the identifier so folder context (show name,
    season) is available.
  * when the whole torrent is complete AND every video file has been imported,
    the torrent is removed with deleteFiles=true. The library hardlinks retain
    the data, so ~/Downloads is cleaned.

Torrents with no video files (games, ISOs) are never touched. Unmatched video
files leave the torrent in place (nothing is deleted that isn't in the library).

Idempotent via a small JSON state file; single-instance via flock. qBittorrent
API creds come from .env (QBIT_URL / QBIT_USER / QBIT_PASS).
"""
import fcntl
import json
import logging
import os
from pathlib import Path

import requests
from dotenv import load_dotenv

HERE = Path(__file__).parent
load_dotenv(HERE / ".env")

import metadata  # noqa: E402
import jellyfin  # noqa: E402
from scan_library import VIDEO_EXTS  # noqa: E402

QBIT_URL = os.environ.get("QBIT_URL", "http://127.0.0.1:8090").rstrip("/")
QBIT_USER = os.environ.get("QBIT_USER", "")
QBIT_PASS = os.environ.get("QBIT_PASS", "")
# Optional safety valve: only auto-import torrents in this qBittorrent category
# (empty = all torrents). Assign torrents a category to opt them in/out.
QBIT_CATEGORY = os.environ.get("QBIT_CATEGORY", "").strip()
# Sonarr/Radarr import and remove their own torrents; touching them here would
# delete the download before the arr app imports it (see ../arr/NOTES.md).
ARR_CATEGORIES = {"sonarr", "radarr"}

CACHE = Path(os.environ.get("XDG_CACHE_HOME", str(Path.home() / ".cache"))) / "media-scan"
STATE_PATH = CACHE / "torrent-sync-state.json"
LOCK_PATH = CACHE / "torrent-sync.lock"

logging.basicConfig(format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
                    level=logging.INFO)
log = logging.getLogger("torrent-sync")


def _load_state() -> dict:
    try:
        return json.loads(STATE_PATH.read_text())
    except (FileNotFoundError, ValueError):
        return {}


def _save_state(state: dict) -> None:
    STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
    STATE_PATH.write_text(json.dumps(state, indent=2))


def _login() -> requests.Session | None:
    s = requests.Session()
    s.headers["Referer"] = QBIT_URL
    try:
        r = s.post(f"{QBIT_URL}/api/v2/auth/login",
                   data={"username": QBIT_USER, "password": QBIT_PASS}, timeout=15)
    except Exception:
        log.exception("qBittorrent unreachable at %s", QBIT_URL)
        return None
    if r.status_code not in (200, 204):
        log.error("qBittorrent login failed (HTTP %s)", r.status_code)
        return None
    return s


def main() -> None:
    if not metadata.METADATA_ENABLED:
        log.error("No metadata provider configured; nothing to do.")
        return
    if not (QBIT_USER and QBIT_PASS):
        log.error("QBIT_USER/QBIT_PASS not set in .env; cannot talk to qBittorrent.")
        return

    CACHE.mkdir(parents=True, exist_ok=True)
    lock = open(LOCK_PATH, "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        log.info("Another sync is running; exiting.")
        return

    s = _login()
    if s is None:
        return

    params = {"category": QBIT_CATEGORY} if QBIT_CATEGORY else {}
    torrents = s.get(f"{QBIT_URL}/api/v2/torrents/info", params=params, timeout=15).json()
    state = _load_state()
    new_state: dict = {}
    imported_count = 0

    for t in torrents:
        if t.get("category") in ARR_CATEGORIES:
            continue
        h = t["hash"]
        save_path = t["save_path"]
        try:
            files = s.get(f"{QBIT_URL}/api/v2/torrents/files",
                          params={"hash": h}, timeout=15).json()
        except Exception:
            log.exception("Could not list files for %s", t.get("name"))
            new_state[h] = state.get(h, {"imported": [], "unmatched": []})
            continue

        st = {"imported": list(state.get(h, {}).get("imported", [])),
              "unmatched": list(state.get(h, {}).get("unmatched", []))}
        video_idxs = []
        for i, f in enumerate(files):
            if Path(f["name"]).suffix.lower() not in VIDEO_EXTS:
                continue
            video_idxs.append(i)
            if i in st["imported"] or i in st["unmatched"]:
                continue
            if f.get("progress", 0) < 1.0:
                continue  # not finished yet
            full = Path(save_path) / f["name"]
            if not full.exists():
                continue
            log.info("Importing completed file: %s", f["name"])
            try:
                ok = metadata.process_path(full, keep_source=True, name_hint=f["name"])
            except Exception:
                log.exception("Import failed for %s", full)
                ok = False
            (st["imported"] if ok else st["unmatched"]).append(i)
            if ok:
                imported_count += 1

        # Finalize: whole torrent done AND every video file imported (none
        # unmatched / pending) -> remove torrent + its download files; the
        # library hardlinks keep the data, so Downloads is cleaned.
        torrent_done = t.get("progress", 0) >= 1.0
        fully_imported = bool(video_idxs) and all(i in st["imported"] for i in video_idxs)
        if torrent_done and fully_imported:
            log.info("Torrent complete + fully imported; removing %r", t.get("name"))
            try:
                s.post(f"{QBIT_URL}/api/v2/torrents/delete",
                       data={"hashes": h, "deleteFiles": "true"}, timeout=15)
            except Exception:
                log.exception("Failed to remove torrent %s", h)
                new_state[h] = st
            # dropped from state (torrent gone)
        else:
            new_state[h] = st

    _save_state(new_state)
    if imported_count:
        jellyfin.refresh()
    log.info("Sync done: %d torrent(s) tracked, %d file(s) imported this run.",
             len(new_state), imported_count)


if __name__ == "__main__":
    main()
