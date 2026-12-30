#!/bin/bash
# vidblock: resolve domains in list.txt, DROP forwarded traffic to those IPs
CHAIN=VIDBLOCK_RRALL
case "$1" in
  start)
    iptables -N "$CHAIN" 2>/dev/null
    iptables -F "$CHAIN" 2>/dev/null
    iptables -C FORWARD -j "$CHAIN" 2>/dev/null || iptables -I FORWARD -j "$CHAIN"
    while read -r dom; do
        case "$dom" in ''|'#'*) continue;; esac
        for ip in $(nslookup "$dom" 2>/dev/null | awk '/^Address: /{print $2}' | grep -E '^[0-9.]+$'); do
            iptables -A "$CHAIN" -d "$ip" -j DROP
            echo "vidblock drop $dom $ip"
        done
    done < "$CONFIG_DIR/list.txt"
    ;;
  stop)
    iptables -D FORWARD -j "$CHAIN" 2>/dev/null
    iptables -F "$CHAIN" 2>/dev/null
    iptables -X "$CHAIN" 2>/dev/null
    ;;
esac
exit 0
