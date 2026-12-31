#!/bin/sh
# odhcp6c callback for ipv6multi: save PD prefix / RA info per WAN iface.
# Args: $1=iface $2=state; env: PREFIXES ADDRESSES RA_ROUTES RA_ADDRESSES ...
unset LD_LIBRARY_PATH
IFACE="$1"; STATE="$2"
CONFIG_DIR="${CONFIG_DIR:-/tmp}"
LOG_DIR="${LOG_DIR:-$CONFIG_DIR}"
PD_DIR="$CONFIG_DIR/pd"
mkdir -p "$PD_DIR" "$LOG_DIR" 2>/dev/null
ENV_FILE="$PD_DIR/$IFACE.env"
echo "$(date) $IFACE $STATE PREFIXES=${PREFIXES:-} ADDRESSES=${ADDRESSES:-} RA_ROUTES=${RA_ROUTES:-} RA_ADDRESSES=${RA_ADDRESSES:-}" >> "$LOG_DIR/dhcp6c-$IFACE.log" 2>/dev/null
case "$STATE" in
    bound|updated|rebound|ra-updated)
        # merge: keep old non-empty fields, update with new non-empty ones
        OLD_PREFIXES=""; OLD_ADDRESSES=""; OLD_RA_ROUTES=""; OLD_RA_ADDRESSES=""
        if [ -f "$ENV_FILE" ]; then
            OLD_PREFIXES=$(grep '^PREFIXES=' "$ENV_FILE" | cut -d= -f2-)
            OLD_ADDRESSES=$(grep '^ADDRESSES=' "$ENV_FILE" | cut -d= -f2-)
            OLD_RA_ROUTES=$(grep '^RA_ROUTES=' "$ENV_FILE" | cut -d= -f2-)
            OLD_RA_ADDRESSES=$(grep '^RA_ADDRESSES=' "$ENV_FILE" | cut -d= -f2-)
        fi
        {
            echo "PREFIXES=${PREFIXES:-$OLD_PREFIXES}"
            echo "ADDRESSES=${ADDRESSES:-$OLD_ADDRESSES}"
            echo "RA_ROUTES=${RA_ROUTES:-$OLD_RA_ROUTES}"
            echo "RA_ADDRESSES=${RA_ADDRESSES:-$OLD_RA_ADDRESSES}"
            echo "UPDATED=$(date +%s)"
        } > "$ENV_FILE.tmp.$$" && mv -f "$ENV_FILE.tmp.$$" "$ENV_FILE"
        ;;
    unbound)
        rm -f "$ENV_FILE"
        ;;
esac
exit 0
