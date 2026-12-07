#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "======================================================================"
echo "  COMMENSYS LOOPBACK RUNTIME SERVERS (macOS / Linux - 127.0.0.1)"
echo "======================================================================"
echo "  1. FastAPI Central Nervous System (API/WS) -> http://127.0.0.1:8000"
echo "  2. Commensys Client Surface (Flutter)      -> http://127.0.0.1:8080"
echo "----------------------------------------------------------------------"
echo "  [CLI-GATED] Admin Web CAD Console          -> http://127.0.0.1:1880"
echo "    Initialize Admin Web separately via CLI:"
echo "      node tools/commencys_admin_cli.mjs install --backend http://127.0.0.1:8000 --port 1880"
echo "      node tools/commencys_admin_cli.mjs serve --port 1880"
echo "======================================================================"
echo ""

for env_file in ".env" ".env.local"; do
  if [[ -f "$env_file" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$env_file"
    set +a
  fi
done

export COMMENCYS_BIND_HOST="127.0.0.1"
export PYTHONPYCACHEPREFIX="$SCRIPT_DIR/.pycache/bytecode"
mkdir -p "$PYTHONPYCACHEPREFIX"

if [[ -x ".venv/bin/python3" ]]; then
  PYTHON_BIN=".venv/bin/python3"
elif [[ -x ".venv/bin/python" ]]; then
  PYTHON_BIN=".venv/bin/python"
else
  PYTHON_BIN="python3"
fi

PIDS=()
cleanup() {
  echo ""
  echo "Stopping Commensys loopback runtime services..."
  for pid in "${PIDS[@]:-}"; do
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
    fi
  done
}
trap cleanup INT TERM EXIT

"$PYTHON_BIN" -m uvicorn backend.app.main:app --host 127.0.0.1 --port 8000 &
PIDS+=("$!")

echo "Waiting for http://127.0.0.1:8000/health readiness..."
for _ in $(seq 1 40); do
  if "$PYTHON_BIN" -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=1)" 2>/dev/null; then
    break
  fi
  sleep 0.5
done

if [[ -f "build/web/main.dart.js" ]]; then
  "$PYTHON_BIN" backend/scripts/serve_flutter_8080.py &
  PIDS+=("$!")
else
  flutter run -d web-server --web-host=127.0.0.1 --web-port=8080 &
  PIDS+=("$!")
fi

echo ""
echo "Runtime loopback services active (Press Ctrl+C to stop):"
echo "  - FastAPI Backend API/WS : http://127.0.0.1:8000"
echo "  - Flutter Client App     : http://127.0.0.1:8080"
echo "  - Admin CAD (via CLI)    : http://127.0.0.1:1880"
echo ""

wait
