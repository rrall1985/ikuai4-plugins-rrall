#!/bin/bash
PLUGIN_NAME="honk"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" "$CONFIG_DIR/data" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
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
# honk 配置（dae 语法，完整文档 https://daeuniverse.org/honk/）
# ⚠⚠ 实验性/预发布版：TC 后端（不写 datapath 时的默认）需内核 6.12+，爱快 5.10.194 不满足，
# 千万不要删掉下面的 datapath.tun 改用 TC。TUN 后端需 /dev/net/tun，且
# net.ipv4.conf.all.rp_filter 不能为 1（为 1 时 honk 拒绝启动，本插件不会替你改 sysctl）。
# 默认 fallback direct，即使启动成功也不代理流量；确认能跑再逐步改。
# geoip.dat/geosite.dat 已随插件打包（bin/）；更新时把新版放到本配置目录优先使用。
global {
    nfqueue_enable: false
    log_level: info
    dial_mode: domain
    bootstrap_resolver: '223.5.5.5:53'
    # 不要改这一行：必须与启动参数 --data-dir 一致（持久目录）
    data_dir: '__CONFIG_DIR__/data'
}
datapath {
    tun {
        name: honk0
        address4: 198.18.0.1/32
        # IPv6 可用时再取消下面两行，并给 capture 加 ::/0
        #address6: fd00:686f:6e6b:100::1/128
        table: 202
        rule_priority: 10000
        capture {
            0.0.0.0/0
        }
    }
}
node {
    # 改成自己的节点，例如：
    #my_proxy: 'socks5://127.0.0.1:1080'
}
group {
    proxy {
        filter: name('my_proxy')
        policy: selector
    }
}
routing {
    dip(geoip: private) && !dport(53) -> direct(must)
    #dip(geoip: cn) -> direct
    # 节点确认可用后再改成 fallback: proxy，否则可能断网
    fallback: direct
}
# 可选：内置 doona 面板（full 版），取消注释、改监听地址为 LAN IP 并设强 secret 后重启生效。
# 不要把面板端口转发到公网。
#experimental {
#    native_api {
#        enabled: true
#        listen: '192.168.1.1:9527'
#        secret: '改成强随机串'
#        ui: 'embedded'
#    }
#}
PLUGIN_SEED_EOF
        chmod 600 "$CONFIG_DIR/config.dae"
        sed -i "s|__CONFIG_DIR__|$CONFIG_DIR|g" "$CONFIG_DIR/config.dae"
    fi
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
        if [ ! -x "$PLUGIN_DIR/bin/honk-core" ]; then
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
