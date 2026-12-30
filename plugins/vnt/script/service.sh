#!/bin/bash /etc/ikcommon
PLUGIN_NAME="vnt"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

load_config() {
    SERVER=
    NETWORK_CODE=
    PASSWORD=
    DEVICE_NAME=ikuai
    AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    cat > "$CONFIG_FILE" <<EOF
SERVER=$SERVER
NETWORK_CODE=$NETWORK_CODE
PASSWORD=$PASSWORD
DEVICE_NAME=$DEVICE_NAME
AUTOSTART=$AUTOSTART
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "vnt2_cli" "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local server=$SERVER
    local network_code=$NETWORK_CODE
    local password=$PASSWORD
    local device_name=$DEVICE_NAME
    local autostart=$AUTOSTART
    json_append __json_result__ running:str
    json_append __json_result__ server:str
    json_append __json_result__ network_code:str
    json_append __json_result__ password:str
    json_append __json_result__ device_name:str
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    return 0
}

set_config() {
    load_config
[ -n "$server" ] || { echo "请填写服务器地址"; return 1; }
    [ -n "$network_code" ] || { echo "请填写网络编号"; return 1; }

    SERVER=$server
    NETWORK_CODE=$network_code
    PASSWORD=$password
    DEVICE_NAME=$device_name
    AUTOSTART=$autostart
    save_config
    return 0
}

start() {
    load_config
    server=$SERVER
    network_code=$NETWORK_CODE
    password=$PASSWORD
    device_name=$DEVICE_NAME
    [ -n "$server" ] || { echo "请填写服务器地址"; return 1; }
    [ -n "$network_code" ] || { echo "请填写网络编号"; return 1; }
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/vnt2_cli" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    # daemon fully detached from the Action/call pipe
    ( if [ -n "$PASSWORD" ]; then
        "$PLUGIN_DIR/bin/vnt2_cli" -s "$SERVER" -n "$NETWORK_CODE" -p "$PASSWORD" --device-name "$DEVICE_NAME"
    else
        "$PLUGIN_DIR/bin/vnt2_cli" -s "$SERVER" -n "$NETWORK_CODE" --device-name "$DEVICE_NAME"
    fi ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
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
