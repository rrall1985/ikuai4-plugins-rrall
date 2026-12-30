#!/bin/bash /etc/ikcommon
PLUGIN_NAME="nps"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

load_config() {
    PORT=18080
    BRIDGE_PORT=8024
    WEB_USER=admin
    WEB_PASS=
    PUBLIC_VKEY=
    AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    cat > "$CONFIG_FILE" <<EOF
PORT=$PORT
BRIDGE_PORT=$BRIDGE_PORT
WEB_USER=$WEB_USER
WEB_PASS=$WEB_PASS
PUBLIC_VKEY=$PUBLIC_VKEY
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "nps" "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT
    local bridge_port=$BRIDGE_PORT
    local web_user=$WEB_USER
    local web_pass=$WEB_PASS
    local public_vkey=$PUBLIC_VKEY
    local autostart=$AUTOSTART
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ bridge_port:int
    json_append __json_result__ web_user:str
    json_append __json_result__ web_pass:str
    json_append __json_result__ public_vkey:str
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    return 0
}

set_config() {
    load_config
case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    case "$bridge_port" in ''|*[!0-9]*) echo "桥接端口不合法"; return 1;; esac
    [ -n "$web_pass" ] || { echo "请先设置 Web 管理密码"; return 1; }
    [ -n "$public_vkey" ] || { echo "请先设置 public_vkey"; return 1; }

    PORT=$port
    BRIDGE_PORT=$bridge_port
    WEB_USER=$web_user
    WEB_PASS=$web_pass
    PUBLIC_VKEY=$public_vkey
    AUTOSTART=$autostart
    save_config
    return 0
}

start() {
    load_config
    port=$PORT
    bridge_port=$BRIDGE_PORT
    web_user=$WEB_USER
    web_pass=$WEB_PASS
    public_vkey=$PUBLIC_VKEY
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    case "$bridge_port" in ''|*[!0-9]*) echo "桥接端口不合法"; return 1;; esac
    [ -n "$web_pass" ] || { echo "请先设置 Web 管理密码"; return 1; }
    [ -n "$public_vkey" ] || { echo "请先设置 public_vkey"; return 1; }
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/nps" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    # daemon fully detached from the Action/call pipe
    ( mkdir -p "$CONFIG_DIR/conf"
    for f in tasks.json clients.json hosts.json server.key server.pem; do
        [ -f "$CONFIG_DIR/conf/$f" ] || cp -f "$PLUGIN_DIR/bin/conf-default/$f" "$CONFIG_DIR/conf/$f" 2>/dev/null
    done
    cat > "$CONFIG_DIR/conf/nps.conf" <<EOF_NPS
appname = nps
runmode = pro
http_proxy_ip=0.0.0.0
#http_proxy_port=80
#https_proxy_port=443
https_just_proxy=true
https_default_cert_file=conf/server.pem
https_default_key_file=conf/server.key
bridge_type=tcp
bridge_port=$BRIDGE_PORT
bridge_ip=0.0.0.0
public_vkey=$PUBLIC_VKEY
log_level=4
web_host=
web_username=$WEB_USER
web_password=$WEB_PASS
web_port=$PORT
web_ip=0.0.0.0
web_base_url=
web_open_ssl=false
web_cert_file=conf/server.pem
web_key_file=conf/server.key
auth_crypt_key=1234567812345678
allow_user_login=false
allow_user_register=false
EOF_NPS
    chmod 600 "$CONFIG_DIR/conf/nps.conf"
    rm -rf "$PLUGIN_DIR/bin/conf"
    ln -s "$CONFIG_DIR/conf" "$PLUGIN_DIR/bin/conf"
    cd "$PLUGIN_DIR/bin" && ./nps ) </dev/null >>"$LOG_FILE" 2>&1 &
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
