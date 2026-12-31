#!/bin/bash /etc/ikcommon
PLUGIN_NAME="notify"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=18085; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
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
    local status_b64=$(cat "$CONFIG_DIR/status.txt" 2>/dev/null | base64 | tr -d "\n")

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
    case "$port" in ''|*[!0-9]*) echo "端口不合法，未保存"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口须为 1024-65535，未保存"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法，未保存"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*) echo "参数含非法字符，未保存"; return 1;; esac
    [ -n "$opt" ] || { echo "访问令牌必填，未保存"; return 1; }
    case "$opt" in *[!A-Za-z0-9._-]*) echo "令牌只允许字母数字 . _ -，未保存"; return 1;; esac
    [ "${#opt}" -ge 8 ] || { echo "令牌至少 8 位，未保存"; return 1; }
    if [ -n "$config_b64" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.list.txt.tmp" 2>/dev/null || { echo "配置解码失败，未保存"; rm -f "$CONFIG_DIR/.list.txt.tmp"; return 1; }
        _tmp="$CONFIG_DIR/.list.txt.tmp"
        _get() { grep "^$1=" "$_tmp" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '\r'; }
        _bark=$(_get BARK_URL); _wecom=$(_get WECOM_WEBHOOK); _tgt=$(_get TG_BOT_TOKEN); _tgc=$(_get TG_CHAT_ID)
        if [ -z "$_bark" ] && [ -z "$_wecom" ] && [ -z "$_tgt" ] && [ -z "$_tgc" ]; then
            echo "至少配置一个通知渠道，未保存"; rm -f "$_tmp"; return 1
        fi
        if [ -n "$_bark" ]; then
            printf %s "$_bark" | grep -Eq '^https?://[^/[:space:]]+/[^[:space:]]+$' || { echo "Bark URL 格式不对，未保存"; rm -f "$_tmp"; return 1; }
        fi
        if [ -n "$_wecom" ]; then
            printf %s "$_wecom" | grep -Eq '^https://[^[:space:]]+[?&]key=[^[:space:]]+$' || { echo "企业微信 Webhook 须为完整 https 地址且带 key=，未保存"; rm -f "$_tmp"; return 1; }
        fi
        if [ -n "$_tgt" ] || [ -n "$_tgc" ]; then
            printf %s "$_tgt" | grep -Eq '^[0-9]+:[A-Za-z0-9_-]+$' || { echo "TG Bot Token 格式不对，未保存"; rm -f "$_tmp"; return 1; }
            printf %s "$_tgc" | grep -Eq '^(-?[0-9]+|@[A-Za-z0-9_]+)$' || { echo "TG Chat ID 须为数字或 @频道名，未保存"; rm -f "$_tmp"; return 1; }
        fi
        for _k in PING_EXT PING_EXT2; do _v=$(_get $_k)
            case "$_v" in *[!A-Za-z0-9._-]*) echo "$_k 格式不对，未保存"; rm -f "$_tmp"; return 1;; esac; done
        _fc=$(_get FAIL_COUNT)
        case "$_fc" in ''|*[!0-9]*) [ -z "$_fc" ] || { echo "FAIL_COUNT 须为 1-10，未保存"; rm -f "$_tmp"; return 1; };; esac
        [ -z "$_fc" ] || { [ "$_fc" -ge 1 ] && [ "$_fc" -le 10 ]; } || { echo "FAIL_COUNT 须为 1-10，未保存"; rm -f "$_tmp"; return 1; }
        _tif=$(_get TRAFFIC_IFACE); _tmb=$(_get TRAFFIC_MBPS)
        case "$_tif" in *[!A-Za-z0-9._-]*) echo "TRAFFIC_IFACE 格式不对，未保存"; rm -f "$_tmp"; return 1;; esac
        case "$_tmb" in ''|*[!0-9]*) [ -z "$_tmb" ] || { echo "TRAFFIC_MBPS 须为整数(0=关)，未保存"; rm -f "$_tmp"; return 1; };; esac
        if [ -n "$_tmb" ] && [ "$_tmb" -gt 0 ] && [ -z "$_tif" ]; then echo "设流量阈值须填 TRAFFIC_IFACE，未保存"; rm -f "$_tmp"; return 1; fi
        _wp=$(_get WATCH_PLUGINS)
        case "$_wp" in *[!a-z0-9_,]*) echo "WATCH_PLUGINS 格式不对，未保存"; rm -f "$_tmp"; return 1;; esac
        _cs=$(_get CHECK_SEC)
        case "$_cs" in ''|*[!0-9]*) [ -z "$_cs" ] || { echo "CHECK_SEC 须为数字，未保存"; rm -f "$_tmp"; return 1; };; esac
        if [ -n "$_cs" ] && { [ "$_cs" -lt 10 ] || [ "$_cs" -gt 3600 ]; }; then
            echo "检测间隔 CHECK_SEC 须为 10-3600 秒，未保存"; rm -f "$_tmp"; return 1
        fi
        mv "$_tmp" "$CONFIG_DIR/list.txt"; chmod 600 "$CONFIG_DIR/list.txt"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}

test() {
    load_config; mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR EXT_PLUGIN_LOG_DIR
    . "$PLUGIN_DIR/script/lib.sh"
    send_notify "爱快通知中心测试" "测试发送 $(date '+%F %T'), 能看到这条说明渠道通" >> "$LOG_FILE" 2>&1 \
      || { echo "测试发送失败或未配置渠道, 见日志/状态"; return 1; }
    return 0
}
check() {
    load_config; mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR EXT_PLUGIN_LOG_DIR
    . "$PLUGIN_DIR/script/lib.sh"
    notify_check >/dev/null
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
    ( /bin/bash "$PLUGIN_DIR/script/daemon.sh" ) </dev/null >>"$LOG_FILE" 2>&1 &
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
