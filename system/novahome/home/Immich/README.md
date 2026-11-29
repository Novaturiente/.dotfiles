# Immich — gaming-optimized setup

A self-contained Immich install tuned for **low idle footprint** on a gaming PC
(Intel i5-1240P, Intel Iris Xe iGPU, NVIDIA RTX 2050, 16 GB RAM).

## Design choices

| Concern | Choice | Why |
|---|---|---|
| Video transcoding | **Intel Quick Sync** (iGPU) | The iGPU is always on for your display, so it's nearly free. The RTX 2050 stays **asleep** for games. |
| Machine learning (smart search, faces) | **OpenVINO** (Intel iGPU) | Same reasoning — no dGPU wake-ups, no VRAM stolen from games. |
| Idle RAM | ML model auto-unloads after 5 min (`MACHINE_LEARNING_MODEL_TTL=300`) | Frees memory when nothing is being processed. |
| CPU/RAM ceilings | Hard `cpus`/`memory` limits + low `cpu_shares` | Immich can never starve your games; under CPU contention it yields to the game first. These are **maximums**, not reservations — idle usage is much lower. |

Default ceilings (edit in `docker-compose.yml` if you want): server 4 CPU / 3 GB,
ML 4 CPU / 4 GB, Postgres 2 CPU / 2 GB, Redis 1 CPU / 0.5 GB.

## Files

- `docker-compose.yml` — the stack (server, ML, Postgres, Redis/Valkey)
- `.env` — your settings (paths, version, **DB password**, timezone)
- `hwaccel.transcoding.yml` / `hwaccel.ml.yml` — official HW-accel backend definitions
- `immich.sh` — convenience wrapper (start/stop/update/hwcheck)

## First-time setup

1. **Set your timezone & password** in `.env`:
   - Uncomment `TZ=` and set it (e.g. `TZ=Asia/Kolkata`).
   - Change `DB_PASSWORD` to your own (letters + numbers only). Do this **before**
     the first start — changing it after the database is created needs extra steps.

2. **Start it:**
   ```bash
   ./immich.sh up
   # or:  docker compose up -d
   ```
   First start pulls images (a few GB) and initializes the database.

3. Open **http://localhost:2283** (or `http://<this-pc-ip>:2283` from your phone),
   create the admin account, and start uploading.

4. **Turn on hardware acceleration in the UI** (required — the compose only grants
   device access; Immich must be told to use it):
   - **Administration → Settings → Video Transcoding → Hardware Acceleration**
     → set **Acceleration API = Quick Sync**. For 12th-gen Intel also tick
     **"Use low-power mode"** (recommended for Alder Lake).
   - **Administration → Settings → Machine Learning** is on by default; the
     `-openvino` image already runs inference on the iGPU.

## Daily use / gaming

```bash
./immich.sh stop      # pause Immich, free its CPU/RAM before a heavy gaming session
./immich.sh start     # resume afterwards
./immich.sh status    # see live CPU/RAM usage per container
./immich.sh logs immich-server   # tail logs
```

Even left running, idle usage is small (Postgres + Redis + idle Node ≈ a few
hundred MB, ~0% CPU). `stop` is only needed if you want it completely out of the way.

> **Tip:** the heavy work is the *first* import (it scans every photo once). If
> you're about to game, either `stop` Immich or just let the caps throttle it —
> it'll finish later.

## Verify hardware acceleration is working

```bash
./immich.sh hwcheck
```

Or manually, after transcoding a video / running a search:
- **Transcode:** `intel_gpu_top` on the host should show **Video/VideoEnhance**
  engine activity while a video is being converted.
- **NVIDIA stays idle:** `nvidia-smi` should show no `immich` processes.

## Updating

Bump `IMMICH_VERSION` in `.env` to the new release (check the release notes for
breaking changes), then:
```bash
./immich.sh update      # pull + recreate + prune old images
```
Occasionally the upstream `docker-compose.yml` / `hwaccel.*.yml` change between
releases — compare with https://github.com/immich-app/immich/releases if a major
upgrade misbehaves.

## Troubleshooting

- **QSV fails / black thumbnails on transcode:** in the compose, change the
  server's `service: quicksync` to `service: vaapi` (same `/dev/dri` device, more
  forgiving driver), `docker compose up -d`, and set Acceleration API = VAAPI in
  the UI.
- **ML "permission denied" on /dev/dri:** confirm host GIDs still match —
  `getent group render video` (this setup assumes render=987, video=983). Update
  the `group_add` values in `docker-compose.yml` if they differ.
- **Want even lower idle RAM:** lower `MACHINE_LEARNING_MODEL_TTL` in `.env`
  (e.g. `120`) so models unload sooner after a job.

## Backups

Your data lives entirely in this folder:
- `./library` — your photos & videos (the important bit)
- `./postgres` — the database (metadata, faces, albums)

Stop the stack before copying `./postgres`, or use Immich's built-in DB backup.
