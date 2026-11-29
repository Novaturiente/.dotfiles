#!/usr/bin/env bash
# Weekly disk cleanup (Sun 23:59 IST via weekly-cleanup.timer). See NOTES.md.
# Only touches things that are re-created on demand. Deliberately NOT here:
# named Docker volumes, the rest of ~/.cache (holds live state such as
# media-scan/ and backup-automation/, browser profiles, project work dirs).
set -uo pipefail

LOG=/home/nova/.cache/weekly-cleanup.log
log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }
free_gb() { df --output=avail -BG / | tail -1 | tr -dc 0-9; }

before=$(free_gb)
log "=== cleanup start, ${before}G free on / ==="

# Docker: all build cache, images no container (running or stopped) uses, and
# unused *anonymous* volumes only. Anonymous = 64-hex name; `volume prune -a`
# would also delete a named data volume left behind by `compose down`.
docker builder prune -af 2>&1 | tail -1 | tee -a "$LOG"
docker image prune -af 2>&1 | tail -1 | tee -a "$LOG"
anon=$(docker volume ls -q -f dangling=true | grep -E '^[0-9a-f]{64}$' || true)
if [ -n "$anon" ]; then
    echo "$anon" | xargs docker volume rm >/dev/null 2>&1
    log "removed $(echo "$anon" | wc -l) anonymous volumes"
fi

# Package/build caches, re-downloaded or rebuilt when next needed.
# --force: telegram-file-bot's long-running `uv run` holds the cache lock forever,
# so a plain clean waits 300 s and gives up. Its .venv and the uv-managed Python
# (~/.local/share/uv) do not live in the cache, so removing it is safe for it;
# a uvx tool running at that minute could lose files it has not loaded yet.
/home/nova/.local/bin/uv cache clean --force 2>&1 | tail -1 | tee -a "$LOG"
go clean -cache 2>&1 | tee -a "$LOG"
rm -rf /home/nova/.npm/_cacache /home/nova/.npm/_npx \
       /home/nova/.cache/npm /home/nova/.cache/pnpm /home/nova/.cache/pip \
       /home/nova/.cache/node-gyp /home/nova/.cache/paru/clone \
       /home/nova/.cache/mesa_shader_cache
log "package caches removed"

after=$(free_gb)
log "=== cleanup done, ${after}G free on / (freed $((after - before))G) ==="
