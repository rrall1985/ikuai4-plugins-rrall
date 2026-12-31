#!/bin/bash
# halink supervisor: LAN read-only HTTP listener (socat+handler.sh)
# plus a periodic collect + optional MQTT publish round.
#   daemon.sh once = collect (+publish if enabled) once, no listener.
PLUGIN_DIR=${PLUGIN_DIR:-$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)}
. "$CONFIG_DIR/config.sh" 2>/dev/null
. "$PLUGIN_DIR/script/lib.sh"
log() { echo "$(date '+%F %T') $*"; }

publish_once() {
    load_list
    local state
    state=$(collect_state)
    printf %s "$state" > "$CONFIG_DIR/state.json.tmp.$$" \
        && mv -f "$CONFIG_DIR/state.json.tmp.$$" "$CONFIG_DIR/state.json"
    if [ "$MQTT_ENABLED" != "yes" ]; then
        log "已采集状态(MQTT 未开启, 只更新 /state 数据)"
        return 0
    fi
    if [ -z "$MQTT_HOST" ]; then
        log "MQTT 已开启但 MQTT_HOST 为空, 跳过上报"
        return 1
    fi
    local SOCAT=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    [ -x "$SOCAT" ] || { log "未找到 socat, 无法 MQTT 上报"; return 1; }
    export PLUGIN_DIR CONFIG_DIR LOG_DIR LAN_IP
    if "$SOCAT" -T 15 "TCP:$MQTT_HOST:$MQTT_PORT,connect-timeout=10" \
            "EXEC:$PLUGIN_DIR/script/mqtt_pub.sh" </dev/null >>"$LOG_DIR/halink.log" 2>&1; then
        return 0
    fi
    log "MQTT 上报失败 $MQTT_HOST:$MQTT_PORT(见上), 下轮重试"
    return 1
}

if [ "$1" = "once" ]; then publish_once; exit $?; fi

SOCAT=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
[ -x "$SOCAT" ] || { log "未找到 socat"; exit 1; }
[ -n "$LAN_IP" ] || { log "未找到 LAN 地址"; exit 1; }
export PLUGIN_DIR CONFIG_DIR LOG_DIR LAN_IP PORT OPT
( "$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" \
    "EXEC:$PLUGIN_DIR/script/handler.sh" ) </dev/null >>"$LOG_DIR/halink.log" 2>&1 &
LISTENER=$!
sleep 1
kill -0 "$LISTENER" 2>/dev/null || { log "HTTP 监听启动失败(端口 $PORT 被占用?), 见上"; exit 1; }
trap 'kill $LISTENER 2>/dev/null; exit 0' TERM INT
trap 'kill $LISTENER 2>/dev/null' EXIT
log "halink 启动: http://$LAN_IP:$PORT/state (令牌鉴权), 上报间隔见 list.txt INTERVAL"
while :; do
    publish_once
    load_list
    n=$INTERVAL
    while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done
    kill -0 "$LISTENER" 2>/dev/null || { log "HTTP 监听进程退出, 守护结束"; exit 1; }
done
