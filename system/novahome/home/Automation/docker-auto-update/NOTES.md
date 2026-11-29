# Docker auto-update

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

`update.sh` + weekly timer (Sat 04:00 IST, `Persistent=true`): `pull` then `up -d` for every **currently running** compose project, `docker image prune -f`, then a pass/fail summary to Gotify. `DRY_RUN=1` pulls only. Scope is every running stack with no skip list, Vaultwarden and Immich included. Detail: `docker-auto-update/NOTES.md`.


Moved out of `~/Automation/CLAUDE.md` on 2026-08-27 to keep that file a terse index. Full detail lives here.

Weekly auto-updater for the whole Docker stack. `update.sh` discovers every **currently-running** compose project via `docker compose ls --format json` (so stopped stacks, or anything paused by `game-mode.sh`, are left untouched and never started), then for each runs `docker compose -p <name> -f <configfile> pull` followed by `up -d` (recreates only changed services). Handles projects whose `ConfigFiles` lists multiple comma-separated files. Per-stack pull/up are wrapped in `timeout` (`PULL_TIMEOUT` 1200s for the large Immich/Postgres images, `UP_TIMEOUT` 300s); a failing stack is recorded and the loop continues rather than aborting. After the loop it runs `docker image prune -f` (dangling only) to reclaim disk, then posts a pass/fail summary to **Gotify** (dedicated "Docker Updater" application, token in gitignored mode-600 `.env` next to the script; posts to `http://localhost:8088` directly so it doesn't depend on NPM being up mid-restart) — priority 4 on success, 8 if any stack failed. `DRY_RUN=1` does pull-only (no recreate, no prune) for safe validation. Appends to `update.log` (gitignored). Runs **every Saturday 04:00 IST** via `docker-auto-update.timer` (`Persistent=true` so a missed week — box off / game mode — catches up on next boot; `RandomizedDelaySec=300`) → `docker-auto-update.service` (oneshot). Both symlinked into `~/.config/systemd/user/`. Scope is **every running stack, no exceptions** — includes Vaultwarden and Immich, so a bad upstream release can break one on a Saturday; roll back by pinning the previous image and `up -d`, or update those two by hand if that risk isn't wanted (flip to a skip-list in `update.sh`).
