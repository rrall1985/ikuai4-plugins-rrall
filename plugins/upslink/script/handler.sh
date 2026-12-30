#!/bin/bash
# socat EXEC handler: upslink panel, one HTTP request per connection, token required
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
  /probe)
    ST=$(ups_probe)
    echo "$(date '+%F %T') panel probe -> $ST" >> "$LOG_DIR/upslink.log"
    respond "200 OK" "$PAGE_HEAD<title>UPS联动</title><h3>UPS 状态</h3><pre>$(esc "$(cat "$CONFIG_DIR/status.txt" 2>/dev/null)")</pre><p><a href='/probe?token=$(esc "$TOKEN")'>重新探测</a> | <a href='/?token=$(esc "$TOKEN")'>返回</a></p>"
    ;;
  *)
    [ -f "$CONFIG_DIR/status.txt" ] || ups_probe >/dev/null
    respond "200 OK" "$PAGE_HEAD<title>UPS联动</title><h3>UPS 联动面板</h3><pre>$(esc "$(cat "$CONFIG_DIR/status.txt" 2>/dev/null)")</pre><p><a href='/probe?token=$(esc "$TOKEN")'><b>立即探测</b></a></p><p class=warn>断电停插件/通知默认关; UPSMonitor 无公开 API, http 模式路径需按实际填写, 状态未知时不要开启断电动作。</p>"
    ;;
esac
