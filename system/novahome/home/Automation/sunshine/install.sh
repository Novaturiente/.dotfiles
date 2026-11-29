#!/usr/bin/env bash
# Root install for on-demand game streaming (NOTES.md). Run: sudo bash install.sh
# Idempotent. Rerun after every sunshine package update: updates drop the capability.
# Replaces ~/Data/sunshine-session-sudo.sh (lost; rebuilt from NOTES.md 2026-11-29).
set -euo pipefail
cd "$(dirname "$0")"

pacman -S --needed --noconfirm sunshine gamescope lutris
install -m 644 gamestream.service /etc/systemd/system/gamestream.service
install -m 644 50-gamestream.rules /etc/polkit-1/rules.d/50-gamestream.rules
# KMS capture needs CAP_SYS_ADMIN on the real binary, not a symlink.
setcap cap_sys_admin+p "$(readlink -f /usr/bin/sunshine)"
systemctl daemon-reload
echo "sunshine installed; start a session with ~/Automation/sunshine/game.sh start"
