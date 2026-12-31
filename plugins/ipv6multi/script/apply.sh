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
PD_DIR="$CONFIG_DIR/pd"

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

pd_env() { grep -E "^$2=" "$PD_DIR/$1.env" 2>/dev/null | head -1 | cut -d= -f2-; }
official_dhcp6c() {
    # official iKuai odhcp6c already serving this iface?
    local pf="/var/run/odhcp6c.$1.pid"
    if [ -f "$pf" ] && kill -0 "$(cat "$pf" 2>/dev/null)" 2>/dev/null; then return 0; fi
    local c
    for c in /proc/[0-9]*/cmdline; do
        if tr '\0' ' ' < "$c" 2>/dev/null | grep -q "odhcp6c-cb.sh.* $1 "; then return 0; fi
    done
    return 1
}
own_dhcp6c_pid() {
    local pf="$LOG_DIR/odhcp6c-$1.pid" pid=""
    [ -f "$pf" ] && pid=$(cat "$pf" 2>/dev/null)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then echo "$pid"; fi
}
cleanup_orphan_pd() {
    # kill own odhcp6c left by older versions/upgrades (not in pidfiles)
    local keep=" " pf c pid
    for pf in "$LOG_DIR"/odhcp6c-*.pid; do
        [ -f "$pf" ] && keep="$keep$(cat "$pf" 2>/dev/null) "
    done
    for c in /proc/[0-9]*/cmdline; do
        pid=$(echo "$c" | cut -d/ -f3)
        case "$keep" in *" $pid "*) continue;; esac
        if tr '\0' ' ' < "$c" 2>/dev/null | grep -q "ipv6multi/script/dhcp6c-cb.sh"; then
            kill "$pid" 2>/dev/null
            echo "$(date) 清理孤儿 odhcp6c pid=$pid" >> "$LOG_DIR/dhcp6c.log"
        fi
    done
}

start_pd() {
    local pd=$(cfg PD); pd=${pd:-on}
    [ "$pd" = "on" ] || return 0
    mkdir -p "$PD_DIR" "$LOG_DIR"
    cleanup_orphan_pd
    local iface
    for iface in $(detect_wans); do
        ip link show dev "$iface" >/dev/null 2>&1 || continue
        if official_dhcp6c "$iface"; then
            echo "$iface 官方 odhcp6c 已在跑，跳过自带 PD" >> "$LOG_DIR/dhcp6c.log"
            continue
        fi
        [ -n "$(own_dhcp6c_pid "$iface")" ] && continue
        # accept RA default route while plugin runs (forwarding=1 needs 2)
        local sys="/proc/sys/net/ipv6/conf/$iface/accept_ra"
        if [ -w "$sys" ]; then
            [ -f "$PD_DIR/$iface.accept_ra" ] || cat "$sys" > "$PD_DIR/$iface.accept_ra" 2>/dev/null
            echo 2 > "$sys" 2>/dev/null
        fi
        export PLUGIN_DIR CONFIG_DIR LOG_DIR
        if [ -x "$PLUGIN_DIR/bin/odhcp6c" ] && [ -x "$PLUGIN_DIR/bin/lib/ld-musl-x86_64.so.1" ]; then
            "$PLUGIN_DIR/bin/lib/ld-musl-x86_64.so.1" --library-path "$PLUGIN_DIR/bin/lib" \
                "$PLUGIN_DIR/bin/odhcp6c" -s "$PLUGIN_DIR/script/dhcp6c-cb.sh" -N try -P 0 -t 120 \
                -p "$LOG_DIR/odhcp6c-$iface.pid" "$iface" >>"$LOG_DIR/dhcp6c-$iface.log" 2>&1 &
        elif command -v odhcp6c >/dev/null 2>&1; then
            odhcp6c -s "$PLUGIN_DIR/script/dhcp6c-cb.sh" -N try -P 0 -t 120 \
                -p "$LOG_DIR/odhcp6c-$iface.pid" "$iface" >>"$LOG_DIR/dhcp6c-$iface.log" 2>&1 &
        else
            echo "$iface 无 odhcp6c 可用" >> "$LOG_DIR/dhcp6c.log"; continue
        fi
        echo "$(date) $iface 自带 odhcp6c 已启动 pid=$!" >> "$LOG_DIR/dhcp6c.log"
    done
}
stop_pd() {
    local pf pid iface sys
    for pf in "$LOG_DIR"/odhcp6c-*.pid; do
        [ -f "$pf" ] || continue
        pid=$(cat "$pf" 2>/dev/null)
        [ -n "$pid" ] && kill "$pid" 2>/dev/null
        rm -f "$pf"
    done
    for f in "$PD_DIR"/*.accept_ra; do
        [ -f "$f" ] || continue
        iface=$(basename "$f" .accept_ra)
        sys="/proc/sys/net/ipv6/conf/$iface/accept_ra"
        [ -w "$sys" ] && cat "$f" > "$sys" 2>/dev/null
        rm -f "$f"
    done
    rm -f "$PD_DIR"/*.env 2>/dev/null
}

detect_wans() {
    local conf=$(cfg WAN_IFACES)
    if [ -n "$conf" ]; then echo "$conf" | tr ',' ' '; return; fi
    # auto: pppoe*/wan* interfaces with global IPv6
    ip -6 addr show scope global 2>/dev/null | awk '/^[0-9]+:/{dev=$2; sub(/:/,"",dev)} /inet6 /{print dev}' | sort -u | grep -E '^(pppoe|wan|adsl)' | tr '\n' ' '
}

# collect lines: iface addr prefix gw
collect() {
    local i=0 iface addr pfx gw prefixes first seen=" "
    for iface in $(detect_wans); do
        addr=""; pfx=""; gw=""
        prefixes=$(pd_env "$iface" PREFIXES)
        if [ -n "$prefixes" ]; then
            first=$(echo "$prefixes" | awk '{print $1}' | cut -d, -f1)
            # PD may be /56 etc: use first /64 subnet for LAN SLAAC
            pfx=$(prefix64 "$(echo "$first" | cut -d/ -f1)")
            addr="$first"
            gw=$(pd_env "$iface" RA_ROUTES | grep -oE 'fe80::[0-9a-fA-F:]+' | head -1)
        fi
        if [ -z "$pfx" ]; then
            addr=$(wan_addr "$iface")
            [ -n "$addr" ] || continue
            pfx=$(prefix64 "$addr")
        fi
        case "$seen" in *" $pfx "*) continue;; esac
        seen="$seen$pfx "
        [ -n "$gw" ] || gw=$(wan_gw "$iface")
        i=$((i+1))
        echo "$i $iface $addr $pfx $gw"
    done
}

clear_rules() {
    # remove rules/tables/lan addrs recorded in state
    if [ -f "$STATE" ]; then
        while read -r idx iface addr pfx gw lanaddr slan; do
            [ -n "$idx" ] || continue
            local table=$((TABLE_BASE+idx)) pref=$((TABLE_BASE+idx))
            ip -6 rule del from "$pfx::/64" table "$table" pref "$pref" 2>/dev/null
            ip -6 rule del fwmark $((0x6100+idx)) table "$table" pref $((pref+100)) 2>/dev/null
            ip -6 route flush table "$table" 2>/dev/null
            if [ -n "$lanaddr" ] && [ "$lanaddr" != "-" ]; then
                for d in "$slan" "$(cfg LAN_IFACE)" lan1 eth0; do
                    [ -n "$d" ] && ip -6 addr del "$lanaddr" dev "$d" 2>/dev/null
                done
            fi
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
    start_pd
    local lan=$(cfg LAN_IFACE); lan=${lan:-lan1}
    # eth0 is the physical port under lan1; RA/NDP must be on lan1
    if [ "$lan" = "eth0" ] && ip link show dev lan1 >/dev/null 2>&1; then lan=lan1; fi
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
        echo "$idx $iface $addr $pfx ${gw:-none} $lanaddr $lan" >> "$STATE"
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

snap() { { collect; cat "$LIST" 2>/dev/null; cat "$PD_DIR"/*.env 2>/dev/null; } | md5sum 2>/dev/null | cut -d' ' -f1; }
daemon() {
    local last=""
    apply_rules
    last=$(snap)
    while true; do
        sleep 20
        start_pd
        local cur=$(snap)
        if [ "$cur" != "$last" ]; then
            echo "$(date) 前缀/配置变化，重新应用"
            apply_rules
            last=$(snap)
        fi
    done
}

case "$1" in
    apply) apply_rules ;;
    clear) clear_rules; stop_pd ;;
    daemon) daemon ;;
    collect) collect ;;
    status) cat "$STATUS" 2>/dev/null; echo "--- 当前探测 ---"; collect; echo "--- PD 前缀 ---"; cat "$PD_DIR"/*.env 2>/dev/null; echo "--- 策略规则 ---"; ip -6 rule show 2>/dev/null | grep -E "610[0-9]" ;;
    *) echo "usage: $0 apply|clear|daemon|collect|status"; exit 1 ;;
esac
