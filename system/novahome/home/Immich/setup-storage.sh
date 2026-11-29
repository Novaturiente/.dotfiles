#!/usr/bin/env bash
#
# setup-storage.sh — mount the external "storage" SSD at /mnt/storage and make
# sure the Immich data folders exist. Safe to run repeatedly (idempotent).
#
# Use this to re-attach the drive after an OS reinstall or on another machine.
# It finds the disk by its filesystem LABEL, so the device name (sda/sdb/...)
# doesn't matter.
#
# *** This script does NOT format the drive — your data is preserved. ***
# (First-time formatting is a separate, deliberate one-off; see README.)
#
set -euo pipefail

LABEL="storage"
MOUNT="/mnt/storage"
OWNER="$(id -un)"
IMMICH_DIR="$MOUNT/immich"

echo "== Looking for a filesystem labeled '$LABEL' =="
DEV="$(blkid -L "$LABEL" 2>/dev/null || true)"
if [ -z "$DEV" ]; then
  echo "❌ No drive labeled '$LABEL' found. Is the SSD plugged in?"
  echo "   Currently attached:"
  lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT
  exit 1
fi
UUID="$(blkid -s UUID -o value "$DEV")"
echo "   found: $DEV  (UUID=$UUID)"

echo "== Ensuring mount point $MOUNT exists =="
sudo mkdir -p "$MOUNT"

echo "== Ensuring /etc/fstab entry =="
if grep -q "$UUID" /etc/fstab; then
  echo "   already present, skipping."
else
  echo "UUID=$UUID  $MOUNT  ext4  defaults,nofail,x-systemd.device-timeout=10  0  2" \
    | sudo tee -a /etc/fstab
fi

echo "== Mounting =="
sudo systemctl daemon-reload
if mountpoint -q "$MOUNT"; then
  echo "   already mounted."
else
  sudo mount "$MOUNT"
fi

echo "== Setting ownership of mount root to $OWNER (read/write) =="
# Only the top level — leaves the Postgres data dir (owned by the postgres uid)
# untouched, which matters when restoring an existing database.
sudo chown "$OWNER:$OWNER" "$MOUNT"

echo "== Ensuring Immich data folders exist =="
mkdir -p "$IMMICH_DIR/library" "$IMMICH_DIR/postgres"

echo
echo "✅ '$LABEL' mounted at $MOUNT (read/write as $OWNER)"
echo "   Immich data: $IMMICH_DIR/{library,postgres}"
df -h "$MOUNT" | sed 's/^/   /'
