#!/bin/bash /etc/ikcommon
# ShellCrash 中心部署（rrall 自研表单版）：mihomo 核心 + 透明代理中心部署，
# 订阅可经本地 Sub-Store 插件转换。默认关、默认不自启、透明代理默认关。
PLUGIN_NAME="shellcrash"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
YAML="$CONFIG_DIR/config.yaml"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

lan_ip() {
    local ip=""
    for dev in lan1 br-lan eth0; do
        ip=$(ip -4 addr show dev "$dev" 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}')
        [ -n "$ip" ] && { echo "$ip"; return; }
    done
    ip -4 addr show scope global 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}'
}
is_running() {
    [ -f "$PID_FILE" ] || return 1
    local pid=$(cat "$PID_FILE" 2>/dev/null)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "mihomo" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }
valid_port() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge 1024 ] && [ "$1" -le 65535 ]; }

load_config() {
    PORT=17890; PANEL_PORT=19999; TRANS_PORT=17893; AUTOSTART=no
    TRANS=off; MODE=rule; IPV6=yes; DNS_MODE=fake-ip; RULESET=meta; ADS=no
    USE_SUB=no; SUB_PORT=3001; TEMPLATE=ACL4SSR_Online_Full.ini
    SUB_URL=""; SUB_TOKEN=""; SECRET=""
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
    return 0
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    {
        printf 'PORT=%s\nPANEL_PORT=%s\nTRANS_PORT=%s\nAUTOSTART=%s\n' "$PORT" "$PANEL_PORT" "$TRANS_PORT" "$AUTOSTART"
        printf 'TRANS=%s\nMODE=%s\nIPV6=%s\nDNS_MODE=%s\nUSE_SUB=%s\nSUB_PORT=%s\nTEMPLATE=%s\nRULESET=%s\nADS=%s\n' \
            "$TRANS" "$MODE" "$IPV6" "$DNS_MODE" "$USE_SUB" "$SUB_PORT" "$TEMPLATE" "$RULESET" "$ADS"
        printf "SUB_URL='%s'\nSUB_TOKEN='%s'\nSECRET='%s'\n" "$SUB_URL" "$SUB_TOKEN" "$SECRET"
    } > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT panel_port=$PANEL_PORT trans_port=$TRANS_PORT autostart=$AUTOSTART
    local trans=$TRANS mode=$MODE ipv6=$IPV6 dns_mode=$DNS_MODE use_sub=$USE_SUB
    local sub_port=$SUB_PORT template=$TEMPLATE sub_url=$SUB_URL sub_token=$SUB_TOKEN secret=$SECRET
    local ruleset=$RULESET ads=$ADS
    local extra="混合 $port，面板 http://$ip:$panel_port/ui，透明代理 $trans"
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ panel_port:int
    json_append __json_result__ trans_port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ trans:str
    json_append __json_result__ mode:str
    json_append __json_result__ ipv6:str
    json_append __json_result__ dns_mode:str
    json_append __json_result__ use_sub:str
    json_append __json_result__ sub_port:int
    json_append __json_result__ template:str
    json_append __json_result__ sub_url:str
    json_append __json_result__ sub_token:str
    json_append __json_result__ secret:str
    json_append __json_result__ ruleset:str
    json_append __json_result__ ads:str
    json_append __json_result__ ip:str
    json_append __json_result__ extra:str
    json_append __json_result__ log_b64:str
    return 0
}

urlencode() {
    printf %s "$1" | od -An -tx1 | tr -d ' \n' | sed 's/../%&/g'
}

# 把表单项 patch 到 YAML 文件 $1（顶层标量 + tun 开关），不碰节点/规则。
apply_form() {
    local f=$1
    set_top() {
        if grep -q "^$1:" "$f"; then sed -i "s|^$1:.*|$1: $2|" "$f";
        else printf '%s: %s\n' "$1" "$2" >> "$f"; fi
    }
    set_top mixed-port "$PORT"
    set_top mode "$MODE"
    set_top allow-lan true
    [ "$IPV6" = "yes" ] && set_top ipv6 true || set_top ipv6 false
    if grep -q '^external-controller:' "$f"; then
        sed -i "s|^external-controller:.*|external-controller: 0.0.0.0:$PANEL_PORT|" "$f"
    else printf 'external-controller: 0.0.0.0:%s\n' "$PANEL_PORT" >> "$f"; fi
    grep -q '^external-ui:' "$f" || printf 'external-ui: ui\n' >> "$f"
    sed -i '/^#\{0,1\}[[:space:]]*secret:/d' "$f"
    if [ -n "$SECRET" ]; then
        awk -v s="secret: $SECRET" '{print} /^external-controller:/{print s}' "$f" > "$f.awk" && mv "$f.awk" "$f"
    fi
    case "$TRANS" in
        tproxy) set_top tproxy-port "$TRANS_PORT";;
        redir)  set_top redir-port "$TRANS_PORT";;
    esac
    # tun 块：先删旧块（tun: 起、后续缩进/空行），需要时再追加
    awk '/^tun:/{skip=1;next} skip&&/^[[:space:]]/{next} skip&&/^$/{next} {skip=0;print}' "$f" > "$f.awk" && mv "$f.awk" "$f"
    if [ "$TRANS" = "tun" ]; then
        cat >> "$f" <<'EOF'
tun:
  enable: true
  stack: system
  auto-route: true
  auto-detect-interface: true
  dns-hijack:
    - any:53
EOF
    fi
    apply_ruleset "$f"
}

# 规则预设注入（对比选型见 acl4ssr 插件页）：meta 主源 / dustin 国内优化 /
# acl4ssr 经典碎片 / loyalsoldier 极简 / none 不注入。jsDelivr 直链冷启动更稳。
# 只在 rules 头部插入 rrall-* 规则（去广告/AI/Telegram/流媒体走首个代理组，
# Apple/MS/国内直连），其余落回订阅自带规则；重复 apply 先删旧注入，幂等。
apply_ruleset() {
    local f=$1 grp prov="$CONFIG_DIR/.rr-prov" rules="$CONFIG_DIR/.rr-rules"
    sed -i '/RULE-SET,rrall-/d; /^  rrall-[a-z-]*: {type: http/d' "$f"
    [ "$RULESET" = none ] && return 0
    grp=$(awk '/^proxy-groups:/{g=1;next} g&&/name:/{sub(/.*name:[[:space:]]*/,""); gsub(/["'"'"',}]/,""); print $1; exit}' "$f")
    [ -n "$grp" ] || grp=PROXY
    mkdir -p "$CONFIG_DIR"; : > "$prov"; : > "$rules"
    rp() { # name behavior format url target [no-resolve]
        printf '  %s: {type: http, behavior: %s, format: %s, interval: 86400, path: ./ruleset/%s.%s, url: "%s"}\n' \
            "$1" "$2" "$3" "$1" "$3" "$4" >> "$prov"
        printf '  - RULE-SET,%s,%s%s\n' "$1" "$5" "${6:+,$6}" >> "$rules"
    }
    case "$RULESET" in
    meta)
        B="https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta"
        [ "$ADS" = yes ] && rp rrall-ads domain mrs "$B/geo/geosite/category-ads-all.mrs" REJECT
        rp rrall-ai domain mrs "$B/geo/geosite/category-ai-%21cn.mrs" "$grp"
        rp rrall-tg domain mrs "$B/geo/geosite/telegram.mrs" "$grp"
        rp rrall-tgip ipcidr mrs "$B/geo/geoip/telegram.mrs" "$grp" no-resolve
        rp rrall-netflix domain mrs "$B/geo/geosite/netflix.mrs" "$grp"
        rp rrall-youtube domain mrs "$B/geo/geosite/youtube.mrs" "$grp"
        rp rrall-apple domain mrs "$B/geo/geosite/apple.mrs" DIRECT
        rp rrall-ms domain mrs "$B/geo/geosite/microsoft.mrs" DIRECT
        rp rrall-cn domain mrs "$B/geo/geosite/cn.mrs" DIRECT
        rp rrall-cnip ipcidr mrs "$B/geo/geoip/cn.mrs" DIRECT no-resolve
        ;;
    dustin)
        B="https://cdn.jsdelivr.net/gh/DustinWin/ruleset_geodata@mihomo-ruleset"
        [ "$ADS" = yes ] && rp rrall-ads domain mrs "$B/ads.mrs" REJECT
        rp rrall-ai domain mrs "$B/ai.mrs" "$grp"
        rp rrall-gamescn domain mrs "$B/games-cn.mrs" DIRECT
        rp rrall-applecn domain mrs "$B/apple-cn.mrs" DIRECT
        rp rrall-mscn domain mrs "$B/microsoft-cn.mrs" DIRECT
        rp rrall-cn domain mrs "$B/cn.mrs" DIRECT
        rp rrall-cnip ipcidr mrs "$B/cnip.mrs" DIRECT no-resolve
        rp rrall-privateip ipcidr mrs "$B/privateip.mrs" DIRECT no-resolve
        ;;
    acl4ssr)
        B="https://cdn.jsdelivr.net/gh/ACL4SSR/ACL4SSR@master/Clash"
        [ "$ADS" = yes ] && rp rrall-ads classical text "$B/BanAD.list" REJECT
        rp rrall-tg classical text "$B/Telegram.list" "$grp"
        rp rrall-netflix classical text "$B/Netflix.list" "$grp"
        rp rrall-apple classical text "$B/Apple.list" DIRECT
        rp rrall-ms classical text "$B/Microsoft.list" DIRECT
        rp rrall-cn classical text "$B/ChinaDomain.list" DIRECT
        rp rrall-cnip classical text "$B/ChinaCompanyIp.list" DIRECT no-resolve
        rp rrall-lan classical text "$B/LocalAreaNetwork.list" DIRECT
        ;;
    loyalsoldier)
        B="https://cdn.jsdelivr.net/gh/Loyalsoldier/clash-rules@release"
        [ "$ADS" = yes ] && rp rrall-ads domain text "$B/reject.txt" REJECT
        rp rrall-proxy domain text "$B/proxy.txt" "$grp"
        rp rrall-tgip ipcidr text "$B/telegramcidr.txt" "$grp" no-resolve
        rp rrall-private domain text "$B/private.txt" DIRECT
        rp rrall-direct domain text "$B/direct.txt" DIRECT
        rp rrall-cnip ipcidr text "$B/cncidr.txt" DIRECT no-resolve
        ;;
    esac
    if grep -q '^rule-providers:' "$f"; then
        sed -i "/^rule-providers:/r $prov" "$f"
    else
        printf 'rule-providers:\n' >> "$f"; cat "$prov" >> "$f"
    fi
    if grep -q '^rules:' "$f"; then
        sed -i "/^rules:/r $rules" "$f"
    else
        printf 'rules:\n' >> "$f"; cat "$rules" >> "$f"; printf '  - MATCH,%s\n' "$grp" >> "$f"
    fi
    rm -f "$prov" "$rules"
}

gen_minimal() {
    umask 077
    cat > "$YAML" <<EOF
mixed-port: $PORT
allow-lan: true
bind-address: '*'
mode: $MODE
log-level: info
ipv6: $([ "$IPV6" = "yes" ] && echo true || echo false)
external-controller: 0.0.0.0:$PANEL_PORT
external-ui: ui
dns:
  enable: true
  listen: 0.0.0.0:11053
  enhanced-mode: $DNS_MODE
  fake-ip-range: 198.18.0.1/16
  nameserver: [223.5.5.5, 119.29.29.29]
proxies: []
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - MATCH,PROXY
EOF
    chmod 600 "$YAML"
}

# 拉订阅：SUB_URL 填 Sub-Store 下载链接（target=ClashMeta）或 clash 订阅。校验不过不落盘。
fetch_config() {
    load_config
    [ -n "$SUB_URL" ] || { echo "未填订阅链接"; return 1; }
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"; umask 077
    local url tmp="$CONFIG_DIR/.config.yaml.tmp"
    url="$SUB_URL"  # Sub-Store 下载链接或 clash 订阅直拉
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --max-time 60 -o "$tmp" "$url" 2>>"$LOG_FILE" || { rm -f "$tmp"; echo "订阅拉取失败（Sub-Store 是否已启动？见日志）"; return 1; }
    else
        wget -q -T 60 -O "$tmp" "$url" 2>>"$LOG_FILE" || { rm -f "$tmp"; echo "订阅拉取失败（Sub-Store 是否已启动？见日志）"; return 1; }
    fi
    [ -s "$tmp" ] && grep -q '^proxies:' "$tmp" || { rm -f "$tmp"; echo "订阅内容不是 clash 配置，未落盘"; return 1; }
    apply_form "$tmp"
    if [ -x "$PLUGIN_DIR/bin/mihomo" ]; then
        "$PLUGIN_DIR/bin/mihomo" -t -d "$CONFIG_DIR" -f "$tmp" >"$LOG_DIR/check.log" 2>&1 || \
            { rm -f "$tmp"; echo "mihomo 校验不通过，未落盘（见 check.log）"; return 1; }
    fi
    chmod 600 "$tmp" && mv "$tmp" "$YAML"
    echo "$(date '+%F %T') 订阅配置已更新" >> "$LOG_FILE"
    return 0
}
update_config() { fetch_config; }

set_config() {
    load_config
    valid_port "$port" || { echo "混合端口不合法"; return 1; }
    valid_port "$panel_port" || { echo "面板端口不合法"; return 1; }
    valid_port "$trans_port" || { echo "透明代理端口不合法"; return 1; }
    valid_port "$sub_port" || { echo "Sub-Store 端口不合法"; return 1; }
    [ "$port" != "$panel_port" ] || { echo "混合/面板端口不能相同"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$trans" in off|tproxy|redir|tun) ;; *) echo "透明代理模式不合法"; return 1;; esac
    case "$mode" in rule|global|direct) ;; *) echo "运行模式不合法"; return 1;; esac
    case "$ipv6" in yes|no) ;; *) echo "IPv6 参数不合法"; return 1;; esac
    case "$dns_mode" in fake-ip|redir-host) ;; *) echo "DNS 模式不合法"; return 1;; esac
    case "$use_sub" in yes|no) ;; *) echo "Sub-Store 参数不合法"; return 1;; esac
    case "$ruleset" in none|meta|dustin|acl4ssr|loyalsoldier) ;; *) echo "规则预设不合法"; return 1;; esac
    case "$ads" in yes|no) ;; *) echo "去广告参数不合法"; return 1;; esac
    case "$template" in ACL4SSR.ini|ACL4SSR_Online.ini|ACL4SSR_Online_Full.ini|ACL4SSR_Online_Mini.ini|ACL4SSR_Mini.ini|ACL4SSR_NoAuto.ini) ;;
        *) echo "转换模板不合法"; return 1;; esac
    case "$sub_url" in ''|http://*|https://*) ;; *) echo "订阅链接须以 http(s):// 开头"; return 1;; esac
    case "$sub_url" in *"'"*|*'"'*|*' '*|*'`'*|*'$'*|*';'*) echo "订阅链接含非法字符"; return 1;; esac
    case "$sub_token" in *[!A-Za-z0-9._-]*) echo "Sub-Store 令牌只允许字母数字 . _ -"; return 1;; esac
    case "$secret" in *[!A-Za-z0-9._-]*) echo "secret 只允许字母数字 . _ -"; return 1;; esac
    if [ -n "$secret" ] && [ "${#secret}" -lt 8 ]; then echo "secret 至少 8 位（或留空）"; return 1; fi
    PORT=$port; PANEL_PORT=$panel_port; TRANS_PORT=$trans_port; AUTOSTART=$autostart
    TRANS=$trans; MODE=$mode; IPV6=$ipv6; DNS_MODE=$dns_mode; USE_SUB=$use_sub
    SUB_PORT=$sub_port; TEMPLATE=$template; SUB_URL=$sub_url; SUB_TOKEN=$sub_token; SECRET=$secret
    RULESET=$ruleset; ADS=$ads
    save_config
    [ -f "$YAML" ] && apply_form "$YAML"
    return 0
}

# 中心部署透明代理：LAN 转发流量进 mihomo（私网直通）。默认 off。
trans_on() {
    case "$TRANS" in
    tproxy)
        modprobe xt_TPROXY 2>/dev/null; modprobe nf_tproxy_core 2>/dev/null
        ip rule add fwmark 0x2/0x2 table 101 2>/dev/null
        ip route add local 0.0.0.0/0 dev lo table 101 2>/dev/null
        iptables -t mangle -N IKSHELLCRASH 2>/dev/null
        iptables -t mangle -F IKSHELLCRASH 2>/dev/null
        for net in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4; do
            iptables -t mangle -A IKSHELLCRASH -d "$net" -j RETURN 2>/dev/null
        done
        iptables -t mangle -A IKSHELLCRASH -p tcp -j TPROXY --on-port "$TRANS_PORT" --tproxy-mark 0x2/0x2 2>/dev/null
        iptables -t mangle -A IKSHELLCRASH -p udp -j TPROXY --on-port "$TRANS_PORT" --tproxy-mark 0x2/0x2 2>/dev/null
        iptables -t mangle -C PREROUTING -j IKSHELLCRASH 2>/dev/null || iptables -t mangle -I PREROUTING -j IKSHELLCRASH 2>/dev/null
        ;;
    redir)
        iptables -t nat -N IKSHELLCRASH 2>/dev/null
        iptables -t nat -F IKSHELLCRASH 2>/dev/null
        for net in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4; do
            iptables -t nat -A IKSHELLCRASH -d "$net" -j RETURN 2>/dev/null
        done
        iptables -t nat -A IKSHELLCRASH -p tcp -j REDIRECT --to-ports "$TRANS_PORT" 2>/dev/null
        iptables -t nat -C PREROUTING -j IKSHELLCRASH 2>/dev/null || iptables -t nat -I PREROUTING -j IKSHELLCRASH 2>/dev/null
        ;;
    esac
}
trans_off() {
    iptables -t mangle -D PREROUTING -j IKSHELLCRASH 2>/dev/null
    iptables -t mangle -F IKSHELLCRASH 2>/dev/null; iptables -t mangle -X IKSHELLCRASH 2>/dev/null
    iptables -t nat -D PREROUTING -j IKSHELLCRASH 2>/dev/null
    iptables -t nat -F IKSHELLCRASH 2>/dev/null; iptables -t nat -X IKSHELLCRASH 2>/dev/null
    ip rule del fwmark 0x2/0x2 table 101 2>/dev/null
    ip route del local 0.0.0.0/0 dev lo table 101 2>/dev/null
}

start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/mihomo" ] || { echo "核心二进制不存在（安装时下载未完成）"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    [ -f "$YAML" ] || gen_minimal
    apply_form "$YAML"
    ln -sfn "$PLUGIN_DIR/ui-zashboard" "$CONFIG_DIR/ui"
    "$PLUGIN_DIR/bin/mihomo" -d "$CONFIG_DIR" -f "$YAML" </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    trans_on
    return 0
}
stop() {
    trans_off
    if is_running; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        sleep 1
        is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
