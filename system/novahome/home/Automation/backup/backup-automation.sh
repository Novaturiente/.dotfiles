#!/usr/bin/env bash
set -euo pipefail

# Incremental rsync backups to the external drive at /mnt/storage.
#
# What gets backed up, and why:
#   Automation -> Automation_backup : the whole workspace, minus Python
#                 virtualenvs / bytecode (regenerable).
#   Immich     -> Immich_backup      : config only (docker-compose, .env,
#                 helper scripts, hwaccel configs). The photo library and
#                 Postgres data live on /mnt/storage already, so they are NOT
#                 re-copied. .env IS included because it holds DB_PASSWORD,
#                 without which the existing Postgres data can't be restored.
#   Jellyfin   -> Jellyfin_backup    : server state (config XMLs + the SQLite
#                 DB with users/history/collections/intro-skip data + plugins +
#                 scraped metadata). Skips the transcode/image cache and logs
#                 (both regenerable).
#   Vaultwarden-> Vaultwarden_backup  : the ONLY copy of the encrypted vault.
#                 The static files (rsa_key.pem JWT signing key, attachments,
#                 sends) are rsynced; the live SQLite DB is captured via
#                 sqlite3's online .backup so the copy is consistent (folds in
#                 the WAL) instead of a possibly-torn raw file copy. The compose
#                 file + admin.env (ADMIN_TOKEN) ride along in Automation_backup.
#   OmniRoute  -> Automation_backup/omniroute/data : lives inside Automation, so
#                 the tree rsync covers its config and .env, but its live SQLite
#                 DB (storage.sqlite — routing, credentials, logs) is excluded
#                 there and snapshotted with sqlite3 .backup for WAL consistency.
#   arr        -> Automation_backup/arr : Sonarr/Radarr/Prowlarr/OmniArr. The tree
#                 rsync covers config.xml (API keys), OmniArr's encrypted store
#                 and the TamilMV bridge; each app's live SQLite DB is excluded
#                 there and snapshotted with sqlite3 .backup. Logs, log DBs and
#                 MediaCover posters are regenerable and skipped.
#   ~/.env     -> home-secrets_backup : the home-root secrets file (mode 600)
#                 holding CLOUDFLARE_API + JELLYFIN_API. Lives outside every
#                 path above, so it needs its own entry; without it a bare-metal
#                 restore can't re-issue NPM certs or reach the Jellyfin API.

LOG_FILE="/home/nova/.cache/backup-automation/backup.log"
mkdir -p "$(dirname "$LOG_FILE")"

log() { echo "$@" | tee -a "$LOG_FILE"; }

log "=== Backup started at $(date) ==="

# Check if target mount is available
if ! mountpoint -q /mnt/storage; then
    log "ERROR: /mnt/storage is not mounted!" >&2
    exit 1
fi

# -a archive (perms/times/symlinks), -v verbose, -h human. --delete keeps dest
# in sync; --delete-excluded also purges excluded paths from dest, so the backup
# stays a true mirror of the included set even after exclude rules change.
run_backup() {
    local src="$1" dest="$2"; shift 2
    mkdir -p "$dest"
    log "Backing up $src -> $dest"
    local rc=0
    rsync -avh --delete --delete-excluded "$@" "$src" "$dest" 2>&1 | tee -a "$LOG_FILE" || rc=${PIPESTATUS[0]}
    # rsync 23 (partial transfer) / 24 (source files vanished mid-copy) are
    # warnings, not failures — typically root-owned container files this
    # user-level job can't read, or files that changed during the copy. Log
    # and keep going so one noisy source can't abort the whole backup. Any
    # other non-zero code is a genuine failure and propagates.
    if [ "$rc" -eq 23 ] || [ "$rc" -eq 24 ]; then
        log "WARNING: rsync finished with warnings for $src (exit $rc) — some files skipped"
    elif [ "$rc" -ne 0 ]; then
        log "ERROR: rsync failed for $src (exit $rc)"
        return "$rc"
    fi
}

# Automation workspace.
run_backup /home/nova/Automation/ /mnt/storage/Automation_backup/ \
    --exclude='.venv/' \
    --exclude='venv/' \
    --exclude='__pycache__/' \
    --exclude='*.pyc' \
    --exclude='.claude/' \
    --exclude='nginx-proxy-manager/letsencrypt/' \
    --exclude='vaultwarden/data/' \
    --exclude='omniroute/data/storage.sqlite*' \
    --exclude='mysql/data/' \
    --exclude='redis/data/' \
    --exclude='authelia/lldap/users.db*' \
    --exclude='authelia/data/db.sqlite3*' \
    --exclude='dashboard/beszel_data/*.db*' \
    --exclude='dashboard/beszel_data/id_ed25519' \
    --exclude='gotify/data/gotify.db' --exclude='gotify/data/gotify.db-*' \
    --exclude='nginx-proxy-manager/data/database.sqlite' --exclude='nginx-proxy-manager/data/database.sqlite-*' \
    --exclude='9router/data/db/data.sqlite' --exclude='9router/data/db/data.sqlite-*' \
    --exclude='telegram-file-bot/telegram-file-bot.session' --exclude='telegram-file-bot/telegram-file-bot.session-*' \
    --exclude='arr/*/MediaCover/' \
    --exclude='arr/*/logs/' \
    --exclude='arr/*/logs.db*' \
    --exclude='arr/*/Sentry/' \
    --exclude='arr/*/*.pid' \
    --exclude='arr/sonarr/sonarr.db*' \
    --exclude='arr/radarr/radarr.db*' \
    --exclude='arr/prowlarr/prowlarr.db*'

# mysql/data/ is a throwaway local test DB, owned by the container's mysql uid
# (unreadable here) and live-written — excluded, never backed up.
# redis/data/ is the same: a dev cache (allkeys-lru), container-owned dump.rdb.
# Authelia/lldap/Beszel live SQLite DBs and Beszel's root-owned hub key are
# excluded here and snapshotted after the arr DBs below.

# vaultwarden/data/ is excluded here because a live SQLite DB copied by this
# whole-tree rsync could be captured mid-write (torn snapshot). It gets a
# dedicated, consistency-safe backup below. The rest of vaultwarden/ (compose
# file, setup_details.md, and admin.env with the ADMIN_TOKEN, mode 600) IS
# still swept up by this Automation_backup step.

# NPM's letsencrypt/ (certs, account keys, the Cloudflare credential) is
# root-owned 600/700 — unreadable by this user-level backup and regenerable
# anyway (certs auto-renew via the Cloudflare DNS-01 challenge). The valuable,
# irreplaceable NPM state — proxy hosts, cert metadata, users — lives in
# nginx-proxy-manager/data/database.sqlite (mode 644), which IS backed up above.

# Immich: config only (heavy data already on /mnt/storage)
run_backup /home/nova/Immich/ /mnt/storage/Immich_backup/ \
    --exclude='.claude/'

# Jellyfin: server state, minus regenerable cache + logs
run_backup /home/nova/Jellyfin/ /mnt/storage/Jellyfin_backup/ \
    --exclude='cache/' \
    --exclude='config/log/' \
    --exclude='.claude/' \
    --exclude='config/data/jellyfin.db*' \
    --exclude='config/data/introskipper/*.db*'
# Jellyfin's live WAL-mode DBs (users, watch history, intro-skip data) are
# excluded above and snapshotted here so a mid-write copy can't be torn.
for db in /home/nova/Jellyfin/config/data/jellyfin.db /home/nova/Jellyfin/config/data/introskipper/*.db; do
    [ -f "$db" ] || continue
    dst="/mnt/storage/Jellyfin_backup/${db#/home/nova/Jellyfin/}"
    mkdir -p "$(dirname "$dst")"
    sqlite3 "file:$db?mode=ro" ".backup '$dst'" 2>&1 | tee -a "$LOG_FILE" \
        && log "Jellyfin ${db##*/} snapshot OK" || log "ERROR: Jellyfin ${db##*/} snapshot failed"
done

# Vaultwarden: the encrypted vault is irreplaceable, so back it up carefully.
# Step 1: mirror the static files (rsa_key.pem — the JWT signing key that keeps
# existing sessions/2FA valid; attachments/ + sends/ if present; config.json).
# Skip the live DB triplet (db.sqlite3{,-wal,-shm}) — it's snapshotted in step 2
# — plus icon_cache/ (re-fetched favicons) and tmp/ (transient), both
# regenerable. The DB files are mode 644 so this user-level job can read them.
VW_DATA="/home/nova/Automation/vaultwarden/data"
run_backup "$VW_DATA/" /mnt/storage/Vaultwarden_backup/data/ \
    --exclude='db.sqlite3' \
    --exclude='db.sqlite3-wal' \
    --exclude='db.sqlite3-shm' \
    --exclude='icon_cache/' \
    --exclude='tmp/'

# Step 2: consistent DB snapshot via SQLite's online backup API, which folds the
# active WAL into a single self-contained file (a raw cp of a live WAL-mode DB
# can be inconsistent). Written on top of the mirror from step 1; on restore,
# copying data/ back yields a clean DB with no leftover -wal/-shm. A failure here
# is logged loudly but doesn't abort the rest of the backup run.
log "Snapshotting Vaultwarden DB via sqlite3 .backup"
if sqlite3 "$VW_DATA/db.sqlite3" \
        ".backup '/mnt/storage/Vaultwarden_backup/data/db.sqlite3'" 2>&1 | tee -a "$LOG_FILE"; then
    log "Vaultwarden DB snapshot OK"
else
    log "ERROR: Vaultwarden DB snapshot failed — vault DB NOT backed up this run"
fi

# Step 3: dated archive, 30 days of history. Steps 1-2 above are a *mirror* —
# they only ever hold the newest state, so a corruption or an accidental vault
# deletion that survives one nightly run overwrites the only copy. This rolls
# the freshly-mirrored data/ (WAL-consistent DB + rsa_key.pem + attachments)
# together with the compose file and admin.env (ADMIN_TOKEN) into one
# self-contained restore bundle per day. ~400 KB each, so 30 days is ~12 MB.
# Mode 600: the bundle carries rsa_key.pem and the ADMIN_TOKEN in the clear.
# The prune runs ONLY after a successful tar, so a run of failures can never
# age out the whole history and leave nothing behind.
VW_ARCHIVE_DIR="/mnt/storage/Vaultwarden_backup/daily"
VW_TARBALL="$VW_ARCHIVE_DIR/vaultwarden-$(date +%F).tar.gz"
log "Archiving Vaultwarden bundle to $VW_TARBALL"
mkdir -p "$VW_ARCHIVE_DIR"
if tar -czf "$VW_TARBALL" \
        -C /mnt/storage/Vaultwarden_backup data \
        -C /home/nova/Automation/vaultwarden docker-compose.yml admin.env 2>&1 | tee -a "$LOG_FILE"; then
    chmod 600 "$VW_TARBALL"
    log "Vaultwarden archive OK ($(du -h "$VW_TARBALL" | cut -f1))"
    # -mtime +30 = last modified more than 30*24h ago, so today plus the
    # previous 30 dailies survive.
    find "$VW_ARCHIVE_DIR" -maxdepth 1 -name 'vaultwarden-*.tar.gz' -mtime +30 -print -delete \
        | tee -a "$LOG_FILE"
    log "Vaultwarden archives retained: $(find "$VW_ARCHIVE_DIR" -maxdepth 1 -name 'vaultwarden-*.tar.gz' | wc -l)"
else
    log "ERROR: Vaultwarden archive failed — no dated bundle for today; retention prune skipped"
fi

# OmniRoute: live SQLite DB holding proxy routing rules, cached pricing/limits,
# and stored API keys. Snapshotted with sqlite3 .backup for WAL consistency.
# Everything else under omniroute/ (compose file, setup_details.md, and mode-600
# .env holding encryption secrets) is covered by the Automation_backup step above.
OMNIROUTE_DB="/home/nova/Automation/omniroute/data/storage.sqlite"
if [ -f "$OMNIROUTE_DB" ]; then
    log "Snapshotting OmniRoute DB via sqlite3 .backup"
    mkdir -p /mnt/storage/Automation_backup/omniroute/data
    if sqlite3 "$OMNIROUTE_DB" \
            ".backup '/mnt/storage/Automation_backup/omniroute/data/storage.sqlite'" 2>&1 | tee -a "$LOG_FILE"; then
        log "OmniRoute DB snapshot OK"
    else
        log "ERROR: OmniRoute DB snapshot failed — OmniRoute DB NOT backed up this run"
    fi
fi

# arr: each app's main DB (series/movies, history, indexers, settings) is a
# live WAL-mode SQLite file, excluded from the tree rsync above and snapshotted
# here for consistency, same as OmniRoute.
for app in sonarr radarr prowlarr; do
    ARR_DB="/home/nova/Automation/arr/$app/$app.db"
    [ -f "$ARR_DB" ] || continue
    mkdir -p "/mnt/storage/Automation_backup/arr/$app"
    if sqlite3 "$ARR_DB" ".backup '/mnt/storage/Automation_backup/arr/$app/$app.db'" 2>&1 | tee -a "$LOG_FILE"; then
        log "$app DB snapshot OK"
    else
        log "ERROR: $app DB snapshot failed — $app DB NOT backed up this run"
    fi
done

# SSO + dashboard DBs, excluded from the tree rsync above:
#   lldap users.db    : every SSO user, group and password hash
#   Authelia db.sqlite3: TOTP/passkey registrations, OIDC consent (encrypted with secrets/storage)
#   Beszel data.db/auxiliary.db: monitored systems + metrics (root-owned, opened read-only)
#   gotify, NPM (proxy hosts/users), 9router (Hermes model gateway), Telegram bot session
for pair in authelia/lldap/users.db authelia/data/db.sqlite3 \
            dashboard/beszel_data/data.db dashboard/beszel_data/auxiliary.db \
            gotify/data/gotify.db nginx-proxy-manager/data/database.sqlite \
            9router/data/db/data.sqlite telegram-file-bot/telegram-file-bot.session; do
    src="/home/nova/Automation/$pair" dst="/mnt/storage/Automation_backup/$pair"
    [ -f "$src" ] || continue
    mkdir -p "$(dirname "$dst")"
    if sqlite3 "file:$src?mode=ro" ".backup '$dst'" 2>&1 | tee -a "$LOG_FILE"; then
        chmod 600 "$dst"
        log "$pair snapshot OK"
    else
        log "ERROR: $pair snapshot failed"
    fi
done
# Beszel hub SSH key is root 600 inside a shell-less container; docker cp reads it
# via the daemon. Without it every agent must be re-paired after a restore.
if (umask 077; docker cp beszel:/beszel_data/id_ed25519 - 2>>"$LOG_FILE" | tar -xO > /mnt/storage/Automation_backup/dashboard/beszel_data/id_ed25519); then
    log "Beszel hub key OK"
else
    log "ERROR: Beszel hub key copy failed"
fi

# ~/.env: single secrets file (mode 600) outside every path above. rsync -a
# preserves the 600 perms on the destination copy. --delete is a harmless
# no-op for a single-file source.
run_backup /home/nova/.env /mnt/storage/home-secrets_backup/

# Home-dir secrets and config outside ~/Automation. All under home-secrets_backup/,
# which samba's veto list already hides (they hold private keys and API tokens).
#   ~/.ssh, ~/.oci : SSH keys (VPS, home-ip-watchdog) and the OCI API key + resource env.
#   systemd user units that are real files, not symlinks into ~/Automation.
#   ~/.config/kdeconnect : device key pair, paired phone, "Mirror to TV" run command
#                          (tv-mpris phone card); without it the phone must re-pair.
run_backup /home/nova/.ssh/ /mnt/storage/home-secrets_backup/ssh/
run_backup /home/nova/.oci/ /mnt/storage/home-secrets_backup/oci/
run_backup /home/nova/.config/systemd/user/ /mnt/storage/home-secrets_backup/systemd-user/
run_backup /home/nova/.config/kdeconnect/ /mnt/storage/home-secrets_backup/kdeconnect/
#   ~/.config/mcp-email-server-container : mail accounts + passwords for the mail MCP.
#   ~/.config/sunshine : paired Moonlight clients, credentials, apps.
#   ~/.config/fish : shell config (incl. DOPBASE_URL), ~/.local/bin : self-written
#   helper scripts (hermes-*, display, gpu...) next to reinstallable binaries.
#   ~/.docker/config.json : registry logins.  ~/DockerProjects : symlink farm.
run_backup /home/nova/.config/mcp-email-server-container/ /mnt/storage/home-secrets_backup/mcp-email-server-container/
run_backup /home/nova/.config/sunshine/ /mnt/storage/home-secrets_backup/sunshine/
run_backup /home/nova/.config/fish/ /mnt/storage/home-secrets_backup/fish/
run_backup /home/nova/.local/bin/ /mnt/storage/home-secrets_backup/local-bin/
run_backup /home/nova/.docker/config.json /mnt/storage/home-secrets_backup/docker/
run_backup /home/nova/DockerProjects/ /mnt/storage/home-secrets_backup/DockerProjects/

# System layer for an OS reinstall: every /etc file this user can read (fstab,
# ufw rules, udev/modprobe/sysctl drop-ins, root service units, smb.conf,
# docker daemon.json, limine cmdline...), plus package and enabled-unit lists.
# Root-only files (SSH host keys, wifi PSKs, Tailscale state) come from the
# root job backup-root.sh. Restore steps: backup/RESTORE.md.
SYS_DST=/mnt/storage/home-secrets_backup/system
mkdir -p "$SYS_DST"
# find exits 1 on root-only dirs it can't enter; those are expected, hence || true.
{ find /etc \( -type f -o -type l \) -readable 2>/dev/null || true; } | sed 's|^/etc/||' > "$SYS_DST/etc-files.txt"
# A user can't chgrp to root's groups, so ownership is recorded in a list instead.
run_backup /etc/ "$SYS_DST/etc/" --files-from="$SYS_DST/etc-files.txt" --no-owner --no-group
find /etc -printf '%u:%g %m %p\n' 2>/dev/null > "$SYS_DST/etc-owners.txt" || true
pacman -Qqen > "$SYS_DST/pkglist-native.txt"
pacman -Qqem > "$SYS_DST/pkglist-foreign.txt"
systemctl list-unit-files --state=enabled --no-legend > "$SYS_DST/enabled-system-units.txt" 2>>"$LOG_FILE" || true
systemctl --user list-unit-files --state=enabled --no-legend > "$SYS_DST/enabled-user-units.txt" 2>>"$LOG_FILE" || true
getcap -r /usr/bin 2>/dev/null > "$SYS_DST/file-capabilities.txt" || true
# Container-owned paths (NPM data/, Beszel, ...) come back as nova after a restore;
# this list lets RESTORE.md chown them back.
{ find /home/nova/Automation /home/nova/Immich /home/nova/Jellyfin ! -user nova -printf '%u:%g %m %p\n' 2>/dev/null || true; } > "$SYS_DST/non-nova-owners.txt"
log "System lists saved ($(wc -l < "$SYS_DST/pkglist-native.txt") native, $(wc -l < "$SYS_DST/pkglist-foreign.txt") foreign pkgs)"

# Dopbase (team secrets manager, ~/Automation/dopbase/NOTES.md): master.key,
# server.toml and .dop backups rsynced; the live SQLite DB is snapshotted with
# sqlite3 .backup. Skips locks and this host's CLI login (session*, run-cache*).
# master.key sits beside the DB here (user's choice): the copy decrypts everything.
DOPBASE=/home/nova/.dopbase
DOPBASE_DST=/mnt/storage/home-secrets_backup/dopbase
run_backup "$DOPBASE/" "$DOPBASE_DST/" \
    --exclude='/dopbase.db*' --exclude='/session*' --exclude='/run-cache*'
if sqlite3 "$DOPBASE/dopbase.db" ".backup '$DOPBASE_DST/dopbase.db'" 2>&1 | tee -a "$LOG_FILE"; then
    chmod 600 "$DOPBASE_DST/dopbase.db"
    log "Dopbase DB snapshot OK"
else
    log "ERROR: Dopbase DB snapshot failed"
fi

# Hermes: config, .env, auth, memories, skills, profiles, sessions. Skipped as
# reinstallable or regenerable: the hermes-agent checkout (its local edits are
# saved as a patch below), the bundled node runtime, hermes-relay source, caches,
# logs and cron output. Live SQLite DBs are snapshotted after the rsync.
HERMES=/home/nova/.hermes
HERMES_DST=/mnt/storage/home-secrets_backup/hermes
run_backup "$HERMES/" "$HERMES_DST/" \
    --exclude='/hermes-agent/' \
    --exclude='/node/' \
    --exclude='/bin/' \
    --exclude='/hermes-relay/' \
    --exclude='/logs/' \
    --exclude='/cron/output/' \
    --exclude='/audio_cache/' \
    --exclude='/image_cache/' \
    --exclude='/cache/' \
    --exclude='/sandboxes/' \
    --exclude='*.lock' \
    --exclude='*.pid' \
    --exclude='*_cache.json' \
    --exclude='*_cache.yaml' \
    --exclude='/state.db*' \
    --exclude='/kanban.db*' \
    --exclude='/response_store.db*'
for db in state kanban response_store; do
    [ -f "$HERMES/$db.db" ] || continue
    if sqlite3 "$HERMES/$db.db" ".backup '$HERMES_DST/$db.db'" 2>&1 | tee -a "$LOG_FILE"; then
        log "Hermes $db.db snapshot OK"
    else
        log "ERROR: Hermes $db.db snapshot failed"
    fi
done
# Coding-agent setup (allowlist): instructions, agent/skill definitions,
# settings, MCP config, auth, memory. Not session history, checkpoints, caches
# or installed packages (reinstalled from packages.lock.json / plugin lists).
# Holds auth tokens, hence home-secrets_backup/. Memory DBs are snapshotted.
AGENTS_DST=/mnt/storage/home-secrets_backup/agents
run_backup /home/nova/.novacode/ "$AGENTS_DST/novacode/" \
    --include='/AGENTS.md' --include='/agents/***' --include='/skills/***' \
    --include='/extensions/***' --include='/goals/***' --include='/plugin-data/***' \
    --include='/settings.json' --include='/mcp.json' --include='/mcp-auth.json' \
    --include='/auth.json' --include='/trust.json' --include='/selected.json' \
    --include='/package-options.json' --include='/packages.lock.json' \
    --include='/project-packages.json' --exclude='*'
find /home/nova/.novacode/memory -name '*.db' | while read -r db; do
    rel="${db#/home/nova/.novacode/}"
    mkdir -p "$AGENTS_DST/novacode/$(dirname "$rel")"
    sqlite3 "$db" ".backup '$AGENTS_DST/novacode/$rel'" 2>&1 | tee -a "$LOG_FILE" \
        || log "ERROR: novacode memory snapshot failed: $rel"
done
run_backup /home/nova/.claude/ "$AGENTS_DST/claude/" \
    --include='/CLAUDE.md' --include='/agents/***' --include='/skills/***' \
    --include='/hooks/***' --include='/output-styles/***' --include='/plans/***' \
    --include='/settings.json' --include='/settings.local.json' \
    --include='/keybindings.json' --include='/claude-powerline.json' \
    --include='/.credentials.json' --include='/plugins/' \
    --include='/plugins/installed_plugins.json' --include='/plugins/known_marketplaces.json' \
    --exclude='*'

# Local edits to the hermes-agent checkout (e.g. the web_server.py host patch
# from HOST.md) plus the commit they apply to, so a fresh clone can be restored.
if git -C "$HERMES/hermes-agent" rev-parse HEAD > "$HERMES_DST/hermes-agent.HEAD" 2>>"$LOG_FILE" \
        && git -C "$HERMES/hermes-agent" diff > "$HERMES_DST/hermes-agent-local.patch" 2>>"$LOG_FILE"; then
    log "Hermes agent patch saved ($(wc -l < "$HERMES_DST/hermes-agent-local.patch") lines)"
else
    log "ERROR: could not save hermes-agent local patch"
fi

# Added 2026-11-29 before the OS reinstall. All under home-secrets_backup/ (samba-vetoed):
# project repos and the files below hold .env files, keys and logins.
HS=/mnt/storage/home-secrets_backup

# ~/Projects: source and git history (unpushed commits, uncommitted work), not
# dependencies or build output. google-cloud-sdk is a reinstallable download.
run_backup /home/nova/Projects/ "$HS/Projects/" \
    --exclude='node_modules/' --exclude='.venv/' --exclude='venv/' --exclude='__pycache__/' \
    --exclude='.next/' --exclude='.turbo/' --exclude='.astro/' --exclude='.cache/' \
    --exclude='target/' --exclude='dist/' --exclude='/google-cloud-sdk/'

# Loose secrets, logins and scripts in ~ (paths kept relative to ~; restore with
# rsync -a home-files/ ~/). A listed file that no longer exists gives exit 23 (warning).
run_backup /home/nova/ "$HS/home-files/" -r --files-from=<(printf '%s\n' \
    dopbase-root.json .secrets/ .claude.json .config/gh/ .config/gcloud/ .boto \
    .codex/auth.json .codex/config.toml hermes-setup/ \
    game-mode.sh gamemon.sh gamescope-watchdog.sh lutris.sh monitor_coolify.py \
    setup-battery-limit.sh parity-remove.sh unclamp-test.sh)

# MySQL: mysql/data/ is excluded above (container-owned, live), so take a logical
# dump instead. Written to .tmp first so a failed dump never replaces the last good one.
mkdir -p "$HS/mysql"
if (umask 077; docker exec mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysqldump -uroot --all-databases --single-transaction --routines --events --triggers' 2>>"$LOG_FILE" | gzip > "$HS/mysql/all-databases.sql.gz.tmp"); then
    mv "$HS/mysql/all-databases.sql.gz.tmp" "$HS/mysql/all-databases.sql.gz"
    log "MySQL dump OK ($(du -h "$HS/mysql/all-databases.sql.gz" | cut -f1))"
else
    rm -f "$HS/mysql/all-databases.sql.gz.tmp"
    log "ERROR: MySQL dump failed"
fi

# OpenSEO keeps its DB and generated secrets in named Docker volumes (under
# /var/lib/docker, lost on reinstall). Stop the stack for a consistent copy, tar
# each volume, start it again. Restore: system/SETUP.md in the dotfiles repo.
mkdir -p "$HS/openseo"
OPENSEO_RUNNING=$(docker ps -q --filter label=com.docker.compose.project=openseo-standalone)
# shellcheck disable=SC2086
[ -z "$OPENSEO_RUNNING" ] || docker stop $OPENSEO_RUNNING >/dev/null
for v in $(docker volume ls -q --filter label=com.docker.compose.project=openseo-standalone); do
    if docker run --rm -v "$v":/v:ro -v "$HS/openseo":/out alpine \
            sh -c "umask 077; tar -czf /out/$v.tar.gz.tmp -C /v . && mv /out/$v.tar.gz.tmp /out/$v.tar.gz" 2>&1 | tee -a "$LOG_FILE"; then
        log "OpenSEO volume $v OK"
    else
        log "ERROR: OpenSEO volume $v backup failed"
    fi
done
# shellcheck disable=SC2086
[ -z "$OPENSEO_RUNNING" ] || docker start $OPENSEO_RUNNING >/dev/null

log "=== Backup completed successfully at $(date) ==="
