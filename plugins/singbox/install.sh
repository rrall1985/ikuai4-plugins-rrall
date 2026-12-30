#!/bin/bash
PLUGIN_NAME="singbox"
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
        printf "PORT=7891\nPANEL_PORT=9091\nAUTOSTART=no\nOPT='%s'\nUI=zashboard\n" "" > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
    if [ ! -f "$CONFIG_DIR/config.json" ]; then
        umask 077
        cat > "$CONFIG_DIR/config.json" <<'IKCFG_EOF'
{
  "log": { "level": "info", "timestamp": true },
  "dns": {
    "servers": [
      { "type": "udp", "tag": "dns-direct", "server": "223.5.5.5" },
      { "type": "udp", "tag": "dns-backup", "server": "119.29.29.29" }
    ],
    "final": "dns-direct",
    "strategy": "ipv4_only"
  },
  "inbounds": [
    { "type": "mixed", "tag": "mixed-in", "listen": "0.0.0.0", "listen_port": 7891 }
  ],
  "outbounds": [
    { "type": "selector", "tag": "proxy", "outbounds": ["direct"], "default": "direct" },
    { "type": "direct", "tag": "direct" }
  ],
  "route": {
    "rules": [
      { "action": "sniff" },
      { "ip_is_private": true, "outbound": "direct" }
    ],
    "final": "proxy",
    "auto_detect_interface": true,
    "default_domain_resolver": "dns-direct"
  },
  "experimental": {
    "cache_file": { "enabled": true, "path": "cache.db" },
    "clash_api": {
      "external_controller": "0.0.0.0:9091",
      "external_ui": "ui",
      "secret": "",
      "default_mode": "rule"
    }
  }
}
IKCFG_EOF
        chmod 600 "$CONFIG_DIR/config.json"
    fi
    # panel UI for clash_api external_ui (runtime config points here)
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
        if [ ! -x "$PLUGIN_DIR/bin/sing-box" ]; then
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
