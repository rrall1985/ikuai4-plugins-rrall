#!/bin/bash
# socat EXEC handler: WOL panel, one HTTP request per connection
. "$CONFIG_DIR/config.sh" 2>/dev/null
LIST="$CONFIG_DIR/list.txt"
read -r REQ || exit 0
while read -r line; do case "$line" in ""|$'\r') break;; esac; done
PATHQ=$(printf %s "$REQ" | awk '{print $2}')
ROUTE=${PATHQ%%\?*}; QUERY=${PATHQ#*\?}
[ "$QUERY" = "$PATHQ" ] && QUERY=""
param() { printf %s "$QUERY" | tr '&' '\n' | sed -n "s/^$1=//p" | head -n1; }
esc() { printf %s "$1" | sed 's/&/\&amp;/g;s/</\&lt;/g;s/>/\&gt;/g;s/"/\&quot;/g'; }
respond() { # code body
    printf "HTTP/1.1 %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s" "$1" "${#2}" "$2"
}
wake_one() { # mac bcast
    local mac=$(printf %s "$1" | tr -d ':-' | tr 'a-f' 'A-F') bcast=${2:-255.255.255.255}
    case "$mac" in *[!0-9A-F]*|'') return 1;; esac
    [ "${#mac}" -eq 12 ] || return 1
    case "$bcast" in *[!0-9.]*) return 1;; esac
    local hex="FFFFFFFFFFFF" i fmt=""
    for i in $(seq 1 16); do hex="$hex$mac"; done
    i=0
    while [ $i -lt ${#hex} ]; do fmt="$fmt\\x${hex:$i:2}"; i=$((i+2)); done
    local socat=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    if [ -x "$socat" ] && printf "$fmt" | "$socat" - "UDP-DATAGRAM:$bcast:9,broadcast" 2>/dev/null; then
        return 0
    fi
    printf "$fmt" | nc -u -b -w 1 "$bcast" 9 2>/dev/null
}
TOKEN=$(param token)
if [ -z "$OPT" ] || [ "$TOKEN" != "$OPT" ]; then
    respond "403 Forbidden" "<h3>403 bad token</h3>"; exit 0
fi
case "$ROUTE" in
  /wake)
    MAC=$(param mac); BCAST=$(param bcast)
    if wake_one "$MAC" "$BCAST"; then MSG="已发送唤醒包: $(esc "$MAC") -&gt; $(esc "${BCAST:-255.255.255.255}")"
    else MSG="唤醒失败: MAC/广播地址不合法或发包被拒"; fi
    echo "$(date '+%F %T') wake $MAC $BCAST" >> "$LOG_DIR/wol.log"
    respond "200 OK" "<meta charset=utf-8><h3>$MSG</h3><a href='/?token=$TOKEN'>返回面板</a>"
    ;;
  /wakeall)
    N=0
    while read -r name mac bcast rest; do
        case "$name" in ''|'#'*) continue;; esac
        wake_one "$mac" "$bcast" && N=$((N+1))
    done < "$LIST" 2>/dev/null
    echo "$(date '+%F %T') wakeall sent=$N" >> "$LOG_DIR/wol.log"
    respond "200 OK" "<meta charset=utf-8><h3>已唤醒 $N 台设备</h3><a href='/?token=$TOKEN'>返回面板</a>"
    ;;
  *)
    ROWS=""
    while read -r name mac bcast rest; do
        case "$name" in ''|'#'*) continue;; esac
        ROWS="$ROWS<tr><td>$(esc "$name")</td><td>$(esc "$mac")</td><td>$(esc "${bcast:-255.255.255.255}")</td><td><a href='/wake?token=$TOKEN&mac=$mac&bcast=${bcast:-255.255.255.255}'>唤醒</a></td></tr>"
    done < "$LIST" 2>/dev/null
    [ -n "$ROWS" ] || ROWS="<tr><td colspan=4>暂无设备，请在插件管理页填写设备列表</td></tr>"
    respond "200 OK" "<meta charset=utf-8><title>网络唤醒</title><h3>网络唤醒面板</h3><p><a href='/wakeall?token=$TOKEN'><b>唤醒全部</b></a></p><table border=1 cellspacing=0 cellpadding=6><tr><th>名称</th><th>MAC</th><th>广播地址</th><th>操作</th></tr>$ROWS</table>"
    ;;
esac
