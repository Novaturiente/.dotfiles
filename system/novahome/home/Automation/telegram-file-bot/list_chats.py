"""Print all chats (channels, groups, users) so you can pick a SOURCE_CHAT ID.

Run after login.py has created the session:
    uv run python list_chats.py
"""
import os
from pathlib import Path

from dotenv import load_dotenv
from telethon.sync import TelegramClient

HERE = Path(__file__).parent
load_dotenv(HERE / ".env")

from proxy_config import telethon_proxy_kwargs

API_ID = int(os.environ["TELEGRAM_API_ID"])
API_HASH = os.environ["TELEGRAM_API_HASH"]
SESSION_PATH = str(HERE / os.environ.get("TELEGRAM_SESSION_NAME", "telegram-file-bot"))

with TelegramClient(SESSION_PATH, API_ID, API_HASH, **telethon_proxy_kwargs()) as client:
    print(f"{'ID':>15}  {'KIND':<10}  TITLE / USERNAME")
    print("-" * 70)
    for dialog in client.iter_dialogs():
        entity = dialog.entity
        kind = type(entity).__name__  # Channel, Chat, User
        title = dialog.name or "(no title)"
        username = f"@{entity.username}" if getattr(entity, "username", None) else ""
        print(f"{dialog.id:>15}  {kind:<10}  {title} {username}".rstrip())
