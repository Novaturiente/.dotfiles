"""Parse TELEGRAM_PROXY env var into TelegramClient kwargs.

If TELEGRAM_PROXY is unset/empty, returns {} (no proxy). Otherwise expects a URL:

    socks5://[user:pass@]host:port
    socks4://[user:pass@]host:port
    http://[user:pass@]host:port               (HTTP CONNECT proxy)
    mtproxy://<secret-hex>@host:port           (Telegram MTProxy)
    tg://proxy?server=HOST&port=PORT&secret=HEX  (native Telegram share URL — same as MTProxy)
"""
from __future__ import annotations

import os
from urllib.parse import parse_qs, unquote, urlparse


def _normalize(raw: str) -> str:
    """Rewrite tg://proxy?... share URLs to mtproxy://secret@host:port."""
    parsed = urlparse(raw)
    if parsed.scheme.lower() != "tg":
        return raw
    qs = parse_qs(parsed.query)
    try:
        server = qs["server"][0]
        port = qs["port"][0]
        secret = qs["secret"][0]
    except (KeyError, IndexError) as e:
        raise ValueError(f"tg:// proxy URL missing field: {e}") from None
    return f"mtproxy://{secret}@{server}:{port}"


def telethon_proxy_kwargs() -> dict:
    raw = os.environ.get("TELEGRAM_PROXY", "").strip()
    if not raw:
        return {}

    raw = _normalize(raw)
    parsed = urlparse(raw)
    scheme = parsed.scheme.lower()
    host = parsed.hostname
    port = parsed.port

    if not host or not port:
        raise ValueError(f"TELEGRAM_PROXY missing host/port: {raw!r}")

    if scheme == "mtproxy":
        secret = parsed.username or ""
        if not secret:
            raise ValueError(
                "mtproxy URL must be mtproxy://<secret>@host:port"
            )
        from telethon import connection
        return {
            "proxy": (host, port, secret),
            "connection": connection.ConnectionTcpMTProxyRandomizedIntermediate,
        }

    if scheme in ("socks5", "socks4", "http"):
        proxy: dict = {
            "proxy_type": scheme,
            "addr": host,
            "port": port,
            "rdns": True,
        }
        if parsed.username:
            proxy["username"] = unquote(parsed.username)
        if parsed.password:
            proxy["password"] = unquote(parsed.password)
        return {"proxy": proxy}

    raise ValueError(
        f"Unsupported TELEGRAM_PROXY scheme {scheme!r}; "
        "use socks5://, socks4://, http://, or mtproxy://"
    )


def describe() -> str:
    """One-line summary for log output (no credentials)."""
    raw = os.environ.get("TELEGRAM_PROXY", "").strip()
    if not raw:
        return "none"
    parsed = urlparse(_normalize(raw))
    return f"{parsed.scheme}://{parsed.hostname}:{parsed.port}"
