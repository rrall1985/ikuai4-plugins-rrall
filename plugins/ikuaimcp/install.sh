#!/bin/sh
PLUGIN_NAME="ikuaimcp"
[ -f /etc/mnt/plugins/configs/config.sh ] && . /etc/mnt/plugins/configs/config.sh
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
SYSROOT=${IKUAIMCP_SYSROOT:-/usr/ikuai}
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" "$SYSROOT/www/plugins" "$SYSROOT/script" "$SYSROOT/function"
    chmod +x "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" "$PLUGIN_DIR"/script/*.sh "$PLUGIN_DIR"/bin/* 2>/dev/null
    rm -rf "$SYSROOT/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "$SYSROOT/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "$SYSROOT/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "$SYSROOT/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "$SYSROOT/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf "PORT=18088\nAUTOSTART=no\nWRITE=no\nOPT='%s'\n" "" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
}
# After an install/upgrade, if the old listener is still running it keeps
# serving the old handler/lib until restarted. Schedule a detached restart
# (setsid: survives the market page / MCP connection that ran install.sh
# closing, and the old socat being stopped) so every update path -- plugin
# market, one-click update-all, MCP plugin_update -- ends on the new code
# without anyone pressing restart in the plugin page.
schedule_restart_if_running() {
    PORT=18088
    [ -f "$CONFIG_DIR/config.sh" ] && . "$CONFIG_DIR/config.sh" 2>/dev/null
    local pid=""
    [ -f "$LOG_DIR/$PLUGIN_NAME.pid" ] && pid=$(cat "$LOG_DIR/$PLUGIN_NAME.pid" 2>/dev/null)
    case "$pid" in ''|*[!0-9]*) pid="";; esac
    if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
        pid=""
        if command -v pgrep >/dev/null 2>&1; then
            pid=$(pgrep -f "TCP-LISTEN:$PORT," 2>/dev/null | head -n 1)
        fi
        case "$pid" in ''|*[!0-9]*) return 0;; esac
        kill -0 "$pid" 2>/dev/null || return 0
    fi
    local script=${IKUAIMCP_RESTART_SCRIPT:-$SYSROOT/script/plugin_$PLUGIN_NAME.sh}
    printf '%s auto-restart scheduled after %s (old listener pid=%s)\n' \
        "$(date '+%F %T' 2>/dev/null)" "${1:-upgrade}" "$pid" >> "$LOG_DIR/$PLUGIN_NAME.log" 2>/dev/null
    if command -v setsid >/dev/null 2>&1; then
        IKUAIMCP_AUTO_RESTART=1 setsid sh -c \
            'sleep 2; exec "$1" restart' _ "$script" \
            </dev/null >>"$LOG_DIR/$PLUGIN_NAME.log" 2>&1 3>&- 4>&- 5>&- &
    else
        ( trap '' HUP; sleep 2
          IKUAIMCP_AUTO_RESTART=1 "$script" restart
        ) </dev/null >>"$LOG_DIR/$PLUGIN_NAME.log" 2>&1 3>&- 4>&- 5>&- &
    fi
}
case "$1" in
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ "$AUTOSTART" = "yes" ]; then
            "$SYSROOT/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    new|upgrade)
        register
        schedule_restart_if_running "$1"
        ;;
    *) register ;;
esac
exit 0
