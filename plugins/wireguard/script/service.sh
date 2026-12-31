#!/bin/bash /etc/ikcommon
PLUGIN_NAME="wireguard"
[ -f /etc/mnt/plugins/configs/config.sh ] && . /etc/mnt/plugins/configs/config.sh
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
KEY_FILE="$CONFIG_DIR/wg.key"
PEERS_FILE="$CONFIG_DIR/peers.conf"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
IFACE="wg0"
WG="$PLUGIN_DIR/bin/lib/ld-musl-x86_64.so.1 $PLUGIN_DIR/bin/wg"

load_config() {
    MODE=server; PORT=51820; ADDRESS=10.66.66.1/24; DNS=223.5.5.5
    ENDPOINT=""; MTU=1420; AUTOSTART=no; NAT=yes
    PEER_PUBKEY=""; PEER_ENDPOINT=""; PEER_ALLOWED="10.66.66.0/24"; PEER_KEEPALIVE=25
    CLIENT_ALLOWED="0.0.0.0/0, ::/0"
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "MODE=%s\nPORT=%s\nADDRESS='%s'\nDNS='%s'\nENDPOINT='%s'\nMTU=%s\nAUTOSTART=%s\nNAT=%s\nPEER_PUBKEY='%s'\nPEER_ENDPOINT='%s'\nPEER_ALLOWED='%s'\nPEER_KEEPALIVE=%s\nCLIENT_ALLOWED='%s'\n" \
        "$MODE" "$PORT" "$ADDRESS" "$DNS" "$ENDPOINT" "$MTU" "$AUTOSTART" "$NAT" \
        "$PEER_PUBKEY" "$PEER_ENDPOINT" "$PEER_ALLOWED" "$PEER_KEEPALIVE" "$CLIENT_ALLOWED" \
        > "$CONFIG_FILE.tmp.$$" && chmod 600 "$CONFIG_FILE.tmp.$$" && mv -f "$CONFIG_FILE.tmp.$$" "$CONFIG_FILE"
}
ensure_key() {
    mkdir -p "$CONFIG_DIR"; umask 077
    if [ ! -s "$KEY_FILE" ]; then
        $WG genkey > "$KEY_FILE.tmp" 2>>"$LOG_FILE" && chmod 600 "$KEY_FILE.tmp" && mv "$KEY_FILE.tmp" "$KEY_FILE"
    fi
}
pubkey() { ensure_key; $WG pubkey < "$KEY_FILE" 2>/dev/null; }
is_running() { ip link show "$IFACE" >/dev/null 2>&1; }
lan_ip() {
    ip -4 addr show dev lan1 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}'
}
show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local mode=$MODE port=$PORT address=$ADDRESS dns=$DNS endpoint=$ENDPOINT mtu=$MTU
    local autostart=$AUTOSTART nat=$NAT peer_pubkey=$PEER_PUBKEY peer_endpoint=$PEER_ENDPOINT
    local peer_allowed=$PEER_ALLOWED peer_keepalive=$PEER_KEEPALIVE client_allowed=$CLIENT_ALLOWED
    local pub=$(pubkey)
    local peers_b64=$(cat "$PEERS_FILE" 2>/dev/null | base64 | tr -d "\n")
    local last_conf_b64=$(cat "$CONFIG_DIR/last_client.conf" 2>/dev/null | base64 | tr -d "\n")
    local extra=$($WG show "$IFACE" 2>/dev/null | head -20)
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ ip:str
    json_append __json_result__ mode:str
    json_append __json_result__ port:int
    json_append __json_result__ address:str
    json_append __json_result__ dns:str
    json_append __json_result__ endpoint:str
    json_append __json_result__ mtu:int
    json_append __json_result__ autostart:str
    json_append __json_result__ nat:str
    json_append __json_result__ peer_pubkey:str
    json_append __json_result__ peer_endpoint:str
    json_append __json_result__ peer_allowed:str
    json_append __json_result__ peer_keepalive:int
    json_append __json_result__ client_allowed:str
    json_append __json_result__ pub:str
    json_append __json_result__ peers_b64:str
    json_append __json_result__ last_conf_b64:str
    json_append __json_result__ extra:str
    json_append __json_result__ log_b64:str
    return 0
}
set_config() {
    load_config
    case "$mode" in server|client) ;; *) echo "模式不合法，未保存"; return 1;; esac
    case "$port" in ''|*[!0-9]*) echo "端口不合法，未保存"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口须为 1024-65535，未保存"; return 1; }
    case "$address" in */*) ;; *) echo "隧道地址须带掩码如 10.66.66.1/24，未保存"; return 1;; esac
    case "$address" in *[!0-9a-fA-F:./]*) echo "隧道地址含非法字符，未保存"; return 1;; esac
    case "$mtu" in ''|*[!0-9]*) echo "MTU 不合法，未保存"; return 1;; esac
    [ "$mtu" -ge 576 ] && [ "$mtu" -le 9000 ] || { echo "MTU 须为 576-9000，未保存"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法，未保存"; return 1;; esac
    case "$nat" in yes|no) ;; *) echo "NAT 参数不合法，未保存"; return 1;; esac
    case "$endpoint" in *[!A-Za-z0-9.:_-]*) echo "公网 Endpoint 含非法字符，未保存"; return 1;; esac
    case "$peer_endpoint" in *[!A-Za-z0-9.:_-]*) echo "对端 Endpoint 含非法字符，未保存"; return 1;; esac
    case "$peer_pubkey" in *[!A-Za-z0-9+/=]*) echo "对端公钥含非法字符，未保存"; return 1;; esac
    if [ "$mode" = "client" ]; then
        [ -n "$peer_pubkey" ] || { echo "客户端模式须填对端公钥，未保存"; return 1; }
        [ -n "$peer_endpoint" ] || { echo "客户端模式须填对端 Endpoint，未保存"; return 1; }
    fi
    MODE=$mode; PORT=$port; ADDRESS=$address; DNS=$dns; ENDPOINT=$endpoint; MTU=$mtu
    AUTOSTART=$autostart; NAT=$nat; PEER_PUBKEY=$peer_pubkey; PEER_ENDPOINT=$peer_endpoint
    PEER_ALLOWED=$peer_allowed; PEER_KEEPALIVE=$peer_keepalive; CLIENT_ALLOWED=$client_allowed
    save_config
    return 0
}
genkey() {
    mkdir -p "$CONFIG_DIR"; umask 077
    $WG genkey > "$KEY_FILE.tmp" 2>>"$LOG_FILE" && chmod 600 "$KEY_FILE.tmp" && mv "$KEY_FILE.tmp" "$KEY_FILE" || { echo "密钥生成失败"; return 1; }
    echo "新密钥已生成，旧客户端需重新导入配置；重启插件生效"
    return 0
}
next_ip() {
    # ADDRESS 10.66.66.1/24 -> next free .2 .3 ... in peers.conf
    local base=$(echo "$ADDRESS" | cut -d/ -f1)
    local net=$(echo "$base" | cut -d. -f1-3)
    local i=2
    while [ $i -lt 254 ]; do
        grep -q "|$net.$i/32" "$PEERS_FILE" 2>/dev/null || { echo "$net.$i/32"; return; }
        i=$((i+1))
    done
}
add_peer() {
    load_config
    case "$name" in ''|*[!A-Za-z0-9_-]*) echo "peer 名称只允许字母数字 - _"; return 1;; esac
    mkdir -p "$CONFIG_DIR/peers"; umask 077; touch "$PEERS_FILE"
    grep -q "^$name|" "$PEERS_FILE" && { echo "peer $name 已存在"; return 1; }
    local priv=$($WG genkey) pub
    pub=$(echo "$priv" | $WG pubkey)
    local allowed=$(next_ip)
    [ -n "$allowed" ] || { echo "隧道地址池已满"; return 1; }
    printf '%s' "$priv" > "$CONFIG_DIR/peers/$name.key"; chmod 600 "$CONFIG_DIR/peers/$name.key"
    echo "$name|$pub|$allowed" >> "$PEERS_FILE"
    # client conf for QR
    local ep="$ENDPOINT"
    [ -n "$ep" ] || ep="$(lan_ip):$PORT"
    case "$ep" in *:*) ;; *) ep="$ep:$PORT";; esac
    {
        echo "[Interface]"
        echo "PrivateKey = $priv"
        echo "Address = $allowed"
        [ -n "$DNS" ] && echo "DNS = $DNS"
        echo "MTU = $MTU"
        echo ""
        echo "[Peer]"
        echo "PublicKey = $(pubkey)"
        echo "Endpoint = $ep"
        echo "AllowedIPs = $CLIENT_ALLOWED"
        echo "PersistentKeepalive = 25"
    } > "$CONFIG_DIR/last_client.conf"
    chmod 600 "$CONFIG_DIR/last_client.conf"
    if is_running; then
        $WG set "$IFACE" peer "$pub" allowed-ips "$allowed" >>"$LOG_FILE" 2>&1
    fi
    echo "peer $name 已添加（$allowed），下方二维码/配置导入客户端"
    return 0
}
del_peer() {
    case "$name" in ''|*[!A-Za-z0-9_-]*) echo "peer 名称不合法"; return 1;; esac
    local pub=$(awk -F'|' -v n="$name" '$1==n{print $2}' "$PEERS_FILE" 2>/dev/null)
    [ -n "$pub" ] || { echo "peer $name 不存在"; return 1; }
    grep -v "^$name|" "$PEERS_FILE" > "$PEERS_FILE.tmp" && mv "$PEERS_FILE.tmp" "$PEERS_FILE"
    rm -f "$CONFIG_DIR/peers/$name.key"
    is_running && $WG set "$IFACE" peer "$pub" remove >>"$LOG_FILE" 2>&1
    echo "peer $name 已删除"
    return 0
}
start() {
    load_config; ensure_key
    is_running && return 0
    mkdir -p "$LOG_DIR"
    # kernel module first, userspace fallback
    if ! ip link add "$IFACE" type wireguard 2>>"$LOG_FILE"; then
        echo "$(date '+%F %T') 内核无 wireguard 模块，用 wireguard-go 用户态" >>"$LOG_FILE"
        WG_PROCESS_FOREGROUND=1 "$PLUGIN_DIR/bin/lib/ld-musl-x86_64.so.1" "$PLUGIN_DIR/bin/wireguard-go" "$IFACE" </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- &
        echo $! > "$PID_FILE"
        local i=0
        while [ $i -lt 5 ]; do is_running && break; sleep 1; i=$((i+1)); done
        is_running || { echo "wireguard-go 启动失败，见日志"; return 1; }
    fi
    if [ "$MODE" = "server" ]; then
        $WG set "$IFACE" private-key "$KEY_FILE" listen-port "$PORT" >>"$LOG_FILE" 2>&1 || { echo "wg set 失败，见日志"; stop; return 1; }
        if [ -f "$PEERS_FILE" ]; then
            while IFS='|' read -r pname ppub pallowed; do
                [ -n "$ppub" ] && $WG set "$IFACE" peer "$ppub" allowed-ips "$pallowed" >>"$LOG_FILE" 2>&1
            done < "$PEERS_FILE"
        fi
    else
        $WG set "$IFACE" private-key "$KEY_FILE" peer "$PEER_PUBKEY" endpoint "$PEER_ENDPOINT" \
            allowed-ips "$PEER_ALLOWED" persistent-keepalive "$PEER_KEEPALIVE" >>"$LOG_FILE" 2>&1 \
            || { echo "wg set 失败，见日志"; stop; return 1; }
    fi
    ip addr add "$ADDRESS" dev "$IFACE" >>"$LOG_FILE" 2>&1
    ip link set mtu "$MTU" up dev "$IFACE" >>"$LOG_FILE" 2>&1
    if [ "$MODE" = "server" ] && [ "$NAT" = "yes" ]; then
        local subnet=$(echo "$ADDRESS" | sed 's|\.[0-9]*/|.0/|')
        iptables -t nat -C POSTROUTING -s "$subnet" -j MASQUERADE 2>/dev/null \
            || iptables -t nat -A POSTROUTING -s "$subnet" -j MASQUERADE >>"$LOG_FILE" 2>&1
        iptables -C FORWARD -i "$IFACE" -j ACCEPT 2>/dev/null \
            || iptables -A FORWARD -i "$IFACE" -j ACCEPT >>"$LOG_FILE" 2>&1
        iptables -C FORWARD -o "$IFACE" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null \
            || iptables -A FORWARD -o "$IFACE" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT >>"$LOG_FILE" 2>&1
    fi
    if [ "$MODE" = "client" ]; then
        # routes for allowed ips (split /0 to avoid replacing default route entry)
        local r
        for r in $(echo "$PEER_ALLOWED" | tr ',' ' '); do
            case "$r" in
                0.0.0.0/0) ip route add 0.0.0.0/1 dev "$IFACE" 2>>"$LOG_FILE"; ip route add 128.0.0.0/1 dev "$IFACE" 2>>"$LOG_FILE";;
                ::/0) ip -6 route add ::/1 dev "$IFACE" 2>>"$LOG_FILE"; ip -6 route add 8000::/1 dev "$IFACE" 2>>"$LOG_FILE";;
                *:*) ip -6 route add "$r" dev "$IFACE" 2>>"$LOG_FILE";;
                *) ip route add "$r" dev "$IFACE" 2>>"$LOG_FILE";;
            esac
        done
    fi
    echo "$(date '+%F %T') wireguard $MODE started $ADDRESS port $PORT" >>"$LOG_FILE"
    return 0
}
stop() {
    load_config
    local subnet=$(echo "$ADDRESS" | sed 's|\.[0-9]*/|.0/|')
    iptables -t nat -D POSTROUTING -s "$subnet" -j MASQUERADE 2>/dev/null
    iptables -D FORWARD -i "$IFACE" -j ACCEPT 2>/dev/null
    iptables -D FORWARD -o "$IFACE" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null
    ip link del "$IFACE" 2>/dev/null
    if [ -f "$PID_FILE" ]; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        rm -f "$PID_FILE"
    fi
    return 0
}
restart() { stop; start; }
