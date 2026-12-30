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
    PORT=7890; PANEL_PORT=9090; AUTOSTART=no; TPROXY=no; TPROXY_PORT=7893; UI=zashboard
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf 'PORT=%s\nPANEL_PORT=%s\nAUTOSTART=%s\nTPROXY=%s\nTPROXY_PORT=%s\nUI=%s\n' \
        "$PORT" "$PANEL_PORT" "$AUTOSTART" "$TPROXY" "$TPROXY_PORT" "$UI" > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
}
# top-level scalar from config.yaml: yaml_get <key> <file>
yaml_get() {
    sed -n "s/^$1:[[:space:]]*//p" "$2" 2>/dev/null | head -1 | sed "s/[[:space:]#].*$//;s/^'//;s/'$//;s/^\"//;s/\"$//"
}
valid_port() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge 1024 ] && [ "$1" -le 65535 ]; }

__show_data() {
    load_config
    local running=no ip=$(lan_ip) cfg="$CONFIG_DIR/config.yaml"
    is_running && running=yes
    local port=$PORT panel_port=$PANEL_PORT autostart=$AUTOSTART tproxy=${TPROXY:-no} tproxy_port=${TPROXY_PORT:-7893} ui=${UI:-zashboard} extra=""
    local mode=rule allow_lan=yes secret=""
    if [ -f "$cfg" ]; then
        local v
        v=$(yaml_get mixed-port "$cfg"); valid_port "$v" && port=$v
        v=$(sed -n 's/^external-controller:[[:space:]]*[^:]*:\([0-9][0-9]*\).*/\1/p' "$cfg" | head -1)
        valid_port "$v" && panel_port=$v
        v=$(yaml_get mode "$cfg"); case "$v" in rule|global|direct) mode=$v;; esac
        v=$(yaml_get allow-lan "$cfg"); case "$v" in true) allow_lan=yes;; false) allow_lan=no;; esac
        secret=$(yaml_get secret "$cfg")
        v=$(yaml_get tproxy-port "$cfg"); valid_port "$v" && tproxy_port=$v
    fi
    local config_b64=$(base64 < "$cfg" 2>/dev/null | tr -d "\n")
    extra="混合端口 $port，面板 http://$ip:$panel_port/ui（$ui）"
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ panel_port:int
    json_append __json_result__ mode:str
    json_append __json_result__ allow_lan:str
    json_append __json_result__ secret:str
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    json_append __json_result__ extra:str
    json_append __json_result__ tproxy:str
    json_append __json_result__ tproxy_port:int
    json_append __json_result__ ui:str
    json_append __json_result__ config_b64:str
    return 0
}

# Apply form fields onto YAML file $1 (in place, tmp file only).
apply_form() {
    local f=$1
    if grep -q '^mixed-port:' "$f"; then sed -i "s/^mixed-port:.*/mixed-port: $port/" "$f";
    else sed -i "1i mixed-port: $port" "$f"; fi
    if grep -q '^mode:' "$f"; then sed -i "s/^mode:.*/mode: $mode/" "$f";
    else printf 'mode: %s\n' "$mode" >> "$f"; fi
    local al=true; [ "$allow_lan" = "no" ] && al=false
    if grep -q '^allow-lan:' "$f"; then sed -i "s/^allow-lan:.*/allow-lan: $al/" "$f";
    else printf 'allow-lan: %s\n' "$al" >> "$f"; fi
    if grep -q '^external-controller:' "$f"; then
        sed -i "s|^\(external-controller:[[:space:]]*[^:]*:\)[0-9][0-9]*|\1$panel_port|" "$f"
        grep -q "^external-controller:.*:$panel_port" "$f" || \
            sed -i "s|^external-controller:.*|external-controller: 0.0.0.0:$panel_port|" "$f"
    else
        printf 'external-controller: 0.0.0.0:%s\n' "$panel_port" >> "$f"
    fi
    grep -q '^external-ui:' "$f" || printf 'external-ui: ui\n' >> "$f"
    sed -i '/^#\{0,1\}[[:space:]]*secret:/d' "$f"
    if [ -n "$secret" ]; then
        awk -v s="secret: $secret" '{print} /^external-controller:/{print s}' "$f" > "$f.awk" && mv "$f.awk" "$f"
    fi
    if [ "$tproxy" = "yes" ] || grep -q '^tproxy-port:' "$f"; then
        if grep -q '^tproxy-port:' "$f"; then sed -i "s/^tproxy-port:.*/tproxy-port: $tproxy_port/" "$f";
        else printf 'tproxy-port: %s\n' "$tproxy_port" >> "$f"; fi
    fi
}

set_config() {
    load_config
    panel_port=${panel_port:-$PANEL_PORT}; mode=${mode:-rule}; allow_lan=${allow_lan:-yes}
    tproxy=${tproxy:-no}; tproxy_port=${tproxy_port:-7893}; secret=${secret:-}
    valid_port "$port" || { echo "混合端口不合法（1024-65535）"; return 1; }
    valid_port "$panel_port" || { echo "面板端口不合法（1024-65535）"; return 1; }
    [ "$port" != "$panel_port" ] || { echo "混合端口与面板端口不能相同"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "${ui:-$UI}" in zashboard|metacubexd|yacd) ;; *) echo "面板 UI 不合法"; return 1;; esac
    case "$mode" in rule|global|direct) ;; *) echo "运行模式不合法"; return 1;; esac
    case "$allow_lan" in yes|no) ;; *) echo "allow-lan 参数不合法"; return 1;; esac
    case "$tproxy" in yes|no) ;; *) echo "透明代理参数不合法"; return 1;; esac
    valid_port "$tproxy_port" || { echo "透明代理端口不合法（1024-65535）"; return 1; }
    if [ "$tproxy" = "yes" ]; then
        [ "$tproxy_port" != "$port" ] && [ "$tproxy_port" != "$panel_port" ] || \
            { echo "透明代理端口不能与混合/面板端口相同"; return 1; }
    fi
    case "$secret" in *[!A-Za-z0-9._-]*) echo "secret 只允许字母数字 . _ -"; return 1;; esac
    if [ -n "$secret" ] && [ "${#secret}" -lt 8 ]; then echo "secret 至少 8 位（或留空不设）"; return 1; fi
    [ -n "$config_b64" ] || { echo "配置文本为空，未保存"; return 1; }
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"; umask 077
    local tmp="$CONFIG_DIR/.config.yaml.tmp"
    printf %s "$config_b64" | base64 -d > "$tmp" 2>/dev/null || { echo "配置解码失败，未保存"; rm -f "$tmp"; return 1; }
    [ -s "$tmp" ] || { echo "配置文本为空，未保存"; rm -f "$tmp"; return 1; }
    apply_form "$tmp"
    if [ -x "$PLUGIN_DIR/bin/mihomo" ]; then
        "$PLUGIN_DIR/bin/mihomo" -t -d "$CONFIG_DIR" -f "$tmp" >"$LOG_DIR/check.log" 2>&1 || \
            { echo "mihomo 配置校验不通过，未保存（详情见日志目录 check.log）"; rm -f "$tmp"; return 1; }
    fi
    chmod 600 "$tmp" && mv "$tmp" "$CONFIG_DIR/config.yaml" || return 1
    PORT=$port; PANEL_PORT=$panel_port; AUTOSTART=$autostart; TPROXY=$tproxy; TPROXY_PORT=$tproxy_port; UI=${ui:-$UI}
    save_config
    return 0
}

# Transparent proxy via iptables legacy TPROXY (iKuai has no nftables).
# Default OFF; only LAN forwarded TCP/UDP to non-private destinations.
tproxy_on() {
    modprobe xt_TPROXY 2>/dev/null; modprobe nf_tproxy_core 2>/dev/null
    ip rule add fwmark 0x1/0x1 table 100 2>/dev/null
    ip route add local 0.0.0.0/0 dev lo table 100 2>/dev/null
    iptables -t mangle -N IKOPENCLASH 2>/dev/null
    iptables -t mangle -F IKOPENCLASH 2>/dev/null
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
    case "$UI" in zashboard|metacubexd|yacd) ;; *) UI=zashboard ;; esac
    ln -sfn "$PLUGIN_DIR/ui-$UI" "$CONFIG_DIR/ui"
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
