#!/usr/bin/env bash
# Weekly homelab docker auto-update.
# Discovers every RUNNING compose project (docker compose ls), pulls newer images,
# recreates changed services, prunes dangling images, and reports to Gotify.
# Only touches projects that are already running, so stopped stacks (windows-vm,
# a game-mode pause, etc.) are left alone.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$DIR/.env" ] && set -a && . "$DIR/.env" && set +a

GOTIFY_URL="${GOTIFY_URL:-http://localhost:8088}"
PULL_TIMEOUT="${PULL_TIMEOUT:-1200}"   # per-stack image pull (Immich/pg images are large)
UP_TIMEOUT="${UP_TIMEOUT:-300}"        # per-stack recreate
LOG="$DIR/update.log"

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

notify() {   # title, message, priority
  [ -n "${GOTIFY_APP_TOKEN:-}" ] || { log "no GOTIFY_APP_TOKEN, skip notify"; return; }
  curl -s -o /dev/null --max-time 15 \
    "$GOTIFY_URL/message?token=$GOTIFY_APP_TOKEN" \
    -F "title=$1" -F "message=$2" -F "priority=${3:-3}" || log "gotify post failed"
}

log "=== docker auto-update run start ==="

# [name, configfiles(comma-sep)] for each running project
mapfile -t PROJECTS < <(docker compose ls --format json \
  | python3 -c 'import json,sys
for p in json.load(sys.stdin):
    print(p["Name"]+"\t"+p.get("ConfigFiles",""))')

if [ "${#PROJECTS[@]}" -eq 0 ]; then
  log "no running compose projects (game mode?) — nothing to do"
  notify "Docker Updater" "No running compose projects found — nothing updated." 3
  exit 0
fi

ok=(); fail=()
for row in "${PROJECTS[@]}"; do
  name="${row%%$'\t'*}"; files="${row#*$'\t'}"
  # build -f args (ConfigFiles may be comma-separated)
  fargs=(); IFS=',' read -ra fs <<< "$files"
  for f in "${fs[@]}"; do f="${f// /}"; [ -n "$f" ] && fargs+=(-f "$f"); done
  log "--- $name ---"
  if [ -n "${DRY_RUN:-}" ]; then
    # pull only (safe, no recreate) — validates discovery + registry access
    if timeout "$PULL_TIMEOUT" docker compose "${fargs[@]}" -p "$name" pull >>"$LOG" 2>&1; then
      log "$name: pull OK (dry-run, no recreate)"; ok+=("$name")
    else
      log "$name: pull FAILED (see log)"; fail+=("$name")
    fi
    continue
  fi
  if timeout "$PULL_TIMEOUT" docker compose "${fargs[@]}" -p "$name" pull >>"$LOG" 2>&1 \
     && timeout "$UP_TIMEOUT" docker compose "${fargs[@]}" -p "$name" up -d >>"$LOG" 2>&1; then
    log "$name: OK"; ok+=("$name")
  else
    log "$name: FAILED (see log)"; fail+=("$name")
  fi
done

if [ -z "${DRY_RUN:-}" ]; then
  log "pruning dangling images"
  docker image prune -f >>"$LOG" 2>&1
fi

summary="Updated ${#ok[@]}/${#PROJECTS[@]}: ${ok[*]:-none}"
[ "${#fail[@]}" -gt 0 ] && summary="$summary
FAILED: ${fail[*]}"
log "$summary"
notify "Docker Updater — $([ "${#fail[@]}" -eq 0 ] && echo OK || echo FAIL)" "$summary" \
       "$([ "${#fail[@]}" -eq 0 ] && echo 4 || echo 8)"

log "=== run end ==="
[ "${#fail[@]}" -eq 0 ]
