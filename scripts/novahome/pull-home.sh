#!/bin/sh
# Copy novahome's hand-written config (~/Automation, ~/Immich, ~/Jellyfin, ~/game-mode.sh)
# into system/novahome/home/, so a reinstall can put it back (system/setup.sh novahome --post).
# Rerun after changing anything there. system/novahome/home.filter decides what comes in:
# this repo is public, so secrets and app state stay out. Check `git diff` before committing.
set -e
cd "$(dirname "$0")/../.."
rsync -am --delete --filter="merge system/novahome/home.filter" \
	novahome:/home/nova/ system/novahome/home/
git status --short system/novahome/home/
