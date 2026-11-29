# telegram-file-bot

Telegram **userbot** (Telethon) that auto-downloads files into `~/Homeshare/Telegram/<category>/`. No 20 MB cap — handles movies, ISOs, etc. (Telegram's per-file ceiling is 2 GB, or 4 GB with Premium.)

It logs in **as you** using your phone number, then watches a chat — by default your own **Saved Messages** — and saves any file that lands there. Workflow: open Telegram → tap *Saved Messages* (or forward into it) → drop the file → done.

## What you need to do

### 1. Get your Telegram API credentials

1. Open <https://my.telegram.org> and log in with your phone number.
2. Click **API development tools**.
3. Create an app (any name, e.g. "file-downloader"; platform: Desktop).
4. Copy the **api_id** (number) and **api_hash** (string).

### 2. Configure

```fish
cd /home/nova/Automation/telegram-file-bot
cp .env.example .env
$EDITOR .env
```

Fill in `TELEGRAM_API_ID` and `TELEGRAM_API_HASH`. Leave `SOURCE_CHAT=me` for Saved Messages.

### 3. One-time login

```fish
uv sync
uv run python login.py
```

You'll be prompted (in the terminal) for:
- Your **phone number** (with country code, e.g. `+11234567890`)
- The **code** Telegram sends to your other devices
- Your **2FA password** if you have one set

On success it prints `Logged in as @yourname` and creates `telegram-file-bot.session` next to the script. **Guard this file like a password** — anyone with it has access to your Telegram account. (It's already in `.gitignore`.)

### 4. Test run

```fish
uv run python downloader.py
```

In Telegram, open **Saved Messages** and send/forward any file. You should see download progress in the terminal and the file appear under `~/Homeshare/Telegram/`. Stop with Ctrl-C.

### 5. Run as a background service

```fish
mkdir -p ~/.config/systemd/user
cp telegram-file-bot.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now telegram-file-bot.service
sudo loginctl enable-linger nova   # keep it running after logout
```

Check status / follow logs:

```fish
systemctl --user status telegram-file-bot.service
journalctl --user -u telegram-file-bot.service -f
```

## Where files land

```
~/Homeshare/Telegram/Documents/      # ISOs, zips, PDFs, anything not media-typed
~/Homeshare/Telegram/Photos/
~/Homeshare/Telegram/Videos/         # movies, mp4s
~/Homeshare/Telegram/Audio/          # music files
~/Homeshare/Telegram/Voice/          # voice notes
~/Homeshare/Telegram/VideoNotes/     # round video messages
~/Homeshare/Telegram/Animations/     # GIFs
```

Filenames are prefixed with `YYYYMMDD_HHMMSS_`; collisions get `_1`, `_2`, …

## Using a different source chat

Set `SOURCE_CHAT` in `.env`:

- `me` — your Saved Messages (default; only you can post there).
- `@somegroup` — a public group/channel by username.
- `-1001234567890` — a **private** group/channel by numeric ID.

### Finding the ID of a private channel

Private channels have no `@username`, so you need the numeric ID. After `login.py` has run, list everything you're in:

```fish
cd /home/nova/Automation/telegram-file-bot
uv run python list_chats.py
```

You'll see rows like:

```
             ID  KIND        TITLE / USERNAME
----------------------------------------------------------------------
  -1001234567890  Channel     My movies
   -987654321     Chat        Family group
       12345678   User        Some Friend
```

Copy the ID of "My movies" (negative number, starts with `-100` for channels) into `.env`:

```
SOURCE_CHAT=-1001234567890
```

Then restart the service:

```fish
systemctl --user restart telegram-file-bot.service
```

From now on, any file posted in that channel auto-downloads. If you're the only poster you can ignore `ALLOWED_SENDER_IDS`; otherwise set it to your own ID (or a comma-separated list) to ignore files from other admins.

## Metadata hook (auto-rename + JSON sidecar for movies)

When a file lands in `Videos/`, `downloader.py` can call `metadata.py` to:

1. Strip the `YYYYMMDD_HHMMSS_` prefix, drop any short uploader prefix (`MS_`, `MM_`, `CF_`), and parse `title` + `year` **offline with [`guessit`](https://github.com/guessit-io/guessit)** — no API key, no network, no quota (handles arbitrary formats like `MS_Spa_2026_Malayalam_1080p_DS4K_10bit_WEBR.mkv`). Files `guessit` identifies as TV episodes are left untouched (this hook is movies-only).
2. Resolve on **OMDB** with progressive fallbacks: exact title (`t=`) with year → without year → full-text **search** (`s=`) → search with repeated vowels collapsed (`Vaariyellu`→`Variyellu`, bridging Indian-language transliteration variance). The first hit is fetched in full by IMDb id. This matches most regional films that a plain `t=` lookup misses.
3. File the movie into its own folder under `MOVIES_DIR` (default `~/Homeshare/Media/Movies`) as `Title (Year)/Title (Year).ext` — Jellyfin/Kodi's recommended layout. Unmatched files stay in the staging `Videos/` folder.
4. Write a Jellyfin/Kodi `<title>.nfo` with `<genre>` plus `<tag>` facets for each spoken **language** and **country** (Jellyfin exposes these in its Genres and Tags filters). Includes the IMDB ID so it won't be re-identified online. Any stale auto-generated `.nfo` sharing the old filename is removed.
5. Write a `<title>.json` sidecar with the raw OMDB response (for debugging).
6. Embed in-file container tags (title, year, director, genre, plot, rating, **language**): `mkvpropedit` for `.mkv` (in-place, no re-encode — needs `mkvtoolnix-cli`); `ffmpeg -c copy` remux for `.mp4/.m4v/.mov/.webm`. Also sets the **audio-track language flag** on any untagged (`und`) audio stream from OMDB's primary language — this is what Jellyfin's audio-language filter reads.
7. Download the OMDB poster to `<title>-poster.jpg`.

After processing, the library looks like:

```
~/Homeshare/Media/Movies/
  Spa (2026)/
    Spa (2026).mkv          ← video (container + audio-language tags embedded)
    Spa (2026).nfo          ← Jellyfin/Kodi metadata (genre + language/country tags)
    Spa (2026)-poster.jpg   ← poster art
    Spa (2026).json         ← raw OMDB response (debug)
```

Point your Jellyfin movie library at `~/Homeshare/Media/Movies`. Genre, Tags
(language/country), and audio-language filters then work after a library scan.

`.mkv` in-place tagging needs `mkvtoolnix-cli` (without it the `.nfo` still gives Jellyfin everything; only the embedded container tags are skipped):

```fish
sudo pacman -S mkvtoolnix-cli
```

### Enable it

Add to `.env`:

```
TMDB_API_KEY=...        # https://www.themoviedb.org/settings/api (free) — primary
OMDB_API_KEY=...        # https://www.omdbapi.com/apikey.aspx (free tier) — fallback
```

The hook auto-enables when **either** key is present (you'll see `Metadata hook: ON` in the log on startup). TMDB is tried first (better TV + regional coverage), falling back to OMDB. Filename parsing is fully offline (`guessit`). Restart the service after editing `.env`.

### Test it standalone

You can run the metadata script directly against an already-downloaded file (for re-processing, or to debug):

```fish
uv run python metadata.py ~/Homeshare/Telegram/Videos/20260529_210657_MS_Spa_2026_Malayalam_1080p_DS4K_10bit_MMAX_WEBR.mkv
```

It logs each step. On success the file becomes `Spa (2026).mkv` (or whatever OMDB returns as canonical Title/Year) with `Spa (2026).json` next to it.

### What if OMDB doesn't find the movie, or the filename is misparsed?

It still writes a sidecar (`<original-stem>.json` with the failure payload), but does **not** rename the video. Inspect the sidecar's `parsed` field to see what `guessit` extracted, then retry `metadata.py` manually. Parsing is deterministic and offline, so if a title comes out wrong you can adjust the prefix/junk regexes at the top of `metadata.py` or the `_parse_filename` cleanup.

## Using a proxy

If your network blocks Telegram (e.g. ISP/backbone filtering), set `TELEGRAM_PROXY` in `.env`. When unset, the client connects directly.

```
# pick ONE form:
TELEGRAM_PROXY=socks5://127.0.0.1:1080
TELEGRAM_PROXY=socks5://user:pass@proxy.example.com:1080
TELEGRAM_PROXY=socks4://10.0.0.1:9050
TELEGRAM_PROXY=http://proxy.local:8080
TELEGRAM_PROXY=mtproxy://<secret-hex>@mtproxy.example.com:443
```

Credentials with special characters must be URL-encoded (`@` → `%40`). MTProxy uses Telegram's own protocol — supply the hex secret as the URL "user" portion. All three entrypoints (`login.py`, `list_chats.py`, `downloader.py`) honour the same variable; restart the systemd unit after changing it.

## Caveats

- **Live only**: the downloader processes files sent *while it's running*. If the service was down, just re-forward the file into Saved Messages.
- **Per-file size cap**: 2 GB on a normal account, 4 GB with Telegram Premium. Telegram itself enforces this.
- **Session security**: `*.session` is an active login. If it leaks, log out the session via Telegram's *Settings → Devices*.

## Library scanner (movies *and* series)

`scan_library.py` reconciles your media on demand or on a timer. It walks the
staging `Videos/` folder **and** the `Movies`/`Series` library roots, and for
every video with **no sibling `.nfo`** (the marker of an already-processed file)
it hands the file to the same identify-and-file pipeline the download hook uses.
Movies vs TV episodes are told apart by `guessit` (an episode needs both a
season and an episode number); episodes are filed as
`Series/Show (Year)/Season NN/Show (Year) SxxEyy - Episode Title.ext` with a
`tvshow.nfo`, folder `poster.jpg`, per-episode `.nfo`, and embedded tags.

It's idempotent (processed files gain a `.nfo` so re-runs skip them) and
single-instance locked (the timer never overlaps a long scan). Files modified in
the last 120s are skipped so in-progress downloads aren't grabbed.

```fish
uv run python scan_library.py                  # scan default roots
uv run python scan_library.py /some/dir        # scan specific dirs
uv run python scan_library.py --dry-run        # show what would happen
uv run python scan_library.py --retry          # re-attempt previously-unmatched
```

A systemd user timer (`media-scan.timer`) runs it every 30 min:

```fish
systemctl --user enable --now media-scan.timer
systemctl --user start media-scan.service      # run once now
journalctl --user -u media-scan.service -f      # watch it
```

### qBittorrent auto-import (`torrent-sync.py`)

Completed video files are imported into the library **as they finish** — so
episodes of a still-downloading season pack become watchable immediately,
without waiting for the whole torrent. `torrent-sync.py` polls the qBittorrent
WebUI API (`/torrents/info`, `/torrents/files`) and for every video file that is
100% complete and not yet imported, **hardlinks** it into `Movies`/`Series`
(`process_path(..., keep_source=True)` — the torrent is still active, so the file
must not be moved or edited; the `.nfo` still carries full metadata). The file's
path relative to its save folder is passed as `name_hint` so `guessit` can pick
up the show name / season from parent folders.

When a torrent is 100% complete **and every one of its video files has been
imported**, the torrent is removed with `deleteFiles=true` — the library
hardlinks retain the data, so `~/Downloads` is cleaned. If any video file is
unmatched, the torrent is left in place (nothing that isn't already in the
library is ever deleted). Torrents with no video files (games, ISOs) are never
touched. An optional `QBIT_CATEGORY` in `.env` restricts auto-import to one
qBittorrent category (empty = all torrents).

Triggers (both run the same poller, flock-guarded so they never overlap):
- `media-torrent-import.timer` — every 3 min (catches per-file completions
  during a download).
- `media-torrent-import.path` — watches `qbittorrent/config/scan-queue.txt`;
  qBittorrent's on-finished hook (`/config/on-complete.sh`, set via WebUI API)
  `touch`es it for an immediate sync on completion.

State (which files are imported) lives in `~/.cache/media-scan/torrent-sync-state.json`.
Needs `QBIT_URL`/`QBIT_USER`/`QBIT_PASS` in `.env`.

```fish
systemctl --user enable --now media-torrent-import.timer media-torrent-import.path
uv run python torrent-sync.py          # run once by hand
```

Seeding note: finalize removes the torrent (stops seeding) to keep `~/Downloads`
clean — matching the "clean Downloads" choice. To seed first, set a ratio/seed-
time limit in qBittorrent; imports still happen as files complete.

## Files

- `downloader.py` — the long-running listener
- `metadata.py` — identify-and-file pipeline: offline `guessit` parser, provider lookup, JSON sidecar, `.nfo`, poster, in-file container + audio-language tags, movie/episode routing (`process_path`)
- `providers.py` — metadata sources: TMDB (primary) + OMDB (fallback), normalized to one shape; movie / series / episode lookups
- `scan_library.py` — library + staging scanner (CLI, driven by `media-scan.timer`); `--keep` hardlinks instead of moving
- `torrent-sync.py` + `media-torrent-import.{service,timer,path}` — poll qBittorrent and import completed video files (even mid-download) into the library
- `../qbittorrent/config/on-complete.sh` — in-container hook qBittorrent runs on torrent completion (pokes an immediate sync)
- `jellyfin.py` — best-effort `POST /Library/Refresh` after new media is filed (reads `JELLYFIN_API` from `.env` or `~/.env`; no-op if unset)
- `jellyfin_collections.py` — maintains per-**language** Jellyfin Collections (from each title's primary spoken language) and strips scraped keyword tags to keep only `Language:`/`Country:`; authoritative + idempotent, run from `scan_library.py` and standalone (`--dry-run`)
- `login.py` — one-time interactive login that creates the `.session` file
- `list_chats.py` — prints all your dialogs with IDs (for finding a private channel's ID)
- `pyproject.toml` — dependencies (`telethon`, `cryptg`, `python-dotenv`, `requests`, `guessit`)
- `.env.example` — config template; copy to `.env`
- `telegram-file-bot.service` — systemd user unit for the downloader
- `media-scan.service` / `media-scan.timer` — periodic library scanner
