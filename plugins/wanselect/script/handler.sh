#!/bin/bash
# socat EXEC handler: wanselect panel, one HTTP request per connection, token required
. "$CONFIG_DIR/config.sh" 2>/dev/null
[ -f "$PLUGIN_DIR/script/lib.sh" ] && . "$PLUGIN_DIR/script/lib.sh"
read -r REQ || exit 0
while read -r line; do case "$line" in ""|$'\r') break;; esac; done
PATHQ=$(printf %s "$REQ" | awk '{print $2}')
ROUTE=${PATHQ%%\?*}; QUERY=${PATHQ#*\?}
[ "$QUERY" = "$PATHQ" ] && QUERY=""
param() { printf %s "$QUERY" | tr '&' '\n' | sed -n "s/^$1=//p" | head -n1; }
esc() { printf %s "$1" | sed 's/&/\&amp;/g;s/</\&lt;/g;s/>/\&gt;/g;s/"/\&quot;/g'; }
respond() {
    local len=$(printf %s "$2" | wc -c)
    printf "HTTP/1.1 %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s" "$1" "$len" "$2"
}
TOKEN=$(param token)
if [ -z "$OPT" ] || [ "$TOKEN" != "$OPT" ]; then
    respond "403 Forbidden" "<h3>403 bad token</h3>"; exit 0
fi
PAGE_HEAD="<meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'><style>body{font-family:sans-serif;margin:16px}pre{background:#f5f5f5;padding:10px;white-space:pre-wrap;word-break:break-all}table{border-collapse:collapse}td,th{border:1px solid #ccc;padding:6px 10px}.warn{color:#c00}</style>"

case "$ROUTE" in
  /run)
    ( wan_run >> "$LOG_DIR/wanselect.log" 2>&1 ) </dev/null >/dev/null 2>&1 &
    respond "200 OK" "$PAGE_HEAD<title>多WAN选线</title><h3>测速已在后台启动</h3><p>逐线 ping+下载需数十秒, 稍后刷新面板看结果/CSV。</p><a href='/?token=$(esc "$TOKEN")'>返回面板</a>"
    ;;
  /restore)
    OUT=$(wan_restore 2>&1); RC=$?
    echo "$(date '+%F %T') panel restore rc=$RC $OUT" >> "$LOG_DIR/wanselect.log"
    respond "200 OK" "$PAGE_HEAD<title>多WAN选线</title><h3>恢复默认路由 (rc=$RC)</h3><pre>$(esc "$OUT")</pre><a href='/?token=$(esc "$TOKEN")'>返回面板</a>"
    ;;
  *)
    CSV=$(tail -n 20 "$CONFIG_DIR/wanselect.csv" 2>/dev/null)
    respond "200 OK" "$PAGE_HEAD<title>多WAN选线</title><h3>多WAN测速选线</h3><pre>$(esc "$(cat "$CONFIG_DIR/status.txt" 2>/dev/null || echo 尚未测速)")</pre><h4>最近 CSV</h4><pre>$(esc "${CSV:-暂无}")</pre><p><a href='/run?token=$(esc "$TOKEN")'><b>开始测速</b></a> | <a href='/restore?token=$(esc "$TOKEN")'>恢复切换前路由</a> | <a href='/?token=$(esc "$TOKEN")'>刷新</a></p><p class=warn>自动切换默认路由默认关; 开启后可能与爱快策略路由冲突甚至断网。测速消耗流量。</p>"
    ;;
esac
