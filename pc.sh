#!/usr/bin/env bash
# Standalone phone metrics agent + local dashboard for generic Linux / OpenClaw Android runtime (no Termux 'pkg' required).
set -u
AGENT_URL="https://files.catbox.moe/puige6.txt"
DASH_URL="https://files.catbox.moe/xv317c.html"
PORT="${PORT:-8767}"
ID="phone-main"
DIR="$HOME/ai-monitor-phone"

PY="$(command -v python3 || command -v python || true)"
if [ -z "$PY" ]; then
  echo "ERROR: python3 not found in this environment."
  exit 1
fi

mkdir -p "$DIR"
echo "[1/3] Downloading agent and dashboard..."
curl -fsSL --retry 3 "$AGENT_URL" -o "$DIR/agent.py.new" || { echo "ERROR downloading agent.py"; exit 1; }
"$PY" -m py_compile "$DIR/agent.py.new" || { echo "ERROR invalid agent.py"; exit 1; }
mv "$DIR/agent.py.new" "$DIR/agent.py"
if [ ! -s "$DIR/dashboard.html" ]; then
  curl -fsSL --retry 3 "$DASH_URL" -o "$DIR/dashboard.html.new" || { echo "ERROR downloading dashboard.html"; exit 1; }
  mv "$DIR/dashboard.html.new" "$DIR/dashboard.html"
fi

TOKEN=$(cat "$DIR/token.txt" 2>/dev/null || true)
if [ ${#TOKEN} -lt 20 ]; then
  TOKEN=$("$PY" -c 'import secrets; print(secrets.token_hex(20))')
  (umask 077; printf '%s' "$TOKEN" > "$DIR/token.txt")
fi

"$PY" - "$DIR" "$ID" "$TOKEN" "$PORT" <<'PYEOF'
import json, sys
from pathlib import Path
d, did, tok, port = Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
cfg = {"version": 1, "urls": {did: f"http://127.0.0.1:{port}"}, "altUrls": {}, "tokens": {did: tok}}
(d / "connection.json").write_text(json.dumps(cfg, ensure_ascii=False), encoding="utf-8")
PYEOF

cat > "$DIR/supervise.py" <<EOF
import os, subprocess, sys, time, signal
stop = False
def handle(sig, frame):
    global stop
    stop = True
signal.signal(signal.SIGTERM, handle)
signal.signal(signal.SIGINT, handle)
while not stop:
    p = subprocess.Popen([
        "$PY", "$DIR/agent.py", "--device-id", "$ID", "--device-type", "phone",
        "--name", "Телефон", "--host", "0.0.0.0", "--port", "$PORT",
        "--token", "$TOKEN", "--dashboard", "$DIR/dashboard.html"
    ], cwd="$DIR")
    with open("$DIR/child.pid", "w") as f:
        f.write(str(p.pid))
    while not stop and p.poll() is None:
        time.sleep(1)
    try: p.terminate()
    except Exception: pass
    if not stop: time.sleep(3)
EOF

echo "[2/3] Starting background agent..."
# Kill previous supervisor if present
if [ -f "$DIR/supervisor.pid" ]; then
  OLD=$(cat "$DIR/supervisor.pid")
  kill "$OLD" 2>/dev/null || true
  sleep 1
fi
nohup "$PY" "$DIR/supervise.py" > "$DIR/agent.log" 2>&1 </dev/null &
echo $! > "$DIR/supervisor.pid"

echo "[3/3] Health check..."
OK=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep 1
  if "$PY" -c "import urllib.request; r=urllib.request.Request('http://127.0.0.1:$PORT/health', headers={'Authorization': 'Bearer $TOKEN'}); import sys; sys.exit(0 if 'phone-main' in urllib.request.urlopen(r, timeout=2).read().decode() else 1)" 2>/dev/null; then
    OK=1; break
  fi
done

if [ "$OK" = "1" ]; then
  echo "SUCCESS: Phone agent running on http://127.0.0.1:$PORT/"
  echo "Open in Chrome on this phone: http://127.0.0.1:$PORT/"
else
  echo "FAILED health check. Tail of agent.log:"
  tail -n 20 "$DIR/agent.log"
  exit 1
fi
