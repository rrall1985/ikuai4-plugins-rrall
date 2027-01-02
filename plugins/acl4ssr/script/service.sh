#!/bin/bash /etc/ikcommon
# ACL4SSR 规则集管理（rrall 自研）：多家分流规则对比选型后，
# 生成 mihomo rule-providers / sing-box rule_set 片段并校验直链。
# 主源推荐 MetaCubeX/meta-rules-dat（每日更新、mrs/srs 二进制、同分类双栖）；
# DustinWin 国内精选、ACL4SSR 经典碎片、Loyalsoldier 极简为可选预设。
# 规则只远程引用不打包。默认不自启。ShellCrash/PassWall 已集成同款预设。
PLUGIN_NAME="acl4ssr"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

load_config() {
    PRESET=meta; MIRROR=jsdelivr; ADS=no; AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
    return 0
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf 'PRESET=%s\nMIRROR=%s\nADS=%s\nAUTOSTART=%s\n' "$PRESET" "$MIRROR" "$ADS" "$AUTOSTART" > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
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
__show_data() {
    load_config
    local running=no preset=$PRESET mirror=$MIRROR ads=$ADS autostart=$AUTOSTART ip=""
    local log_b64=$(tail -n 40 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    local snippet_b64=$(cat "$CONFIG_DIR/mihomo-rules.yaml" "$CONFIG_DIR/singbox-rules.json" 2>/dev/null | base64 | tr -d "\n")
    local custom_rules_b64=$(custom_rules_b64)
    for f in running preset mirror ads autostart ip log_b64 snippet_b64 custom_rules_b64; do
        json_append __json_result__ $f:str
    done
    return 0
}
set_config() {
    load_config
    case "$preset" in meta|dustin|acl4ssr|loyalsoldier) ;; *) echo "规则预设不合法"; return 1;; esac
    case "$mirror" in jsdelivr|raw) ;; *) echo "镜像不合法"; return 1;; esac
    case "$ads" in yes|no) ;; *) echo "去广告参数不合法"; return 1;; esac
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    save_custom_rules || return 1
    PRESET=$preset; MIRROR=$mirror; ADS=$ads; AUTOSTART=$autostart
    save_config
    gen_snippets
    return 0
}
# $1=owner/repo $2=branch $3=path -> 直链（jsdelivr 默认，国内冷启动更稳）
rurl() {
    if [ "$MIRROR" = raw ]; then
        echo "https://raw.githubusercontent.com/$1/$2/$3"
    else
        echo "https://cdn.jsdelivr.net/gh/$1@$2/$3"
    fi
}
# 输出 provider 行到 $CONFIG_DIR/.prov，规则行到 .rules，URL 清单到 .urls
gen_snippets() {
    load_config
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"; umask 077
    : > "$CONFIG_DIR/.prov"; : > "$CONFIG_DIR/.rules"; : > "$CONFIG_DIR/.urls"
    prov() { # name behavior format url target [no-resolve]
        printf '  %s: {type: http, behavior: %s, format: %s, interval: 86400, path: ./ruleset/%s.%s, url: "%s"}\n' \
            "$1" "$2" "$3" "$1" "$3" "$4" >> "$CONFIG_DIR/.prov"
        printf '  - RULE-SET,%s,%s%s\n' "$1" "$5" "${6:+,$6}" >> "$CONFIG_DIR/.rules"
        echo "$4" >> "$CONFIG_DIR/.urls"
    }
    case "$PRESET" in
    meta)
        B="MetaCubeX/meta-rules-dat"; BR=meta
        [ "$ADS" = yes ] && prov rrall-ads domain mrs "$(rurl $B $BR geo/geosite/category-ads-all.mrs)" REJECT
        prov rrall-ai domain mrs "$(rurl $B $BR geo/geosite/category-ai-%21cn.mrs)" PROXY
        prov rrall-tg domain mrs "$(rurl $B $BR geo/geosite/telegram.mrs)" PROXY
        prov rrall-tgip ipcidr mrs "$(rurl $B $BR geo/geoip/telegram.mrs)" PROXY no-resolve
        prov rrall-netflix domain mrs "$(rurl $B $BR geo/geosite/netflix.mrs)" PROXY
        prov rrall-youtube domain mrs "$(rurl $B $BR geo/geosite/youtube.mrs)" PROXY
        prov rrall-apple domain mrs "$(rurl $B $BR geo/geosite/apple.mrs)" DIRECT
        prov rrall-ms domain mrs "$(rurl $B $BR geo/geosite/microsoft.mrs)" DIRECT
        prov rrall-cn domain mrs "$(rurl $B $BR geo/geosite/cn.mrs)" DIRECT
        prov rrall-cnip ipcidr mrs "$(rurl $B $BR geo/geoip/cn.mrs)" DIRECT no-resolve
        ;;
    dustin)
        B="DustinWin/ruleset_geodata"; BR=mihomo-ruleset
        [ "$ADS" = yes ] && prov rrall-ads domain mrs "$(rurl $B $BR ads.mrs)" REJECT
        prov rrall-ai domain mrs "$(rurl $B $BR ai.mrs)" PROXY
        prov rrall-gamescn domain mrs "$(rurl $B $BR games-cn.mrs)" DIRECT
        prov rrall-applecn domain mrs "$(rurl $B $BR apple-cn.mrs)" DIRECT
        prov rrall-mscn domain mrs "$(rurl $B $BR microsoft-cn.mrs)" DIRECT
        prov rrall-cn domain mrs "$(rurl $B $BR cn.mrs)" DIRECT
        prov rrall-cnip ipcidr mrs "$(rurl $B $BR cnip.mrs)" DIRECT no-resolve
        prov rrall-privateip ipcidr mrs "$(rurl $B $BR privateip.mrs)" DIRECT no-resolve
        ;;
    acl4ssr)
        B="ACL4SSR/ACL4SSR"; BR=master
        [ "$ADS" = yes ] && prov rrall-ads classical text "$(rurl $B $BR Clash/BanAD.list)" REJECT
        prov rrall-tg classical text "$(rurl $B $BR Clash/Telegram.list)" PROXY
        prov rrall-netflix classical text "$(rurl $B $BR Clash/Netflix.list)" PROXY
        prov rrall-apple classical text "$(rurl $B $BR Clash/Apple.list)" DIRECT
        prov rrall-ms classical text "$(rurl $B $BR Clash/Microsoft.list)" DIRECT
        prov rrall-cn classical text "$(rurl $B $BR Clash/ChinaDomain.list)" DIRECT
        prov rrall-cnip classical text "$(rurl $B $BR Clash/ChinaCompanyIp.list)" DIRECT no-resolve
        prov rrall-lan classical text "$(rurl $B $BR Clash/LocalAreaNetwork.list)" DIRECT
        ;;
    loyalsoldier)
        B="Loyalsoldier/clash-rules"; BR=release
        [ "$ADS" = yes ] && prov rrall-ads domain text "$(rurl $B $BR reject.txt)" REJECT
        prov rrall-proxy domain text "$(rurl $B $BR proxy.txt)" PROXY
        prov rrall-tgip ipcidr text "$(rurl $B $BR telegramcidr.txt)" PROXY no-resolve
        prov rrall-private domain text "$(rurl $B $BR private.txt)" DIRECT
        prov rrall-direct domain text "$(rurl $B $BR direct.txt)" DIRECT
        prov rrall-cnip ipcidr text "$(rurl $B $BR cncidr.txt)" DIRECT no-resolve
        ;;
    esac
    {
        echo "# rrall 规则预设 $PRESET（PROXY 换成你的代理组名；去广告=$ADS）"
        echo "rule-providers:"; cat "$CONFIG_DIR/.prov"
        echo "rules:"; custom_mihomo_rules PROXY; cat "$CONFIG_DIR/.rules"; echo "  - MATCH,PROXY"
    } > "$CONFIG_DIR/mihomo-rules.yaml"
    # sing-box 片段：MetaCubeX sing 分支同分类 .srs（dustin/acl4ssr/loyal 无 srs，统一回退 meta 分类）
    B="MetaCubeX/meta-rules-dat"; BR=sing
    {
        echo "// sing-box route.rule_set 片段（预设 $PRESET 对应分类，MetaCubeX sing 分支）"
        echo '"rule_set": ['
        first=1
        srs() {
            [ $first = 1 ] && first=0 || echo ','
            printf '  {"tag":"%s","type":"remote","format":"binary","update_interval":"1d","download_detour":"direct","url":"%s"}' \
                "$1" "$(rurl $B $BR geo/$2/$3.srs)"
            echo "$(rurl $B $BR geo/$2/$3.srs)" >> "$CONFIG_DIR/.urls"
        }
        [ "$ADS" = yes ] && srs rrall-ads geosite category-ads-all
        srs rrall-ai geosite 'category-ai-%21cn'
        srs rrall-tg geosite telegram
        srs rrall-netflix geosite netflix
        srs rrall-cn geosite cn
        srs rrall-cnip geoip cn
        echo; echo ']'
        echo "// 自定义规则（放 route.rules 头部，优先于预设；PROXY 对应 outbound proxy）"
        echo '"custom_rules": ['
        custom_singbox_rules | sed 's/^,//; s/^/  /' | sed '$!s/$/,/'
        echo ']'
    } > "$CONFIG_DIR/singbox-rules.json"
    chmod 600 "$CONFIG_DIR/mihomo-rules.yaml" "$CONFIG_DIR/singbox-rules.json"
    echo "$(date '+%F %T') 已生成规则片段 预设=$PRESET 镜像=$MIRROR 去广告=$ADS" >> "$LOG_FILE"
    return 0
}
check_urls() {
    gen_snippets
    local ok=0 fail=0 url
    while IFS= read -r url; do
        [ -n "$url" ] || continue
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL --max-time 25 -o /dev/null "$url" 2>/dev/null
        else
            wget -q -T 25 -O /dev/null "$url" 2>/dev/null
        fi
        if [ $? = 0 ]; then ok=$((ok+1)); echo "OK $url" >> "$LOG_FILE";
        else fail=$((fail+1)); echo "FAIL $url" >> "$LOG_FILE"; fi
    done < "$CONFIG_DIR/.urls"
    echo "$(date '+%F %T') 直链校验 成功 $ok 失败 $fail" >> "$LOG_FILE"
    [ $fail = 0 ] || { echo "有 $fail 条规则直链不可达（见日志），可换镜像重试"; return 1; }
    return 0
}
update_config() { check_urls; }
start() { check_urls; }
stop() { return 0; }
restart() { check_urls; }
