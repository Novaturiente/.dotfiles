# sshd rate limiting

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Master copy of `/etc/ssh/sshd_config.d/10-rate-limit.conf` (nothing under `/etc` is backed up, so it lives here). Keeps password auth enabled but makes guessing impractical with `MaxAuthTries 3`, `LoginGraceTime 20`, per-source startup limits and raised `PerSourcePenalties` — a native OpenSSH 9.8+ feature, so no fail2ban. Install: `sudo install -m 644 ssh-hardening/10-rate-limit.conf /etc/ssh/sshd_config.d/`, `sudo sshd -t`, `sudo systemctl reload sshd`. Detail: `ssh-hardening/NOTES.md`.


Moved out of `~/Automation/CLAUDE.md` on 2026-08-27 to keep that file a terse index. Full detail lives here.

Holds `10-rate-limit.conf`, the master copy of the sshd drop-in installed at `/etc/ssh/sshd_config.d/10-rate-limit.conf` (nothing under `/etc` is backed up, so it lives here and rides along in `Automation_backup`). **Password authentication is deliberately kept enabled** — this file makes guessing impractical rather than removing passwords. Sets `MaxAuthTries 3`, `LoginGraceTime 20`, `MaxStartups 10:30:60`, `PerSourceMaxStartups 4`, `PerSourceNetBlockSize 32:128` (penalties tracked per exact IP, so one device's penalty never blocks another), and raises `PerSourcePenalties` to `authfail:20s invaliduser:60s noauth:5s grace-exceeded:30s max:2h min:10s`. Penalties are an OpenSSH 9.8+ native feature (this host runs 10.4p1), so no fail2ban is installed or needed. The `10-` prefix matters: sshd takes the first value it sees for a keyword and `sshd_config` includes `sshd_config.d/*.conf` on line 2, so this sorts ahead of `20-systemd-userdb.conf` and `99-archlinux.conf`. Install with `sudo install -m 644 ssh-hardening/10-rate-limit.conf /etc/ssh/sshd_config.d/`, verify with `sudo sshd -t`, apply with `sudo systemctl reload sshd`. If a Match block is ever wanted to exempt the tailnet, `Match Address 100.64.0.0/10` is the place.
