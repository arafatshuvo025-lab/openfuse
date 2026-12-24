#!/usr/bin/env bash
# OpenFuse Codespace autostart: browser worker + API (8787) + Expo web (8081).
# Idempotent: safe to run repeatedly; already-listening services are left alone.
set -u
export PATH="$PATH:/usr/local/share/npm-global/bin:$HOME/.local/share/pnpm"
cd "$(dirname "$0")/.." || exit 1
LOG_DIR="/tmp/openfuse-logs"
mkdir -p "$LOG_DIR"
exec >>"$LOG_DIR/autostart.log" 2>&1
echo "=== OpenFuse autostart $(date -Is) ==="
# Prevent duplicate runs (postStartCommand + VS Code folder-open task).
exec 9>"/tmp/openfuse-autostart.lock"
if ! flock -n 9; then
  echo "Another autostart run is in progress; exiting."
  exit 0
fi
port_listening() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}
# 1) Docker browser worker (wait for the Docker daemon after a Codespace start).
if [ -f .env ] && [ -f infra/compose.yaml ]; then
  for i in $(seq 1 30); do
    docker info >/dev/null 2>&1 && break
    echo "Waiting for Docker daemon ($i/30)..."
    sleep 2
  done
  if docker info >/dev/null 2>&1; then
    docker compose -f infra/compose.yaml --env-file .env up -d || echo "WARNING: browser worker failed to start"
  else
    echo "WARNING: Docker daemon not available; browser worker not started"
  fi
else
  echo "WARNING: .env or infra/compose.yaml missing; browser worker not started"
fi
# 2) Dependencies (only if missing, e.g. after a rebuild).
if ! command -v pnpm >/dev/null 2>&1; then
  corepack enable >/dev/null 2>&1 || true
fi
if [ ! -d node_modules ]; then
  echo "node_modules missing; running pnpm install..."
  pnpm install --frozen-lockfile || pnpm install || echo "WARNING: pnpm install failed"
fi
# 3) API on 8787 and Expo web on 8081, detached so they survive postStart.
if port_listening 8787; then
  echo "API already listening on 8787"
else
  echo "Starting API (pnpm dev) on 8787..."
  setsid nohup pnpm dev >>"$LOG_DIR/api.log" 2>&1 </dev/null 9>&- &
  echo $! >"$LOG_DIR/api.pid"
fi
if port_listening 8081; then
  echo "Web already listening on 8081"
else
  echo "Starting web (pnpm dev:web) on 8081..."
  CI=1 EXPO_NO_TELEMETRY=1 setsid nohup pnpm dev:web >>"$LOG_DIR/web.log" 2>&1 </dev/null 9>&- &
  echo $! >"$LOG_DIR/web.pid"
fi
# Wait until services are listening so postStart does not finish early.
for i in $(seq 1 40); do
  if port_listening 8787 && port_listening 8081; then break; fi
  echo "Waiting for services to listen ($i/40)..."
  sleep 3
done
echo "Autostart done. Logs: $LOG_DIR"
