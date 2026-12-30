#!/bin/bash /etc/ikcommon
PLUGIN_NAME="wanselect"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=18087; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nOPT='%s'\n" "$PORT" "$AUTOSTART" "$OPT" > "$CONFIG_FILE"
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}
show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local config_b64=$(base64 < "$CONFIG_DIR/list.txt" 2>/dev/null | tr -d "\n")
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    local status_b64=$({ cat "$CONFIG_DIR/status.txt" 2>/dev/null; echo "--- 最近 CSV ---"; tail -n 10 "$CONFIG_DIR/wanselect.csv" 2>/dev/null; } 2>/dev/null | base64 | tr -d "\n")

    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    json_append __json_result__ status_b64:str

    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*) echo "参数含非法字符"; return 1;; esac
    if [ -n "$opt" ]; then
        case "$opt" in *[!A-Za-z0-9._-]*) echo "令牌只允许字母数字 . _ -"; return 1;; esac
        [ "${#opt}" -ge 8 ] || { echo "令牌至少 8 位"; return 1; }
    fi
    if [ -n "$config_b64" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/list.txt" 2>/dev/null || { echo "配置解码失败"; return 1; }
        chmod 600 "$CONFIG_DIR/list.txt"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}

run() {
    load_config; mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR
    ( . "$PLUGIN_DIR/script/lib.sh"; wan_run ) </dev/null >> "$LOG_FILE" 2>&1 &
    return 0
}
restore() {
    load_config; mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR
    . "$PLUGIN_DIR/script/lib.sh"
    wan_restore >> "$LOG_FILE" 2>&1 || { echo "恢复失败或无记录, 见日志"; return 1; }
    return 0
}

start() {
    load_config
    is_running && return 0
    [ -n "$OPT" ] || { echo "请先填写访问令牌 Token 并保存"; return 1; }
    local LAN_IP=$(lan_ip)
    [ -n "$LAN_IP" ] || { echo "未找到 LAN 地址"; return 1; }
    local SOCAT=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    [ -x "$SOCAT" ] || { echo "未找到 socat"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT LAN_IP EXT_PLUGIN_LOG_DIR EXT_PLUGIN_CONFIG_DIR EXT_PLUGIN_INSTALL_DIR
    ( "$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" "EXEC:$PLUGIN_DIR/script/handler.sh" ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    return 0
}
stop() {
    if is_running; then
        local pid=$(cat "$PID_FILE")
        command -v pkill >/dev/null 2>&1 && pkill -P "$pid" 2>/dev/null
        kill "$pid" 2>/dev/null
        sleep 1
        is_running && kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
