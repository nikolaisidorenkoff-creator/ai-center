#!/system/bin/sh
# Minimal Android metrics collector. Runs via adb shell sh, no Termux/Python needed.
# Outputs one single-line JSON document for device id phone-main.
DIR=${AIMON_STATE_DIR:-/data/local/tmp/aimon_state}
mkdir -p "$DIR" 2>/dev/null

# 1. CPU delta from /proc/stat against previous sample
read c u n s i io ir si st rest <<EOF_STAT
$(head -n 1 /proc/stat 2>/dev/null)
EOF_STAT
T=$((${u:-0} + ${n:-0} + ${s:-0} + ${i:-0} + ${io:-0} + ${ir:-0} + ${si:-0} + ${st:-0}))
ID=$((${i:-0} + ${io:-0}))
PT=0; PI=0
if [ -f "$DIR/cpu.prev" ]; then
  read PT PI < "$DIR/cpu.prev" 2>/dev/null
fi
case "$PT" in ''|*[!0-9]*) PT=0 ;; esac
case "$PI" in ''|*[!0-9]*) PI=0 ;; esac
echo "$T $ID" > "$DIR/cpu.tmp" 2>/dev/null && mv "$DIR/cpu.tmp" "$DIR/cpu.prev"
CPUP=0
if [ "$PT" -gt 0 ] && [ "$T" -gt "$PT" ]; then
  CPUP=$(awk -v t="$((T-PT))" -v i="$((ID-PI))" 'BEGIN{if(t>0 && i>=0 && i<=t) printf "%.1f", (t-i)*100/t; else print 0}')
fi
case "$CPUP" in ''|*[!0-9.]*) CPUP=0 ;; esac

CORES=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
case "$CORES" in ''|*[!0-9]*) CORES=8 ;; esac

# 2. Memory (kB)
MEM=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if(t>0 && a>=0){printf "%.1f %.2f %.2f", (t-a)*100/t, (t-a)/1048576, t/1048576}else{print "0 0 0"}}' /proc/meminfo 2>/dev/null)
MEMP=$(echo "$MEM" | awk '{print $1}')
MEMU=$(echo "$MEM" | awk '{print $2}')
MEMT=$(echo "$MEM" | awk '{print $3}')

# 3. Disk /data usage
DSK=$( { df -k /data 2>/dev/null || df -k / 2>/dev/null; } | awk 'NR>1 && $2 ~ /^[0-9]+$/ {t=$2; u=$3; a=$4} END{if(t>0){printf "%.1f %.1f", u*100/(u+a), a/1048576}else{print "0 0"}}')
DISKP=$(echo "$DSK" | awk '{print $1}')
DISKF=$(echo "$DSK" | awk '{print $2}')
case "$DISKP" in ''|*[!0-9.]*) DISKP=0 ;; esac
case "$DISKF" in ''|*[!0-9.]*) DISKF=0 ;; esac

# 4. Battery via dumpsys (best effort)
BATJSON="null"
if command -v dumpsys >/dev/null 2>&1; then
  dumpsys battery 2>/dev/null | tr -d ' \r' > "$DIR/bat.tmp" 2>/dev/null
  BLEV=""; BST=""; BCHR="false"
  while IFS=: read k v; do
    case "$k" in
      level) case "$v" in ''|*[!0-9]*) ;; *) BLEV=$v ;; esac ;;
      status) BST=$v ;;
    esac
  done < "$DIR/bat.tmp"
  if [ -n "$BLEV" ]; then
    if [ "$BST" = "2" ] || [ "$BST" = "5" ]; then BCHR="true"; fi
    BATJSON="{\"percent\":$BLEV,\"charging\":$BCHR}"
  fi
fi

# 5. IP, uptime, model, android release
LANIP=$(ip -4 addr show 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); if($2!="127.0.0.1"){print $2; exit}}')
case "$LANIP" in ''|*[!0-9.]*) LANIP="127.0.0.1" ;; esac
UPT=$(awk '{printf "%d", $1}' /proc/uptime 2>/dev/null)
case "$UPT" in ''|*[!0-9]*) UPT=0 ;; esac
MODEL=$(getprop ro.product.model 2>/dev/null | tr -cd 'A-Za-z0-9._ -' | cut -c1-40)
[ -z "$MODEL" ] && MODEL="Android"
HOSTN=$(getprop ro.product.device 2>/dev/null | tr -cd 'A-Za-z0-9._-' | cut -c1-40)
[ -z "$HOSTN" ] && HOSTN="samsung"
REL=$(getprop ro.build.version.release 2>/dev/null | tr -cd '0-9.' | cut -c1-12)
[ -z "$REL" ] && REL="14"
TS=$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null)

printf '{"id":"phone-main","name":"%s","type":"phone","hostname":"%s","os":"Android","os_version":"%s","status":"healthy","timestamp":"%s","cpu":{"percent":%s,"cores":%s},"memory":{"percent":%s,"used_gb":%s,"total_gb":%s},"disk":{"percent":%s,"free_gb":%s},"battery":%s,"gpu":null,"network":{"ip":"%s"},"uptime_seconds":%s}\n' \
  "$MODEL" "$HOSTN" "$REL" "$TS" "$CPUP" "$CORES" "$MEMP" "$MEMU" "$MEMT" "$DISKP" "$DISKF" "$BATJSON" "$LANIP" "$UPT"
