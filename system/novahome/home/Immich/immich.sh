#!/usr/bin/env bash
# Small convenience wrapper for the Immich stack.
set -euo pipefail
cd "$(dirname "$0")"

usage() {
  cat <<'EOF'
Immich helper — manage the Immich Docker stack.

Usage: ./immich.sh <command> [args]

Commands:
  up              Create and start all containers in the background (first run / after edits)
  down            Stop and remove containers (KEEPS your data — no volumes removed)
  start           Resume previously-created containers (fast; use after `stop`)
  stop            Pause all containers, freeing their CPU/RAM (use before gaming)
  restart         Restart all containers
  logs [service]  Follow logs (all services, or one: immich-server | immich-machine-learning
                  | database | redis). Ctrl-C to exit.
  status          Show container state + live one-shot CPU/RAM usage per container
  update          Pull newer images, recreate containers, prune old images
  hwcheck         Test Intel Quick Sync transcoding + show the ML OpenVINO device
                  (run from an interactive terminal with containers running)
  help            Show this help (also: -h, --help)

Examples:
  ./immich.sh up
  ./immich.sh logs immich-server
  ./immich.sh stop          # free resources before a gaming session
  ./immich.sh start         # bring it back afterwards

Web UI: http://localhost:2283
EOF
}

case "${1:-help}" in
  up)      docker compose up -d ;;                       # create + start
  down)    docker compose down ;;                        # stop + remove containers
  start)   docker compose start ;;                       # resume (use before/after gaming)
  stop)    docker compose stop ;;                        # pause everything, free RAM/CPU
  restart) docker compose restart ;;
  logs)    docker compose logs -f --tail=100 "${2:-}" ;;
  status)  docker compose ps; echo; docker stats --no-stream ;;
  update)  docker compose pull && docker compose up -d && docker image prune -f ;;
  hwcheck)
    echo "== Quick Sync (transcode) test =="
    docker compose exec -it immich-server /bin/sh -c \
      'ffmpeg -hide_banner -init_hw_device qsv=hw -loglevel error -f lavfi -i color=c=black:s=64x64 -frames:v 1 -c:v h264_qsv -f null - && echo "QSV OK"' \
      || echo "QSV test failed — try switching the server to the 'vaapi' backend."
    echo "== ML OpenVINO device =="
    docker compose logs immich-machine-learning 2>/dev/null | grep -iE "openvino|gpu|device" | tail -n 20 || true
    ;;
  help|-h|--help) usage ;;
  *)
    echo "Unknown command: $1" >&2
    echo >&2
    usage >&2
    exit 1 ;;
esac
