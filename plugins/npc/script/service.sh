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
    printf "SERVER='%s'\nVKEY='%s'\nCONN_TYPE=%s\nAUTOSTART=%s\n" \
        "$SERVER" "$VKEY" "$CONN_TYPE" "$AUTOSTART" > "$CONFIG_FILE.tmp"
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "npc" "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local server=$SERVER
    local server_host=${SERVER%:*} server_port=${SERVER##*:}
    case "$server_port" in ''|*[!0-9]*) server_host=$SERVER; server_port=8024;; esac
    local vkey=$VKEY
    local conn_type=$CONN_TYPE
    local autostart=$AUTOSTART
    json_append __json_result__ running:str
    json_append __json_result__ server:str
    json_append __json_result__ server_host:str
    json_append __json_result__ server_port:int
    json_append __json_result__ vkey:str
    json_append __json_result__ conn_type:str
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    return 0
}

set_config() {
    load_config
    if [ -n "$server_host" ]; then
        case "$server_port" in ''|*[!0-9]*) echo "桥接端口不合法"; return 1;; esac
        [ "$server_port" -ge 1 ] && [ "$server_port" -le 65535 ] || { echo "桥接端口须为 1-65535"; return 1; }
        server="$server_host:$server_port"
    fi
    [ -n "$server" ] || { echo "请填写服务端地址"; return 1; }
    case "$server" in *[!A-Za-z0-9_.:-]*|*://*) echo "服务端地址不合法（主机:端口）"; return 1;; esac
    case "$server" in *:*) ;; *) echo "服务端地址须含端口，如 host:8024"; return 1;; esac
    [ -n "$vkey" ] || { echo "请填写 vkey"; return 1; }
    case "$vkey" in *[!A-Za-z0-9._-]*) echo "vkey 只允许字母数字 . _ -"; return 1;; esac
    case "$conn_type" in tcp|kcp) ;; *) echo "连接类型不合法"; return 1;; esac
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac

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
