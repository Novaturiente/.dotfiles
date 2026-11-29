#!/usr/bin/env bash
# Auto-switch power-profiles-daemon profile by charger state:
# AC plugged in -> performance, on battery (power cut) -> power-saver.
# Also sets the right profile at boot, since udev only fires on a change.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }

# 1. udev rule: react to ACAD (mains adapter) going online/offline
cat > /etc/udev/rules.d/99-power-profile.rules <<'CONF'
SUBSYSTEM=="power_supply", KERNEL=="ACAD", ATTR{online}=="1", RUN+="/usr/bin/powerprofilesctl set performance"
SUBSYSTEM=="power_supply", KERNEL=="ACAD", ATTR{online}=="0", RUN+="/usr/bin/powerprofilesctl set power-saver"
CONF
udevadm control --reload

# 2. Boot: replay the ACAD event once power-profiles-daemon is up
cat > /etc/systemd/system/power-profile-boot.service <<'CONF'
[Unit]
Description=Set power profile from AC state at boot
After=power-profiles-daemon.service
Wants=power-profiles-daemon.service

[Service]
Type=oneshot
ExecStart=/usr/bin/udevadm trigger --subsystem-match=power_supply --sysname-match=ACAD

[Install]
WantedBy=graphical.target
CONF
systemctl daemon-reload
# reenable: drops the old multi-user.target link (ppd starts after multi-user.target -> ordering cycle)
systemctl reenable power-profile-boot.service

# 3. Apply now
udevadm trigger --subsystem-match=power_supply --sysname-match=ACAD
sleep 1
echo "AC online: $(cat /sys/class/power_supply/ACAD/online)  profile: $(powerprofilesctl get)"
echo "Expect: 1 -> performance, 0 -> power-saver"
