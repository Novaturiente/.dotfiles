#!/bin/sh
# First-boot setup entry point. Run as nova (not root), from a clone at ~/.dotfiles:
#   system/setup.sh novarch           laptop (system/novarch/setup.sh)
#   system/setup.sh novahome          home server, stage 1 (system/novahome/setup.sh)
#   system/setup.sh novahome --post   home server, stage 2 after the /mnt/storage
#                                     restore (system/novahome/post-restore.sh)
# With no machine name it uses this machine's hostname. Steps: system/SETUP.md.
cd ~/.dotfiles/system || exit 1
host=${1:-$(cat /etc/hostname)}
case "$host ${2:-}" in
"novarch ") exec ./novarch/setup.sh ;;
"novahome ") exec ./novahome/setup.sh ;;
"novahome --post") exec ./novahome/post-restore.sh ;;
*)
	echo "usage: $0 [novarch | novahome [--post]]" >&2
	exit 2
	;;
esac
