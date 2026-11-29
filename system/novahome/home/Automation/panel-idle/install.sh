#!/usr/bin/env bash
# Install panel-idle: laptop panel backlight off after 5 idle minutes on the console.
# Script is copied to /usr/local/bin so a root service never runs a user-writable file.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
here="$(dirname "$(readlink -f "$0")")"

install -m 755 -o root -g root "$here/panel-idle.py" /usr/local/bin/panel-idle

cat > /etc/systemd/system/panel-idle.service <<'CONF'
[Unit]
Description=Laptop panel backlight off after 5 idle minutes on the console

[Service]
ExecStart=/usr/local/bin/panel-idle
# Never leave the panel dark if the service stops or crashes
ExecStopPost=/bin/sh -c 'echo 0 > /sys/class/backlight/intel_backlight/bl_power'
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
CONF
systemctl daemon-reload
systemctl enable --now panel-idle.service
systemctl restart panel-idle.service
sleep 1
systemctl --no-pager status panel-idle.service | head -5
