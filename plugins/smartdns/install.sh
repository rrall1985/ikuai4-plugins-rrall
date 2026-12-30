#!/bin/bash
# Called by framework: install.sh new|upgrade (install), install.sh boot (every boot)
PLUGIN_NAME="smartdns"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"

register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/bin/smartdns" "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf 'PORT=6053\nAUTOSTART=no\n' > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/smartdns.conf" ]; then
        umask 077
        cat > "$CONFIG_DIR/smartdns.conf" <<'EOF_CONF'
# SmartDNS 配置，__LAN_IP__/__PORT__ 启动时自动替换为 LAN 地址和插件端口
bind __LAN_IP__:__PORT__
bind-tcp __LAN_IP__:__PORT__
cache-size 4096
prefetch-domain yes
serve-expired yes
# 上游 DNS 示例
server 223.5.5.5
server 119.29.29.29
server-https https://dns.alidns.com/dns-query
EOF_CONF
        chmod 600 "$CONFIG_DIR/smartdns.conf"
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
