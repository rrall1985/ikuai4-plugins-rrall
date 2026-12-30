#!/bin/bash
PLUGIN_NAME="family"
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
        printf "PORT=0\nAUTOSTART=no\nOPT='%s'\n" "lan1" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/list.txt" ]; then
        umask 077
        cat > "$CONFIG_DIR/list.txt" <<'LISTEOF'
# 每行一台设备：名称 MAC IP 时段 限速Kbps（空格分隔，名称不能含空格）
# MAC / IP / 时段 / 限速 不用时填 - ；MAC 与 IP 至少填一个
# 时段为封禁时段（可跨夜，多段用逗号分隔），如 22:00-07:00 或 12:00-13:00,22:30-07:00
# 限速为下载限速 Kbps（需要填 IP），如 5120 表示约 5Mbps；0 或 - 不限速
# 强烈建议在爱快 DHCP 里给设备绑定静态 IP，并关闭手机的随机 MAC，否则封禁/限速会失效
# 示例（去掉行首 # 启用）：
# 小明平板 AA:BB:CC:DD:EE:FF 192.168.1.50 22:00-07:00 5120
# 客厅电视 - 192.168.1.60 - 10240
LISTEOF
        chmod 600 "$CONFIG_DIR/list.txt"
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
