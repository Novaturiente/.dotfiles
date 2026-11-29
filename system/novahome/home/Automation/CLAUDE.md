# Automation — index

Self-hosted services and jobs on `novahome`. This file is a **pointer index only**: one line per service plus the warnings that prevent damage. **Before touching, debugging or reasoning about a service, read its notes file** (path in each line); each starts with an `## Index summary`. Host-wide facts, root one-shot scripts, stacks outside this dir, timers and Hermes: **`HOST.md`**.

## Keeping this small

- Loaded into every session's system prompt. Budget **4 KB** (`wc -c CLAUDE.md`). One line per service, ~200 chars; detail goes in the service's `NOTES.md`.
- New stack/script/dir → its own `NOTES.md` + one line here, same change. New timer → `HOST.md` Scheduling table. Deleted → remove both.

## Must-know before any change

- ufw default DROP: a docker→host port needs `ufw allow from 172.16.0.0/12 to any port <p> proto tcp`; missing rule = 60 s hang then 504.
- `~/game-mode.sh` stops every container. Timers are systemd **user** units, not cron.
- `/mnt/storage` (USB SSD) holds all backups **and the only copy** of Immich photos/Postgres, OpenCloud data and all media: `~/Homeshare` is a symlink to `/mnt/storage/Homeshare` (2026-11-29).
- Stacks also live in `~/Jellyfin/`, `~/Immich/` (see `HOST.md`).

## Services (`dir/` — what, port → notes)

- `arr/` — Sonarr 8989, Radarr 7878, Prowlarr 9696, OmniArr 8787, TamilMV bridge, TmGHuB via year proxy (private, keep seeding), FlareSolverr. **Kodi .nfo must stay on** or media-scan moves files → `arr/NOTES.md`
- `telegram-file-bot/` — Telegram userbot + media filing into Jellyfin. **Keep `api.tmdb.org`** (ISP blocks themoviedb.org); each language folder = separate Jellyfin library → `NOTES.md`
- `qbittorrent/` — qBittorrent :8090, torrent-sync import (skips `sonarr`/`radarr` categories) → `NOTES.md`
- `backup/` — daily rsync + SQLite snapshots to `/mnt/storage`; OS-reinstall steps `RESTORE.md` → `NOTES.md`
- `docker-auto-update/` — weekly pull + up of running stacks → `NOTES.md`
- `weekly-cleanup/` — Sun 23:59 prune of docker cache/images/anon volumes + package caches; never named volumes or the rest of `~/.cache` → `NOTES.md`
- `nginx-proxy-manager/` — reverse proxy 80/443/81, `*.novarch.site` → `NOTES.md`
- `vaultwarden/` — password vault :8222, **only vault copy in `./data`** → `NOTES.md`
- `opencloud/` — file storage, NPM host 13, data on `/mnt/storage` → `NOTES.md`
- `cloudflared/` — tunnel for `watch.`, `seo.novarch.site` → `NOTES.md`
- `authelia/` — SSO: Authelia+lldap forward-auth in NPM, Immich OIDC, Jellyfin LDAP → `NOTES.md`
- `dashboard/` — Homepage + Beszel, behind Authelia → `NOTES.md`
- `dopbase/` — team secrets manager, user unit on 172.17.0.1:8840, `dopbase.novarch.site` (no Authelia); key+DB in `~/.dopbase` → `NOTES.md`
- `gotify/` — push alerts :8088 → `setup_details.md`
- `samba/` — guest shares; **secret dirs on /mnt/storage must be in `veto files`** → `NOTES.md`
- `ssh-hardening/` — sshd rate-limit drop-in → `NOTES.md`
- `omniroute/` :20128, `9router/` :20129 (Hermes model gateway) → `setup_details.md`, `NOTES.md`
- `sunshine/` — game streaming to Moonlight, on demand via `game.sh start|stop` (gamestream.service on tty1), VAAPI on iGPU, :47990 Tailscale-only; **re-setcap after sunshine updates** → `NOTES.md`
- `panel-idle/` — root service: laptop panel backlight off after 5 idle min unless a tty login exists (consoleblank doesn't work on i915) → `NOTES.md`
- `cpu-power/` — root service: lifts Acer EC 20 W CPU cap (DTT UUID), PL1 35 W on AC, 28 W when hot/battery. **Replaces thermald; never run both or add another PL1 writer** → `NOTES.md`
- `network-watch/` — WiFi stranger alerts → `NOTES.md`
- `tv-watch/` — Xiaomi TV adb/MPRIS → `NOTES.md`
- `home-ip-watchdog/` — OCI firewall follows home IP → `NOTES.md`
- `lms-routing-watch/`, `lms-deploy-watch/` (expired temp) — LMS monitors → `NOTES.md`
- `mail-watch/` — 5-min health check of Stalwart mail.eecglobal.com (Coolify droplet), Gotify on failure → `NOTES.md`
- `mcp-email/` — work-mail MCP (stdio), Hermes only, grant `organize` only → `NOTES.md`
- `open-seo/` — OpenSEO (Semrush alt), `seo.novarch.site` PUBLIC via tunnel (own login), DataForSEO key in stack `.env` → `NOTES.md`
- `mysql/` :3306, `redis/` :6379 — loopback dev DBs → `NOTES.md`
- `oracle-cloud-vps.md`, DNS/wifi/power one-shots → `HOST.md`
- **Hermes units must bind loopback only** → `HOST.md`
