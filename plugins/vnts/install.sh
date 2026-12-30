#!/bin/bash
# Called by framework: install.sh new|upgrade (install), install.sh boot (every boot)
PLUGIN_NAME="vnts"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"

register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/bin/vnts2" "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        cat > "$CONFIG_DIR/config.sh" <<'EOF_CONF'
PORT=29871
AUTOSTART=no
EOF_CONF
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/config.toml" ]; then
        umask 077
        cat > "$CONFIG_DIR/config.toml" <<'EOF_TEXT'
tcp_bind = "[::]:29872"
quic_bind = "[::]:29872"
ws_bind = "[::]:29872"
network = "10.26.0.0/24"
white_list = []
lease_duration = 86400
web_bind = "[::]:29871"
username = "admin"
password = "change-me-please"
persistence = true
[custom_nets]
EOF_TEXT
        chmod 600 "$CONFIG_DIR/config.toml"
    fi
}

case "$1" in
    new|upgrade)
        register
        # do not auto-start on install: user reviews config first
        ;;
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ "$AUTOSTART" = "yes" ]; then
            "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *)
        register
        ;;
esac
exit 0
