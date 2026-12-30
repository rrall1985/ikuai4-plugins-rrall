#!/bin/bash /etc/ikcommon
PLUGIN_NAME="smartdns"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

load_config() {
    PORT=6053; AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    cat > "$CONFIG_FILE" <<EOF
PORT=$PORT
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "smartdns" "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART
    local config_b64=$(base64 < "$CONFIG_DIR/smartdns.conf" 2>/dev/null | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    return 0
}

set_config() {
    # params: port autostart config_b64
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    if [ -n "$config_b64" ]; then
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.smartdns.conf.tmp" 2>/dev/null || { echo "配置解码失败"; return 1; }
        mv "$CONFIG_DIR/.smartdns.conf.tmp" "$CONFIG_DIR/smartdns.conf"; chmod 600 "$CONFIG_DIR/smartdns.conf"
    fi
    PORT=$port; AUTOSTART=$autostart
    save_config
    return 0
}

start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/smartdns" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    # daemon fully detached from the Action/call pipe
    local ip=$(lan_ip); [ -n "$ip" ] || { echo "未找到 LAN 地址"; return 1; }
    sed "s/__LAN_IP__/$ip/g; s/__PORT__/$PORT/g" "$CONFIG_DIR/smartdns.conf" > "$LOG_DIR/smartdns.run.conf"
    (cd "$PLUGIN_DIR/bin" && exec ./smartdns -f -c "$LOG_DIR/smartdns.run.conf" -p "$LOG_DIR/smartdns-inner.pid") </dev/null >>"$LOG_FILE" 2>&1 &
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
