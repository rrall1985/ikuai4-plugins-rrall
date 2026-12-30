#!/bin/bash /etc/ikcommon
PLUGIN_NAME="frps"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

load_config() {
    PORT=7000; AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    cat > "$CONFIG_FILE" <<EOF
PORT=$PORT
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "frps" "/proc/$pid/cmdline" 2>/dev/null
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART
    local config_b64=$(base64 < "$CONFIG_DIR/frps.toml" 2>/dev/null | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    return 0
}

set_config() {
    # params: port autostart config_b64
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    if [ -n "$config_b64" ]; then
        mkdir -p "$CONFIG_DIR"
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.frps.toml.tmp" 2>/dev/null || { echo "配置解码失败，未保存"; rm -f "$CONFIG_DIR/.frps.toml.tmp"; return 1; }
        _tok=$(sed -n 's/^[[:space:]]*auth\.token[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$CONFIG_DIR/.frps.toml.tmp" | head -n1)
        [ -n "$_tok" ] || { echo "Token auth.token 必填，未保存"; rm -f "$CONFIG_DIR/.frps.toml.tmp"; return 1; }
        [ "$_tok" != "change-me" ] || { echo "Token 不能还是默认 change-me，未保存"; rm -f "$CONFIG_DIR/.frps.toml.tmp"; return 1; }
        _bp=$(sed -n 's/^[[:space:]]*bindPort[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' "$CONFIG_DIR/.frps.toml.tmp" | head -n1)
        case "$_bp" in ''|*[!0-9]*) echo "监听端口 bindPort 必填，未保存"; rm -f "$CONFIG_DIR/.frps.toml.tmp"; return 1;; esac
        [ "$_bp" -ge 1024 ] && [ "$_bp" -le 65535 ] || { echo "监听端口须为 1024-65535，未保存"; rm -f "$CONFIG_DIR/.frps.toml.tmp"; return 1; }
        "$PLUGIN_DIR/bin/frps" verify -c "$CONFIG_DIR/.frps.toml.tmp" >/dev/null 2>&1 || { echo "配置校验不通过，未保存"; rm -f "$CONFIG_DIR/.frps.toml.tmp"; return 1; }
        mv "$CONFIG_DIR/.frps.toml.tmp" "$CONFIG_DIR/frps.toml"; chmod 600 "$CONFIG_DIR/frps.toml"
    fi
    PORT=$port; AUTOSTART=$autostart
    save_config
    return 0
}

start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/frps" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    # daemon fully detached from the Action/call pipe
    "$PLUGIN_DIR/bin/frps" -c "$CONFIG_DIR/frps.toml" </dev/null >>"$LOG_FILE" 2>&1 &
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
