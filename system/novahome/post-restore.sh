#!/usr/bin/env bash
# Second stage of the novahome setup: run as nova after the first stage
# (system/setup.sh novahome) rebooted, Tailscale is up and the /mnt/storage restore
# is done (system/SETUP.md, steps 1-2). Safe to rerun: every step is idempotent.
# Brings back the services: the repo's ~/Automation config, root units, Samba,
# user timers, Docker stacks and tailscale serve.
set -eu
cd ~/.dotfiles
HERE=system/novahome
A=~/Automation

# The restore brings the secrets (.env files, keys, sessions) and app data; without it
# the stacks start empty and the jobs fail.
[ -d "$A/vaultwarden/data" ] || { echo "restore /mnt/storage first (system/SETUP.md, step 2)" >&2; exit 1; }

# Media library (Jellyfin, arr, qBittorrent, Samba, telegram-file-bot) lives on the USB
# SSD; every stack keeps the /home/nova/Homeshare path, so ~/Homeshare is a link to it.
if [ -L ~/Homeshare ] || [ ! -e ~/Homeshare ]; then
	ln -sfn /mnt/storage/Homeshare ~/Homeshare
else
	echo "$HOME/Homeshare is a real folder: move its contents to /mnt/storage/Homeshare first" >&2
	exit 1
fi

# Hand-written config from the repo (system/novahome/home mirrors ~). It wins over the
# backup copy for the files it holds; nothing else in ~ is touched.
rsync -a "$HERE/home/" ~/

# The restore ran as nova, so container-owned paths (NPM data/, Beszel, Gotify, ...)
# came back owned by nova. The backup lists their real owners: "user:group mode path".
sudo bash -c 'while read -r own mode path; do
	[ -e "$path" ] || [ -L "$path" ] || continue
	chown -h "$own" "$path"
	[ -L "$path" ] || chmod "$mode" "$path"
done' </mnt/storage/home-secrets_backup/system/non-nova-owners.txt

# open-seo: upstream clone at the commit novahome ran, plus the repo's compose.npm.yaml.
[ -d "$A/open-seo/.git" ] || {
	git -C "$A/open-seo" init -q
	git -C "$A/open-seo" remote add origin https://github.com/every-app/open-seo
}
git -C "$A/open-seo" fetch -q origin 6f68494e92a695db17f4b22da25e84b9bf1e582c
git -C "$A/open-seo" checkout -q -f FETCH_HEAD

# Root services. A root unit only ever runs a root-owned copy, never a nova-writable
# file in ~/Automation.
sudo bash "$A/cpu-power/install.sh"   # replaces thermald, lifts the 20 W cap
sudo bash "$A/panel-idle/install.sh"  # panel backlight off after 5 idle minutes
sudo bash "$A/sunshine/install.sh"    # game streaming: packages, gamestream unit, polkit rule, capability
sudo install -m 755 -o root -g root "$A/backup/backup-root.sh" /usr/local/sbin/backup-root.sh
sudo install -m 644 "$A/backup/backup-root.service" "$A/backup/backup-root.timer" /etc/systemd/system/
sudo install -m 644 "$A/samba/smb.conf" /etc/samba/smb.conf
testparm -s /etc/samba/smb.conf >/dev/null
sudo systemctl daemon-reload
sudo systemctl enable --now backup-root.timer smb.service nmb.service

# adb identity the TV already trusts (the keys come back with the restore).
mkdir -p ~/.android
ln -sf "$A/tv-watch/adbkey" ~/.android/adbkey
ln -sf "$A/tv-watch/adbkey.pub" ~/.android/adbkey.pub

# Python env for the Telegram bot (backups skip .venv).
(cd "$A/telegram-file-bot" && uv sync)

# User units: link the ones that live in ~/Automation (the Hermes, tmux and
# telegram-file-bot units are real files from the restore), then enable them.
mkdir -p ~/.config/systemd/user
for d in backup docker-auto-update dopbase home-ip-watchdog lms-routing-watch mail-watch \
	network-watch telegram-file-bot tv-watch weekly-cleanup; do
	for u in "$A/$d"/*.service "$A/$d"/*.timer "$A/$d"/*.path; do
		[ -e "$u" ] || continue
		case ${u##*/} in backup-root.* | telegram-file-bot.service) continue ;; esac
		ln -sf "$u" ~/.config/systemd/user/
	done
done
systemctl --user daemon-reload
# The restored unit folder also holds the old desktop/audio units (DMS bar, ydotool,
# speaker volume); their packages are gone on a headless install.
systemctl --user disable dms.service ydotool.service speaker-volume-zero.service \
	wireplumber.service 2>/dev/null || true
find ~/.config/systemd/user -xtype l -delete
systemctl --user daemon-reload
systemctl --user enable --now backup-automation.timer device-watch.timer \
	docker-auto-update.timer home-ip-watchdog.timer kdeconnect-refresh.timer \
	lms-routing-watch.timer mail-watch.timer media-scan.timer media-torrent-import.timer \
	media-torrent-import.path weekly-cleanup.timer dopbase.service \
	telegram-file-bot.service tmux.service tv-watch.service tv-mpris.service \
	kdeconnect.service hermes-gateway.service hermes-relay.service hermes-dashboard.service

# Docker stacks. nginx-proxy-manager's network first: other stacks join it.
for d in nginx-proxy-manager authelia 9router arr cloudflared dashboard gotify mysql \
	omniroute opencloud qbittorrent redis vaultwarden; do
	(cd "$A/$d" && docker compose up -d)
done
# OpenSEO's DB and generated secrets live in named volumes; the backup holds one tar
# per volume. Labels let compose adopt them (and the nightly backup find them).
for t in /mnt/storage/home-secrets_backup/openseo/*.tar.gz; do
	[ -e "$t" ] || continue
	v=$(basename "$t" .tar.gz)
	docker volume inspect "$v" >/dev/null 2>&1 && continue
	docker volume create --label com.docker.compose.project=openseo-standalone \
		--label com.docker.compose.volume="${v#openseo-standalone_}" "$v" >/dev/null
	docker run --rm -v "$v":/v -v "${t%/*}":/in:ro alpine tar -xzf "/in/${t##*/}" -C /v
done
docker compose -p openseo-standalone -f "$A/open-seo/deploy/standalone/compose.yaml" \
	-f "$A/open-seo/compose.npm.yaml" up -d
(cd ~/Immich && docker compose up -d)
# Jellyfin: Intel render node and render/video GIDs change per boot/install.
(cd ~/Jellyfin && ./set-intel-render.sh && docker compose up -d)

# Hermes units bind loopback only; tailscale serve adds TLS on the tailnet name.
for p in 8642 8767 9119; do sudo tailscale serve --bg --https=$p http://127.0.0.1:$p; done

echo "Done. Left by hand: NPM certificates, MySQL dump, Hermes checkout (system/SETUP.md)."