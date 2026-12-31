#!/bin/bash /etc/ikcommon
PLUGIN_NAME="easytier"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "easytier-core" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }

load_config() {
    PORT=11010; AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf 'PORT=%s\nAUTOSTART=%s\n' "$PORT" "$AUTOSTART" > "$CONFIG_FILE"
    chmod 600 "$CONFIG_FILE"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART tproxy=${TPROXY:-no} extra=""
    local config_b64=$(base64 2>/dev/null < "$CONFIG_DIR/config.toml" | tr -d "\n")
    extra="监听端口见配置 listeners，RPC 127.0.0.1:15888"
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    json_append __json_result__ extra:str
    json_append __json_result__ tproxy:str
    json_append __json_result__ config_b64:str
    return 0
}

set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 0 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    if [ -n "$config_b64" ]; then
        mkdir -p "$CONFIG_DIR"
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.config.toml.tmp" 2>/dev/null || { echo "配置解码失败，未保存"; rm -f "$CONFIG_DIR/.config.toml.tmp"; return 1; }
        _tmp="$CONFIG_DIR/.config.toml.tmp"
        _nn=$(sed -n 's/^[[:space:]]*network_name[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$_tmp" | head -n1)
        [ -n "$_nn" ] || { echo "网络名 network_name 必填，未保存"; rm -f "$_tmp"; return 1; }
        [ "$_nn" != "change-me" ] || { echo "网络名不能还是默认 change-me，未保存"; rm -f "$_tmp"; return 1; }
        _ns=$(sed -n 's/^[[:space:]]*network_secret[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$_tmp" | head -n1)
        [ -n "$_ns" ] || { echo "网络密钥 network_secret 必填，未保存"; rm -f "$_tmp"; return 1; }
        [ "$_ns" != "change-me" ] || { echo "网络密钥不能还是默认 change-me，未保存"; rm -f "$_tmp"; return 1; }
        _lp=$(sed -n 's/.*listeners.*:\([0-9][0-9]*\)".*/\1/p' "$_tmp" | head -n1)
        case "$_lp" in ''|*[!0-9]*) echo "监听端口 listeners 必填，未保存"; rm -f "$_tmp"; return 1;; esac
        [ "$_lp" -ge 1024 ] && [ "$_lp" -le 65535 ] || { echo "监听端口须为 1024-65535，未保存"; rm -f "$_tmp"; return 1; }
        _bad=$(sed -n 's/^[[:space:]]*uri[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$_tmp" | grep -Ev '^(tcp|udp|ws|wss|quic|wg)://[A-Za-z0-9._-]+:[0-9]+$' | head -n1)
        [ -z "$_bad" ] || { echo "节点地址格式不对: $_bad，未保存"; rm -f "$_tmp"; return 1; }
        mv "$_tmp" "$CONFIG_DIR/config.toml"; chmod 600 "$CONFIG_DIR/config.toml"
    fi
    PORT=$port; AUTOSTART=$autostart
    save_config
    return 0
}
start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/easytier-core" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    "$PLUGIN_DIR/bin/easytier-core" -c "$CONFIG_DIR/config.toml" </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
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

