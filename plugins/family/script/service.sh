#!/bin/bash /etc/ikcommon
PLUGIN_NAME="family"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=0; AUTOSTART=no; OPT="lan1"; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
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
    local log_b64=$({ echo "--- 封禁链 FAMILY_RRALL ---"; iptables -L FAMILY_RRALL -n 2>/dev/null || echo "(无链, 未应用或当前无封禁规则)"; echo "--- tc ($OPT) ---"; tc qdisc show dev "$OPT" 2>/dev/null; tc class show dev "$OPT" 2>/dev/null | head -n 20; echo "--- 日志 ---"; tail -n 30 "$LOG_FILE" 2>/dev/null; } | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

validate_list() { # $1=file; 与 apply.sh 同规则严格校验，失败 echo 原因 return 1（不落盘）
    local line name mac ip wins rate rest w s e sh sm eh em oldifs
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | sed 's/\r$//')
        set -f; set -- $line; set +f
        name=${1:-}
        case "$name" in ''|'#'*) continue;; esac
        mac=${2:-}; ip=${3:-}; wins=${4:-}; rate=${5:--}; rest=${6:-}
        [ -n "$mac" ] && [ -n "$ip" ] && [ -n "$wins" ] \
            || { echo "$name: 字段不足（需 名称 MAC IP 时段 限速）"; return 1; }
        [ -z "$rest" ] || { echo "$name: 字段过多（名称不能含空格）"; return 1; }
        if [ "$mac" != "-" ]; then
            printf %s "$mac" | grep -qiE '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' \
                || { echo "$name: MAC 不合法 $mac"; return 1; }
        fi
        if [ "$ip" != "-" ]; then
            printf %s "$ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' \
                || { echo "$name: IP 不合法 $ip"; return 1; }
            oldifs=$IFS; IFS=.; set -- $ip; IFS=$oldifs
            for w in "$@"; do [ "$w" -le 255 ] || { echo "$name: IP 不合法 $ip"; return 1; }; done
        fi
        [ "$mac" = "-" ] && [ "$ip" = "-" ] \
            && { echo "$name: MAC 与 IP 不能同时为 -"; return 1; }
        if [ "$wins" != "-" ]; then
            oldifs=$IFS; IFS=,
            for w in $wins; do
                IFS=$oldifs
                case "$w" in *-*) ;; *) echo "$name: 时段不合法 $wins"; return 1;; esac
                s=${w%%-*}; e=${w##*-}
                sh=${s%%:*}; sm=${s##*:}; eh=${e%%:*}; em=${e##*:}
                case "$sh$sm$eh$em" in *[!0-9]*|'')
                    echo "$name: 时段不合法 $wins"; return 1;; esac
                [ "${#sh}" -eq 2 ] && [ "${#sm}" -eq 2 ] && [ "${#eh}" -eq 2 ] && [ "${#em}" -eq 2 ] \
                    || { echo "$name: 时段须为 HH:MM-HH:MM: $wins"; return 1; }
                [ "$((10#$sh))" -le 23 ] && [ "$((10#$sm))" -le 59 ] \
                    && [ "$((10#$eh))" -le 23 ] && [ "$((10#$em))" -le 59 ] \
                    || { echo "$name: 时段不合法 $wins"; return 1; }
                [ "$s" != "$e" ] || { echo "$name: 封禁开始与结束不能相同"; return 1; }
                IFS=,
            done
            IFS=$oldifs
        fi
        case "$rate" in
            -|0) ;;
            *[!0-9]*) echo "$name: 限速须为整数 Kbps"; return 1;;
            *) [ "$rate" -le 1000000 ] || { echo "$name: 限速过大（上限 1000000 Kbps）"; return 1; }
               [ "$ip" != "-" ] || { echo "$name: 限速需要填 IP"; return 1; };;
        esac
    done < "$1"
    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*) echo "参数含非法字符"; return 1;; esac
    case "$opt" in ''|*[!A-Za-z0-9._-]*) echo "LAN 接口名不合法"; return 1;; esac
    [ "${#opt}" -le 15 ] || { echo "LAN 接口名过长"; return 1; }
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
apply_now() {
    load_config
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR OPT
    /bin/bash "$PLUGIN_DIR/script/apply.sh" apply >>"$LOG_FILE" 2>&1
    return $?
}
clear_rules() {
    load_config
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR OPT
    /bin/bash "$PLUGIN_DIR/script/apply.sh" clear >>"$LOG_FILE" 2>&1
    return $?
}
start() {
    load_config
    is_running && return 0
    grep -qvE '^[[:space:]]*(#|$)' "$CONFIG_DIR/list.txt" 2>/dev/null || { echo "请先填写设备列表并保存"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT
    ( /bin/bash "$PLUGIN_DIR/script/apply.sh" daemon ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    return 0
}
stop() {
    if is_running; then
        local pid=$(cat "$PID_FILE")
        kill "$pid" 2>/dev/null
        sleep 1
        is_running && kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    load_config
    export PLUGIN_DIR CONFIG_DIR LOG_DIR OPT
    /bin/bash "$PLUGIN_DIR/script/apply.sh" clear >>"$LOG_FILE" 2>&1
    return 0
}
restart() { stop; start; }
