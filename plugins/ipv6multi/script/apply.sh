#!/bin/bash
# ipv6multi core: multi-WAN IPv6 prefix + policy routing (no enterprise flag)
PLUGIN_DIR="${PLUGIN_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
CONFIG_DIR="${CONFIG_DIR:-$PLUGIN_DIR/config}"
LOG_DIR="${LOG_DIR:-$CONFIG_DIR}"
LIST="$CONFIG_DIR/list.txt"
STATE="$CONFIG_DIR/state.txt"
STATUS="$CONFIG_DIR/status.txt"
RADVD_CONF="$CONFIG_DIR/radvd.conf"
RADVD_PID="$LOG_DIR/radvd.pid"
TABLE_BASE=6100
CHAIN="IPV6MULTI_RRALL"

cfg() { grep -E "^$1=" "$LIST" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '\r'; }

# expand IPv6 addr, print /64 network prefix (first 4 hextets, zero padded trimmed)
prefix64() {
    echo "$1" | awk -F: '{
        addr=$0
        # split around ::
        n=split(addr, parts, "::")
        if (n==2) {
            left=parts[1]; right=parts[2]
            ln=(left==""?0:split(left, L, ":"))
            rn=(right==""?0:split(right, R, ":"))
            total=8; idx=1
            for(i=1;i<=ln;i++) H[idx++]=L[i]
            for(i=0;i<total-ln-rn;i++) H[idx++]="0"
            for(i=1;i<=rn;i++) H[idx++]=R[i]
        } else {
            split(addr, H, ":")
        }
        printf "%s:%s:%s:%s", (H[1]==""?"0":H[1]), (H[2]==""?"0":H[2]), (H[3]==""?"0":H[3]), (H[4]==""?"0":H[4])
    }'
}

wan_addr() { ip -6 addr show dev "$1" scope global 2>/dev/null | awk '/inet6 /{sub(/\/.*/,"",$2); print $2; exit}'; }
wan_gw() { ip -6 route show default dev "$1" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}'; }

detect_wans() {
    local conf=$(cfg WAN_IFACES)
    if [ -n "$conf" ]; then echo "$conf" | tr ',' ' '; return; fi
    # auto: pppoe*/wan* interfaces with global IPv6
    ip -6 addr show scope global 2>/dev/null | awk '/^[0-9]+:/{dev=$2; sub(/:/,"",dev)} /inet6 /{print dev}' | sort -u | grep -E '^(pppoe|wan)' | tr '\n' ' '
}

# collect lines: iface addr prefix gw
collect() {
    local i=0 iface addr pfx gw
    for iface in $(detect_wans); do
        addr=$(wan_addr "$iface")
        [ -n "$addr" ] || continue
        pfx=$(prefix64 "$addr")
        gw=$(wan_gw "$iface")
        i=$((i+1))
        echo "$i $iface $addr $pfx $gw"
    done
}

clear_rules() {
    # remove rules/tables/lan addrs recorded in state
    if [ -f "$STATE" ]; then
        while read -r idx iface addr pfx gw lanaddr; do
            [ -n "$idx" ] || continue
            local table=$((TABLE_BASE+idx)) pref=$((TABLE_BASE+idx))
            ip -6 rule del from "$pfx::/64" table "$table" pref "$pref" 2>/dev/null
            ip -6 rule del fwmark $((0x6100+idx)) table "$table" pref $((pref+100)) 2>/dev/null
            ip -6 route flush table "$table" 2>/dev/null
            [ -n "$lanaddr" ] && [ "$lanaddr" != "-" ] && ip -6 addr del "$lanaddr" dev "$(cfg LAN_IFACE)" 2>/dev/null
        done < "$STATE"
        rm -f "$STATE"
    fi
    ip6tables -t mangle -D PREROUTING -j "$CHAIN" 2>/dev/null
    ip6tables -t mangle -F "$CHAIN" 2>/dev/null
    ip6tables -t mangle -X "$CHAIN" 2>/dev/null
    if [ -f "$RADVD_PID" ]; then kill "$(cat "$RADVD_PID" 2>/dev/null)" 2>/dev/null; rm -f "$RADVD_PID"; fi
    echo "$(date) cleared" 
}

apply_rules() {
    local lan=$(cfg LAN_IFACE); lan=${lan:-lan1}
    local mode=$(cfg MODE); mode=${mode:-balance}
    local primary=$(cfg PRIMARY)
    local ra=$(cfg RA); ra=${ra:-on}
    local lines=$(collect)
    if [ -z "$lines" ]; then
        echo "未探测到带全局 IPv6 的 WAN 接口，请检查 WAN_IFACES 配置与拨号 IPv6" | tee "$STATUS"
        return 1
    fi
    clear_rules >/dev/null 2>&1
    : > "$STATE"; : > "$STATUS"
    echo "模式=$mode LAN=$lan RA=$ra 时间=$(date)" >> "$STATUS"
    # mangle chain for device mode
    ip6tables -t mangle -N "$CHAIN" 2>/dev/null
    ip6tables -t mangle -A PREROUTING -i "$lan" -j "$CHAIN" 2>/dev/null
    # radvd config
    {
        echo "interface $lan {"
        echo "  AdvSendAdvert on; MinRtrAdvInterval 10; MaxRtrAdvInterval 30;"
        echo "  AdvManagedFlag off; AdvOtherConfigFlag off;"
    } > "$RADVD_CONF"
    local first=1
    echo "$lines" | while read -r idx iface addr pfx gw; do
        local table=$((TABLE_BASE+idx)) pref=$((TABLE_BASE+idx)) mark=$((0x6100+idx))
        local lanaddr="$pfx::1/64"
        # policy route by source prefix
        if [ -n "$gw" ]; then
            ip -6 route replace default via "$gw" dev "$iface" table "$table" 2>/dev/null
        else
            ip -6 route replace default dev "$iface" table "$table" 2>/dev/null
        fi
        ip -6 rule add from "$pfx::/64" table "$table" pref "$pref" 2>/dev/null
        ip -6 rule add fwmark "$mark" table "$table" pref $((pref+100)) 2>/dev/null
        # LAN address from this prefix (first /64 of PD)
        ip -6 addr add "$lanaddr" dev "$lan" 2>/dev/null
        echo "$idx $iface $addr $pfx ${gw:-none} $lanaddr" >> "$STATE"
        echo "线$idx $iface 地址=$addr 前缀=$pfx::/64 网关=${gw:-直连} 表=$table" >> "$STATUS"
        # RA prefix: primary mode only primary (or first) advertised
        local adv=on
        if [ "$mode" = "primary" ] && [ -n "$primary" ] && [ "$iface" != "$primary" ]; then adv=off; fi
        if [ "$ra" = "on" ] && [ "$adv" = "on" ]; then
            {
                echo "  prefix $pfx::/64 { AdvOnLink on; AdvAutonomous on; AdvValidLifetime 7200; AdvPreferredLifetime 3600; };"
            } >> "$RADVD_CONF"
        fi
    done
    echo "};" >> "$RADVD_CONF"
    # device mode rules: DEVICE=mac waniface
    if [ "$mode" = "device" ]; then
        grep -E '^DEVICE=' "$LIST" 2>/dev/null | cut -d= -f2- | while read -r mac wiface; do
            [ -n "$mac" ] && [ -n "$wiface" ] || continue
            local didx=$(awk -v w="$wiface" '$2==w{print $1}' "$STATE")
            [ -n "$didx" ] || continue
            ip6tables -t mangle -A "$CHAIN" -m mac --mac-source "$mac" -j MARK --set-mark $((0x6100+didx)) 2>/dev/null
            echo "设备 $mac -> $wiface (mark $((0x6100+didx)))" >> "$STATUS"
        done
    fi
    # start radvd (bundled musl, fallback system)
    if [ "$ra" = "on" ]; then
        if [ -x "$PLUGIN_DIR/bin/radvd" ] && [ -x "$PLUGIN_DIR/bin/lib/ld-musl-x86_64.so.1" ]; then
            "$PLUGIN_DIR/bin/lib/ld-musl-x86_64.so.1" "$PLUGIN_DIR/bin/radvd" -C "$RADVD_CONF" -p "$RADVD_PID" -m logfile -l "$LOG_DIR/radvd.log" 2>>"$LOG_DIR/radvd.log" &
            echo "radvd 已启动(内置)" >> "$STATUS"
        elif command -v radvd >/dev/null 2>&1; then
            radvd -C "$RADVD_CONF" -p "$RADVD_PID" -m logfile -l "$LOG_DIR/radvd.log" &
            echo "radvd 已启动(系统)" >> "$STATUS"
        else
            echo "警告: 无 radvd，SLAAC 多前缀分发未生效，策略路由仍已应用" >> "$STATUS"
        fi
    fi
    cat "$STATUS"
    return 0
}

daemon() {
    local last=""
    apply_rules
    last=$(collect | md5sum 2>/dev/null | cut -d' ' -f1)
    while true; do
        sleep 30
        local cur=$(collect | md5sum 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "$last" ]; then
            echo "$(date) 前缀变化，重新应用"
            apply_rules
            last="$cur"
        fi
    done
}

case "$1" in
    apply) apply_rules ;;
    clear) clear_rules ;;
    daemon) daemon ;;
    collect) collect ;;
    status) cat "$STATUS" 2>/dev/null; echo "--- 当前探测 ---"; collect; echo "--- 策略规则 ---"; ip -6 rule show 2>/dev/null | grep -E "610[0-9]" ;;
    *) echo "usage: $0 apply|clear|daemon|collect|status"; exit 1 ;;
esac
