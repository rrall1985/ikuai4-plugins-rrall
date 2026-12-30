#!/bin/bash /etc/ikcommon
PLUGIN_NAME="ddnstod"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

load_config() {
    TOKEN=
    IDX=0
    AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    printf "TOKEN='%s'\nIDX=%s\nAUTOSTART=%s\n" "$TOKEN" "$IDX" "$AUTOSTART" > "$CONFIG_FILE.tmp"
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "ddnstod" "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local token=$TOKEN
    local idx=$IDX
    local autostart=$AUTOSTART
    json_append __json_result__ running:str
    json_append __json_result__ token:str
    json_append __json_result__ idx:int
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    return 0
}

set_config() {
    load_config
    [ -n "$token" ] || { echo "请先填写令牌 Token"; return 1; }
    case "$token" in *[!A-Za-z0-9._-]*) echo "令牌 Token 含非法字符"; return 1;; esac
    [ "${#token}" -ge 8 ] || { echo "令牌 Token 太短，请核对"; return 1; }
    case "$idx" in ''|*[!0-9]*) echo "设备索引不合法"; return 1;; esac
    [ "$idx" -le 99 ] || { echo "设备索引 0-99"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac

    TOKEN=$token
    IDX=$idx
    AUTOSTART=$autostart
    save_config
    return 0
}

start() {
    load_config
    token=$TOKEN
    idx=$IDX
    [ -n "$token" ] || { echo "请先填写令牌 Token"; return 1; }
    case "$idx" in ''|*[!0-9]*) echo "设备索引不合法"; return 1;; esac
    [ "$idx" -le 99 ] || { echo "设备索引 0-99"; return 1; }
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/ddnstod" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    # daemon fully detached from the Action/call pipe
    ( "$PLUGIN_DIR/bin/ddnstod" -u "$TOKEN" -x "$IDX" ) </dev/null >>"$LOG_FILE" 2>&1 &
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
