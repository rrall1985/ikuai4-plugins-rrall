#!/bin/bash
# 定时测速守护: 启动立即测一次, 之后每 OPT 小时一次
. "$CONFIG_DIR/config.sh" 2>/dev/null
CSV="$CONFIG_DIR/speedtest.csv"
trap 'exit 0' TERM INT
sleep_secs() { local n=$1; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done; }
run_test() {
    local url=$(grep -v '^[[:space:]]*#' "$CONFIG_DIR/list.txt" 2>/dev/null | grep -v '^[[:space:]]*$' | head -n1 | awk '{print $1}')
    [ -n "$url" ] || url="https://speed.cloudflare.com/__down?bytes=10000000"
    local host=$(printf %s "$url" | sed 's#^[a-z]*://##;s#[:/].*##')
    local ping_ms=$(ping -c 4 -W 2 "$host" 2>/dev/null | awk '/min\/avg/{split($0,a,"=");split(a[2],b,"/");gsub(/ /,"",b[2]);print b[2]}')
    local bytes="" secs="" mbps=""
    if command -v curl >/dev/null 2>&1; then
        local out=$(curl -o /dev/null -s --max-time 180 -w '%{size_download} %{time_total}' "$url" 2>/dev/null)
        bytes=$(printf %s "$out" | awk '{print $1}'); secs=$(printf %s "$out" | awk '{print $2}')
    elif command -v wget >/dev/null 2>&1; then
        local t0=$(date +%s)
        wget -q -O /dev/null -T 180 "$url" 2>/dev/null
        secs=$(( $(date +%s) - t0 )); [ "$secs" -lt 1 ] && secs=1
        bytes=$(printf %s "$url" | sed -n 's/.*bytes=\([0-9]*\).*/\1/p')
    else
        echo "$(date '+%F %T') 无 curl/wget, 无法测速"; return 1
    fi
    if [ -n "$bytes" ] && [ "$bytes" != "0" ] && [ -n "$secs" ]; then
        mbps=$(awk -v b="$bytes" -v s="$secs" 'BEGIN{if(s>0)printf "%.2f", b*8/s/1000000; else print ""}')
    fi
    [ -f "$CSV" ] || echo "time,url,bytes,seconds,mbps,ping_ms" > "$CSV"
    echo "$(date '+%F %T'),$url,${bytes:-},${secs:-},${mbps:-},${ping_ms:-}" >> "$CSV"
    echo "$(date '+%F %T') 测速 ${mbps:-?} Mbps (下载 ${bytes:-?} B / ${secs:-?} s, ping ${ping_ms:-?} ms) $url"
    # CSV 超过约 1MB 时只留最近 2000 行
    local sz=$(wc -c < "$CSV" 2>/dev/null || echo 0)
    if [ "$sz" -gt 1048576 ]; then tail -n 2000 "$CSV" > "$CSV.tmp" && mv "$CSV.tmp" "$CSV"; fi
}
echo "$(date '+%F %T') speedtest 守护启动, 间隔 ${OPT:-6} 小时"
while :; do
    run_test
    . "$CONFIG_DIR/config.sh" 2>/dev/null
    sleep_secs $(( ${OPT:-6} * 3600 ))
done
