#!/bin/bash
# wanselect shared helpers; config is KEY=VALUE lines in $CONFIG_DIR/list.txt (never sourced)
cfg_get() { # KEY default
    local v=$(grep "^$1=" "$CONFIG_DIR/list.txt" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '\r')
    [ -n "$v" ] && printf %s "$v" || printf %s "$2"
}
tcp_check() { # host port -> 0 if connectable
    local socat=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    if [ -x "$socat" ]; then
        printf '' | "$socat" - "TCP:$1:$2,connect-timeout=2" >/dev/null 2>&1
        return $?
    fi
    command -v nc >/dev/null 2>&1 && nc -z -w 2 "$1" "$2" >/dev/null 2>&1
}
valid_host() { case "$1" in ''|*[!A-Za-z0-9._-]*) return 1;; *) return 0;; esac; }
valid_port() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }
write_status() { mkdir -p "$CONFIG_DIR"; umask 077; cat > "$CONFIG_DIR/status.txt"; chmod 600 "$CONFIG_DIR/status.txt" 2>/dev/null; }

wan_run() {
    local lock="$CONFIG_DIR/.wan.lock"
    mkdir "$lock" 2>/dev/null || { echo "$(date '+%F %T') 已有测速在进行, 跳过"; return 1; }
    local ifaces=$(cfg_get IFACES "") phost=$(cfg_get PING_HOST 223.5.5.5)
    local url=$(cfg_get DL_URL "") maxsec=$(cfg_get DL_MAX_SEC 15) lossmax=$(cfg_get LOSS_MAX_PCT 100)
    case "$lossmax" in ''|*[!0-9]*) lossmax=100;; esac
    [ "$lossmax" -le 100 ] || lossmax=100
    case "$maxsec" in ''|*[!0-9]*) maxsec=15;; esac
    [ "$maxsec" -ge 3 ] || maxsec=3; [ "$maxsec" -le 60 ] || maxsec=60
    local csv="$CONFIG_DIR/wanselect.csv"
    [ -f "$csv" ] || { umask 077; echo "time,iface,ping_ms,loss_pct,dl_mbps,ok" > "$csv"; chmod 600 "$csv"; }
    local ts=$(date '+%F %T')
    local summary="测速时间: $ts" best="" best_dl=-1 best_ping=999999
    local iface ping_out loss avg dl speed size mbps ok
    for iface in $(printf %s "$ifaces" | tr ',' ' '); do
        case "$iface" in ''|*[!A-Za-z0-9_.-]*) summary="$summary
$iface: 接口名不合法, 跳过"; continue;; esac
        ping_out=$(ping -I "$iface" -c 3 -W 2 "$phost" 2>/dev/null)
        loss=$(printf %s "$ping_out" | sed -n 's/.* \([0-9]*\)% packet loss.*/\1/p' | head -n1)
        avg=$(printf %s "$ping_out" | sed -n 's#.*= [0-9.]*/\([0-9.]*\)/.*#\1#p' | head -n1)
        [ -n "$loss" ] || loss=100; [ -n "$avg" ] || avg=""
        dl=$(curl -s -m "$maxsec" --interface "$iface" -o /dev/null -w '%{speed_download} %{size_download}' "$url" 2>/dev/null)
        speed=$(printf %s "$dl" | awk '{print $1}'); size=$(printf %s "$dl" | awk '{print $2}')
        case "$speed" in ''|*[!0-9.]*) speed=0;; esac
        mbps=$(awk -v s="$speed" 'BEGIN{printf "%.2f", s*8/1000000}')
        ok=no
        if [ "$loss" -le "$lossmax" ]; then
            [ "$loss" -lt 100 ] && ok=yes
            awk -v m="$mbps" 'BEGIN{exit !(m>0)}' && ok=yes
        fi
        echo "$ts,$iface,${avg:-},${loss},${mbps},$ok" >> "$csv"
        summary="$summary
$iface: ping=${avg:-超时}ms 丢包=${loss}% 下载=${mbps}Mbps (${size:-0}B) ok=$ok"
        if [ "$ok" = yes ]; then
            local better=$(awk -v m="$mbps" -v b="$best_dl" -v p="${avg:-999999}" -v bp="$best_ping" \
              'BEGIN{print (m>b || (m==b && p<bp)) ? 1 : 0}')
            if [ "$better" = 1 ]; then best="$iface"; best_dl="$mbps"; best_ping="${avg:-999999}"; fi
        fi
    done
    summary="$summary
最优线: ${best:-无(全部不通)}"
    if [ "$(cfg_get AUTO_SWITCH no)" = "yes" ] && [ -n "$best" ]; then
        local cur_dev=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1); exit}')
        local cur_gw=$(ip route show default 2>/dev/null | awk '{print $3; exit}')
        if [ "$best" = "$cur_dev" ]; then
            summary="$summary
自动切换: 最优线即当前默认出口 $best, 不切换"
        else
            local gw=$(ip route show default dev "$best" 2>/dev/null | awk '{print $3; exit}')
            printf 'gw=%s dev=%s\n' "$cur_gw" "$cur_dev" > "$CONFIG_DIR/prev_route.txt"; chmod 600 "$CONFIG_DIR/prev_route.txt"
            local rc=1
            if [ -n "$gw" ]; then ip route replace default via "$gw" dev "$best" 2>/dev/null && rc=0
            else ip route replace default dev "$best" 2>/dev/null && rc=0; fi
            if [ "$rc" -eq 0 ]; then summary="$summary
自动切换: 已把默认路由切到 $best (gw=${gw:-无})! 原出口 $cur_dev 已记录, 可点恢复。注意爱快策略路由可能覆盖此改动。"
            else summary="$summary
自动切换: 切换到 $best 失败(ip route replace 被拒), 默认路由未改"; fi
        fi
    else
        summary="$summary
自动切换: 关 (AUTO_SWITCH=no, 默认; 只测速不改路由)"
    fi
    printf '%s\n' "$summary" | write_status
    echo "$(date '+%F %T') wanselect 测速完成 best=${best:-none}"
    rmdir "$lock"
    [ -n "$best" ]
}
wan_restore() {
    local gw=$(sed -n 's/.*gw=\([^ ]*\).*/\1/p' "$CONFIG_DIR/prev_route.txt" 2>/dev/null)
    local dev=$(sed -n 's/.*dev=\([^ ]*\).*/\1/p' "$CONFIG_DIR/prev_route.txt" 2>/dev/null)
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) echo "无可恢复的原路由记录"; return 1;; esac
    case "$gw" in *[!0-9.]*) gw="";; esac
    if [ -n "$gw" ]; then ip route replace default via "$gw" dev "$dev" || return 1
    else ip route replace default dev "$dev" || return 1; fi
    echo "$(date '+%F %T') 已恢复默认路由 dev=$dev gw=${gw:-无}"
    return 0
}
