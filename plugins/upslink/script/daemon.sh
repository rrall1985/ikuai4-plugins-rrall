#!/bin/bash
# upslink daemon: LAN panel (socat) + periodic check loop. Default not started.
. "$CONFIG_DIR/config.sh" 2>/dev/null
. "$PLUGIN_DIR/script/lib.sh"
SOCAT=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
"$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" "EXEC:$PLUGIN_DIR/script/handler.sh" </dev/null >>"$LOG_DIR/upslink.log" 2>&1 &
SOCAT_PID=$!
trap 'kill $SOCAT_PID 2>/dev/null; exit 0' TERM INT
echo "$(date '+%F %T') upslink 守护启动 面板 $LAN_IP:$PORT"
while :; do
    kill -0 "$SOCAT_PID" 2>/dev/null || { echo "$(date '+%F %T') 面板 socat 已退出, 守护结束"; exit 1; }
    ST=$(ups_probe)
    PREV=$(cat "$CONFIG_DIR/.last_state" 2>/dev/null)
    case "$ST" in onbatt|lowbatt)
        case "$PREV" in onbatt|lowbatt) ;; *) ups_on_battery >>"$LOG_DIR/upslink.log" 2>&1;; esac;;
    esac
    printf %s "$ST" > "$CONFIG_DIR/.last_state"
    SEC=$(cfg_get CHECK_SEC 60); case "$SEC" in ''|*[!0-9]*) SEC=60;; esac
    [ "$SEC" -ge 10 ] || SEC=10; [ "$SEC" -le 3600 ] || SEC=3600
    n=$SEC; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done
done
