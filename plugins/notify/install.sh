#!/bin/bash
PLUGIN_NAME="notify"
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
        printf "PORT=18085\nAUTOSTART=no\nOPT='%s'\n" "" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/list.txt" ]; then
        umask 077
        cat > "$CONFIG_DIR/list.txt" <<'LISTEOF'
# Bark: 填到 key 为止, 如 https://api.day.app/你的key (自建填 https://你的域名/你的key)
BARK_URL=
# 企业微信群机器人 webhook 完整地址
WECOM_WEBHOOK=
# Telegram: bot token + chat id (需能访问 api.telegram.org)
TG_BOT_TOKEN=
TG_CHAT_ID=
CHECK_SEC=60
PING_GW=yes
PING_EXT=223.5.5.5
# 备用外网目标(任一通即外网通, 防单 IP 误报)
PING_EXT2=114.114.114.114
# 状态连续确认次数(防抖, 1=立即)
FAIL_COUNT=2
# 流量告警: 接口名+上下行合计 Mbps 阈值(空/0=关, 接口名在系统信息/流量统计里看)
TRAFFIC_IFACE=
TRAFFIC_MBPS=0
# 关注的插件名(逗号分隔, 按 pid 文件判断进程是否存活; 插件没启动也会报异常, 只填应常驻的)
WATCH_PLUGINS=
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
