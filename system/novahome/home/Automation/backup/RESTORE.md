# Restore novahome after an OS reinstall

Goal: bring every service back with its data, from `/mnt/storage` alone. Written 2026-11-25; keep it in step with `backup-automation.sh` and `backup-root.sh`.

`B=/mnt/storage` below. Two backup jobs feed it:

- `backup-automation.sh` (user `nova`, daily 00:00): `~/Automation`, `~/Immich`, `~/Jellyfin`, home secrets, the readable part of `/etc`, package and unit lists.
- `backup-root.sh` (root, daily 23:50, **must be installed**, step 9): SSH host keys, wifi connections, Tailscale state, `crypttab`.

Not backed up on purpose (the user's choice, 2026-11-25): `~/Homeshare` (media, lives on `/mnt/storage/Homeshare` since 2026-11-29), `~/Pictures`, `~/personal`, `~/Data`, `~/Games`. Also skipped as regenerable or throwaway: `mysql/data`, `redis/data`, NPM `letsencrypt/`, Docker image/model caches.

Immich photos + Postgres and OpenCloud data already live on `/mnt/storage`, so they survive a reinstall untouched.

## 1. Base system

1. Install CachyOS (Arch). Hostname `novahome`, user `nova` with **uid/gid 1000** (file ownership in the backup assumes it).
2. Mount the backup drive. Its fstab line is in `$B/home-secrets_backup/system/etc/fstab`:
   ```
   UUID=d2a5667d-1120-49a6-8ce1-4018633fe64a  /mnt/storage  ext4  defaults,nofail,x-systemd.device-timeout=10  0  2
   ```
   `sudo mkdir -p /mnt/storage`, add the line to `/etc/fstab`, `sudo mount /mnt/storage`.
3. Packages:
   ```
   S=$B/home-secrets_backup/system
   sudo pacman -S --needed - < $S/pkglist-native.txt
   paru -S --needed - < $S/pkglist-foreign.txt     # AUR; drop lines that no longer exist
   ```
4. Groups: `sudo usermod -aG docker,video,render,input,libvirt,gamemode nova` (full list: `nova`'s line in `$S/etc/group`). Log out and in.

## 2. Root-only files (from `backup-root.sh`)

```
R=$B/home-secrets_backup/system/root-only
sudo cp -a $R/ssh/ssh_host_* /etc/ssh/
sudo cp -a $R/NetworkManager-system-connections/. /etc/NetworkManager/system-connections/
sudo chmod 600 /etc/NetworkManager/system-connections/*; sudo nmcli connection reload
sudo systemctl stop tailscaled; sudo cp -a $R/tailscale/. /var/lib/tailscale/; sudo systemctl enable --now tailscaled
[ -f $R/crypttab ] && sudo cp -a $R/crypttab /etc/crypttab
```
Restoring Tailscale state before first start keeps the same node and IP `100.88.215.101`.

## 3. Custom /etc files

`$S/etc/` is a copy of every `/etc` file `nova` could read; ownership is in `$S/etc-owners.txt` (`user:group mode path`). Don't copy the whole tree over a fresh install. Copy back these custom files (diff the package-owned ones first):

- Boot/kernel: `default/limine` (kernel cmdline, `consoleblank=300`), `mkinitcpio.conf.d/10-chwd.conf`, `modprobe.d/iwlwifi-server.conf`, `modprobe.d/nvidia-pm.conf`, `modules-load.d/{acer-wmi-battery,bbr}.conf`, `profile.d/nvidia-rtd3-workaround.sh`. Then `sudo limine-update` (or the CachyOS equivalent) and `sudo mkinitcpio -P`.
- Network/perf: `sysctl.d/{90-net-bbr,99-ipforward}.conf`, `tmpfiles.d/{acer-wmi-battery,thp-madvise}.conf`, `udev/rules.d/{61-nvme-none,99-jellyfin-intel-gpu,99-power-profile}.rules`, `NetworkManager/conf.d/wifi-powersave.conf`, `systemd/logind.conf.d/server-lid.conf`.
- Services: `docker/daemon.json`, `samba/smb.conf`, `ssh/sshd_config`, `ufw/` (`user.rules`, `user6.rules`, `after*.rules`, `ufw.conf`, `default/ufw`).
- Root units: `systemd/system/{cpu-power,panel-idle,power-profile-boot,gamestream}.service`. Their sources and notes are in `~/Automation/cpu-power/`, `panel-idle/`, `sunshine/` and `HOST.md`.
- `hosts`, `locale.conf`, `vconsole.conf`, `timezone`/`localtime` (Asia/Kolkata).

Then: `sudo systemctl daemon-reload`, `sudo ufw enable`, `sudo udevadm control --reload`, `sudo sysctl --system`. Enable system units from `$S/enabled-system-units.txt` (docker, sshd, smb, tailscaled, ufw, cpu-power, panel-idle, power-profile-boot, ...). Keep `thermald` **disabled** (`cpu-power/NOTES.md`).

Capabilities from `$S/file-capabilities.txt`, notably `sudo setcap cap_sys_admin+p /usr/bin/sunshine`.

## 4. Home directory

```
rsync -a $B/Automation_backup/ ~/Automation/
rsync -a $B/Vaultwarden_backup/data/ ~/Automation/vaultwarden/data/
rsync -a $B/Immich_backup/ ~/Immich/
rsync -a $B/Jellyfin_backup/ ~/Jellyfin/
H=$B/home-secrets_backup
cp -a $H/.env ~/.env
rsync -a $H/ssh/ ~/.ssh/;  chmod 700 ~/.ssh
rsync -a $H/oci/ ~/.oci/
rsync -a $H/systemd-user/ ~/.config/systemd/user/
rsync -a $H/kdeconnect/ ~/.config/kdeconnect/
rsync -a $H/mcp-email-server-container/ ~/.config/mcp-email-server-container/
rsync -a $H/sunshine/ ~/.config/sunshine/
rsync -a $H/fish/ ~/.config/fish/
rsync -a $H/local-bin/ ~/.local/bin/
mkdir -p ~/.docker; cp -a $H/docker/config.json ~/.docker/
rsync -a $H/DockerProjects/ ~/DockerProjects/
rsync -a $H/dopbase/ ~/.dopbase/
rsync -a $H/hermes/ ~/.hermes/
rsync -a $H/agents/novacode/ ~/.novacode/;  rsync -a $H/agents/claude/ ~/.claude/
rsync -a $H/home-files/ ~/          # dopbase-root.json, .secrets, .claude.json, gh/gcloud/codex logins, ~ scripts
rsync -a $H/Projects/ ~/Projects/   # source + .git; reinstall deps (npm/pnpm/uv) per project
```

- MySQL (after the `mysql` stack is up): `gunzip -c $H/mysql/all-databases.sql.gz | docker exec -i mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot'`.
- OpenSEO volumes (before its first `compose up`): for each `$H/openseo/<vol>.tar.gz`: `docker volume create <vol>` then `docker run --rm -v <vol>:/v -v $H/openseo:/in:ro alpine tar -xzf /in/<vol>.tar.gz -C /v`.
- Game streaming: `sudo bash ~/Automation/sunshine/install.sh` (packages, unit, polkit rule, capability).

- The DB snapshots (arr, OmniRoute, Authelia, lldap, Beszel, Vaultwarden, Dopbase, Hermes, novacode memory) are already at their live paths inside those copies, as single consistent files.
- Hermes: clone `hermes-agent` into `~/.hermes/hermes-agent`, `git checkout $(cat ~/.hermes/hermes-agent.HEAD)`, `git apply ~/.hermes/hermes-agent-local.patch`, then reinstall its node/python deps (`backup/NOTES.md`).
- Reinstall tools that `~/.local/bin` only links to (uv tools, fnm/node, bun, codex...) and the novacode/Claude packages from their lock files.
- Container-owned paths: `$S/non-nova-owners.txt` lists every path under `~/Automation`, `~/Immich`, `~/Jellyfin` not owned by `nova` (e.g. NPM `data/`, Beszel `beszel_data/`). Restore each with `sudo chown <user:group> <path>` (and `chmod` the listed mode) before starting the stack.

## 5. Start services

1. `loginctl enable-linger nova`, `systemctl --user daemon-reload`.
2. Docker stacks: `docker compose up -d` in each of `~/Automation/{nginx-proxy-manager,authelia,vaultwarden,arr,qbittorrent,gotify,dashboard,omniroute,9router,opencloud,mysql,redis}` and `~/Immich`, `~/Jellyfin`. Start NPM first (others join its network). Immich and OpenCloud refuse to start unless `/mnt/storage` is really mounted.
3. User units: enable everything in `$S/enabled-user-units.txt` (`systemctl --user enable --now <unit>`), including `backup-automation.timer`, `dopbase.service`, the `hermes-*` units.
4. NPM certificates were not backed up, and until `live/npm-1` exists nginx refuses to load, so every host is down. `post-restore.sh` reissues cert 1 in place when it is missing; by hand, no admin login needed (the Cloudflare credential is in NPM's DB; done this way 2026-11-29):
   ```
   cd ~/Automation/nginx-proxy-manager
   docker run --rm --user 0:0 -v $PWD/data:/data keinos/sqlite3 sqlite3 /data/database.sqlite \
     "select json_extract(meta,'\$.dns_provider_credentials') from certificate where id=1" |
     docker exec -i nginx-proxy-manager sh -c 'mkdir -p /etc/letsencrypt/credentials && umask 077 && cat > /etc/letsencrypt/credentials/credentials-1'
   docker exec nginx-proxy-manager certbot certonly --config /etc/letsencrypt.ini --work-dir /tmp/letsencrypt-lib \
     --logs-dir /tmp/letsencrypt-log --cert-name npm-1 --agree-tos --authenticator dns-cloudflare \
     --domains '*.novarch.site,novarch.site' --dns-cloudflare-credentials /etc/letsencrypt/credentials/credentials-1 \
     --dns-cloudflare-propagation-seconds 30
   docker exec nginx-proxy-manager nginx -s reload
   ```
5. `~/.local/bin` links into uv tools: `uv tool install oci-cli` (home-ip-watchdog fails without `oci`), plus any other `find ~/.local/bin -xtype l`.
6. MySQL: import the dump (section 4) once the `mysql` container is healthy. `post-restore.sh` does this once, when only the compose/init databases exist.

## 6. Reinstall the root backup job

```
sudo install -m 755 -o root -g root ~/Automation/backup/backup-root.sh /usr/local/sbin/backup-root.sh
sudo cp ~/Automation/backup/backup-root.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now backup-root.timer
```

## 7. Check

- `docker ps` shows every stack up; `systemctl --user --failed` is empty.
- `https://home.novarch.site` (Authelia login works with the old password/passkey), `vault.`, `jellyfin.`, `immich.`, `dopbase.` (`/api/v1/health`).
- `tailscale status` shows `novahome` at `100.88.215.101`.
- Moonlight connects without re-pairing; Beszel shows its systems without re-adding agents.
