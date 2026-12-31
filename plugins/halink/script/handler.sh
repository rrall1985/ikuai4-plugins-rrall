#!/bin/bash
# socat EXEC handler: one HTTP request per connection, read-only.
# GET /state?token=<OPT>  or  Authorization: Bearer <OPT>
# GET /health             -> {"ok":true} (no data, for HA/uptime checks)
PLUGIN_DIR=${PLUGIN_DIR:-$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)}
. "$CONFIG_DIR/config.sh" 2>/dev/null
. "$PLUGIN_DIR/script/lib.sh"

read -r REQ || exit 0
AUTH=""
while read -r line; do
    line=$(printf %s "$line" | tr -d '\r')
    [ -z "$line" ] && break
    case "$line" in
        [Aa]uthorization:*)
            AUTH=$(printf %s "$line" | sed 's/^[Aa]uthorization:[[:space:]]*//') ;;
    esac
done

reply() { # code body
    printf "HTTP/1.1 %s\r\nContent-Type: application/json\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s" \
        "$1" "${#2}" "$2"
}

case "$REQ" in
    "GET /health "*|"GET /health?"*)
        reply "200 OK" '{"ok":true}' ;;
    "GET /state "*|"GET /state?"*)
        ok=no
        [ -n "$OPT" ] && [ "$AUTH" = "Bearer $OPT" ] && ok=yes
        case "$REQ" in *"token=$OPT "*|*"token=$OPT&"*) [ -n "$OPT" ] && ok=yes;; esac
        if [ "$ok" = "yes" ]; then
            BODY=$(collect_state)
            printf %s "$BODY" > "$CONFIG_DIR/state.json" 2>/dev/null
            reply "200 OK" "$BODY"
        else
            reply "403 Forbidden" '{"ok":false,"error":"bad token"}'
        fi ;;
    *)
        reply "404 Not Found" '{"ok":false,"error":"not found, use /state?token=... or /health"}' ;;
esac
