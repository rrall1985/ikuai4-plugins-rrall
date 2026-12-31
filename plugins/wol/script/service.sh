#!/bin/bash /etc/ikcommon
PLUGIN_NAME="wol"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
BEMFA_PID_FILE="$LOG_DIR/$PLUGIN_NAME-bemfa.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
[ -f "$PLUGIN_DIR/script/lib.sh" ] && . "$PLUGIN_DIR/script/lib.sh"
load_config() {
    PORT=18081; AUTOSTART=no; OPT=""
    WECOM_ENABLED=no; WECOM_WEBHOOK=""; WECOM_NOTIFY=yes
    BEMFA_ENABLED=no; BEMFA_UID=""; BEMFA_TOPIC=""; BEMFA_DEVICE=""
    BEMFA_HOST=bemfa.com; BEMFA_PORT=9501
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nOPT='%s'\nWECOM_ENABLED=%s\nWECOM_WEBHOOK='%s'\nWECOM_NOTIFY=%s\nBEMFA_ENABLED=%s\nBEMFA_UID='%s'\nBEMFA_TOPIC='%s'\nBEMFA_DEVICE='%s'\nBEMFA_HOST='%s'\nBEMFA_PORT=%s\n" \
        "$PORT" "$AUTOSTART" "$OPT" \
        "$WECOM_ENABLED" "$WECOM_WEBHOOK" "$WECOM_NOTIFY" \
        "$BEMFA_ENABLED" "$BEMFA_UID" "$BEMFA_TOPIC" "$BEMFA_DEVICE" \
        "$BEMFA_HOST" "$BEMFA_PORT" > "$CONFIG_FILE.tmp.$$" \
        && chmod 600 "$CONFIG_FILE.tmp.$$" && mv -f "$CONFIG_FILE.tmp.$$" "$CONFIG_FILE"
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
bemfa_running() {
    [ -f "$BEMFA_PID_FILE" ] || return 1
    local pid=$(cat "$BEMFA_PID_FILE" 2>/dev/null)
    case "$pid" in ''|*[!0-9]*) return 1;; esac
    kill -0 "$pid" 2>/dev/null || return 1
    if [ -r "/proc/$pid/cmdline" ]; then
        tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "bemfa\.sh" || return 1
    fi
    return 0
}
show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip) bemfa_state=no
    is_running && running=yes
    bemfa_running && bemfa_state=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local wecom_enabled=$WECOM_ENABLED wecom_webhook=$WECOM_WEBHOOK wecom_notify=$WECOM_NOTIFY
    local bemfa_enabled=$BEMFA_ENABLED bemfa_uid=$BEMFA_UID bemfa_topic=$BEMFA_TOPIC
    local bemfa_device=$BEMFA_DEVICE bemfa_host=$BEMFA_HOST bemfa_port=$BEMFA_PORT
    local config_b64=$(base64 2>/dev/null < "$CONFIG_DIR/list.txt" | tr -d "\n")
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    json_append __json_result__ wecom_enabled:str
    json_append __json_result__ wecom_webhook:str
    json_append __json_result__ wecom_notify:str
    json_append __json_result__ bemfa_enabled:str
    json_append __json_result__ bemfa_running:str
    json_append __json_result__ bemfa_uid:str
    json_append __json_result__ bemfa_topic:str
    json_append __json_result__ bemfa_device:str
    json_append __json_result__ bemfa_host:str
    json_append __json_result__ bemfa_port:int
    return 0
}
set_config() {
    load_config
    # Fields absent from an older cached page keep their saved values;
    # fields sent empty are cleared on purpose.
    wecom_enabled=${wecom_enabled-$WECOM_ENABLED}
    wecom_webhook=${wecom_webhook-$WECOM_WEBHOOK}
    wecom_notify=${wecom_notify-$WECOM_NOTIFY}
    bemfa_enabled=${bemfa_enabled-$BEMFA_ENABLED}
    bemfa_uid=${bemfa_uid-$BEMFA_UID}
    bemfa_topic=${bemfa_topic-$BEMFA_TOPIC}
    bemfa_device=${bemfa_device-$BEMFA_DEVICE}
    bemfa_host=${bemfa_host-$BEMFA_HOST}
    bemfa_port=${bemfa_port-$BEMFA_PORT}
    case "$port" in ''|*[!0-9]*) echo "端口不合法，未保存"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口须为 1024-65535，未保存"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法，未保存"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*) echo "参数含非法字符，未保存"; return 1;; esac
    [ -n "$opt" ] || { echo "访问令牌必填，未保存"; return 1; }
    case "$opt" in *[!A-Za-z0-9._-]*) echo "令牌只允许字母数字 . _ -，未保存"; return 1;; esac
    [ "${#opt}" -ge 8 ] || { echo "令牌至少 8 位，未保存"; return 1; }
    case "$wecom_enabled" in yes|no) ;; *) echo "企业微信开关不合法，未保存"; return 1;; esac
    case "$wecom_notify" in yes|no) ;; *) echo "企业微信通知开关不合法，未保存"; return 1;; esac
    if [ -n "$wecom_webhook" ]; then
        printf %s "$wecom_webhook" | grep -Eq '^https://[^[:space:]]+[?&]key=[^[:space:]]+$' \
            || { echo "企业微信 Webhook 须为完整 https 地址且带 key= 参数，未保存"; return 1; }
        case "$wecom_webhook" in *"'"*|*";"*|*"\$"*|*'`'*|*'"'*) echo "企业微信 Webhook 含非法字符，未保存"; return 1;; esac
    fi
    if [ "$wecom_enabled" = "yes" ] && [ -z "$wecom_webhook" ]; then
        echo "开启企业微信入口须填写群机器人 Webhook 地址，未保存"; return 1
    fi
    case "$bemfa_enabled" in yes|no) ;; *) echo "巴法云开关不合法，未保存"; return 1;; esac
    case "$bemfa_uid" in *[!A-Za-z0-9_-]*) echo "巴法云私钥只允许字母数字 _ -，未保存"; return 1;; esac
    case "$bemfa_topic" in *[!A-Za-z0-9_-]*) echo "巴法云主题只允许字母数字 _ -，未保存"; return 1;; esac
    case "$bemfa_device" in *"'"*|*";"*|*"\$"*|*'`'*|*[[:space:]]*) echo "巴法云默认设备名不能含空格或特殊字符，未保存"; return 1;; esac
    case "$bemfa_host" in ''|*[!A-Za-z0-9._-]*) echo "巴法云服务器地址不合法，未保存"; return 1;; esac
    case "$bemfa_port" in ''|*[!0-9]*) echo "巴法云端口不合法，未保存"; return 1;; esac
    [ "$bemfa_port" -ge 1 ] && [ "$bemfa_port" -le 65535 ] || { echo "巴法云端口须为 1-65535，未保存"; return 1; }
    if [ "$bemfa_enabled" = "yes" ]; then
        [ "${#bemfa_uid}" -ge 8 ] || { echo "开启巴法云须填写私钥（至少 8 位），未保存"; return 1; }
        [ -n "$bemfa_topic" ] || { echo "开启巴法云须填写主题，未保存"; return 1; }
    fi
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
    WECOM_ENABLED=$wecom_enabled; WECOM_WEBHOOK=$wecom_webhook; WECOM_NOTIFY=$wecom_notify
    BEMFA_ENABLED=$bemfa_enabled; BEMFA_UID=$bemfa_uid; BEMFA_TOPIC=$bemfa_topic
    BEMFA_DEVICE=$bemfa_device; BEMFA_HOST=$bemfa_host; BEMFA_PORT=$bemfa_port
    save_config
    return 0
}
wake() {
    load_config
    mkdir -p "$LOG_DIR"
    if [ -n "$mac" ]; then
        wake_one "$mac" "$bcast" || { echo "MAC/广播地址不合法"; return 1; }
        echo "$(date '+%F %T') wake $mac ${bcast:-255.255.255.255}" >> "$LOG_FILE"
        maybe_notify "已发送唤醒包: $mac
时间: $(date '+%F %T')"
        return 0
    fi
    local n=$(wake_all)
    echo "$(date '+%F %T') wakeall sent=$n" >> "$LOG_FILE"
    [ "$n" -gt 0 ] || { echo "设备列表为空或全部不合法"; return 1; }
    maybe_notify "已唤醒全部 $n 台设备
时间: $(date '+%F %T')"
    return 0
}
test_wecom() {
    load_config
    mkdir -p "$LOG_DIR"
    [ "$WECOM_ENABLED" = "yes" ] || { echo "企业微信入口未开启，请先打开开关并保存"; return 1; }
    [ -n "$WECOM_WEBHOOK" ] || { echo "未填写企业微信群机器人 Webhook"; return 1; }
    if wecom_notify "网络唤醒" "企业微信机器人测试消息，收到即配置正确。
时间: $(date '+%F %T')"; then
        return 0
    fi
    echo "企业微信推送失败，见日志（Webhook 地址/网络）"
    return 1
}
start_bemfa() {
    [ "$BEMFA_ENABLED" = "yes" ] || return 0
    bemfa_running && return 0
    [ -n "$BEMFA_UID" ] && [ -n "$BEMFA_TOPIC" ] || { echo "巴法云已开启但私钥/主题未填"; return 1; }
    chmod +x "$PLUGIN_DIR/script/bemfa.sh" "$PLUGIN_DIR/script/mqtt_session.sh" 2>/dev/null
    export PLUGIN_DIR CONFIG_DIR LOG_DIR
    if command -v setsid >/dev/null 2>&1; then
        setsid "$PLUGIN_DIR/script/bemfa.sh" </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- &
    else
        "$PLUGIN_DIR/script/bemfa.sh" </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- &
    fi
    echo $! > "$BEMFA_PID_FILE"
    sleep 1
    if ! bemfa_running; then
        # setsid may fork: $! is then not the daemon; look it up by name
        local pid=$(pgrep -f "wol/script/bemfa\.sh" 2>/dev/null | head -n 1)
        case "$pid" in ''|*[!0-9]*) echo "巴法云守护启动失败，见日志 $LOG_FILE"; return 1;; esac
        echo "$pid" > "$BEMFA_PID_FILE"
    fi
    return 0
}
stop_bemfa() {
    if bemfa_running; then
        local pid=$(cat "$BEMFA_PID_FILE")
        kill "$pid" 2>/dev/null
        sleep 1
        bemfa_running && kill -9 "$pid" 2>/dev/null
        command -v pkill >/dev/null 2>&1 && pkill -f "wol/script/mqtt_session\.sh" 2>/dev/null
    fi
    rm -f "$BEMFA_PID_FILE"
    return 0
}
start() {
    load_config
    [ -n "$OPT" ] || { echo "请先填写访问令牌 Token 并保存"; return 1; }
    local LAN_IP=$(lan_ip)
    [ -n "$LAN_IP" ] || { echo "未找到 LAN 地址"; return 1; }
    local SOCAT=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    [ -x "$SOCAT" ] || { echo "未找到 socat"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    if ! is_running; then
        export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT LAN_IP
        ( "$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" "EXEC:$PLUGIN_DIR/script/handler.sh" ) </dev/null >>"$LOG_FILE" 2>&1 &
        echo $! > "$PID_FILE"
        sleep 1
        is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    fi
    start_bemfa
}
stop() {
    load_config
    stop_bemfa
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
