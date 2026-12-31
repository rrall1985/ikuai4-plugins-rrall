#!/bin/bash /etc/ikcommon
PLUGIN_NAME="adguard_rules"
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
    local log_b64=$({ if [ -f "$CONFIG_DIR/hosts.txt" ]; then echo "hosts.txt: $(grep -vc '^#' "$CONFIG_DIR/hosts.txt" 2>/dev/null) 条, $(wc -c < "$CONFIG_DIR/hosts.txt") B"; ls -l "$CONFIG_DIR/hosts.txt" "$CONFIG_DIR/adguard.txt" 2>/dev/null; else echo "hosts.txt: 尚未生成, 点立即更新"; fi; echo ---; tail -n 30 "$LOG_FILE" 2>/dev/null; } | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

vv_port() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }
vv_int() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]; }
vv_host() { case "$1" in ''|*[!A-Za-z0-9._-]*) return 1;; *) return 0;; esac; }
vv_url() { case "$1" in http://*|https://*) ;; *) return 1;; esac; case "$1" in *[[:space:]\'\"\;\$\`]*) return 1;; *) return 0;; esac; }
vv_yesno() { case "$1" in yes|no) return 0;; *) return 1;; esac; }
vv_get() { grep "^$2=" "$1" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '\r'; }
vv_lines() { # KEY=VALUE plugins: reject malformed/duplicate-key lines, comments ok
    local line key dup
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | tr -d '\r')
        case "$line" in ''|'#'*) continue;; *=*) ;; *) echo "配置行不合法(须 KEY=VALUE): $line"; return 1;; esac
        key=${line%%=*}
        case "$key" in ''|*[!A-Z0-9_]*) echo "配置键不合法: $key"; return 1;; esac
    done < "$1"
    dup=$(grep -o '^[A-Z0-9_]*=' "$1" 2>/dev/null | sort | uniq -d | head -n1)
    [ -z "$dup" ] || { echo "配置键重复: ${dup%=}"; return 1; }
    return 0
}

validate_config_file() {
    local a b c d rest
    while read -r a b c d rest; do
        case "$a" in
            ''|'#'*) continue;;
            @agh)
                vv_url "$b" || { echo "@agh 地址须为 http(s) 地址"; return 1; }
                [ -n "$c" ] && [ -n "$d" ] || { echo "@agh 须填地址 用户名 密码"; return 1; }
                [ -z "$rest" ] || { echo "@agh 密码不能含空格"; return 1; };;
            @agh_name) [ -n "$b" ] || { echo "@agh_name 不能为空"; return 1; };;
            @agh_url) vv_url "$b" || { echo "@agh_url 须为 http(s) 地址"; return 1; };;
            http://*|https://*) vv_url "$a" || { echo "规则源 URL 不合法: $a"; return 1; };;
            *) echo "不识别的配置行: $a"; return 1;;
        esac
    done < "$1"
    return 0
}

set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*) echo "参数含非法字符"; return 1;; esac
    case "$opt" in ''|*[!0-9]*) echo "间隔小时须为整数"; return 1;; esac
    [ "$opt" -ge 1 ] && [ "$opt" -le 720 ] || { echo "间隔小时范围 1-720"; return 1; }
    # 先全部校验(解码到临时文件), 任一失败不落盘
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
    grep -qE '^https?://' "$CONFIG_DIR/list.txt" 2>/dev/null || { echo "请先填写至少一个规则源 URL 并保存"; return 1; }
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
