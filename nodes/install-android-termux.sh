#!/data/data/com.termux/files/usr/bin/bash
# AI-Center Android node installer (Termux). Supports device IDs: tablet, phone-extra, phone-main.
set -u

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
DEVICE_ID="${AIMON_DEVICE_ID:-tablet}"
HUB_URL="${AIMON_HUB_URL:-}"
TOKEN="${AIMON_TOKEN:-}"
REF="${AIMON_REF:-main}"

while [ $# -gt 0 ]; do
  case "$1" in
    --hub-url) HUB_URL="$2"; shift 2 ;;
    --token) TOKEN="$2"; shift 2 ;;
    --device-id) DEVICE_ID="$2"; shift 2 ;;
    --ref) REF="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; shift ;;
  esac
done

case "$DEVICE_ID" in
  tablet|phone-extra|phone-main) ;;
  *) echo "device-id must be tablet, phone-extra or phone-main" >&2; exit 2 ;;
esac

if [ -z "$HUB_URL" ] || [ -z "$TOKEN" ]; then
  echo "Требуются: --hub-url http://<IP_Windows>:8765 --token <hub-api-token.txt>" >&2
  exit 2
fi

if ! command -v python >/dev/null 2>&1; then
  echo "Устанавливаю Python в Termux..."
  pkg update -y >/dev/null 2>&1 || true
  pkg install -y python
fi
PY_BIN="$(command -v python)"

DATA_DIR="$HOME/.local/share/ai-center-android"
mkdir -p "$DATA_DIR" "$DATA_DIR/state"
chmod 700 "$DATA_DIR"
RAW_BASE="https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/${REF}"

fetch() {
  local rel="$1" dst="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --max-time 60 "$RAW_BASE/$rel" -o "$dst.tmp"
  else
    "$PY_BIN" -c "import urllib.request,sys; open(sys.argv[2],'wb').write(urllib.request.urlopen(sys.argv[1], timeout=60).read())" "$RAW_BASE/$rel" "$dst.tmp"
  fi
  mv "$dst.tmp" "$dst"
}

echo "Скачиваю агент из GitHub ($REF)..."
fetch "hub/aimon_worker.py" "$DATA_DIR/aimon_worker.py"
fetch "hub/aimon_hub.py" "$DATA_DIR/aimon_hub.py"

( umask 077; printf '%s' "$TOKEN" > "$DATA_DIR/token.txt" )
printf '%s\n' "$HUB_URL" > "$DATA_DIR/hub-url.txt"

if command -v termux-wake-lock >/dev/null 2>&1; then
  termux-wake-lock || true
fi

ARGS=(--hub "$HUB_URL" --token-file "$DATA_DIR/token.txt" --device-id "$DEVICE_ID" --capabilities "ping,device.info,ai.chat,repo.audit" --state-dir "$DATA_DIR/state")
printf -v ARGS_STR '%q ' "${ARGS[@]}"

if [ -d "$PREFIX/var/service" ] || pkg install -y termux-services >/dev/null 2>&1; then
  SV_DIR="$PREFIX/var/service/aimon-$DEVICE_ID"
  mkdir -p "$SV_DIR"
  cat > "$SV_DIR/run" <<EOF
#!$PREFIX/bin/sh
export HOME="$HOME"
if command -v termux-wake-lock >/dev/null 2>&1; then termux-wake-lock; fi
cd "$DATA_DIR" || exit 1
exec "$PY_BIN" "$DATA_DIR/aimon_worker.py" $ARGS_STR >> "$DATA_DIR/worker.log" 2>&1
EOF
  chmod 755 "$SV_DIR/run"
  mkdir -p "$SV_DIR/log"
  cat > "$SV_DIR/log/run" <<EOF2
#!$PREFIX/bin/sh
exec "$PREFIX/bin/svlogd" -tt "$DATA_DIR/sv-log"
EOF2
  chmod 755 "$SV_DIR/log/run"
  mkdir -p "$DATA_DIR/sv-log"
  if [ -f "$PREFIX/etc/profile.d/start-services.sh" ]; then
    . "$PREFIX/etc/profile.d/start-services.sh" >/dev/null 2>&1 || true
  fi
  if command -v sv >/dev/null 2>&1 && command -v sv-enable >/dev/null 2>&1; then
    sv-enable "aimon-$DEVICE_ID" >/dev/null 2>&1 || true
    sv restart "aimon-$DEVICE_ID" >/dev/null 2>&1 || true
  fi
fi

sleep 2
RUNNING=0
if pgrep -f "aimon_worker.py.*--device-id $DEVICE_ID" >/dev/null 2>&1; then
  RUNNING=1
fi
if [ "$RUNNING" -ne 1 ]; then
  nohup sh -c "while true; do $PY_BIN '$DATA_DIR/aimon_worker.py' $ARGS_STR >> '$DATA_DIR/worker.log' 2>&1; sleep 5; done" >/dev/null 2>&1 &
  echo $! > "$DATA_DIR/supervisor.pid"
  echo "Запущен фоновый супервизор (PID $(cat "$DATA_DIR/supervisor.pid")). При перезапуске Termux включится runit-сервис."
else
  echo "OK: агент работает под runit-сервисом (aimon-$DEVICE_ID)."
fi

mkdir -p "$HOME/.termux/boot"
cat > "$HOME/.termux/boot/aimon-$DEVICE_ID.sh" <<EOF
#!$PREFIX/bin/sh
$PREFIX/bin/termux-wake-lock || true
exec $PY_BIN "$DATA_DIR/aimon_worker.py" $ARGS_STR >> "$DATA_DIR/worker.log" 2>&1
EOF
chmod 755 "$HOME/.termux/boot/aimon-$DEVICE_ID.sh"

echo ""
echo "Готово: узел '$DEVICE_ID' подключается к $HUB_URL"
echo "Лог агента: $DATA_DIR/worker.log"
echo "ВАЖНО: в настройках Android отключите оптимизацию батареи для Termux, иначе Android остановит фоновый процесс."
