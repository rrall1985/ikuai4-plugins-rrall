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
    # 防抖: 新状态连续 FAIL_COUNT 次(默认2, 1=立即)才推送, 网络抖动不刷屏
    FC=$(cfg_get FAIL_COUNT 2); case "$FC" in ''|*[!0-9]*) FC=2;; esac
    [ "$FC" -ge 1 ] || FC=1; [ "$FC" -le 10 ] || FC=10
    if [ -z "$PREV" ]; then
        echo "$(date '+%F %T') 建立基线: $ST"
        printf %s "$ST" > "$CONFIG_DIR/.last_state"; rm -f "$CONFIG_DIR/.pending_state"
    elif [ "$ST" = "$PREV" ]; then
        rm -f "$CONFIG_DIR/.pending_state"
    else
        PEND=$(cat "$CONFIG_DIR/.pending_state" 2>/dev/null)
        PCNT=${PEND##* }; PSTATE=${PEND% *}
        [ "$PSTATE" = "$ST" ] || PCNT=0
        case "$PCNT" in ''|*[!0-9]*) PCNT=0;; esac
        PCNT=$((PCNT+1))
        if [ "$PCNT" -ge "$FC" ]; then
            echo "$(date '+%F %T') 状态变化(连续${PCNT}次确认): $PREV -> $ST"
            case "$ST" in *down*|*high*) TITLE="爱快告警";; *) TITLE="爱快已恢复";; esac
            send_notify "$TITLE" "旧: $PREV
新: $ST
时间: $(date '+%F %T')" >>"$LOG_DIR/notify.log" 2>&1
            printf %s "$ST" > "$CONFIG_DIR/.last_state"; rm -f "$CONFIG_DIR/.pending_state"
        else
            echo "$(date '+%F %T') 状态待确认 $PCNT/$FC: $PREV -> $ST"
            printf '%s %s' "$ST" "$PCNT" > "$CONFIG_DIR/.pending_state"
        fi
    fi
    SEC=$(cfg_get CHECK_SEC 60); case "$SEC" in ''|*[!0-9]*) SEC=60;; esac
    [ "$SEC" -ge 10 ] || SEC=10; [ "$SEC" -le 3600 ] || SEC=3600
    n=$SEC; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done
done
