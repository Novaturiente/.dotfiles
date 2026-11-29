#!/bin/sh
# Runs INSIDE the qBittorrent container when a torrent finishes. It just pokes
# the shared trigger file so the host's media-torrent-import.path unit fires an
# immediate sync (otherwise the 3-minute timer would pick it up anyway). The
# host-side torrent-sync.py polls the qBittorrent API directly, so no arguments
# are needed here.
touch /config/scan-queue.txt
