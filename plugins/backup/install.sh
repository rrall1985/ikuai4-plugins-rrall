#!/bin/bash
PLUGIN_NAME="backup"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" "$PLUGIN_DIR"/script/*.sh "$PLUGIN_DIR"/bin/* 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf "PORT=0\nAUTOSTART=no\nOPT='%s'\n" "24" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/list.txt" ]; then
        cat > "$CONFIG_DIR/list.txt" <<'LISTEOF'
# 第一行：目标目录绝对路径；第二行：保留最近几份
# 异地 NFS 示例(飞牛): 目标填挂载点, 再填 NFS_SRC, 插件自动挂载
# /mnt/ikuai-backup
7
# NFS_SRC=192.168.2.3:/fs/1000/nfs/data1/ikuai-backup
# MOUNT_POINT=/mnt/ikuai-backup
VERIFY=yes
LISTEOF
    fi
}
case "$1" in
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ "$AUTOSTART" = "yes" ]; then
            "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *) register ;;
esac
exit 0
