#!/bin/bash
PLUGIN_NAME="openclash"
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
        printf 'PORT=7890\nPANEL_PORT=9090\nAUTOSTART=no\nTPROXY=no\nTPROXY_PORT=7893\nUI=zashboard\n' > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/config.yaml" ]; then
        umask 077
        cat > "$CONFIG_DIR/config.yaml" <<'IKCFG_EOF'
mixed-port: 7890
tproxy-port: 7893
allow-lan: true
bind-address: '*'
mode: rule
log-level: info
external-controller: 0.0.0.0:9090
external-ui: ui
# secret: change-me
dns:
  enable: true
  listen: 0.0.0.0:1053
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  nameserver: [223.5.5.5, 119.29.29.29]
proxies: []
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - MATCH,PROXY
IKCFG_EOF
        chmod 600 "$CONFIG_DIR/config.yaml"
    fi
    # migration: existing config missing external-ui -> append (keep user config)
    if [ -f "$CONFIG_DIR/config.yaml" ] && ! grep -q '^external-ui:' "$CONFIG_DIR/config.yaml"; then
        printf '\nexternal-ui: ui\n' >> "$CONFIG_DIR/config.yaml"
    fi
    # mihomo SAFE_PATHS: external-ui must be under config dir; symlink ui in
    # panel UI selection persisted in config.sh (default zashboard);
    # external-ui stays relative "ui", symlink picks the bundled UI dir
    UI=zashboard
    [ -f "$CONFIG_DIR/config.sh" ] && . "$CONFIG_DIR/config.sh" 2>/dev/null
    case "$UI" in zashboard|metacubexd|yacd) ;; *) UI=zashboard ;; esac
    ln -sfn "$PLUGIN_DIR/ui-$UI" "$CONFIG_DIR/ui"
}
fetch_binaries() {
    # 大二进制安装时下载（binary.json install_time，build.py 生成清单）：
    # 优先局域网镜像缓存、上游官方兜底，sha256 校验，失败回滚不留残。
    # 离线完整包（build.py --offline）已含二进制+戳记，此处自动跳过。
    LOG_DIR="$LOG_DIR" bash "$PLUGIN_DIR/script/fetch-binary.sh" \
        "$PLUGIN_DIR" "$PLUGIN_DIR/script/download-manifest.sh"
}

case "$1" in
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ ! -x "$PLUGIN_DIR/bin/mihomo" ]; then
            echo "$(date '+%F %T') 核心二进制缺失（安装时下载未完成），开机不下载、不自启；请联网后重新安装/升级本插件" >>"$LOG_DIR/boot.log"
        elif [ "$AUTOSTART" = "yes" ]; then
            "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *)
        if ! fetch_binaries; then
            echo "错误：核心二进制下载/校验失败，已回滚（未注册、未留残文件）。国内直连上游可能较慢，请检查网络或局域网镜像后重新安装。" >&2
            exit 1
        fi
        register
        ;;
esac
exit 0
