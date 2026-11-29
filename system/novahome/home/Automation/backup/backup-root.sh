#!/usr/bin/env bash
# Root half of the backup: files the user-level backup-automation.sh can't read.
# Runs as root from backup-root.timer (system unit) shortly before the user job.
#   /etc/ssh/ssh_host_*                   : host keys, so clients don't get "host key changed"
#   /etc/NetworkManager/system-connections: wifi PSKs and the static DNS overrides
#   /var/lib/tailscale                    : node identity (same tailnet IP 100.88.215.101, no re-auth)
#   /etc/crypttab
# Destination is root-only (700). Restore steps: RESTORE.md in this directory.
set -euo pipefail

DST=/mnt/storage/home-secrets_backup/system/root-only
mountpoint -q /mnt/storage || { echo "ERROR: /mnt/storage is not mounted" >&2; exit 1; }
install -d -m 700 -o root -g root "$DST"

rsync -a --delete /etc/ssh/ "$DST/ssh/" --include='ssh_host_*' --exclude='*'
rsync -a --delete /etc/NetworkManager/system-connections/ "$DST/NetworkManager-system-connections/"
rsync -a --delete /var/lib/tailscale/ "$DST/tailscale/"
[ -f /etc/crypttab ] && cp -a /etc/crypttab "$DST/crypttab"
echo "root backup OK: $(find "$DST" -type f | wc -l) files"
