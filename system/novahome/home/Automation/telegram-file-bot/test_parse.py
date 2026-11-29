"""Offline self-check for filename parsing. Run: .venv/bin/python test_parse.py

No network: only _parse_filename and _alt_titles, which are the parts that
silently misfile a download when they regress.
"""
from metadata import _parse_filename, _alt_titles

# filename -> (title, year, type)
CASES = {
    # A year read as a season sent these down the series path and they never matched.
    "Kanchana_Sita_1977_43.webm": ("Kanchana Sita", 1977, "movie"),
    "MS_Jana_Nayagan_2026_Tamil_720p_ZEE5_WEBDL_DDP5.1_x2.mkv":
        ("Jana Nayagan", 2026, "movie"),
    # A trailing "_" gave the YouTube-id regex an 11-character tail to eat.
    "What_s_Eating_Gilbert_Grape_1993_.mkv":
        ("What s Eating Gilbert Grape", 1993, "movie"),
    # Year glued to the next word hid both the year and the title.
    "Ccineclub-Anantaram_1987Malyalam_Old_Movie.mp4":
        ("Ccineclub-Anantaram", 1987, "movie"),
    # Ordinary releases must keep parsing as they did.
    "Avatar.2009.mkv": ("Avatar", 2009, "movie"),
    "Vada_Chennai_2018_Tamil_1080p_WEBDL.mkv": ("Vada Chennai", 2018, "movie"),
}

EPISODES = {
    "Show.Name.S02E05.1080p.mkv": (2, 5),
    "[Judas] Some Anime - S01E01v2.mkv": (1, 1),
}

# title -> alternates that must / must not be tried on a lookup miss
ALTS_CONTAIN = {
    "DVDWO Utharam": "Utharam",
    "Begin Again YTSmovies": "Begin Again",
    "Ccineclub-Anantaram": "Anantaram",
    "What s Eating Gilbert Grape": "What's Eating Gilbert Grape",
}

for name, (title, year, kind) in CASES.items():
    got = _parse_filename(name)
    assert got["title"] == title, (name, got["title"], title)
    assert got["year"] == year, (name, got["year"], year)
    assert got["type"] == kind, (name, got["type"], kind)

for name, (season, episode) in EPISODES.items():
    got = _parse_filename(name)
    assert got["type"] == "episode", (name, got)
    assert (got["season"], got["episode"]) == (season, episode), (name, got)

for title, wanted in ALTS_CONTAIN.items():
    assert wanted in _alt_titles(title), (title, _alt_titles(title))

# An ordinary word is never dropped: "Oral" would confidently match a different
# 2013 film and misfile the video, which is worse than leaving it in staging.
assert _alt_titles("Arikil Oral") == [], _alt_titles("Arikil Oral")

print("ok:", len(CASES) + len(EPISODES) + len(ALTS_CONTAIN) + 1, "checks passed")
