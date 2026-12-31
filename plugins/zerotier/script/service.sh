#!/bin/bash /etc/ikcommon
PLUGIN_NAME="zerotier"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "zerotier-one" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }

load_config() {
    PORT=9993; AUTOSTART=no; NETWORK_ID=""
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nNETWORK_ID='%s'\n" "$PORT" "$AUTOSTART" "$NETWORK_ID" > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
}
zt() {
    "$PLUGIN_DIR/lib/ld-linux-x86-64.so.2" --library-path "$PLUGIN_DIR/lib" "$PLUGIN_DIR/bin/zerotier-one" "$@"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART network_id=$NETWORK_ID extra=""
    extra=$(zt -q -D"$CONFIG_DIR/home" info 2>/dev/null | head -1)
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    json_append __json_result__ extra:str
    json_append __json_result__ network_id:str

    return 0
}

set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    if [ -n "$network_id" ]; then
        case "$network_id" in *[!0-9a-fA-F]*) echo "Network ID 不合法"; return 1;; esac
        [ ${#network_id} -eq 16 ] || { echo "Network ID 应为 16 位十六进制"; return 1; }
    fi
    NETWORK_ID=$network_id
    PORT=$port; AUTOSTART=$autostart
    save_config
    return 0
}
start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/zerotier-one" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR/home"
    printf '{ "settings": { "primaryPort": %s } }\n' "$PORT" > "$CONFIG_DIR/home/local.conf"
    # exec in subshell so $! is zerotier-one itself (zt() function would
    # leave $! as a bash subshell and is_running/stop would miss the daemon)
    ( exec "$PLUGIN_DIR/lib/ld-linux-x86-64.so.2" --library-path "$PLUGIN_DIR/lib" \
        "$PLUGIN_DIR/bin/zerotier-one" -U -p"$PORT" "$CONFIG_DIR/home" ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    if [ -n "$NETWORK_ID" ]; then
        zt -q -D"$CONFIG_DIR/home" join "$NETWORK_ID" >>"$LOG_FILE" 2>&1
    fi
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

