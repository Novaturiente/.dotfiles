# Jellyfin

Moved out of `~/Automation/CLAUDE.md` on 2026-08-27.

- **SSO (2026-11-25):** LDAP Authentication plugin against lldap (`lldap:3890`; Jellyfin joined `nginx-proxy-manager_default` for it). User `nova` logs in with the SSO password; `bro` is local; hidden local admin `local-admin` is the fallback (password in `~/Automation/authelia/secrets/jellyfin_fallback_admin`). Detail: `~/Automation/authelia/NOTES.md`.
- Recreating the container failed once with `no such custom device "/dev/dri/renderD129"`: the render node number had changed since boot. Fix: `./set-intel-render.sh && docker compose up -d`.

- **`~/Jellyfin/`** — Jellyfin media server, host port `8096` (plus `7359/udp` autodiscovery), runs as uid/gid 1000. Library is the `~/Homeshare` bind-mount at `/media`; `~/Homeshare` is a symlink to `/mnt/storage/Homeshare` (USB SSD, moved 2026-11-29; every stack and Samba keeps the `/home/nova/Homeshare` path, Docker resolves the symlink at container start); state in `./config`, regenerable `./cache`. Hardware transcoding uses **only** the Intel iGPU: `set-intel-render.sh` resolves the render node by PCI address (`0000:00:02.0`) into `INTEL_RENDER` in `.env` and maps it to the *same* path inside the container, because libva looks the basename up in `/sys/class/drm/` — renaming it makes libva read the NVIDIA card's sysfs entry and fail with "Cannot open a VA display from DRM device". Render-node numbers are assigned in boot probe order, so re-run that script if they swap. `99-jellyfin-intel-gpu.rules` pins the node via udev. The media pipeline in `telegram-file-bot/` writes into this library and calls Jellyfin's refresh API.

## One Resume Per Series plugin (custom)

- Source in `one-resume-plugin/`, installed at `config/plugins/One Resume Per Series_1.0.0.0/` (plugins live in `config/plugins`, not `config/data/plugins`). Added 2026-11-13.
- On every `PlaybackStart` of an episode it sets `PlaybackPositionTicks = 0` on the user's other unfinished episodes of that series, so Continue Watching shows one entry per series (Netflix style). This permanently drops those older resume points; watched/played flags are untouched.
- It must save through `ILibraryManager.GetItemById(...)` (the cached item): `SaveUserData` refreshes only the object passed in, so saving a query copy updates the DB but the API keeps serving the stale position.
- Built against the server's own DLLs, no local dotnet: `docker cp jellyfin:/jellyfin/. ~/Data/jf-ref/all`, then in `one-resume-plugin/`: `docker run --rm -u 1000:1000 -e HOME=/tmp -v "$PWD":/src -v ~/Data/jf-ref/all:/ref:ro -w /src mcr.microsoft.com/dotnet/sdk:10.0 dotnet build -c Release -p:REF=/ref -o /src/out`, copy `out/OneResumePerSeries.dll` + `meta.json` into the plugin dir, `docker restart jellyfin`. Rebuild after a Jellyfin ABI bump (`targetAbi` in `meta.json`, currently 12.4.0.0) if the plugin stops loading.
- End-to-end test: `python3 ~/Data/jf-ref/test.py` (creates and deletes a temporary `plugintest` user). Log lines: `OneResumePerSeries.ResumeTrimmer: Cleared resume point of ...`.

## Theme

- The ElegantFin theme is applied server-side via `config/config/branding.xml`, whose `<CustomCss>` element holds a single `@import` of `ElegantFin-jellyfin-theme-build-latest-minified.css` from jsDelivr. That file is the same setting as Dashboard → General → Branding → Custom CSS, so saving that page in the web UI rewrites it. It applies to every client that renders server branding CSS, and it needs outbound access to `cdn.jsdelivr.net` at page load. Remove the theme by emptying the element (or the box) and restarting the container.
