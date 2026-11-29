#!/usr/bin/env bash
# Resolve the Intel iGPU render node and pin Jellyfin's QSV/VAAPI config to it.
#
# Why this exists: DRM render-node numbers are assigned in driver-probe order at
# boot, so the Intel iGPU is renderD128 on one boot and renderD129 on the next
# (the NVIDIA card takes the other). The udev rule 99-jellyfin-intel-gpu.rules
# gives us a stable /dev/dri/intel-render symlink, but that is NOT sufficient on
# its own: libva resolves the VA driver by looking the device path's *basename*
# up in /sys/class/drm/. The container shares the host's sysfs, so mapping the
# Intel node in under a different name (e.g. intel-render -> renderD128 while
# the real Intel minor is 129) makes libva read /sys/class/drm/renderD128, find
# the NVIDIA card, and fail with "Cannot open a VA display from DRM device".
#
# So the in-container path must keep the *same name* as the host node. This
# script resolves that name by PCI address and records it for compose +
# encoding.xml, so both always agree with the current boot's numbering.
#
# Run after any reboot that changes the numbering (safe to run any time):
#   ~/Jellyfin/set-intel-render.sh && cd ~/Jellyfin && docker compose up -d
set -euo pipefail

INTEL_PCI="0000:00:02.0"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BY_PATH="/dev/dri/by-path/pci-${INTEL_PCI}-render"

if [[ ! -e $BY_PATH ]]; then
    echo "ERROR: $BY_PATH missing - is the Intel iGPU at PCI $INTEL_PCI?" >&2
    exit 1
fi

NODE="$(readlink -f "$BY_PATH")"
DRIVER="$(basename "$(readlink -f "/sys/class/drm/$(basename "$NODE")/device/driver")")"
if [[ $DRIVER != i915 && $DRIVER != xe ]]; then
    echo "ERROR: $NODE is driven by '$DRIVER', not i915/xe. Refusing." >&2
    exit 1
fi

echo "Intel render node: $NODE (driver $DRIVER)"

# 1. compose device mapping - same path inside and out, so the name matches sysfs.
#    Plus the host's render/video GIDs for group_add: the numbers differ per install.
printf 'INTEL_RENDER=%s\nRENDER_GID=%s\nVIDEO_GID=%s\n' "$NODE" \
    "$(getent group render | cut -d: -f3)" "$(getent group video | cut -d: -f3)" > "$HERE/.env"
echo "Wrote $HERE/.env"

# 2. Jellyfin's encoding.xml must point at the same path. Jellyfin rewrites this
#    file on shutdown, so only edit it while the container is stopped.
ENC="$HERE/config/config/encoding.xml"
if [[ -f $ENC ]]; then
    if docker inspect -f '{{.State.Running}}' jellyfin 2>/dev/null | grep -q true; then
        echo "Stopping jellyfin to edit encoding.xml safely..."
        docker stop jellyfin >/dev/null
    fi
    sed -i -E "s#<QsvDevice>[^<]*</QsvDevice>#<QsvDevice>$NODE</QsvDevice>#; \
               s#<VaapiDevice>[^<]*</VaapiDevice>#<VaapiDevice>$NODE</VaapiDevice>#" "$ENC"
    echo "Pinned QsvDevice/VaapiDevice -> $NODE in encoding.xml"
else
    echo "WARN: $ENC not found; set QSV/VAAPI device to $NODE manually." >&2
fi

echo "Now run: cd $HERE && docker compose up -d"
