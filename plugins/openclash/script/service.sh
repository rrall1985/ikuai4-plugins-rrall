#!/bin/bash /etc/ikcommon
PLUGIN_NAME="openclash"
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "mihomo" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }

load_config() {
    PORT=7890; AUTOSTART=no; TPROXY=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf 'PORT=%s\nAUTOSTART=%s\nTPROXY=%s\n' "$PORT" "$AUTOSTART" "$TPROXY" > "$CONFIG_FILE"
    chmod 600 "$CONFIG_FILE"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART tproxy=${TPROXY:-no} extra=""
    local config_b64=$(base64 < "$CONFIG_DIR/config.yaml" 2>/dev/null | tr -d "\n")
    extra="混合端口 $PORT，面板 http://$ip:9090/ui（zashboard）"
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
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "${tproxy:-no}" in yes|no) ;; *) echo "透明代理参数不合法"; return 1;; esac
    if [ -n "$config_b64" ]; then
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.config.yaml.tmp" 2>/dev/null || { echo "配置解码失败"; return 1; }
        "$PLUGIN_DIR/bin/mihomo" -t -d "$CONFIG_DIR" -f "$CONFIG_DIR/.config.yaml.tmp" >/dev/null 2>&1 || { echo "mihomo 配置校验不通过，未保存"; rm -f "$CONFIG_DIR/.config.yaml.tmp"; return 1; }
        mv "$CONFIG_DIR/.config.yaml.tmp" "$CONFIG_DIR/config.yaml"; chmod 600 "$CONFIG_DIR/config.yaml"
    fi
    PORT=$port; AUTOSTART=$autostart; TPROXY=${tproxy:-no}
    save_config
    return 0
}

# Transparent proxy via iptables legacy TPROXY (iKuai has no nftables).
# Only LAN-originated TCP/UDP to non-local destinations is marked; mihomo
# itself runs as root so its own egress is excluded by uid-owner match on
# OUTPUT is not applicable to forwarded traffic, forwarded packets are the
# target here. Default OFF; user must opt in.
TPROXY_PORT=7893
tproxy_on() {
    modprobe xt_TPROXY 2>/dev/null; modprobe nf_tproxy_core 2>/dev/null
    ip rule add fwmark 0x1/0x1 table 100 2>/dev/null
    ip route add local 0.0.0.0/0 dev lo table 100 2>/dev/null
    iptables -t mangle -N IKOPENCLASH 2>/dev/null
    iptables -t mangle -F IKOPENCLASH 2>/dev/null
    # bypass private/reserved destinations
    for net in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4; do
        iptables -t mangle -A IKOPENCLASH -d "$net" -j RETURN 2>/dev/null
    done
    iptables -t mangle -A IKOPENCLASH -p tcp -j TPROXY --on-port "$TPROXY_PORT" --tproxy-mark 0x1/0x1 2>/dev/null
    iptables -t mangle -A IKOPENCLASH -p udp -j TPROXY --on-port "$TPROXY_PORT" --tproxy-mark 0x1/0x1 2>/dev/null
    iptables -t mangle -C PREROUTING -j IKOPENCLASH 2>/dev/null || iptables -t mangle -I PREROUTING -j IKOPENCLASH 2>/dev/null
}
tproxy_off() {
    iptables -t mangle -D PREROUTING -j IKOPENCLASH 2>/dev/null
    iptables -t mangle -F IKOPENCLASH 2>/dev/null
    iptables -t mangle -X IKOPENCLASH 2>/dev/null
    ip rule del fwmark 0x1/0x1 table 100 2>/dev/null
    ip route del local 0.0.0.0/0 dev lo table 100 2>/dev/null
}

start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/mihomo" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    ln -sfn "$PLUGIN_DIR/ui" "$CONFIG_DIR/ui"
    "$PLUGIN_DIR/bin/mihomo" -d "$CONFIG_DIR" -f "$CONFIG_DIR/config.yaml" </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    [ "$TPROXY" = "yes" ] && tproxy_on
    return 0
}
stop() {
    tproxy_off
    if is_running; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        sleep 1
        is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }

