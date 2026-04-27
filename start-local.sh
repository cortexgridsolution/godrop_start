#!/usr/bin/env bash
# Quick start script for local Docker development with PostGIS.

set -euo pipefail

APP_PORT="${APP_PORT:-8001}"
START_TUNNEL="${START_TUNNEL:-0}"
TUNNEL_LOG="${TUNNEL_LOG:-.cloudflared-tunnel.log}"

if docker compose version >/dev/null 2>&1; then
    COMPOSE=(docker compose)
elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE=(docker-compose)
else
    echo "Docker Compose is not available. Install Docker Desktop or Docker Compose first."
    exit 1
fi

echo "Starting SchoolTransit Backend with Docker..."

if ! docker info >/dev/null 2>&1; then
    echo "Docker is not running. Start Docker Desktop or the Docker daemon first."
    exit 1
fi

echo "Building and starting services..."
"${COMPOSE[@]}" up -d --build

echo "Waiting for the web container to accept management commands..."
for attempt in {1..30}; do
    if "${COMPOSE[@]}" exec -T web python manage.py check >/dev/null 2>&1; then
        break
    fi

    if [ "$attempt" -eq 30 ]; then
        echo "The web service did not become ready in time. Recent logs:"
        "${COMPOSE[@]}" logs --tail=80 web
        exit 1
    fi

    sleep 2
done

echo "Running database migrations..."
"${COMPOSE[@]}" exec -T web python manage.py migrate

echo "Ensuring database cache table exists..."
"${COMPOSE[@]}" exec -T web python manage.py createcachetable

echo "Checking service status..."
"${COMPOSE[@]}" ps

echo ""
echo "Services are ready."
echo ""
echo "Local URLs:"
echo "  API landing:  http://localhost:${APP_PORT}/"
echo "  Admin:        http://localhost:${APP_PORT}/admin/"
echo "  Swagger:      http://localhost:${APP_PORT}/swagger/"
echo "  Redoc:        http://localhost:${APP_PORT}/redoc/"
echo "  Health:       http://localhost:${APP_PORT}/health/"
echo ""
echo "Useful commands:"
echo "  View logs:       ${COMPOSE[*]} logs -f web"
echo "  Stop services:   ${COMPOSE[*]} down"
echo "  Restart:         ${COMPOSE[*]} restart"
echo "  Create admin:    ${COMPOSE[*]} exec web python manage.py createsuperuser"

if [ "$START_TUNNEL" = "1" ] || [ "$START_TUNNEL" = "true" ]; then
    echo ""
    echo "Starting Cloudflare quick tunnel..."

    if ! command -v cloudflared >/dev/null 2>&1; then
        echo "cloudflared is not installed."
        echo "Install it first, then rerun:"
        echo "  START_TUNNEL=1 ./start-local.sh"
        echo ""
        echo "Linux/WSL install:"
        echo "  wget -q https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64.deb"
        echo "  sudo dpkg -i cloudflared-linux-amd64.deb"
        exit 0
    fi

    if pgrep -f "cloudflared tunnel --url http://localhost:${APP_PORT}" >/dev/null 2>&1; then
        echo "A Cloudflare tunnel for localhost:${APP_PORT} already appears to be running."
    else
        rm -f "$TUNNEL_LOG"
        nohup cloudflared tunnel --url "http://localhost:${APP_PORT}" > "$TUNNEL_LOG" 2>&1 &
    fi

    echo "Waiting for public tunnel URL..."
    for attempt in {1..30}; do
        TUNNEL_URL="$(python - "$TUNNEL_LOG" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
if path.exists():
    match = re.search(r"https://[-a-zA-Z0-9.]+\.trycloudflare\.com", path.read_text(errors="ignore"))
    if match:
        print(match.group(0))
PY
)"

        if [ -n "$TUNNEL_URL" ]; then
            echo ""
            echo "Public temporary URL:"
            echo "  $TUNNEL_URL"
            echo ""
            echo "Tunnel log:"
            echo "  $TUNNEL_LOG"
            break
        fi

        if [ "$attempt" -eq 30 ]; then
            echo "Tunnel started, but no public URL was detected yet. Check:"
            echo "  $TUNNEL_LOG"
            break
        fi

        sleep 1
    done
fi

