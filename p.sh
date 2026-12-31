#!/usr/bin/env bash
# One-command Termux setup for the phone monitoring agent + local dashboard.
# Safe to pipe: all pkg/apt calls get stdin from /dev/null.
set -u

AGENT_URL="https://files.catbox.moe/puige6.txt"
DASH_URL="https://files.catbox.moe/xv317c.html"
DIR="$HOME/ai-monitor-phone"
PORT=8767
ID="phone-main"

echo "=== Установка агента и графа мониторинга на этот телефон ==="
if ! command -v pkg >/dev/null 2>&1; then
  echo "Ошибка: этот скрипт нужно запускать внутри приложения Termux (не во встроенном терминале Android)."
  exit 1
fi

mkdir -p "$DIR"
termux-wake-lock >/dev/null 2>&1 || true

export DEBIAN_FRONTEND=noninteractive
if ! command -v python >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
  echo "[1/4] Установка Python и curl в Termux (1–3 минуты)..."
  pkg update -y </dev/null || true
  pkg install -y python curl </dev/null || { sleep 4; pkg update -y </dev/null || true; pkg install -y python curl </dev/null; }
fi
if ! command -v python >/dev/null 2>&1; then
  echo "ОШИБКА: Python не установлен. Проверьте интернет на телефоне и повторите команду."
  exit 1
fi
if ! command -v curl >/dev/null 2>&1; then
  echo "ОШИБКА: curl не установлен. Проверьте интернет и выполните: pkg install -y curl"
  exit 1
fi

echo "[2/4] Загрузка файлов агента и графа..."
curl -fsSL --retry 3 "$AGENT_URL" -o "$DIR/agent.py.new" || { echo "Ошибка скачивания agent.py — проверьте интернет."; exit 1; }
python -m py_compile "$DIR/agent.py.new" || { echo "Ошибка проверки agent.py"; exit 1; }
mv "$DIR/agent.py.new" "$DIR/agent.py"
if [ ! -s "$DIR/dashboard.html" ]; then
  curl -fsSL --retry 3 "$DASH_URL" -o "$DIR/dashboard.html.new" || { echo "Ошибка скачивания dashboard.html — проверьте интернет."; exit 1; }
  mv "$DIR/dashboard.html.new" "$DIR/dashboard.html"
fi

# Token persists across re-runs (never printed to any external server)
if [ -f "$DIR/token.txt" ]; then
  TOKEN=$(tr -d '\r\n ' < "$DIR/token.txt")
else
  TOKEN=$(python -c 'import secrets; print(secrets.token_hex(20))')
  (umask 077; printf '%s' "$TOKEN" > "$DIR/token.txt")
fi

# Build connection.json for local auto-connect
python - "$DIR" "$ID" "$TOKEN" "$PORT" <<'PYEOF'
import json, sys
from pathlib import Path
d, did, tok, port = Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
cfg = {"version": 1, "urls": {did: f"http://127.0.0.1:{port}"}, "altUrls": {}, "tokens": {did: tok}}
(d / "connection.json").write_text(json.dumps(cfg, ensure_ascii=False), encoding="utf-8")
PYEOF

cat > "$DIR/start.sh" <<EOF
#!/usr/bin/env bash
cd "$DIR"
PY_PID=""
trap 'if [ -n "\$PY_PID" ]; then kill "\$PY_PID" 2>/dev/null; fi; exit 0' TERM INT EXIT
while true; do
  python "$DIR/agent.py" --device-id "$ID" --device-type phone --name "Основной телефон" --host 0.0.0.0 --port $PORT --token '$TOKEN' --dashboard "$DIR/dashboard.html" &
  PY_PID=\$!
  wait "\$PY_PID" || true
  sleep 3
done
EOF
chmod 700 "$DIR/start.sh"

echo "[3/4] Запуск агента телефона в фоне..."
# Stop previous instance started by this script (if any)
if [ -f "$DIR/loop.pid" ]; then
  OLD_PID=$(cat "$DIR/loop.pid")
  kill "$OLD_PID" 2>/dev/null || true
  for _ in 1 2 3 4 5; do kill -0 "$OLD_PID" 2>/dev/null || break; sleep 0.5; done
fi
nohup bash "$DIR/start.sh" > "$DIR/agent.log" 2>&1 </dev/null &
echo $! > "$DIR/loop.pid"
disown 2>/dev/null || true

echo "[4/4] Проверка связи с агентом..."
OK=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep 1
  if curl -fsS --max-time 2 -H "Authorization: Bearer $TOKEN" "http://127.0.0.1:$PORT/health" 2>/dev/null | grep -q "$ID"; then
    OK=1; break
  fi
done

echo ""
if [ "$OK" = "1" ]; then
  echo "======================================================"
  echo " ГОТОВО! Агент телефона работает (порт $PORT)."
  echo " ОТКРОЙТЕ В БРАУЗЕРЕ ТЕЛЕФОНА (Chrome):"
  echo "   http://127.0.0.1:$PORT/"
  echo " Граф откроется с уже подключённым телефоном."
  echo " Чтобы добавить на рабочий стол телефона: в меню Chrome"
  echo " три точки -> «Добавить на главный экран»."
  echo " Не закрывайте Termux (можно свернуть кнопкой домой)."
  echo "======================================================"
  # Try to open browser on the phone automatically
  if command -v am >/dev/null 2>&1; then
    am start -a android.intent.action.VIEW -d "http://127.0.0.1:$PORT/" >/dev/null 2>&1 || true
  fi
else
  echo "Агент пока не ответил. Последние строки журнала ($DIR/agent.log):"
  tail -n 15 "$DIR/agent.log"
fi
