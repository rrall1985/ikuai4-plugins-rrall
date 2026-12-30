#!/bin/bash /etc/ikcommon
PLUGIN_NAME="npc"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

load_config() {
    SERVER=
    VKEY=
    CONN_TYPE=tcp
    AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    cat > "$CONFIG_FILE" <<EOF
SERVER=$SERVER
VKEY=$VKEY
CONN_TYPE=$CONN_TYPE
AUTOSTART=$AUTOSTART
EOF
    chmod 600 "$CONFIG_FILE"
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "npc" "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local server=$SERVER
    local vkey=$VKEY
    local conn_type=$CONN_TYPE
    local autostart=$AUTOSTART
    json_append __json_result__ running:str
    json_append __json_result__ server:str
    json_append __json_result__ vkey:str
    json_append __json_result__ conn_type:str
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    return 0
}

set_config() {
    load_config
[ -n "$server" ] || { echo "请填写服务端地址"; return 1; }
    [ -n "$vkey" ] || { echo "请填写 vkey"; return 1; }
    case "$conn_type" in tcp|kcp) ;; *) echo "连接类型不合法"; return 1;; esac

    SERVER=$server
    VKEY=$vkey
    CONN_TYPE=$conn_type
    AUTOSTART=$autostart
    save_config
    return 0
}

start() {
    load_config
    server=$SERVER
    vkey=$VKEY
    conn_type=$CONN_TYPE
    [ -n "$server" ] || { echo "请填写服务端地址"; return 1; }
    [ -n "$vkey" ] || { echo "请填写 vkey"; return 1; }
    case "$conn_type" in tcp|kcp) ;; *) echo "连接类型不合法"; return 1;; esac
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/npc" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    # daemon fully detached from the Action/call pipe
    ( "$PLUGIN_DIR/bin/npc" -server="$SERVER" -vkey="$VKEY" -type="$CONN_TYPE" ) </dev/null >>"$LOG_FILE" 2>&1 &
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
