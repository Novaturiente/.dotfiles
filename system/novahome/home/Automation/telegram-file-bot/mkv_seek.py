#!/usr/bin/env python3
"""Keep Matroska files seekable for the Jellyfin Android TV client.

Background
----------
Jellyfin's Android TV app uses ExoPlayer, whose MatroskaExtractor builds its
SeekMap purely from the Cues element. It locates Cues by scanning the *first*
SeekHead for a Seek entry whose SeekID is Cues -- it does not follow a
SeekHead -> SeekHead indirection. If no first-level entry names Cues, ExoPlayer
falls back to ``SeekMap.Unseekable`` when it reaches the first Cluster, and
every seek snaps back to 0: the video restarts instead of jumping.

``mkvpropedit`` (which metadata.py uses to embed container tags) grows the Tags
element and relocates it to the end of the file. When the head SeekHead plus
the Void that follows it are too small to hold the updated entry list,
mkvtoolnix rewrites the head SeekHead as a 17-byte stub holding a single entry
that points at a *second* SeekHead appended at the end. Every other player
follows that chain; ExoPlayer does not. So tagging a file silently makes it
unseekable on Android TV.

Repair
------
``ensure_seekable()`` rewrites the head SeekHead in place so that Cues is named
at the first level, reusing the Void that follows it -- a ~70-byte write, no
re-encode, no file copy. The entry pointing at the trailing SeekHead is kept
where it fits, so Tags/Attachments stay reachable exactly as before.

If the header region is too small (or the file has no head SeekHead at all),
it falls back to ``mkvmerge -o`` which rewrites the container with a proper
index. Files with more than one hard link are never patched in place -- that
would rewrite bytes inside a still-seeding torrent -- they go through the
remux path, which writes a fresh inode.
"""

from __future__ import annotations

import logging
import os
import subprocess
import tempfile
from pathlib import Path
from shutil import which

log = logging.getLogger("mkv_seek")

ID_EBML = 0x1A45DFA3
ID_SEGMENT = 0x18538067
ID_SEEKHEAD = 0x114D9B74
ID_INFO = 0x1549A966
ID_TRACKS = 0x1654AE6B
ID_CUES = 0x1C53BB6B
ID_CLUSTER = 0x1F43B675
ID_ATTACHMENTS = 0x1941A469
ID_CHAPTERS = 0x1043A770
ID_TAGS = 0x1254C367
ID_VOID = 0xEC
ID_CRC32 = 0xBF
ID_SEEK = 0x4DBB
ID_SEEKID = 0x53AB
ID_SEEKPOS = 0x53AC

NAMES = {
    ID_SEEKHEAD: "SeekHead", ID_INFO: "Info", ID_TRACKS: "Tracks",
    ID_CUES: "Cues", ID_CLUSTER: "Cluster", ID_ATTACHMENTS: "Attachments",
    ID_CHAPTERS: "Chapters", ID_TAGS: "Tags", ID_VOID: "Void",
}

# Order matters: Cues is what ExoPlayer needs, the trailing SeekHead keeps the
# existing chain to Tags/Attachments alive, the rest are a bonus if they fit.
PRIORITY = (ID_CUES, ID_SEEKHEAD, ID_INFO, ID_TRACKS, ID_TAGS,
            ID_ATTACHMENTS, ID_CHAPTERS)

VIDEO_SUFFIX = ".mkv"


# --------------------------------------------------------------------------
# EBML primitives
# --------------------------------------------------------------------------

def _read_id(fh) -> tuple[int | None, int]:
    b = fh.read(1)
    if not b:
        return None, 0
    n = b[0]
    length = 1 if n >= 0x80 else 2 if n >= 0x40 else 3 if n >= 0x20 else 4 if n >= 0x10 else 0
    if not length:
        return None, 0
    value = n
    rest = fh.read(length - 1)
    if len(rest) != length - 1:
        return None, 0
    for c in rest:
        value = (value << 8) | c
    return value, length


def _read_size(fh) -> tuple[int | None, int]:
    b = fh.read(1)
    if not b:
        return None, 0
    n = b[0]
    length = 0
    for i in range(1, 9):
        if n & (0x80 >> (i - 1)):
            length = i
            break
    if not length:
        return None, 0
    value = n & (0xFF >> length)
    rest = fh.read(length - 1)
    if len(rest) != length - 1:
        return None, 0
    for c in rest:
        value = (value << 8) | c
    if value == (1 << (7 * length)) - 1:   # unknown-size element
        return -1, length
    return value, length


def _enc_uint(value: int, width: int | None = None) -> bytes:
    """Big-endian unsigned int, minimal width unless one is forced."""
    if width is None:
        width = max(1, (value.bit_length() + 7) // 8)
    return value.to_bytes(width, "big")


def _enc_size(value: int) -> bytes:
    """EBML data-size with the smallest legal width."""
    for length in range(1, 9):
        limit = (1 << (7 * length)) - 1
        if value < limit:                       # < , so we never emit "unknown"
            return (value | (1 << (7 * length))).to_bytes(length, "big")
    raise ValueError("size too large")


def _id_bytes(element_id: int) -> bytes:
    return element_id.to_bytes(max(1, (element_id.bit_length() + 7) // 8), "big")


# --------------------------------------------------------------------------
# Parsing
# --------------------------------------------------------------------------

class MkvInfo:
    def __init__(self) -> None:
        self.segment_data = 0          # absolute offset of Segment's first child
        self.top: list[tuple[int, int, int, int]] = []   # (id, start, hdr_len, size)
        self.head_seekhead: tuple[int, int, int] | None = None  # (start, hdr, size)
        self.head_region: int = 0      # bytes available from head SeekHead onward
        self.head_entries: list[int] = []   # SeekIDs named at the first level
        self.positions: dict[int, int] = {}  # element id -> segment-relative pos
        self.trailing_seekhead: int | None = None

    @property
    def seekable_for_exoplayer(self) -> bool:
        return ID_CUES in self.head_entries

    @property
    def has_cues(self) -> bool:
        return ID_CUES in self.positions


def _parse_seekhead(fh, start: int, size: int) -> list[int]:
    """Return the list of SeekIDs named by the SeekHead at `start`."""
    out: list[int] = []
    fh.seek(start)
    end = start + size
    while fh.tell() < end:
        eid, _ = _read_id(fh)
        if eid is None:
            break
        esize, _ = _read_size(fh)
        if esize is None or esize < 0:
            break
        if eid != ID_SEEK:
            fh.seek(esize, 1)
            continue
        sub_end = fh.tell() + esize
        seek_id = None
        while fh.tell() < sub_end:
            sid, _ = _read_id(fh)
            if sid is None:
                break
            ssize, _ = _read_size(fh)
            if ssize is None or ssize < 0:
                break
            data = fh.read(ssize)
            if sid == ID_SEEKID:
                seek_id = int.from_bytes(data, "big")
        if seek_id is not None:
            out.append(seek_id)
    return out


def analyse(path: str | Path, deep: bool = True) -> MkvInfo | None:
    """Walk the Segment's top level. Returns None if this isn't Matroska.

    With ``deep=False`` the walk stops at the first Cluster. That is enough to
    answer `seekable_for_exoplayer` (the head SeekHead lives in the first few
    hundred bytes) and costs one small read instead of seeking through every
    Cluster header in a multi-GB file. Repairing needs ``deep=True``, since the
    Cues/Tags positions being written have to be discovered and verified.
    """
    path = Path(path)
    info = MkvInfo()
    total = path.stat().st_size
    with path.open("rb") as fh:
        eid, _ = _read_id(fh)
        if eid != ID_EBML:
            return None
        esize, _ = _read_size(fh)
        if esize is None or esize < 0:
            return None
        fh.seek(esize, 1)

        eid, _ = _read_id(fh)
        if eid != ID_SEGMENT:
            return None
        seg_size, _ = _read_size(fh)
        if seg_size is None:
            return None
        info.segment_data = fh.tell()
        end = info.segment_data + seg_size if seg_size > 0 else total

        while fh.tell() < end:
            start = fh.tell()
            eid, id_len = _read_id(fh)
            if eid is None:
                break
            esize, size_len = _read_size(fh)
            if esize is None or esize < 0:
                break
            body = fh.tell()
            info.top.append((eid, start, id_len + size_len, esize))
            if eid != ID_CLUSTER and eid != ID_VOID:
                # First occurrence wins; that's what a SeekHead should name.
                info.positions.setdefault(eid, start - info.segment_data)
            if eid == ID_SEEKHEAD:
                if info.head_seekhead is None:
                    info.head_seekhead = (start, id_len + size_len, esize)
                    info.head_entries = _parse_seekhead(fh, body, esize)
                    fh.seek(body)
                elif info.trailing_seekhead is None:
                    info.trailing_seekhead = start - info.segment_data
            if eid == ID_CLUSTER and not deep:
                break
            fh.seek(esize, 1)

    # Rewritable header space: the head SeekHead plus any Void right after it.
    if info.head_seekhead is not None:
        sh_start, sh_hdr, sh_size = info.head_seekhead
        cursor = sh_start + sh_hdr + sh_size
        region_end = cursor
        for eid, start, hdr, size in info.top:
            if start < cursor:
                continue
            if start == cursor and eid == ID_VOID:
                cursor = start + hdr + size
                region_end = cursor
                continue
            break
        info.head_region = region_end - sh_start
    return info


# --------------------------------------------------------------------------
# Building a replacement SeekHead
# --------------------------------------------------------------------------

def _seek_entry(seek_id: int, position: int, pos_width: int | None = None) -> bytes:
    sid = _id_bytes(seek_id)
    body = (_id_bytes(ID_SEEKID) + _enc_size(len(sid)) + sid
            + _id_bytes(ID_SEEKPOS) + _enc_size(len(_enc_uint(position, pos_width)))
            + _enc_uint(position, pos_width))
    return _id_bytes(ID_SEEK) + _enc_size(len(body)) + body


def _build_seekhead(entries: list[tuple[int, int]], pad_last: int = 0) -> bytes:
    body = b""
    for index, (seek_id, position) in enumerate(entries):
        width = None
        if pad_last and index == len(entries) - 1:
            width = max(1, (position.bit_length() + 7) // 8) + pad_last
        body += _seek_entry(seek_id, position, width)
    return _id_bytes(ID_SEEKHEAD) + _enc_size(len(body)) + body


def _void(length: int) -> bytes:
    """A Void element occupying exactly `length` bytes (>= 2)."""
    if length < 2:
        raise ValueError("void needs at least 2 bytes")
    for size_len in range(1, 9):
        payload = length - 1 - size_len
        if payload < 0:
            continue
        encoded = (payload | (1 << (7 * size_len))).to_bytes(size_len, "big")
        if len(encoded) == size_len and payload < (1 << (7 * size_len)) - 1:
            return _id_bytes(ID_VOID) + encoded + b"\0" * payload
    raise ValueError("cannot build void")


def _plan_patch(info: MkvInfo) -> bytes | None:
    """Return exactly `info.head_region` bytes of replacement, or None."""
    if info.head_seekhead is None or not info.has_cues:
        return None
    region = info.head_region

    candidates: list[tuple[int, int]] = []
    for eid in PRIORITY:
        if eid == ID_SEEKHEAD:
            if info.trailing_seekhead is not None:
                candidates.append((eid, info.trailing_seekhead))
        elif eid in info.positions:
            candidates.append((eid, info.positions[eid]))

    # Greedily keep the highest-priority entries that still fit, leaving room
    # for a Void (2 bytes minimum) to fill any slack.
    for count in range(len(candidates), 0, -1):
        entries = candidates[:count]
        if not any(e[0] == ID_CUES for e in entries):
            continue
        blob = _build_seekhead(entries)
        slack = region - len(blob)
        if slack < 0:
            continue
        if slack == 0:
            return blob
        if slack == 1:
            # One orphan byte: widen the last SeekPosition instead of padding.
            blob = _build_seekhead(entries, pad_last=1)
            if len(blob) == region:
                return blob
            continue
        return blob + _void(slack)
    return None


# --------------------------------------------------------------------------
# Repair
# --------------------------------------------------------------------------

def _remux(path: Path) -> bool:
    if which("mkvmerge") is None:
        log.warning("mkvmerge not installed; cannot repair %s "
                    "(install mkvtoolnix-cli)", path.name)
        return False
    fd, tmp_name = tempfile.mkstemp(suffix=".mkv", dir=str(path.parent))
    os.close(fd)
    tmp = Path(tmp_name)
    try:
        result = subprocess.run(
            ["mkvmerge", "--quiet", "-o", str(tmp), str(path)],
            capture_output=True, text=True, timeout=3600,
        )
        # mkvmerge returns 1 for warnings while still writing a valid file.
        if result.returncode > 1 or not tmp.exists() or tmp.stat().st_size == 0:
            log.warning("mkvmerge failed (rc=%s) for %s: %s", result.returncode,
                        path.name, (result.stderr or result.stdout).strip()[:300])
            return False
        check = analyse(tmp)
        if check is None or not check.seekable_for_exoplayer:
            log.warning("mkvmerge output for %s is still not seekable; "
                        "leaving original alone", path.name)
            return False
        os.chmod(tmp, path.stat().st_mode & 0o7777)
        os.replace(tmp, path)
        log.info("Repaired seek index by remuxing %s", path.name)
        return True
    except subprocess.TimeoutExpired:
        log.warning("mkvmerge timed out on %s", path.name)
        return False
    finally:
        tmp.unlink(missing_ok=True)


def ensure_seekable(path: str | Path, allow_remux: bool = True,
                    dry_run: bool = False) -> bool:
    """Make `path`'s Cues reachable from the first-level SeekHead.

    Returns True if the file was changed (or would be, under dry_run).
    Safe to call on any file: non-Matroska and already-good files are no-ops.
    """
    path = Path(path)
    if path.suffix.lower() != VIDEO_SUFFIX:
        return False
    try:
        info = analyse(path, deep=False)
        if info is None or info.seekable_for_exoplayer:
            return False
        # Broken: now pay for the full walk to locate Cues/Tags.
        info = analyse(path, deep=True)
    except OSError as exc:
        log.warning("Could not read %s: %s", path.name, exc)
        return False
    if info is None or info.seekable_for_exoplayer:
        return False
    if not info.has_cues:
        # No index at all -- only a remux can build one.
        if allow_remux and not dry_run:
            return _remux(path)
        log.info("%s has no Cues element; needs a remux to become seekable",
                 path.name)
        return bool(allow_remux)

    linked = path.stat().st_nlink > 1
    patch = None if linked else _plan_patch(info)

    if patch is None:
        reason = ("file is hardlinked (likely a seeding torrent)" if linked
                  else "header region too small")
        if not allow_remux:
            log.info("%s needs repair but in-place patch is impossible (%s)",
                     path.name, reason)
            return False
        if dry_run:
            log.info("would remux %s (%s)", path.name, reason)
            return True
        return _remux(path)

    if dry_run:
        log.info("would patch %s in place (%d bytes at offset %d)",
                 path.name, len(patch), info.head_seekhead[0])
        return True

    offset = info.head_seekhead[0]
    with path.open("r+b") as fh:
        fh.seek(offset)
        fh.write(patch)
        fh.flush()
        os.fsync(fh.fileno())

    check = analyse(path)
    if check is None or not check.seekable_for_exoplayer:
        log.warning("In-place patch of %s did not take; falling back to remux",
                    path.name)
        return _remux(path) if allow_remux else False
    log.info("Repaired seek index in place: %s", path.name)
    return True


# --------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------

def _iter_mkvs(roots):
    for root in roots:
        root = Path(root).expanduser()
        if root.is_file():
            yield root
        elif root.is_dir():
            yield from sorted(root.rglob("*.mkv"))


def sweep(roots, allow_remux: bool = True) -> int:
    """Repair every unseekable MKV under `roots`. Returns the number fixed.

    Detection reads only each file's header, so this is cheap enough to run at
    the end of every library scan. It also catches files that arrived broken
    from the release group, not just ones our own tagging step damaged.
    """
    fixed = 0
    for path in _iter_mkvs(roots):
        try:
            info = analyse(path, deep=False)
            if info is None or info.seekable_for_exoplayer:
                continue
            if ensure_seekable(path, allow_remux=allow_remux):
                fixed += 1
        except OSError as exc:
            log.warning("Seek-index check failed for %s: %s", path, exc)
    return fixed


def main() -> int:
    import argparse

    default_roots = [
        os.environ.get("MOVIES_DIR", "~/Homeshare/Media/Movies"),
        os.environ.get("SERIES_DIR", "~/Homeshare/Media/Series"),
    ]
    parser = argparse.ArgumentParser(
        description="Report/repair MKVs whose Cues are unreachable from the "
                    "first-level SeekHead (Jellyfin Android TV can't seek them).")
    parser.add_argument("paths", nargs="*", default=default_roots,
                        help="files or directories (default: library roots)")
    parser.add_argument("--fix", action="store_true",
                        help="repair instead of only reporting")
    parser.add_argument("--no-remux", action="store_true",
                        help="only do in-place patches, never rewrite a file")
    args = parser.parse_args()

    logging.basicConfig(level=logging.INFO, format="%(message)s")

    ok = broken = fixed = failed = 0
    for path in _iter_mkvs([Path(p) for p in args.paths]):
        try:
            info = analyse(path, deep=False)
        except OSError as exc:
            print(f"ERR     {path}: {exc}")
            continue
        if info is None:
            continue
        if info.seekable_for_exoplayer:
            ok += 1
            continue
        broken += 1
        names = [NAMES.get(e, hex(e)) for e in info.head_entries]
        detail = f"head SeekHead names {names or '[]'}, region={info.head_region}B"
        if not args.fix:
            print(f"BROKEN  {path}\n        {detail}")
            continue
        if ensure_seekable(path, allow_remux=not args.no_remux):
            fixed += 1
        else:
            failed += 1
            print(f"FAILED  {path}\n        {detail}")

    verb = "repaired" if args.fix else "need repair"
    print(f"\n{ok} ok, {broken} {verb}"
          + (f" ({fixed} fixed, {failed} failed)" if args.fix else ""))
    return 1 if (broken and not args.fix) or failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
