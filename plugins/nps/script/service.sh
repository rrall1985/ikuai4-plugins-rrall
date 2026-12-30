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
    BRIDGE_TYPE=tcp
    AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    printf "PORT=%s\nBRIDGE_PORT=%s\nBRIDGE_TYPE=%s\nWEB_USER='%s'\nWEB_PASS='%s'\nPUBLIC_VKEY='%s'\nAUTOSTART=%s\n" \
        "$PORT" "$BRIDGE_PORT" "$BRIDGE_TYPE" "$WEB_USER" "$WEB_PASS" "$PUBLIC_VKEY" "$AUTOSTART" > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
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
    local bridge_type=${BRIDGE_TYPE:-tcp}
    local autostart=$AUTOSTART
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ bridge_port:int
    json_append __json_result__ web_user:str
    json_append __json_result__ web_pass:str
    json_append __json_result__ public_vkey:str
    json_append __json_result__ bridge_type:str
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    return 0
}

set_config() {
    load_config
    bridge_type=${bridge_type:-tcp}
    case "$port" in ''|*[!0-9]*) echo "Web 端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "Web 端口须为 1024-65535"; return 1; }
    case "$bridge_port" in ''|*[!0-9]*) echo "桥接端口不合法"; return 1;; esac
    [ "$bridge_port" -ge 1024 ] && [ "$bridge_port" -le 65535 ] || { echo "桥接端口须为 1024-65535"; return 1; }
    [ "$port" != "$bridge_port" ] || { echo "Web 端口与桥接端口不能相同"; return 1; }
    case "$bridge_type" in tcp|kcp) ;; *) echo "桥接类型不合法"; return 1;; esac
    case "$web_user" in ''|*[!A-Za-z0-9._-]*) echo "Web 用户名不合法"; return 1;; esac
    [ -n "$web_pass" ] || { echo "请先设置 Web 管理密码"; return 1; }
    [ "${#web_pass}" -ge 6 ] || { echo "Web 密码至少 6 位"; return 1; }
    case "$web_pass" in *[!A-Za-z0-9._!@%^*+=:-]*) echo "Web 密码含非法字符（空格/引号/#等）"; return 1;; esac
    [ -n "$public_vkey" ] || { echo "请先设置 public_vkey"; return 1; }
    case "$public_vkey" in *[!A-Za-z0-9._-]*) echo "public_vkey 只允许字母数字 . _ -"; return 1;; esac
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac

    PORT=$port
    BRIDGE_PORT=$bridge_port
    WEB_USER=$web_user
    WEB_PASS=$web_pass
    PUBLIC_VKEY=$public_vkey
    BRIDGE_TYPE=$bridge_type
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
bridge_type=$BRIDGE_TYPE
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
