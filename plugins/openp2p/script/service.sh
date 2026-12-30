#!/bin/bash /etc/ikcommon
PLUGIN_NAME="openp2p"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

load_config() {
    NODE=
    TOKEN=
    SHAREBANDWIDTH=0
    AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    printf "NODE='%s'\nTOKEN='%s'\nSHAREBANDWIDTH=%s\nAUTOSTART=%s\n" \
        "$NODE" "$TOKEN" "$SHAREBANDWIDTH" "$AUTOSTART" > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
}
lan_ip() {
    local ip=""
    for dev in lan1 br-lan eth0; do
        ip=$(ip -4 addr show dev "$dev" 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}')
        [ -n "$ip" ] && { echo "$ip"; return; }
    done
    ip -4 addr show scope global 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}'
}
is_running() {
    [ -f "$PID_FILE" ] || return 1
    local pid=$(cat "$PID_FILE" 2>/dev/null)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "openp2p" "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local node=$NODE
    local token=$TOKEN
    local sharebandwidth=$SHAREBANDWIDTH
    local autostart=$AUTOSTART
    json_append __json_result__ running:str
    json_append __json_result__ node:str
    json_append __json_result__ token:str
    json_append __json_result__ sharebandwidth:int
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    return 0
}

set_config() {
    load_config
    [ -n "$node" ] || { echo "请填写节点名"; return 1; }
    case "$node" in *[!A-Za-z0-9_-]*) echo "节点名只允许字母数字 _ -"; return 1;; esac
    [ "${#node}" -ge 8 ] && [ "${#node}" -le 31 ] || { echo "节点名须为 8-31 字符"; return 1; }
    case "$token" in ''|*[!0-9]*) echo "Token 应为数字"; return 1;; esac
    case "$sharebandwidth" in ''|*[!0-9]*) echo "共享带宽不合法"; return 1;; esac
    [ "$sharebandwidth" -le 10000 ] || { echo "共享带宽过大（≤10000 Mbps）"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac

    NODE=$node
    TOKEN=$token
    SHAREBANDWIDTH=$sharebandwidth
    AUTOSTART=$autostart
    save_config
    return 0
}

start() {
    load_config
    node=$NODE
    token=$TOKEN
    sharebandwidth=$SHAREBANDWIDTH
    [ -n "$node" ] || { echo "请填写节点名"; return 1; }
    case "$token" in ''|*[!0-9]*) echo "Token 应为数字"; return 1;; esac
    case "$sharebandwidth" in ''|*[!0-9]*) echo "共享带宽不合法"; return 1;; esac
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/openp2p" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    # daemon fully detached from the Action/call pipe
    ( cd "$CONFIG_DIR" && "$PLUGIN_DIR/bin/openp2p" -node "$NODE" -token "$TOKEN" -sharebandwidth "$SHAREBANDWIDTH" ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    return 0
}

stop() {
    if is_running; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        sleep 1
        is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}

restart() { stop; start; }
