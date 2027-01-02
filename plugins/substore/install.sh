#!/bin/bash
PLUGIN_NAME="substore"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR/data" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" 2>/dev/null
    chmod +x "$PLUGIN_DIR"/bin/* "$PLUGIN_DIR"/bin/lib/* 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        TOK=$(head -c 24 /dev/urandom 2>/dev/null | od -An -tx1 | tr -d ' \n')
        [ -n "$TOK" ] || TOK="rrallsubstore$(date +%s)"
        printf "PORT=3001\nAUTOSTART=no\nBACKEND_PATH='%s'\n" "$TOK" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
}
fetch_binaries() {
    LOG_DIR="$LOG_DIR" bash "$PLUGIN_DIR/script/fetch-binary.sh" "$PLUGIN_DIR" "$PLUGIN_DIR/script/download-manifest.sh"
}
case "$1" in
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ ! -x "$PLUGIN_DIR/bin/node" ] || [ ! -x "$PLUGIN_DIR/bin/ld-musl-x86_64.so.1" ]; then
            echo "$(date '+%F %T') Node 缺失，开机不下载、不自启" >>"$LOG_DIR/boot.log"
        elif [ "$AUTOSTART" = "yes" ]; then
            "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *)
        if ! fetch_binaries; then echo "错误：Sub-Store 组件下载/校验失败，已回滚。" >&2; exit 1; fi
        register
        ;;
esac
exit 0
