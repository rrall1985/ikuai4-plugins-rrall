#!/bin/bash
# Called by framework: install.sh new|upgrade (install), install.sh boot (every boot)
PLUGIN_NAME="lucky"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"

register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/bin/lucky" "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" "$PLUGIN_DIR/script/fetch-latest.sh" 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf 'PORT=16601\nAUTOSTART=no\n' > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
}

fetch_binaries() {
    LOG_DIR="$LOG_DIR" bash "$PLUGIN_DIR/script/fetch-binary.sh" \
        "$PLUGIN_DIR" "$PLUGIN_DIR/script/download-manifest.sh"
}

# Install-time latest: probe official release dir for the newest wanji
# (non-Docker) build, beta included (script/fetch-latest.sh). Any
# failure -> return 1 and the caller falls back to the pinned 3.10.0
# (sha256-verified, mirror first). Boot never downloads.
fetch_latest() {
    LOG_DIR="$LOG_DIR" bash "$PLUGIN_DIR/script/fetch-latest.sh" "$PLUGIN_DIR" "$LOG_DIR"
}

case "$1" in
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ ! -x "$PLUGIN_DIR/bin/lucky" ]; then
            echo "$(date '+%F %T') lucky binary missing, boot does not download" >>"$LOG_DIR/boot.log"
        elif [ "$AUTOSTART" = "yes" ]; then
            "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *)
        if fetch_latest; then
            :
        elif ! fetch_binaries; then
            echo "lucky binary download/verify failed, rolled back" >&2
            exit 1
        fi
        register
        ;;
esac
exit 0
