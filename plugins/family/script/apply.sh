#!/bin/bash
# family apply.sh: apply|clear|daemon
# 封禁: iptables FORWARD 头部插入 FAMILY_RRALL 链, 按 MAC/IP DROP (ip6tables 同步按 MAC)
# 限速: tc HTB 挂 LAN 接口 root qdisc (handle 66:), 按目标 IP u32 过滤, 仅下载方向
# 与爱快流控可能冲突: 检测到已有 htb/cake root qdisc 时拒绝动 tc, 只做封禁
CHAIN=FAMILY_RRALL
LIST="$CONFIG_DIR/list.txt"
STATE="$LOG_DIR/family.state"
TC_MARK="$LOG_DIR/family.tc"
log() { echo "$(date '+%F %T') $*"; }
load_opt() { . "$CONFIG_DIR/config.sh" 2>/dev/null; IF=${OPT:-lan1}; }
valid_mac() { printf %s "$1" | grep -qiE '^([0-9a-f]{2}:){5}[0-9a-f]{2}$'; }
valid_ip() {
    local IFS=. a b c d extra
    set -- $1
    [ $# -eq 4 ] || return 1
    for a in "$@"; do
        case "$a" in ''|*[!0-9]*) return 1;; esac
        [ "$a" -le 255 ] || return 1
    done
    return 0
}
to_min() { # HH:MM -> minutes, -1 invalid
    local h=${1%%:*} m=${1##*:}
    case "$h" in ''|*[!0-9]*) echo -1; return;; esac
    case "$m" in ''|*[!0-9]*) echo -1; return;; esac
    h=$((10#$h)); m=$((10#$m))
    if [ "$h" -gt 23 ] || [ "$m" -gt 59 ]; then echo -1; return; fi
    echo $((h*60+m))
}
in_windows() { # now_min windows -> 0 if inside any
    local now=$1 wins=$2 w s e
    [ "$wins" = "-" ] && return 1
    local oldifs=$IFS; IFS=,
    for w in $wins; do
        IFS=$oldifs
        s=$(to_min "${w%%-*}"); e=$(to_min "${w##*-}")
        if [ "$s" -lt 0 ] || [ "$e" -lt 0 ] || [ "$s" -eq "$e" ]; then
            IFS=,; continue
        fi
        if [ "$s" -lt "$e" ]; then
            [ "$now" -ge "$s" ] && [ "$now" -lt "$e" ] && return 0
        else
            { [ "$now" -ge "$s" ] || [ "$now" -lt "$e" ]; } && return 0
        fi
        IFS=,
    done
    IFS=$oldifs
    return 1
}
valid_windows() { # each HH:MM-HH:MM, start!=end
    [ "$1" = "-" ] && return 0
    local oldifs=$IFS w s e; IFS=,
    for w in $1; do
        IFS=$oldifs
        case "$w" in *-*) ;; *) return 1;; esac
        s=$(to_min "${w%%-*}"); e=$(to_min "${w##*-}")
        if [ "$s" -lt 0 ] || [ "$e" -lt 0 ] || [ "$s" -eq "$e" ]; then return 1; fi
        IFS=,
    done
    IFS=$oldifs
    return 0
}

# parse list -> globals: BLOCKED (lines "name mac ip"), RATES (lines "ip rate name"),
# WARNS, DEVICES count. Uses NOW_MIN.
parse_list() {
    BLOCKED=""; RATES=""; WARNS=""; DEVICES=0
    local name mac ip wins rate rest
    while read -r name mac ip wins rate rest; do
        case "$name" in ''|'#'*) continue;; esac
        if [ -z "$mac" ] || [ -z "$ip" ] || [ -z "$wins" ]; then
            WARNS="$WARNS
$name: 字段不足(需 名称 MAC IP 时段 限速), 跳过"; continue
        fi
        [ -z "$rate" ] && rate="-"
        if [ "$mac" != "-" ] && ! valid_mac "$mac"; then
            WARNS="$WARNS
$name: MAC 不合法 $mac, 跳过"; continue
        fi
        if [ "$ip" != "-" ] && ! valid_ip "$ip"; then
            WARNS="$WARNS
$name: IP 不合法 $ip, 跳过"; continue
        fi
        if [ "$mac" = "-" ] && [ "$ip" = "-" ]; then
            WARNS="$WARNS
$name: MAC 与 IP 不能同时为 -, 跳过"; continue
        fi
        if ! valid_windows "$wins"; then
            WARNS="$WARNS
$name: 时段不合法 $wins, 跳过"; continue
        fi
        case "$rate" in
            -|0) rate=0;;
            *[!0-9]*) WARNS="$WARNS
$name: 限速须为整数 Kbps, 跳过"; continue;;
            *) if [ "$rate" -gt 1000000 ]; then
                   WARNS="$WARNS
$name: 限速过大(上限 1000000 Kbps), 跳过"; continue
               fi;;
        esac
        DEVICES=$((DEVICES+1))
        if in_windows "$NOW_MIN" "$wins"; then
            BLOCKED="$BLOCKED
$name $mac $ip"
        fi
        if [ "$rate" -gt 0 ]; then
            if [ "$ip" = "-" ]; then
                WARNS="$WARNS
$name: 限速需要填 IP, 本次不限速"
            else
                RATES="$RATES
$ip $rate $name"
            fi
        fi
    done < "$LIST" 2>/dev/null
}

rebuild_chain() {
    command -v iptables >/dev/null 2>&1 || { log "无 iptables, 无法封禁"; return 1; }
    iptables -N "$CHAIN" 2>/dev/null
    iptables -F "$CHAIN" 2>/dev/null
    iptables -C FORWARD -j "$CHAIN" 2>/dev/null || iptables -I FORWARD 1 -j "$CHAIN" 2>/dev/null
    local name mac ip n=0
    printf '%s\n' "$BLOCKED" | while read -r name mac ip; do
        [ -n "$name" ] || continue
        if [ "$mac" != "-" ]; then
            iptables -A "$CHAIN" -m mac --mac-source "$mac" -j DROP 2>/dev/null \
                || echo "WARN $name MAC 规则添加失败(内核可能不支持 mac 模块)"
        fi
        if [ "$ip" != "-" ]; then
            iptables -A "$CHAIN" -s "$ip" -j DROP 2>/dev/null
            iptables -A "$CHAIN" -d "$ip" -j DROP 2>/dev/null
        fi
    done
    # IPv6: 按 MAC 同步封禁, 防止走 IPv6 绕过 (失败不致命)
    if command -v ip6tables >/dev/null 2>&1; then
        ip6tables -N "$CHAIN" 2>/dev/null
        ip6tables -F "$CHAIN" 2>/dev/null
        ip6tables -C FORWARD -j "$CHAIN" 2>/dev/null || ip6tables -I FORWARD 1 -j "$CHAIN" 2>/dev/null
        printf '%s\n' "$BLOCKED" | while read -r name mac ip; do
            [ -n "$name" ] && [ "$mac" != "-" ] && \
                ip6tables -A "$CHAIN" -m mac --mac-source "$mac" -j DROP 2>/dev/null
        done
    fi
    return 0
}

clear_chain() {
    if command -v iptables >/dev/null 2>&1; then
        n=0; while [ $n -lt 20 ] && iptables -D FORWARD -j "$CHAIN" 2>/dev/null; do n=$((n+1)); done
        iptables -F "$CHAIN" 2>/dev/null
        iptables -X "$CHAIN" 2>/dev/null
    fi
    if command -v ip6tables >/dev/null 2>&1; then
        n=0; while [ $n -lt 20 ] && ip6tables -D FORWARD -j "$CHAIN" 2>/dev/null; do n=$((n+1)); done
        ip6tables -F "$CHAIN" 2>/dev/null
        ip6tables -X "$CHAIN" 2>/dev/null
    fi
}

tc_root() { tc qdisc show dev "$1" 2>/dev/null | awk '$1=="qdisc" && / root /{print $2" "$3; exit}'; }

clear_tc() {
    [ -f "$TC_MARK" ] || return 0
    local ifc=$(cat "$TC_MARK" 2>/dev/null)
    [ -n "$ifc" ] || ifc=$IF
    if command -v tc >/dev/null 2>&1 && [ "$(tc_root "$ifc")" = "htb 66:" ]; then
        tc qdisc del dev "$ifc" root 2>/dev/null && log "已清除 $ifc 上的限速 qdisc"
    fi
    rm -f "$TC_MARK"
}

setup_tc() {
    # RATES empty -> ensure our tc removed
    if [ -z "$(printf %s "$RATES" | grep -v '^$')" ]; then
        clear_tc
        return 0
    fi
    command -v tc >/dev/null 2>&1 || { log "无 tc 命令, 跳过限速"; return 1; }
    case "$IF" in ''|*[!A-Za-z0-9._-]*) log "LAN 接口名不合法: $IF, 跳过限速"; return 1;; esac
    ip link show dev "$IF" >/dev/null 2>&1 || { log "接口 $IF 不存在, 跳过限速(在管理页改 LAN 接口名)"; return 1; }
    local root=$(tc_root "$IF")
    case "$root" in
        "htb 66:") tc qdisc del dev "$IF" root 2>/dev/null;;
        htb*|cake*)
            log "检测到 $IF 已有流控 qdisc($root), 可能与爱快流控冲突, 拒绝接管, 跳过限速(封禁不受影响)"
            return 1;;
        "") ;;
        *) log "将替换 $IF 原有 root qdisc($root) 为 HTB 限速, 清除后恢复内核默认";;
    esac
    tc qdisc add dev "$IF" root handle 66: htb default 999 2>/dev/null \
        || { log "tc qdisc 添加失败(内核可能不支持 HTB), 跳过限速"; return 1; }
    local total=4000mbit
    tc class add dev "$IF" parent 66: classid 66:1 htb rate $total ceil $total 2>/dev/null || total=1000mbit
    if [ "$total" = "1000mbit" ]; then
        tc class add dev "$IF" parent 66: classid 66:1 htb rate $total ceil $total 2>/dev/null \
            || { log "tc class 添加失败, 撤销 qdisc 并跳过限速"; tc qdisc del dev "$IF" root 2>/dev/null; return 1; }
    fi
    tc class add dev "$IF" parent 66:1 classid 66:999 htb rate $total ceil $total 2>/dev/null
    printf '%s\n' "$RATES" | grep -v '^$' > "$LOG_DIR/.family.rates"
    local idx=10 ip rate name ok=0
    while read -r ip rate name; do
        if tc class add dev "$IF" parent 66:1 classid 66:$idx htb rate ${rate}kbit ceil ${rate}kbit 2>/dev/null \
           && tc filter add dev "$IF" protocol ip parent 66: prio $idx u32 match ip dst $ip/32 flowid 66:$idx 2>/dev/null; then
            log "限速 $name $ip 下载 ${rate}Kbps ($IF)"
            ok=$((ok+1))
        else
            log "限速 $name $ip ${rate}Kbps 添加失败"
        fi
        idx=$((idx+1))
    done < "$LOG_DIR/.family.rates"
    rm -f "$LOG_DIR/.family.rates"
    echo "$IF" > "$TC_MARK"
    [ "$ok" -gt 0 ]
}

apply_now() { # $1=force
    load_opt
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    local hm=$(date '+%H:%M')
    NOW_MIN=$(to_min "$hm")
    parse_list
    local hash=$(printf '%s|%s|%s|%s' "$BLOCKED" "$RATES" "$IF" "$WARNS" | cksum | awk '{print $1"-"$2}')
    local old=$(cat "$STATE" 2>/dev/null)
    local chain_ok=0
    # self-heal if iKuai reloads firewall and drops our jump/rules
    if iptables -L "$CHAIN" -n >/dev/null 2>&1 && iptables -C FORWARD -j "$CHAIN" 2>/dev/null; then
        chain_ok=1
        if printf '%s' "$BLOCKED" | awk '$3!="-" && $3!=""{f=1} END{exit !f}'; then
            iptables -L "$CHAIN" -n 2>/dev/null | grep -q DROP || chain_ok=0
        fi
    fi
    if [ "$1" != "force" ] && [ "$hash" = "$old" ] && [ "$chain_ok" = 1 ]; then
        return 0
    fi
    if [ -n "$WARNS" ]; then
        printf '%s\n' "$WARNS" | grep -v '^$' | while read -r w; do log "配置警告: $w"; done
    fi
    rebuild_chain
    setup_tc
    echo "$hash" > "$STATE"
    local nb=$(printf '%s' "$BLOCKED" | grep -c .)
    log "已应用: 设备 $DEVICES 台, 当前封禁 $nb 台 ($(printf '%s' "$BLOCKED" | awk '{printf "%s ", $1}')) 时间 $hm"
    return 0
}

clear_all() {
    load_opt
    clear_chain
    clear_tc
    rm -f "$STATE"
    log "已清除全部封禁链与限速规则"
}

case "$1" in
    apply) apply_now force;;
    clear) clear_all;;
    daemon)
        trap 'clear_all; exit 0' TERM INT
        load_opt
        log "family 守护启动, 每 30 秒按时段评估, LAN 接口 $IF"
        while :; do
            apply_now
            sleep 30 & wait $!
        done
        ;;
    *) echo "usage: $0 apply|clear|daemon"; exit 1;;
esac
exit 0
