"""Scan media libraries + staging for un-identified videos and file them.

Walks each root and, for every video file that has NO sibling `.nfo` (our marker
of an already-processed file), hands it to `metadata.process_path`, which
identifies it (movie vs TV episode), fetches metadata (TMDB -> OMDB), and files
it into the Movies/Series library with `.nfo`, poster and embedded tags.

Idempotent: processed files gain a sibling `.nfo`, so re-runs skip them. A file
that couldn't be matched keeps a `.json` sidecar and is skipped on later runs
unless `--retry` is given (so we don't re-query the provider every scan).

Usage:
    uv run python scan_library.py                 # scan default roots
    uv run python scan_library.py /path/a /path/b # scan specific roots
    uv run python scan_library.py --dry-run       # list what would be processed
    uv run python scan_library.py --retry         # re-attempt previously-unmatched
"""
import argparse
import fcntl
import logging
import os
import time
from pathlib import Path

from dotenv import load_dotenv

HERE = Path(__file__).parent
load_dotenv(HERE / ".env")

import metadata  # noqa: E402  (after load_dotenv so its config picks up .env)
import jellyfin  # noqa: E402
import jellyfin_collections  # noqa: E402
import mkv_seek  # noqa: E402

VIDEO_EXTS = {
    ".mkv", ".mp4", ".webm", ".avi", ".mov", ".m4v", ".mpg", ".mpeg",
    ".ts", ".m2ts", ".wmv", ".flv", ".ogv", ".3gp",
}

STAGING = Path(
    os.environ.get("DOWNLOAD_DIR", "~/Homeshare/Telegram")
).expanduser() / "Videos"
DEFAULT_ROOTS = [STAGING, metadata.MOVIES_DIR, metadata.SERIES_DIR]

LOCK_PATH = Path(
    os.environ.get("XDG_CACHE_HOME", str(Path.home() / ".cache"))
) / "media-scan" / "scan.lock"

log = logging.getLogger("scan-library")


def _sidecar(video: Path, ext: str) -> Path:
    """Sibling path with a given extension, dot-safe for release names."""
    base = video.name[: -len(video.suffix)] if video.suffix else video.name
    return video.parent / f"{base}{ext}"


def _is_new_video(p: Path, retry: bool) -> bool:
    if p.suffix.lower() not in VIDEO_EXTS:
        return False
    if _sidecar(p, ".nfo").exists():
        return False  # already processed
    if not retry and _sidecar(p, ".json").exists():
        return False  # previously attempted, unmatched — don't re-query
    return True


def iter_new_videos(root: Path, min_age: int, retry: bool):
    """Yield unprocessed videos under a root. A root that is itself a video file
    (e.g. a specific path from the torrent hook) is yielded directly, bypassing
    the age guard since it was handed to us explicitly."""
    if not root.exists():
        log.info("Root does not exist, skipping: %s", root)
        return
    if root.is_file():
        if _is_new_video(root, retry):
            yield root
        return
    now = time.time()
    for p in sorted(root.rglob("*")):
        if not p.is_file() or not _is_new_video(p, retry):
            continue
        try:
            if now - p.stat().st_mtime < min_age:
                log.info("Skipping (modified %ds ago, may be downloading): %s",
                         int(now - p.stat().st_mtime), p.name)
                continue
        except FileNotFoundError:
            continue
        yield p


def main() -> None:
    logging.basicConfig(
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
        level=logging.INFO,
    )
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("roots", nargs="*", help="Directories to scan (default: "
                    "staging Videos + Movies + Series)")
    ap.add_argument("--min-age", type=int, default=120,
                    help="Skip files modified within N seconds (in-progress "
                         "downloads). Default 120.")
    ap.add_argument("--retry", action="store_true",
                    help="Re-attempt files with an existing .json (unmatched)")
    ap.add_argument("--keep", action="store_true",
                    help="Hardlink into the library instead of moving (keeps the "
                         "source for torrent seeding)")
    ap.add_argument("--dry-run", action="store_true",
                    help="List what would be processed without changing anything")
    ap.add_argument("--fail-if-none", action="store_true",
                    help="Exit 4 if nothing was filed (used by the torrent hook)")
    args = ap.parse_args()

    if not metadata.METADATA_ENABLED:
        log.error("No metadata provider configured (set TMDB_API_KEY and/or "
                  "OMDB_API_KEY in .env). Nothing to do.")
        raise SystemExit(1)

    roots = [Path(r).expanduser() for r in args.roots] or DEFAULT_ROOTS

    # Single-instance lock so the timer never overlaps a long-running scan.
    LOCK_PATH.parent.mkdir(parents=True, exist_ok=True)
    lock_file = open(LOCK_PATH, "w")
    try:
        fcntl.flock(lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        log.info("Another scan is already running; exiting.")
        return

    log.info("Provider: %s", "TMDB+OMDB" if metadata.TMDB_API_KEY
             else "OMDB only")
    found = processed = filed = 0
    for root in roots:
        log.info("Scanning %s", root)
        for video in iter_new_videos(root, args.min_age, args.retry):
            found += 1
            if args.dry_run:
                log.info("[dry-run] would process: %s%s", video,
                         " (keep source)" if args.keep else "")
                continue
            try:
                if metadata.process_path(video, keep_source=args.keep):
                    filed += 1
                processed += 1
            except Exception:
                log.exception("Failed to process %s", video)
    log.info("Done. new videos found=%d, processed=%d, filed=%d%s",
             found, processed, filed, " (dry-run)" if args.dry_run else "")

    # Any MKV whose Cues aren't named by the first-level SeekHead is unseekable
    # on Jellyfin's Android TV client (ExoPlayer restarts playback from 0 on
    # every seek). Cheap header-only check; repairs in place. Catches both our
    # own tagging damage and releases that arrive that way.
    if not args.dry_run:
        try:
            repaired = mkv_seek.sweep([metadata.MOVIES_DIR, metadata.SERIES_DIR])
            if repaired:
                log.info("Repaired seek index on %d file(s)", repaired)
        except Exception:
            log.exception("Seek-index sweep failed")

    if filed and not args.dry_run:
        jellyfin.refresh()

    # Keep per-language collections + clean tags in sync (best-effort; new items
    # from this run get picked up once Jellyfin has indexed them, next cycle).
    if not args.dry_run:
        try:
            jellyfin_collections.reconcile()
        except Exception:
            log.exception("Language-collection reconcile failed")

    # For the torrent hook: signal (exit 4) that nothing was filed, so the
    # caller leaves the torrent + its files untouched instead of removing them.
    if args.fail_if_none and filed == 0:
        raise SystemExit(4)


if __name__ == "__main__":
    main()
