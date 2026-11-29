"""Movie / series metadata providers: TMDB (primary) + OMDB (fallback).

Both sources are normalized to the SAME OMDB-shaped dict so downstream code
(the .nfo writer, the container tagger) is source-agnostic. Common keys:

    Response, Source, Title, Year, Released, Runtime, Genre, Director, Writer,
    Actors, Plot, Language, Country, Poster, imdbID, imdbRating, Rated

Series records additionally carry internal `_tmdb_id` / `_query_title` used to
fetch episodes. Episode records add Season, Episode, and (optional) Still.
"""
import contextlib
import logging
import os
import re
from pathlib import Path

import requests
from babelfish import Language
from dotenv import load_dotenv

HERE = Path(__file__).parent
load_dotenv(HERE / ".env")

OMDB_API_KEY = os.environ.get("OMDB_API_KEY", "")
TMDB_API_KEY = os.environ.get("TMDB_API_KEY", "")
# api.tmdb.org, not api.themoviedb.org: the ISP resets the TLS handshake to
# the latter (plain HTTP to it answers 200, so it is SNI filtering, not
# routing). Same API, same key; this alias is not blocked.
TMDB_API = "https://api.tmdb.org/3"
TMDB_IMG = "https://image.tmdb.org/t/p/original"

log = logging.getLogger("providers")


def _clean(value) -> str | None:
    if value is None:
        return None
    text = str(value).strip()
    return text if text and text != "N/A" else None


def _collapse_vowels(text: str) -> str:
    """Fold repeated vowels ("Vaariyellu" -> "Variyellu") to bridge the common
    transliteration variance in Indian-language titles."""
    return re.sub(r"([aeiou])\1+", r"\1", text, flags=re.I)


def _miss(error: str) -> dict:
    return {"Response": "False", "Error": error}


# --------------------------------------------------------------------------- #
# OMDB
# --------------------------------------------------------------------------- #
def _omdb_get(params: dict) -> dict:
    r = requests.get("http://www.omdbapi.com/",
                     params={"apikey": OMDB_API_KEY, **params}, timeout=15)
    r.raise_for_status()
    return r.json()


def omdb_movie(title: str, year: int | None) -> dict:
    """Exact title -> without year -> search -> vowel-collapsed search."""
    if year:
        res = _omdb_get({"t": title, "y": year, "type": "movie"})
        if res.get("Response") == "True":
            res["Source"] = "omdb"
            return res
    res = _omdb_get({"t": title, "type": "movie"})
    if res.get("Response") == "True":
        res["Source"] = "omdb"
        return res
    queries = [title]
    collapsed = _collapse_vowels(title)
    if collapsed != title:
        queries.append(collapsed)
    for q in queries:
        s = _omdb_get({"s": q, "type": "movie"})
        hits = s.get("Search") or []
        if hits:
            full = _omdb_get({"i": hits[0]["imdbID"]})
            if full.get("Response") == "True":
                full["Source"] = "omdb"
                return full
    return _miss(res.get("Error", "Movie not found!"))


def omdb_series(title: str, year: int | None) -> dict:
    params: dict[str, str | int] = {"t": title, "type": "series"}
    if year:
        params["y"] = year
    res = _omdb_get(params)
    if res.get("Response") != "True" and year:
        res = _omdb_get({"t": title, "type": "series"})
    if res.get("Response") == "True":
        res["Source"] = "omdb"
        res["_query_title"] = res.get("Title") or title
        return res
    return _miss(res.get("Error", "Series not found!"))


def omdb_episode(series: dict, season: int, episode: int) -> dict:
    res = _omdb_get({"t": series.get("_query_title") or series.get("Title"),
                     "Season": season, "Episode": episode})
    if res.get("Response") == "True":
        res["Source"] = "omdb"
        return res
    return _miss(res.get("Error", "Episode not found!"))


# --------------------------------------------------------------------------- #
# TMDB
# --------------------------------------------------------------------------- #
def _tmdb_get(path: str, **params) -> dict | None:
    try:
        r = requests.get(f"{TMDB_API}/{path}",
                         params={"api_key": TMDB_API_KEY, **params}, timeout=15)
        r.raise_for_status()
        return r.json()
    except Exception:
        log.exception("TMDB request failed: %s", path)
        return None


def _tmdb_people(credits: dict) -> tuple[str | None, str | None, str | None]:
    crew = credits.get("crew", [])
    directors = [c["name"] for c in crew if c.get("job") == "Director"]
    writers = [c["name"] for c in crew if c.get("department") == "Writing"]
    actors = [c["name"] for c in credits.get("cast", [])[:6]]
    return (", ".join(directors) or None,
            ", ".join(dict.fromkeys(writers)) or None,
            ", ".join(actors) or None)


def _tmdb_common(d: dict) -> dict:
    # TMDB's "xx" ("No Language") becomes OMDB's "None", which metadata maps
    # to the No Dialogue folder/collection; otherwise it gets a library-less
    # "No Language" folder.
    # The original language goes first: spoken_languages order is arbitrary
    # (North 24 Kaatham lists Gujarati before its Malayalam), and the first
    # entry picks the library folder.
    orig = d.get("original_language")
    spoken = sorted(d.get("spoken_languages", []),
                    key=lambda s: s.get("iso_639_1") != orig)
    langs = ["None" if s.get("iso_639_1") == "xx" else s.get("english_name")
             for s in spoken if s.get("english_name")]
    if not langs and d.get("original_language") == "xx":
        langs = ["None"]
    elif not langs and d.get("original_language"):
        # TMDB leaves spoken_languages empty for some regional films; without
        # this they land in "No Dialogue".
        with contextlib.suppress(Exception):
            langs = [Language.fromalpha2(d["original_language"]).name]
    countries = [c.get("name") for c in d.get("production_countries", [])
                 if c.get("name")]
    genres = [g["name"] for g in d.get("genres", [])]
    poster = d.get("poster_path")
    vote = d.get("vote_average")
    return {
        "Genre": ", ".join(genres) or None,
        "Plot": d.get("overview") or None,
        "Language": ", ".join(langs) or None,
        "Country": ", ".join(countries) or None,
        "Poster": (TMDB_IMG + poster) if poster else None,
        "imdbRating": f"{vote:.1f}" if vote else None,
    }


def tmdb_movie(title: str, year: int | None) -> dict:
    params: dict[str, str | int] = {"query": title}
    if year:
        params["year"] = year
    search = _tmdb_get("search/movie", **params)
    results = (search or {}).get("results") or []
    if not results and year:
        search = _tmdb_get("search/movie", query=title)
        results = (search or {}).get("results") or []
    if not results:
        return _miss("TMDB: no movie match")
    d = _tmdb_get(f"movie/{results[0]['id']}",
                  append_to_response="credits,external_ids")
    if not d:
        return _miss("TMDB: detail fetch failed")
    director, writer, actors = _tmdb_people(d.get("credits", {}))
    rd = d.get("release_date") or ""
    rec = {
        "Response": "True", "Source": "tmdb",
        "Title": d.get("title") or d.get("original_title"),
        "Year": rd[:4] or None,
        "Released": rd or None,
        "Runtime": f"{d.get('runtime')} min" if d.get("runtime") else None,
        "Director": director, "Writer": writer, "Actors": actors,
        "imdbID": (d.get("external_ids") or {}).get("imdb_id") or None,
        "Rated": None,
        **_tmdb_common(d),
    }
    return rec


def tmdb_series(title: str, year: int | None) -> dict:
    params: dict[str, str | int] = {"query": title}
    if year:
        params["first_air_date_year"] = year
    search = _tmdb_get("search/tv", **params)
    results = (search or {}).get("results") or []
    if not results and year:
        search = _tmdb_get("search/tv", query=title)
        results = (search or {}).get("results") or []
    if not results:
        return _miss("TMDB: no series match")
    tv_id = results[0]["id"]
    d = _tmdb_get(f"tv/{tv_id}", append_to_response="credits,external_ids")
    if not d:
        return _miss("TMDB: detail fetch failed")
    director, writer, actors = _tmdb_people(d.get("credits", {}))
    fad = d.get("first_air_date") or ""
    runtimes = d.get("episode_run_time") or []
    rec = {
        "Response": "True", "Source": "tmdb",
        "Title": d.get("name") or d.get("original_name"),
        "Year": fad[:4] or None,
        "Released": fad or None,
        "Runtime": f"{runtimes[0]} min" if runtimes else None,
        "Director": director, "Writer": writer, "Actors": actors,
        "imdbID": (d.get("external_ids") or {}).get("imdb_id") or None,
        "Rated": None,
        "_tmdb_id": tv_id,
        "_query_title": d.get("name"),
        "_seasons": [(s.get("season_number"), s.get("episode_count"))
                     for s in d.get("seasons", [])],
        **_tmdb_common(d),
    }
    return rec


def tmdb_episode(series: dict, season: int, episode: int) -> dict:
    tv_id = series.get("_tmdb_id")
    if not tv_id:
        return _miss("TMDB: no series id")
    ep = _tmdb_get(f"tv/{tv_id}/season/{season}/episode/{episode}")
    if not ep or not ep.get("success", True):
        return _miss("TMDB: episode not found")
    still = ep.get("still_path")
    vote = ep.get("vote_average")
    return {
        "Response": "True", "Source": "tmdb",
        "Title": ep.get("name") or None,
        "Season": season, "Episode": episode,
        "Released": ep.get("air_date") or None,
        "Plot": ep.get("overview") or None,
        "imdbRating": f"{vote:.1f}" if vote else None,
        "Still": (TMDB_IMG + still) if still else None,
    }


# --------------------------------------------------------------------------- #
# Absolute-episode-number handling (anime packs often number 1..N across all
# seasons, e.g. "S01E147" that is really S03E45). We remap using the show's real
# per-season episode counts.
# --------------------------------------------------------------------------- #
_SEASON_CACHE: dict = {}


def season_episode_counts(series: dict) -> list[tuple[int, int]]:
    """Ordered [(season_number, episode_count), ...] for regular seasons (no
    specials). From TMDB's `seasons` array, or by enumerating OMDB seasons."""
    key = series.get("imdbID") or series.get("_query_title") or series.get("Title")
    if key in _SEASON_CACHE:
        return _SEASON_CACHE[key]

    counts: list[tuple[int, int]] = []
    if series.get("_seasons"):  # TMDB
        for num, cnt in series["_seasons"]:
            try:
                n, c = int(num), int(cnt)
            except (TypeError, ValueError):
                continue
            if n >= 1 and c > 0:
                counts.append((n, c))
    elif OMDB_API_KEY and (series.get("_query_title") or series.get("Title")):
        title = series.get("_query_title") or series.get("Title")
        try:
            total = int(series.get("totalSeasons") or 0)
        except (TypeError, ValueError):
            total = 0
        k = 1
        while (not total or k <= total) and k <= 60:
            sr = _omdb_get({"t": title, "Season": k})
            if sr.get("Response") != "True":
                break
            counts.append((k, len(sr.get("Episodes") or [])))
            k += 1

    counts.sort()
    _SEASON_CACHE[key] = counts
    return counts


def resolve_episode(series: dict, season: int | None, episode: int | None
                    ) -> tuple[int | None, int | None]:
    """Map a parsed (season, episode) to the real (season, episode).

    Trusts an explicit season/episode when it's valid for the show. Otherwise
    (episode exceeds that season's length, or no season given) treats `episode`
    as an ABSOLUTE number and walks the per-season counts to find where it lands.
    """
    if episode is None:
        return season, episode
    counts = season_episode_counts(series)
    if not counts:
        return (season if season is not None else 1), episode

    per_season = dict(counts)
    # Absolute numbering is only ever labelled S01 or with no season at all
    # ("Show - 147"). An explicit season >1 (or a within-range S01 episode) is a
    # real season number and must be trusted — providers often group anime
    # seasons/cours differently than releases, so never "correct" those.
    if season not in (None, 1):
        return season, episode
    if season == 1 and episode <= per_season.get(1, 0):
        return season, episode

    remaining = episode  # treat as an absolute number and walk the seasons
    for snum, cnt in counts:
        if remaining <= cnt:
            return snum, remaining
        remaining -= cnt
    return (season if season is not None else counts[-1][0]), episode


# --------------------------------------------------------------------------- #
# Public API — try TMDB first (better coverage), fall back to OMDB.
# --------------------------------------------------------------------------- #
def _year_ok(rec: dict, year: int | None) -> bool:
    """Both providers retry WITHOUT the year when the dated search misses and
    take the top hit blindly; reject a hit more than a year off, or a mangled
    title (`L on The Professional 1996`) files an unrelated film (a 2016
    documentary). Better left in staging than confidently wrong."""
    m = re.match(r"\d{4}", str(rec.get("Year") or ""))
    return not (year and m) or abs(int(m.group()) - int(year)) <= 1


def lookup_movie(title: str, year: int | None) -> dict:
    if TMDB_API_KEY:
        rec = tmdb_movie(title, year)
        if rec.get("Response") == "True" and _year_ok(rec, year):
            return rec
    if OMDB_API_KEY:
        rec = omdb_movie(title, year)
        if rec.get("Response") != "True" or _year_ok(rec, year):
            return rec
        return _miss(f"Only match {rec.get('Title')!r} ({rec.get('Year')}) is off the file's year {year}")
    return _miss("No metadata provider configured (set TMDB_API_KEY/OMDB_API_KEY)")


def lookup_series(title: str, year: int | None) -> dict:
    if TMDB_API_KEY:
        rec = tmdb_series(title, year)
        if rec.get("Response") == "True":
            return rec
    if OMDB_API_KEY:
        return omdb_series(title, year)
    return _miss("No metadata provider configured (set TMDB_API_KEY/OMDB_API_KEY)")


def lookup_episode(series: dict, season: int, episode: int) -> dict:
    if series.get("Source") == "tmdb":
        rec = tmdb_episode(series, season, episode)
        if rec.get("Response") == "True":
            return rec
    if OMDB_API_KEY:
        return omdb_episode(series, season, episode)
    return _miss("Episode not found")
