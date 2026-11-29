# tv-watch

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Xiaomi TV control (2026-11-01). `tv-watch.service`: keeps adb on `192.168.220.102:5555` and wakes the ARC soundbar (`setsam on`) when media plays without it. `tv-mpris.service`: TV as MPRIS player `tv`; headless `kdeconnect.service` shares it to the phone and pauses it on calls (ufw 1714-1764 LAN). `adbkey` = adb identity the TV trusts (`~/.android/adbkey*` symlink here). Detail: `tv-watch/NOTES.md`.


`tv-watch.sh`, run by `tv-watch.service` (user unit, symlinked into `~/.config/systemd/user/`). Added 2026-11-01.

## What it does

Every 5 s:

1. **Keeps adb connected** to the Xiaomi TV (`MiTV-AXFR2`) at `192.168.220.102:5555` (router DHCP reservation, changed from `.123` on 2026-11-04). When the TV is off or rebooted, its entry goes `offline`; the script drops it and runs `adb connect` again. While the TV shows `unauthorized`, it waits, because reconnecting would close the TV's "Allow USB debugging" prompt.
2. **Wakes the soundbar** (JBL CINEMA SB231, HDMI ARC, CEC logical address 5) when the TV is playing media but the soundbar has left System Audio Mode. Then it waits 30 s.

## How the soundbar check works

- **Playing:** `dumpsys audio` has a player in `state:started` with `usage=USAGE_MEDIA`. SmartTube's paused player does not count. Netflix while paused is unverified.
- **Soundbar asleep:** `dumpsys hdmi_control` shows `mSystemAudioActivated: false`. When the soundbar auto-standbys it sends `<Terminate ARC>` (`50:C5`) and `<Set System Audio Mode>` off (`5F:72:00`).
- **Wake:** `cmd hdmi_control setsam on` makes the TV send `<System Audio Mode Request>` (`05:70:00:00`). The same message woke the soundbar at TV boot. The CLI prints `Set System Audio Mode timed out.` even when the soundbar answers; ignore it.
- **`done (Target not available)`** (seen 2026-11-11): the TV has dropped the soundbar from its CEC device list, so `setsam` sends nothing. The script then sets `hdmi_cec_enabled` 0 then 1 (reruns CEC device discovery) and retries `setsam on`.
- Turning the soundbar off on purpose while something plays gets undone within 5 s.

## Why port 5555, not wireless debugging

The wireless-debugging (TLS) port is random on every boot and needs its own pairing. On this firmware `service.adb.tcp.port=5555` came back after a reboot. If 5555 ever stops coming back, run `adb tcpip 5555` from a machine that has a wireless-debugging connection.

The TV side: the custom launcher `com.nova.tvhome` (repo `~/personal/tv-debloat` on novarch) turns wireless debugging back on after boot. It needs `WRITE_SECURE_SETTINGS` granted with `pm grant`.

## Phone media card (tv-mpris + KDE Connect)

- `tv-mpris.py`, run by `tv-mpris.service`, publishes the TV as MPRIS player `org.mpris.MediaPlayer2.tv` every 3 s: title = foreground app (Netflix, SmartTube, ...), artist `TV`, status from `dumpsys audio`. Play/pause sends `KEYCODE_MEDIA_PLAY_PAUSE`; next/previous send fast-forward/rewind. Self-check: `tv-mpris.py --selftest`.
- It is a copy of `~/.dotfiles/scripts/tv-remote.py` from novarch. On novarch that script runs with `TV_MPRIS=0` (adb connection only, for the keyboard binds), so the phone sees one `tv` player, not two.
- `kdeconnect.service` runs `kdeconnectd` headless (`QT_QPA_PLATFORM=offscreen`). Its `mpriscontrol` plugin shows the player on the paired phone (Galaxy S25 Ultra); `pausemusic` pauses it during calls. Needs ufw allow for 1714-1764 tcp+udp from `192.168.220.0/24` (added 2026-11-02).
- No card when the TV is in standby: it drops off the network.
- Phone "Mirror to TV" button: KDE Connect Run command, stored in `~/.config/kdeconnect/11c5ba94ecfc4b418db1d193d30907a5/kdeconnect_runcommand/config`. It runs `adb shell am start -n com.xiaomi.mitv.smartshare/.wifidisplay.WfdActivity`, because the TV's Miracast receiver only listens while that screen is open. Restart `kdeconnect.service` after editing the config.

## ADB key

`adbkey` / `adbkey.pub` here are novahome's adb identity, which the TV trusts ("Always allow"). `~/.android/adbkey*` are symlinks to them, so the backup covers the key. If it is lost, the TV asks to allow the new key on screen.

## Checks

```sh
systemctl --user status tv-watch.service
journalctl --user -u tv-watch.service -f
adb devices
```

The TV IP is fixed. If the router changes it, set `Environment=TV_ADDR=<ip>:5555` in the unit, or reserve the IP on the router.
