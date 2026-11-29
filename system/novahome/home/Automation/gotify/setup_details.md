# Gotify Notification Server Setup

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Compose stack, self-hosted push notification server on `:8088`, data in `gotify/data/`. Receives local alerts (Docker updater, network watch) without depending on external services or the ISP's Telegram block. Setup notes: `gotify/setup_details.md`.


This directory contains the self-hosted **Gotify** notification server, configured for local network and private Tailscale VPN access only.

## Container Configuration

- **Stack Location**: `/home/nova/Automation/gotify/`
- **Data Directory**: `/home/nova/Automation/gotify/data/` (stores database, uploaded images, plugins)
- **Network Mode**: `host` (Bypasses Docker bridge to work around UFW forward and Tailscale ACL limits)
- **Port Mapping**: Port `8088` bound directly on the host interface
- **Container Name**: `gotify`
- **Docker Image**: `gotify/server:latest`

## Access & Credentials

- **Web UI & API Endpoint**:
  - **Local Network (Wi-Fi)**: `http://192.168.220.100:8088`
  - **Tailscale Mesh VPN**: `http://100.88.215.101:8088`
  - **Local Host**: `http://localhost:8088`
- **Initial Credentials**:
  - **Username**: `admin`
  - **Password**: `admin`
  - *Recommendation*: Change the default admin password immediately upon first login via the Web UI (User Settings).

## Android App Setup

To receive real-time push notifications on your Android device:
1. Download and install the **Gotify** app from **F-Droid** or **Google Play**.
2. Open the app and enter your server URL:
   - Use `http://100.88.215.101:8088` if you want to receive notifications anywhere via **Tailscale VPN** (highly recommended).
   - Use `http://192.168.220.100:8088` if you only want notifications when connected to your home Wi-Fi.
3. Log in with your admin credentials.
4. Your phone is now registered as a client, and you'll receive instant, lightweight push notifications!

## Backups & Adjustments

Since all Gotify data is bind-mounted locally, backups are extremely simple:
- **Backup**: Zip/copy the `data/` folder:
  ```bash
  sudo tar -czvf gotify-data-backup.tar.gz /home/nova/Automation/gotify/data
  ```
- **Stop Service**:
  ```bash
  docker compose down
  ```
- **Start Service**:
  ```bash
  docker compose up -d
  ```
