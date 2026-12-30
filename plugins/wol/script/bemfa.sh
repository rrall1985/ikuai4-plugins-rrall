#!/bin/bash
# Bemfa MQTT daemon: keeps one mqtt_session.sh connected via socat,
# reconnecting with backoff. Started/stopped by service.sh only when
# BEMFA_ENABLED=yes (default off). Logs go to wol.log via stderr.
[ -n "$CONFIG_DIR" ] && [ -f "$CONFIG_DIR/config.sh" ] && . "$CONFIG_DIR/config.sh" 2>/dev/null
PLUGIN_DIR=${PLUGIN_DIR:-$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)}
. "$PLUGIN_DIR/script/lib.sh"

SOCAT=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
if [ ! -x "$SOCAT" ]; then
    wol_log "bemfa daemon: socat not found, cannot connect"
    exit 1
fi

CHILD=""
trap '[ -n "$CHILD" ] && { pkill -P $CHILD 2>/dev/null; kill $CHILD 2>/dev/null; }; wol_log "bemfa daemon stopped"; exit 0' TERM INT

backoff=5
while :; do
    [ -f "$CONFIG_DIR/config.sh" ] && . "$CONFIG_DIR/config.sh" 2>/dev/null
    if [ "${BEMFA_ENABLED:-no}" != "yes" ]; then
        wol_log "bemfa daemon: disabled in config, exiting"
        exit 0
    fi
    BEMFA_HOST=${BEMFA_HOST:-bemfa.com}
    BEMFA_PORT=${BEMFA_PORT:-9501}
    wol_log "bemfa daemon: connecting $BEMFA_HOST:$BEMFA_PORT topic=$BEMFA_TOPIC"
    start_ts=$(date +%s)
    "$SOCAT" "TCP:$BEMFA_HOST:$BEMFA_PORT,connect-timeout=10" \
        "EXEC:$PLUGIN_DIR/script/mqtt_session.sh" </dev/null >>"$LOG_DIR/wol.log" 2>&1 &
    CHILD=$!
    wait $CHILD
    rc=$?
    CHILD=""
    now=$(date +%s)
    if [ $((now - start_ts)) -ge 60 ]; then backoff=5; fi
    wol_log "bemfa daemon: session ended rc=$rc, reconnect in ${backoff}s"
    sleep $backoff &
    wait $!
    backoff=$((backoff * 2))
    [ $backoff -gt 60 ] && backoff=60
done
