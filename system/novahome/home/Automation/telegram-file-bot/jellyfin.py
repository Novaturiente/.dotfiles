"""Best-effort Jellyfin library-refresh trigger.

After the pipeline files new media, ping Jellyfin's /Library/Refresh so it shows
up right away instead of waiting for the next scheduled scan (a reliable backstop
to real-time monitoring). No-op if no API key is configured, and never raises —
a failed refresh must not break an import.

The API key is read from JELLYFIN_API (or JELLYFIN_API_KEY) in either this
package's .env or ~/.env; URL defaults to http://127.0.0.1:8096.
"""
import logging
import os
from pathlib import Path

import requests
from dotenv import load_dotenv

load_dotenv(Path(__file__).parent / ".env")
load_dotenv(Path.home() / ".env")  # user keeps JELLYFIN_API here

JELLYFIN_URL = os.environ.get("JELLYFIN_URL", "http://127.0.0.1:8096").rstrip("/")
JELLYFIN_API = (os.environ.get("JELLYFIN_API")
                or os.environ.get("JELLYFIN_API_KEY") or "")

log = logging.getLogger("jellyfin")


def refresh() -> bool:
    """Trigger a Jellyfin library scan. Returns True if accepted."""
    if not JELLYFIN_API:
        return False
    try:
        r = requests.post(f"{JELLYFIN_URL}/Library/Refresh",
                          headers={"Authorization": f'MediaBrowser Token="{JELLYFIN_API}"'}, timeout=10)
        if r.status_code in (200, 204):
            log.info("Triggered Jellyfin library scan")
            return True
        log.warning("Jellyfin refresh returned HTTP %s", r.status_code)
    except Exception as e:
        log.warning("Jellyfin refresh failed: %s", e)
    return False
