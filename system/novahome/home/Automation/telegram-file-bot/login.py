"""One-time interactive login. Run this once to create the session file."""
import os
from pathlib import Path

from dotenv import load_dotenv
from telethon.sync import TelegramClient

HERE = Path(__file__).parent
load_dotenv(HERE / ".env")

from proxy_config import describe as describe_proxy, telethon_proxy_kwargs

API_ID = int(os.environ["TELEGRAM_API_ID"])
API_HASH = os.environ["TELEGRAM_API_HASH"]
SESSION_PATH = str(HERE / os.environ.get("TELEGRAM_SESSION_NAME", "telegram-file-bot"))

print(f"Proxy: {describe_proxy()}")
with TelegramClient(SESSION_PATH, API_ID, API_HASH, **telethon_proxy_kwargs()) as client:
    me = client.get_me()
    print(f"Logged in as @{me.username} (id={me.id}).")
    print(f"Session file: {SESSION_PATH}.session")
    print("You can now start the downloader service.")
