#!/bin/bash /etc/ikcommon
PLUGIN_NAME="vidblock"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=0; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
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
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

validate_list() { # $1=file; 校验失败 echo 原因并 return 1（不落盘）
    local n=0 line dom
    while IFS= read -r line || [ -n "$line" ]; do
        dom=$(printf %s "$line" | sed 's/\r$//;s/^[[:space:]]*//;s/[[:space:]]*$//')
        case "$dom" in ''|'#'*) continue;; esac
        n=$((n+1))
        [ $n -le 200 ] || { echo "域名最多 200 个"; return 1; }
        case "$dom" in *'*'*) echo "不支持泛域名 $dom，请填具体域名"; return 1;; esac
        printf %s "$dom" | grep -qiE '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$' \
            || { echo "域名格式错误: $dom（只填域名，不带 http://、端口、路径）"; return 1; }
    done < "$1"
    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*) echo "参数含非法字符"; return 1;; esac
    if [ -n "${config_b64+x}" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.list.txt.tmp" 2>/dev/null || { rm -f "$CONFIG_DIR/.list.txt.tmp"; echo "配置解码失败"; return 1; }
        chmod 600 "$CONFIG_DIR/.list.txt.tmp"
        local verr
        verr=$(validate_list "$CONFIG_DIR/.list.txt.tmp") || { rm -f "$CONFIG_DIR/.list.txt.tmp"; echo "${verr:-配置校验失败}"; return 1; }
        mv -f "$CONFIG_DIR/.list.txt.tmp" "$CONFIG_DIR/list.txt"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}
start() {
    load_config
    is_running && return 0
    :
    local LAN_IP=$(lan_ip)
    [ -n "$LAN_IP" ] || { echo "未找到 LAN 地址"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT LAN_IP
    ( "$PLUGIN_DIR/script/apply.sh" start; while true; do sleep 3600; done ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    return 0
}
stop() {
    [ -x "$PLUGIN_DIR/script/apply.sh" ] && "$PLUGIN_DIR/script/apply.sh" stop >/dev/null 2>&1
    if is_running; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        sleep 1
        is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
