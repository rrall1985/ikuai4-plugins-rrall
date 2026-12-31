#!/bin/bash /etc/ikcommon
PLUGIN_NAME="alist"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=5244; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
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
    local config_b64=$(base64 2>/dev/null < "$CONFIG_DIR/list.txt" | tr -d "\n")
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*|*"|"*|*"&"*|*">"*|*"<"*|*"("*|*")"*|*"\\"*) echo "参数含非法字符"; return 1;; esac
    if [ -n "$config_b64" ]; then
        mkdir -p "$CONFIG_DIR"
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.list.txt.tmp" 2>/dev/null || { echo "配置解码失败"; return 1; }
        mv "$CONFIG_DIR/.list.txt.tmp" "$CONFIG_DIR/list.txt"; chmod 600 "$CONFIG_DIR/list.txt"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}
start() {
    load_config
    is_running && return 0
    local LAN_IP=$(lan_ip)
    [ -n "$LAN_IP" ] || { echo "未找到 LAN 地址"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT LAN_IP
    mkdir -p "$CONFIG_DIR/data"
    CFG="$CONFIG_DIR/data/config.json"
    if [ -f "$CFG" ]; then
        sed -e "s/\"address\": *\"[^\"]*\"/\"address\": \"$LAN_IP\"/" \
            -e "s/\"http_port\": *[0-9-]*/\"http_port\": $PORT/" \
            -e "s/\"https_port\": *[0-9-]*/\"https_port\": -1/" \
            -e 's/"enable": *true/"enable": false/g' "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
    else
        printf '{"scheme":{"address":"%s","http_port":%s,"https_port":-1}}' "$LAN_IP" "$PORT" > "$CFG"
    fi
    chmod 600 "$CFG" 2>/dev/null
    ( exec "$PLUGIN_DIR/bin/alist" server --data "$CONFIG_DIR/data" $OPT ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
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
