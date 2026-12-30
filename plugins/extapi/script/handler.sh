#!/bin/bash
# socat EXEC handler: one HTTP request per connection
. "$CONFIG_DIR/config.sh" 2>/dev/null
read -r REQ || exit 0
while read -r line; do case "$line" in ""|$'\r') break;; esac; done
case "$REQ" in
  *"token=$OPT"*)
    UP=$(cut -d. -f1 /proc/uptime 2>/dev/null)
    LOAD=$(cut -d" " -f1-3 /proc/loadavg 2>/dev/null)
    MEM=$(awk '/MemAvailable/{print $2}' /proc/meminfo 2>/dev/null)
    BODY="{\"ok\":true,\"uptime_s\":${UP:-0},\"load\":\"$LOAD\",\"mem_available_kb\":${MEM:-0},\"lan_ip\":\"$LAN_IP\"}"
    printf "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s" "${#BODY}" "$BODY"
    ;;
  *)
    BODY='{"ok":false,"error":"bad token"}'
    printf "HTTP/1.1 403 Forbidden\r\nContent-Type: application/json\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s" "${#BODY}" "$BODY"
    ;;
esac
