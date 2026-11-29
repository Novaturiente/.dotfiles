# weekly-cleanup

## Index summary

`cleanup.sh` + `weekly-cleanup.timer` (Sun 23:59 IST, `Persistent=true`, symlinked into `~/.config/systemd/user/`), added 2026-11-08. Log: `~/.cache/weekly-cleanup.log` (free GB on `/` before and after).

What it removes (all re-created on demand):

- Docker: `builder prune -af` (all build cache), `image prune -af` (images no container uses, running **or stopped**), and unused volumes whose name is 64-hex (anonymous) only.
- `uv cache clean --force`, `go clean -cache`, and `~/.npm/_cacache`, `~/.npm/_npx`, `~/.cache/{npm,pnpm,pip,node-gyp,paru/clone,mesa_shader_cache}`.

Deliberately not touched:

- **Named Docker volumes.** `docker volume prune -a` would delete a stack's data volume after a `compose down`.
- **The rest of `~/.cache`.** It holds live state (`media-scan/` torrent-sync state and locks, `backup-automation/` log, `weekly-cleanup.log`), browser profiles (`BraveSoftware`, `mozilla`, `jellyfin_firefox_profile`), browser downloads used by tooling (`ms-playwright`, `puppeteer`, `google-chrome-for-testing-headless`), `huggingface` models, and project work dirs of unknown owners (`t43-gate-*`, `gmatref`, `lms-audit`, `stageshow-work`, `spoken-rubric`, `opengrep`, `ffmpeg-static-nodejs`, ~12 GB together). Add one to the `rm -rf` line only after checking nothing reads it.

Gotchas:

- `uv cache clean` without `--force` always times out (300 s): `telegram-file-bot.service` runs `uv run` for days and holds the cache lock. Safe to force: the bot's `.venv` files are independent copies (link count 1) and its Python lives in `~/.local/share/uv`, not the cache.
- A stack that was `compose down`-ed (not just stopped) loses its image and re-pulls on the next `up`.
- `/` is btrfs with snapper snapshots of `/@` (where `/var/lib/docker` lives). Deleted Docker data stays allocated until the snapshots that reference it are removed, so `df` can lag far behind what was deleted. First run 2026-11-08 deleted ~90 GB but `df` free only rose 118 → 132 GB.
- 2026-11-08: user chose no OS snapshots. `~/Data/finish-docker-cleanup.sh` (run with sudo) deletes all snapper snapshots and removes `snap-pac`, `cachyos-snapper-support` and `limine-snapper-sync`, so pacman no longer snapshots. `/var/lib/docker` and `/var/lib/containerd` are separate btrfs subvolumes. There is no system rollback now; only `/mnt/storage` backups remain.
