#!/bin/bash
# socat EXEC handler: notify panel, one HTTP request per connection, token required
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
  /test)
    OUT=$(send_notify "爱快通知中心测试" "测试发送 $(date '+%F %T'), 能看到这条说明渠道通" 2>&1); RC=$?
    echo "$(date '+%F %T') panel test rc=$RC" >> "$LOG_DIR/notify.log"
    respond "200 OK" "$PAGE_HEAD<title>通知中心</title><h3>测试发送完成 (rc=$RC)</h3><pre>$(esc "$OUT")</pre><p>请确认手机/群里是否收到。rc 非 0 或未配置渠道时不会收到。</p><a href='/?token=$(esc "$TOKEN")'>返回</a>"
    ;;
  /check)
    ST=$(notify_check)
    respond "200 OK" "$PAGE_HEAD<title>通知中心</title><h3>当前检测</h3><pre>$(esc "$(cat "$CONFIG_DIR/status.txt" 2>/dev/null)")</pre><p>状态串: $(esc "$ST")</p><a href='/?token=$(esc "$TOKEN")'>返回</a>"
    ;;
  *)
    [ -f "$CONFIG_DIR/status.txt" ] || notify_check >/dev/null
    respond "200 OK" "$PAGE_HEAD<title>通知中心</title><h3>通知中心面板</h3><pre>$(esc "$(cat "$CONFIG_DIR/status.txt" 2>/dev/null)")</pre><p><a href='/test?token=$(esc "$TOKEN")'><b>测试发送</b></a> | <a href='/check?token=$(esc "$TOKEN")'>立即检测</a></p><p class=warn>守护循环默认不启动; 启动后状态变化才推送, 首次只建基线。</p>"
    ;;
esac
