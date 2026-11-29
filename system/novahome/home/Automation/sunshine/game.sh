#!/usr/bin/env bash
# Start/stop the game-streaming session from SSH. Usage: game.sh start|stop|status
# start: gamescope + Lutris on tty1 (gamestream.service) and Sunshine; then connect Moonlight.
set -euo pipefail
SUNSHINE=app-dev.lizardbyte.app.Sunshine.service

case "${1:-}" in
start)
    systemctl start gamestream.service
    systemctl --user start "$SUNSHINE"
    echo "Started. Connect Moonlight to 100.88.215.101"
    ;;
stop)
    systemctl --user stop "$SUNSHINE"
    systemctl stop gamestream.service
    echo "Stopped."
    ;;
status)
    echo "session:  $(systemctl is-active gamestream.service || true)"
    echo "sunshine: $(systemctl --user is-active "$SUNSHINE" || true)"
    ;;
*)
    echo "Usage: $0 start|stop|status" >&2
    exit 2
    ;;
esac
