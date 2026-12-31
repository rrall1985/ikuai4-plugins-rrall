#!/bin/bash /etc/ikcommon
PLUGIN_NAME="halink"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=18089; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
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
    local config_b64=$(base64 2>/dev/null < "$CONFIG_DIR/list.txt" | tr -d "\n")
    local log_b64=$({ if [ -f "$CONFIG_DIR/state.json" ]; then echo "== 最近状态 =="; cat "$CONFIG_DIR/state.json"; echo; else echo "尚未采集, 启动或点立即上报一次"; fi; echo ---; tail -n 30 "$LOG_FILE" 2>/dev/null; } | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

validate_config_file() {
    local line key val mqtt_enabled="" mqtt_host=""
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | tr -d '\r')
        case "$line" in ''|'#'*) continue;; *=*) ;; *) echo "配置行不合法(须 KEY=VALUE): $line"; return 1;; esac
        key=${line%%=*}; val=${line#*=}
        case "$key" in
            MQTT_ENABLED) case "$val" in yes|no) mqtt_enabled=$val;; *) echo "MQTT_ENABLED 须为 yes/no"; return 1;; esac ;;
            MQTT_HOST) mqtt_host=$val
                case "$val" in *[!A-Za-z0-9._-]*) echo "MQTT_HOST 只允许主机名/IP"; return 1;; esac ;;
            MQTT_PORT) case "$val" in ''|*[!0-9]*) echo "MQTT_PORT 不合法"; return 1;; esac
                [ "$val" -ge 1 ] && [ "$val" -le 65535 ] || { echo "MQTT_PORT 范围 1-65535"; return 1; } ;;
            MQTT_USER) case "$val" in *[[:space:]\'\"\;\$\`]*) echo "MQTT_USER 含非法字符"; return 1;; esac ;;
            MQTT_PASS) case "$val" in *[[:space:]\'\"\;\$\`]*) echo "MQTT_PASS 不能含空格/引号/分号/\$"; return 1;; esac ;;
            MQTT_TOPIC_PREFIX|DISCOVERY_PREFIX)
                case "$val" in ''|*[!A-Za-z0-9_/-]*|/*|*/) echo "$key 只允许字母数字_/- 且不能以/开头结尾"; return 1;; esac ;;
            DEVICE_NAME) case "$val" in ''|*[!A-Za-z0-9._\ -]*) echo "DEVICE_NAME 只允许英文/数字/._-和空格(HA 实体名)"; return 1;; esac ;;
            DEVICE_ID) case "$val" in ''|*[!A-Za-z0-9_-]*) echo "DEVICE_ID 只允许字母数字_-"; return 1;; esac ;;
            INTERVAL) case "$val" in ''|*[!0-9]*) echo "INTERVAL 须为整数秒"; return 1;; esac
                [ "$val" -ge 5 ] && [ "$val" -le 3600 ] || { echo "INTERVAL 范围 5-3600 秒"; return 1; } ;;
            IFACE) case "$val" in ''|*[!A-Za-z0-9._-]*) echo "IFACE 接口名不合法"; return 1;; esac ;;
            *) echo "不识别的配置键: $key"; return 1 ;;
        esac
    done < "$1"
    if [ "$mqtt_enabled" = "yes" ] && [ -z "$mqtt_host" ]; then
        echo "MQTT 已开启必须填 MQTT_HOST(HA 的 broker 地址)"
        return 1
    fi
    return 0
}

set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *[!A-Za-z0-9._-]*) echo "令牌只允许字母数字 . _ -"; return 1;; esac
    if [ -n "$opt" ] && [ "${#opt}" -lt 8 ]; then echo "令牌至少 8 位"; return 1; fi
    local _tmp=""
    if [ -n "${config_b64+x}" ]; then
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
update_now() {
    load_config
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT
    LAN_IP=$(lan_ip); export LAN_IP
    ( /bin/bash "$PLUGIN_DIR/script/daemon.sh" once ) </dev/null >>"$LOG_FILE" 2>&1 &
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
