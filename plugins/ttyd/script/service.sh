#!/bin/bash /etc/ikcommon
PLUGIN_NAME="ttyd"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/ttyd.pid"
LOG_FILE="$LOG_DIR/ttyd.log"

load_config() {
    PORT=7681; AUTOSTART=no; USERNAME=admin; PASSWORD=""
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    cat > "$CONFIG_FILE" <<EOF
PORT=$PORT
AUTOSTART=$AUTOSTART
USERNAME=$USERNAME
PASSWORD='$PASSWORD'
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa ttyd "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip) has_password=no
    is_running && running=yes
    [ -n "$PASSWORD" ] && has_password=yes
    local port=$PORT autostart=$AUTOSTART username=$USERNAME
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ username:str
    json_append __json_result__ has_password:str
    json_append __json_result__ ip:str
    return 0
}

set_config() {
    # params: port autostart username password (password empty = keep old)
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口须在 1024-65535"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$username" in ''|*[!A-Za-z0-9_.-]*) echo "用户名不合法"; return 1;; esac
    if [ -n "$password" ]; then
        case "$password" in *"'"*|*":"*|*" "*) echo "密码不能含空格、冒号或单引号"; return 1;; esac
        PASSWORD="$password"
    fi
    PORT=$port; AUTOSTART=$autostart; USERNAME=$username
    save_config
    return 0
}

start() {
    load_config
    is_running && return 0
    [ -n "$PASSWORD" ] || { echo "请先在插件页设置访问密码"; return 1; }
    [ -x "$PLUGIN_DIR/bin/ttyd" ] || { echo "ttyd 二进制不存在"; return 1; }
    local ip=$(lan_ip)
    [ -n "$ip" ] || { echo "未找到 LAN 地址"; return 1; }
    mkdir -p "$LOG_DIR"
    # daemon stdout/stderr/stdin fully detached from the Action/call pipe
    "$PLUGIN_DIR/bin/ttyd" -W -p "$PORT" -i "$ip" -c "$USERNAME:$PASSWORD" \
        -t titleFixed="iKuai ttyd" -I "$PLUGIN_DIR/html/terminal.html" /bin/ash -l </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || { echo "ttyd 启动失败，见日志 $LOG_FILE"; return 1; }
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
