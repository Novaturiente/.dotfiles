# Samba

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Master copy of `/etc/samba/smb.conf` (nothing under `/etc` is backed up, so it lives here, like `ssh-hardening/`). Two guest shares, no password on either: `Homeshare` (`~/Homeshare`, reachable from anywhere) and `Storage` (`/mnt/storage`, added 2026-09-12). `Storage` is scoped by `hosts allow = 192.168.220.0/24 100.64.0.0/10 127.0.0.1` because ufw allows SMB from `0.0.0.0/0`, and `veto files` hides `Automation_backup`, `home-secrets_backup` and `Vaultwarden_backup` — **any new secret-bearing directory on that disk must be added to that line.** Install: `sudo install -m 644 samba/smb.conf /etc/samba/smb.conf`, `sudo systemctl reload smb`. Detail: `samba/NOTES.md`.


Master copy of `/etc/samba/smb.conf`. Nothing under `/etc` is backed up by
`../backup/backup-automation.sh`, so the authoritative copy lives here and is installed
from here, the same arrangement as `../ssh-hardening/`.

## Install

```bash
sudo install -m 644 ~/Automation/samba/smb.conf /etc/samba/smb.conf
testparm -s /etc/samba/smb.conf    # no root needed; must print the shares with no errors
sudo systemctl reload smb          # units on Arch are smb.service and nmb.service, both running
```

Samba also re-reads `smb.conf` on its own about once a minute, so a missed reload shows up as
a share that appears a minute late, not as a broken one.

## Shares

| Share | Path | Who can reach it |
|---|---|---|
| `Homeshare` | `/home/nova/Homeshare` | any host, no password |
| `Storage` | `/mnt/storage` | `192.168.220.0/24` (home WiFi), `100.64.0.0/10` (tailnet), loopback — no password |

Both are guest shares. `map to guest = Bad User` in `[global]` turns any unknown username into
the guest account, and `guest only = yes` forces even a supplied username down that path, so no
password is ever asked for. `force user = nova` makes every file operation run as uid 1000, so
anything dropped in is owned by the same account the containers run as.

## Why `Storage` is restricted and `Homeshare` is not

`ufw` allows `139,445/tcp` and `137,138/udp` from `0.0.0.0/0`, so the firewall does not scope
SMB at all. `hosts allow` on the `Storage` share does it instead: once that list exists, every
address outside it is refused. The two entries are the home WiFi subnet and the Tailscale CGNAT
range.

The disk also carries backups that must not leave the box:

- `Automation_backup/` — every stack's `.env`, the Telegram userbot session file (holds a logged-in
  Telegram account), the Cloudflare tunnel credential, the NPM `database.sqlite`.
- `home-secrets_backup/` — a copy of `~/.env`.
- `Vaultwarden_backup/` — the encrypted vault database.

`veto files` blocks those three names plus `lost+found`. A vetoed name is not listed and cannot be
opened even by a client that types the full path, and `delete veto files = no` stops a client from
removing a parent directory that contains vetoed files. This is a guest share, so the veto is the
only thing standing between the WiFi and those secrets — **never add a directory holding secrets to
this disk without adding it to that line as well.**

## Verifying

```bash
smbclient -L localhost -N                       # lists Homeshare and Storage
smbclient //localhost/Storage -N -c 'ls'        # books, immich, opencloud visible; backups absent
```

`-N` means no password, which is the point of a guest share. From the laptop the address is
`smb://192.168.220.100/Storage`, or `smb://100.88.215.101/Storage` over Tailscale.
