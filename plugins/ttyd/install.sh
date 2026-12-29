#!/bin/bash
# Called by framework: install.sh new|upgrade  (install), install.sh boot (every boot)
PLUGIN_NAME="ttyd"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"

register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/bin/ttyd" "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" 2>/dev/null
    # web page + Action/call backend (RAM rootfs: re-created on every boot)
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" /usr/ikuai/script/plugin_ttyd.sh
    chmod +x /usr/ikuai/script/plugin_ttyd.sh
    ln -sf ../script/plugin_ttyd.sh /usr/ikuai/function/plugin_ttyd
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf 'PORT=7681\nAUTOSTART=no\nUSERNAME=admin\nPASSWORD=%s\n' "''" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
}

case "$1" in
    new|upgrade)
        register
        # do not auto-start on install: user sets a password first
        ;;
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ "$AUTOSTART" = "yes" ]; then
            /usr/ikuai/script/plugin_ttyd.sh start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *)
        register
        ;;
esac
exit 0
