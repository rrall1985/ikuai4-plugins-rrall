#!/bin/sh
PLUGIN_NAME="wireguard"
[ -f /etc/mnt/plugins/configs/config.sh ] && . /etc/mnt/plugins/configs/config.sh
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" 2>/dev/null
    chmod +x "$PLUGIN_DIR"/bin/* "$PLUGIN_DIR"/bin/lib/* 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf "MODE=server\nPORT=51820\nADDRESS='10.66.66.1/24'\nDNS='223.5.5.5'\nENDPOINT=''\nMTU=1420\nAUTOSTART=no\nNAT=yes\nPEER_PUBKEY=''\nPEER_ENDPOINT=''\nPEER_ALLOWED='10.66.66.0/24'\nPEER_KEEPALIVE=25\nCLIENT_ALLOWED='0.0.0.0/0, ::/0'\n" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
}
case "$1" in
    boot)
        register
        [ -f "$CONFIG_DIR/config.sh" ] && . "$CONFIG_DIR/config.sh"
        if [ "$AUTOSTART" = "yes" ]; then
            "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *)
        register
        ;;
esac
exit 0
