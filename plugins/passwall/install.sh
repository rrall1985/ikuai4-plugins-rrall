#!/bin/bash
PLUGIN_NAME="passwall"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" 2>/dev/null
    chmod +x "$PLUGIN_DIR"/bin/* 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf "PORT=7894\nPANEL_PORT=9094\nTRANS_PORT=7895\nAUTOSTART=no\nTRANS=off\nMODE=rule\nCHINA_DIRECT=yes\nSOURCE=manual\nNODE_TYPE=vless\nNODE_PORT=443\nMETHOD=aes-128-gcm\nTLS=yes\nTRANSPORT=tcp\nINSECURE=no\nCONGESTION=bbr\nSUB_URL=''\nSECRET=''\nACL=''\nSERVER=''\nUUID=''\nPASSWORD=''\nSNI=''\nWS_PATH='/'\nWS_HOST=''\n" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    ln -sfn "$PLUGIN_DIR/ui-zashboard" "$CONFIG_DIR/ui"
}
fetch_binaries() {
    LOG_DIR="$LOG_DIR" bash "$PLUGIN_DIR/script/fetch-binary.sh" \
        "$PLUGIN_DIR" "$PLUGIN_DIR/script/download-manifest.sh"
}
case "$1" in
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ ! -x "$PLUGIN_DIR/bin/sing-box" ]; then
            echo "$(date '+%F %T') 核心二进制缺失，开机不下载、不自启；请联网后重新安装/升级" >>"$LOG_DIR/boot.log"
        elif [ "$AUTOSTART" = "yes" ]; then
            "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *)
        if ! fetch_binaries; then
            echo "错误：核心二进制下载/校验失败，已回滚。国内直连上游可能较慢，请检查网络或局域网镜像后重新安装。" >&2
            exit 1
        fi
        register
        ;;
esac
exit 0
