#!/bin/bash
# socat EXEC handler: WOL panel + webhook entry, one HTTP request per
# connection. Auth: ?token= / Authorization: Bearer / X-API-Token.
#   GET  /              panel (device list, wake buttons)
#   GET  /wake, /wakeall
#   POST /webhook       inbound wake command (WeCom relay / automation):
#                       JSON {"content":"唤醒 NAS"} / {"device":"NAS"}
#                       or plain text body. Gated by WECOM_ENABLED.
#                       The WeCom group robot itself can only post into
#                       the group, so results go back via its webhook.
. "$CONFIG_DIR/config.sh" 2>/dev/null
PLUGIN_DIR=${PLUGIN_DIR:-$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)}
. "$PLUGIN_DIR/script/lib.sh"
LIST="$CONFIG_DIR/list.txt"
read -r REQ || exit 0
CLEN=0; AUTH=""; XTOKEN=""
while read -r line; do
    line=$(printf %s "$line" | tr -d '\r')
    [ -z "$line" ] && break
    hname=$(printf %s "${line%%:*}" | tr 'A-Z' 'a-z')
    hval=$(printf %s "${line#*:}" | sed 's/^[[:space:]]*//')
    case "$hname" in
        content-length) CLEN=$hval ;;
        authorization)  AUTH=$hval ;;
        x-api-token)    XTOKEN=$hval ;;
    esac
done
case "$CLEN" in ''|*[!0-9]*) CLEN=0;; esac
METHOD=$(printf %s "$REQ" | awk '{print $1}')
PATHQ=$(printf %s "$REQ" | awk '{print $2}')
ROUTE=${PATHQ%%\?*}; QUERY=${PATHQ#*\?}
[ "$QUERY" = "$PATHQ" ] && QUERY=""
param() { printf %s "$QUERY" | tr '&' '\n' | sed -n "s/^$1=//p" | head -n1; }
esc() { printf %s "$1" | sed 's/&/\&amp;/g;s/</\&lt;/g;s/>/\&gt;/g;s/"/\&quot;/g'; }
respond() { # code body [content-type]
    local len=$(printf %s "$2" | wc -c)
    printf "HTTP/1.1 %s\r\nContent-Type: %s\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s" \
        "$1" "${3:-text/html; charset=utf-8}" "$len" "$2"
}
respond_json() { # code ok msg
    respond "$1" "{\"ok\":$2,\"msg\":\"$(json_esc "$3")\"}" "application/json; charset=utf-8"
}
TOKEN=$(param token)
[ -n "$TOKEN" ] || { case "$AUTH" in [Bb]earer\ *) TOKEN=${AUTH#* };; esac; }
[ -n "$TOKEN" ] || TOKEN=$XTOKEN
if [ -z "$OPT" ] || [ "$TOKEN" != "$OPT" ]; then
    case "$ROUTE" in
        /webhook|/webhook/wecom) respond_json "403 Forbidden" false "bad token" ;;
        *) respond "403 Forbidden" "<h3>403 bad token</h3>" ;;
    esac
    exit 0
fi
case "$METHOD $ROUTE" in
  "POST /webhook"|"POST /webhook/wecom")
    if [ "${WECOM_ENABLED:-no}" != "yes" ]; then
        respond_json "403 Forbidden" false "企业微信入口未开启（插件管理页打开开关并保存）"
        exit 0
    fi
    if [ "$CLEN" -gt 65536 ]; then
        respond_json "413 Payload Too Large" false "body too large"
        exit 0
    fi
    BODY=""
    [ "$CLEN" -gt 0 ] && BODY=$(head -c "$CLEN")
    CMD=$(json_get_str "$BODY" content)
    [ -n "$CMD" ] || CMD=$(json_get_str "$BODY" device)
    [ -n "$CMD" ] || CMD=$(json_get_str "$BODY" text)
    [ -n "$CMD" ] || CMD=$(json_get_str "$BODY" command)
    [ -n "$CMD" ] || CMD=$BODY
    MSG=$(wake_command "$CMD" ""); RC=$?
    wol_log "webhook cmd=$CMD rc=$RC $MSG"
    if [ $RC -eq 0 ]; then
        respond_json "200 OK" true "$MSG"
    elif [ $RC -eq 2 ]; then
        respond_json "200 OK" true "$MSG"
    else
        respond_json "400 Bad Request" false "$MSG"
    fi
    ;;
  "GET /webhook"|"GET /webhook/wecom")
    respond_json "405 Method Not Allowed" false "POST JSON {\"content\":\"唤醒 设备名\"} 到本地址（带 token）"
    ;;
  "GET /wake")
    MAC=$(param mac); BCAST=$(param bcast)
    if wake_one "$MAC" "$BCAST"; then
        MSG="已发送唤醒包: $(esc "$MAC") -&gt; $(esc "${BCAST:-255.255.255.255}")"
        maybe_notify "已发送唤醒包: $MAC
时间: $(date '+%F %T')"
    else MSG="唤醒失败: MAC/广播地址不合法或发包被拒"; fi
    echo "$(date '+%F %T') wake $MAC $BCAST" >> "$LOG_DIR/wol.log"
    respond "200 OK" "<meta charset=utf-8><h3>$MSG</h3><a href='/?token=$TOKEN'>返回面板</a>"
    ;;
  "GET /wakeall")
    N=$(wake_all)
    echo "$(date '+%F %T') wakeall sent=$N" >> "$LOG_DIR/wol.log"
    [ "$N" -gt 0 ] && maybe_notify "已唤醒全部 $N 台设备
时间: $(date '+%F %T')"
    respond "200 OK" "<meta charset=utf-8><h3>已唤醒 $N 台设备</h3><a href='/?token=$TOKEN'>返回面板</a>"
    ;;
  *)
    ROWS=""
    while read -r name mac bcast rest; do
        case "$name" in ''|'#'*) continue;; esac
        ROWS="$ROWS<tr><td>$(esc "$name")</td><td>$(esc "$mac")</td><td>$(esc "${bcast:-255.255.255.255}")</td><td><a href='/wake?token=$TOKEN&mac=$mac&bcast=${bcast:-255.255.255.255}'>唤醒</a></td></tr>"
    done < "$LIST" 2>/dev/null
    [ -n "$ROWS" ] || ROWS="<tr><td colspan=4>暂无设备，请在插件管理页填写设备列表</td></tr>"
    ENTRY="企业微信入口：$([ "${WECOM_ENABLED:-no}" = yes ] && echo 开 || echo 关)　巴法云 MQTT：$([ "${BEMFA_ENABLED:-no}" = yes ] && echo 开 || echo 关)"
    respond "200 OK" "<meta charset=utf-8><title>网络唤醒</title><h3>网络唤醒面板</h3><p style='color:#888'>$ENTRY</p><p><a href='/wakeall?token=$TOKEN'><b>唤醒全部</b></a></p><table border=1 cellspacing=0 cellpadding=6><tr><th>名称</th><th>MAC</th><th>广播地址</th><th>操作</th></tr>$ROWS</table>"
    ;;
esac
