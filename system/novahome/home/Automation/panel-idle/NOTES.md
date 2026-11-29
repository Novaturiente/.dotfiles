# panel-idle

## Index summary
Root system service `panel-idle.service` turns the laptop panel (`eDP-1`, `intel_backlight`) backlight off after 5 idle minutes, because `consoleblank=300` does nothing on i915 here (tested 2026-11-21: tty1 in KD_TEXT, `setterm --blank force` left the screen on). External `DP-1` monitor is not touched.

## How it works
- `panel-idle.py` watches every non-virtual `/dev/input/event*` (virtual ones such as `ydotoold` and Sunshine inputs are skipped, so remote tools don't wake the panel). Rescans devices and logins every 30 s.
- No input for 300 s and no local console login → writes `4` to `/sys/class/backlight/intel_backlight/bl_power`. Any input → writes `0`.
- Local login = a logind session with a `tty*` TTY or seat `seat0` (SSH `pts/*` sessions don't count). The Sunshine autologin on tty1 counts, so the panel stays on while streaming.
- `ExecStopPost` writes `0`, so stopping or crashing the service never leaves the panel dark.

## Install / update
`sudo ~/Automation/panel-idle/install.sh` copies the script to `/usr/local/bin/panel-idle` (root-owned, so the root service never runs a user-writable file) and (re)starts the service. Re-run after editing `panel-idle.py`.

## Undo
`sudo systemctl disable --now panel-idle.service && sudo rm /etc/systemd/system/panel-idle.service /usr/local/bin/panel-idle`
