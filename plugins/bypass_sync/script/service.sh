#!/bin/bash /etc/ikcommon
PLUGIN_NAME="bypass_sync"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=0; AUTOSTART=no; OPT="24"; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nOPT='%s'\n" "$PORT" "$AUTOSTART" "$OPT" > "$CONFIG_FILE.tmp.$$" && chmod 600 "$CONFIG_FILE.tmp.$$" && mv -f "$CONFIG_FILE.tmp.$$" "$CONFIG_FILE"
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}
show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local config_b64=$(base64 2>/dev/null < "$CONFIG_DIR/list.txt" | tr -d "\n")
    local log_b64=$({ if [ -f "$CONFIG_DIR/status.txt" ]; then echo "== 上次同步状态 =="; cat "$CONFIG_DIR/status.txt"; else echo "尚未同步, 点立即同步(dry-run 先看预览)"; fi; echo ---; tail -n 30 "$LOG_FILE" 2>/dev/null; } | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

vv_url() { case "$1" in http://*|https://*) ;; *) return 1;; esac; case "$1" in *[[:space:]\'\"\;\$\`\|]*) return 1;; *) return 0;; esac; }

validate_config_file() {
    local line key val type tag target url seen_tags=" " mode="" password=""
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | tr -d '\r')
        case "$line" in ''|'#'*) continue;; *=*) ;; *) echo "配置行不合法(须 KEY=VALUE): $line"; return 1;; esac
        key=${line%%=*}; val=${line#*=}
        case "$key" in
            MODE) case "$val" in dryrun|apply) mode=$val;; *) echo "MODE 须为 dryrun/apply"; return 1;; esac ;;
            BASE_URL) vv_url "$val" || { echo "BASE_URL 须为 http(s) 地址"; return 1; } ;;
            USERNAME) case "$val" in ''|*[!A-Za-z0-9._-]*) echo "USERNAME 不合法"; return 1;; esac ;;
            PASSWORD) password=$val
                case "$val" in *[[:space:]\'\"\;\$\`]*) echo "PASSWORD 不能含空格/引号/分号/\$"; return 1;; esac ;;
            INSECURE_TLS) case "$val" in yes|no) ;; *) echo "INSECURE_TLS 须为 yes/no"; return 1;; esac ;;
            CHUNK) case "$val" in ''|*[!0-9]*) echo "CHUNK 须为整数"; return 1;; esac
                [ "$val" -ge 50 ] && [ "$val" -le 5000 ] || { echo "CHUNK 范围 50-5000"; return 1; } ;;
            SRC_ADDR) case "$val" in *[!A-Za-z0-9._,-]*) echo "SRC_ADDR 只允许 IP/范围/分组名字符"; return 1;; esac ;;
            SOURCE)
                type=$(printf %s "$val" | cut -d'|' -f1)
                tag=$(printf %s "$val" | cut -d'|' -f2)
                target=$(printf %s "$val" | cut -d'|' -f3)
                url=$(printf %s "$val" | cut -d'|' -f4-)
                case "$type" in isp|domain) ;; *) echo "SOURCE 类型须为 isp/domain: $val"; return 1;; esac
                case "$tag" in ''|*[!A-Za-z0-9_-]*) echo "SOURCE tag 只允许字母数字_-: $tag"; return 1;; esac
                [ "${#tag}" -le 32 ] || { echo "SOURCE tag 太长(<=32): $tag"; return 1; }
                case "$seen_tags" in *" $tag "*) echo "SOURCE tag 重复: $tag"; return 1;; esac
                seen_tags="$seen_tags$tag "
                [ -n "$target" ] || { echo "SOURCE 目标不能为空(tag=$tag)"; return 1; }
                case "$target" in *[\"\\]*) echo "SOURCE 目标含非法字符(tag=$tag)"; return 1;; esac
                if [ "$type" = "domain" ]; then
                    case "$target" in *[!A-Za-z0-9_,-]*) echo "domain 目标须为接口名如 wan1/wan2(tag=$tag)"; return 1;; esac
                fi
                vv_url "$url" || { echo "SOURCE URL 不合法(tag=$tag)"; return 1; }
                ;;
            *) echo "不识别的配置键: $key"; return 1 ;;
        esac
    done < "$1"
    if [ "$mode" = "apply" ] && [ -z "$password" ]; then
        echo "MODE=apply 必须填爱快管理员 PASSWORD(明文存配置600, 介意就保持 dryrun)"
        return 1
    fi
    return 0
}

set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in ''|*[!0-9]*) echo "间隔小时须为整数"; return 1;; esac
    [ "$opt" -ge 1 ] && [ "$opt" -le 720 ] || { echo "间隔小时范围 1-720"; return 1; }
    local _tmp=""
    if [ -n "${config_b64+x}" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        _tmp="$CONFIG_DIR/.list.txt.tmp.$$"
        printf %s "$config_b64" | base64 -d > "$_tmp" 2>/dev/null || { rm -f "$_tmp"; echo "配置解码失败"; return 1; }
        chmod 600 "$_tmp"
        validate_config_file "$_tmp" || { rm -f "$_tmp"; return 1; }
    fi
    [ -n "$_tmp" ] && mv -f "$_tmp" "$CONFIG_DIR/list.txt"
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}
update_now() {
    load_config
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR OPT
    ( /bin/bash "$PLUGIN_DIR/script/daemon.sh" once ) </dev/null >>"$LOG_FILE" 2>&1 &
    return 0
}
start() {
    load_config
    is_running && return 0
    grep -q '^SOURCE=' "$CONFIG_DIR/list.txt" 2>/dev/null || { echo "请先填写至少一条 SOURCE 规则源并保存"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT
    ( /bin/bash "$PLUGIN_DIR/script/daemon.sh" ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    return 0
}
stop() {
    if is_running; then
        local pid=$(cat "$PID_FILE")
        command -v pkill >/dev/null 2>&1 && pkill -P "$pid" 2>/dev/null
        kill "$pid" 2>/dev/null
        sleep 1
        is_running && kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
