"""Parse a downloaded movie filename, look it up on OMDB, save JSON sidecar, rename file.

Filename parsing is done offline with `guessit` (no API key / network needed);
OMDB is queried for the actual metadata used to rename + tag the file.

Usage (CLI):
    uv run python metadata.py /path/to/downloaded.mkv

Also imported by downloader.py as `process_movie`.
"""
import argparse
import json
import logging
import os
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from shutil import which
from xml.dom import minidom

import requests
from dotenv import load_dotenv
from guessit import guessit

import mkv_seek
import providers

HERE = Path(__file__).parent
load_dotenv(HERE / ".env")

OMDB_API_KEY = os.environ.get("OMDB_API_KEY", "")
TMDB_API_KEY = os.environ.get("TMDB_API_KEY", "")
# Where matched movies are filed, one folder per movie (Jellyfin library root).
MOVIES_DIR = Path(
    os.environ.get("MOVIES_DIR", "~/Homeshare/Media/Movies")
).expanduser()
# Where matched TV episodes are filed: Series/Show (Year)/Season NN/...
NO_DIALOGUE = "No Dialogue"

SERIES_DIR = Path(
    os.environ.get("SERIES_DIR", "~/Homeshare/Media/Series")
).expanduser()

# Any metadata provider present enables the hook (filename parsing is offline).
METADATA_ENABLED = bool(OMDB_API_KEY or TMDB_API_KEY)

log = logging.getLogger("metadata")

# OMDB returns spoken languages as English names; map to ISO 639-2/B codes so
# they can be written as audio-track language tags (what Jellyfin filters on).
_ISO639_2 = {
    "malayalam": "mal", "tamil": "tam", "telugu": "tel", "kannada": "kan",
    "hindi": "hin", "bengali": "ben", "marathi": "mar", "punjabi": "pan",
    "gujarati": "guj", "urdu": "urd", "odia": "ori", "oriya": "ori",
    "assamese": "asm", "sanskrit": "san", "nepali": "nep", "sinhala": "sin",
    "english": "eng", "french": "fre", "german": "ger", "spanish": "spa",
    "italian": "ita", "portuguese": "por", "russian": "rus", "japanese": "jpn",
    "korean": "kor", "chinese": "chi", "mandarin": "chi", "cantonese": "chi",
    "arabic": "ara", "persian": "per", "farsi": "per", "turkish": "tur",
    "thai": "tha", "vietnamese": "vie", "indonesian": "ind", "dutch": "dut",
    "swedish": "swe", "norwegian": "nor", "danish": "dan", "finnish": "fin",
    "polish": "pol", "greek": "gre", "hebrew": "heb", "ukrainian": "ukr",
}


def _iso639_2(language_name: str) -> str | None:
    """Map an English language name (OMDB style) to an ISO 639-2/B code."""
    return _ISO639_2.get(language_name.strip().lower())


def _split_omdb_list(value) -> list[str]:
    """Split an OMDB comma-joined field ("Malayalam, Hindi") into clean items."""
    v = _clean(value)
    if not v:
        return []
    return [p.strip() for p in v.split(",") if p.strip() and p.strip() != "N/A"]

_INVALID_FS = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
_TS_PREFIX = re.compile(r"^\d{8}_\d{6}_")
# Short all-caps uploader/group prefix glued to the title, e.g. "MS_", "MM_",
# "CF_". guessit treats these as part of the title, so strip them first.
_UPLOADER_PREFIX = re.compile(r"^[A-Z]{2,4}[_.\s]+")
# YouTube-style 11-char video id (optionally with a trailing "_NN" segment
# number) left in "download as file" names.
_YT_ID = re.compile(r"[_\s-][A-Za-z0-9_-]{11}(?:_\d{1,3})?$")
# Fansub re-release marker glued to the episode number ("S01E01v2", "- 147v2").
# guessit does not recognise it: "S01E01v2" stops matching the SxxEyy pattern
# entirely, so the file falls through to movie handling and gets filed as one.
_VERSION_SUFFIX = re.compile(r"(?<=\d)v\d{1,2}(?!\w)", re.I)
# A 4-digit year glued to the following word: "Anantaram_1987Malyalam".
# No \b in front: "_1987" has no boundary, "_" being a word character.
_GLUED_YEAR = re.compile(r"((?:19|20)\d{2})(?=[A-Za-z])")
# Looks like a release-group / site tag rather than a title word:
# all-caps ("DVDWO", "YIFY") or a caps run glued to lowercase ("YTSmovies").
_JUNK_TOKEN = re.compile(r"^(?:[A-Z0-9]{2,}|[A-Z]{2,}[a-z]+)[a-z0-9]*$")


def _safe_name(name: str) -> str:
    cleaned = _INVALID_FS.sub("_", name).strip(" .")
    return cleaned or "Untitled"


def _strip_timestamp(name: str) -> str:
    return _TS_PREFIX.sub("", name)


_ALIASES_FILE = HERE / "title_aliases.json"


def _norm_title(s: str) -> str:
    return re.sub(r"[^a-z0-9]+", " ", s.lower()).strip()


def _load_title_aliases() -> dict[str, str]:
    try:
        raw = json.loads(_ALIASES_FILE.read_text())
    except FileNotFoundError:
        return {}
    except Exception:
        log.exception("Unreadable %s; continuing without aliases", _ALIASES_FILE)
        return {}
    return {_norm_title(k): v for k, v in raw.items()}


_TITLE_ALIASES = _load_title_aliases()


def _parse_filename(filename: str) -> dict:
    """Extract {title, year} from a release filename using guessit (offline)."""
    base = re.sub(r"\.[^.]+$", "", filename)     # drop extension
    base = _UPLOADER_PREFIX.sub("", base)        # drop MS_/MM_/CF_ style prefix
    # Trailing separators first: a name ending "_Grape_1993_" otherwise gives
    # _YT_ID an exactly-11-character tail to eat, taking the year with it.
    base = base.strip(" _.-")
    # Strip YouTube-rip junk BEFORE guessit, otherwise a trailing video-id or
    # "_43" segment number gets misread as a TV episode number.
    base = _YT_ID.sub("", base)
    # Split a year glued to the next word ("1987Malyalam"), which otherwise
    # hides the year and leaves the whole string as one unindexable title.
    base = _GLUED_YEAR.sub(r"\1 ", base)
    # Drop the "v2"/"v3" re-release marker before guessit sees the episode tag.
    base = _VERSION_SUFFIX.sub("", base)
    # No \b here: "_Full" has no word boundary between "_" and "F".
    base = re.sub(r"[_\s.-]*full[_\s.-]*movie", "", base, flags=re.I)
    base = base.strip(" _.-")
    g = guessit(base)

    # Use guessit's primary title only. Its `alternative_title` tends to catch
    # trailing language/edition noise ("... Malayalam", "... Extended") for
    # regional releases, which pollutes the query.
    title = (g.get("title") or "").strip()

    # Release groups sometimes use a title the metadata providers don't index
    # (often an alternative or manga title), which makes every episode unmatched.
    # title_aliases.json maps those to the canonical provider title.
    canonical = _TITLE_ALIASES.get(_norm_title(title))
    if canonical and canonical != title:
        log.info("Title alias: %r -> %r", title, canonical)
        title = canonical

    gtype, season, episode = g.get("type"), g.get("season"), g.get("episode")
    year = g.get("year")
    # guessit reads a trailing number after the year as an episode and the year
    # itself as the season ("Kanchana_Sita_1977_43", "..._DDP5.1_x2"). No real
    # season is a year, and left alone the file goes down the series path and
    # never matches anything.
    if gtype == "episode" and isinstance(season, int) and 1900 <= season <= 2099:
        log.info("Season %s looks like a year; treating as a movie", season)
        year, gtype, season, episode = year or season, "movie", None, None

    return {
        "title": title,
        "year": year,
        "type": gtype,
        "season": season,
        "episode": episode,
    }


def _alt_titles(title: str) -> list[str]:
    """Fallback queries for a title the providers won't match as-is.

    Deliberately narrow: only tokens that LOOK like a site/uploader tag are
    dropped ("DVDWO Utharam", "Begin Again YTSmovies"). Trimming an ordinary
    word instead would turn "Arikil Oral" into "Oral" and confidently file a
    different film, which is worse than leaving the video in staging.
    """
    words = title.split()
    alts = []
    if len(words) > 1:
        if _JUNK_TOKEN.match(words[0]):
            alts.append(" ".join(words[1:]))
        if _JUNK_TOKEN.match(words[-1]):
            alts.append(" ".join(words[:-1]))
    head = re.match(r"^[A-Za-z]+[-_](.+)", title)   # "Ccineclub-Anantaram"
    if head:
        alts.append(head.group(1))
    # An apostrophe arrives as a separator and guessit leaves it as a lone "s":
    # "What_s_Eating..." -> "What s Eating...", which OMDB does not match.
    apos = re.sub(r"\b(\w+) s\b", r"\1's", title)
    if apos != title:
        alts.append(apos)
    return [a for a in dict.fromkeys(alts) if a and a != title]


def _unique(base: Path, stem: str, suffix: str) -> Path:
    candidate = base / f"{stem}{suffix}"
    if not candidate.exists():
        return candidate
    i = 1
    while True:
        candidate = base / f"{stem}_{i}{suffix}"
        if not candidate.exists():
            return candidate
        i += 1


def _clean(value) -> str | None:
    if value is None:
        return None
    text = str(value).strip()
    if not text or text == "N/A":
        return None
    return text


def _write_nfo(omdb: dict, video_path: Path) -> Path:
    """Write a Kodi/Jellyfin-compatible <name>.nfo next to the video."""
    root = ET.Element("movie")

    def add(tag: str, value) -> None:
        v = _clean(value)
        if v is not None:
            ET.SubElement(root, tag).text = v

    def add_split(tag: str, value, sep: str = ",") -> None:
        v = _clean(value)
        if v is None:
            return
        for item in (p.strip() for p in v.split(sep)):
            if _clean(item) is not None:
                ET.SubElement(root, tag).text = item

    title = _clean(omdb.get("Title")) or video_path.stem
    add("title", title)
    add("originaltitle", title)
    add("sorttitle", title)
    add("year", omdb.get("Year"))
    add("premiered", omdb.get("Released"))
    add("plot", omdb.get("Plot"))
    add("outline", omdb.get("Plot"))
    add("tagline", omdb.get("Awards"))
    add("mpaa", omdb.get("Rated"))
    add("studio", omdb.get("Production"))
    add("country", omdb.get("Country"))
    add("rating", omdb.get("imdbRating"))

    runtime = _clean(omdb.get("Runtime"))
    if runtime:
        m = re.search(r"\d+", runtime)
        if m:
            ET.SubElement(root, "runtime").text = m.group(0)

    votes = _clean(omdb.get("imdbVotes"))
    if votes:
        ET.SubElement(root, "votes").text = votes.replace(",", "")

    add_split("genre", omdb.get("Genre"))
    add_split("director", omdb.get("Director"))
    add_split("credits", omdb.get("Writer"))

    # Spoken languages -> both a Kodi-style <language> element and Jellyfin
    # <tag> facets (Jellyfin exposes <tag> as a filterable "Tags" list). Prefix
    # keeps language tags grouped/recognisable in the Tags filter.
    languages = _split_omdb_list(omdb.get("Language"))
    if languages:
        # Only the PRIMARY spoken language — keeps dub-heavy titles (anime) from
        # polluting multiple language tags/collections.
        ET.SubElement(root, "language").text = languages[0]
        ET.SubElement(root, "tag").text = f"Language: {languages[0]}"
    for ctry in _split_omdb_list(omdb.get("Country")):
        ET.SubElement(root, "tag").text = f"Country: {ctry}"

    for actor in (a.strip() for a in (_clean(omdb.get("Actors")) or "").split(",")):
        if actor:
            actor_el = ET.SubElement(root, "actor")
            ET.SubElement(actor_el, "name").text = actor

    imdb_id = _clean(omdb.get("imdbID"))
    if imdb_id:
        ET.SubElement(root, "id").text = imdb_id
        uniq = ET.SubElement(root, "uniqueid", type="imdb", default="true")
        uniq.text = imdb_id

    poster = _clean(omdb.get("Poster"))
    if poster:
        art = ET.SubElement(root, "art")
        ET.SubElement(art, "poster").text = poster
        ET.SubElement(art, "thumb").text = poster

    pretty = minidom.parseString(ET.tostring(root, encoding="utf-8")).toprettyxml(
        indent="  ", encoding="UTF-8"
    )
    nfo_path = video_path.with_suffix(".nfo")
    nfo_path.write_bytes(pretty)
    return nfo_path


_FFMPEG_META = {  # ffmpeg -metadata key : omdb field
    "title": "Title",
    "date": "Year",
    "artist": "Director",
    "genre": "Genre",
    "synopsis": "Plot",
    "description": "Plot",
    "comment": "imdbID",
}


def _embed_ffmpeg_tags(video_path: Path, omdb: dict) -> bool:
    """Embed metadata into mp4/mov/webm by remuxing with `-c copy` (no re-encode).

    ffmpeg can't edit tags in place, so it rewrites the container to a temp file
    and swaps it in. Stream data is copied, not transcoded, so it's I/O-bound
    (fast) but does rewrite the whole file.
    """
    if which("ffmpeg") is None:
        log.info("ffmpeg not installed; skipping container tag embed for %s",
                 video_path.name)
        return False

    meta_args: list[str] = []
    for key, field in _FFMPEG_META.items():
        v = _clean(omdb.get(field))
        if v is not None:
            meta_args += ["-metadata", f"{key}={v}"]
    langs = ", ".join(_split_omdb_list(omdb.get("Language")))
    if langs:
        meta_args += ["-metadata", f"language={langs}"]

    # Set the audio-stream language flag on untagged tracks (Jellyfin filters
    # on this). ffmpeg addresses audio streams by their audio-relative index.
    lang_code = _primary_language_code(omdb)
    if lang_code:
        for pos in _untagged_audio_positions(video_path):
            meta_args += [f"-metadata:s:a:{pos}", f"language={lang_code}"]

    if not meta_args:
        return False

    tmp = video_path.with_name(f".{video_path.stem}.tagging{video_path.suffix}")
    cmd = ["ffmpeg", "-y", "-v", "error", "-i", str(video_path),
           "-map", "0", "-c", "copy", *meta_args, str(tmp)]
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=1800)
        if result.returncode != 0 or not tmp.exists():
            log.warning("ffmpeg tag embed failed (rc=%s): %s", result.returncode,
                        result.stderr.strip() or result.stdout.strip())
            tmp.unlink(missing_ok=True)
            return False
        tmp.replace(video_path)
        return True
    except Exception:
        log.exception("ffmpeg tag embed errored for %s", video_path.name)
        tmp.unlink(missing_ok=True)
        return False


def _untagged_audio_positions(video_path: Path) -> list[int]:
    """Return 0-based positions (among audio streams) whose language is unset.

    A track already tagged (e.g. release groups often set 'mal'/'tam') is left
    alone; only 'und'/missing tracks are candidates for OMDB-derived tagging.
    """
    if which("ffprobe") is None:
        return []
    cmd = ["ffprobe", "-v", "error", "-select_streams", "a",
           "-show_entries", "stream_tags=language", "-of", "json", str(video_path)]
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        streams = json.loads(out.stdout or "{}").get("streams", [])
    except Exception:
        log.exception("ffprobe failed for %s", video_path.name)
        return []
    positions = []
    for pos, s in enumerate(streams):
        lang = (s.get("tags") or {}).get("language", "").strip().lower()
        if not lang or lang == "und":
            positions.append(pos)
    return positions


def _primary_language_code(omdb: dict) -> str | None:
    langs = _split_omdb_list(omdb.get("Language"))
    return _iso639_2(langs[0]) if langs else None


def _embed_container_tags(video_path: Path, omdb: dict) -> bool:
    """Dispatch to the right in-file tagger for this container."""
    suffix = video_path.suffix.lower()
    if suffix == ".mkv" and which("mkvpropedit") is not None:
        return _embed_mkv_tags(video_path, omdb)
    if suffix in {".mp4", ".m4v", ".mov", ".webm"}:
        return _embed_ffmpeg_tags(video_path, omdb)
    if suffix == ".mkv":
        log.info("mkvpropedit not installed; skipping in-file tag embed for %s "
                 "(install mkvtoolnix-cli for instant in-place mkv tagging)",
                 video_path.name)
    return False


def _embed_mkv_tags(video_path: Path, omdb: dict) -> bool:
    """In-place embed Matroska tags via mkvpropedit. No re-encode."""
    if video_path.suffix.lower() != ".mkv":
        return False
    if which("mkvpropedit") is None:
        log.info("mkvpropedit not installed; skipping container tag embed "
                 "(install mkvtoolnix-cli to enable)")
        return False

    pairs: list[tuple[str, str]] = []

    def add(name: str, value) -> None:
        v = _clean(value)
        if v is not None:
            pairs.append((name, v))

    add("TITLE", omdb.get("Title"))
    add("DATE_RELEASED", omdb.get("Year"))
    add("DIRECTOR", omdb.get("Director"))
    add("ACTOR", omdb.get("Actors"))
    add("GENRE", omdb.get("Genre"))
    add("SYNOPSIS", omdb.get("Plot"))
    add("SUMMARY", omdb.get("Plot"))
    add("LAW_RATING", omdb.get("Rated"))
    add("RATING", omdb.get("imdbRating"))
    add("IMDB", omdb.get("imdbID"))
    add("LANGUAGE", ", ".join(_split_omdb_list(omdb.get("Language"))) or None)

    # Set the language flag on any untagged audio track so Jellyfin's audio
    # language filter works. Release groups usually tag these already; this only
    # fills in 'und'/missing ones from OMDB's primary language.
    lang_code = _primary_language_code(omdb)
    track_edits: list[str] = []
    if lang_code:
        for pos in _untagged_audio_positions(video_path):
            track_edits += ["--edit", f"track:a{pos + 1}",
                            "--set", f"language={lang_code}"]

    if not pairs and not track_edits:
        return False

    cmd = ["mkvpropedit", str(video_path)]
    tmp_path: Path | None = None
    if pairs:
        root = ET.Element("Tags")
        tag = ET.SubElement(root, "Tag")
        targets = ET.SubElement(tag, "Targets")
        ET.SubElement(targets, "TargetTypeValue").text = "50"  # MOVIE
        for name, value in pairs:
            simple = ET.SubElement(tag, "Simple")
            ET.SubElement(simple, "Name").text = name
            ET.SubElement(simple, "String").text = value
        fd, tmp_name = tempfile.mkstemp(suffix=".xml")
        os.close(fd)
        tmp_path = Path(tmp_name)
        ET.ElementTree(root).write(tmp_path, encoding="utf-8", xml_declaration=True)
        cmd += ["--tags", f"global:{tmp_path}"]
        title = _clean(omdb.get("Title"))
        if title:
            cmd += ["--edit", "info", "--set", f"title={title}"]
    cmd += track_edits

    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        if result.returncode != 0:
            log.warning("mkvpropedit failed (rc=%s): %s", result.returncode,
                        result.stderr.strip() or result.stdout.strip())
            return False
        if lang_code and track_edits:
            log.info("Set audio language=%s on %d untagged track(s)",
                     lang_code, len(track_edits) // 4)
        # Growing the Tags element can push mkvpropedit into rewriting the head
        # SeekHead as a stub that only points at a second SeekHead at the end of
        # the file. Jellyfin's Android TV client (ExoPlayer) won't follow that
        # indirection, decides the file has no Cues, and restarts playback from
        # 0 on every seek. Put a first-level Cues entry back.
        mkv_seek.ensure_seekable(video_path)
        return True
    finally:
        if tmp_path is not None:
            tmp_path.unlink(missing_ok=True)


def _download_image(url: str | None, dest_no_ext: Path) -> Path | None:
    """Fetch an image URL to <dest_no_ext>.<ext>, picking ext from the URL."""
    url = _clean(url)
    if not url:
        return None
    try:
        r = requests.get(url, timeout=30)
        r.raise_for_status()
    except Exception:
        log.warning("Image download failed for %s", url)
        return None
    ext = ".jpg"
    lower = url.lower()
    if lower.endswith(".png"):
        ext = ".png"
    elif lower.endswith(".webp"):
        ext = ".webp"
    dest = dest_no_ext.with_name(f"{dest_no_ext.name}{ext}")
    dest.write_bytes(r.content)
    return dest


def _download_poster(omdb: dict, video_path: Path) -> Path | None:
    """Fetch the poster to <basename>-poster.<ext> for Jellyfin."""
    return _download_image(omdb.get("Poster"),
                           video_path.with_name(f"{video_path.stem}-poster"))


def _remove_orphan_sidecars(directory: Path, base_name: str) -> None:
    """Delete stale sidecars (e.g. Jellyfin's auto .nfo) sharing the old name.

    Built by string concatenation, not Path.with_suffix, because release names
    are full of dots ("Perfect.Days.2023...DD5.1") that pathlib misreads as
    extensions.
    """
    for suffix in (".nfo", ".json", "-poster.jpg", "-poster.png", "-poster.webp"):
        sidecar = directory / f"{base_name}{suffix}"
        if sidecar.exists():
            sidecar.unlink(missing_ok=True)
            log.info("Removed stale sidecar %s", sidecar.name)


def _place_file(src: Path, dst: Path, keep_source: bool) -> str:
    """Put the video at dst. Returns the method used: 'move' | 'hardlink' | 'copy'.

    keep_source=True (torrent still seeding) tries a hardlink first — same inode,
    zero extra disk, seeding continues — falling back to a copy across
    filesystems. keep_source=False moves (the normal Telegram-staging case).
    """
    if not keep_source:
        shutil.move(str(src), str(dst))
        return "move"
    try:
        os.link(src, dst)
        return "hardlink"
    except OSError:
        shutil.copy2(src, dst)
        return "copy"


def _language_folder(omdb: dict) -> str:
    """Language subfolder under MOVIES_DIR.

    Each language is its own Jellyfin library, which is the only way Jellyfin
    will give it a home-screen tile and a "Latest in ..." row — a collection
    cannot be a home row. OMDB answers "None" for a film with no spoken
    dialogue, which is a real group but a terrible folder name.
    """
    langs = _split_omdb_list(omdb.get("Language"))
    primary = langs[0] if langs else None
    if not primary or primary.strip().lower() == "none":
        return NO_DIALOGUE
    return _safe_name(primary)


def process_movie(file_path: Path | str, *, keep_source: bool = False) -> bool:
    """Identify + file a movie. Returns True only if the video was actually
    filed into the library (False for skips/misses/errors)."""
    if not METADATA_ENABLED:
        log.error("No metadata provider set (TMDB_API_KEY/OMDB_API_KEY); skipping")
        return False

    file_path = Path(file_path)
    if not file_path.exists():
        log.error("File does not exist: %s", file_path)
        return False

    original_name = file_path.name
    stripped = _strip_timestamp(original_name)
    log.info("Parsing filename: %s", stripped)

    parsed = _parse_filename(stripped)
    title = (parsed.get("title") or "").strip()
    year = parsed.get("year")
    log.info("Extracted: title=%r year=%r type=%r", title, year, parsed.get("type"))

    if not title:
        log.warning("No title extracted; leaving file alone.")
        return False

    try:
        omdb = providers.lookup_movie(title, year)
        # Only with a known year, and only accepting a hit whose year agrees:
        # a trimmed title is a guess, and a confident wrong match would file
        # the wrong movie rather than leave it in staging for a human.
        for alt in (_alt_titles(title) if year else []):
            if omdb.get("Response") == "True":
                break
            log.info("No match for %r; retrying as %r", title, alt)
            cand = providers.lookup_movie(alt, year)
            if cand.get("Response") == "True" and str(year) in str(cand.get("Year", "")):
                omdb = cand
    except Exception:
        log.exception("Movie lookup failed for title=%r year=%r", title, year)
        return False

    record = {
        "original_filename": original_name,
        "parsed": {"title": title, "year": year},
        "metadata": omdb,
    }

    if omdb.get("Response") != "True":
        log.warning("No movie match for %r (%s): %s", title, year, omdb.get("Error"))
        sidecar = file_path.with_suffix(".json")
        sidecar.write_text(json.dumps(record, indent=2, ensure_ascii=False))
        log.info("Wrote unmatched metadata sidecar -> %s", sidecar)
        return False

    canonical_title = omdb.get("Title") or title
    omdb_year = _clean(omdb.get("Year"))
    # Jellyfin/Kodi prefer "Title (Year)" for reliable matching.
    display = f"{canonical_title} ({omdb_year})" if omdb_year else canonical_title
    new_stem = _safe_name(display)

    # File matched movies into their own folder under a per-language library
    # root: Movies/<Language>/Title (Year)/Title (Year).ext
    dest_dir = MOVIES_DIR / _language_folder(omdb) / new_stem
    dest_dir.mkdir(parents=True, exist_ok=True)
    new_path = _unique(dest_dir, new_stem, file_path.suffix)

    # Base name (source filename minus extension) for staging-sidecar cleanup.
    suffix = file_path.suffix
    old_base = original_name[: -len(suffix)] if suffix else original_name
    src_dir = file_path.parent
    mode = _place_file(file_path, new_path, keep_source)
    log.info("%s %s -> %s", mode.capitalize(), original_name, new_path)
    if not keep_source:
        _remove_orphan_sidecars(src_dir, old_base)

    sidecar = new_path.with_suffix(".json")
    sidecar.write_text(json.dumps(record, indent=2, ensure_ascii=False))
    log.info("Wrote JSON sidecar -> %s", sidecar)

    nfo = _write_nfo(omdb, new_path)
    log.info("Wrote Jellyfin/Kodi NFO -> %s", nfo)

    # Never edit a hardlinked file in place — it shares the inode with the
    # still-seeding torrent and would corrupt its hash. The .nfo carries the
    # metadata regardless; copies/moves are independent so tagging is safe.
    if mode == "hardlink":
        log.info("Kept seeding copy (hardlink); skipped in-file tag embed")
    elif _embed_container_tags(new_path, omdb):
        log.info("Embedded in-file container tags into %s", new_path.name)

    poster = _download_poster(omdb, new_path)
    if poster:
        log.info("Downloaded poster -> %s", poster)

    return True


# --------------------------------------------------------------------------- #
# TV series
# --------------------------------------------------------------------------- #
def _first_int(value) -> int | None:
    """guessit may return an int or a list (multi-episode); take the first."""
    if isinstance(value, list):
        value = value[0] if value else None
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def _write_tvshow_nfo(series: dict, show_dir: Path) -> Path:
    """Write the series-level tvshow.nfo (Jellyfin reads it for show metadata)."""
    root = ET.Element("tvshow")

    def add(tag: str, value) -> None:
        v = _clean(value)
        if v is not None:
            ET.SubElement(root, tag).text = v

    def add_split(tag: str, value) -> None:
        for item in _split_omdb_list(value):
            ET.SubElement(root, tag).text = item

    title = _clean(series.get("Title")) or show_dir.name
    add("title", title)
    add("originaltitle", title)
    add("sorttitle", title)
    add("year", series.get("Year"))
    add("premiered", series.get("Released"))
    add("plot", series.get("Plot"))
    add("rating", series.get("imdbRating"))
    add("mpaa", series.get("Rated"))
    add_split("genre", series.get("Genre"))
    for actor in _split_omdb_list(series.get("Actors")):
        actor_el = ET.SubElement(root, "actor")
        ET.SubElement(actor_el, "name").text = actor

    languages = _split_omdb_list(series.get("Language"))
    if languages:
        # Primary spoken language only (see movie NFO note).
        ET.SubElement(root, "language").text = languages[0]
        ET.SubElement(root, "tag").text = f"Language: {languages[0]}"
    for ctry in _split_omdb_list(series.get("Country")):
        ET.SubElement(root, "tag").text = f"Country: {ctry}"

    imdb_id = _clean(series.get("imdbID"))
    if imdb_id:
        ET.SubElement(root, "uniqueid", type="imdb", default="true").text = imdb_id

    pretty = minidom.parseString(ET.tostring(root, encoding="utf-8")).toprettyxml(
        indent="  ", encoding="UTF-8")
    nfo_path = show_dir / "tvshow.nfo"
    nfo_path.write_bytes(pretty)
    return nfo_path


def _write_episode_nfo(episode: dict, series: dict, video_path: Path) -> Path:
    """Write a Kodi/Jellyfin <name>.nfo (<episodedetails>) next to the video."""
    root = ET.Element("episodedetails")

    def add(tag: str, value) -> None:
        v = _clean(value)
        if v is not None:
            ET.SubElement(root, tag).text = v

    add("title", episode.get("Title") or f"Episode {episode.get('Episode')}")
    add("showtitle", series.get("Title"))
    add("season", episode.get("Season"))
    add("episode", episode.get("Episode"))
    add("plot", episode.get("Plot"))
    add("aired", episode.get("Released"))
    add("premiered", episode.get("Released"))
    add("rating", episode.get("imdbRating"))
    for actor in _split_omdb_list(series.get("Actors")):
        actor_el = ET.SubElement(root, "actor")
        ET.SubElement(actor_el, "name").text = actor
    imdb_id = _clean(episode.get("imdbID"))
    if imdb_id:
        ET.SubElement(root, "uniqueid", type="imdb", default="true").text = imdb_id

    pretty = minidom.parseString(ET.tostring(root, encoding="utf-8")).toprettyxml(
        indent="  ", encoding="UTF-8")
    nfo_path = video_path.with_name(f"{video_path.stem}.nfo")
    nfo_path.write_bytes(pretty)
    return nfo_path


def _title_candidates(parsed: dict, alt_titles) -> list[str]:
    """Ordered, de-duplicated show titles to try against the providers."""
    out: list[str] = []
    seen: set[str] = set()
    for t in [parsed.get("title"), *alt_titles]:
        t = (t or "").strip()
        key = _norm_title(t)
        if t and key not in seen:
            seen.add(key)
            out.append(t)
    return out


def process_episode(file_path: Path, parsed: dict, *, keep_source: bool = False,
                    alt_titles=()) -> bool:
    """Identify a TV episode and file it under SERIES_DIR in Jellyfin layout:
    Series/Show (Year)/Season NN/Show (Year) SxxEyy - Episode Title.ext
    Returns True only if the episode was actually filed.
    """
    show = (parsed.get("title") or "").strip()
    season = _first_int(parsed.get("season"))
    episode = _first_int(parsed.get("episode"))
    year = parsed.get("year")

    if not show or episode is None:
        log.warning("Incomplete episode info (show=%r S=%r E=%r); leaving alone.",
                    show, season, episode)
        return False

    # A season-pack folder name ("[Group] Long Title (Alt Title) (Season 01)
    # [1080p]...") often makes guessit glue the whole thing into one title that
    # no provider indexes, which leaves every episode unmatched. Fall back to
    # the other titles we parsed (e.g. from the bare filename) before giving up.
    series = {"Response": "False", "Error": "Series not found!"}
    for candidate in _title_candidates(parsed, alt_titles):
        try:
            result = providers.lookup_series(candidate, year)
        except Exception:
            log.exception("Series lookup failed for %r", candidate)
            continue
        if result.get("Response") == "True":
            series, show = result, candidate
            break
        log.info("No series match for %r; trying next title candidate", candidate)
        series = result

    original_name = file_path.name
    record = {"original_filename": original_name,
              "parsed": {"show": show, "season": season, "episode": episode},
              "series": series}

    if series.get("Response") != "True":
        log.warning("No series match for %r: %s", show, series.get("Error"))
        file_path.with_suffix(".json").write_text(
            json.dumps(record, indent=2, ensure_ascii=False))
        return False

    # Remap absolute anime numbering (e.g. "S01E147" that is really S03E45) and
    # fill in a season when the release gives only an absolute number.
    try:
        resolved_s, resolved_e = providers.resolve_episode(series, season, episode)
    except Exception:
        log.exception("Episode resolution failed; using parsed numbers")
        resolved_s, resolved_e = season, episode
    if (resolved_s, resolved_e) != (season, episode):
        log.info("Remapped S%sE%s -> S%02dE%02d (absolute numbering)",
                 season, episode, resolved_s or 0, resolved_e or 0)
    season, episode = resolved_s, (resolved_e if resolved_e is not None else episode)
    if season is None:
        season = 1
    record["resolved"] = {"season": season, "episode": episode}

    ep = providers.lookup_episode(series, season, episode)
    record["episode"] = ep
    ep.setdefault("Season", season)
    ep.setdefault("Episode", episode)

    show_title = _clean(series.get("Title")) or show
    # OMDB gives a range like "2011–2019"; Jellyfin wants just the start year.
    year_match = re.search(r"\d{4}", _clean(series.get("Year")) or "")
    show_year = year_match.group(0) if year_match else None
    show_name = f"{show_title} ({show_year})" if show_year else show_title
    show_dir = SERIES_DIR / _safe_name(show_name)
    season_dir = show_dir / f"Season {season:02d}"
    season_dir.mkdir(parents=True, exist_ok=True)

    ep_title = _clean(ep.get("Title"))
    stem = f"{_safe_name(show_name)} S{season:02d}E{episode:02d}"
    if ep_title:
        stem = f"{stem} - {_safe_name(ep_title)}"
    new_path = _unique(season_dir, stem, file_path.suffix)

    suffix = file_path.suffix
    old_base = original_name[: -len(suffix)] if suffix else original_name
    src_dir = file_path.parent
    mode = _place_file(file_path, new_path, keep_source)
    log.info("%s %s -> %s", mode.capitalize(), original_name, new_path)
    if not keep_source:
        _remove_orphan_sidecars(src_dir, old_base)

    new_path.with_suffix(".json").write_text(
        json.dumps(record, indent=2, ensure_ascii=False))

    # Series-level nfo + poster once per show.
    if not (show_dir / "tvshow.nfo").exists():
        _write_tvshow_nfo(series, show_dir)
        log.info("Wrote tvshow.nfo -> %s", show_dir / "tvshow.nfo")
    if not any(show_dir.glob("poster.*")):
        if _download_image(series.get("Poster"), show_dir / "poster"):
            log.info("Downloaded series poster -> %s/poster", show_dir.name)

    _write_episode_nfo(ep, series, new_path)
    log.info("Wrote episode NFO -> %s", new_path.with_suffix(".nfo").name)

    # Embed container tags (episode title + audio language) and grab the still.
    # Skip in-place tagging on a hardlink (shared inode with the seeding file).
    embed = {"Title": ep.get("Title") or stem, "Year": series.get("Year"),
             "Genre": series.get("Genre"), "Plot": ep.get("Plot"),
             "Language": series.get("Language"), "imdbID": ep.get("imdbID"),
             "Director": series.get("Director"), "Actors": series.get("Actors"),
             "Rated": series.get("Rated"), "imdbRating": ep.get("imdbRating")}
    if mode == "hardlink":
        log.info("Kept seeding copy (hardlink); skipped in-file tag embed")
    elif _embed_container_tags(new_path, embed):
        log.info("Embedded in-file container tags into %s", new_path.name)
    if ep.get("Still"):
        _download_image(ep.get("Still"), new_path.with_name(f"{new_path.stem}-thumb"))

    return True


def _is_episode(parsed: dict) -> bool:
    """Treat as a TV episode when guessit says so and an episode number exists.
    Season may be absent (absolute-numbered anime like "Show - 147"); it's
    resolved later from the show's real season structure."""
    return (parsed.get("type") == "episode"
            and _first_int(parsed.get("episode")) is not None)


def process_path(file_path: Path | str, *, keep_source: bool = False,
                 name_hint: str | None = None) -> bool:
    """Classify a video file as movie or TV episode and route it accordingly.
    Returns True if the video was filed into the library.

    keep_source=True (torrent still seeding) hardlinks into the library instead
    of moving, so qBittorrent keeps the original file to seed.

    name_hint is a path-like string (e.g. "Show/Season 3/S01E128-...mkv") parsed
    instead of just the basename — folder context lets guessit recover the show
    name for releases that only put it in the parent directory.
    """
    if not METADATA_ENABLED:
        log.error("No metadata provider set (TMDB_API_KEY/OMDB_API_KEY); skipping")
        return False
    file_path = Path(file_path)
    if not file_path.exists():
        log.error("File does not exist: %s", file_path)
        return False
    basename_parsed = _parse_filename(_strip_timestamp(file_path.name))
    parsed = (_parse_filename(_strip_timestamp(name_hint)) if name_hint
              else basename_parsed)
    if _is_episode(parsed):
        log.info("Classified as TV episode: %s", file_path.name)
        return process_episode(file_path, parsed, keep_source=keep_source,
                               alt_titles=(basename_parsed.get("title"),))
    # The hint may carry folder context the basename lacks (and vice versa);
    # trust either one that yields a usable episode before falling back to movie.
    if _is_episode(basename_parsed):
        log.info("Classified as TV episode from filename: %s", file_path.name)
        return process_episode(file_path, basename_parsed, keep_source=keep_source,
                               alt_titles=(parsed.get("title"),))
    return process_movie(file_path, keep_source=keep_source)


def _cli() -> None:
    logging.basicConfig(
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
        level=logging.INFO,
    )
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("files", nargs="+", help="Video file(s) to identify + file")
    parser.add_argument("--movie", action="store_true",
                        help="Force movie handling (skip episode detection)")
    args = parser.parse_args()
    for f in args.files:
        if args.movie:
            process_movie(Path(f))
        else:
            process_path(Path(f))


if __name__ == "__main__":
    _cli()
