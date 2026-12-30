#!/bin/bash /etc/ikcommon
PLUGIN_NAME="wol"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=18081; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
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
        mkdir -p "$CONFIG_DIR"
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.list.txt.tmp" 2>/dev/null || { echo "配置解码失败，未保存"; rm -f "$CONFIG_DIR/.list.txt.tmp"; return 1; }
        _tmp="$CONFIG_DIR/.list.txt.tmp" _ln=0 _err=""
        while read -r _name _mac _bcast _rest; do
            _ln=$((_ln+1))
            case "$_name" in ''|'#'*) continue;; esac
            _m=$(printf %s "$_mac" | tr -d ':-')
            case "$_m" in *[!0-9A-Fa-f]*|'') _err="第 $_ln 行 MAC 格式不对"; break;; esac
            [ "${#_m}" -eq 12 ] || { _err="第 $_ln 行 MAC 格式不对"; break; }
            if [ -n "$_bcast" ]; then
                printf %s "$_bcast" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || { _err="第 $_ln 行广播地址不是合法 IPv4"; break; }
            fi
            [ -z "$_rest" ] || { _err="第 $_ln 行多余字段（每行：名称 MAC 广播地址）"; break; }
        done < "$_tmp"
        [ -z "$_err" ] || { echo "$_err，未保存"; rm -f "$_tmp"; return 1; }
        mv "$_tmp" "$CONFIG_DIR/list.txt"; chmod 600 "$CONFIG_DIR/list.txt"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}
wake_one() { # mac bcast
    local mac=$(printf %s "$1" | tr -d ':-' | tr 'a-f' 'A-F') bcast=${2:-255.255.255.255}
    case "$mac" in *[!0-9A-F]*|'') return 1;; esac
    [ "${#mac}" -eq 12 ] || return 1
    case "$bcast" in *[!0-9.]*) return 1;; esac
    local hex="FFFFFFFFFFFF" i fmt=""
    for i in $(seq 1 16); do hex="$hex$mac"; done
    i=0
    while [ $i -lt ${#hex} ]; do fmt="$fmt\\x${hex:$i:2}"; i=$((i+2)); done
    local socat=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    if [ -x "$socat" ] && printf "$fmt" | "$socat" - "UDP-DATAGRAM:$bcast:9,broadcast" 2>/dev/null; then
        return 0
    fi
    printf "$fmt" | nc -u -b -w 1 "$bcast" 9 2>/dev/null
}
wake() {
    load_config
    mkdir -p "$LOG_DIR"
    if [ -n "$mac" ]; then
        wake_one "$mac" "$bcast" || { echo "MAC/广播地址不合法"; return 1; }
        echo "$(date '+%F %T') wake $mac ${bcast:-255.255.255.255}" >> "$LOG_FILE"
        return 0
    fi
    local n=0 name m b rest
    while read -r name m b rest; do
        case "$name" in ''|'#'*) continue;; esac
        wake_one "$m" "$b" && n=$((n+1))
    done < "$CONFIG_DIR/list.txt" 2>/dev/null
    echo "$(date '+%F %T') wakeall sent=$n" >> "$LOG_FILE"
    [ "$n" -gt 0 ] || { echo "设备列表为空或全部不合法"; return 1; }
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
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT LAN_IP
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
