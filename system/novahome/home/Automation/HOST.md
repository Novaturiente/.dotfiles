# novahome host reference

Host-wide facts, root one-shot scripts, stacks outside `~/Automation/`, and the timer/service schedule. Moved out of `CLAUDE.md` on 2026-11-08; per-service detail lives in each service's own notes file.

## Host-wide facts worth knowing before debugging

- **ufw is `DEFAULT_INPUT_POLICY=DROP`** with per-port allows. Docker bridge → host traffic to a new port is dropped until `ufw allow from 172.16.0.0/12 to any port <p> proto tcp` exists. ufw DROPs rather than REJECTs, so the symptom is a 60 s hang then **504**, not a fast 502. `tailscale0` has a blanket ACCEPT.
- **`~/game-mode.sh` stops every running container**, so every containerised service (including remote Jellyfin access) is down while game mode is on.
- Compose stacks live in two places: most under `~/Automation/<service>/`, but `~/Jellyfin/`, `~/Immich/`, `~/gotify/`, `~/DockerProjects/` sit at the top of the home directory. Check both before concluding a stack does not exist.
- Scheduled work is **systemd user timers**, not cron (`crontab -l` is empty). `systemctl --user list-timers`, `journalctl --user -u <unit>`.

## Root one-shot scripts, reference docs, unwritable dirs

### oracle-cloud-vps.md
Reference doc for the OCI account and the always-free Hyderabad VPS `tg-vpn-vps` (`129.159.225.36`): CLI setup, all OCIDs, SSH, port recipes, teardown. Roles today: **Pi-hole v6** DNS sinkhole restricted to the home IP, and a **Tailscale exit node** (`tgvpn`, `100.106.206.110`). The Mullvad WireGuard chain was removed 2026-08-09, so the exit node no longer bypasses the Telegram block; reinstatement recipe in its Section 9. Detail: this file.

### set-public-dns.sh / unset-public-dns.sh
Root one-shots that force a NetworkManager connection's IPv4 + IPv6 DNS to Cloudflare (`1.1.1.1` / `2606:4700:4700::1111`) and Google (`8.8.8.8` / `2001:4860:4860::8888`) with `ignore-auto-dns=yes` (`set-`), or set `ignore-auto-dns=no` so DHCP-supplied DNS — the Pi-hole IP the router pushes — applies again (`unset-`). Both reactivate the connection and flush the resolver cache. Defaults to connection `Deathstar`; override with `sudo CONNECTION=Name ./set-public-dns.sh`.

### wifi-server-fix.sh
Root one-shot that hardens this box for headless 24/7 duty: disables wifi power saving (fixes `iwlwifi` `-110 RT ucode` firmware crashes on the Intel AX211 under sustained traffic) by writing `wifi.powersave = 2` to a NetworkManager drop-in and `power_save=0` + `power_scheme=1` to `/etc/modprobe.d/iwlwifi-server.conf`, applying power-save-off to the live `wlan0` at once; masks `sleep.target`, `suspend.target`, `hibernate.target`, `hybrid-sleep.target`, and tells logind to ignore the lid switch.

### power-profile-auto.sh
Root one-shot (added 2026-10-29): udev rule `/etc/udev/rules.d/99-power-profile.rules` sets `power-profiles-daemon` to `performance` when `ACAD` is online and `power-saver` on battery (power cut); `power-profile-boot.service` replays the `ACAD` event at boot because udev only fires on a change. AC was `balanced` until 2026-11-21, when the user chose `performance` (trade-off: more heat and power for a 24/7 box whose bottleneck is RAM/swap). Fixed 2026-11-08: the boot unit was `WantedBy=multi-user.target`, but `power-profiles-daemon` starts after `multi-user.target`, so systemd deleted the job every boot (ordering cycle); now `WantedBy=graphical.target`.

### CPU power cap (2026-11-21/22)
Without a selected Intel DTT policy the Acer EC holds the i5-1240P at a hidden 20 W cap. Fixed by `~/Automation/cpu-power/` (see its `NOTES.md`). `thermald` is installed but **disabled**: it lifts the cap too, but Acer's 54 °C `SEN3` trip saws PL1 between 12 and 28 W.

### Performance tweaks (2026-11-08, `~/Data/small-gains.sh`)
TCP `bbr` + `fq` (`/etc/sysctl.d/90-net-bbr.conf`, `/etc/modules-load.d/bbr.conf`; active after reboot), THP `madvise` (`/etc/tmpfiles.d/thp-madvise.conf`), NVMe scheduler `none` (`/etc/udev/rules.d/61-nvme-none.rules`), Docker json-file logs capped 10m x 3 (`/etc/docker/daemon.json`, applies to containers created after it). Snapper snapshots were all deleted and `snap-pac`/`limine-snapper-sync` removed the same day: no OS rollback exists. Undo a tweak by deleting its file and rebooting.

### windows-vm/
Removed 2026-11-08: `windows` container and `dockurr/windows` image deleted. Compose file, disk image and ISO were already gone; only empty root-owned dirs `~/Automation/windows-vm/` and `~/Homeshare/Win11_25H2_EnglishInternational_x64_v2.iso/` were left for sudo removal.

## Services outside this directory

These stacks sit at the top of the home directory and are not duplicated above.

- **`~/Jellyfin/`** — Jellyfin media server on `:8096` (+ `7359/udp`), library is the `~/Homeshare` bind-mount at `/media` (`~/Homeshare` is a symlink to `/mnt/storage/Homeshare` since 2026-11-29). Hardware transcoding uses the Intel iGPU only, and the render node must keep its real name inside the container — `set-intel-render.sh` resolves it by PCI address, `99-jellyfin-intel-gpu.rules` pins it. Detail: `~/Jellyfin/NOTES.md`.
- **`~/Immich/`** — Immich photo/video server on `:2283`, four containers (`immich_server`, `immich_machine_learning` on the OpenVINO image for iGPU inference, `immich_postgres` on the pgvector/VectorChord image, `immich_redis`). Both data paths are on the USB drive — `UPLOAD_LOCATION=/mnt/storage/immich/library`, `DB_DATA_LOCATION=/mnt/storage/immich/postgres` — which is why backup takes this directory's config and `.env` (holding `DB_PASSWORD`) only. Helpers `immich.sh`, `setup-storage.sh`; notes in its own `README.md`.
- **`~/searxng/`** — removed 2026-10-13 (stack, volumes, `searxng-vps-proxy.service`, VPS proxy script, backup mirror). `search.novarch.site` now 302s to Google via NPM redirection host 1.
- **`~/DockerProjects/`** — not a stack. Symlink farm built for Arcane's `PROJECTS_DIRECTORY`; unused now that Arcane was removed (2026-09-08), left in place since other stacks (e.g. `omniroute/`) are still symlinked into it.
- **`~/gotify/`** — stray legacy directory. The live container bind-mounts `~/Automation/gotify/data`; editing `~/gotify/` affects nothing.
- **`~/.hermes/hermes-agent/`** — Hermes Agent Gateway, run by `hermes-gateway.service` (`python -m hermes_cli.main gateway run --replace`). Config `config.yaml`; documented in its own tree.

## Scheduling

Systemd user timers, not cron. Unit files live in the relevant subdirectory, symlinked into `~/.config/systemd/user/`.

| Timer | Cadence | What it does |
|---|---|---|
| `home-ip-watchdog` | 5 min | Reconciles OCI firewall + VPS iptables to the home public IP |
| `media-torrent-import` | 3 min, plus a `.path` unit on `qbittorrent/config/scan-queue.txt` | Imports completed torrent videos into the library |
| `media-scan` | 30 min | Files staged videos lacking a sibling `.nfo`, then reconciles Jellyfin collections |
| `device-watch` | 5 min | Gotify alert when a device outside `allowlist.txt` joins the WiFi |
| `backup-automation` | daily | rsync + SQLite snapshots to `/mnt/storage` |
| `backup-root` (system unit) | daily 23:50 | root-only files (SSH host keys, wifi, Tailscale) to `/mnt/storage`; restore: `backup/RESTORE.md` |
| `lms-deploy-watch` | 10 min, until 2026-10-21 23:45 IST | Post-deploy LMS/monolith watch, Gotify on problems (temporary) |
| `mail-watch` | 5 min | Gotify when mail.eecglobal.com (Stalwart) fails web/IMAP/SMTP checks, logs `Too many open files`, or has stuck mail |
| `lms-routing-watch` | 10 min | Gotify when an LMS path on learning.eecglobal.com stops being served by the LMS |
| `docker-auto-update` | weekly, Sat 04:00 IST | `pull` + `up -d` every running stack, prune, Gotify summary |
| `weekly-cleanup` | weekly, Sun 23:59 IST | Docker build cache/unused images/anonymous volumes + package caches |

Boot one-shot: `speaker-volume-zero.service` (unit only in `~/.config/systemd/user/`) sets the default speaker volume to 0 at boot so stray sounds stay silent; raise with `wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.5`.

Long-running user services: `telegram-file-bot.service`, `tv-watch.service`, `tv-mpris.service`, `kdeconnect.service`, `hermes-gateway.service`, `hermes-relay.service`, `hermes-dashboard.service`, `dopbase.service` (`dopbase/NOTES.md`). Sunshine (`app-dev.lizardbyte.app.Sunshine.service`) and system unit `gamestream.service` are not enabled; `sunshine/game.sh start|stop` runs them on demand (`sunshine/NOTES.md`).

**The three Hermes units must bind loopback only** — gateway `127.0.0.1:8642`, relay `127.0.0.1:8767`, dashboard `127.0.0.1:9119` — because `tailscale serve` fronts all three with managed TLS at `https://novahome.tail9d0106.ts.net:<port>`. Binding `0.0.0.0` makes tailscaled fail with `bind: address already in use` and leaves the tailnet URL serving plaintext. The dashboard also needs `HERMES_DASHBOARD_ALLOWED_HOSTS=novahome.tail9d0106.ts.net` plus the local patch in `hermes_cli/web_server.py:_is_accepted_host`, or its DNS-rebinding guard rejects the proxied `Host` header. `HERMES_DASHBOARD_TUI=1` in the unit enables the in-browser **Chat** tab (2026-11-25); it is a full Hermes TUI with terminal tools, so anyone on the tailnet who opens :9119 can run commands as `nova`.
