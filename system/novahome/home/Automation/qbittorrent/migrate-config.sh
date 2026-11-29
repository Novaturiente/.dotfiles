#!/usr/bin/env bash
# Migrate the existing qbittorrent-nox setup into this Docker stack's ./config:
#   - settings (qBittorrent.conf), categories, RSS rules, watched folders
#   - BT_backup resume data = your active torrents
# and enable the VueTorrent alternative WebUI + a sane default save path.
#
# Safe to run while the old service is up (it copies a snapshot), but for a
# clean cutover run it AFTER stopping qbittorrent-nox so torrents are flushed.
# Idempotent: re-running refreshes the copy without duplicating settings.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_CONF="$HOME/.config/qBittorrent"
SRC_DATA="$HOME/.local/share/qBittorrent"
DST="$HERE/config/qBittorrent"

mkdir -p "$DST/BT_backup" "$DST/rss"

# ---- settings + metadata ----
for f in qBittorrent.conf categories.json watched_folders.json; do
  [ -f "$SRC_CONF/$f" ] && cp -a "$SRC_CONF/$f" "$DST/$f"
done
[ -d "$SRC_CONF/rss" ] && cp -a "$SRC_CONF/rss/." "$DST/rss/" 2>/dev/null || true

# ---- active torrents (resume data lives in the DATA dir, not config) ----
if [ -d "$SRC_DATA/BT_backup" ]; then
  cp -a "$SRC_DATA/BT_backup/." "$DST/BT_backup/"
  echo "Copied $(ls "$SRC_DATA/BT_backup"/*.fastresume 2>/dev/null | wc -l) active torrent(s)."
fi

# ---- enable VueTorrent + default save path (once) ----
CONF="$DST/qBittorrent.conf"
if [ -f "$CONF" ] && ! grep -q 'AlternativeUIEnabled' "$CONF"; then
  awk '
    /^\[Preferences\]/ && !p { print;
      print "WebUI\\AlternativeUIEnabled=true";
      print "WebUI\\RootFolder=/vuetorrent"; p=1; next }
    /^\[BitTorrent\]/ && !b { print;
      print "Session\\DefaultSavePath=/home/nova/Downloads"; b=1; next }
    { print }
  ' "$CONF" > "$CONF.tmp" && mv "$CONF.tmp" "$CONF"
  echo "Enabled VueTorrent alt WebUI (/vuetorrent) + default save path."
else
  echo "VueTorrent settings already present; left config as-is."
fi

echo "Migration staged -> $DST"
