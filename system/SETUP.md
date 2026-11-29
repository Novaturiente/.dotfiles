# Setting up novarch and novahome

Two machines, one entry point, one repo: `system/setup.sh <machine>` (with no
machine name it uses the hostname).

| Command | Runs |
|---|---|
| `setup.sh novarch` | `system/novarch/setup.sh` |
| `setup.sh novahome` | `system/novahome/setup.sh` |
| `setup.sh novahome --post` | `system/novahome/post-restore.sh` |

All run as `nova`, never with `sudo` (they call `sudo` themselves). The two
first-boot scripts reboot at the end. Each uses its own novarch package folder: `system/packages`
for the laptop, `system/novahome/packages` for the server. novarch reads every
top-level file in its folder, so the server would otherwise get the laptop's
desktop lists.

---

## novarch (laptop)

### Before setup.sh

1. Install CachyOS with **limine** as boot loader and **btrfs** root. Pick no
   desktop: the script installs Hyprland, niri and Ly itself.
2. Create the user `nova`, then log in on a TTY.
3. Clone the repo to `~/.dotfiles`. The `git@github.com` remote needs an SSH key
   on GitHub; without one, clone over HTTPS and switch the remote later:

   ```sh
   git clone https://github.com/Novaturiente/.dotfiles ~/.dotfiles
   git -C ~/.dotfiles remote set-url origin git@github.com:Novaturiente/.dotfiles.git
   ```

4. Run it:

   ```sh
   ~/.dotfiles/system/setup.sh novarch
   ```

   `novarch sync` shows its plan and asks before it changes anything.

### After setup.sh

- **Tailscale:** `sudo tailscale up`. The `~/server` sshfs mount (novahome's home)
  needs it.
- **novacode:** `novacode login claude` (`settings.json` picks a claude model).
- **Boot splash and hibernate:** in `/etc/mkinitcpio.conf` the `HOOKS` need
  `plymouth` and `resume`. Hibernate also needs a swap file (for example
  `/swap/swapfile`) and `resume=` on the kernel command line, plus `quiet splash`.
  Then run `sudo limine-mkinitcpio`.
- **Face unlock for sudo and swaylock:** hand edits to `/etc/pam.d/system-auth`
  and the IR emitter setup. Follow `system/HOWDY-FACE-AUTH.md`.
- **Bitwarden face unlock (rbw + TPM):** follow `system/RBW-FACE-UNLOCK.md`.
- **hyprglass plugin:** run `~/.dotfiles/scripts/hyprglass.sh build` (again after each Hyprland upgrade);
  `hyprland.lua` loads it at startup.
- **novacode links:** `novacode install`, `mcp add` and `Always` approvals turn
  the stowed links in `~/.novacode` into real files. Check with
  `ls -l ~/.novacode` and relink if needed.

---

## novahome (server)

### What to check before reinstalling

- **The media library has one copy only**: `/mnt/storage/Homeshare` (since
  2026-11-29; `~/Homeshare` is a link to it, recreated by `post-restore.sh`). It
  survives a reinstall untouched but is not backed up anywhere else.
- **MySQL** is backed up as a nightly dump
  (`home-secrets_backup/mysql/all-databases.sql.gz`), not as `mysql/data/`. The
  last backup before the wipe must be the newest dump.
- Run one last backup and check that it finished:

  ```sh
  systemctl --user start backup-automation.service
  tail -3 ~/.cache/backup-automation/backup.log
  ```

  A log that shows `=== Backup started` and no end line means the USB drive hung.
- Check the USB drive UUID still matches the one `setup.sh` writes to
  `/etc/fstab`:

  ```sh
  lsblk -no UUID,MOUNTPOINT | grep /mnt/storage   # want d2a5667d-1120-49a6-8ce1-4018633fe64a
  ```

### Install and setup.sh

1. Install CachyOS with **limine**, **btrfs** root and **no desktop**. Hostname
   `novahome`, user `nova`.
2. Log in on the TTY (or over SSH from the laptop's LAN), clone the repo to
   `~/.dotfiles` (HTTPS, as above), then run:

   ```sh
   ~/.dotfiles/system/setup.sh novahome
   ```

   It installs the packages, deletes the installer's snapper snapshots and removes
   snapper, copies `system/novahome/system/` onto `/`, adds `consoleblank=300`,
   adds `/mnt/storage` to fstab, stows the dotfiles (all except `.novacode` and
   systemd user units), installs novacode, enables linger, masks sleep, enables the
   services, sets up ufw and reboots.

### After setup.sh

Do these in order: later steps need files from the restore.

1. **Root-only files and Tailscale.** Restore the SSH host keys, wifi connections and
   Tailscale state (written by `backup-root.sh`) before Tailscale first logs in. That
   keeps the same tailnet node, name and IP `100.88.215.101`. It also keeps the host
   key the laptop's `known_hosts` already trusts:

   ```sh
   R=/mnt/storage/home-secrets_backup/system/root-only
   # root-only/ is mode 700: globs must expand in a root shell, not nova's
   sudo sh -c "cp -a $R/ssh/ssh_host_* /etc/ssh/" && sudo systemctl restart sshd
   sudo cp -a $R/NetworkManager-system-connections/. /etc/NetworkManager/system-connections/
   sudo sh -c 'chmod 600 /etc/NetworkManager/system-connections/*'; sudo nmcli connection reload
   sudo systemctl stop tailscaled; sudo cp -a $R/tailscale/. /var/lib/tailscale/; sudo systemctl start tailscaled
   tailscale ip -4   # want 100.88.215.101; only if it is logged out: sudo tailscale up
   ```

2. **Restore from `/mnt/storage`.** The backups are plain rsync mirrors, so
   copying them back is enough:

   ```sh
   B=/mnt/storage
   rsync -a $B/Automation_backup/ ~/Automation/
   rsync -a $B/Immich_backup/     ~/Immich/
   rsync -a $B/Jellyfin_backup/   ~/Jellyfin/
   rsync -a $B/Vaultwarden_backup/data/ ~/Automation/vaultwarden/data/
   S=$B/home-secrets_backup
   rsync -a $S/.env ~/.env
   rsync -a $S/ssh/ ~/.ssh/
   rsync -a $S/oci/ ~/.oci/
   rsync -a $S/systemd-user/ ~/.config/systemd/user/
   rsync -a $S/kdeconnect/ ~/.config/kdeconnect/
   rsync -a $S/mcp-email-server-container/ ~/.config/mcp-email-server-container/
   # fish: keep the stowed laptop files, add the server-only conf.d (DOPBASE_URL, ...)
   rsync -a --ignore-existing --exclude=niri-autostart.fish $S/fish/ ~/.config/fish/
   rsync -a $S/local-bin/ ~/.local/bin/
   mkdir -p ~/.docker; cp -a $S/docker/config.json ~/.docker/
   rsync -a $S/dopbase/ ~/.dopbase/
   rsync -a $S/hermes/ ~/.hermes/
   rsync -a $S/agents/novacode/ ~/.novacode/
   rsync -a $S/agents/claude/ ~/.claude/
   rsync -a $S/home-files/ ~/   # dopbase-root.json, .secrets, .claude.json, gh/gcloud/codex logins, ~ scripts
   rsync -a $S/Projects/ ~/Projects/   # source + .git, no node_modules/.venv: reinstall per project
   chmod 700 ~/.ssh ~/.dopbase; chmod 600 ~/.env ~/.ssh/id_*
   ```

   The SQLite snapshots (Vaultwarden, OmniRoute, arr, Authelia, lldap, Beszel, Gotify,
   NPM, 9router, Dopbase, Hermes, novacode memory, the Telegram session) sit at the
   paths the apps expect, so the copies above put them back in place. Full list and
   reasons: `~/Automation/backup/RESTORE.md`.

   `~/.local/bin` comes back with links to tools that are not backed up. Reinstall
   them: uv tools (`oci-cli`, `yt-dlp`, `skillevaluator`), bun, codex, pi, codegraph,
   and the Hermes node tree (`agent-browser`, `omniroute` CLI). agent-browser then
   needs its browser: `agent-browser install`. Headed mode runs it under Xvfb
   (`xvfb-run agent-browser --headed ...`).

3. **novacode packages**, pinned by the restored lock file:

   ```sh
   jq -r 'to_entries[] | "\(.value.source)|\(.value.tag // .value.rev)"' ~/.novacode/packages.lock.json |
     while IFS='|' read -r src ref; do novacode install "$src" --ref "$ref"; done
   ```

   Then `novacode login claude` if the restored login has expired.

4. **Hermes Agent.** The checkout is not backed up, only its base commit and local
   patch. Clone the hermes-agent repo into `~/.hermes/hermes-agent`, then:

   ```sh
   cd ~/.hermes/hermes-agent
   git checkout "$(cat ../hermes-agent.HEAD)"
   git apply ../hermes-agent-local.patch
   ```

5. **Stage 2: services.**

   ```sh
   ~/.dotfiles/system/setup.sh novahome --post
   ```

   `post-restore.sh` stops if the restore is missing. It is safe to rerun. It:
   - copies `system/novahome/home/` over `~` (the repo's `~/Automation`, `~/Immich`,
     `~/Jellyfin` config wins over the backup copy; secrets and data stay as restored),
   - clones open-seo at the pinned commit and restores its Docker volumes from
     `home-secrets_backup/openseo/` (skipped for volumes that already exist),
   - installs the root pieces from `~/Automation`: `cpu-power` and `panel-idle`
     (their `install.sh`), `backup-root` script and timer, `smb.conf` (then enables
     smb/nmb). No game streaming: novahome is headless only (`sunshine/` stays in
     `~/Automation` unused; `$B/Games_backup` stays on the drive),
   - gives container-owned paths their owners back (`non-nova-owners.txt`),
   - links the adb key the TV trusts into `~/.android`,
   - runs `uv sync` for telegram-file-bot,
   - links and enables the user units and timers, and disables the old desktop and
     audio units the restore brings back (DMS, ydotool, speaker volume),
   - starts every Docker stack (`nginx-proxy-manager` first: others join its network);
     Jellyfin after `set-intel-render.sh` (render node and render/video GIDs),
   - sets up `tailscale serve` for the three Hermes ports.

6. **Left by hand.**
   - NPM's `letsencrypt/` folder is not backed up. Re-issue the certificates from
     the NPM UI (Cloudflare DNS-01; the token is `CLOUDFLARE_API` in `~/.env`).
   - Restore the MySQL dump:
     `gunzip -c /mnt/storage/home-secrets_backup/mysql/all-databases.sql.gz | docker exec -i mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot'`
   - `eec-redis-dev` (loopback dev Valkey on `127.0.0.1:6390`, no data) was started by
     hand with `docker run`, not compose. Start it again with the password the EEC
     project expects (in Dopbase).
   - Check TV control: `systemctl --user status tv-watch tv-mpris kdeconnect` and
     `~/Automation/tv-watch/tv-mpris.py --selftest`.
   - Optional SSH rate limits (not active on the old install):
     `sudo install -m 644 ~/Automation/ssh-hardening/10-rate-limit.conf /etc/ssh/sshd_config.d/ && sudo systemctl reload sshd`.
   - ufw drops new ports from containers until allowed; `setup.sh` allows all of
     `172.16.0.0/12`. If an NPM upstream hangs for 60 s and then returns 504, check
     that rule first: `sudo ufw status`.

### Keeping the repo copy current

`system/novahome/home/` is a copy of novahome's hand-written config. After changing
anything in `~/Automation`, `~/Immich` or `~/Jellyfin` on the server, refresh it from
the laptop and review before committing (the repo is public):

```sh
~/.dotfiles/scripts/novahome/pull-home.sh
git -C ~/.dotfiles diff --stat system/novahome/home
```

`system/novahome/home.filter` decides what comes in. New secret or state file on the
server → add it to the filter first.

### Checks after the next reboot

```sh
cat /sys/bus/pci/devices/0000:01:00.0/power/runtime_status   # suspended (RTX 2050 off)
grep -o consoleblank=300 /proc/cmdline
sysctl net.ipv4.tcp_congestion_control                        # bbr
cat /sys/kernel/mm/transparent_hugepage/enabled               # [madvise]
cat /sys/block/nvme0n1/queue/scheduler                        # [none]
findmnt /mnt/storage
systemctl --failed; systemctl --user --failed
```