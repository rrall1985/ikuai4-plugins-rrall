#!/bin/bash
PLUGIN_NAME="acme"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" "$CONFIG_DIR/lego" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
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
    if [ ! -f "$CONFIG_DIR/acme.conf" ]; then
        umask 077
        cat > "$CONFIG_DIR/acme.conf" <<'PLUGIN_SEED_EOF'
# ACME 配置（lego）：一行一个 KEY=VALUE，# 开头为注释。含 Token，注意保密。
# 必填：注册邮箱
EMAIL=
# DNS 验证服务商代码（推荐，支持泛域名 *.example.com）；留空则只用 HTTP 验证。
# 常用：cloudflare / alidns（阿里云）/ tencentcloud（腾讯云/DNSPod）/ huaweicloud / duckdns
# 全部服务商与所需环境变量见 https://go-acme.github.io/lego/dns
DNS_PROVIDER=cloudflare
# 按服务商取消注释并填 Token（只给 DNS 编辑的最小权限）：
# Cloudflare:      CLOUDFLARE_DNS_API_TOKEN=
# 阿里云 alidns:   ALICLOUD_ACCESS_KEY=
#                  ALICLOUD_SECRET_KEY=
# 腾讯云:          TENCENTCLOUD_SECRET_ID=
#                  TENCENTCLOUD_SECRET_KEY=
# 可选：CA，默认 Let's Encrypt 正式；先测试可改 letsencrypt-staging（证书不受浏览器信任）
#SERVER=letsencrypt-staging
# 可选：剩余天数小于此值才续期（默认 30）
#RENEW_DAYS=30
PLUGIN_SEED_EOF
        chmod 600 "$CONFIG_DIR/acme.conf"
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
