# arr stack (Sonarr, Radarr, Prowlarr, OmniArr)

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Compose stack (2026-11-08): Sonarr `:8989`, Radarr `:7878`, Prowlarr `:9696` (Nyaa, YTS, Knaben, TPB, EZTV, 1337x, TamilMV via own `tamilmv-torznab` bridge; FlareSolverr for Cloudflare sites), OmniArr dashboard `:8787`, bound to loopback + Tailscale IP, proxied at `{sonarr,radarr,prowlarr,omniarr}.novarch.site` (NPM hosts 14-17). Uses qBittorrent categories `sonarr`/`radarr`, which `torrent-sync.py` skips. **Kodi `.nfo` metadata must stay on** or `media-scan` moves their files. Login creds in mode-600 `arr/.env`. Detail: `arr/NOTES.md`.


Added 2026-11-08 to auto-grab new anime episodes. One compose stack, four containers, all on the external `nginx-proxy-manager_default` network so NPM proxies by container name (no ufw rule needed).

| Service | Port (127.0.0.1 + 100.88.215.101) | URL | NPM host id |
|---|---|---|---|
| Sonarr | 8989 | https://sonarr.novarch.site | 14 |
| Radarr | 7878 | https://radarr.novarch.site | 15 |
| Prowlarr | 9696 | https://prowlarr.novarch.site | 16 |
| OmniArr 1.2.4 | 8787 | https://omniarr.novarch.site | 17 |

OmniArr (`wonderalice/omniarr`, pinned) is only a dashboard over Jellyfin, Sonarr, Radarr and qBittorrent. Sonarr is what finds and grabs episodes; Prowlarr feeds it indexers, synced into both apps: **Nyaa.si** (anime) and **YTS** (movies, base URL `https://yts.gg/` — `yts.mx` and most mirrors are blocked or 403 from here; added 2026-11-08), plus general public sites **Knaben** (aggregator, `knaben.org`) and **The Pirate Bay** (added 2026-11-08). **EZTV** (TV only, `eztvx.to`) and **1337x** (`1337x.to`) are Cloudflare-protected, so they carry the Prowlarr tag `flaresolverr`, which routes them through the FlareSolverr indexer proxy (`http://flaresolverr:8191/`, 60 s timeout). Any other Cloudflare-blocked site: add that tag. If a Prowlarr sync logs `409 Conflict ... UNIQUE constraint failed: Indexers.Name`, two syncs overlapped; run Sync App Indexers again. Malayalam/Tamil releases (TamilMV, TamilBlasters) are not on any of these: a search for Eyes (2026) found nothing.

## TamilMV bridge (`tamilmv-torznab/`, added 2026-11-08)

Prowlarr has no TamilMV definition, so `tamilmv-torznab/app.py` (stdlib Python, `python:3.13-alpine`, no host port) serves Torznab at `http://tamilmv-torznab:8080/api`, added in Prowlarr as Generic Torznab "TamilMV". It searches the Invision forum (`search_and_or=and`, newest first, top 12 topics), fetches each topic and returns **one release per magnet**, named and sized from the magnet's own `dn=`/`xl=`. Empty queries (RSS) read the homepage for movies and the six `NN-web-series-tv-shows` forums for TV; the forum URL **must keep its slug** or TamilMV serves the homepage. Seeders are hard-coded to 1 (the site shows none). Test: `cd tamilmv-torznab && python3 test_app.py`.

- **Domain moves:** set `TAMILMV_URL` in compose (2026-11-08: `www.1tamilmv.io`; `1tamilmv.fi` redirects there).
- **FlareSolverr** (`flaresolverr` container, `http://flaresolverr:8191/v1`) is used only when a plain request gets 403/503 or a Cloudflare challenge page; at setup TamilMV served no challenge.
- Many TamilMV topics, especially new OTT series such as Eyes (2026), are "View Online" only with no magnet, so they never appear. Sonarr parses `Show (2026) S01 EP (01-06)` as a full-season pack.

## TmGHuB (private tracker, added 2026-11-12)

Malayalam/Tamil movies and series. Prowlarr indexer id 8, **Generic Torznab** (not the built-in `tmghub` Cardigann definition: the site switched off username/password login for apps, so that one fails with "No form found"). URL `https://tmghub.org`, API path `/tmgu/torznab.php`, API key from the site's Feeds page (`index.php?page=feeds`, "Make my API key"; a new key kills the old one). Seed Ratio 1.0, Seed Time 4320 min set on the indexer: **private tracker, keep seeding** or the account gets banned. Site limit: 60 requests/min. Results map to Torznab 5000 (TV) and 2000 (Movies), synced to Sonarr and Radarr. Site login in mode-600 `arr/.env` is not stored; user holds it.

- **Year proxy `tmghub-torznab/`** (2026-11-12): Prowlarr's Base URL is `http://tmghub-torznab:8080`, not the site. TVDB names some shows `Eyes (2026)`; Sonarr then searches `Eyes 2026` (TmGHuB finds nothing) and rejects `Eyes.S01...` as `Unknown Series`, in search and RSS. The proxy retries a no-hit query without the trailing year, and inserts the year into titles whose bare name matches a `Name (YYYY)` series in Sonarr (`Eyes.2026.S01...`; series list via `SONARR_API_KEY` in `.env`, cached 10 min; names shared by two years are left alone). It must send a browser User-Agent: Cloudflare gives Python-urllib `403 error code: 1010`. Test: `cd tmghub-torznab && python3 test_app.py`.
- **Pushing a release by hand** (`/api/v3/release/push`): use `http://prowlarr:9696/...` in `downloadUrl`, not `localhost` (Sonarr's container can't reach it: "Couldn't add release"). A push that only maps via `tvdbId` downloads but then stops at `importBlocked` ("release was matched to series by ID. Automatic import is not possible"): import by hand with `GET /api/v3/manualimport?downloadId=<hash>` (no `seriesId`: it fails if the series folder does not exist yet) and then the `ManualImport` command with `importMode: auto` (hardlinks, so seeding continues). Eyes (2026) needed this on 2026-11-12.
- Jellyfin API from the host: send `Authorization: MediaBrowser Token="<key>"`; `X-Emby-Token` got 401.

## Credentials

- Sonarr/Radarr/Prowlarr: since 2026-11-25 `AuthenticationMethod=External` (no own login); Authelia guards `*.novarch.site` and bypasses `^/api` for key-based apps (`../authelia/NOTES.md`). Direct ports have no login now; API still needs the key. To revert: set `Forms` in `config.xml` and restart (`ARR_USER`/`ARR_PASS` in mode-600 `arr/.env`).
- API keys: `<ApiKey>` in `arr/<app>/config.xml`.
- OmniArr: master password set on first visit; its state is encrypted in `arr/omniarr/omniarr.secure.json`.

## Wiring (how it was configured)

Done by a one-off API script (not kept). To redo by hand:

- Download client in Sonarr/Radarr: qBittorrent at `host.docker.internal:8090`, creds from `telegram-file-bot/.env`, category `sonarr` / `radarr` (qBittorrent category save paths `~/Homeshare/Downloads/sonarr`, `~/Homeshare/Downloads/radarr`). qBittorrent's **Default Torrent Management Mode is Automatic** (`auto_tmm_enabled`, switched on 2026-11-08); without it category save paths are ignored and everything lands in `~/Downloads`. Uncategorised torrents still go to `~/Downloads`.
- Sonarr/Radarr mount **only** `/home/nova/Homeshare` (same path as in qBittorrent, so no remote path mapping). Do not add `~/Downloads` back as a second mount: a hardlink between two bind mounts fails with `Cross-device link` (EXDEV) even on one filesystem, and Sonarr silently falls back to copying (this happened on day one: Cowboy Bebop was stored twice until relinked). Since 2026-11-29 `~/Homeshare` is a symlink to `/mnt/storage/Homeshare`; paths in Sonarr/Radarr stayed the same, hardlinks re-tested OK.
- Root folders: Sonarr `~/Homeshare/Media/Series` (shared with the bot); Radarr one per `Media/Movies/<Language>` folder.
- **Language folder hook** (2026-11-12): OmniArr adds every movie under one root folder (`Media/Movies/English`). Radarr Connect "Language folder" (Custom Script, On Movie Added) runs `radarr/scripts/language-folder.sh`, which moves the new movie to `Media/Movies/<TMDb original language>` when that folder exists (Tamil, Malayalam, Hindi, ...), else leaves it. It runs during the add, before any download, so imports land in the right Jellyfin library. Its output is in `radarr/logs/radarr.debug.txt` only (Debug level). Re-run for one movie: `docker compose exec -e radarr_eventtype=MovieAdded -e radarr_movie_id=<id> radarr sh /config/scripts/language-folder.sh`. `Movies/Korean` has a Radarr root folder but no Jellyfin library.
- **Anime split seasons:** TVDB can merge seasons (Black Lagoon: one Season 1 with 24 episodes), so an `S02` pack maps to S01E13-24. That is correct, not missing episodes.
- **OmniArr Processing cards** live only in OmniArr's memory: no dedupe (a title requested twice shows twice), deleting a movie does not clear its card, and there is no cancel button. They clear when a download with the same title appears, after 1 h, or on `docker compose restart omniarr`.
- Metadata: **Kodi (XBMC)/Emby enabled in both**, writing `<file>.nfo` next to each episode/movie. Do not turn it off: `media-scan` (`scan_library.py`) re-files any video in `Media/Series` or `Media/Movies` without a sibling `.nfo`, which would move Sonarr's files away.
- Connect: "Emby / Jellyfin" notification to `host.docker.internal:8096` with the Jellyfin API key from `~/.env`, library update on import, **Map Paths From `/home/nova/Homeshare` To `/media`** (Jellyfin's mount; without it the refresh names paths Jellyfin does not know).
- Prowlarr apps: `http://sonarr:8989`, `http://radarr:7878`, Prowlarr URL `http://prowlarr:9696`, full sync.

## Interaction with torrent-sync

`telegram-file-bot/torrent-sync.py` skips torrents in categories `sonarr` and `radarr` (`ARR_CATEGORIES`). Without that it would hardlink them itself and delete the torrent with its files before Sonarr imports. Torrents with no category still flow through torrent-sync as before.

## Gotchas

- **OmniArr TMDb patch:** the ISP resets TLS to `api.themoviedb.org` (OmniArr logged `read ECONNRESET`, and detail pages fell back to Jellyfin-only data). The compose `command:` seds it to `api.tmdb.org` in `dist-server/server/lib/services.js` on every start, same trick as `telegram-file-bot/providers.py`. If a new image moves that file, the sed fails and the container exits: fix the path.
- **OmniArr never sets Series Type: Anime** when it adds a show to Sonarr (checked in its source). Change it in Sonarr per anime show.
- A show that is only in Jellyfin is not in Sonarr: OmniArr shows the Jellyfin episodes and nothing new until you request it.

- When adding anime in Sonarr, set **Series Type: Anime** so absolute episode numbers from Nyaa releases match.
- Sonarr "Rename Episodes" is off (default), so existing bot-made folders such as `Black Clover (2017)` are not renamed.
- Radarr health may report "No download client is available" right after first setup; a container restart cleared it.
