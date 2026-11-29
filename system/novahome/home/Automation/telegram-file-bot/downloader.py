import asyncio
import logging
import os
import re
import time
from datetime import datetime
from pathlib import Path

from dotenv import load_dotenv
from telethon import TelegramClient, events
from telethon.tl.types import (
    DocumentAttributeAnimated,
    DocumentAttributeAudio,
    DocumentAttributeFilename,
    DocumentAttributeVideo,
)

from metadata import process_path
from proxy_config import describe as describe_proxy, telethon_proxy_kwargs

HERE = Path(__file__).parent
load_dotenv(HERE / ".env")

API_ID = int(os.environ["TELEGRAM_API_ID"])
API_HASH = os.environ["TELEGRAM_API_HASH"]
SESSION_PATH = str(HERE / os.environ.get("TELEGRAM_SESSION_NAME", "telegram-file-bot"))
DOWNLOAD_DIR = Path(os.environ.get("DOWNLOAD_DIR", "~/Homeshare/Telegram")).expanduser()


def _parse_source(raw: str):
    raw = raw.strip()
    if raw in ("me", "") or raw.startswith("@"):
        return raw or "me"
    try:
        return int(raw)
    except ValueError:
        return raw


SOURCE_CHAT = _parse_source(os.environ.get("SOURCE_CHAT", "me"))
PROGRESS_EVERY = float(os.environ.get("PROGRESS_LOG_INTERVAL_SEC", "5"))

ALLOWED_SENDER_IDS = {
    int(uid.strip())
    for uid in os.environ.get("ALLOWED_SENDER_IDS", "").split(",")
    if uid.strip()
}

METADATA_HOOK_ENABLED = bool(
    os.environ.get("OMDB_API_KEY") or os.environ.get("TMDB_API_KEY")
)

_BG_TASKS: set[asyncio.Task] = set()
ACTIVE_DOWNLOADS: dict[int, asyncio.Task] = {}


def _spawn(coro) -> None:
    task = asyncio.create_task(coro)
    _BG_TASKS.add(task)
    task.add_done_callback(_BG_TASKS.discard)

logging.basicConfig(
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    level=logging.INFO,
)
logging.getLogger("telethon").setLevel(logging.WARNING)
log = logging.getLogger("telegram-file-bot")


def _send_gotify_sync(title: str, message: str, priority: int) -> None:
    import urllib.request
    import json
    import os
    url = os.environ.get("GOTIFY_URL", "http://127.0.0.1:8088")
    token = os.environ.get("GOTIFY_APP_TOKEN")
    if not token:
        return
    try:
        endpoint = f"{url.rstrip('/')}/message?token={token}"
        data = json.dumps({
            "title": title,
            "message": message,
            "priority": priority
        }).encode("utf-8")
        req = urllib.request.Request(endpoint, data=data, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=3) as r:
            r.read()
    except Exception as e:
        log.warning("Gotify notify failed: %s", e)


async def send_gotify(title: str, message: str, priority: int = 5) -> None:
    try:
        await asyncio.to_thread(_send_gotify_sync, title, message, priority)
    except Exception:
        pass


_safe_re = re.compile(r"[^A-Za-z0-9._-]+")


def safe_filename(name: str) -> str:
    name = _safe_re.sub("_", name).strip("_")
    return name or "file"


def unique_path(directory: Path, filename: str) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    candidate = directory / filename
    if not candidate.exists():
        return candidate
    stem, suffix = candidate.stem, candidate.suffix
    i = 1
    while True:
        candidate = directory / f"{stem}_{i}{suffix}"
        if not candidate.exists():
            return candidate
        i += 1


VIDEO_EXTS = {
    ".mkv", ".mp4", ".avi", ".mov", ".webm", ".wmv", ".flv", ".m4v",
    ".mpg", ".mpeg", ".ts", ".m2ts", ".mts", ".3gp", ".vob", ".ogv",
}
AUDIO_EXTS = {
    ".mp3", ".flac", ".wav", ".ogg", ".oga", ".m4a", ".aac", ".wma",
    ".opus", ".alac", ".aiff", ".ape",
}
IMAGE_EXTS = {
    ".jpg", ".jpeg", ".png", ".bmp", ".webp", ".heic", ".heif",
    ".tiff", ".tif", ".svg",
}


def _subdir_for_file(filename: str, mime_type: str | None) -> str | None:
    """Pick subdir from the real filename extension; fall back to MIME."""
    ext = Path(filename).suffix.lower() if filename else ""
    if ext in VIDEO_EXTS:
        return "Videos"
    if ext in AUDIO_EXTS:
        return "Audio"
    if ext in IMAGE_EXTS:
        return "Photos"

    mime = (mime_type or "").lower()
    if mime.startswith("video/"):
        return "Videos"
    if mime.startswith("audio/"):
        return "Audio"
    if mime.startswith("image/"):
        return "Photos"
    return None


def classify(message) -> tuple[str, str]:
    """Return (subdir, fallback_filename) for the message's media."""
    msg_id = message.id

    if message.photo:
        return "Photos", f"photo_{msg_id}.jpg"
    if message.voice:
        return "Voice", f"voice_{msg_id}.ogg"
    if message.video_note:
        return "VideoNotes", f"videonote_{msg_id}.mp4"
    if message.gif:
        return "Animations", f"animation_{msg_id}.mp4"
    if message.video:
        return "Videos", f"video_{msg_id}.mp4"
    if message.audio:
        return "Audio", f"audio_{msg_id}.mp3"

    if message.document:
        # 1) Trust the actual filename extension first ("send as file" case).
        raw_name = media_filename(message, "")
        mime = getattr(message.document, "mime_type", None) or getattr(
            message.file, "mime_type", None
        )
        by_content = _subdir_for_file(raw_name, mime)
        if by_content == "Videos":
            return "Videos", f"video_{msg_id}.mp4"
        if by_content == "Audio":
            return "Audio", f"audio_{msg_id}.mp3"
        if by_content == "Photos":
            return "Photos", f"photo_{msg_id}.jpg"

        # 2) Then Telegram's own document attributes.
        for attr in message.document.attributes:
            if isinstance(attr, DocumentAttributeVideo):
                return "Videos", f"video_{msg_id}.mp4"
            if isinstance(attr, DocumentAttributeAudio):
                return "Audio", f"audio_{msg_id}.mp3"
            if isinstance(attr, DocumentAttributeAnimated):
                return "Animations", f"animation_{msg_id}.mp4"
        return "Documents", f"document_{msg_id}"

    return "Other", f"file_{msg_id}"


def media_filename(message, fallback: str) -> str:
    if message.document:
        for attr in message.document.attributes:
            if isinstance(attr, DocumentAttributeFilename) and attr.file_name:
                return attr.file_name
    if getattr(message.file, "name", None):
        return message.file.name
    return fallback


async def process_message(client: TelegramClient, message) -> None:
    if not message.media:
        return

    sender_id = message.sender_id
    if ALLOWED_SENDER_IDS and sender_id not in ALLOWED_SENDER_IDS:
        log.warning("Skipping message %s from unauthorized sender %s", message.id, sender_id)
        return

    subdir, fallback = classify(message)
    raw_name = media_filename(message, fallback)
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    filename = f"{timestamp}_{safe_filename(raw_name)}"
    target = unique_path(DOWNLOAD_DIR / subdir, filename)

    # Register active download task for interactive cancel/stop support
    ACTIVE_DOWNLOADS[message.id] = asyncio.current_task()

    try:
        total = getattr(message.file, "size", None) or 0
        total_mib = total / (1024 * 1024) if total else 0
        log.info("Downloading msg=%s -> %s (%.1f MiB)", message.id, target, total_mib)
        await send_gotify(
            "Download Started",
            f"File: {raw_name}\nSize: {total_mib:.1f} MiB\nSaving to: {subdir}",
            priority=4
        )

        last_log = [time.monotonic()]

        def progress(received: int, total_bytes: int) -> None:
            now = time.monotonic()
            if now - last_log[0] >= PROGRESS_EVERY and total_bytes:
                pct = received * 100 / total_bytes
                log.info(
                    "  ... %s %.1f%% (%.1f / %.1f MiB)",
                    target.name,
                    pct,
                    received / (1024 * 1024),
                    total_bytes / (1024 * 1024),
                )
                last_log[0] = now

        try:
            await message.download_media(file=str(target), progress_callback=progress)
        except asyncio.CancelledError:
            log.info("Download cancelled for msg=%s: %s", message.id, raw_name)
            if target.exists():
                try:
                    target.unlink()
                except Exception:
                    pass
            await send_gotify(
                "Download Cancelled",
                f"File: {raw_name}\nStatus: Stopped by user",
                priority=5
            )
            try:
                await client.send_message(message.chat_id, "❌ Download cancelled.", reply_to=message.id)
            except Exception:
                pass
            raise
        except Exception as exc:
            log.exception("Download failed for msg=%s: %s", message.id, exc)
            await send_gotify(
                "Download Failed",
                f"File: {raw_name}\nError: {exc}",
                priority=7
            )
            try:
                await client.send_message(message.chat_id, f"Download failed: {exc}", reply_to=message.id)
            except Exception:
                pass
            return

        size = target.stat().st_size
        log.info("Saved %s (%.1f MiB)", target, size / (1024 * 1024))
        await send_gotify(
            "Download Finished",
            f"File: {raw_name}\nSize: {size / (1024*1024):.1f} MiB\nSaved to: {subdir}",
            priority=5
        )

        if subdir == "Videos" and METADATA_HOOK_ENABLED:
            _spawn(_run_metadata_hook(target))

        if SOURCE_CHAT == "me":
            try:
                await client.send_message(
                    message.chat_id,
                    f"✅ Saved to {target.relative_to(DOWNLOAD_DIR.parent)} ({size / (1024*1024):.1f} MiB)",
                    reply_to=message.id,
                )
            except Exception:
                pass
    finally:
        ACTIVE_DOWNLOADS.pop(message.id, None)


async def _run_metadata_hook(path: Path) -> None:
    log.info("Metadata hook: running for %s", path.name)
    try:
        filed = await asyncio.to_thread(process_path, path)
        if filed:
            import jellyfin
            await asyncio.to_thread(jellyfin.refresh)
    except Exception:
        log.exception("Metadata hook failed for %s", path)


async def main() -> None:
    DOWNLOAD_DIR.mkdir(parents=True, exist_ok=True)
    log.info("Download dir: %s", DOWNLOAD_DIR)
    log.info("Source chat:  %s", SOURCE_CHAT)
    log.info("Allowed senders: %s", ALLOWED_SENDER_IDS or "ANY")
    log.info("Metadata hook: %s", "ON" if METADATA_HOOK_ENABLED else "OFF")
    log.info("Proxy:         %s", describe_proxy())

    client = TelegramClient(SESSION_PATH, API_ID, API_HASH, **telethon_proxy_kwargs())
    await client.start()
    me = await client.get_me()
    log.info("Logged in as @%s (id=%s)", me.username, me.id)

    @client.on(events.NewMessage(chats=SOURCE_CHAT))
    async def _on_message(event):
        await process_message(client, event.message)

    @client.on(events.NewMessage(chats=SOURCE_CHAT))
    async def _on_cancel(event):
        if not event.message.text:
            return
        text = event.message.text.strip().lower()
        if text in ("/cancel", "/stop", "cancel", "stop") and event.message.reply_to_msg_id:
            reply_id = event.message.reply_to_msg_id
            if reply_id in ACTIVE_DOWNLOADS:
                task = ACTIVE_DOWNLOADS[reply_id]
                task.cancel()
                await event.respond("Attempting to cancel download...", reply_to=reply_id)
            else:
                await event.respond("No active download found for that message.", reply_to=event.message.id)

    log.info("Listening for new files...")
    await client.run_until_disconnected()


if __name__ == "__main__":
    asyncio.run(main())
