#!/bin/bash
# socat EXEC handler: logcenter panel, one HTTP request per connection, token required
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
REFRESH_SEC=$(cfg_get REFRESH_SEC 0); case "$REFRESH_SEC" in 5|10|30|60) REFRESH_META="<meta http-equiv=refresh content=$REFRESH_SEC>";; *) REFRESH_META="";; esac
PAGE_HEAD="<meta charset=utf-8>$REFRESH_META<meta name=viewport content='width=device-width,initial-scale=1'><style>body{font-family:sans-serif;margin:16px}pre{background:#f5f5f5;padding:10px;white-space:pre-wrap;word-break:break-all}table{border-collapse:collapse}td,th{border:1px solid #ccc;padding:6px 10px}.warn{color:#c00}</style>"

SEL=$(param plugin)
case "$SEL" in ''|*[!A-Za-z0-9_-]*) SEL=logcenter;; esac
LINKS=""
for d in "$EXT_PLUGIN_LOG_DIR"/*/; do
    [ -d "$d" ] || continue
    n=$(basename "$d")
    case "$n" in *[!A-Za-z0-9_-]*) continue;; esac
    if [ "$n" = "$SEL" ]; then LINKS="$LINKS <b>$n</b>"
    else LINKS="$LINKS <a href='/?token=$(esc "$TOKEN")&plugin=$n'>$n</a>"; fi
done
[ -n "$LINKS" ] || LINKS="(暂无插件日志目录)"
respond "200 OK" "$PAGE_HEAD<title>日志中心</title><h3>日志中心（只读）</h3><p>插件:$LINKS</p><p>当前: <b>$(esc "$SEL")</b> | <a href='/?token=$(esc "$TOKEN")&plugin=$SEL'>刷新</a></p><pre>$(esc "$(plugin_log_text "$SEL")")</pre><p class=warn>只读查看, 不提供删除/清空。日志可能含敏感信息, 切勿转发端口到公网。</p>"
