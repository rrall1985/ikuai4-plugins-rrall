#!/bin/bash /etc/ikcommon
PLUGIN_NAME="acme"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=0; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nOPT='%s'\n" "$PORT" "$AUTOSTART" "$OPT" > "$CONFIG_FILE"
    chmod 600 "$CONFIG_FILE"
}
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "acme" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local config_b64=$(base64 < "$CONFIG_DIR/acme.conf" 2>/dev/null | tr -d "\n")
    local log_b64=$(tail -n 50 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

conf_get() { # $1=file $2=key -> value (last wins, like parse_conf)
    sed -n "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*//p" "$1" 2>/dev/null \
        | tail -n 1 | sed 's/\r$//;s/[[:space:]]*$//;s/^"//;s/"$//'
}
validate_conf() { # $1=file; 用全局 $opt(域名) $port 做交叉校验，失败不落盘
    local line key val email provider renew server k req filled=""
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | sed 's/\r$//;s/^[[:space:]]*//;s/[[:space:]]*$//')
        case "$line" in ''|'#'*) continue;; esac
        case "$line" in *=*) ;; *) echo "配置行不合法（须为 KEY=VALUE）: $line"; return 1;; esac
        key=${line%%=*}; val=${line#*=}
        key=$(printf %s "$key" | tr -d ' \t')
        val=$(printf %s "$val" | sed 's/^ *//;s/ *$//;s/^"//;s/"$//')
        case "$key" in ''|*[!A-Z0-9_]*) echo "配置键不合法: $key"; return 1;; esac
        case "$val" in *[[:space:]\'\"]*) echo "$key 的值不能含空格或引号"; return 1;; esac
    done < "$1"
    email=$(conf_get "$1" EMAIL); provider=$(conf_get "$1" DNS_PROVIDER)
    renew=$(conf_get "$1" RENEW_DAYS); server=$(conf_get "$1" SERVER)
    if [ -n "$email" ]; then
        printf %s "$email" | grep -qE '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' \
            || { echo "注册邮箱格式错误"; return 1; }
    fi
    case "$provider" in *[!a-z0-9_-]*) echo "DNS_PROVIDER 不合法"; return 1;; esac
    if [ -n "$renew" ]; then
        case "$renew" in *[!0-9]*) echo "RENEW_DAYS 须为整数"; return 1;; esac
        [ "$renew" -ge 1 ] && [ "$renew" -le 89 ] || { echo "RENEW_DAYS 范围 1-89"; return 1; }
    fi
    case "$server" in ''|letsencrypt|letsencrypt-staging|https://*) ;;
        *) echo "SERVER 须为 letsencrypt / letsencrypt-staging / https 地址"; return 1;; esac
    case "$provider" in
        cloudflare) req="CLOUDFLARE_DNS_API_TOKEN";;
        alidns) req="ALICLOUD_ACCESS_KEY ALICLOUD_SECRET_KEY";;
        tencentcloud) req="TENCENTCLOUD_SECRET_ID TENCENTCLOUD_SECRET_KEY";;
        huaweicloud) req="HUAWEICLOUD_ACCESS_KEY_ID HUAWEICLOUD_SECRET_ACCESS_KEY HUAWEICLOUD_REGION";;
        duckdns) req="DUCKDNS_TOKEN";;
        godaddy) req="GODADDY_API_KEY GODADDY_API_SECRET";;
        porkbun) req="PORKBUN_API_KEY PORKBUN_SECRET_API_KEY";;
        hetzner) req="HETZNER_API_TOKEN";;
        *) req="";;
    esac
    for k in $req; do [ -n "$(conf_get "$1" "$k")" ] && filled=1; done
    # 全空草稿允许保存；只要开始填（域名/邮箱/Token），就要求填完整
    if [ -n "$opt" ] || [ -n "$email" ] || [ -n "$filled" ]; then
        [ -n "$opt" ] || { echo "请填写域名"; return 1; }
        [ -n "$email" ] || { echo "请填写注册邮箱 EMAIL"; return 1; }
        case "$opt" in *'*.'*) [ -n "$provider" ] \
            || { echo "泛域名必须用 DNS 验证，请选 DNS 服务商"; return 1; };; esac
        if [ -z "$provider" ] && [ "$port" -eq 0 ]; then
            echo "未选 DNS 服务商时 HTTP 验证端口须填 80（或转发到的端口）"; return 1
        fi
        for k in $req; do
            [ -n "$(conf_get "$1" "$k")" ] || { echo "请填写 $k"; return 1; }
        done
    fi
    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    # 域名逐个校验（可空=草稿；可带 *. 泛域名）
    if [ -n "$opt" ]; then
        local _d _oldifs=$IFS; IFS=,
        for _d in $opt; do
            IFS=$_oldifs
            printf %s "$_d" | grep -qiE '^(\*\.)?([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$' \
                || { echo "域名格式错误: $_d（逗号分隔，可带 *.，不要带空格）"; return 1; }
            IFS=,
        done
        IFS=$_oldifs
    fi
    if [ -n "${config_b64+x}" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.acme.conf.tmp" 2>/dev/null || { rm -f "$CONFIG_DIR/.acme.conf.tmp"; echo "配置解码失败"; return 1; }
        chmod 600 "$CONFIG_DIR/.acme.conf.tmp"
        local verr
        verr=$(validate_conf "$CONFIG_DIR/.acme.conf.tmp") || { rm -f "$CONFIG_DIR/.acme.conf.tmp"; echo "${verr:-配置校验失败}"; return 1; }
        mv -f "$CONFIG_DIR/.acme.conf.tmp" "$CONFIG_DIR/acme.conf"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}
parse_conf() {
    EMAIL=""; DNS_PROVIDER=""; SERVER=""; RENEW_DAYS=30
    [ -f "$CONFIG_DIR/acme.conf" ] || return 1
    local line key val
    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        case "$line" in ''|'#'*) continue;; esac
        case "$line" in *=*) ;; *) continue;; esac
        key=${line%%=*}; val=${line#*=}
        key=$(printf %s "$key" | tr -d ' \t\r')
        val=$(printf %s "$val" | sed 's/^ *//;s/ *$//;s/^"//;s/"$//')
        case "$key" in ''|*[!A-Z0-9_]*) continue;; esac
        case "$key" in
            EMAIL) EMAIL=$val;;
            DNS_PROVIDER) DNS_PROVIDER=$val;;
            SERVER) SERVER=$val;;
            RENEW_DAYS) RENEW_DAYS=$val;;
            *) export "$key=$val";;
        esac
    done < "$CONFIG_DIR/acme.conf"
    return 0
}
run_once() {
    echo "[acme] $(date '+%Y-%m-%d %H:%M:%S') 开始签发/续期：域名=$OPT DNS服务商=${DNS_PROVIDER:-无} HTTP端口=$PORT"
    set -- run --accept-tos --email "$EMAIL" --domains "$OPT" \
        --path "$CONFIG_DIR/lego" --pem --renew-days "$RENEW_DAYS"
    [ -n "$DNS_PROVIDER" ] && set -- "$@" --dns "$DNS_PROVIDER"
    [ "$PORT" -gt 0 ] && set -- "$@" --http --http.address ":$PORT"
    [ -n "$SERVER" ] && set -- "$@" --server "$SERVER"
    LEGO_LOG_FORMAT=text "$PLUGIN_DIR/bin/lego" "$@"
    local rc=$?
    echo "[acme] 结束 exit=$rc，证书目录：$CONFIG_DIR/lego/certificates/"
    ls -l "$CONFIG_DIR/lego/certificates/" 2>/dev/null
    rm -f "$PID_FILE"
    return $rc
}
start() {
    load_config
    is_running && { echo "正在签发/续期中，见日志"; return 0; }
    [ -x "$PLUGIN_DIR/bin/lego" ] || { echo "二进制不存在"; return 1; }
    [ -n "$OPT" ] || { echo "请先填域名并保存设置"; return 1; }
    parse_conf || { echo "缺少配置 acme.conf"; return 1; }
    case "$EMAIL" in *@*.*) ;; *) echo "请在配置里填有效 EMAIL"; return 1;; esac
    case "$DNS_PROVIDER" in *[!a-z0-9_-]*) echo "DNS_PROVIDER 不合法"; return 1;; esac
    case "$RENEW_DAYS" in ''|*[!0-9]*) RENEW_DAYS=30;; esac
    if [ -z "$DNS_PROVIDER" ] && [ "$PORT" -eq 0 ]; then
        echo "未配置验证方式：填 DNS_PROVIDER+Token（端口填0），或端口填80走HTTP验证"
        return 1
    fi
    mkdir -p "$LOG_DIR" "$CONFIG_DIR/lego"
    # one-shot job, fully detached from the Action/call pipe; pid tracks it
    ( run_once ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || rm -f "$PID_FILE"
    return 0
}
stop() {
    if is_running; then
        local pid=$(cat "$PID_FILE")
        pkill -P "$pid" 2>/dev/null
        kill "$pid" 2>/dev/null
        sleep 1
        pkill -9 -P "$pid" 2>/dev/null
        kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
