#!/bin/bash /etc/ikcommon
PLUGIN_NAME="tailscale"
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "tailscaled" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }

load_config() {
    PORT=41641; AUTOSTART=no; AUTHKEY=""; HOSTNAME=ikuai; ACCEPT_ROUTES=no; ACCEPT_DNS=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nAUTHKEY='%s'\nHOSTNAME='%s'\nACCEPT_ROUTES=%s\nACCEPT_DNS=%s\n" \
        "$PORT" "$AUTOSTART" "$AUTHKEY" "$HOSTNAME" "$ACCEPT_ROUTES" "$ACCEPT_DNS" > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART authkey=$AUTHKEY hostname=${HOSTNAME:-ikuai} accept_routes=${ACCEPT_ROUTES:-no} accept_dns=${ACCEPT_DNS:-no} extra=""
    extra=$("$PLUGIN_DIR/bin/tailscale" --socket="$LOG_DIR/tailscaled.sock" status --json 2>/dev/null | grep -o '"BackendState": *"[^"]*"' | head -1)
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    json_append __json_result__ extra:str
    json_append __json_result__ authkey:str
    json_append __json_result__ hostname:str
    json_append __json_result__ accept_routes:str
    json_append __json_result__ accept_dns:str

    return 0
}

set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "${accept_routes:-no}" in yes|no) ;; *) echo "接受路由参数不合法"; return 1;; esac
    case "${accept_dns:-no}" in yes|no) ;; *) echo "接受 DNS 参数不合法"; return 1;; esac
    case "${hostname:-ikuai}" in ''|*[!A-Za-z0-9-]*) echo "设备名只允许字母数字 -"; return 1;; esac
    if [ -n "$authkey" ]; then
        case "$authkey" in tskey-*) ;; *) echo "Auth Key 应以 tskey- 开头（或留空）"; return 1;; esac
        case "$authkey" in *[!A-Za-z0-9._-]*) echo "Auth Key 含非法字符"; return 1;; esac
    fi
    PORT=$port; AUTOSTART=$autostart; AUTHKEY=$authkey
    HOSTNAME=${hostname:-ikuai}; ACCEPT_ROUTES=${accept_routes:-no}; ACCEPT_DNS=${accept_dns:-no}
    save_config
    return 0
}
start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/tailscaled" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR/state"
    "$PLUGIN_DIR/bin/tailscaled" --state="$CONFIG_DIR/state/tailscaled.state" --socket="$LOG_DIR/tailscaled.sock" --port="$PORT" --tun=tailscale0 </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    # apply form switches on every start (also when already logged in)
    local ar=false ad=false
    [ "$ACCEPT_ROUTES" = "yes" ] && ar=true
    [ "$ACCEPT_DNS" = "yes" ] && ad=true
    if [ -n "$AUTHKEY" ]; then
        "$PLUGIN_DIR/bin/tailscale" --socket="$LOG_DIR/tailscaled.sock" up --authkey="$AUTHKEY" --hostname="${HOSTNAME:-ikuai}" --accept-routes=$ar --accept-dns=$ad </dev/null >>"$LOG_FILE" 2>&1 &
    else
        "$PLUGIN_DIR/bin/tailscale" --socket="$LOG_DIR/tailscaled.sock" up --hostname="${HOSTNAME:-ikuai}" --accept-routes=$ar --accept-dns=$ad </dev/null >>"$LOG_FILE" 2>&1 &
    fi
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

