#!/bin/bash
PLUGIN_NAME="ipv6multi"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" "$PLUGIN_DIR"/script/*.sh "$PLUGIN_DIR"/bin/* "$PLUGIN_DIR"/bin/lib/* 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf "PORT=0\nAUTOSTART=no\nOPT='%s'\n" "" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/list.txt" ]; then
        umask 077
        cat > "$CONFIG_DIR/list.txt" <<'LISTEOF'
# LAN 接口名(以 ip link 为准)
LAN_IFACE=lan1
# WAN 接口列表逗号分隔, 留空自动探测 pppoe*/wan* 带全局IPv6的接口
# 多拨示例: WAN_IFACES=pppoe-wan1,pppoe-wan2,pppoe-wan3
WAN_IFACES=
# 模式: balance=多前缀负载(SLAAC多地址,系统选源) primary=主备(只广播主线前缀) device=按设备MAC选线
MODE=balance
# 主备模式主线接口名
PRIMARY=
# SLAAC 多前缀广播 on/off(内置 radvd)
RA=on
# 自带 odhcp6c 逐线 DHCPv6-PD on/off
PD=on
# IPv6 状态防火墙 on/off(缺省 on, 旧配置无此键也自动开启; on=阻断 WAN 新入站)
FW6=on
# 入站放行端口, 逗号分隔 端口/tcp|udp, 如 51820/udp,28081/tcp; 留空不放行
FW6_ALLOW=
# 按设备模式: DEVICE=MAC WAN接口名 (每行一条)
#DEVICE=aa:bb:cc:dd:ee:ff pppoe-wan2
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
