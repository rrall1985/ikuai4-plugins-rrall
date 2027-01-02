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
FW6_CHAIN="IPV6MULTI_FW6"
# bounded xtables lock wait: a stuck lock holder must not hang save/show/daemon
ip6t() { ip6tables -w 5 "$@"; }
PD_DIR="$CONFIG_DIR/pd"

cfg() { grep -E "^$1=" "$LIST" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '\r'; }

resolve_lan() {
    local lan=$(cfg LAN_IFACE); lan=${lan:-lan1}
    # eth0 is the physical port under lan1; RA/NDP must be on lan1
    if [ "$lan" = "eth0" ] && ip link show dev lan1 >/dev/null 2>&1; then lan=lan1; fi
    echo "$lan"
}

# --- IPv6 stateful firewall (FW6, default on; missing key in old config = on) ---
# Official ip6t INPUT/FORWARD default ACCEPT with empty reject chains, so
# WAN could reach LAN global addresses directly. IPV6MULTI_FW6 is hooked at
# position 1 of INPUT/FORWARD: trusted/return traffic RETURNs to the official
# chains, new inbound from WAN-like interfaces is DROPped, everything else
# RETURNs. FW6=off removes chain+hooks entirely.
fw6_enabled() { [ "$(cfg FW6)" != "off" ]; }
# echo normalized port/proto, or return 1 (port 1-65535, no leading zero)
valid_allow_token() {
    local port=${1%%/*} proto=${1#*/}
    case "$1" in */*) ;; *) return 1;; esac
    case "$proto" in tcp|TCP) proto=tcp;; udp|UDP) proto=udp;; *) return 1;; esac
    case "$port" in ''|*[!0-9]*|0*) return 1;; esac
    [ "${#port}" -le 5 ] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || return 1
    echo "$port/$proto"
}
# sets FW6_ALLOW_OK (valid, deduped, max 32) and FW6_ALLOW_BAD (ignored items)
parse_fw6_allow() {
    FW6_ALLOW_OK=""; FW6_ALLOW_BAD=""
    local raw=$(cfg FW6_ALLOW) tok norm n=0 oldifs=$IFS stripped
    [ -n "$raw" ] || return 0
    stripped=$(printf %s "$raw" | tr -d ' \t\r')
    case "$stripped" in ,*|*,|*,,*) FW6_ALLOW_BAD="$FW6_ALLOW_BAD (空项)";; esac
    set -f; IFS=,
    for tok in $raw; do
        IFS=$oldifs
        tok=$(printf %s "$tok" | tr -d ' \t\r')
        if [ -z "$tok" ]; then
            FW6_ALLOW_BAD="$FW6_ALLOW_BAD (空项)"
        elif norm=$(valid_allow_token "$tok"); then
            case " $FW6_ALLOW_OK " in
                *" $norm "*) ;;
                *) n=$((n+1))
                   if [ "$n" -le 32 ]; then FW6_ALLOW_OK="${FW6_ALLOW_OK:+$FW6_ALLOW_OK }$norm"
                   else FW6_ALLOW_BAD="$FW6_ALLOW_BAD $tok(超过32项)"; fi;;
            esac
        else
            FW6_ALLOW_BAD="$FW6_ALLOW_BAD $tok"
        fi
        IFS=,
    done
    IFS=$oldifs; set +f
}
fw6_chain_exists() { ip6t -S "$FW6_CHAIN" >/dev/null 2>&1; }
fw6_hook_first() { # $1=INPUT|FORWARD: jump present near top (official LUCKY jump may sit first, harmless: only ACCEPTs its port)
    ip6t -S "$1" 2>/dev/null | awk -v c="$1" -v ch="$FW6_CHAIN" '
        $1=="-A" && $2==c { n++; if ($3=="-j" && $4==ch) { found=(n<=3); exit } }
        END { exit(found?0:1) }'
}
fw6_unhook() {
    local c n=0
    for c in INPUT FORWARD; do
        while ip6t -C "$c" -j "$FW6_CHAIN" 2>/dev/null; do
            ip6t -D "$c" -j "$FW6_CHAIN" 2>/dev/null || break
            n=$((n+1)); [ "$n" -gt 20 ] && break
        done
    done
}
fw6_clear() {
    command -v ip6tables >/dev/null 2>&1 || return 0
    fw6_unhook
    ip6t -F "$FW6_CHAIN" 2>/dev/null
    ip6t -X "$FW6_CHAIN" 2>/dev/null
    return 0
}
fw6_add() { ip6t -A "$FW6_CHAIN" "$@" 2>/dev/null; }
# exact expected rule set present? (catches official flush/rewrite of chain)
fw6_rules_ok() { # $1=lan; FW6_ALLOW_OK must be parsed
    local lan="$1" tok port proto pat count n=0
    fw6_chain_exists || return 1
    ip6t -C "$FW6_CHAIN" -i lo -j RETURN 2>/dev/null || return 1
    ip6t -C "$FW6_CHAIN" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN 2>/dev/null || \
    ip6t -C "$FW6_CHAIN" -m state --state ESTABLISHED,RELATED -j RETURN 2>/dev/null || return 1
    ip6t -C "$FW6_CHAIN" -p ipv6-icmp -j RETURN 2>/dev/null || return 1
    ip6t -C "$FW6_CHAIN" -i "$lan" -j RETURN 2>/dev/null || return 1
    ip6t -C "$FW6_CHAIN" -p udp --dport 546 -j RETURN 2>/dev/null || return 1
    for tok in $FW6_ALLOW_OK; do
        n=$((n+1)); port=${tok%%/*}; proto=${tok#*/}
        ip6t -C "$FW6_CHAIN" -p "$proto" --dport "$port" -j RETURN 2>/dev/null || return 1
    done
    for pat in wan+ adsl+ vwan+ pppoe+; do
        ip6t -C "$FW6_CHAIN" -i "$pat" -j DROP 2>/dev/null || return 1
    done
    ip6t -C "$FW6_CHAIN" -j RETURN 2>/dev/null || return 1
    count=$(ip6t -S "$FW6_CHAIN" 2>/dev/null | awk '$1=="-A"{c++} END{print c+0}')
    [ "$count" = "$((10+n))" ]
}
fw6_build() { # $1=lan; FW6_ALLOW_OK must be parsed
    local lan="$1" tok port proto pat c ok=1
    command -v ip6tables >/dev/null 2>&1 || { echo "警告: 无 ip6tables，IPv6防火墙未生效"; return 1; }
    ip6t -N "$FW6_CHAIN" 2>/dev/null
    ip6t -F "$FW6_CHAIN" 2>/dev/null || { echo "警告: 无法创建/清空 $FW6_CHAIN，IPv6防火墙未生效"; return 1; }
    # allow/return rules first, WAN DROP last: a half-built chain never breaks
    # return traffic; hooks are (re)inserted only once all rules are in.
    fw6_add -i lo -j RETURN || ok=0
    if [ "$ok" = 1 ]; then
        fw6_add -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN || \
        fw6_add -m state --state ESTABLISHED,RELATED -j RETURN || ok=0
    fi
    [ "$ok" = 1 ] && { fw6_add -p ipv6-icmp -j RETURN || ok=0; }
    [ "$ok" = 1 ] && { fw6_add -i "$lan" -j RETURN || ok=0; }
    [ "$ok" = 1 ] && { fw6_add -p udp --dport 546 -j RETURN || ok=0; }
    for tok in $FW6_ALLOW_OK; do
        [ "$ok" = 1 ] || break
        port=${tok%%/*}; proto=${tok#*/}
        fw6_add -p "$proto" --dport "$port" -j RETURN || ok=0
    done
    for pat in wan+ adsl+ vwan+ pppoe+; do
        [ "$ok" = 1 ] || break
        fw6_add -i "$pat" -j DROP || ok=0
    done
    [ "$ok" = 1 ] && { fw6_add -j RETURN || ok=0; }
    if [ "$ok" != 1 ]; then
        echo "警告: $FW6_CHAIN 规则写入失败（ip6tables/conntrack 模块？），已移除防火墙钩子避免断网，WAN IPv6 入站未拦截"
        fw6_clear; return 1
    fi
    for c in INPUT FORWARD; do
        if ! fw6_hook_first "$c"; then
            while ip6t -C "$c" -j "$FW6_CHAIN" 2>/dev/null; do
                ip6t -D "$c" -j "$FW6_CHAIN" 2>/dev/null || break
            done
            ip6t -I "$c" 1 -j "$FW6_CHAIN" 2>/dev/null || {
                echo "警告: $c 钩子插入失败，已移除防火墙钩子，WAN IPv6 入站未拦截"
                fw6_clear; return 1
            }
        fi
    done
    return 0
}
# idempotent self-heal: no-op when chain+hooks intact, rebuild when the
# official firewall flush dropped them, clear when FW6=off. Cheap enough for
# the daemon's 20s loop; never triggers a full reapply.
FW6_MISMATCH=0; FW6_LAST_REBUILD=0
fw6_ensure() {
    local lan=$(resolve_lan) existed=0 now count
    if ! fw6_enabled; then
        if command -v ip6tables >/dev/null 2>&1 && { fw6_chain_exists || \
            ip6t -C INPUT -j "$FW6_CHAIN" 2>/dev/null || \
            ip6t -C FORWARD -j "$FW6_CHAIN" 2>/dev/null; }; then
            fw6_clear
            echo "$(date) IPv6防火墙 FW6=off，已清理 $FW6_CHAIN"
        fi
        return 0
    fi
    parse_fw6_allow
    if fw6_chain_exists && fw6_rules_ok "$lan" && fw6_hook_first INPUT && fw6_hook_first FORWARD; then
        FW6_MISMATCH=0
        return 0
    fi
    now=$(date +%s 2>/dev/null); now=${now:-0}
    # anti-flap: if a rebuild just succeeded but -C self-check still does not
    # match (iptables representation difference), do not rebuild every 20s;
    # a flushed chain (0 rules) or lost hook still restores immediately.
    if [ "$FW6_MISMATCH" = 1 ] && [ $((now-FW6_LAST_REBUILD)) -lt 600 ] && \
       fw6_chain_exists && fw6_hook_first INPUT && fw6_hook_first FORWARD; then
        count=$(ip6t -S "$FW6_CHAIN" 2>/dev/null | awk '$1=="-A"{c++} END{print c+0}')
        [ "$count" -gt 0 ] && return 0
    fi
    fw6_chain_exists && existed=1
    if fw6_build "$lan"; then
        FW6_LAST_REBUILD=$now
        if fw6_rules_ok "$lan" && fw6_hook_first INPUT && fw6_hook_first FORWARD; then
            FW6_MISMATCH=0
        else
            FW6_MISMATCH=1
            echo "警告: $FW6_CHAIN 已写入但自检不匹配（ip6t 规则表示差异？），守护 10 分钟内不重复重建；请核查 ip6t -S $FW6_CHAIN"
        fi
        if [ "$existed" = 1 ]; then
            echo "$(date) IPv6防火墙钩子/规则与配置不一致（疑被官方刷新或配置变更），已自动恢复 $FW6_CHAIN（INPUT/FORWARD 首位，放行=${FW6_ALLOW_OK:-无}）"
        else
            echo "$(date) IPv6防火墙已建立 $FW6_CHAIN（INPUT/FORWARD 首位，WAN新入站DROP，放行=${FW6_ALLOW_OK:-无}）"
        fi
        [ -n "$FW6_ALLOW_BAD" ] && echo "警告: FW6_ALLOW 非法项已忽略:$FW6_ALLOW_BAD（格式 端口/tcp|udp，逗号分隔）"
        return 0
    fi
    return 1
}
fw6_status() {
    local lan=$(resolve_lan)
    if ! fw6_enabled; then
        echo "IPv6防火墙 FW6=off（不拦截 WAN IPv6 新入站，恢复官方默认 ACCEPT）"
        if command -v ip6tables >/dev/null 2>&1 && fw6_chain_exists; then
            echo "警告: $FW6_CHAIN 仍存在，守护下轮自检（20秒内）或停止/清除规则时清理"
        fi
        return 0
    fi
    parse_fw6_allow
    echo "IPv6防火墙 FW6=on 放行=${FW6_ALLOW_OK:-无}${FW6_ALLOW_BAD:+ 非法项已忽略:$FW6_ALLOW_BAD}"
    if command -v ip6tables >/dev/null 2>&1 && fw6_chain_exists && \
       fw6_rules_ok "$lan" && fw6_hook_first INPUT && fw6_hook_first FORWARD; then
        echo "$FW6_CHAIN 已挂 INPUT/FORWARD 首位：lo/established,related/icmpv6/LAN($lan)/DHCPv6回复(546/udp)/放行端口 RETURN，wan+/adsl+/vwan+/pppoe+ 新入站 DROP，其余 RETURN"
    else
        echo "警告: $FW6_CHAIN 未完整生效（链/钩子/规则缺失）；守护运行中会在20秒内自检恢复，未运行请启动守护或点「立即应用」"
    fi
}

# --- dual-RA detection: foreign RA default gateway on the LAN side ---
canon6() { echo "${1%%\%*}" | tr 'A-F' 'a-f'; }
ra_check() { # $1=lan; best-effort, never reports our own link-local as foreign
    local lan="$1" own=" " a pair gw proto mac found=0 accept
    for a in $(ip -6 addr show scope link 2>/dev/null | awk '/inet6 /{sub(/\/.*/,"",$2); print $2}'); do
        own="$own$(canon6 "$a") "
    done
    accept=$(cat "/proc/sys/net/ipv6/conf/$lan/accept_ra" 2>/dev/null)
    for pair in $(ip -6 route show default dev "$lan" 2>/dev/null | awk '{
            gw=""; proto=""
            for(i=1;i<=NF;i++){ if($i=="via")gw=$(i+1); if($i=="proto")proto=$(i+1) }
            if(gw!="") print gw "|" proto
        }'); do
        gw=${pair%%|*}; proto=${pair#*|}
        case "$own" in *" $(canon6 "$gw") "*) continue;; esac
        if [ -n "$proto" ] && [ "$proto" != "ra" ]; then
            echo "双RA检测：LAN($lan) 侧存在非 RA 默认路由 via $gw proto=$proto（如为手动配置可忽略）"
            continue
        fi
        found=1
        mac=$(ip -6 neigh show to "$gw" dev "$lan" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="lladdr") print $(i+1)}')
        echo "【警告】双RA：检测到 LAN($lan) 侧外来 RA 默认网关 $gw${mac:+（MAC $mac）}，与爱快形成双默认网关，客户端可能选错出口、IPv6 时好时坏、出口飘移。"
        echo "  处理：只保留爱快一台发 RA——关闭该设备（多为旁路由）的 RA/DHCPv6 分发（如 ImmortalWrt：网络→接口→LAN→DHCP服务器→IPv6设置，RA服务/DHCPv6服务/NDP代理设为已禁用；如仍发 ULA 前缀，再到全局网络选项清空 IPv6 ULA 前缀），保存应用后客户端断开重连刷新网关；不要改本插件多线配置。"
    done
    if [ "$found" = 0 ]; then
        echo "双RA检测：未在本机路由表发现 LAN($lan) 侧外来 RA 默认网关（本机 fe80 已排除${accept:+，$lan accept_ra=$accept}）。注：本机未必能收到/接受外来 RA，此结果不保证无双 RA，请在客户端核查 IPv6 默认网关是否只有一个且指向爱快（Windows: ipconfig /all；Linux: ip -6 route show default；macOS: netstat -rn -f inet6）。"
    fi
}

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
    # one grep over all cmdlines (quiet on /proc races, far fewer forks than
    # tr+grep per process -- that scan every 20s x8 WANs starved the web UI)
    grep -a -l "odhcp6c-cb\.sh.* $1 " /proc/[0-9]*/cmdline >/dev/null 2>&1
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
    for c in $(grep -a -l "ipv6multi/script/dhcp6c-cb\.sh" /proc/[0-9]*/cmdline 2>/dev/null); do
        pid=$(echo "$c" | cut -d/ -f3)
        case "$keep" in *" $pid "*) continue;; esac
        kill "$pid" 2>/dev/null
        echo "$(date) 清理孤儿 odhcp6c pid=$pid" >> "$LOG_DIR/dhcp6c.log"
    done
}

start_pd() {
    local pd=$(cfg PD); pd=${pd:-on}
    [ "$pd" = "on" ] || return 0
    mkdir -p "$PD_DIR" "$LOG_DIR"
    # orphan cleanup is for upgrades; throttle it (daemon calls start_pd/20s)
    local _now=$(date +%s 2>/dev/null) _last=0
    [ -f "$LOG_DIR/.orphan-clean" ] && _last=$(cat "$LOG_DIR/.orphan-clean" 2>/dev/null)
    case "$_last" in ''|*[!0-9]*) _last=0;; esac
    if [ $((_now-_last)) -ge 600 ]; then
        echo "$_now" > "$LOG_DIR/.orphan-clean" 2>/dev/null
        cleanup_orphan_pd
    fi
    local iface
    for iface in $(detect_wans); do
        ip link show dev "$iface" >/dev/null 2>&1 || continue
        [ -n "$(own_dhcp6c_pid "$iface")" ] && continue
        if official_dhcp6c "$iface"; then
            echo "$iface 官方 odhcp6c 已在跑，跳过自带 PD" >> "$LOG_DIR/dhcp6c.log"
            continue
        fi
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
                -p "$LOG_DIR/odhcp6c-$iface.pid" "$iface" >>"$LOG_DIR/dhcp6c-$iface.log" 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
        elif command -v odhcp6c >/dev/null 2>&1; then
            odhcp6c -s "$PLUGIN_DIR/script/dhcp6c-cb.sh" -N try -P 0 -t 120 \
                -p "$LOG_DIR/odhcp6c-$iface.pid" "$iface" >>"$LOG_DIR/dhcp6c-$iface.log" 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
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
    ip6t -t mangle -D PREROUTING -j "$CHAIN" 2>/dev/null
    ip6t -t mangle -F "$CHAIN" 2>/dev/null
    ip6t -t mangle -X "$CHAIN" 2>/dev/null
    fw6_clear
    if [ -f "$RADVD_PID" ]; then kill "$(cat "$RADVD_PID" 2>/dev/null)" 2>/dev/null; rm -f "$RADVD_PID"; fi
    echo "$(date) cleared" 
}

apply_rules() {
    start_pd
    local lan=$(resolve_lan)
    local mode=$(cfg MODE); mode=${mode:-balance}
    local primary=$(cfg PRIMARY)
    local ra=$(cfg RA); ra=${ra:-on}
    local lines=$(collect)
    if [ -z "$lines" ]; then
        # firewall state must still follow FW6 config even with no prefix yet
        { echo "未探测到带全局 IPv6 的 WAN 接口，请检查 WAN_IFACES 配置与拨号 IPv6"
          fw6_ensure
          ra_check "$lan"
        } | tee "$STATUS"
        return 1
    fi
    clear_rules >/dev/null 2>&1
    : > "$STATE"; : > "$STATUS"
    parse_fw6_allow
    echo "模式=$mode LAN=$lan RA=$ra IPv6防火墙=$(fw6_enabled && echo on || echo off) 放行=${FW6_ALLOW_OK:-无} 时间=$(date)" >> "$STATUS"
    # mangle chain for device mode
    ip6t -t mangle -N "$CHAIN" 2>/dev/null
    ip6t -t mangle -A PREROUTING -i "$lan" -j "$CHAIN" 2>/dev/null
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
            ip6t -t mangle -A "$CHAIN" -m mac --mac-source "$mac" -j MARK --set-mark $((0x6100+didx)) 2>/dev/null
            echo "设备 $mac -> $wiface (mark $((0x6100+didx)))" >> "$STATUS"
        done
    fi
    # start radvd (bundled musl, fallback system)
    if [ "$ra" = "on" ]; then
        if [ -x "$PLUGIN_DIR/bin/radvd" ] && [ -x "$PLUGIN_DIR/bin/lib/ld-musl-x86_64.so.1" ]; then
            "$PLUGIN_DIR/bin/lib/ld-musl-x86_64.so.1" "$PLUGIN_DIR/bin/radvd" -C "$RADVD_CONF" -p "$RADVD_PID" -m logfile -l "$LOG_DIR/radvd.log" 2>>"$LOG_DIR/radvd.log" 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
            echo "radvd 已启动(内置)" >> "$STATUS"
        elif command -v radvd >/dev/null 2>&1; then
            radvd -C "$RADVD_CONF" -p "$RADVD_PID" -m logfile -l "$LOG_DIR/radvd.log" </dev/null >>"$LOG_DIR/radvd.log" 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
            echo "radvd 已启动(系统)" >> "$STATUS"
        else
            echo "警告: 无 radvd，SLAAC 多前缀分发未生效，策略路由仍已应用" >> "$STATUS"
        fi
    fi
    # stateful IPv6 firewall (clear_rules above removed it; rebuild per FW6)
    local fw6_rc=0
    if fw6_enabled; then
        fw6_ensure >> "$STATUS" 2>&1 || fw6_rc=1
    else
        fw6_ensure >> "$STATUS" 2>&1
        echo "IPv6防火墙=off（$FW6_CHAIN 已清理，WAN IPv6 新入站恢复官方默认 ACCEPT）" >> "$STATUS"
    fi
    ra_check "$lan" >> "$STATUS" 2>&1
    cat "$STATUS"
    return $fw6_rc
}

# exclude UPDATED= timestamps: odhcp6c callbacks rewrite .env on every
# RA refresh, which made snap() change every cycle and the daemon fully
# clear+reapply all rules every 20s (log churn, ip6tables lock contention)
snap() { { collect; cat "$LIST" 2>/dev/null; grep -hv '^UPDATED=' "$PD_DIR"/*.env 2>/dev/null; } | md5sum 2>/dev/null | cut -d' ' -f1; }
daemon() {
    local last=""
    apply_rules
    last=$(snap)
    while true; do
        sleep 20
        start_pd
        # self-heal firewall hooks/rules if the official firewall flushed
        # them (cheap check only, no full reapply); FW6=off clears the chain
        fw6_ensure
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
    fw6) fw6_ensure; fw6_status ;;
    status) cat "$STATUS" 2>/dev/null; echo "--- 当前探测 ---"; collect; echo "--- PD 前缀 ---"; cat "$PD_DIR"/*.env 2>/dev/null; echo "--- 策略规则 ---"; ip -6 rule show 2>/dev/null | grep -E "610[0-9]"; echo "--- IPv6防火墙（实时）---"; fw6_status; echo "--- 双RA检测（实时）---"; ra_check "$(resolve_lan)" ;;
    *) echo "usage: $0 apply|clear|daemon|collect|status|fw6"; exit 1 ;;
esac
