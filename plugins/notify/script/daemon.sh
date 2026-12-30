#!/bin/bash
# notify daemon: LAN panel (socat) + periodic check loop. Default not started.
. "$CONFIG_DIR/config.sh" 2>/dev/null
. "$PLUGIN_DIR/script/lib.sh"
SOCAT=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
"$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" "EXEC:$PLUGIN_DIR/script/handler.sh" </dev/null >>"$LOG_DIR/notify.log" 2>&1 &
SOCAT_PID=$!
trap 'kill $SOCAT_PID 2>/dev/null; exit 0' TERM INT
echo "$(date '+%F %T') notify 守护启动 面板 $LAN_IP:$PORT"
while :; do
    kill -0 "$SOCAT_PID" 2>/dev/null || { echo "$(date '+%F %T') 面板 socat 已退出, 守护结束"; exit 1; }
    ST=$(notify_check)
    PREV=$(cat "$CONFIG_DIR/.last_state" 2>/dev/null)
    if [ -z "$PREV" ]; then
        echo "$(date '+%F %T') 建立基线: $ST"
    elif [ "$ST" != "$PREV" ]; then
        echo "$(date '+%F %T') 状态变化: $PREV -> $ST"
        send_notify "爱快状态变化" "旧: $PREV
新: $ST
时间: $(date '+%F %T')" >>"$LOG_DIR/notify.log" 2>&1
    fi
    printf %s "$ST" > "$CONFIG_DIR/.last_state"
    SEC=$(cfg_get CHECK_SEC 60); case "$SEC" in ''|*[!0-9]*) SEC=60;; esac
    [ "$SEC" -ge 10 ] || SEC=10; [ "$SEC" -le 3600 ] || SEC=3600
    n=$SEC; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done
done
