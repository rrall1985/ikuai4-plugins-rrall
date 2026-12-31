#!/bin/bash
PLUGIN_NAME="bypass_sync"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" "$PLUGIN_DIR"/script/*.sh 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf "PORT=0\nAUTOSTART=no\nOPT='24'\n" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/list.txt" ]; then
        umask 077
        cat > "$CONFIG_DIR/list.txt" <<'LISTEOF'
# 分流规则同步: 默认 dry-run 只下载校验生成预览, 不写路由器
# MODE=apply 时才经本机爱快 API 写规则, 且只动备注 rrall_bypass_<tag>_* 的自有规则
MODE=dryrun
BASE_URL=https://127.0.0.1
USERNAME=admin
PASSWORD=
INSECURE_TLS=yes
CHUNK=500
SRC_ADDR=
# 规则源每行一条: SOURCE=类型|tag|目标|URL
#   isp    目标=自定义运营商名称(之后在多线负载里选该运营商绑定线路)
#   domain 目标=出口接口 wan1/wan2/...(域名分流)
# 下面两行是注释示例, 去掉行首 # 并改成自己的源/目标后再用
#SOURCE=isp|cn|国内IP|https://raw.githubusercontent.com/Loyalsoldier/geoip/release/text/cn.txt
#SOURCE=domain|direct|wan1|https://example.com/direct-domains.txt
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
