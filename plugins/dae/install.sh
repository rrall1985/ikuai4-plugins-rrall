#!/bin/bash
PLUGIN_NAME="dae"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"  /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" "$PLUGIN_DIR"/script/*.sh "$PLUGIN_DIR"/bin/* 2>/dev/null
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
    if [ ! -f "$CONFIG_DIR/config.dae" ]; then
        umask 077
        cat > "$CONFIG_DIR/config.dae" <<'PLUGIN_SEED_EOF'
# dae 配置（官方语法，完整示例见 https://github.com/daeuniverse/dae/blob/main/example.dae）
# ⚠⚠ 实验性：官方最低内核 5.17，爱快内核 5.10.194 低于要求，大概率启动失败。
# 默认不绑任何接口、fallback direct，即使启动成功也不代理流量；确认能跑再逐步改。
# geoip.dat/geosite.dat 已随插件打包（bin/），规则里可用 geoip:/geosite:；
# 要更新 geo 数据，把新版 geoip.dat/geosite.dat 放到本配置目录即可优先使用。
global {
    log_level: info
    dial_mode: domain
    allow_insecure: false
    auto_config_kernel_parameter: false
    # 代理 LAN 流量：取消注释并改成实际 LAN 接口名（爱快常见 lan1）
    #lan_interface: lan1
    # 代理本机流量：取消注释
    #wan_interface: auto
    tcp_check_url: 'http://cp.cloudflare.com,1.1.1.1'
    udp_check_dns: 'dns.google:53,8.8.8.8'
}
node {
    # 改成自己的节点，例如：
    #my_proxy: 'socks5://127.0.0.1:1080'
}
group {
    proxy {
        filter: name(my_proxy)
        policy: selector
    }
}
routing {
    dip(geoip: private) -> direct
    #dip(geoip: cn) -> direct
    #domain(geosite: cn) -> direct
    # 节点确认可用后再改成 fallback: proxy，否则可能断网
    fallback: direct
}
PLUGIN_SEED_EOF
        chmod 600 "$CONFIG_DIR/config.dae"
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
