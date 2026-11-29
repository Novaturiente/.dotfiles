#!/bin/sh
# Radarr Connect > Custom Script, "On Movie Added".
# OmniArr adds every movie under one root folder (Movies/English). This moves a new
# movie to the root folder named after its TMDb original language (Movies/Tamil, ...),
# so Jellyfin files it in the matching per-language library. No such folder: left as is.
# Manual run: radarr_eventtype=MovieAdded radarr_movie_id=<id> sh language-folder.sh
[ "$radarr_eventtype" = "MovieAdded" ] || exit 0

MOVIES=/home/nova/Homeshare/Media/Movies
API=http://localhost:7878/api/v3
KEY=$(sed -n 's:.*<ApiKey>\(.*\)</ApiKey>.*:\1:p' /config/config.xml)

movie=$(curl -sf -H "X-Api-Key: $KEY" "$API/movie/$radarr_movie_id" | tr -d '\n') || exit 1
lang=$(echo "$movie" | sed -n 's/.*"originalLanguage": *{[^}]*"name": *"\([^"]*\)".*/\1/p')
root=$(echo "$movie" | sed -n 's/.*"rootFolderPath": *"\([^"]*\)".*/\1/p')
target="$MOVIES/$lang"

if [ -z "$lang" ] || [ ! -d "$target" ] || [ "${root%/}" = "$target" ]; then
    echo "language-folder: movie $radarr_movie_id ($lang) stays in $root"
    exit 0
fi
curl -sf -o /dev/null -X PUT -H "X-Api-Key: $KEY" -H "Content-Type: application/json" \
    -d "{\"movieIds\":[$radarr_movie_id],\"rootFolderPath\":\"$target\",\"moveFiles\":true}" \
    "$API/movie/editor" || exit 1
echo "language-folder: moved movie $radarr_movie_id ($lang) from $root to $target"
