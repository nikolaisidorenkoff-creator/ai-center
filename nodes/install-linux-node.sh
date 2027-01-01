#!/usr/bin/env bash
# AI-Center Linux node installer (Kali / Debian / Ubuntu). No root required.
# Usage:
#   bash install-linux-node.sh --hub-url http://<IP_WINDOWS>:8765 --token <HUB_TOKEN> --device-id laptop-kali
set -euo pipefail

DEVICE_ID="${AIMON_DEVICE_ID:-laptop-kali}"
HUB_URL="${AIMON_HUB_URL:-}"
TOKEN="${AIMON_TOKEN:-}"
REF="${AIMON_REF:-main}"
OLLAMA_URL="${AIMON_OLLAMA_URL:-http://127.0.0.1:11434}"

while [ $# -gt 0 ]; do
  case "$1" in
    --hub-url) HUB_URL="$2"; shift 2 ;;
    --token) TOKEN="$2"; shift 2 ;;
    --device-id) DEVICE_ID="$2"; shift 2 ;;
    --ref) REF="$2"; shift 2 ;;
    --ollama) OLLAMA_URL="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

if [ -z "$HUB_URL" ] || [ -z "$TOKEN" ]; then
  echo "Required: --hub-url http://<IP_или_Tailscale_IP_Windows>:8765 --token <ключ_из_hub-api-token.txt>" >&2
  exit 2
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "Python 3 not found. Run: sudo apt update && sudo apt install -y python3" >&2
  exit 1
fi

DATA_DIR="$HOME/.local/share/ai-center-node"
mkdir -p "$DATA_DIR" "$DATA_DIR/state"
chmod 700 "$DATA_DIR"
RAW_BASE="https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/${REF}"

fetch() {
  local rel="$1" dst="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --max-time 60 "$RAW_BASE/$rel" -o "$dst.tmp"
  else
    python3 -c "import urllib.request,sys; open(sys.argv[2],'wb').write(urllib.request.urlopen(sys.argv[1], timeout=60).read())" "$RAW_BASE/$rel" "$dst.tmp"
  fi
  mv "$dst.tmp" "$dst"
}

echo "Downloading worker and hub module ($REF)..."
fetch "hub/aimon_worker.py" "$DATA_DIR/aimon_worker.py"
fetch "hub/aimon_hub.py" "$DATA_DIR/aimon_hub.py"
chmod 755 "$DATA_DIR/aimon_worker.py" "$DATA_DIR/aimon_hub.py"

( umask 077; printf '%s' "$TOKEN" > "$DATA_DIR/token.txt" )
printf '%s\n' "$HUB_URL" > "$DATA_DIR/hub-url.txt"

PY_BIN="$(command -v python3)"
SVC_DIR="$HOME/.config/systemd/user"
UNIT="$SVC_DIR/aimon-worker.service"
STARTED=0

if command -v systemctl >/dev/null 2>&1; then
  mkdir -p "$SVC_DIR"
  cat > "$UNIT" <<EOF
[Unit]
Description=AI-Center Worker (${DEVICE_ID})
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${PY_BIN} ${DATA_DIR}/aimon_worker.py --hub ${HUB_URL} --token-file ${DATA_DIR}/token.txt --device-id ${DEVICE_ID} --capabilities ping,device.info,ai.chat,repo.audit --state-dir ${DATA_DIR}/state --ollama ${OLLAMA_URL}
Restart=always
RestartSec=5
WorkingDirectory=${DATA_DIR}

[Install]
WantedBy=default.target
EOF
  if systemctl --user daemon-reload >/dev/null 2>&1 && systemctl --user enable --now aimon-worker.service >/dev/null 2>&1; then
    sleep 3
    if systemctl --user is-active --quiet aimon-worker.service; then
      STARTED=1
      echo "OK: systemd --user service aimon-worker.service is active (auto-start on login)."
      systemctl --user --no-pager --lines=5 status aimon-worker.service || true
    fi
  fi
fi

if [ "$STARTED" -ne 1 ]; then
  echo "systemd --user session unavailable (common over SSH). Starting via nohup supervisor..."
  if [ -f "$DATA_DIR/worker.pid" ]; then
    OLD_PID="$(cat "$DATA_DIR/worker.pid" 2>/dev/null || true)"
    if [ -n "$OLD_PID" ] && [ -d "/proc/$OLD_PID" ] && grep -q "aimon_worker.py" "/proc/$OLD_PID/cmdline" 2>/dev/null; then
      kill "$OLD_PID" 2>/dev/null || true
    fi
  fi
  nohup "$PY_BIN" "$DATA_DIR/aimon_worker.py" --hub "$HUB_URL" --token-file "$DATA_DIR/token.txt" --device-id "$DEVICE_ID" --capabilities "ping,device.info,ai.chat,repo.audit" --state-dir "$DATA_DIR/state" --ollama "$OLLAMA_URL" >> "$DATA_DIR/worker.log" 2>&1 &
  echo $! > "$DATA_DIR/worker.pid"
  sleep 3
  echo "Started PID $(cat "$DATA_DIR/worker.pid"), log: $DATA_DIR/worker.log"
fi

echo "Node '$DEVICE_ID' connected to $HUB_URL. Metrics appear on the dashboard within ~15 seconds."
