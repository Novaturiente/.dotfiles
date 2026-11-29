# Sunshine game streaming

## Index summary

Stream Lutris games from novahome to Moonlight on novarch while novahome stays headless. **On demand**: `~/Automation/sunshine/game.sh start|stop|status` over SSH. `start` runs `gamestream.service` (gamescope + Lutris as nova on tty1) and Sunshine; Sunshine captures via KMS and encodes on the Intel iGPU (VAAPI); games render on the NVIDIA RTX 2050. Web UI `:47990`, stream ports 47984-48010. Reachable only over Tailscale (ufw has a blanket ACCEPT on `tailscale0`, DROP elsewhere).

## Pieces

- **Package**: `sunshine` (cachyos repo). User unit `app-dev.lizardbyte.app.Sunshine.service` (alias `sunshine.service`). **Not enabled** (its `WantedBy=graphical-session.target` never fires here); `game.sh` starts/stops it.
- **Session**: `gamestream.service` (source here, installed to `/etc/systemd/system/`, not enabled). Runs `gamescope --prefer-vk-device 8086:46a6 -O DP-1,eDP-1 -W 1920 -H 1080 -r 60 -- lutris` as nova with `PAMName=login` + `TTYPath=/dev/tty1`, so logind gives it a seat0 session (DRM master for gamescope, `uaccess` on `/dev/uinput` for Sunshine input). `Conflicts=getty@tty1.service`. Quitting Lutris ends gamescope and the unit.
- **polkit**: `50-gamestream.rules` (installed to `/etc/polkit-1/rules.d/`) lets nova start/stop/restart only `gamestream.service` without sudo.
- **Root install**: `sudo bash ~/Automation/sunshine/install.sh` — installs `sunshine gamescope lutris`, the unit + polkit rule, sets the capability. Idempotent. Rebuilt 2026-11-29 from these notes: the old `~/Data/sunshine-session-sudo.sh` (which also removed a tty1 autologin drop-in) was lost.
- **Config**: `~/.config/sunshine/sunshine.conf` — `capture = kms`, `encoder = vaapi`, `adapter_name = /dev/dri/renderD128` (Intel; `renderD129` is NVIDIA), `csrf_allowed_origins = https://100.88.215.101:47990` (web UI over the Tailscale IP is otherwise blocked by CSRF protection). Config file changes need a Sunshine restart.
- **Capability**: KMS capture needs `setcap cap_sys_admin+p` on the real sunshine binary. **Package updates drop it** — rerun `sudo bash ~/Automation/sunshine/install.sh` after `sunshine` upgrades.
- **Audio**: works by default — Sunshine sets PipeWire's default sink to `sink-sunshine-stereo` during a stream and restores the speaker after. Games started before the stream connects may stay on the speaker; start them after connecting.
- **Lutris**: Wine runner defaults (`~/.local/share/lutris/runners/wine.yml`) use `gpu: card0` (NVIDIA, vendor 0x10de; `card1` is Intel) and `gamescope: false` — the session already is gamescope, a nested one adds latency and focus bugs.

## Client (novarch)

`moonlight-qt` (cachyos-extra-v3). Host `100.88.215.101` (Tailscale goes direct over the LAN, ~3 ms). Pair with the PIN in the web UI. Suggested: 1080p60, HEVC, ~20 Mbps, V-Sync off, hardware decoding.

## Gotchas

- gamescope shows one focused window: launcher/installer pop-ups can hide behind others. Install games over SSH or in a normal desktop, not through the stream.
- The only active output is the laptop panel `eDP-1` (DP-1 reads disconnected), so it lights up during a session; close the lid or use an HDMI dummy plug with `-O HDMI-A-1`.
- If the stream is black, KMS capture of gamescope failed; fallback is a small KDE session instead of gamescope.
- novahome is on WiFi (`wlan0`); Ethernet (`enp43s0`) gives lower, steadier latency.
- While a session runs, the local panel shows Lutris as nova (physical-access risk).
