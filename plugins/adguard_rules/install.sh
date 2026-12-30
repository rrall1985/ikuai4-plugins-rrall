#!/bin/bash
PLUGIN_NAME="adguard_rules"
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
        umask 077
        cat > "$CONFIG_DIR/list.txt" <<'LISTEOF'
# 每行一个规则源 URL，支持 AdGuard/adblock（||域名^）、hosts（0.0.0.0 域名）、纯域名列表三种格式
# 元素隐藏规则、例外规则（@@）、通配符域名会被跳过；合并后去重生成 hosts.txt 与 adguard.txt（配置目录内）
# 示例（去掉行首 # 启用，来源请自行确认可信）：
# https://easylist.to/easylist/easylist.txt
# https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts
# https://anti-ad.net/easylist.txt
#
# 可选：更新后推送到 AdGuard Home（去掉行首 # 并改成你的地址/账号/密码，密码不能含空格）
# @agh http://127.0.0.1:3000 用户名 密码
# @agh_name rrall-merged
# AGH 不在本机时，再填一行它能访问到的 hosts.txt 地址，替代默认的本机文件路径：
# @agh_url http://192.168.1.1:8080/hosts.txt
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
