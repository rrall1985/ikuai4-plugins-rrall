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
    printf "PORT=%s\nAUTOSTART=%s\nOPT='%s'\n" "$PORT" "$AUTOSTART" "$OPT" > "$CONFIG_FILE.tmp.$$" && chmod 600 "$CONFIG_FILE.tmp.$$" && mv -f "$CONFIG_FILE.tmp.$$" "$CONFIG_FILE"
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

vv_port() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }
vv_int() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]; }
vv_host() { case "$1" in ''|*[!A-Za-z0-9._-]*) return 1;; *) return 0;; esac; }
vv_url() { case "$1" in http://*|https://*) ;; *) return 1;; esac; case "$1" in *[[:space:]\'\"\;\$\`]*) return 1;; *) return 0;; esac; }
vv_yesno() { case "$1" in yes|no) return 0;; *) return 1;; esac; }
vv_get() { grep "^$2=" "$1" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '\r'; }
vv_lines() { # KEY=VALUE plugins: reject malformed/duplicate-key lines, comments ok
    local line key dup
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | tr -d '\r')
        case "$line" in ''|'#'*) continue;; *=*) ;; *) echo "配置行不合法(须 KEY=VALUE): $line"; return 1;; esac
        key=${line%%=*}
        case "$key" in ''|*[!A-Z0-9_]*) echo "配置键不合法: $key"; return 1;; esac
    done < "$1"
    dup=$(grep -o '^[A-Z0-9_]*=' "$1" 2>/dev/null | sort | uniq -d | head -n1)
    [ -z "$dup" ] || { echo "配置键重复: ${dup%=}"; return 1; }
    return 0
}

validate_config_file() {
    vv_lines "$1" || return 1
    local v
    v=$(vv_get "$1" IFACES); [ -z "$v" ] || case "$v" in *[!A-Za-z0-9_.,-]*) echo "IFACES 接口列表不合法"; return 1;; esac
    v=$(vv_get "$1" PING_HOST); [ -z "$v" ] || vv_host "$v" || { echo "PING_HOST 不合法"; return 1; }
    v=$(vv_get "$1" DL_URL); [ -z "$v" ] || vv_url "$v" || { echo "DL_URL 须为 http(s) 地址"; return 1; }
    v=$(vv_get "$1" DL_MAX_SEC); [ -z "$v" ] || vv_int "$v" 3 60 || { echo "DL_MAX_SEC 范围 3-60"; return 1; }
    v=$(vv_get "$1" LOSS_MAX_PCT); [ -z "$v" ] || vv_int "$v" 0 100 || { echo "LOSS_MAX_PCT 范围 0-100"; return 1; }
    v=$(vv_get "$1" AUTO_SWITCH); [ -z "$v" ] || vv_yesno "$v" || { echo "AUTO_SWITCH 须为 yes/no"; return 1; }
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
    # 先全部校验(解码到临时文件), 任一失败不落盘
    local _tmp=""
    if [ -n "$config_b64" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        _tmp="$CONFIG_DIR/.list.txt.tmp.$$"
        printf %s "$config_b64" | base64 -d > "$_tmp" 2>/dev/null || { rm -f "$_tmp"; echo "配置解码失败"; return 1; }
        chmod 600 "$_tmp"
        validate_config_file "$_tmp" || { rm -f "$_tmp"; return 1; }
    fi
    [ -n "$_tmp" ] && mv -f "$_tmp" "$CONFIG_DIR/list.txt"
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
