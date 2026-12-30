#!/bin/bash
# 流量统计守护: 采样 /proc/net/dev + 邻居表 + conntrack 计数
# 局限: 只有接口级总量与在线 IP, 不是按域名/应用统计
. "$CONFIG_DIR/config.sh" 2>/dev/null
CSV="$CONFIG_DIR/traffic.csv"
PREV="$CONFIG_DIR/.prev"
trap 'exit 0' TERM INT
sleep_secs() { local n=$1; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done; }
sample() {
    # 目标接口: list.txt 第一行, all/空=全部 (表单「统计目标接口」写入)
    local TARGET=$(grep -v '^[[:space:]]*#' "$CONFIG_DIR/list.txt" 2>/dev/null | grep -v '^[[:space:]]*$' | head -n1 | awk '{print $1}')
    local now=$(date '+%F %T') epoch=$(date +%s)
    [ -f "$CSV" ] || echo "time,iface,rx_bytes,tx_bytes,rx_delta,tx_delta,interval_s" > "$CSV"
    local prev_epoch=0
    [ -f "$PREV" ] && prev_epoch=$(awk '$1=="epoch"{print $2}' "$PREV")
    local interval=0; [ "$prev_epoch" -gt 0 ] && interval=$(( epoch - prev_epoch )); [ "$interval" -lt 0 ] && interval=0
    : > "$PREV.tmp"; echo "epoch $epoch" >> "$PREV.tmp"
    awk -F'[: ]+' 'NR>2{print $2, $3, $11}' /proc/net/dev | while read -r iface rx tx; do
        [ "$iface" = "lo" ] && continue
        [ -n "$TARGET" ] && [ "$TARGET" != "all" ] && [ "$iface" != "$TARGET" ] && continue
        local prx=$(awk -v i="$iface" '$1==i{print $2}' "$PREV" 2>/dev/null)
        local ptx=$(awk -v i="$iface" '$1==i{print $3}' "$PREV" 2>/dev/null)
        local drx="" dtx=""
        if [ -n "$prx" ] && [ "$rx" -ge "$prx" ] 2>/dev/null; then drx=$((rx-prx)); fi
        if [ -n "$ptx" ] && [ "$tx" -ge "$ptx" ] 2>/dev/null; then dtx=$((tx-ptx)); fi
        echo "$now,$iface,$rx,$tx,${drx:-},${dtx:-},$interval" >> "$CSV"
        echo "$iface $rx $tx" >> "$PREV.tmp"
        if [ -n "$drx" ] && [ "$interval" -gt 0 ]; then
            echo "$now $iface 下行增量 $drx B 上行增量 $dtx B (均速 $((drx/interval)) / $((dtx/interval)) B/s, ${interval}s)"
        fi
    done
    mv "$PREV.tmp" "$PREV"
    local online="" ips=""
    if command -v ip >/dev/null 2>&1; then
        ips=$(ip neigh show 2>/dev/null | awk '$1 ~ /^[0-9]+\./ && $NF!="FAILED" && $NF!="INCOMPLETE"{print $1}' | sort -u)
    else
        ips=$(awk 'NR>1 && $3!="00:00:00:00:00:00"{print $1}' /proc/net/arp 2>/dev/null | sort -u)
    fi
    online=$(printf %s "$ips" | grep -c . 2>/dev/null || true)
    local ct=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null || echo "-")
    echo "$now 在线IP $online 个: $(printf %s "$ips" | tr '\n' ' ') conntrack连接数 $ct"
    local sz=$(wc -c < "$CSV" 2>/dev/null || echo 0)
    if [ "$sz" -gt 2097152 ]; then tail -n 5000 "$CSV" > "$CSV.tmp" && mv "$CSV.tmp" "$CSV"; fi
}
echo "$(date '+%F %T') traffic 守护启动, 间隔 ${OPT:-5} 分钟 (接口级统计, 非按域名)"
while :; do
    sample
    . "$CONFIG_DIR/config.sh" 2>/dev/null
    sleep_secs $(( ${OPT:-5} * 60 ))
done
