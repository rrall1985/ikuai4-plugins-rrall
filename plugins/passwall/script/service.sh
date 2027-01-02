#!/bin/bash /etc/ikcommon
# PassWall 形态分流（rrall 自研表单版，sing-box 核心）：爱快无 LuCI/UCI，
# OpenWrt 原版 PassWall 无法直装，此为同形态自实现。默认关/不自启/透明关。
PLUGIN_NAME="passwall"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
JSON="$CONFIG_DIR/config.json"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

lan_ip() {
    local ip=""
    for dev in lan1 br-lan eth0; do
        ip=$(ip -4 addr show dev "$dev" 2>/dev/null | awk '/inet /{sub(/\/.*/, "", $2); print $2; exit}')
        [ -n "$ip" ] && { echo "$ip"; return; }
    done
    ip -4 addr show scope global 2>/dev/null | awk '/inet /{sub(/\/.*/, "", $2); print $2; exit}'
}
is_running() {
    [ -f "$PID_FILE" ] || return 1
    local pid=$(cat "$PID_FILE" 2>/dev/null)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "sing-box" "/proc/$pid/cmdline" 2>/dev/null
}

# 在线自定义规则：配置目录 custom-rules.txt，页面 textarea 编辑（base64 传输），
# 一行一条，优先于预设/订阅规则。语法（PROXY=代理组/proxy 出站）：
#   DOMAIN,example.com,DIRECT
#   DOMAIN-SUFFIX,example.com,PROXY
#   DOMAIN-KEYWORD,ads,REJECT
#   IP-CIDR,1.2.3.0/24,DIRECT[,no-resolve]   IP-CIDR6,2001:db8::/32,PROXY
# # 开头为注释，空行忽略，最多 500 条。
CUSTOM_FILE="$CONFIG_DIR/custom-rules.txt"
validate_custom_file() {
    awk '
    function trim(s){gsub(/^[ \t]+|[ \t]+$/,"",s); return s}
    function bad(m){printf "自定义规则第 %d 行不合法：%s（%s）", NR, m, $0; exit 1}
    {
        sub(/\r$/,""); line=trim($0)
        if(line=="" || line ~ /^#/) next
        if(++n>500) bad("超过 500 条")
        if(length(line)>253) bad("单行过长")
        k=split(line,a,","); if(k<3||k>4) bad("须为 类型,值,目标[,no-resolve]")
        for(i=1;i<=k;i++) a[i]=trim(a[i])
        t=toupper(a[1]); v=a[2]; g=toupper(a[3])
        if(g!="PROXY"&&g!="DIRECT"&&g!="REJECT") bad("目标须为 PROXY/DIRECT/REJECT")
        if(k==4 && (tolower(a[4])!="no-resolve" || (t!="IP-CIDR"&&t!="IP-CIDR6"))) bad("第 4 段只允许 IP 规则的 no-resolve")
        if(t=="DOMAIN"||t=="DOMAIN-SUFFIX"){
            if(v !~ /^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*$/) bad("域名不合法")
        } else if(t=="DOMAIN-KEYWORD"){
            if(v !~ /^[A-Za-z0-9._-]+$/) bad("关键词不合法")
        } else if(t=="IP-CIDR"){
            if(split(v,b,"/")!=2) bad("IP-CIDR 须带 /前缀")
            if(b[2] !~ /^[0-9]+$/ || b[2]+0>32) bad("IPv4 前缀须 0-32")
            if(split(b[1],o,".")!=4) bad("IPv4 地址不合法")
            for(i=1;i<=4;i++) if(o[i] !~ /^[0-9]+$/ || o[i]+0>255) bad("IPv4 地址不合法")
        } else if(t=="IP-CIDR6"){
            if(split(v,b,"/")!=2 || index(b[1],":")==0) bad("IP-CIDR6 须带 /前缀")
            if(b[2] !~ /^[0-9]+$/ || b[2]+0>128) bad("IPv6 前缀须 0-128")
            if(b[1] !~ /^[0-9A-Fa-f:.]+$/) bad("IPv6 地址不合法")
        } else bad("类型须为 DOMAIN/DOMAIN-SUFFIX/DOMAIN-KEYWORD/IP-CIDR/IP-CIDR6")
    }' "$1"
}
# set_config 里调用：页面带 custom_rules_b64 才更新（空串=清空）；校验不过不落盘。
save_custom_rules() {
    [ -n "${custom_rules_b64+x}" ] || return 0
    case "$custom_rules_b64" in *[!A-Za-z0-9+/=]*) echo "自定义规则编码不合法"; return 1;; esac
    [ "${#custom_rules_b64}" -le 90000 ] || { echo "自定义规则过大（上限约 64KB）"; return 1; }
    mkdir -p "$CONFIG_DIR"; umask 077
    printf %s "$custom_rules_b64" | base64 -d > "$CONFIG_DIR/.custom-rules.tmp" 2>/dev/null \
        || { rm -f "$CONFIG_DIR/.custom-rules.tmp"; echo "自定义规则解码失败"; return 1; }
    local msg
    msg=$(validate_custom_file "$CONFIG_DIR/.custom-rules.tmp") \
        || { rm -f "$CONFIG_DIR/.custom-rules.tmp"; echo "$msg"; return 1; }
    chmod 600 "$CONFIG_DIR/.custom-rules.tmp" && mv "$CONFIG_DIR/.custom-rules.tmp" "$CUSTOM_FILE"
}
custom_rules_b64() { base64 2>/dev/null < "$CUSTOM_FILE" | tr -d "\n"; }
# mihomo 规则行到 stdout：$1=PROXY 对应的代理组名；行尾标记便于幂等删除。
custom_mihomo_rules() {
    [ -f "$CUSTOM_FILE" ] || return 0
    awk -v grp="$1" '
    function trim(s){gsub(/^[ \t]+|[ \t]+$/,"",s); return s}
    { sub(/\r$/,""); line=trim($0); if(line==""||line~/^#/) next
      split(line,a,","); for(i=1;i<=4;i++) a[i]=trim(a[i])
      g=toupper(a[3]); if(g=="PROXY") g=grp
      printf "  - %s,%s,%s%s # rrall-custom\n", toupper(a[1]), a[2], g, (a[4]!=""?",no-resolve":"") }' "$CUSTOM_FILE"
}
# sing-box route 规则对象到 stdout，每行一个、行首带逗号（拼进 rules 数组用）。
# DOMAIN-SUFFIX 拆 domain+domain_suffix 两条，语义与 Clash 一致（本体+子域）。
custom_singbox_rules() {
    [ -f "$CUSTOM_FILE" ] || return 0
    awk '
    function trim(s){gsub(/^[ \t]+|[ \t]+$/,"",s); return s}
    function out(cond,g){
        if(g=="REJECT") printf ",{%s,\"action\":\"reject\"}\n", cond
        else printf ",{%s,\"outbound\":\"%s\"}\n", cond, (g=="PROXY"?"proxy":"direct") }
    { sub(/\r$/,""); line=trim($0); if(line==""||line~/^#/) next
      split(line,a,","); for(i=1;i<=3;i++) a[i]=trim(a[i])
      t=toupper(a[1]); v=a[2]; g=toupper(a[3])
      if(t=="DOMAIN") out("\"domain\":[\"" v "\"]",g)
      else if(t=="DOMAIN-SUFFIX"){ out("\"domain\":[\"" v "\"]",g); out("\"domain_suffix\":[\"." v "\"]",g) }
      else if(t=="DOMAIN-KEYWORD") out("\"domain_keyword\":[\"" v "\"]",g)
      else if(t=="IP-CIDR"||t=="IP-CIDR6") out("\"ip_cidr\":[\"" v "\"]",g) }' "$CUSTOM_FILE"
}

show() { Show __json_result__; }
valid_port() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge 1024 ] && [ "$1" -le 65535 ]; }
jesc() { printf %s "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

load_config() {
    PORT=7894; PANEL_PORT=9094; TRANS_PORT=7895; AUTOSTART=no
    TRANS=off; MODE=rule; CHINA_DIRECT=yes; SOURCE=manual; RULESET=meta; ADS=no
    SUB_URL=""; SECRET=""; ACL=""
    NODE_TYPE=vless; SERVER=""; NODE_PORT=443; UUID=""; PASSWORD=""
    METHOD=aes-128-gcm; SNI=""; TLS=yes; TRANSPORT=tcp
    WS_PATH=/; WS_HOST=""; INSECURE=no; CONGESTION=bbr
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
    return 0
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    {
        printf 'PORT=%s\nPANEL_PORT=%s\nTRANS_PORT=%s\nAUTOSTART=%s\n' "$PORT" "$PANEL_PORT" "$TRANS_PORT" "$AUTOSTART"
        printf 'TRANS=%s\nMODE=%s\nCHINA_DIRECT=%s\nSOURCE=%s\nRULESET=%s\nADS=%s\n' "$TRANS" "$MODE" "$CHINA_DIRECT" "$SOURCE" "$RULESET" "$ADS"
        printf 'NODE_TYPE=%s\nNODE_PORT=%s\nMETHOD=%s\nTLS=%s\nTRANSPORT=%s\nINSECURE=%s\nCONGESTION=%s\n' \
            "$NODE_TYPE" "$NODE_PORT" "$METHOD" "$TLS" "$TRANSPORT" "$INSECURE" "$CONGESTION"
        printf "SUB_URL='%s'\nSECRET='%s'\nACL='%s'\nSERVER='%s'\nUUID='%s'\nPASSWORD='%s'\nSNI='%s'\nWS_PATH='%s'\nWS_HOST='%s'\n" \
            "$SUB_URL" "$SECRET" "$ACL" "$SERVER" "$UUID" "$PASSWORD" "$SNI" "$WS_PATH" "$WS_HOST"
    } > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT panel_port=$PANEL_PORT trans_port=$TRANS_PORT autostart=$AUTOSTART
    local trans=$TRANS mode=$MODE china_direct=$CHINA_DIRECT source=$SOURCE ruleset=$RULESET ads=$ADS
    local sub_url=$SUB_URL secret=$SECRET acl=$ACL node_type=$NODE_TYPE server=$SERVER
    local node_port=$NODE_PORT uuid=$UUID password=$PASSWORD method=$METHOD sni=$SNI
    local tls=$TLS transport=$TRANSPORT ws_path=$WS_PATH ws_host=$WS_HOST
    local insecure=$INSECURE congestion=$CONGESTION
    local custom_rules_b64=$(custom_rules_b64)
    local extra="混合 $port，面板 http://$ip:$panel_port/ui，透明代理 $trans"
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    for f in running port panel_port trans_port autostart trans mode china_direct source ruleset ads \
             sub_url secret acl node_type server node_port uuid password method sni tls \
             transport ws_path ws_host insecure congestion ip extra log_b64 custom_rules_b64; do
        case "$f" in port|panel_port|trans_port|node_port) json_append __json_result__ $f:int;;
                     *) json_append __json_result__ $f:str;; esac
    done
    return 0
}

valid_acl() {
    [ -z "$1" ] && return 0
    local IFS=, item ip pre o1 o2 o3 o4 rest
    for item in $1; do
        ip=${item%%/*}; pre=${item#*/}
        [ "$pre" = "$item" ] && pre=32
        case "$pre" in ''|*[!0-9]*) return 1;; esac
        [ "$pre" -le 32 ] || return 1
        o1=${ip%%.*}; rest=${ip#*.}; o2=${rest%%.*}; rest=${rest#*.}
        o3=${rest%%.*}; o4=${rest#*.}
        case "$o4" in *.*) return 1;; esac
        for o in $o1 $o2 $o3 $o4; do
            case "$o" in ''|*[!0-9]*) return 1;; esac
            [ "$o" -le 255 ] || return 1
        done
    done
    return 0
}

set_config() {
    load_config
    [ -n "${ruleset+x}" ] || ruleset=$RULESET
    [ -n "${ads+x}" ] || ads=$ADS
    valid_port "$port" || { echo "混合端口不合法"; return 1; }
    valid_port "$panel_port" || { echo "面板端口不合法"; return 1; }
    valid_port "$trans_port" || { echo "透明代理端口不合法"; return 1; }
    [ "$port" != "$panel_port" ] && [ "$port" != "$trans_port" ] && [ "$panel_port" != "$trans_port" ] \
        || { echo "三个端口不能相同"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$trans" in off|tproxy|redirect) ;; *) echo "透明代理模式不合法"; return 1;; esac
    case "$mode" in rule|global|direct) ;; *) echo "运行模式不合法"; return 1;; esac
    case "$china_direct" in yes|no) ;; *) echo "国内直连参数不合法"; return 1;; esac
    case "$ruleset" in none|meta|sagernet) ;; *) echo "规则预设不合法"; return 1;; esac
    case "$ads" in yes|no) ;; *) echo "去广告参数不合法"; return 1;; esac
    case "$source" in manual|subscription) ;; *) echo "配置来源不合法"; return 1;; esac
    case "$node_type" in shadowsocks|vmess|vless|trojan|hysteria2|tuic) ;; *) echo "节点类型不合法"; return 1;; esac
    case "$tls" in yes|no) ;; *) echo "TLS 参数不合法"; return 1;; esac
    case "$insecure" in yes|no) ;; *) echo "跳过证书校验参数不合法"; return 1;; esac
    case "$transport" in tcp|ws|grpc) ;; *) echo "传输方式不合法"; return 1;; esac
    case "$method" in aes-128-gcm|aes-256-gcm|chacha20-ietf-poly1305|2022-blake3-aes-128-gcm|2022-blake3-aes-256-gcm) ;; *) echo "加密方式不合法"; return 1;; esac
    case "$congestion" in bbr|cubic|new_reno) ;; *) echo "拥塞控制不合法"; return 1;; esac
    valid_port "$node_port" || [ "$node_port" -ge 1 ] 2>/dev/null && [ "$node_port" -le 65535 ] 2>/dev/null \
        || { echo "节点端口不合法"; return 1; }
    case "$server" in *[!A-Za-z0-9._:-]*) echo "服务器地址含非法字符"; return 1;; esac
    case "$sni" in *[!A-Za-z0-9._-]*) echo "SNI 含非法字符"; return 1;; esac
    case "$ws_host" in *[!A-Za-z0-9._-]*) echo "WS Host 含非法字符"; return 1;; esac
    case "$ws_path" in /*) ;; *) echo "WS 路径须以 / 开头"; return 1;; esac
    case "$ws_path" in *[!A-Za-z0-9._~/-]*) echo "WS 路径含非法字符"; return 1;; esac
    case "$uuid" in *[!A-Za-z0-9-]*) echo "UUID 含非法字符"; return 1;; esac
    case "$password" in *"'"*|*'"'*|*' '*|*'`'*|*'$'*|*';'*|*'\'*) echo "密码含非法字符"; return 1;; esac
    case "$secret" in *[!A-Za-z0-9._-]*) echo "secret 只允许字母数字 . _ -"; return 1;; esac
    if [ -n "$secret" ] && [ "${#secret}" -lt 8 ]; then echo "secret 至少 8 位（或留空）"; return 1; fi
    case "$sub_url" in ''|http://*|https://*) ;; *) echo "订阅链接须以 http(s):// 开头"; return 1;; esac
    case "$sub_url" in *"'"*|*'"'*|*' '*|*'`'*|*'$'*|*';'*) echo "订阅链接含非法字符"; return 1;; esac
    valid_acl "$acl" || { echo "ACL 须为逗号分隔的 IPv4/网段，如 192.168.2.10,192.168.2.0/24"; return 1; }
    if [ "$source" = manual ]; then
        [ -n "$server" ] || { echo "手动节点须填服务器"; return 1; }
        case "$node_type" in
            vmess|vless|tuic) [ -n "$uuid" ] || { echo "该节点类型须填 UUID"; return 1; } ;;
        esac
        case "$node_type" in
            shadowsocks|trojan|hysteria2|tuic) [ -n "$password" ] || { echo "该节点类型须填密码"; return 1; } ;;
        esac
    fi
    PORT=$port; PANEL_PORT=$panel_port; TRANS_PORT=$trans_port; AUTOSTART=$autostart
    TRANS=$trans; MODE=$mode; CHINA_DIRECT=$china_direct; SOURCE=$source; RULESET=$ruleset; ADS=$ads
    SUB_URL=$sub_url; SECRET=$secret; ACL=$acl; NODE_TYPE=$node_type; SERVER=$server
    NODE_PORT=$node_port; UUID=$uuid; PASSWORD=$password; METHOD=$method; SNI=$sni
    TLS=$tls; TRANSPORT=$transport; WS_PATH=$ws_path; WS_HOST=$ws_host
    INSECURE=$insecure; CONGESTION=$congestion
    if [ "$source" = subscription ] && [ ! -f "$CONFIG_DIR/.sub-base.json" ] && [ -f "$JSON" ] \
       && [ ! -s "$CUSTOM_FILE" ]; then
        cp "$JSON" "$CONFIG_DIR/.sub-base.json" && chmod 600 "$CONFIG_DIR/.sub-base.json"
    fi
    save_custom_rules || return 1
    save_config
    if [ "$SOURCE" = manual ]; then gen_manual || return 1;
    elif [ -f "$CONFIG_DIR/.sub-base.json" ]; then apply_custom_subscription || return 1; fi
    return 0
}

node_outbound() {
    local tls_block="" trans_block="" sni=${SNI:-$SERVER} ins=false
    [ "$INSECURE" = yes ] && ins=true
    case "$NODE_TYPE" in trojan|hysteria2|tuic) TLS=yes;; esac
    if [ "$TLS" = yes ]; then
        tls_block=",\"tls\":{\"enabled\":true,\"server_name\":\"$(jesc "$sni")\",\"insecure\":$ins"
        [ "$NODE_TYPE" = tuic ] && tls_block="$tls_block,\"alpn\":[\"h3\"]"
        tls_block="$tls_block}"
    fi
    case "$TRANSPORT" in
        ws) trans_block=",\"transport\":{\"type\":\"ws\",\"path\":\"$(jesc "$WS_PATH")\""
            [ -n "$WS_HOST" ] && trans_block="$trans_block,\"headers\":{\"Host\":\"$(jesc "$WS_HOST")\"}"
            trans_block="$trans_block}";;
        grpc) trans_block=",\"transport\":{\"type\":\"grpc\",\"service_name\":\"$(jesc "${WS_PATH#/}")\"}";;
    esac
    case "$NODE_TYPE" in
        shadowsocks) printf '{"type":"shadowsocks","tag":"node","server":"%s","server_port":%s,"method":"%s","password":"%s"}' \
            "$(jesc "$SERVER")" "$NODE_PORT" "$METHOD" "$(jesc "$PASSWORD")";;
        vmess) printf '{"type":"vmess","tag":"node","server":"%s","server_port":%s,"uuid":"%s","security":"auto"%s%s}' \
            "$(jesc "$SERVER")" "$NODE_PORT" "$(jesc "$UUID")" "$tls_block" "$trans_block";;
        vless) printf '{"type":"vless","tag":"node","server":"%s","server_port":%s,"uuid":"%s"%s%s}' \
            "$(jesc "$SERVER")" "$NODE_PORT" "$(jesc "$UUID")" "$tls_block" "$trans_block";;
        trojan) printf '{"type":"trojan","tag":"node","server":"%s","server_port":%s,"password":"%s"%s%s}' \
            "$(jesc "$SERVER")" "$NODE_PORT" "$(jesc "$PASSWORD")" "$tls_block" "$trans_block";;
        hysteria2) printf '{"type":"hysteria2","tag":"node","server":"%s","server_port":%s,"password":"%s"%s}' \
            "$(jesc "$SERVER")" "$NODE_PORT" "$(jesc "$PASSWORD")" "$tls_block";;
        tuic) printf '{"type":"tuic","tag":"node","server":"%s","server_port":%s,"uuid":"%s","password":"%s","congestion_control":"%s"%s}' \
            "$(jesc "$SERVER")" "$NODE_PORT" "$(jesc "$UUID")" "$(jesc "$PASSWORD")" "$CONGESTION" "$tls_block";;
    esac
}

gen_manual() {
    mkdir -p "$CONFIG_DIR"; umask 077
    local trans_in="" china_rule="" china_dns=""
    case "$TRANS" in
        tproxy) trans_in=",{\"type\":\"tproxy\",\"tag\":\"tproxy-in\",\"listen\":\"0.0.0.0\",\"listen_port\":$TRANS_PORT}";;
        redirect) trans_in=",{\"type\":\"redirect\",\"tag\":\"redir-in\",\"listen\":\"0.0.0.0\",\"listen_port\":$TRANS_PORT}";;
    esac
    if [ "$CHINA_DIRECT" = yes ]; then
        china_rule=',{"domain_suffix":[".cn"],"outbound":"direct"}'
        china_dns='{"domain_suffix":[".cn"],"server":"dns-direct"},'
    fi
    # 规则预设（手动节点模式）：meta=MetaCubeX sing 分支 srs（与 ShellCrash 同分类），
    # sagernet=sing-box 官方 srs；订阅模式用 Sub-Store 自带规则，不注入。
    local custom_rules=$(custom_singbox_rules)
    local rule_set="" rs_rules=""
    if [ "$RULESET" != none ]; then
        local B ai_tag=rrall-ai
        if [ "$RULESET" = meta ]; then B="https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo"; else B="https://cdn.jsdelivr.net/gh/SagerNet"; fi
        rs() { # tag path
            rule_set="$rule_set${rule_set:+,}{\"tag\":\"$1\",\"type\":\"remote\",\"format\":\"binary\",\"update_interval\":\"1d\",\"download_detour\":\"direct\",\"url\":\"$B/$2\"}"
        }
        if [ "$RULESET" = meta ]; then
            [ "$ADS" = yes ] && rs rrall-ads "geosite/category-ads-all.srs"
            rs rrall-ai "geosite/category-ai-%21cn.srs"; rs rrall-tg "geosite/telegram.srs"
            rs rrall-netflix "geosite/netflix.srs"; rs rrall-youtube "geosite/youtube.srs"
            rs rrall-apple "geosite/apple.srs"; rs rrall-ms "geosite/microsoft.srs"
            rs rrall-cn "geosite/cn.srs"; rs rrall-cnip "geoip/cn.srs"
        else
            [ "$ADS" = yes ] && rs rrall-ads "sing-geosite@rule-set/geosite-category-ads-all.srs"
            rs rrall-ai "sing-geosite@rule-set/geosite-openai.srs"; rs rrall-tg "sing-geosite@rule-set/geosite-telegram.srs"
            rs rrall-netflix "sing-geosite@rule-set/geosite-netflix.srs"; rs rrall-youtube "sing-geosite@rule-set/geosite-youtube.srs"
            rs rrall-apple "sing-geosite@rule-set/geosite-apple.srs"; rs rrall-ms "sing-geosite@rule-set/geosite-microsoft.srs"
            rs rrall-cn "sing-geosite@rule-set/geosite-cn.srs"; rs rrall-cnip "sing-geoip@rule-set/geoip-cn.srs"
        fi
        [ "$ADS" = yes ] && rs_rules=',{"rule_set":"rrall-ads","action":"reject"}'
        rs_rules="$rs_rules,{\"rule_set\":[\"rrall-ai\",\"rrall-tg\",\"rrall-netflix\",\"rrall-youtube\"],\"outbound\":\"proxy\"},{\"rule_set\":[\"rrall-apple\",\"rrall-ms\",\"rrall-cn\",\"rrall-cnip\"],\"outbound\":\"direct\"}"
        rule_set=",\"rule_set\":[$rule_set]"
    fi
    cat > "$JSON.tmp" <<EOF
{
  "log": {"level": "info", "timestamp": true},
  "dns": {
    "servers": [
      {"type": "https", "tag": "dns-remote", "server": "dns.google", "path": "/dns-query", "detour": "proxy"},
      {"type": "udp", "tag": "dns-direct", "server": "223.5.5.5"}
    ],
    "rules": [$china_dns{"server": "dns-remote"}],
    "final": "dns-remote",
    "strategy": "prefer_ipv4"
  },
  "inbounds": [
    {"type": "mixed", "tag": "mixed-in", "listen": "0.0.0.0", "listen_port": $PORT}$trans_in
  ],
  "outbounds": [
    {"type": "selector", "tag": "proxy", "outbounds": ["node", "direct"], "default": "node"},
    $(node_outbound),
    {"type": "direct", "tag": "direct"}
  ],
  "route": {
    "rules": [
      {"action": "sniff"}$custom_rules,
      {"ip_is_private": true, "outbound": "direct"}$china_rule$rs_rules
    ]$rule_set,
    "final": "proxy",
    "auto_detect_interface": true,
    "default_domain_resolver": "dns-direct"
  },
  "experimental": {
    "cache_file": {"enabled": true, "path": "cache.db"},
    "clash_api": {"external_controller": "0.0.0.0:$PANEL_PORT", "external_ui": "ui", "secret": "$(jesc "$SECRET")", "default_mode": "$MODE"}
  }
}
EOF
    chmod 600 "$JSON.tmp"
    if [ -x "$PLUGIN_DIR/bin/sing-box" ]; then
        "$PLUGIN_DIR/bin/sing-box" check -D "$CONFIG_DIR" -c "$JSON.tmp" >"$LOG_DIR/check.log" 2>&1 || \
            { echo "sing-box 校验不通过，未落盘（见 check.log）"; mkdir -p "$LOG_DIR"; { echo "$(date '+%F %T') 配置校验不通过:"; tail -n 5 "$LOG_DIR/check.log" 2>/dev/null; } >>"$LOG_FILE"; rm -f "$JSON.tmp"; return 1; }
    fi
    mv "$JSON.tmp" "$JSON"
    return 0
}

# 订阅：填 Sub-Store 下载链接（target=sing-box）生成的完整 sing-box 配置。
fetch_config() {
    load_config
    [ -n "$SUB_URL" ] || { echo "未填订阅链接"; return 1; }
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"; umask 077
    local tmp="$CONFIG_DIR/.config.json.tmp"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --max-time 60 -o "$tmp" "$SUB_URL" 2>>"$LOG_FILE" || { rm -f "$tmp"; echo "订阅拉取失败（Sub-Store 是否已启动？见日志）"; return 1; }
    else
        wget -q -T 60 -O "$tmp" "$SUB_URL" 2>>"$LOG_FILE" || { rm -f "$tmp"; echo "订阅拉取失败（Sub-Store 是否已启动？见日志）"; return 1; }
    fi
    [ -s "$tmp" ] && grep -q '"outbounds"' "$tmp" || { rm -f "$tmp"; echo "订阅内容不是 sing-box 配置，未落盘（Sub-Store 目标选 sing-box）"; return 1; }
    awk -v p="$PORT" 'BEGIN{d=0} !d && /"listen_port"[[:space:]]*:/ {sub(/"listen_port"[[:space:]]*:[[:space:]]*[0-9]+/, "\"listen_port\": " p); d=1} {print}' "$tmp" > "$tmp.awk" && mv "$tmp.awk" "$tmp"
    sed -i "s|\(\"external_controller\"[[:space:]]*:[[:space:]]*\"[^\"]*:\)[0-9][0-9]*\(\"\)|\1$PANEL_PORT\2|" "$tmp"
    sed -i "s|\(\"default_mode\"[[:space:]]*:[[:space:]]*\"\)[^\"]*\(\"\)|\1$MODE\2|" "$tmp"
    if [ "$TRANS" != off ] && ! grep -q "\"type\"[[:space:]]*:[[:space:]]*\"$TRANS\"" "$tmp"; then
        local obj="{\"type\":\"$TRANS\",\"tag\":\"trans-in\",\"listen\":\"0.0.0.0\",\"listen_port\":$TRANS_PORT}"
        if grep -q '"inbounds"[[:space:]]*:[[:space:]]*\[\]' "$tmp"; then
            sed -i "s|\"inbounds\"[[:space:]]*:[[:space:]]*\[\]|\"inbounds\": [$obj]|" "$tmp"
        else
            sed -i "s|\"inbounds\"[[:space:]]*:[[:space:]]*\[|\"inbounds\": [$obj,|" "$tmp"
        fi
    fi
    chmod 600 "$tmp"
    if [ -x "$PLUGIN_DIR/bin/sing-box" ]; then
        "$PLUGIN_DIR/bin/sing-box" check -D "$CONFIG_DIR" -c "$tmp" >"$LOG_DIR/check.log" 2>&1 || \
            { rm -f "$tmp"; echo "sing-box 校验不通过，未落盘（见 check.log）"; return 1; }
    fi
    cp "$tmp" "$CONFIG_DIR/.sub-base.json" && chmod 600 "$CONFIG_DIR/.sub-base.json"
    rm -f "$tmp"
    apply_custom_subscription || return 1
    echo "$(date '+%F %T') 订阅配置已更新" >> "$LOG_FILE"
    return 0
}
# 订阅模式自定义规则：从原始订阅副本重新生成 config.json，注入 route.rules 头部
# （PROXY/DIRECT 对应出站 tag proxy/direct，订阅里须有同名出站，否则校验失败不落盘）。
apply_custom_subscription() {
    local base="$CONFIG_DIR/.sub-base.json" tmp="$CONFIG_DIR/.config.json.tmp" custom
    [ -f "$base" ] || { echo "订阅原始配置不存在，请先点更新配置"; return 1; }
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"; umask 077
    custom=$(custom_singbox_rules | sed 's/^,//')
    if [ -z "$custom" ]; then
        cp "$base" "$tmp"
    else
        awk -v custom="$custom" '
            /"route"[[:space:]]*:/ {inroute=1}
            inroute && !done && /"rules"[[:space:]]*:[[:space:]]*\[\]/ {
                sub(/\[\]/,"["); print; n=split(custom,lines,"\n")
                for(i=1;i<=n;i++) if(lines[i]!="") print "      " lines[i] (i<n?",":"")
                print "      ]"; done=1; next }
            inroute && !done && /"rules"[[:space:]]*:[[:space:]]*\[/ {
                print; n=split(custom,lines,"\n")
                for(i=1;i<=n;i++) if(lines[i]!="") print "      " lines[i] ","
                done=1; next }
            {print}
            END {exit !done}' "$base" > "$tmp" \
            || { rm -f "$tmp"; echo "订阅配置里没找到 route.rules，自定义规则注入失败（未落盘）"; return 1; }
    fi
    chmod 600 "$tmp"
    if [ -x "$PLUGIN_DIR/bin/sing-box" ]; then
        "$PLUGIN_DIR/bin/sing-box" check -D "$CONFIG_DIR" -c "$tmp" >"$LOG_DIR/check.log" 2>&1 || \
            { rm -f "$tmp"; echo "sing-box 校验不通过，未落盘（自定义规则的 proxy/direct 出站须在订阅里存在，见 check.log）"; return 1; }
    fi
    mv "$tmp" "$JSON"
    return 0
}
update_config() {
    load_config
    if [ "$SOURCE" = subscription ]; then fetch_config; else gen_manual; fi
}

trans_on() {
    [ "$TRANS" = off ] && return 0
    local nets="0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4"
    if [ "$TRANS" = tproxy ]; then
        modprobe xt_TPROXY 2>/dev/null; modprobe nf_tproxy_core 2>/dev/null
        ip rule add fwmark 0x3/0x3 table 102 2>/dev/null
        ip route add local 0.0.0.0/0 dev lo table 102 2>/dev/null
        iptables -t mangle -N IKPASSWALL 2>/dev/null
        iptables -t mangle -F IKPASSWALL 2>/dev/null
        for net in $nets; do iptables -t mangle -A IKPASSWALL -d "$net" -j RETURN 2>/dev/null; done
        if [ -n "$ACL" ]; then
            local IFS=, src
            for src in $ACL; do
                iptables -t mangle -A IKPASSWALL -s "$src" -p tcp -j TPROXY --on-port "$TRANS_PORT" --tproxy-mark 0x3/0x3 2>/dev/null
                iptables -t mangle -A IKPASSWALL -s "$src" -p udp -j TPROXY --on-port "$TRANS_PORT" --tproxy-mark 0x3/0x3 2>/dev/null
            done
        else
            iptables -t mangle -A IKPASSWALL -p tcp -j TPROXY --on-port "$TRANS_PORT" --tproxy-mark 0x3/0x3 2>/dev/null
            iptables -t mangle -A IKPASSWALL -p udp -j TPROXY --on-port "$TRANS_PORT" --tproxy-mark 0x3/0x3 2>/dev/null
        fi
        iptables -t mangle -C PREROUTING -j IKPASSWALL 2>/dev/null || iptables -t mangle -I PREROUTING -j IKPASSWALL 2>/dev/null
    else
        iptables -t nat -N IKPASSWALL 2>/dev/null
        iptables -t nat -F IKPASSWALL 2>/dev/null
        for net in $nets; do iptables -t nat -A IKPASSWALL -d "$net" -j RETURN 2>/dev/null; done
        if [ -n "$ACL" ]; then
            local IFS=, src
            for src in $ACL; do
                iptables -t nat -A IKPASSWALL -s "$src" -p tcp -j REDIRECT --to-ports "$TRANS_PORT" 2>/dev/null
            done
        else
            iptables -t nat -A IKPASSWALL -p tcp -j REDIRECT --to-ports "$TRANS_PORT" 2>/dev/null
        fi
        iptables -t nat -C PREROUTING -j IKPASSWALL 2>/dev/null || iptables -t nat -I PREROUTING -j IKPASSWALL 2>/dev/null
    fi
}
trans_off() {
    iptables -t mangle -D PREROUTING -j IKPASSWALL 2>/dev/null
    iptables -t mangle -F IKPASSWALL 2>/dev/null; iptables -t mangle -X IKPASSWALL 2>/dev/null
    iptables -t nat -D PREROUTING -j IKPASSWALL 2>/dev/null
    iptables -t nat -F IKPASSWALL 2>/dev/null; iptables -t nat -X IKPASSWALL 2>/dev/null
    ip rule del fwmark 0x3/0x3 table 102 2>/dev/null
    ip route del local 0.0.0.0/0 dev lo table 102 2>/dev/null
}

make_runtime() {
    local lan=$(lan_ip)
    [ -n "$lan" ] || { echo "未找到 LAN 地址"; return 1; }
    [ -f "$JSON" ] || { echo "config.json 不存在，请先保存/更新订阅"; return 1; }
    ln -sfn "$PLUGIN_DIR/ui-zashboard" "$CONFIG_DIR/ui"
    # 混合/面板只绑 LAN；透明入站保持 0.0.0.0（iptables 只劫持 LAN 转发）
    sed -e "s/\"listen\"[[:space:]]*:[[:space:]]*\"0\.0\.0\.0\"\([[:space:]]*,[[:space:]]*\"listen_port\"[[:space:]]*:[[:space:]]*$PORT\)/\"listen\": \"$lan\"\1/g" \
        -e "s/\"external_controller\"[[:space:]]*:[[:space:]]*\"0\.0\.0\.0:\([0-9][0-9]*\)\"/\"external_controller\": \"$lan:\1\"/g" \
        "$JSON" > "$CONFIG_DIR/.runtime.json" || return 1
    chmod 600 "$CONFIG_DIR/.runtime.json"
    "$PLUGIN_DIR/bin/sing-box" check -D "$CONFIG_DIR" -c "$CONFIG_DIR/.runtime.json" >"$LOG_DIR/check.log" 2>&1 || \
        { echo "sing-box 校验不通过，见日志目录 check.log"; { echo "$(date '+%F %T') 运行配置校验不通过:"; tail -n 5 "$LOG_DIR/check.log" 2>/dev/null; } >>"$LOG_FILE"; return 1; }
    return 0
}

fetch_core() {
    mkdir -p "$LOG_DIR"
    echo "$(date '+%F %T') 核心缺失，开始下载/修复组件（镜像优先）" >>"$LOG_FILE"
    LOG_DIR="$LOG_DIR" bash "$PLUGIN_DIR/script/fetch-binary.sh" "$PLUGIN_DIR" "$PLUGIN_DIR/script/download-manifest.sh" >>"$LOG_FILE" 2>&1 || { echo "核心下载失败，见日志（检查网络/飞牛镜像后重试）"; return 1; }
    [ -x "$PLUGIN_DIR/bin/sing-box" ] || { echo "核心仍缺失，见日志"; return 1; }
    echo "$(date '+%F %T') 核心就绪" >>"$LOG_FILE"
}
start() {
    load_config
    is_running && return 0
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    [ -x "$PLUGIN_DIR/bin/sing-box" ] || fetch_core || return 1
    if [ "$SOURCE" = manual ]; then
        [ -n "$SERVER" ] || { echo "未填节点服务器，请先填节点/订阅并保存"; echo "$(date '+%F %T') 启动失败：未填节点服务器" >>"$LOG_FILE"; return 1; }
        gen_manual || return 1
    elif [ -f "$CONFIG_DIR/.sub-base.json" ]; then
        apply_custom_subscription || return 1
    elif [ ! -f "$JSON" ]; then
        fetch_config || return 1
    fi
    make_runtime || return 1
    echo "$(date '+%F %T') 启动 sing-box（混合 $PORT 面板 $PANEL_PORT 透明 $TRANS）" >>"$LOG_FILE"
    "$PLUGIN_DIR/bin/sing-box" run -D "$CONFIG_DIR" -c "$CONFIG_DIR/.runtime.json" </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    n=0; while [ $n -lt 4 ]; do sleep 1; is_running || break; n=$((n+1)); done
    is_running || { echo "启动失败，见日志 $LOG_FILE"; tail -n 5 "$LOG_FILE" 2>/dev/null; return 1; }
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
